import 'dart:async';

import 'package:flutter/foundation.dart';
import 'package:ygg_sources/ygg_sources.dart';

import '../session/error_text.dart';
import 'device_flow_controller.dart';
import 'github_access.dart';
import 'token_store.dart';

/// Where the current token came from.
enum TokenSource {
  /// The OS keyring (a token saved by an earlier sign-in).
  keyring('saved sign-in'),

  /// `gh auth token`.
  githubCli('GitHub CLI'),

  /// The OAuth device flow.
  deviceFlow('browser sign-in'),

  /// A pasted personal access token.
  personalToken('personal access token');

  const TokenSource(this.label);

  /// Human-readable, e.g. "GitHub CLI".
  final String label;
}

/// Sign-in state.
enum AuthStatus { resolving, signedOut, signedIn }

/// The GitHub sign-in: resolves a token at start-up (stored → GitHub CLI →
/// signed out), validates it, and offers the CLI, the device flow and a
/// personal access token. The token is never logged, shown or put in a
/// message.
class AuthController extends ChangeNotifier {
  AuthController({
    required TokenStore store,
    required GitHubAccess github,
    // Public ID of the Yggdrasil OAuth app. Device flow uses no client secret.
    this.clientId = const String.fromEnvironment(
      'YGG_GITHUB_CLIENT_ID',
      defaultValue: 'Ov23liDTFmF5PmXEJ6RS',
    ),
  }) : _store = store,
       _github = github;

  final TokenStore _store;
  final GitHubAccess _github;

  /// OAuth app client id for the device flow; empty when none was compiled
  /// in.
  final String clientId;

  AuthStatus _status = AuthStatus.resolving;
  String? _token;
  GitHubUser? _user;
  TokenSource? _source;
  bool _keyringUnavailable = false;
  String? _notice;
  String? _error;
  bool _busy = false;
  bool _disposed = false;
  Timer? _renewal;
  int _generation = 0;

  AuthStatus get status => _status;
  bool get isSignedIn => _status == AuthStatus.signedIn;

  /// The token for API calls. Hand it only to code that talks to GitHub.
  String? get token => _token;

  /// The signed-in user; null while signed out or when the token could not be
  /// verified (offline).
  GitHubUser? get user => _user;
  TokenSource? get source => _source;

  /// The OS keyring failed; a new token is kept in memory for this run only.
  bool get keyringUnavailable => _keyringUnavailable;

  /// Information about the current state (e.g. "could not verify").
  String? get notice => _notice;

  /// Why the last sign-in attempt failed.
  String? get error => _error;

  /// A sign-in attempt is running.
  bool get busy => _busy;

  /// Whether the device flow can be offered.
  bool get deviceFlowAvailable => clientId.isNotEmpty;

  /// Resolves the start-up token. Call once.
  Future<void> resolve() async {
    _set(AuthStatus.resolving);
    String? stored;
    try {
      stored = await _store.read();
    } on TokenStoreUnavailableException {
      _keyringUnavailable = true;
    }
    if (stored != null && stored.isNotEmpty) {
      final credentials = decodeCredentials(stored, clientId);
      if (credentials != null) {
        if (await _restore(credentials)) return;
        await _forget();
      }
    }
    await _useCli(explain: false);
    if (_status == AuthStatus.resolving) _set(AuthStatus.signedOut);
  }

  Future<bool> _restore(DeviceCredentials saved) async {
    final expiry = saved.expiresAt;
    if (saved.refreshToken != null &&
        expiry != null &&
        expiry.isBefore(DateTime.now().add(_renewEarly))) {
      return _refresh(saved);
    }
    if (!await _tryAdopt(saved.accessToken, TokenSource.keyring)) return false;
    _scheduleRefresh(saved);
    return true;
  }

  static const _renewEarly = Duration(minutes: 1);

  void _scheduleRefresh(DeviceCredentials credentials, {Duration? retryIn}) {
    final expiry = credentials.expiresAt;
    if (_disposed || credentials.refreshToken == null || expiry == null) return;
    final remaining = expiry.difference(DateTime.now());
    final delay =
        retryIn ??
        (remaining > _renewEarly ? remaining - _renewEarly : remaining);
    _renewal?.cancel();
    _renewal = Timer(delay, () async {
      if (!await _refresh(credentials)) {
        await signOut();
        _error = 'Your GitHub sign-in expired. Sign in again.';
        _notify();
      }
    });
  }

  /// On startup a rejected pair falls through to gh. While running, never
  /// switch an open review to a different account without a user action.
  Future<bool> _refresh(DeviceCredentials previous) async {
    final generation = _generation;
    final client = _github.newClient();
    try {
      final next = await _github
          .deviceFlow(client)
          .refresh(clientId, previous.refreshToken!);
      if (_disposed || generation != _generation) return true;
      if (_user == null) {
        if (!await _tryAdopt(next.accessToken, TokenSource.keyring)) {
          return _disposed || generation != _generation;
        }
      } else {
        _adopt(next.accessToken, _source!, user: _user);
      }
      await _saveCredentials(next);
      return true;
    } on DeviceFlowException catch (e) {
      if (_disposed || generation != _generation) return true;
      if (e.code == 'bad_refresh_token') return false;
      // Don't discard the only refresh token on a transient failure.
      _adopt(
        previous.accessToken,
        TokenSource.keyring,
        user: _user,
        notice: 'Could not renew your GitHub sign-in. Retrying in a minute.',
      );
      _scheduleRefresh(previous, retryIn: const Duration(minutes: 1));
      return true;
    } finally {
      client.close();
    }
  }

  Future<void> _saveCredentials(DeviceCredentials credentials) async {
    _scheduleRefresh(credentials);
    await _save(encodeCredentials(credentials, clientId));
  }

  /// Signs in with the GitHub CLI's token. Not saved: `gh` keeps it.
  Future<void> signInWithGitHubCli() => _attempt(() => _useCli(explain: true));

  Future<void> _useCli({required bool explain}) async {
    try {
      final token = await _github.ghToken();
      if (token == null) {
        if (explain) {
          _error =
              'Run gh auth login --hostname github.com in a terminal, then try again.';
        }
        return;
      }
      final replacingSavedLogin = isSignedIn && source != TokenSource.githubCli;
      if (await _tryAdopt(token, TokenSource.githubCli, explain: explain) &&
          replacingSavedLogin) {
        await _forget();
      }
    } on GhCliFailure catch (failure) {
      if (!explain) return;
      _error = switch (failure) {
        GhCliFailure.unavailable =>
          'Could not find gh. Install the GitHub CLI or sign in with your browser.',
        GhCliFailure.accessDenied =>
          'The system blocked access to gh. Check its permissions or choose another sign-in method.',
        GhCliFailure.timedOut =>
          'The GitHub CLI timed out. Check gh auth status in a terminal.',
      };
    }
  }

  /// Signs in with a personal access token and saves it.
  Future<void> signInWithToken(String token) => _attempt(() async {
    final trimmed = token.trim();
    if (trimmed.isEmpty || trimmed.contains(RegExp(r'\s'))) {
      _error = 'That does not look like a token.';
      return;
    }
    if (await _tryAdopt(trimmed, TokenSource.personalToken, explain: true)) {
      await _save(trimmed);
    }
  });

  /// Starts the device flow; the caller shows and disposes the controller.
  /// Throws [StateError] when no client id was compiled in.
  DeviceFlowController startDeviceFlow() {
    if (!deviceFlowAvailable) {
      throw StateError('No OAuth client id was compiled in');
    }
    _error = null;
    final client = _github.newClient();
    final controller = DeviceFlowController(
      flow: _github.deviceFlow(client),
      clientId: clientId,
      onToken: (credentials, cancellation) async {
        if (!await _tryAdopt(
          credentials.accessToken,
          TokenSource.deviceFlow,
          explain: true,
          cancellation: cancellation,
        )) {
          return _error ?? 'Sign-in failed.';
        }
        await _saveCredentials(credentials);
        return null;
      },
      onClose: client.close,
    );
    unawaited(controller.run());
    return controller;
  }

  /// Forgets the token (and removes a saved one).
  Future<void> signOut() async {
    _generation++;
    _renewal?.cancel();
    if (source != TokenSource.githubCli) await _forget();
    _token = null;
    _user = null;
    _source = null;
    _notice = null;
    _error = null;
    _set(AuthStatus.signedOut);
  }

  Future<void> _attempt(Future<void> Function() body) async {
    if (_busy) return;
    _busy = true;
    _error = null;
    _notify();
    try {
      await body();
    } finally {
      _busy = false;
      _notify();
    }
  }

  /// Validates [token] and signs in with it. A token GitHub rejects is not
  /// adopted. Keep an existing login offline, but never save a new token
  /// GitHub could not verify.
  Future<bool> _tryAdopt(
    String token,
    TokenSource source, {
    bool explain = false,
    DeviceFlowCancellation? cancellation,
  }) async {
    final generation = _generation;
    bool stale() =>
        _disposed ||
        generation != _generation ||
        (cancellation?.isCancelled ?? false);
    try {
      final user = await _github.viewer(token);
      if (stale()) return false;
      _adopt(token, source, user: user);
      return true;
    } on GitHubAuthException {
      if (stale()) return false;
      if (explain) {
        _error =
            'GitHub rejected this ${source.label}. It may be expired or '
            'revoked.';
      }
      return false;
    } on Object catch (e) {
      if (stale()) return false;
      final message =
          'Could not verify the sign-in with GitHub. '
          '${describeError(e, secret: token).message}';
      if (explain) {
        _error = message;
        return false;
      }
      _adopt(token, source, notice: message);
      return true;
    }
  }

  void _adopt(
    String token,
    TokenSource source, {
    GitHubUser? user,
    String? notice,
  }) {
    _generation++;
    _renewal?.cancel();
    _token = token;
    _source = source;
    _user = user;
    _notice = notice;
    _error = null;
    _set(AuthStatus.signedIn);
  }

  Future<void> _save(String token) async {
    try {
      await _store.write(token);
      if (_keyringUnavailable) {
        _keyringUnavailable = false;
        _notify();
      }
    } on TokenStoreUnavailableException {
      _keyringUnavailable = true;
      _notify();
    }
  }

  Future<void> _forget() async {
    try {
      await _store.delete();
    } on TokenStoreUnavailableException {
      _keyringUnavailable = true;
    }
  }

  void _set(AuthStatus status) {
    _status = status;
    _notify();
  }

  void _notify() {
    if (!_disposed) notifyListeners();
  }

  @override
  void dispose() {
    _disposed = true;
    _renewal?.cancel();
    super.dispose();
  }
}
