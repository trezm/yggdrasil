import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:test/test.dart';
import 'package:ygg_sources/ygg_sources.dart';

/// Fake time: sleeping advances the clock instantly.
final class FakeTime {
  DateTime now = DateTime.utc(2026, 1, 1);
  final sleeps = <Duration>[];

  Future<void> sleep(Duration d) async {
    sleeps.add(d);
    now = now.add(d);
  }
}

http.Response _json(Object body, {int status = 200}) => http.Response(
  jsonEncode(body),
  status,
  headers: {'content-type': 'application/json'},
);

void main() {
  group('DeviceFlow', () {
    late FakeTime time;
    late List<http.Request> requests;
    late List<http.Response Function()> tokenResponses;

    DeviceFlow flow({String host = 'github.com'}) => DeviceFlow(
      client: MockClient((request) async {
        requests.add(request);
        if (request.url.path == '/login/device/code') {
          return _json({
            'device_code': '3584d83530557fdd1f46af8289938c8ef79f9dc5',
            'user_code': 'WDJB-MJHT',
            'verification_uri': 'https://github.com/login/device',
            'expires_in': 900,
            'interval': 5,
          });
        }
        return tokenResponses.removeAt(0)();
      }),
      host: host,
      sleep: time.sleep,
      clock: () => time.now,
    );

    setUp(() {
      time = FakeTime();
      requests = [];
      tokenResponses = [];
    });

    test('start requests a code with repo scope by default', () async {
      final code = await flow().start('Iv1.abc');
      expect(code.userCode, 'WDJB-MJHT');
      expect(code.verificationUri, 'https://github.com/login/device');
      expect(code.deviceCode, '3584d83530557fdd1f46af8289938c8ef79f9dc5');
      expect(code.expiresIn, 900);
      expect(code.interval, 5);
      expect(code.expiresAt, time.now.add(const Duration(seconds: 900)));

      final request = requests.single;
      expect(request.method, 'POST');
      expect(request.url.toString(), 'https://github.com/login/device/code');
      expect(request.headers['Accept'], 'application/json');
      expect(request.bodyFields, {'client_id': 'Iv1.abc', 'scope': 'repo'});
    });

    test('start on an Enterprise host, custom scopes', () async {
      await flow(
        host: 'ghe.example.com',
      ).start('id', scopes: ['repo', 'read:org']);
      expect(
        requests.single.url.toString(),
        'https://ghe.example.com/login/device/code',
      );
      expect(requests.single.bodyFields['scope'], 'repo read:org');
    });

    test('start reports GitHub errors', () async {
      final f = DeviceFlow(
        client: MockClient(
          (_) async => _json({
            'error': 'device_flow_disabled',
            'error_description': 'Device flow is disabled for this app.',
          }, status: 400),
        ),
        sleep: time.sleep,
        clock: () => time.now,
      );
      await expectLater(
        f.start('id'),
        throwsA(
          isA<DeviceFlowException>().having(
            (e) => e.code,
            'code',
            'device_flow_disabled',
          ),
        ),
      );
    });

    test('pending → success, polling every interval', () async {
      final f = flow();
      final code = await f.start('Iv1.abc');
      tokenResponses = [
        () => _json({
          'error': 'authorization_pending',
          'error_description': 'pending',
        }),
        () => _json({'error': 'authorization_pending'}),
        () => _json({
          'access_token': 'gho_TOKEN',
          'token_type': 'bearer',
          'scope': 'repo',
        }),
      ];
      expect(await f.waitForToken(code), 'gho_TOKEN');
      expect(time.sleeps, List.filled(3, const Duration(seconds: 5)));
      final polls = requests.skip(1).toList();
      expect(polls, hasLength(3));
      for (final poll in polls) {
        expect(
          poll.url.toString(),
          'https://github.com/login/oauth/access_token',
        );
        expect(poll.headers['Accept'], 'application/json');
        expect(poll.bodyFields, {
          'client_id': 'Iv1.abc',
          'device_code': '3584d83530557fdd1f46af8289938c8ef79f9dc5',
          'grant_type': 'urn:ietf:params:oauth:grant-type:device_code',
        });
      }
    });

    test(
      'retains and rotates expiring device credentials without a secret',
      () async {
        final f = flow();
        final code = await f.start('client');
        tokenResponses = [
          () => _json({
            'access_token': 'first',
            'expires_in': 300,
            'refresh_token': 'rotate-me',
          }),
          () => _json({
            'access_token': 'second',
            'expires_in': 600,
            'refresh_token': 'next',
          }),
        ];
        final first = await f.waitForCredentials(code);
        expect(first.expiresAt, time.now.add(const Duration(seconds: 300)));
        final next = await f.refresh(code.clientId, first.refreshToken!);
        expect(
          requests.last.url.toString(),
          'https://github.com/login/oauth/access_token',
        );
        expect(requests.last.bodyFields, {
          'client_id': 'client',
          'grant_type': 'refresh_token',
          'refresh_token': 'rotate-me',
        });
        expect(next.accessToken, 'second');
        expect(next.refreshToken, 'next');
        expect(next.expiresAt, time.now.add(const Duration(seconds: 600)));
        expect(next.toString(), isNot(contains('second')));
      },
    );

    test('a rejected refresh does not echo GitHub response details', () async {
      tokenResponses = [
        () => _json({
          'error': 'bad_refresh_token',
          'error_description': 'private-value',
        }),
      ];
      await expectLater(
        flow().refresh('client', 'private-value'),
        throwsA(
          isA<DeviceFlowException>()
              .having((e) => e.code, 'code', 'bad_refresh_token')
              .having(
                (e) => e.toString(),
                'message',
                isNot(contains('private-value')),
              ),
        ),
      );
    });

    test('slow_down uses the returned interval, else adds 5 seconds', () async {
      final f = flow();
      final code = await f.start('id');
      tokenResponses = [
        () => _json({'error': 'slow_down', 'interval': 10}),
        () => _json({'error': 'slow_down'}),
        () => _json({'access_token': 't'}),
      ];
      await f.waitForToken(code);
      expect(time.sleeps.map((d) => d.inSeconds), [5, 10, 15]);
    });

    test('expired_token from GitHub', () async {
      final f = flow();
      final code = await f.start('id');
      tokenResponses = [
        () => _json({'error': 'expired_token'}),
      ];
      await expectLater(
        f.waitForToken(code),
        throwsA(
          isA<DeviceFlowException>().having(
            (e) => e.code,
            'code',
            'expired_token',
          ),
        ),
      );
    });

    test('stops polling at expiry', () async {
      final f = flow();
      final code = await f.start('id');
      tokenResponses = List.filled(
        1000,
        () => _json({'error': 'authorization_pending'}),
        growable: true,
      );
      await expectLater(
        f.waitForToken(code),
        throwsA(
          isA<DeviceFlowException>().having(
            (e) => e.code,
            'code',
            'expired_token',
          ),
        ),
      );
      // 900 s / 5 s: the 180th wait reaches the expiry and is not followed by
      // a poll.
      expect(requests.length - 1, 179);
    });

    test('access_denied', () async {
      final f = flow();
      final code = await f.start('id');
      tokenResponses = [
        () => _json({'error': 'access_denied'}),
      ];
      await expectLater(
        f.waitForToken(code),
        throwsA(
          isA<DeviceFlowException>()
              .having((e) => e.code, 'code', 'access_denied')
              .having((e) => '$e', 'toString', contains('denied')),
        ),
      );
    });

    test('other errors are reported with their code', () async {
      final f = flow();
      final code = await f.start('id');
      tokenResponses = [
        () => _json({
          'error': 'incorrect_device_code',
          'error_description': 'bad',
        }),
      ];
      await expectLater(
        f.waitForToken(code),
        throwsA(
          isA<DeviceFlowException>()
              .having((e) => e.code, 'code', 'incorrect_device_code')
              .having((e) => e.description, 'description', 'bad'),
        ),
      );
    });

    test('non-JSON response', () async {
      final f = flow();
      final code = await f.start('id');
      tokenResponses = [() => http.Response('<html>', 502)];
      await expectLater(
        f.waitForToken(code),
        throwsA(
          isA<DeviceFlowException>().having(
            (e) => e.code,
            'code',
            'unexpected_response',
          ),
        ),
      );
    });

    test('cancellation interrupts a sleep', () async {
      final realSleeps = Completer<void>();
      final f = DeviceFlow(
        client: MockClient((request) async {
          requests.add(request);
          return _json({
            'device_code': 'd',
            'user_code': 'u',
            'verification_uri': 'v',
            'expires_in': 900,
            'interval': 5,
          });
        }),
        sleep: (_) => realSleeps.future,
        clock: () => time.now,
      );
      final code = await f.start('id');
      final cancellation = DeviceFlowCancellation();
      final result = f.waitForToken(code, cancellation: cancellation);
      cancellation.cancel();
      await expectLater(
        result,
        throwsA(
          isA<DeviceFlowException>().having((e) => e.code, 'code', 'cancelled'),
        ),
      );
      expect(requests, hasLength(1), reason: 'no token poll after cancel');
    });

    test('cancellation during a poll discards the response', () async {
      final f = flow();
      final code = await f.start('id');
      final cancellation = DeviceFlowCancellation();
      tokenResponses = [
        () {
          cancellation.cancel();
          return _json({'access_token': 't'});
        },
      ];
      await expectLater(
        f.waitForToken(code, cancellation: cancellation),
        throwsA(
          isA<DeviceFlowException>().having((e) => e.code, 'code', 'cancelled'),
        ),
      );
    });

    test('exception text never contains the device code or token', () async {
      final f = flow();
      final code = await f.start('id');
      tokenResponses = [
        () => _json({'error': 'access_denied'}),
      ];
      try {
        await f.waitForToken(code);
      } on DeviceFlowException catch (e) {
        expect('$e', isNot(contains(code.deviceCode)));
      }
    });
  });

  group('GhCli', () {
    test('tries Homebrew when gh is missing from the GUI PATH', () async {
      final calls = <String>[];
      final gh = GhCli(
        fallbackExecutables: const [
          '/opt/homebrew/bin/gh',
          '/usr/local/bin/gh',
        ],
        runner: (exe, args, {workingDirectory, environment}) async {
          calls.add(exe);
          expect(args, ['auth', 'token', '--hostname', 'github.com']);
          expect(environment?['GH_PROMPT_DISABLED'], '1');
          if (exe == 'gh') throw ProcessException(exe, args, 'missing', 2);
          return RunResult(exitCode: 0, stdout: utf8.encode('from-keyring\n'));
        },
      );
      expect(await gh.readToken(), 'from-keyring');
      expect(calls, ['gh', '/opt/homebrew/bin/gh']);
    });

    test('does not switch installations after a failed login', () async {
      final gh = GhCli(
        fallbackExecutables: const ['other-gh'],
        runner: (exe, args, {workingDirectory, environment}) async {
          expect(exe, 'gh');
          return const RunResult(exitCode: 1);
        },
      );
      expect(await gh.readToken(), isNull);
    });

    test(
      'reports a blocked executable without exposing process output',
      () async {
        final gh = GhCli(
          executable: '/test/gh',
          runner: (exe, args, {workingDirectory, environment}) =>
              throw ProcessException(exe, args, 'secret', 13),
        );
        await expectLater(gh.readToken(), throwsA(GhCliFailure.accessDenied));
        expect(await gh.token(), isNull);
      },
    );

    test('returns the token from gh auth token', () async {
      final calls = <List<String>>[];
      final gh = GhCli(
        runner: (exe, args, {workingDirectory, environment}) async {
          calls.add([exe, ...args]);
          return RunResult(exitCode: 0, stdout: utf8.encode('gho_abc123\n'));
        },
      );
      expect(await gh.token(host: 'ghe.example.com'), 'gho_abc123');
      expect(calls.single, [
        'gh',
        'auth',
        'token',
        '--hostname',
        'ghe.example.com',
      ]);
    });

    test('defaults to github.com', () async {
      List<String>? args;
      await GhCli(
        runner: (exe, a, {workingDirectory, environment}) async {
          args = a;
          return const RunResult(exitCode: 0);
        },
      ).token();
      expect(args, ['auth', 'token', '--hostname', 'github.com']);
    });

    test('null when gh is not installed', () async {
      final gh = GhCli(
        runner: (exe, args, {workingDirectory, environment}) =>
            throw ProcessException(exe, args, 'No such file or directory', 2),
      );
      expect(await gh.token(), isNull);
    });

    test('null when not logged in', () async {
      final gh = GhCli(
        runner: (exe, args, {workingDirectory, environment}) async => RunResult(
          exitCode: 1,
          stderr: utf8.encode('no oauth token found for github.com\n'),
        ),
      );
      expect(await gh.token(), isNull);
    });

    test('null on empty output', () async {
      final gh = GhCli(
        runner: (exe, args, {workingDirectory, environment}) async =>
            RunResult(exitCode: 0, stdout: utf8.encode('\n')),
      );
      expect(await gh.token(), isNull);
    });
  });
}
