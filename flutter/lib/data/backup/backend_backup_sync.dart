import 'dart:convert';

import 'package:cryptography/cryptography.dart';

import '../../domain/events.dart';
import '../../services/auth/advisor_session.dart';
import '../event_repository.dart';
import 'backend_backup_state.dart';

const int _maxEventsPerBatch = 32;
const int _maxEventPayloadBytes = 256 << 10;

class BackendBackupFailure implements Exception {
  const BackendBackupFailure({this.statusCode, this.cause});

  final int? statusCode;
  final Object? cause;

  @override
  String toString() =>
      'BackendBackupFailure${statusCode == null ? '' : ': $statusCode'}';
}

class BackendBackupSyncResult {
  const BackendBackupSyncResult({
    this.pulled = 0,
    this.pushed = 0,
    this.duplicates = 0,
    this.error,
  });

  final int pulled;
  final int pushed;
  final int duplicates;
  final Object? error;

  bool get ok => error == null;
}

class BackendBackupSync {
  BackendBackupSync({
    required this.repo,
    required this.session,
    required this.stateStore,
  });

  final EventRepository repo;
  final AdvisorSession session;
  final BackendBackupStateStore stateStore;

  Future<BackendBackupSyncResult>? _inFlight;

  Future<BackendBackupSyncResult> sync({Future<void> Function()? beforePush}) {
    final running = _inFlight;
    if (running != null) return running;
    final shared = _sync(beforePush: beforePush).whenComplete(() {
      _inFlight = null;
    });
    _inFlight = shared;
    return shared;
  }

  Future<BackendBackupSyncResult> _sync({
    Future<void> Function()? beforePush,
  }) async {
    var pulled = 0;
    var pushed = 0;
    var duplicates = 0;
    try {
      final token = await session.token();
      if (token == null) throw const BackendBackupFailure(statusCode: 401);
      final digest = await Sha256().hash(utf8.encode(token));
      final fingerprint = base64UrlEncode(digest.bytes);
      var state = await stateStore.read();
      if (state.sessionFingerprint != fingerprint) {
        state = BackendBackupState(sessionFingerprint: fingerprint);
        await stateStore.write(state);
      }

      var after = state.pullCursor;
      while (true) {
        final queryParameters = {'limit': '$_maxEventsPerBatch'};
        if (after != null) {
          queryParameters['after'] = after;
        }
        final response = await session.getAuthenticated(
          '/v1/advisor/backup/events',
          queryParameters: queryParameters,
        );
        if (response.statusCode != 200) {
          throw BackendBackupFailure(statusCode: response.statusCode);
        }
        final data = jsonDecode(utf8.decode(response.bodyBytes));
        if (data is! Map) throw const BackendBackupFailure();
        final rawEvents = data['events'];
        final nextCursor = data['nextCursor'];
        final hasMore = data['hasMore'];
        if (rawEvents is! List ||
            nextCursor is! String ||
            nextCursor.isEmpty ||
            hasMore is! bool) {
          throw const BackendBackupFailure();
        }
        if (rawEvents.length > _maxEventsPerBatch ||
            (hasMore && rawEvents.isEmpty)) {
          throw const BackendBackupFailure();
        }
        final events = <AppEvent>[];
        for (final raw in rawEvents) {
          if (raw is! Map) {
            throw const BackendBackupFailure();
          }
          events.add(AppEvent.fromJson(Map<String, Object?>.from(raw)));
        }
        if (events.isNotEmpty && nextCursor == after) {
          throw const BackendBackupFailure();
        }
        await repo.appendAll(events);
        pulled += events.length;
        state
          ..pullCursor = nextCursor
          ..uploadedIds.addAll(events.map((event) => event.id));
        await stateStore.write(state);
        after = nextCursor;
        if (!hasMore) break;
      }

      await beforePush?.call();
      final localEvents = await repo.loadAll();
      final toUpload = localEvents
          .where((event) => !state.uploadedIds.contains(event.id))
          .toList();
      for (
        var start = 0;
        start < toUpload.length;
        start += _maxEventsPerBatch
      ) {
        final batch = toUpload.skip(start).take(_maxEventsPerBatch).toList();
        for (final event in batch) {
          final payloadSize = utf8.encode(jsonEncode(event.toJson())).length;
          if (payloadSize > _maxEventPayloadBytes) {
            throw const BackendBackupFailure(statusCode: 413);
          }
        }
        final response = await session.putAuthenticatedJson(
          '/v1/advisor/backup/events',
          {'events': batch.map((event) => event.toJson()).toList()},
        );
        if (response.statusCode != 200) {
          throw BackendBackupFailure(statusCode: response.statusCode);
        }
        final data = jsonDecode(utf8.decode(response.bodyBytes));
        if (data is! Map ||
            data['accepted'] is! int ||
            data['duplicates'] is! int) {
          throw const BackendBackupFailure();
        }
        final accepted = data['accepted'] as int;
        final duplicateCount = data['duplicates'] as int;
        if (accepted < 0 ||
            duplicateCount < 0 ||
            accepted + duplicateCount != batch.length) {
          throw const BackendBackupFailure();
        }
        state.uploadedIds.addAll(batch.map((event) => event.id));
        await stateStore.write(state);
        pushed += accepted;
        duplicates += duplicateCount;
      }
      return BackendBackupSyncResult(
        pulled: pulled,
        pushed: pushed,
        duplicates: duplicates,
      );
    } on SessionException catch (error) {
      return BackendBackupSyncResult(
        pulled: pulled,
        pushed: pushed,
        duplicates: duplicates,
        error: BackendBackupFailure(cause: error),
      );
    } on BackendBackupFailure catch (error) {
      return BackendBackupSyncResult(
        pulled: pulled,
        pushed: pushed,
        duplicates: duplicates,
        error: error,
      );
    } catch (error) {
      return BackendBackupSyncResult(
        pulled: pulled,
        pushed: pushed,
        duplicates: duplicates,
        error: BackendBackupFailure(cause: error),
      );
    }
  }

  Future<void> clearCheckpoint() => stateStore.clear();

  Future<void> waitForIdle() async {
    final running = _inFlight;
    if (running != null) await running;
  }
}
