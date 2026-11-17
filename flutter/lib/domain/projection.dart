import 'clinical_config.dart';
import 'clinical_engine.dart';
import 'clinical_timeline.dart';
import 'events.dart';

enum Regimen { daily, event211, injection }

enum ScheduleStatus { none, active, paused, stopped }

enum MissionStatus { none, active, onHold, complete }

class Reward {
  const Reward(this.label, this.coins, this.outcome);
  final String label;
  final int coins;
  final DoseOutcome? outcome;
}

/// One time coins were earned. Rebuilt from the log like everything else.
class CoinEntry {
  const CoinEntry(this.at, this.label, this.coins);
  final DateTime at;
  final String label; // an English key, translated when shown
  final int coins;
}

class MissionState {
  MissionStatus status = MissionStatus.none;

  /// 0 = nothing yet, 1 = pre-dose taken, 2 = first follow-up, 3 = second follow-up.
  int stepsDone = 0;
  bool exposureLogged = false;
}

/// Everything the UI shows is derived from the event log. Rebuilt after every
/// append (the log is tiny). Never persisted as truth.
class Projection {
  int coins = 0;

  /// Every earning, oldest first (spending is not listed: coins never go down by themselves).
  final List<CoinEntry> coinLog = <CoinEntry>[];
  int streak = 0;
  int freezes = 0;
  int together = 0; // journey: never resets
  int pillsLeft = 0;

  Regimen? regimen;
  ScheduleStatus scheduleStatus = ScheduleStatus.none;
  int doseHour = 20;
  int doseMinute = 0;
  String pillNickname = '';
  String? pillColor;
  String? pillShape;

  /// Dose slots before this moment never count as late or missed: the schedule
  /// was just set up, or its time just changed.
  DateTime? slotsFrom;
  DateTime? pausedSince;
  DateTime? nextInjection;
  bool remindVisit = true;

  /// Event-driven: remind about an HIV test about every 3 months.
  bool testReminder = false;
  DateTime? scheduleStartedAt;
  DateTime? lastTestAt;

  /// Last time the user did anything about their schedule. Drives "several days away".
  DateTime? lastPresenceAt;

  final Set<String> loggedSlots = <String>{}; // taken or skipped, by due day (yyyy-mm-dd)
  final Set<String> missedSlots = <String>{}; // closed with no log. A late log still counts.
  final Set<String> owned = <String>{};
  final Set<int> claimedGifts = <int>{};
  final List<int> pendingGifts = <int>[];
  final Set<String> checkinDays = <String>{};
  final Set<String> cardDays = <String>{};
  final Map<String, int> missionCoinsByMonth = <String, int>{};
  final MissionState mission = MissionState();
  Reward? lastReward;

  final Map<String, Object?> settings = <String, Object?>{};
  final Map<String, bool> consent = <String, bool>{};
  bool accountExists = false;
  String alias = '';
  String freezeMonth = '';
  String configVersion = '';

  static String day(DateTime d) =>
      '${d.year}-${d.month.toString().padLeft(2, '0')}-${d.day.toString().padLeft(2, '0')}';
  static String month(DateTime d) => '${d.year}-${d.month.toString().padLeft(2, '0')}';

  static Projection replay(
    Iterable<AppEvent> log, {
    required ClinicalEngine engine,
    required GameConfig game,
    ClinicalTimeline? timeline,
  }) {
    final p = Projection()..configVersion = engine.config.version;
    final removed = removedIds(log);
    for (final e in log) {
      if (removed.contains(e.id)) continue; // taken back by the person
      // Each event is judged by the settings that applied when it happened.
      _apply(p, e, timeline?.engineAt(e.occurredAt) ?? engine, game);
    }
    return p;
  }

  static void _rollMonth(Projection p, DateTime t, GameConfig g) {
    final m = month(t);
    if (m != p.freezeMonth) {
      p.freezeMonth = m;
      if (p.freezes < g.freezesPerMonth) p.freezes = g.freezesPerMonth;
    }
  }

  static void _apply(Projection p, AppEvent e, ClinicalEngine engine, GameConfig g) {
    switch (e.type) {
      case EventType.accountCreated:
        p.accountExists = true;
        p.alias = (e.get<String>('alias')) ?? '';
        break;
      case EventType.accountDeleted:
        break; // the store clears the log; nothing to project
      case EventType.scheduleStarted:
        final r = e.get<String>('regimen') ?? 'daily';
        p.regimen = Regimen.values.byName(r);
        p.scheduleStatus = ScheduleStatus.active;
        p.doseHour = (e.get<int>('hour')) ?? 20;
        p.doseMinute = (e.get<int>('minute')) ?? 0;
        p.pillsLeft = (e.get<int>('pills')) ?? p.pillsLeft;
        p.pillNickname = (e.get<String>('nickname')) ?? p.pillNickname;
        final ni = e.get<String>('nextInjection');
        if (ni != null) p.nextInjection = DateTime.parse(ni);
        p.remindVisit = e.get<bool>('remindVisit') ?? true;
        p.testReminder = e.get<bool>('testReminder') ?? false;
        p.scheduleStartedAt = e.occurredAt;
        p.slotsFrom = e.occurredAt;
        p.pillColor = e.get<String>('color');
        p.pillShape = e.get<String>('shape');
        p.lastPresenceAt = e.occurredAt;
        break;
      case EventType.schedulePaused:
        p.scheduleStatus = ScheduleStatus.paused;
        p.pausedSince = e.occurredAt;
        break;
      case EventType.scheduleResumed:
        p.scheduleStatus = ScheduleStatus.active;
        p.pausedSince = null;
        p.lastPresenceAt = e.occurredAt; // streak and journey are untouched
        break;
      case EventType.scheduleEdited:
        // Changes the details of the current schedule. Never touches the status,
        // the streak, the journey, or lastPresenceAt (an edit is not a dose).
        final h = e.get<int>('hour');
        final m = e.get<int>('minute');
        if (h != null && m != null && (h != p.doseHour || m != p.doseMinute)) {
          p.doseHour = h;
          p.doseMinute = m;
          p.slotsFrom = e.occurredAt;
        }
        p.pillNickname = e.get<String>('nickname') ?? p.pillNickname;
        if (e.payload.containsKey('color')) p.pillColor = e.get<String>('color');
        if (e.payload.containsKey('shape')) p.pillShape = e.get<String>('shape');
        p.pillsLeft = e.get<int>('pills') ?? p.pillsLeft;
        final next = e.get<String>('nextInjection');
        if (next != null) p.nextInjection = DateTime.parse(next);
        p.remindVisit = e.get<bool>('remindVisit') ?? p.remindVisit;
        p.testReminder = e.get<bool>('testReminder') ?? p.testReminder;
        break;
      case EventType.scheduleStopped:
        p.scheduleStatus = ScheduleStatus.stopped;
        p.pausedSince = null;
        break;
      case EventType.doseTaken:
        final due = DateTime.parse(e.get<String>('due')!);
        final slot = day(due);
        if (p.loggedSlots.contains(slot)) return; // one dose per slot
        p.loggedSlots.add(slot);
        p.missedSlots.remove(slot);
        _rollMonth(p, e.occurredAt, g);
        final outcome = engine.classify(due, e.occurredAt);
        int coins;
        String label;
        switch (outcome) {
          case DoseOutcome.onTime:
            p.streak += 1;
            coins = g.coinsOnTime;
            label = 'Right on time';
            break;
          case DoseOutcome.mildlyLate:
            p.streak += 1;
            coins = g.coinsMild;
            label = 'A bit late';
            break;
          case DoseOutcome.moderatelyLate:
            if (p.freezes > 0) {
              p.freezes -= 1; // a freeze keeps the streak
              p.streak += 1;
            } else {
              p.streak = 1;
            }
            coins = g.coinsModerate;
            label = 'A bit late';
            break;
          case DoseOutcome.veryLate:
            p.streak = 1; // breaks the streak, even if a freeze is available
            coins = g.coinsVeryLate;
            label = 'Late, and still counted';
            break;
        }
        p.coins += coins;
        p.together += 1;
        p.pillsLeft = p.pillsLeft > 0 ? p.pillsLeft - 1 : 0;
        p.lastPresenceAt = e.occurredAt;
        p.lastReward = Reward(label, coins, outcome);
        if (coins > 0) p.coinLog.add(CoinEntry(e.occurredAt, label, coins));
        if (g.milestoneDays.contains(p.together) && !p.claimedGifts.contains(p.together)) {
          p.pendingGifts.add(p.together);
        }
        break;
      case EventType.doseSkipped:
        final due = DateTime.parse(e.get<String>('due')!);
        final slot = day(due);
        if (p.loggedSlots.contains(slot)) return;
        p.loggedSlots.add(slot);
        p.missedSlots.remove(slot);
        p.streak = 0; // skipped and missed are identical for streaks
        p.coins += g.coinsSkip; // honesty is never the worst choice
        p.together += 1;
        p.lastPresenceAt = e.occurredAt;
        p.lastReward = Reward('Honest skip', g.coinsSkip, null);
        if (g.coinsSkip > 0) p.coinLog.add(CoinEntry(e.occurredAt, 'Honest skip', g.coinsSkip));
        break;
      case EventType.slotMissed:
        final due = DateTime.parse(e.get<String>('due')!);
        final k = day(due);
        if (!p.loggedSlots.contains(k) && p.missedSlots.add(k)) {
          p.streak = 0; // coins never go down
        }
        break;
      case EventType.missionPlanned:
        p.mission
          ..status = MissionStatus.active
          ..stepsDone = 0
          ..exposureLogged = false;
        break;
      case EventType.missionPreDoseTaken:
        if (p.mission.status == MissionStatus.active) p.mission.stepsDone = 1;
        break;
      case EventType.exposureLogged:
        if (p.mission.status != MissionStatus.active) break;
        if (e.get<bool>('preDoseOk') ?? false) {
          p.mission.exposureLogged = true;
        } else {
          p.mission.status = MissionStatus.onHold; // never improvise: go to a clinic
        }
        break;
      case EventType.missionStepTaken:
        if (p.mission.status != MissionStatus.active) break;
        p.mission.stepsDone += 1;
        if (p.mission.stepsDone >= 3) {
          p.mission.status = MissionStatus.complete;
          final m = month(e.occurredAt);
          final used = p.missionCoinsByMonth[m] ?? 0;
          final grant = (g.missionMonthlyCap - used).clamp(0, g.coinsMission).toInt();
          p.missionCoinsByMonth[m] = used + grant;
          p.coins += grant;
          p.lastReward = Reward('Mission complete', grant, null);
          if (grant > 0) p.coinLog.add(CoinEntry(e.occurredAt, 'Mission complete', grant));
        }
        break;
      case EventType.missionOffPlan:
        p.mission.status = MissionStatus.onHold;
        break;
      case EventType.supplyUpdated:
        // "added" is what was picked up; it adds to whatever is left at that point
        // in the log, so the order of events can never lose or double a pill.
        final added = e.get<int>('added');
        if (added != null && added > 0) {
          p.pillsLeft += added;
        } else {
          p.pillsLeft = (e.get<int>('pills')) ?? p.pillsLeft;
        }
        break;
      case EventType.moodCheckedIn:
        if (p.checkinDays.add(day(e.occurredAt))) {
          p.coins += g.coinsCheckin;
          if (g.coinsCheckin > 0) p.coinLog.add(CoinEntry(e.occurredAt, 'Mood check-in', g.coinsCheckin));
        }
        break;
      case EventType.learningCardRead:
        if (p.cardDays.add(day(e.occurredAt))) {
          p.coins += g.coinsCard;
          if (g.coinsCard > 0) p.coinLog.add(CoinEntry(e.occurredAt, 'Learning card', g.coinsCard));
        }
        break;
      case EventType.purchaseMade:
        final item = e.get<String>('item')!;
        final price = (e.get<int>('price')) ?? 0;
        if (!p.owned.contains(item) && p.coins >= price) {
          p.coins -= price; // coins never go negative
          p.owned.add(item);
        }
        break;
      case EventType.giftOpened:
        final d = (e.get<int>('days')) ?? 0;
        if (p.pendingGifts.remove(d)) {
          p.claimedGifts.add(d);
          p.owned.add('Gift at $d days');
          if (g.milestoneFreezeDays.contains(d)) p.freezes += 1;
        }
        break;
      case EventType.consentChanged:
        p.consent[e.get<String>('scope') ?? ''] = e.get<bool>('value') ?? false;
        break;
      case EventType.settingChanged:
        p.settings[e.get<String>('key') ?? ''] = e.payload['value'];
        break;
      case EventType.hivTestDone:
        // A test logged for an earlier day never moves the clock backwards.
        if (p.lastTestAt == null || e.occurredAt.isAfter(p.lastTestAt!)) p.lastTestAt = e.occurredAt;
        break;
      case EventType.adviceRated: // counted from the log, no effect on the projection
      case EventType.entryRemoved: // handled in replay, which skips the target
      case EventType.clinicVisit:
      case EventType.memoryWritten:
      case EventType.chatSent:
        break;
    }
  }
}
