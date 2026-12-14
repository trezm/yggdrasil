import 'dart:async';
import 'dart:convert';

import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:material_ui/material_ui.dart';
import 'package:ygg_sources/ygg_sources.dart';
import 'package:yggdrasil/src/auth/token_store.dart';

import '../support/app_harness.dart';
import '../support/harness.dart';

const _deviceToken = 'gho_device_flow_token';

class _PendingVerification extends FakeGitHubAccess {
  final result = Completer<GitHubUser>();

  @override
  Future<GitHubUser> viewer(String token) => result.future;
}

final _dialogSignIn = find.descendant(
  of: find.byType(AlertDialog),
  matching: find.widgetWithText(FilledButton, 'Sign in'),
);
final _dialogField = find.descendant(
  of: find.byType(AlertDialog),
  matching: find.byType(TextField),
);

/// GitHub's device-flow endpoints: the token request answers with
/// [tokenAnswers] in turn, repeating the last one.
http.Client _github(List<Map<String, Object?>> tokenAnswers) {
  var polls = 0;
  return MockClient((request) async {
    if (request.url.path == '/login/device/code') {
      return http.Response(
        jsonEncode({
          'device_code': 'secret-device-code',
          'user_code': 'WDJB-MJHT',
          'verification_uri': 'https://github.com/login/device',
          'expires_in': 900,
          'interval': 1,
        }),
        200,
      );
    }
    final answer =
        tokenAnswers[polls < tokenAnswers.length
            ? polls
            : tokenAnswers.length - 1];
    polls++;
    return http.Response(jsonEncode(answer), 200);
  });
}

void main() {
  late FakeGitHubAccess github;
  late MemoryTokenStore tokens;
  late List<Uri> opened;

  setUp(() {
    github = FakeGitHubAccess(
      users: {_deviceToken: const GitHubUser(login: 'dana')},
    );
    tokens = MemoryTokenStore();
    opened = [];
  });

  Future<void> openSignIn(
    WidgetTester tester, {
    String clientId = 'cid',
  }) async {
    useDesktopWindow(tester);
    await pumpApp(
      tester,
      fakeAppServices(
        github: github,
        tokens: tokens,
        clientId: clientId,
        openedUrls: opened,
      ),
    );
    await tester.tap(find.text('Sign in'));
    await tester.pumpAndSettle();
  }

  /// Lets dialog transitions finish (the device-flow dialog animates a
  /// spinner, so it never settles).
  Future<void> settleDialogs(WidgetTester tester) async {
    for (var i = 0; i < 6; i++) {
      await tester.pump(const Duration(milliseconds: 100));
    }
  }

  Future<void> poll(WidgetTester tester) async {
    for (var i = 0; i < 3; i++) {
      await tester.pump(const Duration(milliseconds: 1100));
    }
  }

  testWidgets('device flow: shows the code, opens GitHub, signs in', (
    tester,
  ) async {
    github.clientFactory = () => _github([
      {'error': 'authorization_pending'},
      {'access_token': _deviceToken, 'token_type': 'bearer'},
    ]);
    await openSignIn(tester);
    await tester.tap(find.text('Sign in with browser'));
    await settleDialogs(tester);
    expect(find.text('WDJB-MJHT'), findsOneWidget);
    expect(find.byTooltip('Copy code'), findsOneWidget);
    expect(opened, [Uri.parse('https://github.com/login/device')]);
    expect(find.textContaining('Waiting for you to authorize'), findsOneWidget);

    await poll(tester);
    await tester.pumpAndSettle();
    expect(find.text('Sign in with your browser'), findsNothing);
    expect(find.text('dana'), findsOneWidget);
    expect(tokens.token, _deviceToken);
  });

  testWidgets('device flow: cancel stops polling', (tester) async {
    github.clientFactory = () => _github([
      {'error': 'authorization_pending'},
    ]);
    await openSignIn(tester);
    await tester.tap(find.text('Sign in with browser'));
    await settleDialogs(tester);
    await tester.tap(find.text('Cancel'));
    // Let the interrupted poll interval run out.
    await tester.pump(const Duration(seconds: 1));
    await tester.pumpAndSettle();
    expect(find.text('Sign in with your browser'), findsNothing);
    expect(find.text('Sign in'), findsOneWidget);
    expect(tokens.token, isNull);
  });

  testWidgets('device flow: a denial is explained', (tester) async {
    github.clientFactory = () => _github([
      {'error': 'access_denied'},
    ]);
    await openSignIn(tester);
    await tester.tap(find.text('Sign in with browser'));
    await settleDialogs(tester);
    await poll(tester);
    expect(find.text('Sign-in was denied.'), findsOneWidget);
    expect(find.text('Close'), findsOneWidget);
  });

  testWidgets('cancelling during verification discards the login', (
    tester,
  ) async {
    final pending = _PendingVerification();
    github = pending;
    github.clientFactory = () => _github([
      {'access_token': _deviceToken},
    ]);
    await openSignIn(tester);
    await tester.tap(find.text('Sign in with browser'));
    await settleDialogs(tester);
    await poll(tester);
    expect(find.text('Signing in…'), findsOneWidget);
    await tester.tap(find.text('Cancel'));
    pending.result.complete(const GitHubUser(login: 'dana'));
    await tester.pumpAndSettle();
    expect(find.text('dana'), findsNothing);
    expect(tokens.token, isNull);
  });

  testWidgets('without a client id the browser option is disabled', (
    tester,
  ) async {
    await openSignIn(tester, clientId: '');
    final button = tester.widget<OutlinedButton>(
      find.widgetWithText(OutlinedButton, 'Sign in with browser'),
    );
    expect(button.onPressed, isNull);
    expect(find.textContaining('YGG_GITHUB_CLIENT_ID'), findsOneWidget);
  });

  testWidgets('a pasted token signs in and closes the dialog', (tester) async {
    github.users['ghp_pasted_token_1'] = const GitHubUser(login: 'erin');
    await openSignIn(tester);
    await tester.enterText(_dialogField, 'ghp_wrong_token_00');
    await tester.pump();
    await tester.tap(_dialogSignIn);
    await tester.pumpAndSettle();
    expect(find.textContaining('rejected'), findsOneWidget);

    await tester.enterText(_dialogField, 'ghp_pasted_token_1');
    await tester.pump();
    await tester.tap(_dialogSignIn);
    await tester.pumpAndSettle();
    expect(find.text('Sign in to GitHub'), findsNothing);
    expect(find.text('erin'), findsOneWidget);
  });

  testWidgets('a broken keyring is reported on the home screen', (
    tester,
  ) async {
    github.users['ghp_pasted_token_1'] = const GitHubUser(login: 'erin');
    tokens.unavailable = true;
    await openSignIn(tester);
    await tester.enterText(_dialogField, 'ghp_pasted_token_1');
    await tester.pump();
    await tester.tap(_dialogSignIn);
    await tester.pumpAndSettle();
    expect(find.textContaining('keyring is not available'), findsOneWidget);
  });

  testWidgets('CLI sign-in owns its credentials and can switch accounts', (
    tester,
  ) async {
    github.users['first'] = const GitHubUser(login: 'first-user');
    github.users['replacement'] = const GitHubUser(login: 'second-user');
    github.cliToken = 'first';
    tokens.unavailable = true;
    useDesktopWindow(tester);
    await pumpApp(tester, fakeAppServices(github: github, tokens: tokens));
    await tester.pumpAndSettle();
    expect(find.textContaining('keyring is not available'), findsNothing);
    await tester.tap(find.text('first-user'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Switch account…'));
    await tester.pumpAndSettle();
    github.cliToken = 'rejected';
    await tester.tap(find.text('Use gh login'));
    await tester.pumpAndSettle();
    expect(find.textContaining('rejected'), findsOneWidget);
    github.cliToken = 'replacement';
    await tester.tap(find.text('Use gh login'));
    await tester.pumpAndSettle();
    expect(find.text('second-user'), findsOneWidget);
    expect(github.requestCalls, 2);
    expect(tokens.token, isNull);
  });
}
