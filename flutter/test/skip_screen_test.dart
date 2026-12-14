import 'package:material_ui/material_ui.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:gaamtachi/l10n/l10n.dart';
import 'package:gaamtachi/store/app_store.dart';
import 'package:gaamtachi/ui/kit.dart';
import 'package:gaamtachi/ui/screens/dose_flow.dart';

Widget _host(AppStore s) {
  L10n.lang = AppLang.en;
  return StoreScope(
    store: s,
    child: LangScope(
      lang: AppLang.en,
      child: const MaterialApp(home: SkipScreen()),
    ),
  );
}

void main() {
  testWidgets('selecting a reason on the honest skip screen works', (t) async {
    final s = AppStore(seedDemo: false);
    await t.pumpWidget(_host(s));

    await t.tap(find.text('Side effects'));
    await t.pump();

    expect(s.drafts['skipReason'], 'Side effects');
  });
}