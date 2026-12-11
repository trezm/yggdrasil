import 'dart:async';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:ygg_core/model.dart';
import 'package:ygg_sources/ygg_sources.dart';
import 'package:yggdrasil/src/session/analysis_loader.dart';
import 'package:yggdrasil/src/session/change_sources.dart';
import 'package:yggdrasil/src/session/review_spec.dart';

import '../support/git_fixture.dart';

ChangeSource _throwingSource(ReviewTarget target, http.Client client) =>
    throw StateError('boom');

void main() {
  late Directory dir;
  setUpAll(() async => dir = await createPolyglotRepo());
  tearDownAll(() => dir.deleteSync(recursive: true));

  test('analyses a local range in an isolate and streams progress', () async {
    final stages = <AnalysisStage>[];
    final job = const IsolateAnalysisLoader().start(
      ReviewTarget(
        LocalRangeSpec(repoPath: dir.path, base: 'main', head: 'feature'),
      ),
      (p) => stages.add(p.stage),
    );
    final analysis = await job.result;
    expect(analysis.graph.blocks, isNotEmpty);
    expect(stages.first, AnalysisStage.fetchingChanges);
    expect(stages, contains(AnalysisStage.parsing));
    expect(stages.last, AnalysisStage.done);
  });

  test('errors cross the isolate boundary as typed exceptions', () async {
    final job = const IsolateAnalysisLoader().start(
      ReviewTarget(
        LocalRangeSpec(repoPath: dir.path, base: 'main', head: 'no-such-rev'),
      ),
      (_) {},
    );
    await expectLater(job.result, throwsA(isA<GitException>()));
  });

  test('a pull request without a token asks to sign in', () async {
    final job = const IsolateAnalysisLoader().start(
      const ReviewTarget(
        PullRequestSpec(PullRequestRef(owner: 'o', repo: 'r', number: 1)),
      ),
      (_) {},
    );
    await expectLater(job.result, throwsA(isA<SignInRequiredException>()));
  });

  test('a failing source factory is reported', () async {
    final job = const IsolateAnalysisLoader(
      sourceFactory: _throwingSource,
    ).start(const ReviewTarget(SampleSpec()), (_) {});
    await expectLater(job.result, throwsA(isA<StateError>()));
  });

  test('a cancelled job reports nothing', () async {
    var progress = 0;
    final job = const IsolateAnalysisLoader().start(
      ReviewTarget(
        LocalRangeSpec(repoPath: dir.path, base: 'main', head: 'feature'),
      ),
      (_) => progress++,
    );
    job.cancel();
    var completed = false;
    unawaited(job.result.then((_) => completed = true, onError: (_) {}));
    await Future<void>.delayed(const Duration(seconds: 2));
    expect(progress, 0);
    expect(completed, isFalse);
  });
}
