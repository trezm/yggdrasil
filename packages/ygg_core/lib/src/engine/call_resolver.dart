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
  /// Targets of [call], made from inside the callable block [caller].
  CallResolution resolve(ChangeBlock caller, CallRef call);
}

/// Creates the resolver for the callable blocks that exist on one side.
typedef CallResolverFactory =
    CallResolver Function(Iterable<ChangeBlock> callables);

/// Receivers that denote the caller's own type when used by member access
/// (`self.f()`, `this.f()`, ...).
const selfLikeMemberReceivers = {'self', 'this', 'super', 'cls'};

/// Receivers that denote the caller's own type when used as a path
/// (`Self::f()`).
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

final _leading = RegExp(r'^(?:[\s&*]|mut(?=\s)|(?<=[&*])mut)+');
final _segmentSeparator = RegExp(r'::|->|\?\.|\.');

/// [receiver] without whitespace, leading `&`/`*`/`mut` and trailing
/// `(...)`/`?`/`!`.
String normalizeReceiver(String receiver) {
  var r = receiver.trim().replaceFirst(_leading, '');
  r = r.replaceAll(RegExp(r'\s+'), '').replaceFirst(_leading, '');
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
    }
  }
  return r;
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

/// The last segment of a [receiver] (§1.2): split on `.`, `::`, `->` and `?.`
/// after normalisation.
String lastSegment(String receiver) {
  final parts = normalizeReceiver(
    receiver,
  ).split(_segmentSeparator).where((p) => p.isNotEmpty);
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

String _fold(String name) => name.toLowerCase().replaceAll('_', '');

bool _sameScope(ChangeBlock a, ChangeBlock b) {
  if (a.scope.isEmpty || a.scope.length != b.scope.length) return false;
  for (var i = 0; i < a.scope.length; i++) {
    if (a.scope[i] != b.scope[i]) return false;
  }
  return true;
}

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

CallGrade _byScope(ChangeBlock caller, ChangeBlock target) =>
    _sameScope(caller, target) ? CallGrade.strong : CallGrade.weak;

/// Grades [target] as the callee of [call] made from [caller]: the first row
/// of the table of §1.2 that applies.
///
/// [target] is normally named like the call; it may instead be a constructor
/// of the type the call is named after, which only the constructor-call row
/// can match. Constructor calls are bare calls (`Foo(...)`, `new Foo(...)`).
CallGrade gradeCandidate(ChangeBlock caller, CallRef call, ChangeBlock target) {
  final method = isMethod(target);
  final receiver = call.receiver == null
      ? ''
      : normalizeReceiver(call.receiver!);
  final bare = receiver.isEmpty;
  final innermost = target.scope.isEmpty ? null : target.scope.last;

  // Constructor call.
  if (bare &&
      target.symbolKind == SymbolKind.constructor &&
      innermost == call.name) {
    return _byFile(caller, target);
  }
  if (target.name != call.name) return CallGrade.rejected;

  if (bare) {
    if (!method) return _byFile(caller, target);
    return implicitReceiverLanguages.contains(caller.language)
        ? _byScope(caller, target)
        : CallGrade.rejected;
  }

  final segment = lastSegment(receiver);
  if (call.viaPath && pathKeywords.contains(segment)) {
    return method ? CallGrade.rejected : _byFile(caller, target);
  }
  final selfLike = call.viaPath
      ? selfLikePathReceivers.contains(receiver)
      : selfLikeMemberReceivers.contains(receiver);
  if (selfLike) {
    return method ? _byScope(caller, target) : CallGrade.rejected;
  }
  if (segment == innermost) return CallGrade.strong;
  if (!method && moduleNamesOf(target.path).contains(segment)) {
    return CallGrade.strong;
  }
  if (method && segment == target.qualifier) return CallGrade.plausible;
  if (method && innermost != null && _fold(segment) == _fold(innermost)) {
    return CallGrade.plausible;
  }
  if (call.viaPath || _startsUpperCase(segment)) return CallGrade.rejected;
  return method ? CallGrade.weak : CallGrade.rejected;
}

String _dirOf(String path) {
  final slash = path.lastIndexOf('/');
  return slash < 0 ? '' : path.substring(0, slash);
}

/// The resolver of the design: candidates are the callable blocks with the
/// callee's name and the constructors of the type of that name, graded by [gradeCandidate]; the best grade wins, ties are
/// narrowed by locality, and more than three weak candidates resolve to
/// nothing.
final class NameCallResolver implements CallResolver {
  NameCallResolver(Iterable<ChangeBlock> callables) {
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

  final Map<String, List<ChangeBlock>> _byName = {};
  final Map<String, List<ChangeBlock>> _constructorsByType = {};

  @override
  CallResolution resolve(ChangeBlock caller, CallRef call) {
    final byGrade = <CallGrade, List<ChangeBlock>>{};
    for (final t in [
      ...?_byName[call.name],
      ...?_constructorsByType[call.name],
    ]) {
      if (t.id == caller.id) continue;
      final grade = gradeCandidate(caller, call, t);
      if (grade != CallGrade.rejected) (byGrade[grade] ??= []).add(t);
    }
    for (final grade in CallGrade.values) {
      var best = byGrade[grade];
      if (best == null) continue;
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
