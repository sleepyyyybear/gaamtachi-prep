import 'dart:async';

/// The app never calls an AI vendor directly. It talks to a thin gateway we
/// control: checks consent, strips identifiers, retrieves cited guideline text,
/// routes to the vendor, logs events and errors but never message text.
class AdvisorCitation {
  const AdvisorCitation(this.title, this.version);
  final String title;
  final String version;

  @override
  String toString() => version.isEmpty ? title : '$title · $version';
}

class AdvisorConversationTurn {
  const AdvisorConversationTurn({required this.question, required this.answer});

  final String question;
  final String answer;

  Map<String, Object?> toJson() => {'question': question, 'answer': answer};
}

class AdvisorReply {
  const AdvisorReply(
    this.text,
    this.citation, {
    this.route = 'answer',
    this.topic,
    this.usage,
  });
  final String text;
  final String citation;
  final String route;
  final String? topic;
  final AdvisorUsage? usage;
}

class AdvisorUsage {
  const AdvisorUsage({required this.remaining, required this.total});

  final int remaining;
  final int total;
}

class AdvisorUnavailable implements Exception {
  const AdvisorUnavailable(this.reason);

  /// offline | signIn | noConsent | capReached | rejected | providerUnavailable | server | badAnswer
  final String reason;
}

abstract class AdvisorGateway {
  /// [summary] is a structured summary, never the dose log or journal.
  Future<AdvisorReply> ask({
    required String question,
    required Map<String, Object?> summary,
    List<AdvisorConversationTurn> conversation = const [],
  });
}

/// Optional rollout capability for remote Decision 1 classification.
abstract class CloudTriageAdvisorGateway {
  bool get cloudTriageEnabled;
}

/// Optional local progress capability for on-device Pet Chat only.
abstract class PetChatProgressGateway implements AdvisorGateway {
  Future<AdvisorReply> askWithProgress({
    required String question,
    required Map<String, Object?> summary,
    void Function(String stage)? onStage,
  });
}

enum AdvisorRequestAbortReason { user, timeout }

/// Cancellation state owned by one Advisor request and shared with its gateway call.
class AdvisorRequestCancellation {
  final Completer<void> _abort = Completer<void>();
  AdvisorRequestAbortReason? _reason;

  Future<void> get abortTrigger => _abort.future;
  AdvisorRequestAbortReason? get reason => _reason;
  bool get isAborted => _reason != null;
  bool get isUserCancelled => _reason == AdvisorRequestAbortReason.user;

  void cancel() => _abortWith(AdvisorRequestAbortReason.user);

  void abortForTimeout() => _abortWith(AdvisorRequestAbortReason.timeout);

  void _abortWith(AdvisorRequestAbortReason reason) {
    if (_reason != null) return;
    _reason = reason;
    _abort.complete();
  }
}

class AdvisorRequestCancelled implements Exception {
  const AdvisorRequestCancelled();
}

/// Optional capability for gateways that can abort an individual request.
/// The base gateway contracts remain usable by non-cancelable implementations.
abstract class CancellableAdvisorGateway implements AdvisorGateway {
  Future<AdvisorReply> askCancellable({
    required String question,
    required Map<String, Object?> summary,
    List<AdvisorConversationTurn> conversation = const [],
    required AdvisorRequestCancellation cancellation,
  });
}

class StubAdvisorGateway implements AdvisorGateway {
  const StubAdvisorGateway();

  @override
  Future<AdvisorReply> ask({
    required String question,
    required Map<String, Object?> summary,
    List<AdvisorConversationTurn> conversation = const [],
  }) async => const AdvisorReply(
    '[AI answer grounded in versioned guideline text]',
    '[guideline name · version]',
  );
}
