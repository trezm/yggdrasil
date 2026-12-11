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

/// The receivers that denote the caller's own type.
const selfLikeReceivers = {'self', 'Self', 'this', 'super', 'cls'};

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

/// Grades [target] as the callee of [call] made from [caller] (the table of
/// §1.2). A target with an empty scope is a free function, any other is a
/// method.
CallGrade gradeCandidate(ChangeBlock caller, CallRef call, ChangeBlock target) {
  final free = target.scope.isEmpty;
  final receiver = call.receiver == null
      ? null
      : normalizeReceiver(call.receiver!);
  if (receiver == null || receiver.isEmpty) {
    if (free) {
      return target.path == caller.path
          ? CallGrade.strong
          : CallGrade.plausible;
    }
    return _sameScope(caller, target) ? CallGrade.strong : CallGrade.weak;
  }
  if (selfLikeReceivers.contains(receiver)) {
    if (free) return CallGrade.rejected;
    return _sameScope(caller, target) ? CallGrade.strong : CallGrade.weak;
  }
  final segment = lastSegment(receiver);
  if (!free && segment == target.scope.last) return CallGrade.strong;
  if (free && moduleNamesOf(target.path).contains(segment)) {
    return CallGrade.strong;
  }
  if (!free && _fold(segment) == _fold(target.scope.last)) {
    return CallGrade.plausible;
  }
  return free ? CallGrade.rejected : CallGrade.weak;
}

String _dirOf(String path) {
  final slash = path.lastIndexOf('/');
  return slash < 0 ? '' : path.substring(0, slash);
}

/// The resolver of the design: candidates are the callable blocks with the
/// callee's name, graded by [gradeCandidate]; the best grade wins, ties are
/// narrowed by locality, and more than three weak candidates resolve to
/// nothing.
final class NameCallResolver implements CallResolver {
  NameCallResolver(Iterable<ChangeBlock> callables) {
    for (final b in callables) {
      if (b.kind == BlockKind.callable) (_byName[b.name] ??= []).add(b);
    }
  }

  /// The most `weak` candidates a call may still be linked to.
  static const maxWeakCandidates = 3;

  final Map<String, List<ChangeBlock>> _byName = {};

  @override
  CallResolution resolve(ChangeBlock caller, CallRef call) {
    final byGrade = <CallGrade, List<ChangeBlock>>{};
    for (final t in _byName[call.name] ?? const <ChangeBlock>[]) {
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
