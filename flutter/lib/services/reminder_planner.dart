import '../domain/clinical_config.dart';
import '../domain/projection.dart';
import '../l10n/tr.dart';

enum ReminderKind { dose, doseFollowUp, injection, supply, testCheck, checkIn }

/// One local notification to schedule. Pure data, so it can be tested.
class ReminderPlan {
  const ReminderPlan({
    required this.id,
    required this.kind,
    required this.at,
    required this.title,
    this.body = '',
  });

  /// Stable, fits in 32 bits (Android requirement). Same slot gives the same id.
  final int id;
  final ReminderKind kind;
  final DateTime at;
  final String title;
  final String body;

  @override
  bool operator ==(Object other) =>
      other is ReminderPlan && other.id == id && other.at == at && other.title == title && other.body == body;

  @override
  int get hashCode => Object.hash(id, at, title, body);

  @override
  String toString() => 'ReminderPlan($kind $at "$title")';
}

/// Neutral wording by default. Nothing here names the medicine, the condition,
/// or the app's purpose. The user can replace the wording (Privacy and reminders).
const String kDefaultReminderText = 'Time to feed your pet';
const String kSupplyReminderText = 'Pet food is running low';
const String kTestReminderText = 'Time for Gaâmtachi\'s check-up';
const int kMaxReminderText = 60;

/// The "Check on me tomorrow" message. Fixed, not written by AI, and it says nothing
/// about why: it can sit on a lock screen that someone else sees.
const String kCheckInTitle = 'Gaâmtachi is thinking of you';
const String kCheckInBody = 'Come and say hi when you are ready.';

/// Turns the projection into the list of notifications that should exist.
/// The scheduler replaces whatever was scheduled before with this list, so
/// logging a dose today simply drops today's reminders from the next plan.
class ReminderPlanner {
  const ReminderPlanner(
    this.config, {
    this.horizonDays = 7,
    this.followUpDays = 2,
    this.maxPending = 40, // iOS keeps at most 64 pending notifications
    this.supplyThreshold = 7,
    this.injectionHour = 9,
    this.supplyHour = 10,
    this.testEveryDays = 90,
    this.testOverdueDays = 14,
  });

  final ClinicalConfig config;
  final int horizonDays;
  final int followUpDays;
  final int maxPending;
  final int supplyThreshold;
  final int injectionHour;
  final int supplyHour;
  final int testEveryDays;
  final int testOverdueDays;

  static int _dayKey(DateTime d) => d.year * 10000 + d.month * 100 + d.day;
  static int _id(DateTime d, ReminderKind k) => _dayKey(d) * 10 + k.index;

  /// The one-off check-in. Not tied to the schedule: it works when paused or stopped too.
  static ReminderPlan checkIn(DateTime at) => ReminderPlan(
      id: _id(at, ReminderKind.checkIn),
      kind: ReminderKind.checkIn,
      at: at,
      title: tr(kCheckInTitle),
      body: tr(kCheckInBody));

  /// Cleans user wording: trims, collapses to one line, caps the length.
  static String cleanWording(String? raw) {
    final t = (raw ?? '').replaceAll(RegExp(r'\s+'), ' ').trim();
    if (t.isEmpty) return tr(kDefaultReminderText);
    return t.length > kMaxReminderText ? t.substring(0, kMaxReminderText).trimRight() : t;
  }

  List<ReminderPlan> plan(
    Projection p,
    DateTime now, {
    String? wording,
    bool enabled = true,
  }) {
    if (!enabled || p.scheduleStatus != ScheduleStatus.active) return const [];
    final text = cleanWording(wording);
    final out = <ReminderPlan>[];

    switch (p.regimen) {
      case Regimen.daily:
        _daily(p, now, text, out);
        _supply(p, now, out);
      case Regimen.injection:
        _injection(p, now, text, out);
      case Regimen.event211:
        _testCheck(p, now, out); // no daily time; only the test reminder
      case null:
        break;
    }

    out.sort((a, b) => a.at.compareTo(b.at));
    return out.length > maxPending ? out.sublist(0, maxPending) : out;
  }

  void _daily(Projection p, DateTime now, String text, List<ReminderPlan> out) {
    // After a few days away, keep the daily reminder but stop the extra nudges.
    final away = p.lastPresenceAt != null && now.difference(p.lastPresenceAt!) >= config.awayAfter;
    for (var i = 0; i <= horizonDays; i++) {
      final due = DateTime(now.year, now.month, now.day + i, p.doseHour, p.doseMinute);
      if (p.loggedSlots.contains(Projection.day(due))) continue;
      if (due.isAfter(now)) {
        out.add(ReminderPlan(id: _id(due, ReminderKind.dose), kind: ReminderKind.dose, at: due, title: text));
      }
      final nudge = due.add(config.petAnxiousFrom);
      if (!away && i < followUpDays && nudge.isAfter(now)) {
        out.add(ReminderPlan(
            id: _id(due, ReminderKind.doseFollowUp),
            kind: ReminderKind.doseFollowUp,
            at: nudge,
            title: text));
      }
    }
  }

  void _injection(Projection p, DateTime now, String text, List<ReminderPlan> out) {
    final due = p.nextInjection;
    if (due == null || !p.remindVisit) return;
    final day = DateTime(due.year, due.month, due.day);
    for (final d in [day.subtract(const Duration(days: 1)), day]) {
      final at = DateTime(d.year, d.month, d.day, injectionHour);
      if (at.isAfter(now)) {
        out.add(ReminderPlan(id: _id(at, ReminderKind.injection), kind: ReminderKind.injection, at: at, title: text));
      }
    }
  }

  /// One reminder, about every 3 months from the start or the last test.
  /// If it is overdue it repeats daily for two weeks, then stops: no endless nagging.
  void _testCheck(Projection p, DateTime now, List<ReminderPlan> out) {
    if (!p.testReminder) return;
    final base = p.lastTestAt ?? p.scheduleStartedAt;
    if (base == null) return;
    var at = DateTime(base.year, base.month, base.day + testEveryDays, supplyHour);
    if (!at.isAfter(now)) {
      if (now.difference(at) > Duration(days: testOverdueDays)) return;
      at = DateTime(now.year, now.month, now.day, supplyHour);
      if (!at.isAfter(now)) at = at.add(const Duration(days: 1));
    } else if (at.difference(now) > Duration(days: horizonDays + 7)) {
      return; // not yet; a later plan will pick it up
    }
    out.add(ReminderPlan(
        id: _id(at, ReminderKind.testCheck), kind: ReminderKind.testCheck, at: at, title: tr(kTestReminderText)));
  }

  void _supply(Projection p, DateTime now, List<ReminderPlan> out) {
    if (p.pillsLeft <= 0 || p.pillsLeft > supplyThreshold) return;
    var at = DateTime(now.year, now.month, now.day, supplyHour);
    if (!at.isAfter(now)) at = at.add(const Duration(days: 1));
    out.add(ReminderPlan(
        id: _id(at, ReminderKind.supply), kind: ReminderKind.supply, at: at, title: tr(kSupplyReminderText)));
  }
}
