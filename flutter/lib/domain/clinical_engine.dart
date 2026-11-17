import 'clinical_config.dart';

enum DoseOutcome { onTime, mildlyLate, moderatelyLate, veryLate }

enum PetMood { happy, anxious, waiting }

/// Pure functions. No I/O. Reads config only.
class ClinicalEngine {
  const ClinicalEngine(this.config);
  final ClinicalConfig config;

  DoseOutcome classify(DateTime due, DateTime takenAt) {
    final late = takenAt.difference(due);
    if (late <= config.onTimeWindow) return DoseOutcome.onTime;
    if (late <= config.mildMax) return DoseOutcome.mildlyLate;
    if (late <= config.moderateMax) return DoseOutcome.moderatelyLate;
    return DoseOutcome.veryLate;
  }

  PetMood petMood(Duration late) {
    if (late >= config.petWaitingFrom) return PetMood.waiting;
    if (late >= config.petAnxiousFrom) return PetMood.anxious;
    return PetMood.happy;
  }

  /// Most recent scheduled instant at or before [now].
  DateTime lastDue(DateTime now, int hour, int minute) {
    var d = DateTime(now.year, now.month, now.day, hour, minute);
    if (d.isAfter(now)) d = d.subtract(const Duration(days: 1));
    return d;
  }

  /// A missed slot is any slot that is past the moderate window with no log.
  bool isMissed(DateTime due, DateTime now) =>
      now.difference(due) > config.moderateMax;

  /// 2-1-1: is the pre-dose inside the allowed window before exposure?
  /// Wording and the other two advice cases need clinician review.
  bool preDoseInWindow(DateTime preDoseAt, DateTime exposureAt) {
    final gap = exposureAt.difference(preDoseAt);
    return gap >= config.preDoseMin && gap <= config.preDoseMax;
  }
}
