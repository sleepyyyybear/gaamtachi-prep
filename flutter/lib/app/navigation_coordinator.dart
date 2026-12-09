import 'dart:async';

import 'package:flutter/widgets.dart';

import '../store/app_store.dart';
import 'routes.dart';

class NavigationCoordinator extends NavigatorObserver {
  NavigationCoordinator(this.store);

  final AppStore store;
  final List<Route<dynamic>> _routes = <Route<dynamic>>[];

  static NavigationCoordinator? maybeOf(BuildContext context) => context
      .dependOnInheritedWidgetOfExactType<NavigationCoordinatorScope>()
      ?.coordinator;

  Future<void> pushNamed(BuildContext context, String route) async {
    if (route != R.ask) await store.unloadPetResources();
    if (context.mounted) Navigator.of(context).pushNamed(route);
  }

  Future<void> maybePop(BuildContext context) async {
    final navigator = Navigator.of(context);
    if (!navigator.canPop()) return;
    final current = _routes.isEmpty ? null : _routes.last;
    if (current?.settings.name != null && _previousNamedRoute != R.ask) {
      await store.unloadPetResources();
    }
    if (context.mounted) await navigator.maybePop();
  }

  String? get _previousNamedRoute {
    var foundCurrent = false;
    for (final route in _routes.reversed) {
      if (!foundCurrent) {
        foundCurrent = true;
        continue;
      }
      final name = route.settings.name;
      if (name != null) return name;
    }
    return null;
  }

  void _insert(Route<dynamic> route, Route<dynamic>? previousRoute) {
    if (previousRoute == null) {
      _routes.add(route);
      return;
    }
    final index = _routes.indexWhere((item) => identical(item, previousRoute));
    if (index < 0) {
      _routes.add(route);
    } else {
      _routes.insert(index + 1, route);
    }
  }

  void _scheduleUnloadUnlessFaq(String? route) {
    if (route == null || route == R.ask) return;
    unawaited(Future<void>.microtask(store.unloadPetResources));
  }

  @override
  void didPush(Route<dynamic> route, Route<dynamic>? previousRoute) {
    _insert(route, previousRoute);
    _scheduleUnloadUnlessFaq(route.settings.name);
    super.didPush(route, previousRoute);
  }

  @override
  void didPop(Route<dynamic> route, Route<dynamic>? previousRoute) {
    _routes.removeWhere((item) => identical(item, route));
    if (route.settings.name != null) {
      _scheduleUnloadUnlessFaq(_topNamedRoute);
    }
    super.didPop(route, previousRoute);
  }

  @override
  void didReplace({Route<dynamic>? newRoute, Route<dynamic>? oldRoute}) {
    if (oldRoute != null) {
      final index = _routes.indexWhere((item) => identical(item, oldRoute));
      if (index >= 0) {
        if (newRoute == null) {
          _routes.removeAt(index);
        } else {
          _routes[index] = newRoute;
        }
      } else if (newRoute != null) {
        _routes.add(newRoute);
      }
    } else if (newRoute != null) {
      _routes.add(newRoute);
    }
    _scheduleUnloadUnlessFaq(newRoute?.settings.name);
    super.didReplace(newRoute: newRoute, oldRoute: oldRoute);
  }

  @override
  void didRemove(Route<dynamic> route, Route<dynamic>? previousRoute) {
    _routes.removeWhere((item) => identical(item, route));
    _scheduleUnloadUnlessFaq(_topNamedRoute);
    super.didRemove(route, previousRoute);
  }

  String? get _topNamedRoute {
    for (final route in _routes.reversed) {
      final name = route.settings.name;
      if (name != null) return name;
    }
    return null;
  }
}

class NavigationCoordinatorScope extends InheritedWidget {
  const NavigationCoordinatorScope({
    super.key,
    required this.coordinator,
    required super.child,
  });

  final NavigationCoordinator coordinator;

  @override
  bool updateShouldNotify(NavigationCoordinatorScope oldWidget) =>
      coordinator != oldWidget.coordinator;
}
