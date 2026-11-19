import 'package:material_ui/material_ui.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:gaamtachi/services/privacy_screen.dart';
import 'package:gaamtachi/store/app_store.dart';
import 'package:gaamtachi/ui/kit.dart';

Future<void> settle() => Future<void>.delayed(const Duration(milliseconds: 20));

void main() {
  group('hide the app when I leave it', () {
    test('on unless the person turned it off', () {
      final s = AppStore(seedDemo: false);
      expect(s.hideOnLeave, isTrue);
      s.setSetting('hideOnLeave', false);
      expect(s.hideOnLeave, isFalse);
      s.setSetting('hideOnLeave', true);
      expect(s.hideOnLeave, isTrue);
    });

    test('the phone is told at start, and only when the value changes', () async {
      final rec = RecordingPrivacyScreen();
      final s = AppStore(seedDemo: false, privacy: rec);
      await settle();
      expect(rec.calls, [true]);
      s.setSetting('somethingElse', 1);
      s.logHivTest();
      await settle();
      expect(rec.calls, [true]);
      s.setSetting('hideOnLeave', false);
      await settle();
      expect(rec.calls, [true, false]);
      s.setSetting('hideOnLeave', false);
      await settle();
      expect(rec.calls, [true, false]);
      s.setSetting('hideOnLeave', true);
      await settle();
      expect(rec.calls, [true, false, true]);
    });

    test('the channel version never throws when there is no native side', () async {
      TestWidgetsFlutterBinding.ensureInitialized();
      await const ChannelPrivacyScreen().setSecure(true);
    });

    testWidgets('the cover is a plain screen with no app text', (t) async {
      await t.pumpWidget(const MaterialApp(home: Scaffold(body: WPrivacyCover())));
      expect(find.byType(WPrivacyCover), findsOneWidget);
      expect(find.byType(Text), findsNothing);
    });
  });
}
