import 'dart:convert';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:ygg_core/model.dart';
import 'package:yggdrasil/src/session/review_spec.dart';
import 'package:yggdrasil/src/session/session_store.dart';

void main() {
  late Directory dir;
  late FileSessionStore store;
  setUp(() {
    dir = Directory.systemTemp.createTempSync('ygg_store');
    store = FileSessionStore(dir);
  });
  tearDown(() => dir.deleteSync(recursive: true));

  final snapshot = SessionSnapshot(
    drafts: [
      DraftComment(
        id: 'd1',
        anchor: const CommentAnchor(
          path: 'src/a.rs',
          side: DiffSide.base,
          line: 12,
          startLine: 10,
          startSide: DiffSide.head,
        ),
        body: 'Hm',
        blockId: 'src/a.rs#a',
        createdAt: DateTime.utc(2026, 12, 1),
      ),
    ],
    viewed: const {'src/a.rs#a': 'fp1'},
    body: 'Overall',
  );

  test('round-trips a snapshot', () async {
    await store.save('pr:github.com/o/r#1', snapshot);
    final loaded = await FileSessionStore(dir).load('pr:github.com/o/r#1');
    expect(loaded.body, 'Overall');
    expect(loaded.viewed, {'src/a.rs#a': 'fp1'});
    final d = loaded.drafts.single;
    expect(d.anchor, snapshot.drafts.single.anchor);
    expect(d.blockId, 'src/a.rs#a');
    expect(d.createdAt, DateTime.utc(2026, 12, 1));
    expect((await store.load('pr:github.com/o/r#2')).isEmpty, isTrue);
  });

  test('an empty snapshot removes the file', () async {
    await store.save('k', snapshot);
    await store.save('k', const SessionSnapshot());
    expect(Directory('${dir.path}/sessions').listSync(), isEmpty);
  });

  test('corrupt files are ignored', () async {
    await store.save('k', snapshot);
    final file = Directory('${dir.path}/sessions').listSync().single as File;
    file.writeAsStringSync('{"key": "k", "snapshot": {"drafts": 3');
    expect((await store.load('k')).isEmpty, isTrue);
    file.writeAsStringSync('{"key": "k", "snapshot": {"drafts": [1]}}');
    expect((await store.load('k')).isEmpty, isTrue);
    File('${dir.path}/recent.json').writeAsStringSync('[{"spec": 1}, "x"');
    expect(await store.recentReviews(), isEmpty);
  });

  test('recent reviews: most recent first, deduplicated, bounded', () async {
    for (var i = 0; i < maxRecentReviews + 3; i++) {
      await store.addRecentReview(
        RecentReview(
          spec: LocalRangeSpec(repoPath: '/r$i', base: 'main', head: 'x'),
          title: 'T$i',
          openedAt: DateTime.utc(2026, 1, 1, i),
        ),
      );
    }
    const pr = PullRequestSpec(
      PullRequestRef(owner: 'o', repo: 'r', number: 3),
      clonePath: '/clone',
    );
    await store.addRecentReview(
      RecentReview(spec: pr, title: 'old', openedAt: DateTime.utc(2026)),
    );
    await store.addRecentReview(
      RecentReview(spec: pr, title: 'new', openedAt: DateTime.utc(2026, 2)),
    );
    final recent = await FileSessionStore(dir).recentReviews();
    expect(recent, hasLength(maxRecentReviews));
    expect(recent.first.spec, pr);
    expect(recent.first.title, 'new');
    expect(recent.where((r) => r.spec == pr), hasLength(1));

    await store.removeRecentReview(pr);
    expect((await store.recentReviews()).first.title, 'T14');
  });

  test('specs never carry tokens and round-trip through JSON', () {
    const specs = <ReviewSpec>[
      PullRequestSpec(
        PullRequestRef(host: 'GitHub.com', owner: 'o', repo: 'r', number: 9),
      ),
      LocalRangeSpec(repoPath: '/x', base: 'a', head: 'b'),
      SampleSpec(),
    ];
    for (final s in specs) {
      expect(ReviewSpec.tryFromJson(s.toJson()), s);
    }
    expect(ReviewSpec.tryFromJson({'type': 'local'}), isNull);
    expect(ReviewSpec.tryFromJson('nope'), isNull);
  });

  test(
    'stored pull requests on other hosts are dropped, not reopened',
    () async {
      const evil = PullRequestSpec(
        PullRequestRef(
          host: 'github.com.evil.example',
          owner: 'o',
          repo: 'r',
          number: 1,
        ),
      );
      expect(ReviewSpec.tryFromJson(evil.toJson()), isNull);
      const local = LocalRangeSpec(repoPath: '/x', base: 'a', head: 'b');
      File('${dir.path}/recent.json').writeAsStringSync(
        jsonEncode([
          for (final spec in [evil, local])
            RecentReview(
              spec: spec,
              title: 't',
              openedAt: DateTime.utc(2026),
            ).toJson(),
        ]),
      );
      final recent = await store.recentReviews();
      expect(recent.map((r) => r.spec), [local]);
    },
  );
}
