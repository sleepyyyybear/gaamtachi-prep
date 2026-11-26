import 'dart:async';

import 'package:material_ui/material_ui.dart';

import '../../app/theme.dart' show WText;
import '../../l10n/l10n.dart';
import '../../store/app_store.dart';
import '../kit.dart';

class ModelSetupPanel extends StatefulWidget {
  const ModelSetupPanel({
    super.key,
    this.installBundle,
    this.prepareModels,
    this.verifyModels,
    this.onReady,
  });

  final Future<void> Function(AppStore store)? installBundle;
  final Future<bool> Function(AppStore store)? prepareModels;
  final Future<bool> Function(AppStore store)? verifyModels;
  final VoidCallback? onReady;

  @override
  State<ModelSetupPanel> createState() => _ModelSetupPanelState();
}

class _ModelSetupPanelState extends State<ModelSetupPanel> {
  bool _started = false;
  bool _running = false;
  bool _bundleReady = false;
  bool _modelsReady = false;
  bool _unavailable = false;
  String? _error;
  String? _status;

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    if (_started) return;
    _started = true;
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (mounted) unawaited(_prepare());
    });
  }

  Future<void> _prepare() async {
    final store = StoreScope.of(context);
    if (!store.supportsDeviceModelSetup) {
      setState(() {
        _unavailable = true;
        _running = false;
        _status = 'On-device Gaâmtachi chat is not available in this build.';
      });
      return;
    }

    final installBundle =
        widget.installBundle ?? (s) => s.installBundledModelAssets();

    setState(() {
      _running = true;
      _unavailable = false;
      _error = null;
      _bundleReady = false;
      _modelsReady = false;
      _status = 'Verifying and unpacking the bundled knowledge base…';
    });

    try {
      await installBundle(store);
      if (!mounted) return;
      final bundleVerified =
          store.isModelBundleInstalled != null &&
          await store.isModelBundleInstalled!();
      if (!bundleVerified) {
        throw StateError(
          'The bundled knowledge base is missing or does not match the embedding model.',
        );
      }
      setState(() {
        _bundleReady = true;
        _status = 'Checking and downloading required models…';
      });

      final prepareModels = widget.prepareModels ?? _prepareModels;
      if (!await prepareModels(store)) {
        throw StateError(
          store.modelDownloadError ??
              'The required models could not be loaded.',
        );
      }
      final verified = widget.verifyModels == null
          ? await store.checkModelsProvisioned()
          : await widget.verifyModels!(store);
      if (!verified) {
        throw StateError('The downloaded models did not pass verification.');
      }
      if (!mounted) return;
      setState(() {
        _running = false;
        _modelsReady = true;
        _status = 'Your device is ready.';
      });
      widget.onReady?.call();
    } catch (error) {
      if (!mounted) return;
      setState(() {
        _running = false;
        _error = error is StateError
            ? error.message.toString()
            : error.toString();
        _status =
            'Setup could not finish. Check your connection and try again.';
      });
    }
  }

  Future<bool> _prepareModels(AppStore store) async {
    if (await store.checkModelsProvisioned()) {
      await store.loadProvisionedModels();
    } else if (!await store.downloadAndLoadModels()) {
      return false;
    }
    return store.llm?.isLoaded == true && store.rag != null;
  }

  @override
  Widget build(BuildContext context) {
    final store = StoreScope.of(context);
    final errorDetails = _error;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        WPet(
          label: context.tr('Gaâmtachi getting ready'),
          size: 120,
          mood: WPetMood.calm,
        ),
        WH(context.tr('Getting your device ready')),
        WH(context.tr('A quick setup before you begin')),
        WP(
          context.tr(
            'Gaâmtachi verifies and installs its bundled knowledge base, then downloads and checks the on-device language models. This is about 610 MB; Wi-Fi is recommended.',
          ),
        ),
        if (_unavailable)
          WNote(context.tr(_status!), tone: 'warn')
        else ...[
          WCard(
            children: [
              _SetupStep(
                title: context.tr('Verify and unpack the knowledge bundle'),
                complete: _bundleReady,
                active: _running && !_bundleReady,
              ),
              _SetupStep(
                title: context.tr('Download and verify the language models'),
                complete: _modelsReady,
                active: _running && _bundleReady,
              ),
              if (_running)
                AnimatedBuilder(
                  animation: store,
                  builder: (context, _) {
                    final progress = store.modelDownloadProgress;
                    final status = store.isDownloadingModel
                        ? store.modelDownloadStatus
                        : _status;
                    return Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        LinearProgressIndicator(
                          value: progress > 0 ? progress : null,
                        ),
                        const SizedBox(height: 8),
                        Text(
                          _localizedSetupStatus(
                            context,
                            status ?? 'Preparing…',
                          ),
                          style: TextStyle(fontSize: WText.small),
                        ),
                      ],
                    );
                  },
                )
              else if (_status != null)
                Text(
                  context.tr(_status!),
                  style: TextStyle(fontSize: WText.small),
                ),
            ],
          ),
          if (_error != null) ...[
            WNote(
              '${context.tr('Setup details')}: ${context.tr(errorDetails!)}',
              tone: 'warn',
            ),
            WBtn(
              context.tr('Try again'),
              primary: true,
              act: (_) {
                unawaited(_prepare());
                return kStay;
              },
            ),
          ],
        ],
      ],
    );
  }
}

String _localizedSetupStatus(BuildContext context, String? status) {
  if (status == null) return '';
  const downloadingPrefixLength = 12;
  const progressSuffix = ')…';
  if (status.startsWith('D') && status.endsWith(progressSuffix)) {
    final progressStart = status.lastIndexOf(' (');
    if (progressStart > downloadingPrefixLength) {
      final percent = status.substring(
        progressStart + 2,
        status.length - progressSuffix.length,
      );
      if (percent.endsWith('%')) {
        return context.tr('Downloading {file} ({progress}%)…', {
          'file': status.substring(downloadingPrefixLength, progressStart),
          'progress': percent.substring(0, percent.length - 1),
        });
      }
    }
  }
  return context.tr(status);
}

class _SetupStep extends StatelessWidget {
  const _SetupStep({
    required this.title,
    required this.complete,
    required this.active,
  });

  final String title;
  final bool complete;
  final bool active;

  @override
  Widget build(BuildContext context) => Row(
    children: [
      Icon(
        complete
            ? Icons.check_circle
            : active
            ? Icons.sync
            : Icons.circle_outlined,
        color: complete ? WColors.green : WColors.ink,
      ),
      const SizedBox(width: 10),
      Expanded(child: Text(context.tr(title))),
    ],
  );
}
