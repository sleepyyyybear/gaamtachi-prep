import 'clinical_engine.dart';
import 'projection.dart';

/// Home is a pure function of (schedule, regimen, slot state, gap since last
/// log). The UI never decides this itself.
enum HomeState {
  firstDay,
  doseDue, // includes "upcoming" and "already logged"
  waiting, // late: the pet waits with a bag
  dayMissed,
  away, // several days with no log: gentle check-in
  paused,
  injection,
  eventReady,
}

HomeState resolveHome(Projection p, DateTime now, ClinicalEngine engine) {
  switch (p.scheduleStatus) {
    case ScheduleStatus.none:
    case ScheduleStatus.stopped:
      return HomeState.firstDay;
    case ScheduleStatus.paused:
      return HomeState.paused;
    case ScheduleStatus.active:
      break;
  }
  switch (p.regimen) {
    case Regimen.injection:
      return HomeState.injection;
    case Regimen.event211:
      return HomeState.eventReady;
    case Regimen.daily:
    case null:
      break;
  }
  final cfg = engine.config;
  final last = p.lastPresenceAt;
  if (last != null && now.difference(last) >= cfg.awayAfter) return HomeState.away;

  final due = engine.lastDue(now, p.doseHour, p.doseMinute);
  if (p.loggedSlots.contains(Projection.day(due))) return HomeState.doseDue;
  // A slot that came before the schedule was set up is not late: the person
  // just started. Show the next dose as upcoming instead of "missed".
  final from = p.slotsFrom;
  if (from != null && due.isBefore(from)) return HomeState.doseDue;
  final elapsed = now.difference(due);
  if (elapsed <= cfg.petWaitingFrom) return HomeState.doseDue;
  if (elapsed <= cfg.moderateMax) return HomeState.waiting;
  return HomeState.dayMissed;
}
