import 'package:flutter/services.dart';
import 'package:material_ui/material_ui.dart';

import '../theme/code_font.dart';
import 'auth_controller.dart';
import 'device_flow_controller.dart';

/// Runs a device-flow sign-in in a dialog: shows the user code with a copy
/// button, opens the verification page, and polls until GitHub answers or
/// the user cancels.
Future<void> showDeviceFlowDialog(
  BuildContext context, {
  required AuthController auth,
  required Future<bool> Function(Uri url) openUrl,
}) => showDialog<void>(
  context: context,
  barrierDismissible: false,
  builder: (_) =>
      DeviceFlowDialog(start: auth.startDeviceFlow, openUrl: openUrl),
);

/// The dialog of [showDeviceFlowDialog]. Owns the controller [start]
/// creates.
class DeviceFlowDialog extends StatefulWidget {
  const DeviceFlowDialog({
    super.key,
    required this.start,
    required this.openUrl,
  });

  final DeviceFlowController Function() start;
  final Future<bool> Function(Uri url) openUrl;

  @override
  State<DeviceFlowDialog> createState() => _DeviceFlowDialogState();
}

class _DeviceFlowDialogState extends State<DeviceFlowDialog> {
  late final DeviceFlowController _flow = widget.start()
    ..addListener(_onChange);
  bool _opened = false;
  bool _copied = false;

  @override
  void dispose() {
    _flow
      ..removeListener(_onChange)
      ..dispose();
    super.dispose();
  }

  void _onChange() {
    final state = _flow.state;
    if (state is DeviceFlowWaiting && !_opened) {
      _opened = true;
      widget.openUrl(Uri.parse(state.code.verificationUri));
    }
    if (state is DeviceFlowSucceeded) {
      Navigator.of(context).pop();
      return;
    }
    setState(() {});
  }

  Future<void> _copy(String code) async {
    await Clipboard.setData(ClipboardData(text: code));
    if (mounted) setState(() => _copied = true);
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final state = _flow.state;
    final finished = state is DeviceFlowFailed || state is DeviceFlowCancelled;
    return AlertDialog(
      title: const Text('Sign in with your browser'),
      content: SizedBox(
        width: 420,
        child: switch (state) {
          DeviceFlowRequesting() => const _Busy('Asking GitHub for a code…'),
          DeviceFlowWaiting(:final code) => Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              Text(
                'Enter this code at ${code.verificationUri}:',
                style: theme.textTheme.bodyMedium,
              ),
              const SizedBox(height: 12),
              Row(
                mainAxisAlignment: MainAxisAlignment.center,
                children: [
                  SelectableText(
                    code.userCode,
                    style: codeTextStyle(
                      fontSize: 26,
                    ).copyWith(fontWeight: FontWeight.w600, letterSpacing: 2),
                  ),
                  const SizedBox(width: 8),
                  IconButton(
                    tooltip: _copied ? 'Copied' : 'Copy code',
                    icon: Icon(_copied ? Icons.check : Icons.copy, size: 18),
                    onPressed: () => _copy(code.userCode),
                  ),
                ],
              ),
              const SizedBox(height: 12),
              Align(
                child: OutlinedButton.icon(
                  icon: const Icon(Icons.open_in_new, size: 16),
                  label: const Text('Open GitHub'),
                  onPressed: () =>
                      widget.openUrl(Uri.parse(code.verificationUri)),
                ),
              ),
              const SizedBox(height: 16),
              const _Busy('Waiting for you to authorize Yggdrasil…'),
            ],
          ),
          DeviceFlowVerifying() ||
          DeviceFlowSucceeded() => const _Busy('Signing in…'),
          DeviceFlowFailed(:final message) => Text(
            message,
            style: theme.textTheme.bodyMedium?.copyWith(
              color: theme.colorScheme.error,
            ),
          ),
          DeviceFlowCancelled() => const Text('Sign-in was cancelled.'),
        },
      ),
      actions: [
        TextButton(
          onPressed: () {
            _flow.cancel();
            Navigator.of(context).pop();
          },
          child: Text(finished ? 'Close' : 'Cancel'),
        ),
      ],
    );
  }
}

class _Busy extends StatelessWidget {
  const _Busy(this.text);

  final String text;

  @override
  Widget build(BuildContext context) => Row(
    children: [
      const SizedBox.square(
        dimension: 16,
        child: CircularProgressIndicator(strokeWidth: 2),
      ),
      const SizedBox(width: 12),
      Expanded(child: Text(text)),
    ],
  );
}
