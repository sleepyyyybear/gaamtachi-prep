/// Clinical rules live in versioned, signed configuration. A clinician signs
/// it off. The game layer and the AI layers can read it and never change it.
/// All numbers here are STARTING VALUES from the spec, not clinical advice.
class ClinicalConfig {
  const ClinicalConfig({
    this.version = 'placeholder-0',
    this.source = '[guideline name · version]',
    this.reviewedBy = '[reviewer]',
    this.reviewedOn = '[date]',
    this.onTimeWindow = const Duration(hours: 2),
    this.mildMax = const Duration(hours: 6),
    this.moderateMax = const Duration(hours: 12),
    this.petAnxiousFrom = const Duration(hours: 1),
    this.petWaitingFrom = const Duration(hours: 4),
    this.awayAfter = const Duration(days: 3),
    this.slotLength = const Duration(hours: 24),
    this.preDoseMin = const Duration(hours: 2),
    this.preDoseMax = const Duration(hours: 24),
    this.followUps = const [Duration(hours: 24), Duration(hours: 48)],
    this.pepWindow = const Duration(hours: 72),
    this.injectionInterval = const Duration(days: 60),
  });

  final String version;
  final String source;
  final String reviewedBy;
  final String reviewedOn;

  // Daily slot windows (game parameters, tune later).
  final Duration onTimeWindow;
  final Duration mildMax;
  final Duration moderateMax;

  // Pet mood thresholds are separate from clinical windows.
  final Duration petAnxiousFrom;
  final Duration petWaitingFrom;

  /// Gap with no log before the gentle check-in appears.
  final Duration awayAfter;
  final Duration slotLength;

  /// Default gap to the next injection visit when the clinic has not given a date.
  /// PLACEHOLDER for clinician review.
  final Duration injectionInterval;

  // 2-1-1 (clinician must confirm wording and numbers).
  final Duration preDoseMin;
  final Duration preDoseMax;
  final List<Duration> followUps;
  final Duration pepWindow;
}

/// Game parameters. Separate from clinical config on purpose.
class GameConfig {
  const GameConfig({
    this.coinsOnTime = 10,
    this.coinsMild = 4,
    this.coinsModerate = 4,
    this.coinsVeryLate = 2,
    this.coinsSkip = 2,
    this.coinsCheckin = 2,
    this.coinsCard = 2,
    this.coinsMission = 20,
    this.missionMonthlyCap = 60,
    this.freezesPerMonth = 2,
    this.milestoneDays = const [7, 14, 30, 50, 100],
    this.milestoneFreezeDays = const [7, 30, 50, 100],
  });

  final int coinsOnTime;
  final int coinsMild;
  final int coinsModerate;
  final int coinsVeryLate;
  final int coinsSkip;
  final int coinsCheckin;
  final int coinsCard;
  final int coinsMission;
  final int missionMonthlyCap;
  final int freezesPerMonth;
  final List<int> milestoneDays;
  final List<int> milestoneFreezeDays;
}


class ClinicalConfigError implements Exception {
  const ClinicalConfigError(this.message);
  final String message;
  @override
  String toString() => 'ClinicalConfigError: $message';
}

/// Limits the app enforces on ANY configuration, even a correctly signed one.
/// They keep a mistake in a published file from producing nonsense (a 5 day
/// "on time" window, or a late window longer than the day).
class ClinicalBounds {
  const ClinicalBounds._();
  static const int minOnTimeMin = 15, maxOnTimeMin = 360;
  static const int maxMildMin = 720;
  static const int maxModerateMin = 1440; // one slot
  static const int minPetMin = 5;
  static const int minAwayMin = 1440, maxAwayMin = 14 * 1440;
  static const int minPreDoseMin = 30, maxPreDoseMin = 72 * 60;
  static const int maxFollowUps = 5, maxFollowUpMin = 14 * 1440;
  static const int minPepMin = 24 * 60, maxPepMin = 168 * 60;
  static const int minInjectionMin = 14 * 1440, maxInjectionMin = 365 * 1440;
}

extension ClinicalConfigData on ClinicalConfig {
  static const List<String> _numberKeys = [
    'onTimeMinutes', 'mildMaxMinutes', 'moderateMaxMinutes', 'petAnxiousMinutes',
    'petWaitingMinutes', 'awayAfterMinutes', 'preDoseMinMinutes', 'preDoseMaxMinutes',
    'pepWindowMinutes', 'injectionIntervalMinutes',
  ];

  /// The signed form. Every number is written out so a reviewer signs exactly
  /// what the app will use.
  Map<String, Object?> toData() => {
        'source': source,
        'reviewedBy': reviewedBy,
        'reviewedOn': reviewedOn,
        'onTimeMinutes': onTimeWindow.inMinutes,
        'mildMaxMinutes': mildMax.inMinutes,
        'moderateMaxMinutes': moderateMax.inMinutes,
        'petAnxiousMinutes': petAnxiousFrom.inMinutes,
        'petWaitingMinutes': petWaitingFrom.inMinutes,
        'awayAfterMinutes': awayAfter.inMinutes,
        'preDoseMinMinutes': preDoseMin.inMinutes,
        'preDoseMaxMinutes': preDoseMax.inMinutes,
        'followUpMinutes': [for (final d in followUps) d.inMinutes],
        'pepWindowMinutes': pepWindow.inMinutes,
        'injectionIntervalMinutes': injectionInterval.inMinutes,
      };

  /// Strict. [number] is the publication number from the signature.
  /// Every field must be present, in range, and in a sensible order.
  static ClinicalConfig fromData(Map<String, Object?> d, {required int number}) {
    String text(String k) {
      final v = d[k];
      if (v is! String || v.trim().isEmpty || v.length > 200) {
        throw ClinicalConfigError('$k is missing');
      }
      return v.trim();
    }

    int mins(String k) {
      final v = d[k];
      if (v is! int) throw ClinicalConfigError('$k must be a whole number of minutes');
      return v;
    }

    void between(String k, int v, int lo, int hi) {
      if (v < lo || v > hi) throw ClinicalConfigError('$k is out of range ($lo to $hi)');
    }

    for (final k in _numberKeys) {
      mins(k);
    }
    final onTime = mins('onTimeMinutes');
    final mild = mins('mildMaxMinutes');
    final moderate = mins('moderateMaxMinutes');
    final anxious = mins('petAnxiousMinutes');
    final waiting = mins('petWaitingMinutes');
    final away = mins('awayAfterMinutes');
    final preMin = mins('preDoseMinMinutes');
    final preMax = mins('preDoseMaxMinutes');
    final pep = mins('pepWindowMinutes');
    final inj = mins('injectionIntervalMinutes');

    between('onTimeMinutes', onTime, ClinicalBounds.minOnTimeMin, ClinicalBounds.maxOnTimeMin);
    between('mildMaxMinutes', mild, onTime, ClinicalBounds.maxMildMin);
    between('moderateMaxMinutes', moderate, mild, ClinicalBounds.maxModerateMin);
    between('petAnxiousMinutes', anxious, ClinicalBounds.minPetMin, moderate);
    between('petWaitingMinutes', waiting, anxious, moderate);
    between('awayAfterMinutes', away, ClinicalBounds.minAwayMin, ClinicalBounds.maxAwayMin);
    between('preDoseMinMinutes', preMin, ClinicalBounds.minPreDoseMin, ClinicalBounds.maxPreDoseMin);
    between('preDoseMaxMinutes', preMax, preMin, ClinicalBounds.maxPreDoseMin);
    between('pepWindowMinutes', pep, ClinicalBounds.minPepMin, ClinicalBounds.maxPepMin);
    between('injectionIntervalMinutes', inj, ClinicalBounds.minInjectionMin, ClinicalBounds.maxInjectionMin);

    final fu = d['followUpMinutes'];
    if (fu is! List || fu.isEmpty || fu.length > ClinicalBounds.maxFollowUps) {
      throw const ClinicalConfigError('followUpMinutes needs 1 to 5 values');
    }
    final follow = <Duration>[];
    var last = 0;
    for (final v in fu) {
      if (v is! int || v <= last || v > ClinicalBounds.maxFollowUpMin) {
        throw const ClinicalConfigError('followUpMinutes must rise and stay within 14 days');
      }
      last = v;
      follow.add(Duration(minutes: v));
    }

    return ClinicalConfig(
      version: 'v$number',
      source: text('source'),
      reviewedBy: text('reviewedBy'),
      reviewedOn: text('reviewedOn'),
      onTimeWindow: Duration(minutes: onTime),
      mildMax: Duration(minutes: mild),
      moderateMax: Duration(minutes: moderate),
      petAnxiousFrom: Duration(minutes: anxious),
      petWaitingFrom: Duration(minutes: waiting),
      awayAfter: Duration(minutes: away),
      preDoseMin: Duration(minutes: preMin),
      preDoseMax: Duration(minutes: preMax),
      followUps: follow,
      pepWindow: Duration(minutes: pep),
      injectionInterval: Duration(minutes: inj),
    );
  }
}
