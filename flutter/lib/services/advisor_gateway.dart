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

class AdvisorReply {
  const AdvisorReply(this.text, this.citation);
  final String text;
  final String citation;
}

class AdvisorUnavailable implements Exception {
  const AdvisorUnavailable(this.reason);
  /// offline | signIn | noConsent | capReached | rejected | server | badAnswer
  final String reason;
}

abstract class AdvisorGateway {
  /// [summary] is a structured summary, never the dose log or journal.
  Future<AdvisorReply> ask({required String question, required Map<String, Object?> summary});
}

/// A gateway that can also report what it is doing while it waits ("searching", "writing", ...).
/// The stage names are fixed words from the server, never text from the question or the answer.
/// The app uses this when the gateway offers it and falls back to [AdvisorGateway.ask] otherwise.
abstract class StagedAdvisorGateway implements AdvisorGateway {
  Future<AdvisorReply> askStaged({
    required String question,
    required Map<String, Object?> summary,
    void Function(String stage)? onStage,
  });
}

class StubAdvisorGateway implements AdvisorGateway {
  const StubAdvisorGateway();

  @override
  Future<AdvisorReply> ask({
    required String question,
    required Map<String, Object?> summary,
  }) async =>
      const AdvisorReply(
        '[AI answer grounded in versioned guideline text]',
        '[guideline name · version]',
      );
}
