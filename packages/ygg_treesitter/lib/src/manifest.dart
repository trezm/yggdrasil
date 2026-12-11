/// The grammar manifest (`grammars.json`) and the layout of the fetched
/// sources in `third_party/`.
///
/// Shared by `tool/fetch_grammars.dart`, which produces `third_party/`, and
/// `hook/build.dart`, which compiles it, so both agree on every path.
library;

import 'dart:convert';
import 'dart:io';

/// Directory, relative to the package root, that holds the fetched sources.
const thirdPartyDir = 'third_party';

/// Header generated into [thirdPartyDir] that lists the compiled-in grammars
/// for the C shim.
const languagesHeaderName = 'ygg_languages.h';

/// Name of the stamp file written into each fetched source directory.
const stampFileName = '.ygg_fetched';

/// The command that (re)creates [thirdPartyDir].
const fetchCommand = 'dart run tool/fetch_grammars.dart';

/// One pinned git checkout and the files copied out of it.
abstract class SourcePin {
  SourcePin._(Map<String, Object?> json)
    : name = _string(json, 'name'),
      repo = _string(json, 'repo'),
      ref = _string(json, 'ref'),
      commit = _string(json, 'commit'),
      license = _string(json, 'license'),
      files = _strings(json, 'files'),
      includes = json.containsKey('includes')
          ? _strings(json, 'includes')
          : const [] {
    if (!RegExp(r'^[0-9a-f]{40}$').hasMatch(commit)) {
      throw FormatException('grammars.json: "$name" commit is not a SHA-1');
    }
  }

  /// Directory name below [thirdPartyDir].
  final String name;

  /// Git URL.
  final String repo;

  /// Tag, branch or commit that is fetched.
  final String ref;

  /// The commit [ref] must resolve to.
  final String commit;

  /// Path of the licence file in the repository.
  final String license;

  /// Repository-relative files or directories (copied recursively).
  final List<String> files;

  /// Repository-relative directories added to the include path of the whole
  /// build. Only needed for headers outside a grammar's `src/` that include
  /// `tree_sitter/parser.h` (tree-sitter-typescript's `common/scanner.h`):
  /// sources inside `src/` find their own copy next to them first.
  final List<String> includes;

  /// Package-relative include directories of this pin.
  List<String> get includeDirs => [for (final i in includes) '$dir/$i'];

  /// Package-relative directory of the fetched copy.
  String get dir => '$thirdPartyDir/$name';

  /// Everything copied from the checkout.
  List<String> get copiedPaths => [license, ...files];

  /// Content of the stamp file of a complete fetch of this pin.
  String get stamp =>
      '${jsonEncode({'repo': repo, 'ref': ref, 'commit': commit, 'files': copiedPaths})}\n';

  /// Package-relative files that the build compiles for this pin.
  List<String> get compiledSources;
}

/// The tree-sitter runtime.
final class RuntimePin extends SourcePin {
  RuntimePin._(super.json) : sources = _strings(json, 'sources'), super._();

  /// Repository-relative C sources to compile.
  final List<String> sources;

  @override
  List<String> get compiledSources => [for (final s in sources) '$dir/$s'];
}

/// A grammar repository, which may contain several languages.
final class GrammarPin extends SourcePin {
  GrammarPin._(super.json)
    : languages = [
        for (final l in json['languages'] as List<Object?>)
          LanguagePin._(l as Map<String, Object?>),
      ],
      super._();

  /// The languages built from this repository.
  final List<LanguagePin> languages;

  /// File name of the generated translation unit that `#include`s [source]
  /// of [language]. Unique across all grammars, because MSVC names object
  /// files after the source file and every grammar ships a `parser.c`.
  static String wrapperName(LanguagePin language, String source) =>
      'ygg_${language.id}_${source.replaceAll(RegExp(r'\.c$'), '')}.c';

  /// Generated wrapper translation units: package-relative path → content.
  Map<String, String> get wrappers => {
    for (final language in languages)
      for (final source in language.sources)
        '$dir/${wrapperName(language, source)}':
            '#include "${language.path}/$source"\n',
  };

  @override
  List<String> get compiledSources => wrappers.keys.toList();
}

/// One language of a [GrammarPin].
final class LanguagePin {
  LanguagePin._(Map<String, Object?> json)
    : id = _string(json, 'id'),
      function = _string(json, 'function'),
      path = _string(json, 'path'),
      sources = _strings(json, 'sources');

  /// Language id passed to `ygg_language()`.
  final String id;

  /// The C entry point returning the `TSLanguage`.
  final String function;

  /// Repository-relative directory of `parser.c`.
  final String path;

  /// C sources in [path] to compile.
  final List<String> sources;
}

/// The parsed `grammars.json`.
final class Manifest {
  Manifest._(this.runtime, this.grammars);

  /// Reads `grammars.json` from [packageRoot].
  factory Manifest.load(Directory packageRoot) {
    final file = File('${packageRoot.path}/grammars.json');
    final json = jsonDecode(file.readAsStringSync()) as Map<String, Object?>;
    return Manifest._(RuntimePin._(json['runtime'] as Map<String, Object?>), [
      for (final g in json['grammars'] as List<Object?>)
        GrammarPin._(g as Map<String, Object?>),
    ]);
  }

  /// The tree-sitter runtime.
  final RuntimePin runtime;

  /// All grammar repositories.
  final List<GrammarPin> grammars;

  /// Runtime first, then the grammars.
  List<SourcePin> get pins => [runtime, ...grammars];

  /// Content of [languagesHeaderName]: declarations of every grammar entry
  /// point and an X-macro table the shim expands.
  String get languagesHeader {
    final languages = [for (final g in grammars) ...g.languages];
    return [
      '/* Generated by $fetchCommand from grammars.json. Do not edit. */',
      '#ifndef YGG_LANGUAGES_H',
      '#define YGG_LANGUAGES_H',
      '',
      '#include "tree_sitter/api.h"',
      '',
      for (final l in languages) 'const TSLanguage *${l.function}(void);',
      '',
      '#define YGG_LANGUAGES(X) \\',
      for (final l in languages) '  X("${l.id}", ${l.function}) \\',
      '',
      '#endif',
      '',
    ].join('\n');
  }

  /// Package-relative include directories of all pins.
  List<String> get includeDirs => [for (final pin in pins) ...pin.includeDirs];

  /// Package-relative C sources of the runtime and all grammars.
  List<String> get compiledSources => [
    for (final pin in pins) ...pin.compiledSources,
  ];

  /// Problems that prevent a build from the fetched sources below
  /// [packageRoot]; empty when `third_party/` matches this manifest.
  List<String> problems(Directory packageRoot) {
    final result = <String>[];
    String read(String relative) {
      final file = File('${packageRoot.path}/$relative');
      return file.existsSync() ? file.readAsStringSync() : '';
    }

    for (final pin in pins) {
      if (read('${pin.dir}/$stampFileName') != pin.stamp) {
        result.add('${pin.dir} is missing or not at ${pin.commit}');
      }
    }
    for (final grammar in grammars) {
      for (final MapEntry(key: path, value: content)
          in grammar.wrappers.entries) {
        if (read(path) != content) result.add('$path is missing or stale');
      }
    }
    if (read('$thirdPartyDir/$languagesHeaderName') != languagesHeader) {
      result.add('$thirdPartyDir/$languagesHeaderName is missing or stale');
    }
    return result;
  }
}

String _string(Map<String, Object?> json, String key) {
  final value = json[key];
  if (value is! String || value.isEmpty) {
    throw FormatException('grammars.json: missing string "$key"');
  }
  return value;
}

List<String> _strings(Map<String, Object?> json, String key) {
  final value = json[key];
  if (value is! List || value.any((e) => e is! String)) {
    throw FormatException('grammars.json: missing string list "$key"');
  }
  return value.cast<String>();
}
