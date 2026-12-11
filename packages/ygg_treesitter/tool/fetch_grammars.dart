/// Fetches the pinned tree-sitter runtime and grammar sources listed in
/// `grammars.json` into `third_party/`.
///
/// ```
/// dart run tool/fetch_grammars.dart [--force]
/// ```
///
/// Each pin is shallow-fetched at its `ref`, the checked-out commit is
/// compared with the pinned `commit`, and only the listed files plus the
/// licence are copied. A stamp file per pin makes reruns no-ops; `--force`
/// refetches everything.
library;

import 'dart:io';

import 'package:ygg_treesitter/src/fetch.dart';
import 'package:ygg_treesitter/src/manifest.dart';

Future<void> main(List<String> args) async {
  if (args.any((a) => a != '--force')) {
    stderr.writeln('usage: $fetchCommand [--force]');
    exit(64);
  }
  final root = Directory.fromUri(Platform.script.resolve('..'));
  try {
    final manifest = Manifest.load(root);
    await fetchSources(
      root,
      manifest,
      force: args.contains('--force'),
      log: stdout.writeln,
    );
    stdout.writeln('third_party/ is complete (${manifest.pins.length} pins).');
  } on FetchException catch (e) {
    stderr.writeln('error: $e');
    exit(1);
  } on FormatException catch (e) {
    stderr.writeln('error: grammars.json: ${e.message}');
    exit(1);
  }
}
