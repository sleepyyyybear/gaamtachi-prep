import 'package:flutter_test/flutter_test.dart';
import 'package:gaamtachi/l10n/tr.dart';
import 'package:gaamtachi/store/app_store.dart';

AppStore store(String pills) {
  final s = AppStore(seedDemo: false, start: DateTime(2026, 10, 23, 20, 5));
  s.drafts
    ..['pills'] = pills
    ..['testReminder'] = '1';
  s.startEvent();
  return s;
}

void main() {
  test('counts pills, not days', () {
    expect(store('12').supplyValue, '12 pills');
    expect(store('1').supplyValue, '1 pill');
  });

  test('the line under it follows how many are left', () {
    expect(store('30').supplyNote, 'Enough for now');
    expect(store('7').supplyNote, 'Refill soon');
    expect(store('1').supplyNote, 'Refill soon');
  });

  test('picking up more pills changes the note', () {
    final s = store('3');
    expect(s.supplyNote, 'Refill soon');
    s.drafts['addPills'] = '30';
    s.addPills();
    expect(s.supplyNote, 'Enough for now');
    expect(s.supplyValue, '33 pills');
  });

  test('Vietnamese', () {
    final s = store('12')..setLanguage(AppLang.vi);
    expect(s.supplyValue, '12 viên');
    expect(s.supplyNote, 'Đủ dùng lúc này');
    s.setLanguage(AppLang.en);
  });
}
