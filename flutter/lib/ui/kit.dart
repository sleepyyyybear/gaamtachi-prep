// Wireframe kit: small widgets shared by every screen. Layout and style only.
// Behaviour goes through the store (StoreScope) as events.
import 'dart:async';

import 'package:material_ui/material_ui.dart';
import 'package:flutter/services.dart';

import '../app/routes.dart';
import '../app/navigation_coordinator.dart';
import '../app/theme.dart';
import '../l10n/l10n.dart';
import '../content/help_topics.dart';
import '../domain/clinic.dart';
import '../domain/history.dart';
import '../domain/projection.dart';
import '../services/pin_guard.dart';
import 'pet.dart';
import '../services/speech_recognizer.dart';
import '../store/app_store.dart';
import '../store/store_scope.dart';

export '../app/theme.dart' show WColors;
export '../store/app_store.dart' show kStay;
export '../store/store_scope.dart';
export 'pet.dart';
export 'web_frame.dart';
export 'shop.dart';
export 'companion.dart';
export 'star_game.dart';
export 'backup_widgets.dart';

/// An interaction handler. Return a route to navigate there, [kStay] to stay,
/// or null to use the widget's `to`.
typedef WAct = String? Function(BuildContext context);

/// Sentinel route meaning "go back".
const String kBack = '<back>';

bool _dark(BuildContext c) => Theme.of(c).brightness == Brightness.dark;
Color _ink(BuildContext c) => _dark(c) ? WColors.darkInk : WColors.ink;
Color _quiet(BuildContext c) => _dark(c) ? WColors.darkQuiet : WColors.quiet;
Color _card(BuildContext c) => _dark(c) ? WColors.darkCard : Colors.white;
Color _accent(BuildContext c) => _dark(c) ? WColors.darkAccent : WColors.green;
Color _line(BuildContext c) => _dark(c) ? WColors.darkLine : WColors.line;

void wGo(BuildContext context, String? route) {
  if (route == null || route == kStay) return;
  final coordinator = NavigationCoordinator.maybeOf(context);
  if (route == kBack) {
    if (coordinator == null) {
      Navigator.of(context).maybePop();
    } else {
      unawaited(coordinator.maybePop(context));
    }
  } else if (coordinator != null) {
    unawaited(coordinator.pushNamed(context, route));
  } else {
    Navigator.of(context).pushNamed(route);
  }
}

/// Run the interaction (which appends events), then navigate.
void wSnack(BuildContext context, String message) => ScaffoldMessenger.of(
  context,
).showSnackBar(SnackBar(content: Text(tr(message))));

void _run(BuildContext context, WAct? act, String? to) {
  final r = act?.call(context);
  wGo(context, r ?? to);
}

// ---- scaffold --------------------------------------------------------------

class WScaffold extends StatelessWidget {
  const WScaffold({
    super.key,
    required this.title,
    required this.children,
    this.back = true,
    this.nav,
    this.help = false,
    this.bottom = const <Widget>[],
  });

  final String title;
  final List<Widget> children;
  final bool back;
  final int? nav; // 0 Home, 1 Gaâmtachi, 2 Check-in, 3 Settings
  final bool help;
  final List<Widget> bottom; // pinned above the nav bar

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      appBar: AppBar(
        automaticallyImplyLeading: false,
        leading: back ? BackButton(onPressed: () => wGo(context, kBack)) : null,
        title: Text(context.tr(title)),
        actions: [
          if (help)
            Padding(
              padding: const EdgeInsets.only(right: 12),
              child: OutlinedButton(
                style: OutlinedButton.styleFrom(
                  minimumSize: const Size(0, 44),
                  shape: const StadiumBorder(),
                  foregroundColor: _accent(context),
                  side: BorderSide(color: _accent(context), width: 2),
                ),
                onPressed: () => wGo(context, R.help),
                child: Text(context.tr('I need help')),
              ),
            ),
        ],
      ),
      body: SafeArea(
        child: Column(
          children: [
            Expanded(
              child: ListView(
                padding: const EdgeInsets.fromLTRB(
                  WSpace.page,
                  8,
                  WSpace.page,
                  20,
                ),
                children: [
                  for (final c in children)
                    Padding(
                      padding: const EdgeInsets.only(bottom: WSpace.gap),
                      child: c,
                    ),
                ],
              ),
            ),
            if (bottom.isNotEmpty)
              Padding(
                padding: const EdgeInsets.fromLTRB(
                  WSpace.page,
                  0,
                  WSpace.page,
                  12,
                ),
                child: Column(
                  children: [
                    for (final b in bottom)
                      Padding(padding: const EdgeInsets.only(top: 8), child: b),
                  ],
                ),
              ),
          ],
        ),
      ),
      bottomNavigationBar: nav == null ? null : WBottomNav(index: nav!),
    );
  }
}

class WBottomNav extends StatelessWidget {
  const WBottomNav({super.key, required this.index});
  final int index;

  static const List<String> _routes = [
    R.home,
    R.petRoom,
    R.checkin,
    R.settings,
  ];

  @override
  Widget build(BuildContext context) {
    return NavigationBar(
      selectedIndex: index,
      onDestinationSelected: (i) => wGo(context, _routes[i]),
      destinations: [
        NavigationDestination(
          icon: const Icon(Icons.home_outlined),
          label: context.tr('Home'),
        ),
        NavigationDestination(
          icon: const Icon(Icons.pets_outlined),
          label: 'Gaâmtachi',
        ),
        NavigationDestination(
          icon: const Icon(Icons.favorite_border),
          label: context.tr('Check-in'),
        ),
        NavigationDestination(
          icon: const Icon(Icons.tune),
          label: context.tr('Settings'),
        ),
      ],
    );
  }
}

// ---- text ---------------------------------------------------------------

class WH extends StatelessWidget {
  const WH(this.text, {super.key});
  final String text;
  @override
  Widget build(BuildContext context) => Text(
    context.tr(text),
    style: TextStyle(
      fontSize: WText.h,
      fontWeight: FontWeight.w800,
      height: 1.2,
      color: _ink(context),
    ),
  );
}

class WP extends StatelessWidget {
  const WP(this.text, {super.key});
  final String text;
  @override
  Widget build(BuildContext context) => Text(
    context.tr(text),
    style: TextStyle(fontSize: WText.body, height: 1.45, color: _ink(context)),
  );
}

class WS extends StatelessWidget {
  const WS(this.text, {super.key});
  final String text;
  @override
  Widget build(BuildContext context) => Text(
    context.tr(text),
    style: TextStyle(
      fontSize: WText.small,
      height: 1.4,
      color: _quiet(context),
    ),
  );
}

class WBubble extends StatelessWidget {
  const WBubble(this.text, {super.key});
  final String text;
  @override
  Widget build(BuildContext context) => Center(
    child: Container(
      padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 10),
      decoration: BoxDecoration(
        color: _card(context),
        borderRadius: BorderRadius.circular(18),
        border: Border.all(color: _line(context), width: 2),
      ),
      child: Text(
        context.tr(text),
        textAlign: TextAlign.center,
        style: TextStyle(
          fontSize: WText.body,
          fontWeight: FontWeight.w700,
          color: _ink(context),
        ),
      ),
    ),
  );
}

// ---- containers ---------------------------------------------------------

/// tone: null | good | warn | info
class WCard extends StatelessWidget {
  const WCard({super.key, required this.children, this.tone});
  final List<Widget> children;
  final String? tone;

  @override
  Widget build(BuildContext context) {
    Color bg = _card(context);
    if (tone == 'good') bg = WColors.goodSurfaceFor(context);
    if (tone == 'warn') bg = WColors.warnSurfaceFor(context);
    if (tone == 'info') bg = WColors.infoSurfaceFor(context);
    return Container(
      width: double.infinity,
      padding: const EdgeInsets.all(16),
      decoration: BoxDecoration(
        color: bg,
        borderRadius: BorderRadius.circular(WRadius.card),
      ),
      child: DefaultTextStyle.merge(
        style: TextStyle(color: _ink(context)),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            for (var i = 0; i < children.length; i++)
              Padding(
                padding: EdgeInsets.only(top: i == 0 ? 0 : 10),
                child: children[i],
              ),
          ],
        ),
      ),
    );
  }
}

class WNote extends StatelessWidget {
  const WNote(this.text, {super.key, this.tone = 'info'});
  final String text;
  final String tone; // info | warn | good | review
  @override
  Widget build(BuildContext context) {
    final bg = tone == 'warn' || tone == 'review'
        ? WColors.warnSurfaceFor(context)
        : tone == 'good'
        ? WColors.goodSurfaceFor(context)
        : WColors.infoSurfaceFor(context);
    return Container(
      padding: const EdgeInsets.all(12),
      decoration: BoxDecoration(
        color: bg,
        borderRadius: BorderRadius.circular(WRadius.row),
      ),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Icon(
            tone == 'review' ? Icons.rate_review_outlined : Icons.info_outline,
            size: 20,
            color: _ink(context),
          ),
          const SizedBox(width: 10),
          Expanded(
            child: Text(
              context.tr(text),
              style: TextStyle(
                fontSize: WText.small,
                height: 1.4,
                color: _ink(context),
              ),
            ),
          ),
        ],
      ),
    );
  }
}

class WStat {
  const WStat(this.value, this.label, this.sub);
  final String value;
  final String label;
  final String sub;
}

class WStats extends StatelessWidget {
  const WStats(this.stats, {super.key});
  final List<WStat> stats;
  @override
  Widget build(BuildContext context) => Row(
    children: [
      for (var i = 0; i < stats.length; i++) ...[
        if (i > 0) const SizedBox(width: 10),
        Expanded(
          child: Container(
            padding: const EdgeInsets.all(12),
            decoration: BoxDecoration(
              color: i == 1 && stats.length == 3
                  ? WColors.goodSurfaceFor(context)
                  : _card(context),
              borderRadius: BorderRadius.circular(18),
            ),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  context.tr(stats[i].value),
                  style: TextStyle(
                    fontSize: 20,
                    fontWeight: FontWeight.w800,
                    color: i == 1 && stats.length == 3
                        ? _ink(context)
                        : _ink(context),
                  ),
                ),
                Text(
                  context.tr(stats[i].label),
                  style: TextStyle(
                    fontSize: 13,
                    fontWeight: FontWeight.w700,
                    color: i == 1 && stats.length == 3
                        ? WColors.selectedInkFor(context)
                        : _quiet(context),
                  ),
                ),
                Text(
                  context.tr(stats[i].sub),
                  style: TextStyle(
                    fontSize: 12,
                    color: i == 1 && stats.length == 3
                        ? WColors.selectedInkFor(context)
                        : _quiet(context),
                  ),
                ),
              ],
            ),
          ),
        ),
      ],
    ],
  );
}

// ---- actions ------------------------------------------------------------

class WBtn extends StatelessWidget {
  const WBtn(this.label, {super.key, this.to, this.act, this.primary = false});
  final String label;
  final String? to;
  final WAct? act;
  final bool primary;
  @override
  Widget build(BuildContext context) {
    final child = Text(context.tr(label), textAlign: TextAlign.center);
    return SizedBox(
      width: double.infinity,
      child: primary
          ? FilledButton(onPressed: () => _run(context, act, to), child: child)
          : OutlinedButton(
              onPressed: () => _run(context, act, to),
              child: child,
            ),
    );
  }
}

class WLink extends StatelessWidget {
  const WLink(this.label, {super.key, this.to, this.act});
  final String label;
  final String? to;
  final WAct? act;
  @override
  Widget build(BuildContext context) => Center(
    child: TextButton(
      style: TextButton.styleFrom(minimumSize: const Size(0, 44)),
      onPressed: () => _run(context, act, to),
      child: Text(
        context.tr(label),
        style: const TextStyle(fontWeight: FontWeight.w800),
      ),
    ),
  );
}

/// Demo-only shortcut (jumps the clock, resets, switches internet). Not product UI.
class WProto extends StatelessWidget {
  const WProto(this.label, {super.key, this.to, this.act});
  final String label;
  final String? to;
  final WAct? act;
  @override
  Widget build(BuildContext context) {
    if (!(StoreScope.maybeOf(context)?.prototype ?? true)) {
      return const SizedBox.shrink();
    }
    return _build(context);
  }

  Widget _build(BuildContext context) => Center(
    child: TextButton(
      style: TextButton.styleFrom(
        minimumSize: const Size(0, 32),
        foregroundColor: _quiet(context),
        shape: StadiumBorder(side: BorderSide(color: _line(context))),
        textStyle: const TextStyle(fontSize: 12),
      ),
      onPressed: () => _run(context, act, to),
      child: Text(context.tr(label)),
    ),
  );
}

class WCoin extends StatelessWidget {
  const WCoin(this.text, {super.key, this.to, this.act});
  final String text;
  final String? to;
  final WAct? act;
  @override
  Widget build(BuildContext context) => InkWell(
    borderRadius: BorderRadius.circular(WRadius.row),
    onTap: (to == null && act == null) ? null : () => _run(context, act, to),
    child: Container(
      constraints: const BoxConstraints(minHeight: 48),
      padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 12),
      decoration: BoxDecoration(
        color: WColors.warnSurfaceFor(context),
        borderRadius: BorderRadius.circular(WRadius.row),
      ),
      child: Row(
        children: [
          const Icon(Icons.monetization_on, color: WColors.coin),
          const SizedBox(width: 8),
          Expanded(
            child: Text(
              context.tr(text),
              style: TextStyle(
                fontWeight: FontWeight.w800,
                color: WColors.warnInkFor(context),
              ),
            ),
          ),
        ],
      ),
    ),
  );
}

// ---- selection ------------------------------------------------------------

/// With [draft], the choice is kept in the form (store.drafts) as the label text.
class WChips extends StatelessWidget {
  const WChips(this.labels, {super.key, this.selected = 0, this.draft});
  final List<String> labels;
  final int selected;
  final String? draft;
  @override
  Widget build(BuildContext context) {
    final s = draft == null ? null : StoreScope.of(context);
    var sel = selected;
    if (s != null && s.drafts[draft!] != null) {
      sel = labels.indexOf(s.drafts[draft!]!);
    }
    return Wrap(
      spacing: 8,
      runSpacing: 8,
      children: [
        for (var i = 0; i < labels.length; i++)
          ChoiceChip(
            label: Text(context.tr(labels[i])),
            selected: i == sel,
            onSelected: s == null
                ? (_) {}
                : (_) {
                    s.drafts[draft!] = labels[i];
                    s.touch();
                  },
          ),
      ],
    );
  }
}

class WTabs extends StatelessWidget {
  const WTabs(
    this.labels, {
    super.key,
    this.index = 0,
    this.routes = const <String?>[],
    this.icons = const <IconData>[],
    this.onSelected,
  });
  final List<String> labels;
  final int index;
  final List<String?> routes;
  final List<IconData> icons;
  final ValueChanged<int>? onSelected;

  Widget _label(BuildContext context, int i) {
    final hasIcon = i < icons.length;
    final label = Text(
      context.tr(labels[i]),
      maxLines: 1,
      softWrap: false,
      style: hasIcon ? const TextStyle(fontSize: 13) : null,
    );
    if (!hasIcon) {
      return FittedBox(fit: BoxFit.scaleDown, child: label);
    }
    return Column(
      mainAxisSize: MainAxisSize.min,
      children: [Icon(icons[i], size: 18), const SizedBox(height: 2), label],
    );
  }

  @override
  Widget build(BuildContext context) => Row(
    children: [
      for (var i = 0; i < labels.length; i++)
        Expanded(
          child: Padding(
            padding: const EdgeInsets.symmetric(horizontal: 3),
            child: i == index
                ? FilledButton(
                    style: FilledButton.styleFrom(
                      minimumSize: Size(0, icons.isEmpty ? 44 : 52),
                      padding: icons.isEmpty ? null : EdgeInsets.zero,
                    ),
                    onPressed: () {},
                    child: _label(context, i),
                  )
                : OutlinedButton(
                    style: OutlinedButton.styleFrom(
                      minimumSize: Size(0, icons.isEmpty ? 44 : 52),
                      padding: icons.isEmpty ? null : EdgeInsets.zero,
                    ),
                    onPressed: i < routes.length && routes[i] != null
                        ? () => wGo(context, routes[i])
                        : onSelected == null
                        ? null
                        : () => onSelected!(i),
                    child: _label(context, i),
                  ),
          ),
        ),
    ],
  );
}

/// [draft] stores the typed value in the store's form drafts (e.g. 'alias').
class WField extends StatefulWidget {
  const WField(
    this.label, {
    super.key,
    this.hint = '',
    this.obscure = false,
    this.lines = 1,
    this.enabled = true,
    this.numeric = false,
    this.draft,
  });
  final String label;
  final String hint;
  final bool obscure;
  final int lines;
  final bool enabled;
  final bool numeric;
  final String? draft;
  @override
  State<WField> createState() => _WFieldState();
}

/// Starts with whatever the form already holds under [draft], so an edit screen
/// opens filled in.
class _WFieldState extends State<WField> {
  TextEditingController? _c;

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    _c ??= TextEditingController(
      text: widget.draft == null
          ? null
          : StoreScope.maybeOf(context)?.drafts[widget.draft!],
    );
  }

  @override
  void dispose() {
    _c?.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => TextField(
    controller: _c,
    keyboardType: widget.numeric ? TextInputType.number : null,
    inputFormatters: widget.numeric
        ? [FilteringTextInputFormatter.digitsOnly]
        : null,
    obscureText: widget.obscure,
    minLines: widget.lines,
    maxLines: widget.lines,
    enabled: widget.enabled,
    onChanged: widget.draft == null
        ? null
        : (v) => StoreScope.maybeOf(context)?.drafts[widget.draft!] = v,
    decoration: InputDecoration(
      labelText: context.tr(widget.label),
      hintText: context.tr(widget.hint),
      border: const OutlineInputBorder(),
      filled: true,
      fillColor: _card(context),
    ),
  );
}

/// With [setting], the value lives in the event log (settingChanged event).
class WSwitch extends StatefulWidget {
  const WSwitch(
    this.label, {
    super.key,
    this.on = false,
    this.sub,
    this.setting,
    this.draft,
  });
  final String label;
  final bool on;
  final String? sub;
  final String? setting;

  /// Keeps the value in the form ('1' or '0') instead of the settings.
  final String? draft;
  @override
  State<WSwitch> createState() => _WSwitchState();
}

class _WSwitchState extends State<WSwitch> {
  late bool _on = widget.on;
  @override
  Widget build(BuildContext context) {
    final store = widget.setting == null ? null : StoreScope.maybeOf(context);
    final form = widget.draft == null ? null : StoreScope.of(context);
    final value = form != null
        ? (form.drafts[widget.draft!] ?? (widget.on ? '1' : '0')) == '1'
        : store == null
        ? _on
        : (store.p.settings[widget.setting!] as bool? ?? widget.on);
    return Material(
      color: _card(context),
      borderRadius: BorderRadius.circular(WRadius.row),
      child: SwitchListTile(
        value: value,
        onChanged: (v) {
          if (form != null) {
            form.drafts[widget.draft!] = v ? '1' : '0';
            form.touch();
          } else if (store != null) {
            store.setSetting(widget.setting!, v);
          } else {
            setState(() => _on = v);
          }
        },
        title: Text(
          context.tr(widget.label),
          style: const TextStyle(fontWeight: FontWeight.w700),
        ),
        subtitle: widget.sub == null ? null : Text(context.tr(widget.sub!)),
      ),
    );
  }
}

/// With [draft], the tick is kept in the form ('1' or '0').
class WCheck extends StatefulWidget {
  const WCheck(this.label, {super.key, this.on = false, this.draft});
  final String label;
  final bool on;
  final String? draft;
  @override
  State<WCheck> createState() => _WCheckState();
}

class _WCheckState extends State<WCheck> {
  late bool _on = widget.on;
  @override
  Widget build(BuildContext context) {
    final form = widget.draft == null ? null : StoreScope.of(context);
    final value = form != null
        ? (form.drafts[widget.draft!] ?? (widget.on ? '1' : '0')) == '1'
        : _on;
    return CheckboxListTile(
      value: value,
      onChanged: (v) {
        if (form != null) {
          form.drafts[widget.draft!] = (v ?? false) ? '1' : '0';
          form.touch();
        } else {
          setState(() => _on = v ?? false);
        }
      },
      controlAffinity: ListTileControlAffinity.leading,
      title: Text(context.tr(widget.label)),
      contentPadding: EdgeInsets.zero,
    );
  }
}

/// With [group] and [value], the choice is kept in the form: tapping sets
/// drafts[group] = value. [selected] is the default when nothing was chosen yet.
class WRadio extends StatelessWidget {
  const WRadio(
    this.label, {
    super.key,
    this.selected = false,
    this.sub,
    this.group,
    this.value,
  });
  final String label;
  final bool selected;
  final String? sub;
  final String? group;
  final String? value;
  @override
  Widget build(BuildContext context) {
    final s = group == null ? null : StoreScope.of(context);
    final chosen = s?.drafts[group!];
    final on = s == null
        ? selected
        : (chosen == null ? selected : chosen == value);
    return Material(
      color: on ? WColors.goodSurfaceFor(context) : _card(context),
      shape: RoundedRectangleBorder(
        borderRadius: BorderRadius.circular(WRadius.row),
        side: BorderSide(
          color: on ? _accent(context) : _line(context),
          width: 2,
        ),
      ),
      child: ListTile(
        onTap: s == null
            ? null
            : () {
                s.drafts[group!] = value!;
                s.touch();
              },
        leading: Icon(
          on ? Icons.radio_button_checked : Icons.radio_button_off,
          color: on ? _accent(context) : _quiet(context),
        ),
        title: Text(
          context.tr(label),
          style: TextStyle(
            fontWeight: FontWeight.w800,
            color: on ? WColors.selectedInkFor(context) : _ink(context),
          ),
        ),
        subtitle: sub == null ? null : Text(context.tr(sub!)),
      ),
    );
  }
}

class WRow extends StatelessWidget {
  const WRow(this.title, {super.key, this.sub, this.trail, this.to, this.act});
  final String title;
  final String? sub;
  final String? trail;
  final String? to;
  final WAct? act;
  @override
  Widget build(BuildContext context) {
    final tappable = to != null || act != null;
    return Material(
      color: _card(context),
      borderRadius: BorderRadius.circular(WRadius.row),
      child: ListTile(
        onTap: tappable ? () => _run(context, act, to) : null,
        title: Text(
          context.tr(title),
          style: const TextStyle(fontWeight: FontWeight.w700),
        ),
        subtitle: sub == null ? null : Text(context.tr(sub!)),
        trailing: trail != null
            ? Text(
                context.tr(trail!),
                style: const TextStyle(fontWeight: FontWeight.w800),
              )
            : (tappable ? const Icon(Icons.chevron_right) : null),
      ),
    );
  }
}

class WBar extends StatelessWidget {
  const WBar(this.label, this.value, {super.key, this.trail = ''});
  final String label;
  final double value;
  final String trail;
  @override
  Widget build(BuildContext context) => Column(
    crossAxisAlignment: CrossAxisAlignment.start,
    children: [
      Row(
        mainAxisAlignment: MainAxisAlignment.spaceBetween,
        children: [
          Text(
            context.tr(label),
            style: const TextStyle(fontWeight: FontWeight.w700),
          ),
          Text(context.tr(trail)),
        ],
      ),
      const SizedBox(height: 6),
      LinearProgressIndicator(
        value: value.clamp(0.0, 1.0).toDouble(),
        minHeight: 10,
        borderRadius: BorderRadius.circular(8),
      ),
    ],
  );
}

class WStep {
  const WStep(this.title, this.sub, this.state);
  final String title;
  final String sub;
  final String state; // done | now | todo
}

class WSteps extends StatelessWidget {
  const WSteps(this.steps, {super.key});
  final List<WStep> steps;
  @override
  Widget build(BuildContext context) => Column(
    children: [
      for (final s in steps)
        Padding(
          padding: const EdgeInsets.only(bottom: 14),
          child: Row(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Icon(
                s.state == 'done'
                    ? Icons.check_circle
                    : s.state == 'now'
                    ? Icons.radio_button_checked
                    : Icons.radio_button_unchecked,
                color: s.state == 'todo' ? _quiet(context) : _accent(context),
              ),
              const SizedBox(width: 12),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      context.tr(s.title),
                      style: TextStyle(
                        fontSize: 17,
                        fontWeight: FontWeight.w800,
                        color: _ink(context),
                      ),
                    ),
                    Text(
                      context.tr(s.sub),
                      style: TextStyle(color: _quiet(context)),
                    ),
                  ],
                ),
              ),
            ],
          ),
        ),
    ],
  );
}

/// 2-1-1 mission steps, drawn from the mission projection.
class WMissionSteps extends StatelessWidget {
  const WMissionSteps({super.key});
  @override
  Widget build(BuildContext context) {
    final m = StoreScope.of(context).p.mission;
    String st(bool done, bool now) => done ? 'done' : (now ? 'now' : 'todo');
    final pre = m.stepsDone >= 1;
    final f1 = m.stepsDone >= 2;
    final f2 = m.stepsDone >= 3;
    return WSteps([
      WStep(
        'Pre-dose · 2 pills',
        pre ? 'Taken' : 'Take 2 pills 2 to 24 hours before',
        st(pre, !pre),
      ),
      WStep(
        'Exposure logged',
        m.exposureLogged ? 'Logged' : 'Log it below when it happens',
        st(m.exposureLogged, pre && !m.exposureLogged),
      ),
      WStep(
        'Next: 1 pill',
        f1 ? 'Taken' : '24 hours after the pre-dose',
        st(f1, pre && !f1),
      ),
      WStep(
        'Then: 1 pill',
        f2 ? 'Taken' : '48 hours after the pre-dose',
        st(f2, f1 && !f2),
      ),
      WStep(
        'Mission complete',
        m.status == MissionStatus.complete
            ? 'Done'
            : 'Finish every step correctly to earn coins',
        st(m.status == MissionStatus.complete, false),
      ),
    ]);
  }
}

// ---- chat -----------------------------------------------------------------

class WMsg {
  const WMsg(this.who, this.text, {this.advisorLoading = false});
  final String who; // pet | me | ai
  final String text;
  final bool advisorLoading;
}

class WChat extends StatelessWidget {
  const WChat(this.messages, {super.key});
  final List<WMsg> messages;
  @override
  Widget build(BuildContext context) => Column(
    children: [
      for (final m in messages)
        Align(
          alignment: m.who == 'me'
              ? Alignment.centerRight
              : Alignment.centerLeft,
          child: Container(
            margin: const EdgeInsets.only(bottom: 8),
            padding: const EdgeInsets.all(12),
            constraints: const BoxConstraints(maxWidth: 290),
            decoration: BoxDecoration(
              color: m.who == 'me'
                  ? WColors.goodSurfaceFor(context)
                  : m.who == 'ai'
                  ? WColors.infoSurfaceFor(context)
                  : _card(context),
              borderRadius: BorderRadius.circular(16),
            ),
            child: m.advisorLoading
                ? const _WAdvisorLoadingText()
                : Text(
                    m.who == 'me' ? m.text : context.tr(m.text),
                    style: TextStyle(color: _ink(context)),
                  ),
          ),
        ),
    ],
  );
}

/// Chat messages from the store. channel: 'pet' or 'ai'.
class WChatLive extends StatelessWidget {
  const WChatLive(this.channel, {super.key});
  final String channel;
  @override
  Widget build(BuildContext context) {
    final s = StoreScope.of(context);
    final list = channel == 'ai' ? s.aiChat : s.petChat;
    return WChat([
      for (var index = 0; index < list.length; index++)
        WMsg(
          list[index].who,
          list[index].text,
          advisorLoading:
              channel == 'ai' &&
              list[index].who == 'ai' &&
              s.advisorBusy &&
              index == list.length - 1,
        ),
    ]);
  }
}

class _WAdvisorLoadingText extends StatefulWidget {
  const _WAdvisorLoadingText();

  @override
  State<_WAdvisorLoadingText> createState() => _WAdvisorLoadingTextState();
}

class _WAdvisorLoadingTextState extends State<_WAdvisorLoadingText> {
  Timer? _timer;
  int _periods = 0;

  @override
  void initState() {
    super.initState();
    _timer = Timer.periodic(const Duration(milliseconds: 450), (_) {
      setState(() => _periods = (_periods + 1) % 5);
    });
  }

  @override
  void dispose() {
    _timer?.cancel();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => Semantics(
    label: context.tr('Thinking'),
    liveRegion: true,
    child: ExcludeSemantics(
      child: Text(
        '${context.tr('Thinking')}${List.filled(_periods, '.').join()}',
        style: TextStyle(color: _ink(context)),
      ),
    ),
  );
}

/// Text box + mic + send. Mic sits left of Send. Sending runs the safety
/// router first (pet channel). Voice results land in the box, never auto-send.
class WInputBar extends StatefulWidget {
  const WInputBar(
    this.hint, {
    super.key,
    this.mic = true,
    this.enabled = true,
    this.channel = 'pet',
    this.modeEmoji,
    this.modeTooltip,
    this.onModePressed,
  });
  final String hint;
  final bool mic;
  final bool enabled;
  final String channel; // pet | ai
  final String? modeEmoji;
  final String? modeTooltip;
  final VoidCallback? onModePressed;
  @override
  State<WInputBar> createState() => _WInputBarState();
}

class _WInputBarState extends State<WInputBar> {
  final TextEditingController _c = TextEditingController();

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    final s = StoreScope.maybeOf(context);
    if (s != null && s.transcript.isNotEmpty) {
      _c.text = s.transcript;
      s.transcript = '';
    }
  }

  @override
  void dispose() {
    _c.dispose();
    super.dispose();
  }

  void _send() {
    final s = StoreScope.of(context);
    final text = _c.text;
    _c.clear();
    if (widget.channel == 'ai') {
      s.sendAdvisor(text).then((route) {
        if (mounted) wGo(context, route);
      });
    } else {
      wGo(context, s.sendPet(text));
    }
  }

  @override
  Widget build(BuildContext context) {
    final s = StoreScope.of(context);
    final canCancel = widget.channel == 'ai' && s.advisorCanCancel;
    final advisorBusy = widget.channel == 'ai' && s.advisorBusy;
    return Row(
      children: [
        if (widget.modeEmoji != null)
          IconButton(
            tooltip: context.tr(widget.modeTooltip ?? 'Switch chat model'),
            onPressed: widget.onModePressed,
            icon: Text(widget.modeEmoji!, style: const TextStyle(fontSize: 22)),
          )
        else if (widget.mic)
          IconButton(
            tooltip: context.tr('Voice input'),
            onPressed: widget.enabled
                ? () => wGo(context, R.askListening)
                : null,
            icon: const Icon(Icons.mic_none),
          ),
        Expanded(
          child: TextField(
            controller: _c,
            enabled: widget.enabled,
            onSubmitted: (_) => _send(),
            decoration: InputDecoration(
              hintText: context.tr(widget.hint),
              border: const OutlineInputBorder(),
              isDense: true,
            ),
          ),
        ),
        IconButton(
          tooltip: context.tr(canCancel ? 'Cancel request' : 'Send'),
          onPressed: canCancel
              ? s.cancelAdvisor
              : widget.enabled && !advisorBusy
              ? _send
              : null,
          icon: Icon(canCancel ? Icons.stop : Icons.send),
        ),
      ],
    );
  }
}

/// Listening bar. Stop puts the transcript in the chat box and goes back.
class WListening extends StatefulWidget {
  const WListening({super.key});
  @override
  State<WListening> createState() => _WListeningState();
}

class _WListeningState extends State<WListening> {
  AppStore? _s;
  bool _closing = false;

  @override
  void initState() {
    super.initState();
    // Start after the first frame so the store is not changed during build.
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (mounted) StoreScope.of(context).startListening();
    });
  }

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    _s = StoreScope.of(context);
  }

  @override
  void dispose() {
    // Leaving the screen any way at all closes the mic. Words not yet in the box are dropped.
    _s?.cancelListening(notify: false);
    super.dispose();
  }

  void _close() {
    if (_closing) return;
    _closing = true;
    wGo(context, kBack);
  }

  String _message(AppStore s) {
    switch (s.voiceStatus) {
      case VoiceStatus.starting:
        return context.tr('Getting ready…');
      case VoiceStatus.listening:
        return s.voiceText.isEmpty ? context.tr('Listening…') : s.voiceText;
      case VoiceStatus.denied:
        return context.tr(
          'The microphone is off for this app. You can turn it on in your phone settings, or type instead.',
        );
      case VoiceStatus.unavailable:
        return context.tr(
          'Voice needs a speech pack on your phone for this language. You can type instead.',
        );
      case VoiceStatus.error:
        return context.tr(
          'I could not hear that. You can try again or type instead.',
        );
      case VoiceStatus.idle:
        return context.tr('Done.');
    }
  }

  @override
  Widget build(BuildContext context) {
    final s = StoreScope.of(context);
    if (s.voiceFinished) {
      WidgetsBinding.instance.addPostFrameCallback(
        (_) => mounted ? _close() : null,
      );
    }
    final on = s.voiceStatus == VoiceStatus.listening;
    final failed =
        s.voiceStatus == VoiceStatus.denied ||
        s.voiceStatus == VoiceStatus.unavailable ||
        s.voiceStatus == VoiceStatus.error;
    return Container(
      padding: const EdgeInsets.all(12),
      decoration: BoxDecoration(
        color: WColors.goodSurfaceFor(context),
        borderRadius: BorderRadius.circular(WRadius.row),
      ),
      child: Row(
        children: [
          IconButton(
            onPressed: () async {
              await s.cancelListening();
              _close();
            },
            icon: const Icon(Icons.close),
            tooltip: context.tr('Cancel'),
          ),
          Expanded(
            child: Text(
              on && s.voiceText.isEmpty
                  ? '${_message(s)}  ▂▄▆▅▃▂▄▆'
                  : _message(s),
              textAlign: TextAlign.center,
              style: TextStyle(
                fontWeight: FontWeight.w800,
                color: WColors.selectedInkFor(context),
              ),
            ),
          ),
          if (failed)
            TextButton(
              onPressed: _close,
              child: Text(context.tr('Type instead')),
            )
          else
            IconButton(
              onPressed: on ? () => s.stopListening() : null,
              icon: const Icon(Icons.stop_circle),
              tooltip: context.tr('Stop'),
            ),
        ],
      ),
    );
  }
}

// ---- grid ---------------------------------------------------------------

class WItem {
  const WItem(this.name, this.price);
  final String name;
  final String price;
}

/// Shop grid. Tapping a tile selects it in the store.
class WGrid extends StatelessWidget {
  const WGrid(this.items, {super.key, this.columns = 3});
  final List<WItem> items;
  final int columns;
  @override
  Widget build(BuildContext context) {
    final s = StoreScope.maybeOf(context);
    return GridView.count(
      crossAxisCount: columns,
      shrinkWrap: true,
      physics: const NeverScrollableScrollPhysics(),
      mainAxisSpacing: 10,
      crossAxisSpacing: 10,
      children: [
        for (final i in items)
          InkWell(
            borderRadius: BorderRadius.circular(WRadius.row),
            onTap: s == null
                ? null
                : () => s.selectItem(i.name, int.tryParse(i.price) ?? 0),
            child: Container(
              decoration: BoxDecoration(
                color: _card(context),
                borderRadius: BorderRadius.circular(WRadius.row),
                border: Border.all(
                  color: s != null && s.selectedItem == i.name
                      ? _accent(context)
                      : Colors.transparent,
                  width: 2,
                ),
              ),
              child: Column(
                mainAxisAlignment: MainAxisAlignment.center,
                children: [
                  Icon(
                    s != null && s.p.owned.contains(i.name)
                        ? Icons.check_circle
                        : Icons.image_outlined,
                    size: 32,
                  ),
                  const SizedBox(height: 6),
                  Text(
                    context.tr(i.name),
                    style: const TextStyle(fontWeight: FontWeight.w700),
                  ),
                  Text(
                    context.tr('{n} coins', {'n': i.price}),
                    style: const TextStyle(fontSize: 12),
                  ),
                ],
              ),
            ),
          ),
      ],
    );
  }
}

class WGap extends StatelessWidget {
  const WGap([this.h = 12, Key? key]) : super(key: key);
  final double h;
  @override
  Widget build(BuildContext context) => SizedBox(height: h);
}

// ---- clinic list --------------------------------------------------------------

/// The fixed clinic list from the store: works offline, no search, no location.
class WClinicList extends StatelessWidget {
  const WClinicList({super.key});

  static const Map<ClinicService, String> _label = {
    ClinicService.pep: 'PEP',
    ClinicService.prep: 'PrEP',
    ClinicService.hivTest: 'HIV test',
  };

  @override
  Widget build(BuildContext context) {
    final s = StoreScope.of(context);
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        WS(s.clinicsNote),
        if (s.clinicsStale) ...[
          const WGap(8),
          WNote(
            'This list may be out of date. Call the hotline to check.',
            tone: 'warn',
          ),
        ],
        for (final c in s.clinicList) ...[
          const WGap(12),
          WCard(
            children: [
              WH(c.name),
              WS('${c.district} · ${c.hours}'),
              WChips([
                for (final x in ClinicService.values)
                  if (c.services.contains(x)) _label[x]!,
              ], selected: -1),
              WBtn(
                tr('Call {phone}', {'phone': c.phone}),
                act: (ctx) {
                  StoreScope.of(ctx).callClinic(c.id);
                  return kStay;
                },
              ),
            ],
          ),
        ],
      ],
    );
  }
}

/// The Help card. Opens on the topic the safety router picked (or the first
/// topic when the person just tapped Help); the chips switch topic by hand.
/// Fixed text from [kHelpTopics]. Calling needs one tap and logs nothing.
class WHelpCard extends StatefulWidget {
  const WHelpCard({super.key});
  @override
  State<WHelpCard> createState() => _WHelpCardState();
}

class _WHelpCardState extends State<WHelpCard> {
  String? _id;

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    _id ??=
        StoreScope.of(context).takePendingHelpTopic() ?? kHelpTopics.first.id;
  }

  @override
  Widget build(BuildContext context) {
    final s = StoreScope.of(context);
    final t = helpTopicById(_id);
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Wrap(
          spacing: 8,
          runSpacing: 8,
          children: [
            for (final x in kHelpTopics)
              ChoiceChip(
                label: Text(context.tr(x.chip)),
                selected: x.id == t.id,
                onSelected: (_) => setState(() => _id = x.id),
              ),
          ],
        ),
        const WGap(12),
        WCard(
          children: [
            WH(t.title),
            WP(t.body),
            if (t.next != null) WNote(t.next!, tone: 'good'),
            if (t.emergency)
              WBtn(
                tr('Call emergency services · {n}', {'n': kEmergencyNumber}),
                primary: t.id != 'exposure',
                act: (c) {
                  StoreScope.of(c).callEmergency();
                  return kStay;
                },
              ),
            WBtn(
              tr('Call the hotline · {n}', {'n': s.hotlineNumber}),
              primary: !t.emergency,
              act: (c) {
                StoreScope.of(c).callHotline();
                return kStay;
              },
            ),
            if (t.clinics) WBtn('Open the clinic list', to: R.clinicList),
            if (t.hide)
              WBtn(
                'Hide the health screens',
                act: (c) {
                  StoreScope.of(c).enterPetOnly();
                  return kStay;
                },
              ),
          ],
        ),
      ],
    );
  }
}

/// "My history and settings": which clinical settings are in force, the clinic list,
/// past HIV tests and pill pickups. Read-only: it only shows what the log already holds.
class WMyData extends StatelessWidget {
  const WMyData({super.key});

  static const int _show = 10;

  @override
  Widget build(BuildContext context) {
    final s = StoreScope.of(context);
    final cfg = s.configInfo;
    final dir = s.directory;
    final tests = s.testHistory;
    final pickups = s.pickupHistory;

    List<Widget> list(
      List<HistoryItem> items,
      String empty,
      String Function(HistoryItem) line, {
      bool pills = false,
    }) => [
      if (items.isEmpty) WS(context.tr(empty)),
      for (final i in items.take(_show))
        _WEntryRow(item: i, text: line(i), pills: pills),
      if (items.length > _show)
        WS(context.tr('and {n} earlier', {'n': items.length - _show})),
    ];

    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        WCard(
          children: [
            WS(context.tr('Clinical settings in force')),
            WH(cfg.builtIn ? context.tr('Built-in settings') : cfg.version),
            if (cfg.builtIn)
              WNote(
                context.tr(
                  'These are the settings the app came with. A clinician has not signed them off yet.',
                ),
                tone: 'warn',
              )
            else ...[
              WP(
                context.tr('Started on this phone: {d}', {
                  'd': s.formatDateY(cfg.startedOn!),
                }),
              ),
              WS(context.tr('Source: {x}', {'x': cfg.source})),
              WS(
                context.tr('Reviewed by {who} on {d}', {
                  'who': cfg.reviewedBy,
                  'd': cfg.reviewedOn,
                }),
              ),
            ],
            if (cfg.next != null)
              WS(
                context.tr('Next: {v}, from {d}', {
                  'v': cfg.next!,
                  'd': s.formatDateY(cfg.nextStarts!),
                }),
              ),
            WS(
              context.tr(
                'New settings only count from the day they arrive. Doses you already logged keep the rules they were judged by.',
              ),
            ),
          ],
        ),
        const WGap(12),
        WCard(
          children: [
            WS(context.tr('Clinic list')),
            WH(
              dir.isPlaceholder
                  ? context.tr('Built-in list')
                  : context.tr('Version {n}', {'n': dir.version}),
            ),
            WP(s.clinicsNote),
            if (dir.isPlaceholder)
              WNote(
                context.tr(
                  'This is the built-in list, taken from each clinic website. Call before you go: hours and numbers change. A checked list arrives with an update.',
                ),
                tone: 'warn',
              ),
          ],
        ),
        const WGap(12),
        WCard(
          children: [
            WS(context.tr('HIV tests you logged')),
            ...list(
              tests,
              'No tests logged yet.',
              (i) => s.formatDateY(i.date),
            ),
            WBtn(
              context.tr('I had an HIV test'),
              act: (c) => StoreScope.of(c).beginLogTest(),
            ),
          ],
        ),
        const WGap(12),
        WCard(
          children: [
            WS(context.tr('Pill pickups you logged')),
            ...list(
              pickups,
              'No pickups logged yet.',
              (i) => context.tr('{d} · +{n} pills', {
                'd': s.formatDateY(i.date),
                'n': i.pills ?? 0,
              }),
              pills: true,
            ),
            WBtn(
              context.tr('I picked up more pills'),
              act: (c) => StoreScope.of(c).beginAddPills(),
            ),
          ],
        ),
        const WGap(12),
        WS(
          context.tr(
            'Only dates and counts are kept. Test results are never asked for or stored.',
          ),
        ),
        WS(
          context.tr(
            'Logged something by mistake? Take it back, then log the right one.',
          ),
        ),
      ],
    );
  }
}

/// One history line with "Take back". Asks once before doing it.
class _WEntryRow extends StatefulWidget {
  const _WEntryRow({
    required this.item,
    required this.text,
    required this.pills,
  });
  final HistoryItem item;
  final String text;
  final bool pills;
  @override
  State<_WEntryRow> createState() => _WEntryRowState();
}

class _WEntryRowState extends State<_WEntryRow> {
  bool _asking = false;

  @override
  Widget build(BuildContext context) {
    final s = StoreScope.of(context);
    if (!_asking) {
      return Row(
        children: [
          Expanded(child: WP(widget.text)),
          TextButton(
            onPressed: () => setState(() => _asking = true),
            child: Text(context.tr('Take back')),
          ),
        ],
      );
    }
    final after = widget.pills ? s.pillsAfterRemoving(widget.item.id) : null;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        WP(widget.text),
        WS(
          after == null
              ? context.tr('Take this back? It will no longer count.')
              : context.tr('Take this back? You would have {n} pills left.', {
                  'n': after,
                }),
        ),
        Row(
          children: [
            TextButton(
              onPressed: () {
                setState(() => _asking = false);
                s.removeEntry(widget.item.id);
              },
              child: Text(context.tr('Yes, take back')),
            ),
            TextButton(
              onPressed: () => setState(() => _asking = false),
              child: Text(context.tr('Keep it')),
            ),
          ],
        ),
      ],
    );
  }
}

/// A plain screen drawn over the app while it is not in front, so the system's
/// app-switcher picture shows nothing. Nothing about the app is on it.
class WPrivacyCover extends StatelessWidget {
  const WPrivacyCover({super.key});
  @override
  Widget build(BuildContext context) => ColoredBox(
    color: Theme.of(context).scaffoldBackgroundColor,
    child: SizedBox.expand(
      child: Center(child: Icon(Icons.pets, size: 64, color: _accent(context))),
    ),
  );
}

/// Language choice. Names are shown in their own language and never translated.
class WLanguagePicker extends StatelessWidget {
  const WLanguagePicker({super.key});
  @override
  Widget build(BuildContext context) {
    final s = StoreScope.of(context);
    Widget tile(AppLang l, String name) {
      final on = s.lang == l;
      return Padding(
        padding: const EdgeInsets.only(bottom: 10),
        child: Material(
          color: on ? WColors.goodSurfaceFor(context) : _card(context),
          shape: RoundedRectangleBorder(
            borderRadius: BorderRadius.circular(WRadius.row),
            side: BorderSide(
              color: on ? _accent(context) : _line(context),
              width: 2,
            ),
          ),
          child: ListTile(
            onTap: () => s.setLanguage(l),
            leading: Icon(
              on ? Icons.radio_button_checked : Icons.radio_button_off,
              color: on ? _accent(context) : _quiet(context),
            ),
            title: Text(
              name,
              style: TextStyle(
                fontWeight: FontWeight.w800,
                color: on ? WColors.selectedInkFor(context) : _ink(context),
              ),
            ),
          ),
        ),
      );
    }

    return Column(
      children: [tile(AppLang.en, 'English'), tile(AppLang.vi, 'Tiếng Việt')],
    );
  }
}

/// Appearance choice. The selected mode is shown with a checked radio icon.
class WAppearancePicker extends StatelessWidget {
  const WAppearancePicker({super.key});

  @override
  Widget build(BuildContext context) {
    final s = StoreScope.of(context);
    Widget tile(AppearanceMode mode, String label) {
      final on = s.appearanceMode == mode;
      return Padding(
        padding: const EdgeInsets.only(bottom: 10),
        child: Material(
          color: on ? WColors.goodSurfaceFor(context) : _card(context),
          shape: RoundedRectangleBorder(
            borderRadius: BorderRadius.circular(WRadius.row),
            side: BorderSide(
              color: on ? _accent(context) : _line(context),
              width: 2,
            ),
          ),
          child: ListTile(
            onTap: () => s.setAppearanceMode(mode),
            leading: Icon(
              on ? Icons.radio_button_checked : Icons.radio_button_off,
              color: on ? _accent(context) : _quiet(context),
            ),
            title: Text(
              context.tr(label),
              style: TextStyle(
                fontWeight: FontWeight.w800,
                color: on ? WColors.selectedInkFor(context) : _ink(context),
              ),
            ),
          ),
        ),
      );
    }

    return Column(
      children: [
        tile(AppearanceMode.system, 'System'),
        tile(AppearanceMode.light, 'Light'),
        tile(AppearanceMode.dark, 'Dark'),
      ],
    );
  }
}

// ---- time and date pickers ------------------------------------------------------

String _two(int n) => n.toString().padLeft(2, '0');

/// Tap to pick a time. Stores "HH:mm" (24-hour) in drafts[draft]; shows it the
/// way the phone's locale writes times.
class WTimeField extends StatelessWidget {
  const WTimeField(
    this.label, {
    super.key,
    required this.draft,
    this.initial = '20:00',
  });
  final String label;
  final String draft;
  final String initial;
  @override
  Widget build(BuildContext context) {
    final s = StoreScope.of(context);
    final raw = s.drafts[draft] ?? initial;
    final m = RegExp(r'^(\d{1,2}):(\d{2})$').firstMatch(raw);
    final t = TimeOfDay(hour: int.parse(m![1]!), minute: int.parse(m[2]!));
    return InkWell(
      borderRadius: BorderRadius.circular(WRadius.row),
      onTap: () async {
        final picked = await showTimePicker(context: context, initialTime: t);
        if (picked != null) {
          s.drafts[draft] = '${_two(picked.hour)}:${_two(picked.minute)}';
          s.touch();
        }
      },
      child: InputDecorator(
        decoration: InputDecoration(
          labelText: context.tr(label),
          border: const OutlineInputBorder(),
          filled: true,
          fillColor: _card(context),
          suffixIcon: const Icon(Icons.schedule),
        ),
        child: Text(MaterialLocalizations.of(context).formatTimeOfDay(t)),
      ),
    );
  }
}

/// Tap to pick a date. Stores "yyyy-mm-dd" in drafts[draft]. [future] limits the
/// choice to today and after; otherwise to today and before.
class WDateField extends StatelessWidget {
  const WDateField(
    this.label, {
    super.key,
    required this.draft,
    this.future = false,
  });
  final String label;
  final String draft;
  final bool future;
  @override
  Widget build(BuildContext context) {
    final s = StoreScope.of(context);
    final raw = s.drafts[draft];
    final m = raw == null
        ? null
        : RegExp(r'^(\d{4})-(\d{2})-(\d{2})$').firstMatch(raw);
    final chosen = m == null
        ? null
        : DateTime(int.parse(m[1]!), int.parse(m[2]!), int.parse(m[3]!));
    final today = DateTime(s.now.year, s.now.month, s.now.day);
    return InkWell(
      borderRadius: BorderRadius.circular(WRadius.row),
      onTap: () async {
        final picked = await showDatePicker(
          context: context,
          initialDate: chosen ?? today,
          firstDate: future
              ? today
              : DateTime(today.year - 2, today.month, today.day),
          lastDate: future
              ? DateTime(today.year + 1, today.month, today.day)
              : today,
        );
        if (picked != null) {
          s.drafts[draft] =
              '${picked.year}-${_two(picked.month)}-${_two(picked.day)}';
          s.touch();
        }
      },
      child: InputDecorator(
        decoration: InputDecoration(
          labelText: context.tr(label),
          border: const OutlineInputBorder(),
          filled: true,
          fillColor: _card(context),
          suffixIcon: const Icon(Icons.calendar_today),
        ),
        child: Text(
          chosen == null
              ? context.tr('Choose a date')
              : MaterialLocalizations.of(context).formatMediumDate(chosen),
        ),
      ),
    );
  }
}

// ---- PIN lock ------------------------------------------------------------------

Widget _pinField(
  BuildContext context,
  TextEditingController c,
  String label, {
  void Function(String)? onSubmit,
}) => TextField(
  controller: c,
  obscureText: true,
  keyboardType: TextInputType.number,
  inputFormatters: [
    FilteringTextInputFormatter.digitsOnly,
    LengthLimitingTextInputFormatter(PinGuard.maxLength),
  ],
  decoration: InputDecoration(
    labelText: context.tr(label),
    border: const OutlineInputBorder(),
  ),
  onSubmitted: onSubmit,
  autocorrect: false,
  enableSuggestions: false,
);

/// Covers the whole app until the PIN is entered. It has its own Overlay because it sits
/// above the app's navigator. The two help calls work from here, without the PIN.
class WLockScreen extends StatefulWidget {
  const WLockScreen({super.key, required this.onErased});

  /// Called after "Erase this phone", so the app can go back to the first screen.
  final VoidCallback onErased;

  @override
  State<WLockScreen> createState() => _WLockScreenState();
}

class _WLockScreenState extends State<WLockScreen> {
  // Made once: an Overlay reads its entries only at start, and entries are not rebuilt per frame.
  late final OverlayEntry _entry = OverlayEntry(
    builder: (_) => _LockBody(onErased: widget.onErased),
  );

  @override
  Widget build(BuildContext context) => Overlay(initialEntries: [_entry]);
}

class _LockBody extends StatefulWidget {
  const _LockBody({required this.onErased});
  final VoidCallback onErased;
  @override
  State<_LockBody> createState() => _LockBodyState();
}

class _LockBodyState extends State<_LockBody> {
  final _pin = TextEditingController();
  String? _msg;
  bool _busy = false;
  bool _forgot = false;
  Duration _wait = Duration.zero;
  Timer? _tick;

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addPostFrameCallback((_) => _refreshWait());
  }

  @override
  void dispose() {
    _tick?.cancel();
    _pin.dispose();
    super.dispose();
  }

  Future<void> _refreshWait() async {
    if (!mounted) return;
    final w = await StoreScope.of(context).pinWaitLeft();
    if (!mounted) return;
    setState(() => _wait = w);
    _tick?.cancel();
    if (w > Duration.zero) {
      _tick = Timer.periodic(const Duration(seconds: 1), (_) {
        if (!mounted) return;
        final left = _wait - const Duration(seconds: 1);
        if (left <= Duration.zero) {
          _tick?.cancel();
          setState(() {
            _wait = Duration.zero;
            _msg = null;
          });
        } else {
          setState(() => _wait = left);
        }
      });
    }
  }

  Future<void> _submit() async {
    if (_busy || _wait > Duration.zero || _pin.text.isEmpty) return;
    final s = StoreScope.of(context);
    setState(() => _busy = true);
    final m = await s.unlock(_pin.text);
    if (!mounted) return;
    _pin.clear();
    setState(() {
      _busy = false;
      _msg = m;
    });
    if (m != null) await _refreshWait();
  }

  @override
  Widget build(BuildContext context) {
    final s = StoreScope.of(context);
    return Scaffold(
      backgroundColor: Theme.of(context).scaffoldBackgroundColor,
      body: SafeArea(
        child: Center(
          child: SingleChildScrollView(
            padding: const EdgeInsets.all(24),
            child: ConstrainedBox(
              constraints: const BoxConstraints(maxWidth: 420),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  Text(
                    context.tr('Enter your PIN'),
                    textAlign: TextAlign.center,
                    style: TextStyle(
                      fontSize: 24,
                      fontWeight: FontWeight.w800,
                      color: _ink(context),
                    ),
                  ),
                  const SizedBox(height: 16),
                  _pinField(context, _pin, 'PIN', onSubmit: (_) => _submit()),
                  const SizedBox(height: 8),
                  if (_wait > Duration.zero)
                    Text(
                      context.tr('Too many tries. Try again in {s} seconds.', {
                        's': _wait.inSeconds + 1,
                      }),
                      style: TextStyle(
                        color: WColors.warnInkFor(context),
                        fontWeight: FontWeight.w700,
                      ),
                    )
                  else if (_msg != null)
                    Text(
                      _msg!,
                      style: TextStyle(
                        color: WColors.warnInkFor(context),
                        fontWeight: FontWeight.w700,
                      ),
                    ),
                  const SizedBox(height: 12),
                  FilledButton(
                    onPressed: _busy || _wait > Duration.zero ? null : _submit,
                    child: Text(context.tr('Unlock')),
                  ),
                  const SizedBox(height: 28),
                  if (!_forgot)
                    TextButton(
                      onPressed: () => setState(() => _forgot = true),
                      child: Text(context.tr('I forgot my PIN')),
                    )
                  else
                    WCard(
                      children: [
                        WP(
                          context.tr(
                            s.backupAvailable
                                ? 'You can erase the data on this phone and start again. Your online backup is not touched: you can restore it later with your backup key.'
                                : 'You can erase the data on this phone and start again. Your progress on this phone will be removed and cloud backup is unavailable in this build.',
                          ),
                        ),
                        WBtn(
                          'Erase this phone and start again',
                          act: (_) {
                            s.eraseThisPhoneAfterUpload().then(
                              (_) => widget.onErased(),
                            );
                            return kStay;
                          },
                        ),
                        WBtn(
                          'Keep my data',
                          primary: false,
                          act: (_) {
                            setState(() => _forgot = false);
                            return kStay;
                          },
                        ),
                      ],
                    ),
                  const SizedBox(height: 20),
                  Text(
                    context.tr('Need help now?'),
                    style: TextStyle(
                      fontWeight: FontWeight.w800,
                      color: _ink(context),
                    ),
                  ),
                  const SizedBox(height: 8),
                  OutlinedButton(
                    onPressed: s.callEmergency,
                    child: Text(
                      tr('Call emergency services · {n}', {
                        'n': kEmergencyNumber,
                      }),
                    ),
                  ),
                  const SizedBox(height: 8),
                  OutlinedButton(
                    onPressed: s.callHotline,
                    child: Text(
                      tr('Call the hotline · {n}', {'n': s.hotlineNumber}),
                    ),
                  ),
                ],
              ),
            ),
          ),
        ),
      ),
    );
  }
}

/// Settings for the PIN: turn on, change, turn off. The fields are not kept anywhere
/// once the screen closes.
class WPinSettings extends StatefulWidget {
  const WPinSettings({super.key});
  @override
  State<WPinSettings> createState() => _WPinSettingsState();
}

class _WPinSettingsState extends State<WPinSettings> {
  final _cur = TextEditingController();
  final _new = TextEditingController();
  final _rep = TextEditingController();
  String? _msg;
  bool _changing = false;
  bool _petSetup = false;

  @override
  void dispose() {
    _cur.dispose();
    _new.dispose();
    _rep.dispose();
    super.dispose();
  }

  void _clear() {
    _cur.clear();
    _new.clear();
    _rep.clear();
  }

  Future<void> _turnOn(BuildContext c) async {
    final m = await StoreScope.of(c).setPin(_new.text, _rep.text);
    if (!mounted) return;
    setState(() => _msg = m);
    if (m == null) {
      _clear();
      wSnack(context, tr('PIN lock is on.'));
    }
  }

  Future<void> _change(BuildContext c) async {
    final m = await StoreScope.of(c).changePin(_cur.text, _new.text, _rep.text);
    if (!mounted) return;
    setState(() {
      _msg = m;
      if (m == null) _changing = false;
    });
    if (m == null) {
      _clear();
      wSnack(context, tr('PIN changed.'));
    }
  }

  Future<void> _off(BuildContext c) async {
    final m = await StoreScope.of(c).turnOffPin(_cur.text);
    if (!mounted) return;
    setState(() => _msg = m);
    if (m == null) {
      _clear();
      wSnack(context, tr('PIN lock is off.'));
    }
  }

  Future<void> _petOn(BuildContext c) async {
    final m = await StoreScope.of(c).setPetPin(_cur.text, _new.text, _rep.text);
    if (!mounted) return;
    setState(() {
      _msg = m;
      if (m == null) _petSetup = false;
    });
    if (m == null) {
      _clear();
      wSnack(context, tr('Pet-only PIN is on.'));
    }
  }

  Future<void> _petOff(BuildContext c) async {
    final m = await StoreScope.of(c).turnOffPetPin(_cur.text);
    if (!mounted) return;
    setState(() => _msg = m);
    if (m == null) {
      _clear();
      wSnack(context, tr('Pet-only PIN is off.'));
    }
  }

  @override
  Widget build(BuildContext context) {
    final s = StoreScope.of(context);
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        WCard(
          children: [
            WS(context.tr('PIN lock')),
            WH(s.pinOn ? context.tr('On') : context.tr('Off')),
            WP(
              context.tr(
                'The app asks for your PIN when you open it, and when you come back after being away for a little while.',
              ),
            ),
            if (!s.pinOn) ...[
              const WGap(8),
              _pinField(context, _new, 'New PIN'),
              const WGap(8),
              _pinField(context, _rep, 'Repeat the PIN'),
              const WGap(8),
              WBtn(
                'Turn on PIN lock',
                primary: true,
                act: (c) {
                  _turnOn(c);
                  return kStay;
                },
              ),
            ] else if (!_changing) ...[
              const WGap(8),
              _pinField(context, _cur, 'Current PIN'),
              const WGap(8),
              WBtn(
                'Turn off PIN lock',
                act: (c) {
                  _off(c);
                  return kStay;
                },
              ),
              WBtn(
                'Change PIN',
                act: (c) {
                  setState(() {
                    _changing = true;
                    _msg = null;
                  });
                  return kStay;
                },
              ),
            ] else ...[
              const WGap(8),
              _pinField(context, _cur, 'Current PIN'),
              const WGap(8),
              _pinField(context, _new, 'New PIN'),
              const WGap(8),
              _pinField(context, _rep, 'Repeat the PIN'),
              const WGap(8),
              WBtn(
                'Save new PIN',
                primary: true,
                act: (c) {
                  _change(c);
                  return kStay;
                },
              ),
              WBtn(
                'Cancel',
                act: (c) {
                  setState(() {
                    _changing = false;
                    _msg = null;
                  });
                  _clear();
                  return kStay;
                },
              ),
            ],
            if (_msg != null) WNote(_msg!, tone: 'warn'),
          ],
        ),
        if (s.pinOn) ...[
          const WGap(12),
          WCard(
            children: [
              WS(context.tr('Pet-only PIN')),
              WH(s.petPinOn ? context.tr('On') : context.tr('Off')),
              WP(
                context.tr(
                  'A second PIN that opens a room with only Gaâmtachi in it: nothing about doses, schedule or clinics. Use it if someone makes you open the app.',
                ),
              ),
              if (!s.petPinOn && !_petSetup)
                WBtn(
                  'Set a pet-only PIN',
                  act: (c) {
                    setState(() {
                      _petSetup = true;
                      _msg = null;
                    });
                    _clear();
                    return kStay;
                  },
                )
              else if (!s.petPinOn) ...[
                _pinField(context, _cur, 'Current PIN'),
                const WGap(8),
                _pinField(context, _new, 'New PIN'),
                const WGap(8),
                _pinField(context, _rep, 'Repeat the PIN'),
                const WGap(8),
                WBtn(
                  'Save pet-only PIN',
                  primary: true,
                  act: (c) {
                    _petOn(c);
                    return kStay;
                  },
                ),
                WBtn(
                  'Cancel',
                  act: (c) {
                    setState(() => _petSetup = false);
                    _clear();
                    return kStay;
                  },
                ),
              ] else ...[
                _pinField(context, _cur, 'Current PIN'),
                const WGap(8),
                WBtn(
                  'Turn off pet-only PIN',
                  act: (c) {
                    _petOff(c);
                    return kStay;
                  },
                ),
              ],
            ],
          ),
        ],
        const WGap(12),
        WS(
          context.tr(
            s.backupAvailable
                ? 'Wrong tries make the app wait a little longer each time. The PIN is kept only on this phone, never in your backup. If you forget it, erase this phone and restore with your backup key.'
                : 'Wrong tries make the app wait a little longer each time. The PIN is kept only on this phone. If you forget it, erase this phone and start again.',
          ),
        ),
      ],
    );
  }
}

/// The pet-only room. It covers the whole app, shows nothing about doses, schedules,
/// clinics or history, and writes nothing (no events, no coins), so it is safe to show to
/// someone who is looking. The only way out is "Unlock", which asks for the PIN if there is one.
class WPetOnlyRoom extends StatefulWidget {
  const WPetOnlyRoom({super.key});
  @override
  State<WPetOnlyRoom> createState() => _WPetOnlyRoomState();
}

class _WPetOnlyRoomState extends State<WPetOnlyRoom> {
  String _says = 'Gaâmtachi is happy you are here.';
  WPetMood _mood = WPetMood.calm;

  void _do(String says, WPetMood mood) => setState(() {
    _says = says;
    _mood = mood;
  });

  @override
  Widget build(BuildContext context) {
    final s = StoreScope.of(context);
    return Scaffold(
      backgroundColor: Theme.of(context).scaffoldBackgroundColor,
      body: SafeArea(
        child: Center(
          child: SingleChildScrollView(
            padding: const EdgeInsets.all(24),
            child: ConstrainedBox(
              constraints: const BoxConstraints(maxWidth: 420),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  WPet(label: 'Gaâmtachi at home', size: 180, mood: _mood),
                  const WGap(12),
                  WBubble(_says),
                  const WGap(16),
                  WBtn(
                    'Feed',
                    act: (_) {
                      _do('Yum! Thank you.', WPetMood.happy);
                      return kStay;
                    },
                  ),
                  WBtn(
                    'Play',
                    act: (_) {
                      _do('That was fun!', WPetMood.happy);
                      return kStay;
                    },
                  ),
                  WBtn(
                    'Dress up',
                    act: (_) {
                      _do('Do I look good?', WPetMood.happy);
                      return kStay;
                    },
                  ),
                  const WGap(24),
                  TextButton(
                    onPressed: s.leavePetOnly,
                    child: Text(context.tr('Unlock')),
                  ),
                ],
              ),
            ),
          ),
        ),
      ),
    );
  }
}

// ---- consent history, journey, how firm Gaâmtachi is, log out ----------------------------

String _consentName(String scope) {
  switch (scope) {
    case 'backup':
      return tr('Backup');
    case 'advisor':
      return tr('AI Advisor');
    case 'humanReview':
      return tr('Sharing with human review');
    default:
      return scope;
  }
}

/// What the person agreed to, from the log. Only the scope, the answer and the date are
/// kept: no text.
class WConsentHistory extends StatelessWidget {
  const WConsentHistory({super.key});

  @override
  Widget build(BuildContext context) {
    final s = StoreScope.of(context);
    final lines = s.consentHistory;
    String state(String scope, {String never = 'Not agreed'}) {
      final now = s.consentNow(scope);
      if (now == null) return context.tr(never);
      final at = lines.firstWhere((l) => l.scope == scope).at;
      return now
          ? context.tr('Agreed {d}', {'d': s.formatDateY(at)})
          : context.tr('Withdrawn {d}', {'d': s.formatDateY(at)});
    }

    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        WRow(_consentName('backup'), sub: state('backup')),
        const WGap(8),
        WRow(_consentName('advisor'), sub: state('advisor')),
        const WGap(8),
        WRow(
          _consentName('humanReview'),
          sub: state('humanReview', never: 'Asked each time'),
        ),
        const WGap(12),
        if (s.advisorConsented)
          WBtn(
            'Withdraw AI Advisor consent',
            act: (c) {
              StoreScope.of(c).setConsent('advisor', false);
              return kStay;
            },
          ),
        const WGap(12),
        WH(context.tr('Activity log')),
        if (lines.isEmpty) WS(context.tr('No changes yet.')),
        for (final l in lines.take(20))
          WP(
            l.agreed
                ? context.tr('{d} · You agreed: {what}', {
                    'd': s.formatDateY(l.at),
                    'what': _consentName(l.scope),
                  })
                : context.tr('{d} · You withdrew: {what}', {
                    'd': s.formatDateY(l.at),
                    'what': _consentName(l.scope),
                  }),
          ),
        const WGap(8),
        WS(
          context.tr(
            'Only the choice and the date are kept here, never what you typed.',
          ),
        ),
      ],
    );
  }
}

/// The days-together milestones, from the log and the game settings.
class WJourney extends StatelessWidget {
  const WJourney({super.key});

  @override
  Widget build(BuildContext context) {
    final s = StoreScope.of(context);
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        for (final j in s.journey) ...[
          WRow(
            context.tr('{n} days', {'n': j.days}),
            sub: j.freeze
                ? context.tr('Gift + 1 streak freeze')
                : context.tr('Gift'),
            trail: j.status == JourneyStatus.done
                ? context.tr('Done')
                : j.status == JourneyStatus.ready
                ? context.tr('Open it')
                : context.tr('In {n} days', {'n': j.daysLeft}),
            to: j.status == JourneyStatus.ready ? R.milestone : null,
          ),
          const WGap(8),
        ],
      ],
    );
  }
}

/// How firm Gaâmtachi is: gentle, standard or strict. Only the number of extra nudges after a
/// late dose changes.
class WPetTone extends StatelessWidget {
  const WPetTone({super.key});

  @override
  Widget build(BuildContext context) {
    final s = StoreScope.of(context);
    Widget opt(String id, String label, String sub) {
      final on = s.petTone == id;
      return Padding(
        padding: const EdgeInsets.only(bottom: 8),
        child: Material(
          color: on ? WColors.goodSurfaceFor(context) : _card(context),
          shape: RoundedRectangleBorder(
            borderRadius: BorderRadius.circular(WRadius.row),
            side: BorderSide(
              color: on ? _accent(context) : _line(context),
              width: 2,
            ),
          ),
          child: ListTile(
            onTap: () => s.setPetTone(id),
            leading: Icon(
              on ? Icons.radio_button_checked : Icons.radio_button_off,
              color: on ? _accent(context) : _quiet(context),
            ),
            title: Text(
              context.tr(label),
              style: TextStyle(
                fontWeight: FontWeight.w800,
                color: on ? WColors.selectedInkFor(context) : _ink(context),
              ),
            ),
            subtitle: Text(context.tr(sub)),
          ),
        ),
      );
    }

    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        opt('gentle', 'Gentle', 'One reminder at dose time. No follow-ups.'),
        opt(
          'standard',
          'Standard',
          'A follow-up a little later, for the next 2 days.',
        ),
        opt(
          'strict',
          'Strict',
          'A follow-up a little later, for the next 3 days.',
        ),
        WS(
          context.tr(
            'This only changes the extra nudges. The reminder at dose time is always sent.',
          ),
        ),
      ],
    );
  }
}

/// Log out: erases this phone, keeping an active cloud backup when available.
class WLogOut extends StatefulWidget {
  const WLogOut({super.key});
  @override
  State<WLogOut> createState() => _WLogOutState();
}

class _WLogOutState extends State<WLogOut> {
  bool _busy = false;
  bool _couldNot = false;

  Future<void> _go({bool force = false}) async {
    final s = StoreScope.of(context);
    final nav = Navigator.of(context);
    setState(() {
      _busy = true;
      _couldNot = false;
    });
    final r = await s.logOut(force: force);
    if (!mounted) return;
    if (r == LogOutOutcome.done) {
      nav.pushNamedAndRemoveUntil(R.main, (_) => false);
    } else {
      setState(() {
        _busy = false;
        _couldNot = true;
      });
    }
  }

  @override
  Widget build(BuildContext context) {
    final s = StoreScope.of(context);
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        WP(
          context.tr(
            s.backupAvailable
                ? 'This erases the data on this phone and takes you back to the first screen. Your online backup is not touched.'
                : 'This erases the data on this phone and takes you back to the first screen.',
          ),
        ),
        if (s.backupIsOn)
          WNote(
            context.tr(
              'Your backup is on. Before logging out, Gaâmtachi uploads anything new, so you can bring everything back with your backup key.',
            ),
            tone: 'good',
          )
        else if (s.backupAvailable)
          WNote(
            context.tr(
              'Your backup is off. If you log out, your data on this phone is gone for good.',
            ),
            tone: 'warn',
          )
        else
          WNote(
            context.tr(
              'Your data on this phone will be erased and cannot be restored.',
            ),
            tone: 'warn',
          ),
        if (s.backupIsOn)
          FutureBuilder<bool>(
            future: s.backupKeySaved(),
            builder: (c, snap) => snap.data == false
                ? Column(
                    crossAxisAlignment: CrossAxisAlignment.stretch,
                    children: [
                      const WGap(8),
                      WNote(
                        c.tr(
                          'You have not saved your backup key. Without it you cannot bring the backup back after logging out.',
                        ),
                        tone: 'warn',
                      ),
                      WLink('Show my backup key', to: R.backupKey),
                    ],
                  )
                : const SizedBox.shrink(),
          ),
        const WGap(12),
        if (_couldNot) ...[
          WNote(
            context.tr(
              'Could not upload your latest changes, so nothing was erased. Try again when you are online, or log out anyway and lose what is not backed up yet.',
            ),
            tone: 'warn',
          ),
          const WGap(8),
        ],
        if (_busy)
          Padding(
            padding: const EdgeInsets.all(12),
            child: Center(
              child: Text(
                context.tr(
                  s.backupIsOn ? 'Saving your latest changes…' : 'Logging out…',
                ),
              ),
            ),
          )
        else ...[
          WBtn(
            _couldNot ? 'Try again' : 'Log out and erase this phone',
            primary: true,
            act: (_) {
              _go();
              return kStay;
            },
          ),
          if (_couldNot)
            WBtn(
              'Log out anyway',
              act: (_) {
                _go(force: true);
                return kStay;
              },
            ),
          WBtn('Cancel', to: kBack),
        ],
      ],
    );
  }
}

/// The last few times coins were earned, from the log.
class WRecentCoins extends StatelessWidget {
  const WRecentCoins({super.key});

  @override
  Widget build(BuildContext context) {
    final s = StoreScope.of(context);
    final rows = s.recentCoins;
    if (rows.isEmpty) {
      return WS(
        context.tr('Nothing yet. Your first coins come with your first dose.'),
      );
    }
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        for (final c in rows)
          WRow(
            context.tr(c.label),
            sub: s.formatDate(c.at),
            trail: '+${c.coins}',
          ),
      ],
    );
  }
}

/// Under an Advisor answer: "That helped" or "Not helpful". Only the yes or no is kept.
class WAdvisorFeedback extends StatelessWidget {
  const WAdvisorFeedback({super.key});

  @override
  Widget build(BuildContext context) {
    final s = StoreScope.of(context);
    if (s.advisorThanks) return WS(context.tr('Thanks for telling me.'));
    if (!s.advisorCanRate) return const SizedBox.shrink();
    return Row(
      children: [
        Expanded(
          child: OutlinedButton(
            onPressed: () => s.rateAdvisor(true),
            child: Text(context.tr('That helped')),
          ),
        ),
        const SizedBox(width: 8),
        Expanded(
          child: OutlinedButton(
            onPressed: () => s.rateAdvisor(false),
            child: Text(context.tr('Not helpful')),
          ),
        ),
      ],
    );
  }
}

/// The learning card screen: today's card, one tap to mark it read (coins once a day).
class WLearningCard extends StatelessWidget {
  const WLearningCard({super.key});

  @override
  Widget build(BuildContext context) {
    final s = StoreScope.of(context);
    final c = s.todaysCard;
    if (c == null) {
      return Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          const WPet(
            label: 'Gaâmtachi curious',
            size: 80,
            mood: WPetMood.happy,
          ),
          const WGap(8),
          WP(context.tr('No cards right now. Check back soon.')),
          WBtn('Back to Gaâmtachi\'s room', to: R.petRoom),
        ],
      );
    }
    final label = s.cardPaysToday
        ? tr('Got it · +{n} coins', {'n': s.cardCoins})
        : tr('Got it');
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        WBubble('I learned something today. Want to hear?'),
        const WPet(label: 'Gaâmtachi curious', size: 80, mood: WPetMood.happy),
        const WGap(8),
        WCard(
          children: [
            WS(c.topic),
            WH(c.title),
            WP(c.body),
            if (c.source != null)
              WS(context.tr('Source: {x}', {'x': c.source!})),
          ],
        ),
        WBtn(
          label,
          primary: true,
          to: R.petRoom,
          act: (_) {
            s.readCard();
            return null;
          },
        ),
        if (s.learningCards.length > 1)
          WBtn(
            'Another card',
            act: (_) {
              s.nextCard();
              return kStay;
            },
          ),
        WLink('Not now', to: R.petRoom),
        if (s.cardPaysToday) WS(context.tr('Once a day for coins.')),
      ],
    );
  }
}
