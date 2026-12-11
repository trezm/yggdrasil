/// Name-plus-evidence call resolution (design §1.2).
library;

import '../model/change_graph.dart';
import '../model/symbols.dart';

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
  /// bindings and nested definitions are [scope].
  CallResolution resolve(ChangeBlock caller, CallRef call, CallerScope scope);
}

/// Creates the resolver for the callable blocks that exist on one side.
/// [types] describes every parsed definition of the analysis.
typedef CallResolverFactory =
    CallResolver Function(Iterable<ChangeBlock> callables, TypeIndex types);

/// Supertypes and interfaces of all parsed type definitions, by simple name.
final class TypeIndex {
  TypeIndex({
    Map<String, Set<String>> supertypes = const {},
    Set<String> interfaces = const {},
  }) : _direct = supertypes,
       _interfaces = interfaces;

  /// The index of the definitions in [symbols] (both sides of every file).
  factory TypeIndex.of(Iterable<FileSymbols> symbols) {
    final direct = <String, Set<String>>{};
    final interfaces = <String>{};
    for (final file in symbols) {
      for (final def in file.defs) {
        if (def.supertypes.isNotEmpty) {
          (direct[def.name] ??= {}).addAll(def.supertypes);
        }
        if (def.kind == SymbolKind.interface) interfaces.add(def.name);
      }
    }
    return TypeIndex(supertypes: direct, interfaces: interfaces);
  }

  final Map<String, Set<String>> _direct;
  final Set<String> _interfaces;
  final Map<String, Set<String>> _closure = {};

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
}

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

/// What the caller `P` binds: its own parameters and locals, the file-level
/// variables of its file, and the names of functions defined inside it.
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
  }) : _locals = {for (final b in locals) b.name},
       _localTypes = bindingTypes(locals),
       _fileTypes = fileTypes ?? bindingTypes(fileLevel);

  /// A caller that binds nothing.
  static final empty = CallerScope();

  /// Names of the functions defined inside `P`.
  final Set<String> nestedFunctions;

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

/// Universal protocol methods: multi-word names that many unrelated types
/// implement, so they are never distinctive (row 24).
const protocolMethods = {
  'to_string',
  'toString',
  'to_owned',
  'as_ref',
  'as_mut',
  'as_str',
  'is_empty',
  'isEmpty',
  'is_some',
  'is_none',
  'hashCode',
  'valueOf',
  'into_iter',
  'iter_mut',
  'get_mut',
  'try_from',
  'try_into',
  'from_str',
  'partial_cmp',
  'compareTo',
  'toJson',
  'toJSON',
  'fromJson',
};

final _leading = RegExp(r'^(?:[\s&*]|mut(?=\s)|(?<=[&*])mut)+');
final _segmentSeparator = RegExp(r'::|->|\?\.|\.');
final _identifier = RegExp(r'^[A-Za-z_$][\w$]*$');
final _literal = RegExp(
  r'''^(?:["'`\[{]|-?\d|[a-zA-Z]{1,2}["']|(?:true|false|null|nil|None)$)''',
);

/// [receiver] without whitespace, leading `&`/`*`/`mut`, generic argument
/// lists (`::<T>`, `<T>`) and trailing `(...)`/`?`/`!`. Empty when nothing
/// nameable is left (`(a + b)`).
String normalizeReceiver(String receiver) {
  var r = receiver.trim().replaceFirst(_leading, '');
  r = r.replaceAll(RegExp(r'\s+'), '').replaceFirst(_leading, '');
  r = _dropGenerics(r);
  var changed = true;
  while (changed && r.isNotEmpty) {
    changed = false;
    final last = r[r.length - 1];
    if (last == '?' || last == '!') {
      r = r.substring(0, r.length - 1);
      changed = true;
    } else if (last == ')') {
      final open = _matchingOpen(r);
      if (open >= 0) {
        r = r.substring(0, open);
        changed = true;
      }
    } else if (r.endsWith('::') || last == '.') {
      // Left behind by a dropped generic argument list: `foo::<T>()`.
      r = r.substring(0, r.length - (last == '.' ? 1 : 2));
      changed = true;
    }
  }
  return r;
}

/// [r] without `<...>` groups (an arrow `->` is not a closing bracket); the
/// `::` pairs they separated collapse into one.
String _dropGenerics(String r) {
  if (!r.contains('<')) return r;
  final out = StringBuffer();
  var depth = 0;
  for (var i = 0; i < r.length; i++) {
    final c = r[i];
    final arrow = c == '>' && i > 0 && r[i - 1] == '-';
    if (c == '<') {
      depth++;
    } else if (c == '>' && depth > 0 && !arrow) {
      depth--;
    } else if (depth == 0) {
      out.write(c);
    }
  }
  return out.toString().replaceAll(RegExp(r'(?:::)+'), '::');
}

/// Index of the `(` matching the final `)` of [s], or -1.
int _matchingOpen(String s) {
  var depth = 0;
  for (var i = s.length - 1; i >= 0; i--) {
    if (s[i] == ')') depth++;
    if (s[i] == '(' && --depth == 0) return i;
  }
  return -1;
}

/// The segments of a normalised receiver: split on `.`, `::`, `->` and `?.`.
List<String> receiverSegments(String normalized) =>
    normalized.split(_segmentSeparator).where((p) => p.isNotEmpty).toList();

/// The last segment of a [receiver] after normalisation, or `''`.
String lastSegment(String receiver) {
  final parts = receiverSegments(normalizeReceiver(receiver));
  return parts.isEmpty ? '' : parts.last;
}

/// The module names of a file: its stem and its parent directory name.
Set<String> moduleNamesOf(String path) {
  final slash = path.lastIndexOf('/');
  final file = path.substring(slash + 1);
  final dot = file.lastIndexOf('.');
  final names = {dot > 0 ? file.substring(0, dot) : file};
  if (slash > 0) {
    final dir = path.substring(0, slash);
    names.add(dir.substring(dir.lastIndexOf('/') + 1));
  }
  return names;
}

final _word = RegExp(r'[A-Z]+(?![a-z])|[A-Z]?[a-z]+|[0-9]+');

/// [name] split into lower-case words at `_`, other punctuation, case changes
/// and acronym boundaries: `BasicHyperContext` → `basic hyper context`,
/// `HTTPServer` → `http server`, `app_ctx` → `app ctx`.
List<String> splitWords(String name) => [
  for (final m in _word.allMatches(name)) m[0]!.toLowerCase(),
];

/// Whether [word] abbreviates [full]: they are equal, or they start with the
/// same letter and the letters of [word] appear in order in [full].
bool abbreviates(String word, String full) {
  if (word == full) return true;
  if (word.isEmpty || full.isEmpty || word[0] != full[0]) return false;
  var j = 0;
  for (var i = 0; i < full.length && j < word.length; i++) {
    if (full[i] == word[j]) j++;
  }
  return j == word.length;
}

/// Name affinity between a [receiver] name and a [type] name (§1.2).
///
/// A receiver of one or two letters has affinity when it is the initials of
/// the type's words, or the initial of its first or last word. A longer one
/// when each of its words abbreviates a different word of the type, in
/// order.
bool hasNameAffinity(String receiver, String type) {
  final r = splitWords(receiver);
  final t = splitWords(type);
  if (r.isEmpty || t.isEmpty) return false;
  final joined = r.join();
  if (joined.length <= 2) {
    if (joined == t.map((w) => w[0]).join()) return true;
    return joined.length == 1 && (joined == t.first[0] || joined == t.last[0]);
  }
  var next = 0;
  for (final word in r) {
    while (next < t.length && !abbreviates(word, t[next])) {
      next++;
    }
    if (next == t.length) return false;
    next++;
  }
  return true;
}

/// Whether a method name is distinctive enough to link on its own (row 24):
/// two or more alphabetic words (digit runs do not count: `sha256`, `utf8`)
/// and not a [protocolMethods] name.
bool isDistinctiveName(String name) =>
    splitWords(name).where((w) => _alphabetic.hasMatch(w)).length >= 2 &&
    !protocolMethods.contains(name);

final _alphabetic = RegExp(r'^[a-z]+$');

String _fold(String name) => name.toLowerCase().replaceAll('_', '');

bool _sameScope(ChangeBlock a, ChangeBlock b) =>
    a.scope.isNotEmpty && _sameList(a.scope, b.scope);

/// Whether [block] is a method in the sense of §1.2: a method or a
/// constructor. Every other callable is a free function, whatever its scope.
bool isMethod(ChangeBlock block) =>
    block.symbolKind == SymbolKind.method ||
    block.symbolKind == SymbolKind.constructor;

bool _startsUpperCase(String s) {
  if (s.isEmpty) return false;
  final c = s[0];
  return c != c.toLowerCase() && c == c.toUpperCase();
}

CallGrade _byFile(ChangeBlock caller, ChangeBlock target) =>
    target.path == caller.path ? CallGrade.strong : CallGrade.plausible;

/// Grades [target] as the callee of [call] made from [caller]: the first row
/// of the table of §1.2 that applies. Pure.
///
/// [target] is normally named like the call; it may instead be a constructor
/// of the type the call is named after, which only row 2 can match.
CallGrade gradeCandidate(
  ChangeBlock caller,
  CallRef call,
  ChangeBlock target, {
  CallerScope? scope,
  TypeIndex? types,
}) {
  final bindings = scope ?? CallerScope.empty;
  final index = types ?? TypeIndex();
  const rejected = CallGrade.rejected;

  // Row 0.
  if (!caller.isTest && target.isTest) return rejected;

  final method = isMethod(target);
  final innermost = target.scope.isEmpty ? null : target.scope.last;
  final raw = call.receiver?.trim() ?? '';
  final bare = raw.isEmpty;
  final receiver = bare ? '' : normalizeReceiver(raw);
  final segments = receiverSegments(receiver);
  final segment = segments.isEmpty ? '' : segments.last;

  // Row 1.
  if (bare &&
      (bindings.isLocal(call.name) ||
          bindings.nestedFunctions.contains(call.name))) {
    return rejected;
  }
  // Row 17, ahead of everything a literal could never match anyway.
  if (!bare && _literal.hasMatch(receiver)) return rejected;
  // A receiver without a name: only row 24.
  if (!bare && !_identifier.hasMatch(segment)) {
    return target.name == call.name &&
            method &&
            innermost != null &&
            target.qualifier == null &&
            isDistinctiveName(target.name)
        ? CallGrade.weak
        : rejected;
  }
  // Row 2.
  if (target.symbolKind == SymbolKind.constructor && innermost == call.name) {
    return target.path == caller.path ||
            moduleNamesOf(target.path).contains(segment)
        ? CallGrade.strong
        : CallGrade.plausible;
  }
  if (target.name != call.name) return rejected;

  // Rows 3-5.
  if (bare) {
    if (!method) return _byFile(caller, target);
    if (!implicitReceiverLanguages.contains(caller.language)) return rejected;
    return _sameScope(caller, target) ? CallGrade.strong : CallGrade.weak;
  }

  // Rows 6-7.
  if (call.viaPath && pathKeywords.contains(segment)) {
    return method ? rejected : _byFile(caller, target);
  }

  // Rows 8-12.
  final selfLike = call.viaPath
      ? selfLikePathReceivers.contains(receiver)
      : selfLikeMemberReceivers.contains(receiver);
  final superLike = !call.viaPath && receiver == 'super';
  if (selfLike || superLike) {
    if (!method || innermost == null) return rejected;
    final ownType = caller.scope.isEmpty ? null : caller.scope.last;
    if (selfLike && _sameScope(caller, target)) return CallGrade.strong;
    if (ownType != null && index.supertypesOf(ownType).contains(innermost)) {
      return CallGrade.strong;
    }
    if (selfLike && innermost == caller.qualifier) return CallGrade.plausible;
    if (selfLike &&
        ((ownType != null && target.qualifier == ownType) ||
            index.isInterface(innermost))) {
      return CallGrade.weak;
    }
    return rejected;
  }

  // Row 13.
  if (segment == innermost) return CallGrade.strong;
  // Row 14.
  if (!method && moduleNamesOf(target.path).contains(segment)) {
    final canBeModule = pathSyntaxLanguages.contains(caller.language)
        ? call.viaPath
        : !bindings.isLocal(segments.first);
    if (canBeModule) return CallGrade.strong;
  }
  // Row 15.
  if (method && segment == target.qualifier) return CallGrade.plausible;
  // Row 16.
  if (call.viaPath || _startsUpperCase(segment)) return rejected;

  // Rows 18-25 need a method that belongs to a named type.
  if (!method || innermost == null) return rejected;

  // Rows 18-21: typed receiver.
  final declared = segments.length == 1 ? bindings.typesOf(segment) : null;
  if (declared != null) {
    final ty = declared.first;
    if (innermost == ty) return CallGrade.strong;
    if (index.supertypesOf(ty).contains(innermost) ||
        declared.skip(1).contains(innermost)) {
      return CallGrade.plausible;
    }
    if (target.qualifier == ty || index.supertypesOf(innermost).contains(ty)) {
      return CallGrade.weak;
    }
    return rejected;
  }

  // Rows 22-25: untyped receiver.
  if (_fold(segment) == _fold(innermost)) return CallGrade.plausible;
  if (hasNameAffinity(segment, innermost)) return CallGrade.weak;
  if (target.qualifier == null && isDistinctiveName(target.name)) {
    return CallGrade.weak;
  }
  return rejected;
}

String _dirOf(String path) {
  final slash = path.lastIndexOf('/');
  return slash < 0 ? '' : path.substring(0, slash);
}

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
    final graded = <(ChangeBlock, CallGrade)>[];
    for (final t in [
      ...?_byName[call.name],
      ...?_constructorsByType[call.name],
    ]) {
      if (t.id == caller.id) continue;
      final grade = gradeCandidate(caller, call, t, scope: scope, types: types);
      if (grade != CallGrade.rejected) graded.add((t, grade));
    }
    // In implicit-receiver languages a same-scope method shadows free
    // functions of the same name.
    if ((call.receiver?.trim() ?? '').isEmpty &&
        implicitReceiverLanguages.contains(caller.language) &&
        graded.any(
          (g) =>
              isMethod(g.$1) &&
              _sameScope(caller, g.$1) &&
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
        final dir = _dirOf(caller.path);
        final sameDir = best.where((t) => _dirOf(t.path) == dir).toList();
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
