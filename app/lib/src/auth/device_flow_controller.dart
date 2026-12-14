import 'package:flutter/foundation.dart';
import 'package:ygg_sources/ygg_sources.dart';

import '../session/error_text.dart';

/// Where a device-flow sign-in stands.
sealed class DeviceFlowState {
  const DeviceFlowState();
}

/// Asking GitHub for a code.
final class DeviceFlowRequesting extends DeviceFlowState {
  const DeviceFlowRequesting();
}

/// Waiting for the user to enter [code] in the browser.
final class DeviceFlowWaiting extends DeviceFlowState {
  const DeviceFlowWaiting(this.code);

  final DeviceCode code;
}

/// A token arrived and is being checked.
final class DeviceFlowVerifying extends DeviceFlowState {
  const DeviceFlowVerifying();
}

/// Signed in.
final class DeviceFlowSucceeded extends DeviceFlowState {
  const DeviceFlowSucceeded();
}

/// The flow failed; [message] says why in plain words.
final class DeviceFlowFailed extends DeviceFlowState {
  const DeviceFlowFailed(this.message);

  final String message;
}

/// The user cancelled.
final class DeviceFlowCancelled extends DeviceFlowState {
  const DeviceFlowCancelled();
}

/// Drives one OAuth device-flow sign-in for a dialog.
class DeviceFlowController extends ChangeNotifier {
  DeviceFlowController({
    required DeviceFlow flow,
    required this.clientId,
    required Future<String?> Function(DeviceCredentials, DeviceFlowCancellation)
    onToken,
    void Function()? onClose,
  }) : _flow = flow,
       _onToken = onToken,
       _onClose = onClose;

  final DeviceFlow _flow;
  final String clientId;

  /// Adopts the token; returns an error message, or null on success.
  final Future<String?> Function(DeviceCredentials, DeviceFlowCancellation)
  _onToken;
  final void Function()? _onClose;
  final _cancellation = DeviceFlowCancellation();
  bool _disposed = false;

  DeviceFlowState _state = const DeviceFlowRequesting();
  DeviceFlowState get state => _state;

  /// Runs the flow to its end. Called once by the creator.
  Future<void> run() async {
    try {
      final code = await _flow.start(clientId);
      if (_cancellation.isCancelled) return;
      _set(DeviceFlowWaiting(code));
      final credentials = await _flow.waitForCredentials(
        code,
        cancellation: _cancellation,
      );
      if (_cancellation.isCancelled) return;
      _set(const DeviceFlowVerifying());
      final error = await _onToken(credentials, _cancellation);
      if (_cancellation.isCancelled) return;
      _set(
        error == null ? const DeviceFlowSucceeded() : DeviceFlowFailed(error),
      );
    } on DeviceFlowException catch (e) {
      if (_cancellation.isCancelled ||
          e.code == DeviceFlowException.cancelled) {
        return;
      }
      _set(DeviceFlowFailed('$e'));
    } on Object catch (e) {
      if (_cancellation.isCancelled) return;
      _set(DeviceFlowFailed(describeError(e).message));
    }
  }

  /// Stops polling.
  void cancel() {
    if (_cancellation.isCancelled) return;
    _cancellation.cancel();
    if (_state is! DeviceFlowSucceeded && _state is! DeviceFlowFailed) {
      _set(const DeviceFlowCancelled());
    }
  }

  void _set(DeviceFlowState state) {
    if (_disposed) return;
    _state = state;
    notifyListeners();
  }

  @override
  void dispose() {
    cancel();
    _disposed = true;
    _onClose?.call();
    super.dispose();
  }
}
