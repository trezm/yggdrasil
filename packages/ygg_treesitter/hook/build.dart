import 'dart:io';

import 'package:code_assets/code_assets.dart';
import 'package:hooks/hooks.dart';
import 'package:native_toolchain_c/native_toolchain_c.dart';
import 'package:ygg_treesitter/src/fetch.dart';
import 'package:ygg_treesitter/src/manifest.dart';

/// Compiles the tree-sitter runtime, every grammar in `grammars.json` and the
/// shim in `src/` into one dynamic library, the code asset of
/// `lib/src/native.dart`.
void main(List<String> args) async {
  await build(args, (input, output) async {
    if (!input.config.buildCodeAssets) return;

    final root = Directory.fromUri(input.packageRoot);
    final manifest = Manifest.load(root);
    if (manifest.problems(root).isNotEmpty) {
      // `dart run` builds hooks before running any script, so this hook
      // cannot simply fail here: that would also block
      // `dart run tool/fetch_grammars.dart`. Fetch instead; if that fails,
      // stop with one actionable line rather than a wall of compiler errors.
      try {
        await fetchSources(root, manifest, log: stdout.writeln);
      } on FetchException catch (e) {
        stderr.writeln(
          'ygg_treesitter: grammar sources in third_party/ are missing or '
          'stale and fetching them failed ($e). Fix that and run '
          '`$fetchCommand` in ${root.path}',
        );
        exit(1);
      }
    }

    final isWindows = input.config.code.targetOS == OS.windows;
    final builder = CBuilder.library(
      name: 'ygg_treesitter',
      assetName: 'src/native.dart',
      sources: [...manifest.compiledSources, 'src/ygg_ts.c'],
      includes: [
        ...manifest.includeDirs,
        // Also makes every fetched file a dependency of this hook.
        thirdPartyDir,
      ],
      std: 'c11',
      // Measured here (clang 18, all seven grammars in one invocation):
      // -O0 8 s, -Os 17 s, -O2 18 s, -O3 19 s, library 6.4-6.7 MB at every
      // level because the parse tables dominate. -O2 is what the grammars'
      // own bindings use; -O3 buys nothing for table-driven lexers, and -O0
      // parses and queries a 6,000-line file 3.4x slower (169 vs 49 ms) to
      // save ten seconds once.
      optimizationLevel: OptimizationLevel.o2,
      defines: {
        // Same feature macros as tree-sitter's own Makefile: without them
        // glibc hides le16toh / fdopen and the runtime fails to compile.
        '_POSIX_C_SOURCE': '200112L',
        '_DEFAULT_SOURCE': null,
        '_DARWIN_C_SOURCE': null,
      },
      // Grammar sources contain UTF-8 string literals; MSVC would otherwise
      // read them in the active code page (tree-sitter's own binding.gyp does
      // the same).
      flags: [if (isWindows) '/utf-8'],
    );
    await builder.run(input: input, output: output);

    output.dependencies.add(input.packageRoot.resolve('grammars.json'));
  });
}
