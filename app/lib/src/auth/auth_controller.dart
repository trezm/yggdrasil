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
    this.clientId = const String.fromEnvironment('YGG_GITHUB_CLIENT_ID'),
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
      if (await _tryAdopt(stored, TokenSource.keyring)) return;
      await _forget();
    }
    final gh = await _github.ghToken();
    if (gh != null && await _tryAdopt(gh, TokenSource.githubCli)) return;
    if (_status == AuthStatus.resolving) _set(AuthStatus.signedOut);
  }

  /// Signs in with the GitHub CLI's token. Not saved: `gh` keeps it.
  Future<void> signInWithGitHubCli() => _attempt(() async {
    final token = await _github.ghToken();
    if (token == null) {
      _error =
          'The GitHub CLI is not installed or not signed in. Run '
          '`gh auth login` in a terminal, then try again.';
      return;
    }
    await _tryAdopt(token, TokenSource.githubCli, explain: true);
  });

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
      onToken: (token) async {
        if (!await _tryAdopt(token, TokenSource.deviceFlow, explain: true)) {
          return _error ?? 'Sign-in failed.';
        }
        await _save(token);
        return null;
      },
      onClose: client.close,
    );
    unawaited(controller.run());
    return controller;
  }

  /// Forgets the token (and removes a saved one).
  Future<void> signOut() async {
    await _forget();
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
  /// adopted; when GitHub cannot be reached it is adopted unverified.
  Future<bool> _tryAdopt(
    String token,
    TokenSource source, {
    bool explain = false,
  }) async {
    try {
      final user = await _github.viewer(token);
      _adopt(token, source, user: user);
      return true;
    } on GitHubAuthException {
      if (explain) {
        _error =
            'GitHub rejected this ${source.label}. It may be expired or '
            'revoked.';
      }
      return false;
    } on Object catch (e) {
      _adopt(token, source);
      _notice =
          'Could not verify the sign-in with GitHub. '
          '${describeError(e, secret: token).message}';
      return true;
    }
  }

  void _adopt(String token, TokenSource source, {GitHubUser? user}) {
    _token = token;
    _source = source;
    _user = user;
    _notice = null;
    _error = null;
    _set(AuthStatus.signedIn);
  }

  Future<void> _save(String token) async {
    try {
      await _store.write(token);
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
    super.dispose();
  }
}
