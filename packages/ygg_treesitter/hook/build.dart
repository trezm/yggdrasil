import 'dart:io';

import 'package:code_assets/code_assets.dart';
import 'package:hooks/hooks.dart';
import 'package:native_toolchain_c/native_toolchain_c.dart';
import 'package:ygg_treesitter/src/manifest.dart';

/// Compiles the tree-sitter runtime, every grammar in `grammars.json` and the
/// shim in `src/` into one dynamic library, the code asset of
/// `lib/src/native.dart`.
void main(List<String> args) async {
  await build(args, (input, output) async {
    if (!input.config.buildCodeAssets) return;

    final root = Directory.fromUri(input.packageRoot);
    final manifest = Manifest.load(root);
    final problems = manifest.problems(root);
    if (problems.isNotEmpty) {
      throw BuildError(
        message:
            'ygg_treesitter: grammar sources are missing or stale '
            '(${problems.first}); run `$fetchCommand` in '
            '${root.uri.toFilePath()}',
      );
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
      // The parser tables dominate the library; -O2 compiles all seven
      // grammars about twice as fast as -O3 with a negligible difference in
      // parse speed and a smaller binary.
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
