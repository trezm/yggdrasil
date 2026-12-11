import 'package:test/test.dart';
import 'package:ygg_cli/ygg_cli.dart';
import 'package:ygg_core/model.dart';

TreeOptions tree(List<String> args) =>
    (parseCommand(['tree', ...args]) as TreeCommand).options;

Matcher usageError(String text) => throwsA(
  isA<UsageError>().having((e) => e.message, 'message', contains(text)),
);

void main() {
  group('parseCommand', () {
    test('defaults: HEAD against the default base, current directory', () {
      final o = tree([]);
      final target = o.target as LocalTarget;
      expect(target.base, isNull);
      expect(target.head, 'HEAD');
      expect(o.repo, isNull);
      expect([o.json, o.edges, o.stats, o.noColor], everyElement(isFalse));
    });

    test('base and head revisions, --repo and flags', () {
      final o = tree([
        '--repo',
        '/r',
        'main',
        'feature',
        '--json',
        '--edges',
        '--stats',
        '--no-color',
      ]);
      final target = o.target as LocalTarget;
      expect(target.base, 'main');
      expect(target.head, 'feature');
      expect(o.repo, '/r');
      expect([o.json, o.edges, o.stats, o.noColor], everyElement(isTrue));
    });

    test('only a base', () {
      final target = tree(['v1.0']).target as LocalTarget;
      expect(target.base, 'v1.0');
      expect(target.head, 'HEAD');
    });

    test('pull request by URL and by owner/repo#n, with a clone', () {
      final byUrl = tree(['--pr', 'https://github.com/o/r/pull/12/files']);
      expect(
        (byUrl.target as PullRequestTarget).pullRequest,
        const PullRequestRef(owner: 'o', repo: 'r', number: 12),
      );
      final short = tree(['--pr', 'o/r#7', '--repo', 'clone']);
      expect((short.target as PullRequestTarget).pullRequest.number, 7);
      expect(short.repo, 'clone');
    });

    test('help', () {
      expect(parseCommand(['--help']), isA<HelpCommand>());
      expect(parseCommand(['help']), isA<HelpCommand>());
      expect(parseCommand(['tree', '-h']), isA<HelpCommand>());
    });

    test('usage errors', () {
      expect(() => parseCommand([]), usageError('No command'));
      expect(
        () => parseCommand(['graph']),
        usageError('Unknown command "graph"'),
      );
      expect(() => tree(['a', 'b', 'c']), usageError('Too many revisions'));
      expect(() => tree(['--bogus']), usageError('bogus'));
      expect(() => tree(['--pr']), usageError('pr'));
      expect(
        () => tree(['--pr', 'nonsense']),
        usageError('Not a pull request'),
      );
      expect(() => tree(['--pr', 'o/r#1', 'main']), usageError('--pr'));
      expect(() => tree(['--repo', '']), usageError('--repo'));
      expect(() => tree(['']), usageError('revision'));
    });
  });
}
