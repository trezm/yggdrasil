import 'package:ygg_core/model.dart';

import 'analysis_loader.dart';
import 'highlighting.dart';
import 'session_store.dart';

/// Everything a review session talks to. Owned by the session: [close] is
/// called when the session is disposed.
final class SessionServices {
  SessionServices({
    required this.loader,
    required this.store,
    required this.highlighter,
    this.backend,
    this.onTokenChanged,
    this.initialSnapshot = const SessionSnapshot(),
    this.clock = DateTime.now,
    this.saveDelay = const Duration(milliseconds: 400),
    void Function()? onClose,
  }) : _onClose = onClose;

  final AnalysisLoader loader;
  final SessionStore store;
  final Highlighter highlighter;

  /// The code host's review API; null for local reviews.
  final ReviewBackend? backend;

  /// Updates the credentials used by the active review backend.
  final void Function(String token)? onTokenChanged;

  /// State to start from when the review is not persisted (the sample).
  final SessionSnapshot initialSnapshot;

  final DateTime Function() clock;

  /// How long changes are collected before they are written.
  final Duration saveDelay;

  final void Function()? _onClose;

  /// Releases what the services hold (HTTP clients, the highlighter).
  void close() {
    highlighter.dispose();
    _onClose?.call();
  }
}
