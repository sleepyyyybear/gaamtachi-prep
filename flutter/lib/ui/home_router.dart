import 'package:material_ui/material_ui.dart';

import '../domain/home_state.dart';
import '../store/store_scope.dart';
import 'screens/home_states.dart';
import 'screens/onboarding_setup.dart';

/// Home is one route. The state resolver (domain/home_state.dart) decides
/// which Home the user sees from the event log and the clock.
class HomeRouterScreen extends StatelessWidget {
  const HomeRouterScreen({super.key});

  @override
  Widget build(BuildContext context) {
    switch (StoreScope.of(context).homeState) {
      case HomeState.firstDay:
        return const HomeNewScreen();
      case HomeState.doseDue:
        return const HomeScreen();
      case HomeState.waiting:
        return const WaitingScreen();
      case HomeState.dayMissed:
        return const HomeMissedScreen();
      case HomeState.away:
        return const HomeAwayScreen();
      case HomeState.paused:
        return const HomePausedScreen();
      case HomeState.injection:
        return const HomeInjectionScreen();
      case HomeState.eventReady:
        return const HomeEventScreen();
    }
  }
}
