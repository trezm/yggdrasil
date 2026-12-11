/// What resolution knows about the parsed definitions of one side, changed or
/// not: supertypes, the methods of each type, and each file's top-level names
/// (design §1.2).
library;

import '../model/symbols.dart';
import 'import_match.dart';
import 'receiver.dart';

/// One parsed file of one side.
final class ParsedFile {
  ParsedFile._(this.path, FileSymbols symbols)
    : language = symbols.language,
      package = symbols.package {
    var callableEnd = 0;
    for (final d in symbols.defs) {
      if (d.span.end <= callableEnd) continue;
      if (d.kind.isCallable) callableEnd = d.span.end;
      // A test case's name is a description: it defines nothing.
      if (d.isTestCase) continue;
      if (d.kind == SymbolKind.module) modules.add(d.name);
      if (d.kind.isContainer || (d.kind.isCallable && !isMethodKind(d.kind))) {
        names.add(d.name);
      }
    }
  }

  final String path;
  final String language;

  /// The `package` clause (Go).
  final String? package;

  /// Names of the free functions, macros and types the file defines, outside
  /// every callable.
  final Set<String> names = {};

  /// Names of the inline modules the file defines.
  final Set<String> modules = {};
}

/// Whether a definition of [kind] is a method in the sense of §1.2: a method
/// or a constructor. Every other callable is a free function.
bool isMethodKind(SymbolKind kind) =>
    kind == SymbolKind.method || kind == SymbolKind.constructor;

/// The level of the supertype chain of a receiver's type at which a method is
/// first defined (§1.2, "Nearest definer").
final class MethodDefiner {
  const MethodDefiner._(this._levels, this._level, this._inherent);

  /// Level of every type in the chain (0: the receiver's type).
  final Map<String, int> _levels;

  /// The first level at which a parsed type defines the method.
  final int _level;

  /// For each type at that level that defines the method: whether it
  /// defines it itself (and not only in a trait implementation).
  final Map<String, bool> _inherent;

  /// Whether a candidate method of [type] with [qualifier] keeps its grade:
  /// it lies outside the chain, below the deciding level, or at it and is not
  /// a trait implementation shadowed by the type's own method.
  bool allows(String type, String? qualifier) {
    final level = _levels[type];
    if (level == null || level < _level) return true;
    if (level > _level) return false;
    final inherent = _inherent[type];
    return inherent == null || !inherent || qualifier == null;
  }
}

/// Supertypes, interfaces, methods by type and parsed files of one side, by
/// simple name and path.
final class TypeIndex {
  TypeIndex({
    Map<String, Set<String>> supertypes = const {},
    Set<String> interfaces = const {},
    Map<String, Map<String, Set<String?>>> methods = const {},
    Iterable<ParsedFile> files = const [],
    Set<String> privateBlocks = const {},
  }) : _direct = supertypes,
       _interfaces = interfaces,
       _methods = methods,
       _private = privateBlocks {
    for (final f in files) {
      _files[f.path] = f;
      final keys = {
        ...moduleNamesOf(f.path),
        ...f.modules,
        if (dirOf(f.path).isEmpty && f.package != null) f.package!,
      };
      for (final k in keys) {
        (_byKey[k] ??= []).add(f);
      }
    }
  }

  /// The index of the definitions in [symbols] and [files] (by path); only
  /// [files] are known as files. [privateBlocks] are the ids of the blocks
  /// whose definitions no other file can reach.
  factory TypeIndex.of(
    Iterable<FileSymbols> symbols, {
    Map<String, FileSymbols> files = const {},
    Set<String> privateBlocks = const {},
  }) {
    final direct = <String, Set<String>>{};
    final interfaces = <String>{};
    final methods = <String, Map<String, Set<String?>>>{};
    for (final file in [...symbols, ...files.values]) {
      for (final def in file.defs) {
        if (def.supertypes.isNotEmpty) {
          (direct[def.name] ??= {}).addAll(def.supertypes);
        }
        if (def.kind == SymbolKind.interface) interfaces.add(def.name);
        if (isMethodKind(def.kind) && def.scope.isNotEmpty && !def.isTestCase) {
          ((methods[def.scope.last] ??= {})[def.name] ??= {}).add(
            def.qualifier,
          );
        }
      }
    }
    return TypeIndex(
      supertypes: direct,
      interfaces: interfaces,
      methods: methods,
      files: [
        for (final MapEntry(key: path, value: s) in files.entries)
          ParsedFile._(path, s),
      ],
      privateBlocks: privateBlocks,
    );
  }

  final Map<String, Set<String>> _direct;
  final Set<String> _interfaces;
  final Map<String, Map<String, Set<String?>>> _methods;
  final Set<String> _private;
  final Map<String, ParsedFile> _files = {};
  final Map<String, List<ParsedFile>> _byKey = {};
  final Map<String, Set<String>> _closure = {};
  final Map<String, MethodDefiner?> _definers = {};
  final Map<String, List<ParsedFile>> _exact = {};

  /// The direct supertypes of [type].
  Set<String> directSupertypesOf(String type) => _direct[type] ?? const {};

  /// The transitive supertypes of [type], followed by simple name.
  Set<String> supertypesOf(String type) => _closure.putIfAbsent(type, () {
    final seen = <String>{};
    final queue = [...?_direct[type]];
    while (queue.isNotEmpty) {
      final t = queue.removeLast();
      if (seen.add(t)) queue.addAll(_direct[t] ?? const <String>{});
    }
    return seen;
  });

  /// Whether a parsed trait / interface is named [name].
  bool isInterface(String name) => _interfaces.contains(name);

  /// Whether the block [id]'s definition cannot be reached from another file
  /// ([SymbolDef.isPrivate]).
  bool isPrivate(String id) => _private.contains(id);

  /// The parsed file at [path], if known.
  ParsedFile? file(String path) => _files[path];

  /// The parsed files that [module], imported in a [language] file at
  /// [fromPath], names exactly.
  List<ParsedFile> exactFiles(String language, String fromPath, String module) {
    final key = '$language|${dirOf(fromPath)}|$module';
    return _exact.putIfAbsent(key, () {
      final name = moduleKey(language, module, fromPath);
      return [
        for (final f in _byKey[name] ?? const <ParsedFile>[])
          if (matchImport(
                language: language,
                source: module,
                fromPath: fromPath,
                filePath: f.path,
                fileModules: f.modules,
                filePackage: f.package,
              ) ==
              ImportMatch.exact)
            f,
      ];
    });
  }

  /// Where the method [name] is first defined going up from [start] (level 0)
  /// through the parsed supertypes; null when no parsed type in the chain
  /// defines it.
  MethodDefiner? nearestDefiner(Iterable<String> start, String name) {
    final key = '${start.join(',')}|$name';
    if (_definers.containsKey(key)) return _definers[key];
    final levels = <String, int>{};
    var level = <String>{...start};
    int? found;
    final inherent = <String, bool>{};
    for (var depth = 0; level.isNotEmpty; depth++) {
      for (final t in level) {
        levels[t] = depth;
      }
      if (found == null) {
        for (final t in level) {
          final qualifiers = _methods[t]?[name];
          if (qualifiers == null) continue;
          found = depth;
          inherent[t] = qualifiers.contains(null);
        }
      }
      level = {for (final t in level) ...directSupertypesOf(t)}
        ..removeAll(levels.keys);
    }
    return _definers[key] = found == null
        ? null
        : MethodDefiner._(levels, found, inherent);
  }
}
