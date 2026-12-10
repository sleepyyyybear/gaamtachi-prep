// Backup and Advisor sign-in widgets. Behaviour goes through the store.
import 'dart:async';

import 'package:flutter/foundation.dart' show kIsWeb;
import 'package:material_ui/material_ui.dart';
import 'package:flutter/services.dart';

import '../app/routes.dart';
import '../data/backup/backup_provider.dart';
import '../l10n/l10n.dart';
import '../services/auth/google_web_identity.dart';
import '../services/auth/identity.dart';
import '../store/app_store.dart';
import 'kit.dart';
import 'google_web_sign_in_button.dart';

String _providerLabel(BuildContext c, BackupProviderKind k) =>
    k == BackupProviderKind.drive ? c.tr('Google Drive') : c.tr('iCloud');

String _backUpWith(BackupProviderKind k) => k == BackupProviderKind.drive
    ? 'Back up with Google Drive'
    : 'Back up with iCloud (Apple)';

String _restoreFrom(BackupProviderKind k) => k == BackupProviderKind.drive
    ? 'Restore from Google Drive'
    : 'Restore from iCloud (Apple)';

Future<bool> _confirm(BuildContext context, String text, String yes) async {
  final r = await showDialog<bool>(
    context: context,
    builder: (c) => AlertDialog(
      content: Text(c.tr(text)),
      actions: [
        TextButton(
          onPressed: () => Navigator.of(c).pop(false),
          child: Text(c.tr('Cancel')),
        ),
        TextButton(
          onPressed: () => Navigator.of(c).pop(true),
          child: Text(c.tr(yes)),
        ),
      ],
    ),
  );
  return r ?? false;
}

/// The first screen requires account sign-in before onboarding.
class WLogin extends StatefulWidget {
  const WLogin({super.key});
  @override
  State<WLogin> createState() => _WLoginState();
}

class _WLoginState extends State<WLogin> {
  bool _busy = false;
  String? _msg;

  Future<void> _go(IdentityKind kind) async {
    if (_busy) return;
    final s = StoreScope.of(context);
    setState(() {
      _busy = true;
      _msg = null;
    });
    final r = await s.signInAtStart(kind);
    if (!mounted) return;
    switch (r.choice) {
      case StartChoice.failed:
        setState(() {
          _busy = false;
          _msg = r.message;
        });
      case StartChoice.restore:
        _openAfterLogin(context, R.restore, arguments: r.kind);
        setState(() => _busy = false);
      case StartChoice.done:
        if (r.message != null) wSnack(context, r.message!);
        // When cloud backup is available, a new backup has a key to save first.
        if (await s.backupProvider() != null && mounted) {
          _openAfterLogin(context, R.backupKey, arguments: 'onboarding');
        } else if (mounted) {
          _openAfterLogin(context, R.companion);
        }
        if (mounted) setState(() => _busy = false);
    }
  }

  void _showGoogleSignInError(Object error) {
    if (!mounted) return;
    setState(() {
      _busy = false;
      _msg = 'Google sign-in could not be completed. Please try again.';
    });
  }

  Widget _signInButton(AppStore store, IdentityKind kind) {
    final identity = store.session?.identities[kind];
    if (identity is GoogleWebIdentity) {
      return GoogleWebSignInButton(
        identity: identity,
        onSignIn: () => _go(kind),
        onError: _showGoogleSignInError,
      );
    }
    return WBtn(
      kind == IdentityKind.google
          ? 'Continue with Google'
          : 'Continue with Apple',
      primary: kind == store.advisorSignInChoices.first,
      act: (_) {
        _go(kind);
        return kStay;
      },
    );
  }

  @override
  Widget build(BuildContext context) {
    final s = StoreScope.of(context);
    if (_busy) {
      return Padding(
        padding: const EdgeInsets.all(24),
        child: Center(child: Text(context.tr('Signing in…'))),
      );
    }
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        if (_msg != null) ...[WNote(_msg!, tone: 'warn'), const WGap(8)],
        if (s.advisorSignInChoices.isEmpty)
          WNote('Sign-in is not available in this build.', tone: 'warn'),
        for (final k in s.advisorSignInChoices) _signInButton(s, k),
        if (s.advisorSignInChoices.isNotEmpty)
          WS(
            context.tr(
              'Sign in is required before you can continue. Google or Apple will know that you use this app.',
            ),
          ),
        if (s.backupChoices.isNotEmpty)
          WS(
            context.tr(
              'In builds with cloud backup enabled, sign-in checks for an existing encrypted backup in Google Drive or iCloud and enables one if none is found.',
            ),
          ),
        if (kIsWeb && s.advisorSignInChoices.contains(IdentityKind.google))
          WS(
            context.tr(
              'Google sign-in on the web authenticates access only; cloud backup is not available in the browser.',
            ),
          ),
      ],
    );
  }
}

void _openAfterLogin(
  BuildContext context,
  String nextRoute, {
  Object? arguments,
}) {
  Navigator.of(
    context,
  ).pushNamedAndRemoveUntil(nextRoute, (_) => false, arguments: arguments);
}

/// Settings > Backup: turn it on with Google Drive or iCloud, see its state, back up now, show
/// the key, take the phone back from another phone, delete the backup.
class WBackup extends StatefulWidget {
  const WBackup({super.key});
  @override
  State<WBackup> createState() => _WBackupState();
}

class _WBackupState extends State<WBackup> {
  bool _busy = false;
  String? _msg;
  BackupProviderKind? _kind;

  bool _started = false;

  // The store comes from an inherited widget, which cannot be read in initState.
  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    if (_started) return;
    _started = true;
    if (!StoreScope.of(context).backupAvailable) return;
    unawaited(_load());
  }

  Future<void> _load() async {
    final k = await StoreScope.of(context).backupProvider();
    if (mounted) setState(() => _kind = k);
  }

  Future<void> _run(Future<String?> Function() job, {String? done}) async {
    setState(() {
      _busy = true;
      _msg = null;
    });
    final m = await job();
    if (!mounted) return;
    await _load();
    if (!mounted) return;
    setState(() {
      _busy = false;
      _msg = m;
    });
    if (m == null && done != null) wSnack(context, done);
  }

  @override
  Widget build(BuildContext context) {
    final s = StoreScope.of(context);
    if (!s.backupAvailable) {
      return WNote(
        context.tr('Cloud backup is unavailable in this build.'),
        tone: 'warn',
      );
    }
    if (_busy) {
      return Padding(
        padding: const EdgeInsets.all(24),
        child: Center(child: Text(context.tr('Working…'))),
      );
    }
    if (!s.backupIsOn) {
      return Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          WP(
            context.tr(
              'Your progress is saved on this phone. You can also keep an encrypted copy in your own cloud storage, so a new phone can bring it back.',
            ),
          ),
          WNote(
            context.tr(
              'The copy is locked with a key made on this phone. Gaâmtachi cannot read it and cannot recover it. Google or Apple will know that you use this app.',
            ),
            tone: 'warn',
          ),
          const WGap(8),
          if (_msg != null) ...[WNote(_msg!, tone: 'warn'), const WGap(8)],
          for (final k in s.backupChoices)
            WBtn(
              _backUpWith(k),
              primary: true,
              act: (c) {
                _run(() async {
                  final m = await s.enableBackup(k);
                  if (m == null && c.mounted) {
                    Navigator.of(c).pushNamed(R.backupKey);
                  }
                  return m;
                });
                return kStay;
              },
            ),
          WS(
            context.tr(
              'Backup is optional. The app works the same without it.',
            ),
          ),
        ],
      );
    }
    final kind = _kind;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        WRow(
          context.tr('Kept in'),
          sub: kind == null ? '' : _providerLabel(context, kind),
        ),
        const WGap(8),
        WRow(context.tr('Status'), sub: s.backupStatus),
        const WGap(8),
        if (s.backupDisplaced) ...[
          WNote(
            context.tr(
              'Another phone is now the active one for this backup, so this phone has stopped backing up. Nothing was erased.',
            ),
            tone: 'warn',
          ),
          WBtn(
            'Use this phone',
            primary: true,
            act: (_) {
              _run(() => s.useThisPhone());
              return kStay;
            },
          ),
          const WGap(8),
        ] else if (s.backupNotice != null) ...[
          WNote(s.backupNotice!, tone: 'warn'),
          const WGap(8),
        ],
        if (_msg != null) ...[WNote(_msg!, tone: 'warn'), const WGap(8)],
        FutureBuilder<bool>(
          future: s.backupKeySaved(),
          builder: (c, snap) => snap.data == false
              ? WNote(
                  c.tr(
                    'You have not saved your backup key yet. Without it, a lost phone means a lost backup.',
                  ),
                  tone: 'warn',
                )
              : const SizedBox.shrink(),
        ),
        WBtn(
          'Back up now',
          act: (_) {
            _run(() async {
              final r = await s.syncBackup();
              return r == null || r.ok ? null : s.backupNotice;
            }, done: tr('Backed up'));
            return kStay;
          },
        ),
        WRow(context.tr('Your backup key'), to: R.backupKey),
        const WGap(8),
        WBtn(
          'Delete my backup',
          act: (c) {
            () async {
              if (!await _confirm(
                c,
                'This deletes the backup from your cloud storage and the key from this phone. Your data stays on this phone.',
                'Delete',
              )) {
                return;
              }
              _run(
                () => s.deleteBackup(),
                done: tr('Backup deleted. Your data stays on this phone.'),
              );
            }();
            return kStay;
          },
        ),
      ],
    );
  }
}

/// Clears the clipboard about a minute after the key was copied, if it still holds the key.
/// Static, so it still runs after the person leaves the screen.
class _ClipboardClearer {
  static Timer? _t;
  static void after(Duration d, String copied) {
    _t?.cancel();
    _t = Timer(d, () async {
      try {
        final now = await Clipboard.getData(Clipboard.kTextPlain);
        if (now?.text == copied) {
          await Clipboard.setData(const ClipboardData(text: ''));
        }
      } catch (_) {}
    });
  }
}

/// "Your backup key": the key as grouped text and a Copy button. The window is kept out of
/// screenshots while it is open. Not selectable text, so it is not copied by accident.
class WBackupKey extends StatefulWidget {
  const WBackupKey({super.key});
  @override
  State<WBackupKey> createState() => _WBackupKeyState();
}

class _WBackupKeyState extends State<WBackupKey> {
  String? _key;
  bool _loaded = false;
  AppStore? _store;

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    if (_store == null) {
      _store = StoreScope.of(context);
      if (_store!.backupAvailable) {
        _store!.holdScreenSecure(true);
        _store!.backupKeyText().then((k) {
          if (mounted) {
            setState(() {
              _key = k;
              _loaded = true;
            });
          }
        });
      } else {
        _loaded = true;
      }
    }
  }

  @override
  void dispose() {
    if (_store?.backupAvailable == true) _store?.holdScreenSecure(false);
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final s = StoreScope.of(context);
    if (!s.backupAvailable) {
      return WNote(
        context.tr('Cloud backup is unavailable in this build.'),
        tone: 'warn',
      );
    }
    if (!_loaded) return const SizedBox.shrink();
    final key = _key;
    if (key == null) {
      return WNote(
        context.tr('Backup is off, so there is no key.'),
        tone: 'warn',
      );
    }
    final groups = key.split('-');
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        WP(
          context.tr(
            'This key opens your backup on a new phone. Write it down or save it in a password manager.',
          ),
        ),
        Container(
          padding: const EdgeInsets.all(14),
          decoration: BoxDecoration(
            border: Border.all(color: WColors.lineFor(context)),
            borderRadius: BorderRadius.circular(12),
          ),
          child: Wrap(
            spacing: 12,
            runSpacing: 6,
            children: [
              for (final g in groups)
                Text(
                  g,
                  style: const TextStyle(
                    fontFamily: 'monospace',
                    fontSize: 18,
                    fontWeight: FontWeight.w700,
                  ),
                ),
            ],
          ),
        ),
        const WGap(8),
        WNote(
          context.tr(
            'Anyone with this key and access to your Google or Apple account can read your backup. Gaâmtachi cannot recover it for you.',
          ),
          tone: 'warn',
        ),
        WS(
          context.tr(
            'Other apps on your phone may be able to read what you copy. The copied key is cleared after about a minute.',
          ),
        ),
        WBtn(
          'Copy the key',
          act: (c) {
            Clipboard.setData(ClipboardData(text: key));
            _ClipboardClearer.after(const Duration(seconds: 60), key);
            wSnack(c, tr('Copied. It will be cleared in a minute.'));
            return kStay;
          },
        ),
        WBtn(
          'I have saved my key',
          primary: true,
          act: (c) {
            s.markBackupKeySaved();
            // Reached from the first sign-in: on to the walkthrough instead of back.
            if (ModalRoute.of(c)?.settings.arguments == 'onboarding') {
              Navigator.of(
                c,
              ).pushNamedAndRemoveUntil(R.companion, (_) => false);
            } else {
              Navigator.of(c).maybePop();
            }
            return kStay;
          },
        ),
      ],
    );
  }
}

/// "I already have a backup": pick where it is, paste the key, restore.
class WRestore extends StatefulWidget {
  const WRestore({super.key});
  @override
  State<WRestore> createState() => _WRestoreState();
}

class _WRestoreState extends State<WRestore> {
  final _c = TextEditingController();
  bool _busy = false;
  String? _msg;
  bool _filled = false;
  BackupProviderKind?
  _only; // set when sign-in already found the backup in one place

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    final a = ModalRoute.of(context)?.settings.arguments;
    if (a is BackupProviderKind) _only = a;
    final store = StoreScope.of(context);
    if (!store.backupAvailable) {
      _filled = true;
      return;
    }
    if (!_filled) {
      _filled = true;
      // A new Android phone may already have the key from Block Store.
      store.suggestedBackupKey().then((k) {
        if (k != null && mounted && _c.text.isEmpty) {
          setState(() => _c.text = k);
        }
      });
    }
  }

  @override
  void dispose() {
    _c.clear();
    _c.dispose();
    super.dispose();
  }

  Future<void> _go(BackupProviderKind k) async {
    final s = StoreScope.of(context);
    final nav = Navigator.of(context);
    setState(() {
      _busy = true;
      _msg = null;
    });
    final m = await s.restoreFromBackup(k, _c.text);
    if (!mounted) return;
    if (m == null) {
      _c.clear();
      nav.pushNamedAndRemoveUntil(R.home, (_) => false);
    } else {
      setState(() {
        _busy = false;
        _msg = m;
      });
    }
  }

  @override
  Widget build(BuildContext context) {
    final s = StoreScope.of(context);
    if (!s.backupAvailable) {
      return WNote(
        context.tr('Cloud backup is unavailable in this build.'),
        tone: 'warn',
      );
    }
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        WP(
          context.tr(
            _only == null
                ? 'Paste your backup key, then choose where your backup is kept. You will be asked to sign in.'
                : 'A backup was found in your account. Paste your backup key to bring it here.',
          ),
        ),
        TextField(
          controller: _c,
          enabled: !_busy,
          autocorrect: false,
          enableSuggestions: false,
          minLines: 2,
          maxLines: 4,
          textCapitalization: TextCapitalization.characters,
          decoration: InputDecoration(
            labelText: context.tr('Backup key'),
            border: const OutlineInputBorder(),
          ),
        ),
        const WGap(8),
        if (_msg != null) ...[WNote(_msg!, tone: 'warn'), const WGap(8)],
        if (_busy)
          Padding(
            padding: const EdgeInsets.all(12),
            child: Center(child: Text(context.tr('Restoring…'))),
          )
        else
          for (final k in (_only == null ? s.backupChoices : [_only!]))
            WBtn(
              _restoreFrom(k),
              primary: true,
              act: (_) {
                _go(k);
                return kStay;
              },
            ),
        if (_only != null && !_busy)
          WLink(
            'Continue without restoring',
            act: (c) {
              Navigator.of(
                c,
              ).pushNamedAndRemoveUntil(R.companion, (_) => false);
              return kStay;
            },
          ),
        WS(context.tr('A wrong key changes nothing on this phone.')),
      ],
    );
  }
}

/// The Advisor's "Agree" button. Signs in first when there is no valid session, then records
/// consent on the server and the phone. Apple appears only where the phone offers it.
class WAdvisorAgree extends StatefulWidget {
  const WAdvisorAgree({super.key});
  @override
  State<WAdvisorAgree> createState() => _WAdvisorAgreeState();
}

class _WAdvisorAgreeState extends State<WAdvisorAgree> {
  bool _busy = false;
  String? _msg;

  Future<void> _go(IdentityKind? kind) async {
    final s = StoreScope.of(context);
    final nav = Navigator.of(context);
    setState(() {
      _busy = true;
      _msg = null;
    });
    final m = await s.agreeToAdvisor(kind);
    if (!mounted) return;
    if (m == null) {
      nav.pushReplacementNamed(R.advisorChat);
    } else {
      setState(() {
        _busy = false;
        _msg = m;
      });
    }
  }

  @override
  Widget build(BuildContext context) {
    final s = StoreScope.of(context);
    if (_busy) {
      return Padding(
        padding: const EdgeInsets.all(12),
        child: Center(child: Text(context.tr('Working…'))),
      );
    }
    return FutureBuilder<bool>(
      future: s.advisorSignedIn(),
      builder: (c, snap) {
        final signedIn = snap.data ?? false;
        return Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            if (_msg != null) ...[WNote(_msg!, tone: 'warn'), const WGap(8)],
            if (signedIn)
              WBtn(
                'Agree and continue',
                primary: true,
                act: (_) {
                  _go(null);
                  return kStay;
                },
              )
            else ...[
              for (final k in s.advisorSignInChoices)
                WBtn(
                  k == IdentityKind.google
                      ? 'Agree and sign in with Google'
                      : 'Agree and sign in with Apple',
                  primary: k == s.advisorSignInChoices.first,
                  act: (_) {
                    _go(k);
                    return kStay;
                  },
                ),
              if (s.advisorSignInChoices.isEmpty)
                WBtn(
                  'Agree and continue',
                  primary: true,
                  act: (_) {
                    _go(null);
                    return kStay;
                  },
                ),
            ],
          ],
        );
      },
    );
  }
}

/// "Delete my Advisor data" with a confirmation.
class WAdvisorDelete extends StatefulWidget {
  const WAdvisorDelete({super.key});
  @override
  State<WAdvisorDelete> createState() => _WAdvisorDeleteState();
}

class _WAdvisorDeleteState extends State<WAdvisorDelete> {
  String? _msg;
  @override
  Widget build(BuildContext context) {
    final s = StoreScope.of(context);
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        if (_msg != null) ...[WNote(_msg!, tone: 'warn'), const WGap(8)],
        WBtn(
          'Delete my Advisor data',
          act: (c) {
            () async {
              if (!await _confirm(
                c,
                'This asks the Advisor server to erase your consent record and your monthly count, and turns the Advisor off. It also resets your monthly limit.',
                'Delete',
              )) {
                return;
              }
              final m = await s.deleteAdvisorData();
              if (!mounted) return;
              setState(() => _msg = m);
              if (m == null && c.mounted) {
                wSnack(c, tr('Advisor data deleted.'));
              }
            }();
            return kStay;
          },
        ),
      ],
    );
  }
}
