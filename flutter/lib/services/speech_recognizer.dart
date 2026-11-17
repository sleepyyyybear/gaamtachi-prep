import 'dart:async';

import 'package:speech_to_text/speech_to_text.dart' as stt;

/// Where voice input stands.
enum VoiceStatus { idle, starting, listening, denied, unavailable, error }

/// What the recognizer heard: the best guess plus the other guesses, so the safety
/// check can look at all of them and not only the top one.
class VoiceResult {
  const VoiceResult(this.text, {this.alternates = const [], this.isFinal = false});
  final String text;
  final List<String> alternates;
  final bool isFinal;
}

/// Speech to text, on the phone only.
///
/// The sound never leaves the phone and is never stored. If the phone cannot recognise
/// the chosen language on its own, the answer is [VoiceStatus.unavailable] and the person
/// types instead: there is no quiet fallback to an online service.
abstract class SpeechRecognizer {
  /// Starts listening. Returns [VoiceStatus.listening] when it worked, or why it did not.
  Future<VoiceStatus> start({
    required String locale,
    required void Function(VoiceResult) onResult,
    required void Function(VoiceStatus) onStatus,
  });

  /// Stops and delivers what was heard as a final result.
  Future<void> stop();

  /// Stops and throws away what was heard.
  Future<void> cancel();
}

class NoopSpeechRecognizer implements SpeechRecognizer {
  const NoopSpeechRecognizer();
  @override
  Future<VoiceStatus> start({
    required String locale,
    required void Function(VoiceResult) onResult,
    required void Function(VoiceStatus) onStatus,
  }) async =>
      VoiceStatus.unavailable;
  @override
  Future<void> stop() async {}
  @override
  Future<void> cancel() async {}
}

/// For tests: the test decides what is heard and when.
class ScriptedSpeechRecognizer implements SpeechRecognizer {
  ScriptedSpeechRecognizer({this.startsAs = VoiceStatus.listening});

  VoiceStatus startsAs;
  String? locale;
  int starts = 0;
  int stops = 0;
  int cancels = 0;
  bool listening = false;
  VoiceResult? onStop; // what stop() delivers
  void Function(VoiceResult)? _onResult;
  void Function(VoiceStatus)? _onStatus;

  @override
  Future<VoiceStatus> start({
    required String locale,
    required void Function(VoiceResult) onResult,
    required void Function(VoiceStatus) onStatus,
  }) async {
    starts++;
    this.locale = locale;
    _onResult = onResult;
    _onStatus = onStatus;
    listening = startsAs == VoiceStatus.listening;
    return startsAs;
  }

  void hear(String text, {List<String> alternates = const [], bool isFinal = false}) =>
      _onResult?.call(VoiceResult(text, alternates: alternates, isFinal: isFinal));

  void fail(VoiceStatus s) => _onStatus?.call(s);

  @override
  Future<void> stop() async {
    stops++;
    listening = false;
    final r = onStop;
    if (r != null) _onResult?.call(r);
  }

  @override
  Future<void> cancel() async {
    cancels++;
    listening = false;
  }
}

/// The real thing, using the `speech_to_text` package (Android and iOS system recognisers).
/// Kept in this one file so the rest of the app never touches the package.
class SpeechToTextRecognizer implements SpeechRecognizer {
  SpeechToTextRecognizer({stt.SpeechToText? engine}) : _stt = engine ?? stt.SpeechToText();

  final stt.SpeechToText _stt;
  bool _ready = false;
  void Function(VoiceStatus)? _onStatus;

  @override
  Future<VoiceStatus> start({
    required String locale,
    required void Function(VoiceResult) onResult,
    required void Function(VoiceStatus) onStatus,
  }) async {
    _onStatus = onStatus;
    try {
      // Asks for the microphone (and speech recognition on iOS) the first time.
      _ready = await _stt.initialize(
        onError: (e) => _onStatus?.call(_isMissingLanguage(e.errorMsg) ? VoiceStatus.unavailable : VoiceStatus.error),
      );
      if (!_ready) return await _stt.hasPermission ? VoiceStatus.unavailable : VoiceStatus.denied;

      // Only on-device recognition is accepted. Match the locale the phone really has.
      final locales = await _stt.locales();
      final wanted = _match(locales.map((l) => l.localeId).toList(), locale);
      if (wanted == null) return VoiceStatus.unavailable;

      await _stt.listen(
        listenOptions: stt.SpeechListenOptions(
          onDevice: true,
          partialResults: true,
          cancelOnError: true,
          listenMode: stt.ListenMode.dictation,
          localeId: wanted,
          listenFor: const Duration(seconds: 30),
          pauseFor: const Duration(seconds: 3),
        ),
        onResult: (r) => onResult(VoiceResult(
          r.recognizedWords,
          alternates: [for (final a in r.alternates) a.recognizedWords],
          isFinal: r.finalResult,
        )),
      );
      return VoiceStatus.listening;
    } catch (_) {
      return VoiceStatus.error;
    }
  }

  static bool _isMissingLanguage(String msg) =>
      msg.contains('language_unavailable') || msg.contains('language_not_supported') || msg.contains('network');

  /// "vi_VN" matches "vi_VN" or "vi-VN"; otherwise any locale with the same language.
  static String? _match(List<String> available, String locale) {
    String norm(String s) => s.replaceAll('-', '_').toLowerCase();
    final want = norm(locale);
    for (final a in available) {
      if (norm(a) == want) return a;
    }
    final lang = want.split('_').first;
    for (final a in available) {
      if (norm(a).split('_').first == lang) return a;
    }
    return null;
  }

  @override
  Future<void> stop() async {
    try {
      await _stt.stop();
    } catch (_) {}
  }

  @override
  Future<void> cancel() async {
    try {
      await _stt.cancel();
    } catch (_) {}
  }
}
