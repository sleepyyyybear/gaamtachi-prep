import 'package:flutter/foundation.dart' show kIsWeb;
import 'package:material_ui/material_ui.dart';

import '../app/theme.dart';

/// Mobile first on the web. The app is designed for a phone, so on a wide browser window it
/// stays one phone-width column in the middle instead of stretching; on a phone-sized window
/// (or a real phone) it fills the screen as usual. Only the web build is affected.
class WWebFrame extends StatelessWidget {
  const WWebFrame({super.key, required this.child, this.enabled = kIsWeb});
  final Widget child;
  final bool enabled;

  /// Widest the app gets. About a large phone in portrait.
  static const double maxWidth = 480;

  @override
  Widget build(BuildContext context) {
    final mq = MediaQuery.of(context);
    if (!enabled || mq.size.width <= maxWidth) return child;
    final dark = Theme.of(context).brightness == Brightness.dark;
    return ColoredBox(
      color: dark ? Colors.black : WColors.mint,
      child: Center(
        child: ClipRect(
          child: SizedBox(
            width: maxWidth,
            child: MediaQuery(
              data: mq.copyWith(size: Size(maxWidth, mq.size.height)),
              child: child,
            ),
          ),
        ),
      ),
    );
  }
}
