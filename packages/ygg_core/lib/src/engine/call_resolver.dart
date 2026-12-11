/// Name-plus-evidence call resolution (design §1.2).
library;

import '../model/change_graph.dart';
import '../model/diff.dart';
import '../model/symbols.dart';
import 'import_match.dart';
import 'receiver.dart';
import 'type_index.dart';

/// How well a candidate block matches a call. Declared best first.
enum CallGrade { strong, plausible, weak, rejected }

/// The targets a call resolves to.
final class CallResolution {
  const CallResolution(this.targets, this.confidence);

  /// No target.
  static const none = CallResolution([], EdgeConfidence.ambiguous);

  /// Ids of the target blocks, in the order of the candidate list.
  final List<String> targets;
  final EdgeConfidence confidence;
}

/// Resolves calls to changed callable blocks. One strategy object, so it can
/// be replaced by something type-aware.
abstract interface class CallResolver {
  /// Targets of [call], made from inside the callable block [caller], whose
  /// bindings, nested definitions and file are [scope].
  CallResolution resolve(ChangeBlock caller, CallRef call, CallerScope scope);
}

/// Creates the resolver for the callable blocks that exist on one side.
/// [types] describes the parsed definitions of that side.
typedef CallResolverFactory =
    CallResolver Function(Iterable<ChangeBlock> callables, TypeIndex types);

/// Declared types by binding name; null for a name whose type is unknown.
typedef BindingTypes = Map<String, List<String>?>;

/// The declared types of [bindings] by name. A name is only present when one
/// of its bindings declares a type, and maps to null when its bindings
/// declare different types.
BindingTypes bindingTypes(Iterable<LocalBinding> bindings) {
  final types = <String, List<String>?>{};
  final conflicting = <String>{};
  for (final b in bindings) {
    if (b.types.isEmpty || conflicting.contains(b.name)) continue;
    final known = types[b.name];
    if (known == null) {
      types[b.name] = b.types;
    } else if (!_sameList(known, b.types)) {
      conflicting.add(b.name);
      types[b.name] = null;
    }
  }
  return types;
}

/// The file a caller lives in, on the side of its calls: its path, language,
/// package, imports and the names it defines itself (changed or not).
final class CallerFile {
  CallerFile({
    required this.path,
    required this.language,
    this.side = DiffSide.head,
    this.package,
    Iterable<ImportRef> imports = const [],
    Iterable<SymbolDef> defs = const [],
  }) {
    for (final i in imports) {
      hasImports = true;
      if (i.isWildcard) {
        hasWildcardImport = true;
      } else {
        (_imports[i.name] ??= []).add(i);
      }
    }
    // Definitions inside a callable are not visible to other definitions.
    var callableEnd = 0;
    for (final d in defs) {
      if (d.span.end <= callableEnd) continue;
      if (d.kind.isCallable) callableEnd = d.span.end;
      // A test case's name is a description: it shadows nothing.
      if (d.isTestCase) continue;
      if (d.kind.isContainer || (d.kind.isCallable && !isMethodKind(d.kind))) {
        (_defs[d.name] ??= []).add(d);
      }
    }
  }

  /// The file at [path] as [symbols] describe it.
  CallerFile.of(
    String path,
    FileSymbols symbols, {
    DiffSide side = DiffSide.head,
  }) : this(
         path: path,
         language: symbols.language,
         side: side,
         package: symbols.package,
         imports: symbols.imports,
         defs: symbols.defs,
       );

  final String path;
  final String language;

  /// The side the calls, imports and definitions come from.
  final DiffSide side;

  /// The `package` clause (Go).
  final String? package;

  /// Whether the file imports anything (for JS/TS: whether it is a module).
  bool hasImports = false;

  /// Whether the file has a wildcard import.
  bool hasWildcardImport = false;

  final Map<String, List<ImportRef>> _imports = {};
  final Map<String, List<SymbolDef>> _defs = {};

  /// The non-wildcard imports that bind [name].
  List<ImportRef> importsNamed(String name) => _imports[name] ?? const [];

  /// [name] with an import alias replaced by the imported member's original
  /// name; a JS default import keeps its local name.
  String originalName(String name) {
    for (final i in importsNamed(name)) {
      final original = i.original;
      if (original != null && original != 'default') return original;
    }
    return name;
  }

  /// Whether the file defines a free function, macro or type [name] (outside
  /// every callable) in a scope that encloses [callerScope]. A free function
  /// counts only when its macro-ness is [macro].
  bool definesVisible(
    String name,
    List<String> callerScope, {
    bool macro = false,
  }) {
    for (final d in _defs[name] ?? const <SymbolDef>[]) {
      if (d.kind.isCallable && (d.kind == SymbolKind.macro) != macro) continue;
      if (_isPrefix(d.scope, callerScope)) return true;
    }
    return false;
  }
}

bool _isPrefix(List<String> prefix, List<String> list) {
  if (prefix.length > list.length) return false;
  for (var i = 0; i < prefix.length; i++) {
    if (prefix[i] != list[i]) return false;
  }
  return true;
}

/// What the caller `P` binds and sees: its own parameters and locals, the
/// file-level variables of its file, the names of functions defined inside
/// it, and its [file].
///
/// A parameter or local of `P` shadows a file-level binding of the same
/// name: the type of a name `P` binds comes from `P`'s own bindings only.
final class CallerScope {
  /// [fileTypes], when given, replaces [fileLevel] with its precomputed
  /// [bindingTypes], so that callers of one file can share it.
  CallerScope({
    Iterable<LocalBinding> locals = const [],
    Iterable<LocalBinding> fileLevel = const [],
    BindingTypes? fileTypes,
    this.nestedFunctions = const {},
    this.file,
  }) : _locals = {for (final b in locals) b.name},
       _localTypes = bindingTypes(locals),
       _fileTypes = fileTypes ?? bindingTypes(fileLevel);

  /// A caller that binds nothing, in an unknown file.
  static final empty = CallerScope();

  /// Names of the functions defined inside `P`.
  final Set<String> nestedFunctions;

  /// `P`'s file; null when unknown, which leaves out the evidence of its
  /// definitions and imports (rows 4–8 then grade like row 8).
  final CallerFile? file;

  final Set<String> _locals;
  final BindingTypes _localTypes;
  final BindingTypes _fileTypes;

  /// Whether [name] is a parameter or local of `P`.
  bool isLocal(String name) => _locals.contains(name);

  /// The declared types of [name] (outermost first) when it is bound, visible
  /// to `P` and its type is known: null when unbound, untyped, or bound
  /// several times with different types. A name `P` binds itself takes its
  /// type from `P`'s bindings only.
  List<String>? typesOf(String name) =>
      _locals.contains(name) ? _localTypes[name] : _fileTypes[name];
}

bool _sameList(List<String> a, List<String> b) {
  if (a.length != b.length) return false;
  for (var i = 0; i < a.length; i++) {
    if (a[i] != b[i]) return false;
  }
  return true;
}

/// Receivers that denote the caller's own type by member access
/// (`self.f()`, `this.f()`, `cls.f()`).
const selfLikeMemberReceivers = {'self', 'this', 'cls'};

/// Receivers that denote the caller's own type as a path (`Self::f()`).
const selfLikePathReceivers = {'Self'};

/// Last path segments that make a path call module-relative
/// (`self::f()`, `super::f()`, `crate::f()`).
const pathKeywords = {'self', 'super', 'crate'};

/// Languages in which a bare call `f()` inside a method can mean
/// `this.f()`.
const implicitReceiverLanguages = {
  'dart',
  'java',
  'kotlin',
  'swift',
  'cpp',
  'csharp',
  'scala',
};

/// Languages in which a module is reached by path syntax (`m::f()`), so a
/// member access `m.f()` is never a module.
const pathSyntaxLanguages = {'rust', 'cpp'};

/// Languages in which a module is only reachable through an import (row 21
/// never applies).
const importOnlyLanguages = {'go', 'python', ...jsLanguages};

/// Languages in which an imported member may itself be a module (`from .
/// import json`, `use crate::util;`).
const memberModuleLanguages = {'python', 'rust'};

final _literal = RegExp(
  r'''^(?:["'`\[{]|-?\d|[a-zA-Z]{1,2}["']|(?:true|false|null|nil|None)$)''',
);

String _fold(String name) => name.toLowerCase().replaceAll('_', '');

/// The simple name of a possibly qualified type (`http.FileSystem` →
/// `FileSystem`).
String _simple(String type) => type.substring(type.lastIndexOf('.') + 1);

/// Whether [block] is a method in the sense of §1.2: a method or a
/// constructor. Every other callable is a free function, whatever its scope.
bool isMethod(ChangeBlock block) =>
    block.symbolKind != null && isMethodKind(block.symbolKind!);

/// Whether [block] is a constructor of the type [name] (row 11).
bool _isConstructorOf(ChangeBlock block, String name) =>
    block.symbolKind == SymbolKind.constructor &&
    block.scope.isNotEmpty &&
    block.scope.last == name;

/// Grades [target] as the callee of [call] made from [caller]: the first row
/// of the table of §1.2 that applies. Pure.
///
/// [target] is normally named like the call; it may instead be a constructor
/// of the type the call is named after, which only row 11 can match.
CallGrade gradeCandidate(
  ChangeBlock caller,
  CallRef call,
  ChangeBlock target, {
  CallerScope? scope,
  TypeIndex? types,
}) => _Grading(
  caller,
  call,
  target,
  scope ?? CallerScope.empty,
  types ?? TypeIndex(),
).grade();

const _rejected = CallGrade.rejected;

/// One candidate being graded; each method covers a group of rows.
final class _Grading {
  _Grading(this.caller, this.call, this.target, this.scope, this.types)
    : file = scope.file,
      language = scope.file?.language ?? caller.language ?? '',
      method = isMethod(target),
      innermost = target.scope.isEmpty ? null : target.scope.last;

  final ChangeBlock caller;
  final CallRef call;
  final ChangeBlock target;
  final CallerScope scope;
  final TypeIndex types;
  final CallerFile? file;
  final String language;
  final bool method;
  final String? innermost;

  String get callerPath => file?.path ?? caller.path;

  /// The target's path on the side of the call.
  String get targetPath => file?.side == DiffSide.base
      ? target.previousPath ?? target.path
      : target.path;

  bool get sameFile => targetPath == callerPath;

  bool get sameScope =>
      caller.scope.isNotEmpty && _sameList(caller.scope, target.scope);

  CallGrade grade() {
    // Row 0.
    if (!caller.isTest && target.isTest) return _rejected;
    // Row 1.
    if (call.isMacro != (target.symbolKind == SymbolKind.macro)) {
      return _rejected;
    }
    final raw = call.receiver?.trim() ?? '';
    return raw.isEmpty ? _bare() : _withReceiver(prepareReceiver(raw));
  }

  /// Rows 2–11 for a bare call `f()`.
  CallGrade _bare() {
    // Row 2.
    if (scope.isLocal(call.name) || scope.nestedFunctions.contains(call.name)) {
      return _rejected;
    }
    final name = file?.originalName(call.name) ?? call.name;
    // Row 11, bare.
    if (_isConstructorOf(target, name)) return _bareFree(name);
    if (target.name != name) return _rejected;
    if (!method) return _bareFree(name);
    // Rows 9-10.
    if (!implicitReceiverLanguages.contains(language)) return _rejected;
    return sameScope ? CallGrade.strong : CallGrade.weak;
  }

  /// Rows 3–8: a bare call of the free function (or constructor's type)
  /// [name].
  CallGrade _bareFree(String name) {
    // Row 3.
    if (sameFile) return CallGrade.strong;
    final file = this.file;
    if (file == null) return CallGrade.plausible;
    // Row 4.
    if (file.definesVisible(name, caller.scope, macro: call.isMacro)) {
      return _rejected;
    }
    // Row 5.
    final imports = file.importsNamed(call.name);
    if (imports.isNotEmpty) {
      return _best([for (final i in imports) _gradeModule(i.source, name)]);
    }
    // Rows 6-8.
    if (language == 'go') {
      return _samePackage() ? CallGrade.plausible : _rejected;
    }
    if (language == 'python' ||
        language == 'rust' ||
        (jsLanguages.contains(language) && file.hasImports)) {
      return file.hasWildcardImport ? CallGrade.plausible : _rejected;
    }
    return CallGrade.plausible;
  }

  /// Rows 11–32 for a call with a receiver.
  CallGrade _withReceiver(PreparedReceiver receiver) {
    // Row 24, ahead of everything a literal could never match anyway.
    if (_literal.hasMatch(receiver.text)) return _rejected;
    final segments = receiver.segments;
    final constructed = receiver.constructed;
    // A receiver without a name: only row 31.
    if (constructed == null &&
        (segments.isEmpty || !isIdentifier(segments.last))) {
      return target.name == call.name && _distinctive()
          ? CallGrade.weak
          : _rejected;
    }
    final first = constructed == null ? segments.first : '';
    // A value names no module: its first segment is not looked up.
    final imports =
        constructed == null && !receiver.isValue && !scope.isLocal(first)
        ? (file?.importsNamed(first) ?? const <ImportRef>[])
        : const <ImportRef>[];
    // Row 11, through a module.
    if (_isConstructorOf(target, call.name)) {
      if (receiver.isValue) return _rejected;
      return _moduleCall(segments, imports, constructor: true) ?? _rejected;
    }
    if (target.name != call.name) return _rejected;

    // Rows 12-13.
    final last = segments.last;
    if (call.viaPath && pathKeywords.contains(last) && constructed == null) {
      if (method) return _rejected;
      return sameFile ? CallGrade.strong : CallGrade.plausible;
    }
    // Rows 14-18.
    final selfLike = call.viaPath
        ? selfLikePathReceivers.contains(receiver.text)
        : selfLikeMemberReceivers.contains(receiver.text);
    if (selfLike || (!call.viaPath && receiver.text == 'super')) {
      return _selfLike(selfLike: selfLike);
    }
    // A constructed receiver is typed: rows 25-28.
    if (constructed != null) return _typed([constructed]);
    // A value names no module and no type: rows 29-32.
    if (receiver.isValue) return _untyped(last);

    // Aliases: an imported identifier compares by its original name.
    final named = segments.length == 1
        ? (file?.originalName(last) ?? last)
        : last;
    // Row 19.
    if (named == innermost) {
      return segments.length > 1 || _importedTypeLivesThere(first)
          ? CallGrade.strong
          : _rejected;
    }
    // Row 20.
    if (imports.isNotEmpty) {
      final grade = _moduleCall(segments, imports, constructor: false);
      if (grade != null) return grade;
    }
    // Row 21.
    if (!method &&
        moduleNamesOf(targetPath).contains(last) &&
        _canBeModuleWithoutImport(first)) {
      return CallGrade.strong;
    }
    // Row 22.
    if (method && last == target.qualifier) {
      final own = caller.scope.isEmpty ? null : caller.scope.last;
      return universalTraits.contains(last) && innermost != own
          ? _rejected
          : CallGrade.weak;
    }
    // Row 23.
    if (call.viaPath || startsUpperCase(named)) return _rejected;
    // Rows 25-28.
    if (segments.length == 1) {
      final declared = scope.typesOf(first);
      if (declared != null) return _typed(declared);
    }
    // Rows 29-32.
    return _untyped(named);
  }

  /// Rows 20 (and 11 through a module): the receiver's first segment is the
  /// name of [imports]. Null when the call falls through to the next rows
  /// with the alias replaced: a member import that is not the candidate's
  /// module.
  CallGrade? _moduleCall(
    List<String> segments,
    List<ImportRef> imports, {
    required bool constructor,
  }) {
    final name = constructor ? innermost! : call.name;
    if (imports.isEmpty) {
      // Row 11 without an import: row 21.
      return moduleNamesOf(targetPath).contains(segments.last) &&
              _canBeModuleWithoutImport(segments.first)
          ? CallGrade.strong
          : null;
    }
    final rest = segments.skip(1);
    final grades = <CallGrade>[];
    for (final i in imports) {
      final original = i.original;
      if (original == null) {
        if (!method || constructor) {
          grades.add(
            _gradeModule(extendModule(language, i.source, rest), name),
          );
        } else if (!jsLanguages.contains(language)) {
          // A module is not a value of some type: no method is reached
          // through it except by row 19. In JS/TS the module object may be
          // one (`module.exports = app`), so the call falls through.
          grades.add(_rejected);
        }
      } else if (memberModuleLanguages.contains(language) &&
          (!method || constructor)) {
        final module = extendModule(language, i.source, [original, ...rest]);
        final grade = _gradeModule(module, name);
        if (grade != _rejected) grades.add(grade);
      } else if (jsLanguages.contains(language) &&
          (!method || constructor) &&
          !types.isPrivate(target.id)) {
        // A namespace re-exported from a sibling file: `{util}` from
        // `./core/index.js` is tried as `./core/util`.
        final module = extendModule(language, namespaceDirectory(i.source), [
          original,
          ...rest,
        ]);
        if (_match(module) == ImportMatch.exact) {
          grades.add(CallGrade.plausible);
        }
      }
    }
    return grades.isEmpty ? null : _best(grades);
  }

  /// The candidate's grade when it must come from [module] and is named
  /// [name] there: exact / near / not at all. When [module] names a parsed
  /// file that defines [name] itself, only that definition qualifies.
  CallGrade _gradeModule(String module, String name) {
    if (types.isPrivate(target.id)) return _rejected;
    final exact = types.exactFiles(language, callerPath, module);
    final definers = exact.where((f) => f.names.contains(name));
    if (definers.isNotEmpty && !definers.any((f) => f.path == targetPath)) {
      return _rejected;
    }
    if (language == 'rust' && call.isMacro) return _gradeRustMacro(module);
    // A near match is a guess: never better than weak.
    return switch (_match(module)) {
      ImportMatch.exact => CallGrade.strong,
      ImportMatch.near => CallGrade.weak,
      ImportMatch.none => _rejected,
    };
  }

  /// [_gradeModule] for a Rust macro invocation: `#[macro_export]` puts a
  /// macro at the crate root whatever file defines it, so `crate` is an
  /// exact match anywhere; macros are often re-exported from a companion
  /// crate, so any other non-standard source is at least near.
  CallGrade _gradeRustMacro(String module) {
    if (module == 'crate') return CallGrade.strong;
    if (isRustStandardLibrary(module)) return _rejected;
    return _match(module) == ImportMatch.exact
        ? CallGrade.strong
        : CallGrade.weak;
  }

  ImportMatch _match(String module) {
    final parsed = types.file(targetPath);
    return matchImport(
      language: language,
      source: module,
      fromPath: callerPath,
      filePath: targetPath,
      fileModules: {...target.scope, ...?parsed?.modules},
      filePackage: parsed?.package,
    );
  }

  /// Whether a receiver starting with [first] can name a module that is not
  /// imported (row 21).
  bool _canBeModuleWithoutImport(String first) {
    if (pathSyntaxLanguages.contains(language)) return call.viaPath;
    if (importOnlyLanguages.contains(language)) return false;
    return !scope.isLocal(first);
  }

  /// Whether the target is in the caller's Go package: same directory and
  /// `package` clause.
  bool _samePackage() {
    if (dirOf(targetPath) != dirOf(callerPath)) return false;
    final theirs = types.file(targetPath)?.package;
    final ours = file?.package;
    return theirs == null || ours == null || theirs == ours;
  }

  /// Rows 14–18, with the nearest definer.
  CallGrade _selfLike({required bool selfLike}) {
    final innermost = this.innermost;
    if (!method || innermost == null) return _rejected;
    final own = caller.scope.isEmpty ? null : caller.scope.last;
    final CallGrade grade;
    if (selfLike && sameScope) {
      grade = CallGrade.strong; // Row 14.
    } else if (own != null && types.supertypesOf(own).contains(innermost)) {
      grade = CallGrade.strong; // Row 15.
    } else if (selfLike && innermost == caller.qualifier) {
      grade = CallGrade.plausible; // Row 16.
    } else if (selfLike &&
        ((own != null && target.qualifier == own) ||
            types.isInterface(innermost))) {
      grade = CallGrade.weak; // Row 17.
    } else {
      return _rejected; // Row 18.
    }
    if (own == null) return grade;
    final start = selfLike ? {own} : types.directSupertypesOf(own);
    return _nearest(start) ? grade : _rejected;
  }

  /// Rows 25–28 for a receiver with the [declared] types, outermost first.
  CallGrade _typed(List<String> declared) {
    final innermost = this.innermost;
    if (!method || innermost == null) return _rejected;
    final full = declared.first;
    final dot = full.lastIndexOf('.');
    final qualifier = dot < 0 ? null : full.substring(0, dot);
    final ty = qualifier == null
        ? (file?.originalName(full) ?? full)
        : _simple(full);
    if (!_typeLivesThere(qualifier)) return _rejected;
    final CallGrade grade;
    if (innermost == ty) {
      // Row 25.
      if (qualifier == null && !_importedTypeLivesThere(full)) return _rejected;
      grade = CallGrade.strong;
    } else if (types.supertypesOf(ty).contains(innermost) ||
        declared.skip(1).map(_simple).contains(innermost)) {
      grade = CallGrade.plausible; // Row 26.
    } else if (target.qualifier == ty ||
        types.supertypesOf(innermost).contains(ty)) {
      grade = CallGrade.weak; // Row 27.
    } else {
      return _rejected; // Row 28.
    }
    return _nearest({ty}) ? grade : _rejected;
  }

  /// "Where a type comes from": whether a type written with [qualifier] (or
  /// without one) can be the candidate's type, given where it lives.
  bool _typeLivesThere(String? qualifier) {
    if (qualifier == null) return language != 'go' || _samePackage();
    final segments = qualifier.split('.');
    final imports = scope.isLocal(segments.first)
        ? const <ImportRef>[]
        : (file?.importsNamed(segments.first) ?? const <ImportRef>[]);
    if (imports.isNotEmpty) {
      final rest = segments.skip(1);
      return imports.any((i) {
        final module =
            i.original != null && memberModuleLanguages.contains(language)
            ? extendModule(language, i.source, [i.original!, ...rest])
            : extendModule(language, i.source, rest);
        return _match(module) != ImportMatch.none;
      });
    }
    if (language == 'rust') {
      final last = segments.last;
      return pathKeywords.contains(last) ||
          moduleNamesOf(targetPath).contains(last) ||
          target.scope.contains(last) ||
          dirOf(targetPath).split('/').contains(last);
    }
    return true;
  }

  /// "Where a type comes from" for a type [name] that the caller's file
  /// imports by name (a member import): the candidate, whose own type has
  /// that name, must be in a file that matches the import, exactly or near.
  /// True when [name] is not imported that way.
  bool _importedTypeLivesThere(String name) {
    if (scope.isLocal(name)) return true;
    final imports = [
      for (final i in file?.importsNamed(name) ?? const <ImportRef>[])
        if (i.original != null) i,
    ];
    return imports.isEmpty ||
        imports.any((i) => _match(i.source) != ImportMatch.none);
  }

  /// Whether the nearest definer of the call's name, going up from [start],
  /// lets the candidate keep its grade.
  bool _nearest(Set<String> start) {
    if (start.isEmpty) return true;
    final definer = types.nearestDefiner(start, call.name);
    return definer == null || definer.allows(innermost!, target.qualifier);
  }

  /// Rows 29–32 for an untyped receiver whose last segment is [segment].
  CallGrade _untyped(String segment) {
    final innermost = this.innermost;
    if (!method || innermost == null) return _rejected;
    if (_fold(segment) == _fold(innermost)) return CallGrade.plausible;
    if (hasNameAffinity(segment, innermost)) return CallGrade.weak;
    return _distinctive() ? CallGrade.weak : _rejected;
  }

  /// Row 31's condition.
  bool _distinctive() =>
      method &&
      innermost != null &&
      target.qualifier == null &&
      isDistinctiveName(target.name);
}

CallGrade _best(Iterable<CallGrade> grades) =>
    grades.fold(_rejected, (best, g) => g.index < best.index ? g : best);

/// The resolver of the design: candidates are the callable blocks with the
/// callee's name and the constructors of the type of that name, graded by
/// [gradeCandidate]; the best grade wins, ties are narrowed by locality, and
/// more than three weak candidates resolve to nothing.
final class NameCallResolver implements CallResolver {
  NameCallResolver(Iterable<ChangeBlock> callables, this.types) {
    for (final b in callables) {
      if (b.kind != BlockKind.callable) continue;
      (_byName[b.name] ??= []).add(b);
      // Constructors are also found under their type's name, for
      // constructor calls, unless they are already named like it.
      if (b.symbolKind == SymbolKind.constructor &&
          b.scope.isNotEmpty &&
          b.scope.last != b.name) {
        (_constructorsByType[b.scope.last] ??= []).add(b);
      }
    }
  }

  /// The most `weak` candidates a call may still be linked to.
  static const maxWeakCandidates = 3;

  final TypeIndex types;
  final Map<String, List<ChangeBlock>> _byName = {};
  final Map<String, List<ChangeBlock>> _constructorsByType = {};

  @override
  CallResolution resolve(ChangeBlock caller, CallRef call, CallerScope scope) {
    final bare = (call.receiver?.trim() ?? '').isEmpty;
    // A bare call of an alias looks for the imported member's name.
    final name = bare
        ? (scope.file?.originalName(call.name) ?? call.name)
        : call.name;
    final graded = <(ChangeBlock, CallGrade)>[];
    for (final t in {...?_byName[name], ...?_constructorsByType[name]}) {
      if (t.id == caller.id) continue;
      final grade = gradeCandidate(caller, call, t, scope: scope, types: types);
      if (grade != CallGrade.rejected) graded.add((t, grade));
    }
    // In implicit-receiver languages a same-scope method shadows free
    // functions of the same name.
    final language = scope.file?.language ?? caller.language;
    if (bare &&
        implicitReceiverLanguages.contains(language) &&
        graded.any(
          (g) =>
              isMethod(g.$1) &&
              caller.scope.isNotEmpty &&
              _sameList(caller.scope, g.$1.scope) &&
              g.$2 == CallGrade.strong,
        )) {
      graded.removeWhere((g) => !isMethod(g.$1));
    }
    for (final grade in CallGrade.values) {
      var best = [
        for (final (t, g) in graded)
          if (g == grade) t,
      ];
      if (best.isEmpty) continue;
      final sameFile = best.where((t) => t.path == caller.path).toList();
      if (sameFile.isNotEmpty) {
        best = sameFile;
      } else {
        final dir = dirOf(caller.path);
        final sameDir = best.where((t) => dirOf(t.path) == dir).toList();
        if (sameDir.isNotEmpty) best = sameDir;
      }
      if (grade == CallGrade.weak && best.length > maxWeakCandidates) {
        return CallResolution.none;
      }
      final confident = best.length == 1 && grade != CallGrade.weak;
      return CallResolution([
        for (final t in best) t.id,
      ], confident ? EdgeConfidence.resolved : EdgeConfidence.ambiguous);
    }
    return CallResolution.none;
  }
}
