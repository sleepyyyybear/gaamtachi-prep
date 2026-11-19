import 'package:material_ui/material_ui.dart';

import '../domain/projection.dart';
import '../store/store_scope.dart';
import 'screens/schedule.dart';

/// "My PrEP" is one route. A paused schedule shows the paused page, anything
/// else shows the normal one.
class MyPrEPRouterScreen extends StatelessWidget {
  const MyPrEPRouterScreen({super.key});

  @override
  Widget build(BuildContext context) =>
      StoreScope.of(context).p.scheduleStatus == ScheduleStatus.paused
          ? const MyPrEPPausedScreen()
          : const MyPrEPScreen();
}
