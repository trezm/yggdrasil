import 'dart:async';
import 'dart:convert';

import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:ygg_sources/ygg_sources.dart';
import 'package:yggdrasil/src/auth/auth_controller.dart';
import 'package:yggdrasil/src/auth/token_store.dart';

import '../support/app_harness.dart';

const _stored = 'gho_stored_token_1';
const _cli = 'gho_cli_token_22';
const _pat = 'ghp_pasted_token_333';
const _alice = GitHubUser(login: 'alice');
const _bob = GitHubUser(login: 'bob');

void main() {
  late MemoryTokenStore store;
  late FakeGitHubAccess github;
  late AuthController auth;

  setUp(() {
    store = MemoryTokenStore();
    github = FakeGitHubAccess(
      users: {_stored: _alice, _cli: _bob, _pat: _alice},
    );
    auth = AuthController(store: store, github: github, clientId: '');
  });
  tearDown(() => auth.dispose());

  group('start-up resolution', () {
    test('the standard build has a public device-flow client ID', () {
      final defaults = AuthController(store: store, github: github);
      addTearDown(defaults.dispose);
      expect(defaults.deviceFlowAvailable, isTrue);
    });

    test('a valid stored token wins over the GitHub CLI', () async {
      store.token = _stored;
      github.cliToken = _cli;
      await auth.resolve();
      expect(auth.status, AuthStatus.signedIn);
      expect(auth.token, _stored);
      expect(auth.user?.login, 'alice');
      expect(auth.source, TokenSource.keyring);
    });

    test('a rejected stored token is removed; the CLI is next', () async {
      store.token = 'gho_revoked_token';
      github.cliToken = _cli;
      await auth.resolve();
      expect(store.token, isNull);
      expect(auth.token, _cli);
      expect(auth.source, TokenSource.githubCli);
    });

    test('without any token the user is signed out', () async {
      await auth.resolve();
      expect(auth.status, AuthStatus.signedOut);
      expect(auth.token, isNull);
    });

    test(
      'a token that cannot be verified offline is kept, with a notice',
      () async {
        store.token = _stored;
        github.viewerError = GitHubException(message: 'Network error: refused');
        await auth.resolve();
        expect(auth.status, AuthStatus.signedIn);
        expect(auth.user, isNull);
        expect(auth.notice, startsWith('Could not verify the sign-in'));
        expect(auth.notice, isNot(contains(_stored)));
      },
    );

    test('an unavailable keyring falls through to the CLI', () async {
      store.unavailable = true;
      github.cliToken = _cli;
      await auth.resolve();
      expect(auth.keyringUnavailable, isTrue);
      expect(auth.source, TokenSource.githubCli);
    });
  });

  group('expiring GitHub credentials', () {
    const id = 'our-app';
    const refresh = 'refresh-value';
    setUp(() {
      auth.dispose();
      auth = AuthController(store: store, github: github, clientId: id);
      store.token = encodeCredentials(
        DeviceCredentials(
          _stored,
          refreshToken: refresh,
          expiresAt: DateTime.utc(2000),
        ),
        id,
      );
      github.cliToken = _cli;
    });

    test(
      'rotates an expired pair before using the API and saves it together',
      () async {
        github.clientFactory = () => MockClient((request) async {
          expect(request.bodyFields['refresh_token'], refresh);
          return http.Response(
            jsonEncode({
              'access_token': _pat,
              'refresh_token': 'new-refresh',
              'expires_in': 3600,
            }),
            200,
          );
        });
        await auth.resolve();
        expect(auth.token, _pat);
        expect(auth.user?.login, 'alice');
        final saved = decodeCredentials(store.token!, id)!;
        expect(saved.accessToken, _pat);
        expect(saved.refreshToken, 'new-refresh');
        expect(saved.expiresAt!.isAfter(DateTime.now()), isTrue);
        expect(decodeCredentials(store.token!, 'other-app'), isNull);
        await auth.signOut();
        expect(store.token, isNull);
      },
    );

    test('falls back to gh after GitHub rejects a refresh token', () async {
      github.clientFactory = () => MockClient(
        (_) async => http.Response('{"error":"bad_refresh_token"}', 400),
      );
      await auth.resolve();
      expect(auth.token, _cli);
      expect(store.token, isNull);
    });

    test('keeps the pair if renewal fails offline', () async {
      final original = store.token;
      github.clientFactory = () =>
          MockClient((_) async => throw http.ClientException('offline'));
      await auth.resolve();
      expect(auth.notice, contains('Retrying'));
      expect(auth.token, _stored);
      expect(store.token, original);
    });

    testWidgets('a late rotation cannot sign the user back in after logout', (
      tester,
    ) async {
      store.token = encodeCredentials(
        DeviceCredentials(
          _stored,
          refreshToken: refresh,
          expiresAt: DateTime.now().add(const Duration(seconds: 90)),
        ),
        id,
      );
      final response = Completer<http.Response>();
      var started = false;
      github.clientFactory = () => MockClient((_) {
        started = true;
        return response.future;
      });
      await auth.resolve();
      await tester.pump(const Duration(seconds: 31));
      expect(started, isTrue);
      await auth.signOut();
      response.complete(http.Response('{"access_token":"other"}', 200));
      await tester.pump();
      expect(auth.isSignedIn, isFalse);
      expect(store.token, isNull);
    });
  });

  group('sign-in', () {
    setUp(() => auth.resolve());

    test('a personal access token is validated and saved', () async {
      await auth.signInWithToken('  $_pat\n');
      expect(auth.isSignedIn, isTrue);
      expect(auth.source, TokenSource.personalToken);
      expect(store.token, _pat);
    });

    test('a rejected token is not adopted and says why', () async {
      await auth.signInWithToken('ghp_wrong_token_0');
      expect(auth.isSignedIn, isFalse);
      expect(auth.error, contains('rejected'));
      expect(auth.error, isNot(contains('ghp_wrong_token_0')));
      expect(store.token, isNull);
    });

    test('a failed verification cannot replace a working sign-in', () async {
      await auth.signInWithToken(_pat);
      github.viewerError = GitHubException(message: 'offline');
      await auth.signInWithToken(_stored);
      expect(auth.error, contains('Could not verify'));
      expect(auth.token, _pat);
      expect(store.token, _pat);
    });

    test(
      'explicitly switching to gh removes the previous saved login',
      () async {
        await auth.signInWithToken(_pat);
        github.cliToken = _cli;
        await auth.signInWithGitHubCli();
        expect(auth.source, TokenSource.githubCli);
        expect(store.token, isNull);
      },
    );

    test('when the keyring fails the token is kept in memory', () async {
      store.unavailable = true;
      await auth.signInWithToken(_pat);
      expect(auth.isSignedIn, isTrue);
      expect(auth.keyringUnavailable, isTrue);
      expect(auth.token, _pat);
    });

    test('the CLI login, and a helpful error without it', () async {
      await auth.signInWithGitHubCli();
      expect(auth.error, contains('gh auth login'));
      github.cliToken = _cli;
      await auth.signInWithGitHubCli();
      expect(auth.user?.login, 'bob');
      expect(store.token, isNull, reason: 'gh keeps its own token');
    });

    test('sign out forgets the saved token', () async {
      await auth.signInWithToken(_pat);
      await auth.signOut();
      expect(auth.status, AuthStatus.signedOut);
      expect(auth.token, isNull);
      expect(store.token, isNull);
    });

    test('the device flow needs a client id', () {
      expect(auth.deviceFlowAvailable, isFalse);
      expect(auth.startDeviceFlow, throwsStateError);
    });
  });
}
