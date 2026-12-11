import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:ygg_core/model.dart';
import 'package:yggdrasil/src/app/app_services.dart';
import 'package:yggdrasil/src/session/analysis_loader.dart';
import 'package:yggdrasil/src/session/change_sources.dart';
import 'package:yggdrasil/src/session/error_text.dart';
import 'package:yggdrasil/src/session/github_host.dart';
import 'package:yggdrasil/src/session/review_spec.dart';
import 'package:yggdrasil/src/session/session_store.dart';

const _token = 'gho_never_leaves_github_com';
const _evil = PullRequestRef(
  host: 'github.com.evil.example',
  owner: 'o',
  repo: 'r',
  number: 1,
);

void main() {
  test('a token is only paired with github.com', () {
    var clients = 0;
    http.Client client() {
      clients++;
      return MockClient((_) async => http.Response('{}', 200));
    }

    for (final host in ['github.com.evil.example', 'ghe.example', 'GitHub']) {
      expect(
        () => gitHubApiFor(
          PullRequestRef(host: host, owner: 'o', repo: 'r', number: 1),
          _token,
          client: client,
        ),
        throwsA(
          isA<UnsupportedHostException>().having(
            (e) => '$e',
            'message',
            'Only github.com pull requests are supported; $host is not.',
          ),
        ),
      );
    }
    expect(clients, 0, reason: 'no client is built for a foreign host');
    expect(
      () => gitHubApiFor(
        const PullRequestRef(owner: 'o', repo: 'r', number: 1),
        null,
        client: client,
      ),
      throwsA(isA<SignInRequiredException>()),
    );
    gitHubApiFor(
      const PullRequestRef(
        host: 'GitHub.COM',
        owner: 'o',
        repo: 'r',
        number: 1,
      ),
      _token,
      client: client,
    );
    expect(clients, 1);
  });

  test('the change source refuses a foreign host without a request', () {
    final requests = <http.BaseRequest>[];
    final client = MockClient((r) async {
      requests.add(r);
      return http.Response('{}', 200);
    });
    for (final spec in [
      const PullRequestSpec(_evil),
      const PullRequestSpec(_evil, clonePath: '/src/r'),
    ]) {
      expect(
        () => createChangeSource(ReviewTarget(spec, token: _token), client),
        throwsA(isA<UnsupportedHostException>()),
      );
    }
    expect(requests, isEmpty);
  });

  test('the loader reports a foreign host in plain words', () async {
    final job = const IsolateAnalysisLoader().start(
      const ReviewTarget(PullRequestSpec(_evil), token: _token),
      (_) {},
    );
    Object? error;
    try {
      await job.result;
    } on Object catch (e) {
      error = e;
    }
    expect(error, isA<UnsupportedHostException>());
    final text = describeError(error!, secret: _token);
    expect(
      text.message,
      'Only github.com pull requests are supported; '
      'github.com.evil.example is not.',
    );
    expect(text.remedy, ErrorRemedy.changeInput);
  });

  test('the live session factory builds no backend for a foreign host', () {
    final session = liveSessionFactory(MemorySessionStore())(
      const PullRequestSpec(_evil),
      _token,
    );
    addTearDown(session.dispose);
    expect(session.hasBackend, isFalse);
  });
}
