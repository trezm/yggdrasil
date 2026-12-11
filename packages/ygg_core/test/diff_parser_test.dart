import 'package:test/test.dart';
import 'package:ygg_core/diff.dart';
import 'package:ygg_core/model.dart';

String render(Hunk h) => [
  for (final l in h.lines) '$l|${l.baseLine ?? '-'}|${l.headLine ?? '-'}',
].join('\n');

void main() {
  group('parsePatch', () {
    test('header fields, section and line numbers', () {
      final hunks = parsePatch(
        '@@ -10,4 +10,5 @@  fn main() {  \n'
        ' a\n'
        '-b\n'
        '+B\n'
        '+B2\n'
        ' c\n'
        ' d\n',
      );
      expect(hunks, hasLength(1));
      final h = hunks.single;
      expect(
        (h.baseStart, h.baseCount, h.headStart, h.headCount),
        (10, 4, 10, 5),
      );
      expect(h.section, 'fn main() {');
      expect(
        render(h),
        ' a|10|10\n'
        '-b|11|-\n'
        '+B|-|11\n'
        '+B2|-|12\n'
        ' c|12|13\n'
        ' d|13|14',
      );
    });

    test('omitted counts mean 1; several hunks', () {
      final hunks = parsePatch(
        '@@ -3 +3 @@\n'
        '-x\n'
        '+y\n'
        '@@ -20,2 +20 @@ g\n'
        ' k\n'
        '-z\n',
      );
      expect(hunks, hasLength(2));
      expect((hunks[0].baseCount, hunks[0].headCount), (1, 1));
      expect(render(hunks[0]), '-x|3|-\n+y|-|3');
      expect((hunks[1].baseCount, hunks[1].headCount), (2, 1));
      expect(hunks[1].section, 'g');
      expect(render(hunks[1]), ' k|20|20\n-z|21|-');
    });

    test('added and removed files', () {
      final added = parsePatch('@@ -0,0 +1,2 @@\n+a\n+b\n').single;
      expect((added.baseStart, added.baseCount), (0, 0));
      expect(render(added), '+a|-|1\n+b|-|2');
      final removed = parsePatch('@@ -1,2 +0,0 @@\n-a\n-b').single;
      expect((removed.headStart, removed.headCount), (0, 0));
      expect(render(removed), '-a|1|-\n-b|2|-');
    });

    test('"No newline at end of file" is not a line', () {
      final h = parsePatch(
        '@@ -1,2 +1,3 @@\n'
        ' a\n'
        '-b\n'
        r'\ No newline at end of file'
        '\n'
        '+b\n'
        '+c\n'
        r'\ No newline at end of file',
      );
      expect(render(h.single), ' a|1|1\n-b|2|-\n+b|-|2\n+c|-|3');
    });

    test('strips CRLF, keeps markers out of the text, empty lines', () {
      final h = parsePatch('@@ -1,3 +1,3 @@\r\n a\r\n-b \r\n+-b\r\n\r\n');
      expect(h.single.lines.map((l) => l.text), ['a', 'b ', '-b', '']);
      expect(h.single.lines.last.kind, DiffLineKind.context);
      expect(h.single.lines.last.headLine, 3);
    });

    test('tolerates leading git headers', () {
      final h = parsePatch(
        'diff --git a/x b/x\n'
        'index 1..2 100644\n'
        '--- a/x\n'
        '+++ b/x\n'
        '@@ -1 +1 @@\n'
        '-a\n'
        '+b\n',
      );
      expect(render(h.single), '-a|1|-\n+b|-|1');
    });

    test('a truncated final hunk does not throw', () {
      final h = parsePatch('@@ -1,10 +1,10 @@\n a\n-b\n+c\n');
      expect(render(h.single), ' a|1|1\n-b|2|-\n+c|-|2');
      expect(h.single.baseCount, 10);
      expect(parsePatch('@@ -1,3 +1,3 @@'), hasLength(1));
      expect(parsePatch(''), isEmpty);
    });
  });

  group('parseGitDiff', () {
    FileChange single(String diff) => parseGitDiff(diff).single;

    test('modified file with counts', () {
      final f = single(
        'diff --git a/src/x.rs b/src/x.rs\n'
        'index 1..2 100644\n'
        '--- a/src/x.rs\n'
        '+++ b/src/x.rs\n'
        '@@ -1,2 +1,3 @@\n'
        ' a\n'
        '-b\n'
        '+c\n'
        '+d\n',
      );
      expect(f.path, 'src/x.rs');
      expect(f.previousPath, isNull);
      expect(f.status, FileStatus.modified);
      expect((f.additions, f.deletions), (2, 1));
      expect(f.isBinary, isFalse);
    });

    test('new and deleted files', () {
      final added = single(
        'diff --git a/n.txt b/n.txt\n'
        'new file mode 100644\n'
        'index 0000000..1\n'
        '--- /dev/null\n'
        '+++ b/n.txt\n'
        '@@ -0,0 +1 @@\n'
        '+x\n',
      );
      expect((added.path, added.previousPath), ('n.txt', null));
      expect(added.status, FileStatus.added);
      expect(added.additions, 1);
      final removed = single(
        'diff --git a/d.txt b/d.txt\n'
        'deleted file mode 100644\n'
        '--- a/d.txt\n'
        '+++ /dev/null\n'
        '@@ -1 +0,0 @@\n'
        '-x\n',
      );
      expect((removed.path, removed.previousPath), ('d.txt', null));
      expect(removed.status, FileStatus.removed);
      expect(removed.deletions, 1);
      expect(removed.pathOn(DiffSide.base), 'd.txt');
    });

    test('mode-only change is modified without hunks', () {
      final f = single(
        'diff --git a/run.sh b/run.sh\n'
        'old mode 100644\n'
        'new mode 100755\n',
      );
      expect((f.path, f.status), ('run.sh', FileStatus.modified));
      expect(f.hunks, isEmpty);
    });

    test('pure rename and rename with changes', () {
      final pure = single(
        'diff --git a/old name.txt b/new name.txt\n'
        'similarity index 100%\n'
        'rename from old name.txt\n'
        'rename to new name.txt\n',
      );
      expect(pure.status, FileStatus.renamed);
      expect((pure.path, pure.previousPath), ('new name.txt', 'old name.txt'));
      expect(pure.hunks, isEmpty);

      final edited = single(
        'diff --git a/a/x.dart b/b/x.dart\n'
        'similarity index 90%\n'
        'rename from a/x.dart\n'
        'rename to b/x.dart\n'
        'index 1..2 100644\n'
        '--- a/a/x.dart\n'
        '+++ b/b/x.dart\n'
        '@@ -1 +1 @@\n'
        '-a\n'
        '+b\n',
      );
      expect((edited.path, edited.previousPath), ('b/x.dart', 'a/x.dart'));
      expect(edited.basePath, 'a/x.dart');
      expect((edited.additions, edited.deletions), (1, 1));
    });

    test('copy', () {
      final f = single(
        'diff --git a/x b/y\n'
        'similarity index 100%\n'
        'copy from x\n'
        'copy to y\n',
      );
      expect((f.status, f.path, f.previousPath), (FileStatus.copied, 'y', 'x'));
    });

    test('binary files', () {
      final files = parseGitDiff(
        'diff --git a/i.png b/i.png\n'
        'index 1..2 100644\n'
        'Binary files a/i.png and b/i.png differ\n'
        'diff --git a/j.bin b/j.bin\n'
        'new file mode 100644\n'
        'index 0000000..1\n'
        'GIT binary patch\n'
        'literal 4\n'
        'LcmZQzU|;|M00aO5\n'
        '\n'
        'literal 0\n'
        'HcmV?d00001\n',
      );
      expect(files.map((f) => (f.path, f.isBinary, f.hunks.length)), [
        ('i.png', true, 0),
        ('j.bin', true, 0),
      ]);
      expect(files[1].status, FileStatus.added);
    });

    test('C-quoted paths decode octal UTF-8 and escapes', () {
      final f = single(
        r'diff --git "a/sp\303\244ce name.txt" "b/sp\303\244ce name.txt"'
        '\n'
        r'--- "a/sp\303\244ce name.txt"'
        '\n'
        r'+++ "b/sp\303\244ce name.txt"'
        '\n'
        '@@ -1 +1 @@\n'
        '-a\n'
        '+b\n',
      );
      expect(f.path, 'späce name.txt');
      final escapes = single(
        r'diff --git "a/t\tq\"b\\s\n" "b/t\tq\"b\\s\n"'
        '\n'
        'old mode 100644\n'
        'new mode 100755\n',
      );
      expect(escapes.path, 't\tq"b\\s\n');
      final renamed = single(
        r'diff --git "a/\303\244" "b/\303\266"'
        '\n'
        'similarity index 100%\n'
        r'rename from "\303\244"'
        '\n'
        r'rename to "\303\266"'
        '\n',
      );
      expect((renamed.path, renamed.previousPath), ('ö', 'ä'));
    });

    test('paths with spaces and " b/" inside', () {
      // git appends a tab to ---/+++ names containing spaces.
      final f = single(
        'diff --git a/x b/y.txt b/x b/y.txt\n'
        '--- a/x b/y.txt\t\n'
        '+++ b/x b/y.txt\t\n'
        '@@ -1 +1 @@\n'
        '-a\n'
        '+b\n',
      );
      expect(f.path, 'x b/y.txt');
      final modeOnly = single(
        'diff --git a/x b/y.txt b/x b/y.txt\n'
        'old mode 100644\n'
        'new mode 100755\n',
      );
      expect(modeOnly.path, 'x b/y.txt');
    });

    test('a realistic multi-file diff', () {
      final files = parseGitDiff(_realistic);
      expect(
        files.map(
          (f) => (
            f.path,
            f.previousPath,
            f.status,
            f.additions,
            f.deletions,
            f.hunks.length,
          ),
        ),
        [
          ('src/server.rs', null, FileStatus.modified, 3, 2, 2),
          ('src/net/client.rs', 'src/client.rs', FileStatus.renamed, 1, 1, 1),
          ('README.md', null, FileStatus.removed, 0, 2, 1),
          ('docs/logo.png', null, FileStatus.added, 0, 0, 0),
          ('src/new.rs', null, FileStatus.added, 2, 0, 1),
        ],
      );
      final server = files.first.hunks;
      expect(server[0].section, 'use std::io;');
      expect(server[1].lines.map((l) => (l.baseLine, l.headLine)), [
        (40, 40),
        (41, null),
        (null, 41),
        (null, 42),
        (42, 43),
      ]);
      expect(files[4].hunks.single.lines.last.text, '}');
    });
  });
}

const _realistic = r'''
diff --git a/src/server.rs b/src/server.rs
index 3f2a1c9..8b7d0e2 100644
--- a/src/server.rs
+++ b/src/server.rs
@@ -1,4 +1,4 @@ use std::io;
-use std::fmt;
+use std::fmt::{self, Display};

 pub struct Server {
     port: u16,
@@ -40,3 +40,4 @@ impl Server {
     fn handle(&self, req: Req) {
-        let r = parse(req);
+        let r = parse(req)?;
+        log(&r);
         route(r)
diff --git a/src/client.rs b/src/net/client.rs
similarity index 92%
rename from src/client.rs
rename to src/net/client.rs
index 1111111..2222222 100644
--- a/src/client.rs
+++ b/src/net/client.rs
@@ -7 +7 @@ fn get() {
-    old();
+    new();
diff --git a/README.md b/README.md
deleted file mode 100644
index 5555555..0000000
--- a/README.md
+++ /dev/null
@@ -1,2 +0,0 @@
-# Title
-text
\ No newline at end of file
diff --git a/docs/logo.png b/docs/logo.png
new file mode 100644
index 0000000..7777777
Binary files /dev/null and b/docs/logo.png differ
diff --git a/src/new.rs b/src/new.rs
new file mode 100644
index 0000000..8888888
--- /dev/null
+++ b/src/new.rs
@@ -0,0 +1,2 @@
+fn f() {
+}
''';
