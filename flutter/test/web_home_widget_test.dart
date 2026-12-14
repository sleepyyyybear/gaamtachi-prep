import 'package:flutter_test/flutter_test.dart';
import 'package:gaamtachi/services/home_widget_service.dart';

void main() {
  test('home-screen widget operations are safe in a browser', () async {
    await HomeWidgetService.initialize();
    await HomeWidgetService.updateWidget(
      species: 'dog',
      locale: 'en',
      mood: 'happy',
    );
    await HomeWidgetService.disableWidget();
  });
}