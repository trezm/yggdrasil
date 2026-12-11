/// Derives a consistent [ReviewAnalysis] from hand-written unified file views.
///
/// The sample files are written as the whole file with a `' '`, `'+'` or `'-'`
/// marker per line. Everything else — line numbers, hunks, `inHunk`, spans,
/// attribution, call-site columns and the forest — is computed here, so the
/// sample cannot drift out of sync with its own text. Inconsistent specs throw
/// a [StateError] when the sample is built.
library;

import 'package:ygg_core/model.dart';

import 'sample_forest.dart';
import 'sample_specs.dart';

export 'sample_specs.dart';

final class _Entry {
  _Entry(this.kind, this.text, this.baseLine, this.headLine);

  final DiffLineKind kind;
  final String text;
  final int? baseLine;
  final int? headLine;
  bool inHunk = false;

  bool get changed => kind != DiffLineKind.context;

  DiffRow toRow() => DiffRow(
    kind: switch (kind) {
      DiffLineKind.context => DiffRowKind.context,
      DiffLineKind.added => DiffRowKind.added,
      DiffLineKind.removed => DiffRowKind.removed,
    },
    text: text,
    baseLine: baseLine,
    headLine: headLine,
    inHunk: inHunk,
  );
}

final class _File {
  _File(this.spec, this.entries, this.hunkRanges);

  final SampleFileSpec spec;
  final List<_Entry> entries;
  final List<(int, int)> hunkRanges;
}

final class _Def {
  _Def(this.spec, this.start, this.end);

  final SampleDefSpec spec;
  final int start;
  final int end;

  bool contains(int i) => i >= start && i <= end;
}

/// The result of [SampleBuilder.build].
typedef SampleBuild = ({
  List<FileChange> files,
  ChangeGraph graph,
  ChangeForest forest,
  Map<String, BlockDiff> diffs,
  Map<String, FileTexts> texts,
});

/// Builds the analysis from file, definition and edge specs.
final class SampleBuilder {
  SampleBuilder(List<SampleFileSpec> files)
    : _files = {for (final f in files) f.path: _parse(f)};

  final Map<String, _File> _files;

  /// The anchor of a comment on the row containing [text] (on [side]); with
  /// [endText], a multi-line anchor from that row to the row containing
  /// [endText]. Throws when a row is missing or outside the file's hunks.
  CommentAnchor anchor(
    String path,
    String text, {
    DiffSide side = DiffSide.head,
    String? endText,
  }) {
    int line(String needle) {
      final entry = _files[path]!.entries.firstWhere(
        (e) =>
            e.text.contains(needle) &&
            (side == DiffSide.head
                ? e.kind != DiffLineKind.removed
                : e.kind != DiffLineKind.added),
        orElse: () => throw StateError('no row "$needle" in $path'),
      );
      if (!entry.inHunk) throw StateError('"$needle" is outside the hunks');
      return (side == DiffSide.head ? entry.headLine : entry.baseLine)!;
    }

    final first = line(text);
    if (endText == null) {
      return CommentAnchor(path: path, side: side, line: first);
    }
    return CommentAnchor(
      path: path,
      side: side,
      line: line(endText),
      startLine: first,
      startSide: side,
    );
  }

  /// Attributes every changed line, builds blocks, rows, edges and the forest.
  SampleBuild build({
    required List<SampleDefSpec> defs,
    required List<SampleEdgeSpec> edges,
    required List<String> roots,
  }) {
    final located = [for (final d in defs) _locate(d)];
    final blocks = <(String, int, ChangeBlock, List<DiffRow>)>[];
    for (final file in _files.values) {
      blocks.addAll(
        _blocksOf(file, located.where((d) => d.spec.path == file.spec.path)),
      );
    }
    blocks.sort((a, b) {
      final byPath = a.$1.compareTo(b.$1);
      return byPath != 0 ? byPath : a.$2.compareTo(b.$2);
    });
    final graphBlocks = {for (final b in blocks) b.$3.id: b.$3};
    final diffs = {
      for (final b in blocks)
        b.$3.id: BlockDiff(
          blockId: b.$3.id,
          rows: b.$4,
          fingerprint: Object.hashAll(
            b.$4
                .where((r) => r.kind != DiffRowKind.context)
                .map((r) => '${r.kind.name}${r.text}'),
          ).toUnsigned(32).toRadixString(16),
        ),
    };
    final defById = {for (final d in located) d.spec.id: d};
    final order = <CallEdge, int>{};
    final callEdges = [
      for (final e in edges)
        _edge(e, defById[e.from]!, graphBlocks[e.to]!, order),
    ];
    final graph = ChangeGraph(blocks: graphBlocks, edges: callEdges);
    final forest = buildSampleForest(graph, roots, order);
    return (
      files: [for (final f in _files.values) _fileChange(f)],
      graph: graph,
      forest: forest,
      diffs: diffs,
      texts: {
        for (final f in _files.values)
          if (!f.spec.isBinary) f.spec.path: _texts(f),
      },
    );
  }

  static _File _parse(SampleFileSpec spec) {
    final lines = spec.unified.split('\n');
    if (lines.isNotEmpty && lines.last.isEmpty) lines.removeLast();
    var base = 0;
    var head = 0;
    final entries = <_Entry>[];
    for (final raw in lines) {
      final marker = raw.isEmpty ? ' ' : raw[0];
      final text = raw.isEmpty ? '' : raw.substring(1);
      entries.add(switch (marker) {
        '+' => _Entry(DiffLineKind.added, text, null, ++head),
        '-' => _Entry(DiffLineKind.removed, text, ++base, null),
        ' ' => _Entry(DiffLineKind.context, text, ++base, ++head),
        _ => throw StateError('bad marker in ${spec.path}: "$raw"'),
      });
    }
    final ranges = <(int, int)>[];
    for (var i = 0; i < entries.length; i++) {
      if (!entries[i].changed) continue;
      final start = i - 3 < 0 ? 0 : i - 3;
      final end = i + 3 >= entries.length ? entries.length - 1 : i + 3;
      if (ranges.isNotEmpty && start <= ranges.last.$2 + 1) {
        ranges[ranges.length - 1] = (ranges.last.$1, end);
      } else {
        ranges.add((start, end));
      }
    }
    for (final (s, e) in ranges) {
      for (var i = s; i <= e; i++) {
        entries[i].inHunk = true;
      }
    }
    return _File(spec, entries, ranges);
  }

  _Def _locate(SampleDefSpec spec) {
    final entries = _files[spec.path]!.entries;
    final at = entries.indexWhere((e) => e.text.contains(spec.anchor));
    if (at < 0) throw StateError('anchor "${spec.anchor}" not in ${spec.path}');
    final indent = RegExp(r'^\s*').stringMatch(entries[at].text)!;
    final end = entries.indexWhere((e) => e.text == '$indent}', at + 1);
    if (end < 0) throw StateError('no end for ${spec.id}');
    return _Def(spec, at - spec.leading, end);
  }

  static Iterable<(String, int, ChangeBlock, List<DiffRow>)> _blocksOf(
    _File file,
    Iterable<_Def> defs,
  ) sync* {
    final spec = file.spec;
    final baseName = spec.path.split('/').last;
    final changeType = switch (spec.status) {
      FileStatus.added => ChangeType.added,
      FileStatus.removed => ChangeType.removed,
      _ => ChangeType.modified,
    };
    if (spec.language == null || !spec.hasSymbols) {
      final rows = <DiffRow>[];
      for (final (s, e) in file.hunkRanges) {
        if (rows.isNotEmpty) {
          rows.add(
            DiffRow(
              kind: DiffRowKind.gap,
              hiddenLines: s - _lastIndex(file, rows) - 1,
            ),
          );
        }
        rows.addAll(file.entries.sublist(s, e + 1).map((x) => x.toRow()));
      }
      yield (
        spec.path,
        0,
        ChangeBlock(
          id: spec.path,
          kind: BlockKind.file,
          changeType: changeType,
          path: spec.path,
          name: baseName,
          qualifiedName: spec.path,
          additions: file.entries
              .where((e) => e.kind == DiffLineKind.added)
              .length,
          deletions: file.entries
              .where((e) => e.kind == DiffLineKind.removed)
              .length,
          language: spec.language,
        ),
        rows,
      );
      return;
    }
    final owned = <String, List<int>>{};
    final defList = defs.toList();
    for (var i = 0; i < file.entries.length; i++) {
      if (!file.entries[i].changed) continue;
      final callables = defList.where(
        (d) => d.spec.kind == BlockKind.callable && d.contains(i),
      );
      final containers = defList.where(
        (d) => d.spec.kind == BlockKind.container && d.contains(i),
      );
      final owner = callables.isNotEmpty
          ? callables.reduce((a, b) => a.start <= b.start ? a : b).spec.id
          : containers.isNotEmpty
          ? containers.reduce((a, b) => a.start >= b.start ? a : b).spec.id
          : '${spec.path}#';
      (owned[owner] ??= []).add(i);
    }
    for (final d in defList) {
      final mine = owned[d.spec.id];
      if (mine == null) throw StateError('${d.spec.id} has no changed lines');
      final range = file.entries.sublist(d.start, d.end + 1);
      final heads = range.map((e) => e.headLine).whereType<int>();
      final bases = range.map((e) => e.baseLine).whereType<int>();
      yield (
        spec.path,
        d.start,
        ChangeBlock(
          id: d.spec.id,
          kind: d.spec.kind,
          changeType: heads.isEmpty
              ? ChangeType.removed
              : bases.isEmpty
              ? ChangeType.added
              : ChangeType.modified,
          path: spec.path,
          name: d.spec.name,
          qualifiedName: d.spec.qualifiedName,
          symbolKind: d.spec.symbolKind,
          scope: d.spec.scope,
          headSpan: heads.isEmpty ? null : LineSpan(heads.first, heads.last),
          baseSpan: bases.isEmpty ? null : LineSpan(bases.first, bases.last),
          additions: mine
              .where((i) => file.entries[i].kind == DiffLineKind.added)
              .length,
          deletions: mine
              .where((i) => file.entries[i].kind == DiffLineKind.removed)
              .length,
          language: spec.language,
          // Rust's convention: test functions live in a `tests` module.
          isTest:
              d.spec.kind == BlockKind.callable &&
              d.spec.scope.contains('tests'),
        ),
        d.spec.kind == BlockKind.callable
            ? [for (final e in range) e.toRow()]
            : _contextRows(file, mine),
      );
    }
    final scope = owned['${spec.path}#'];
    if (scope != null) {
      yield (
        spec.path,
        scope.first,
        ChangeBlock(
          id: '${spec.path}#',
          kind: BlockKind.fileScope,
          changeType: changeType,
          path: spec.path,
          name: baseName,
          qualifiedName: spec.path,
          additions: scope
              .where((i) => file.entries[i].kind == DiffLineKind.added)
              .length,
          deletions: scope
              .where((i) => file.entries[i].kind == DiffLineKind.removed)
              .length,
          language: spec.language,
        ),
        _contextRows(file, scope),
      );
    }
  }

  static int _lastIndex(_File file, List<DiffRow> rows) {
    final last = rows.lastWhere((r) => r.kind != DiffRowKind.gap);
    return file.entries.indexWhere(
      (e) => e.baseLine == last.baseLine && e.headLine == last.headLine,
    );
  }

  /// The owned changed lines plus up to three context lines around each,
  /// separated by gap rows.
  static List<DiffRow> _contextRows(_File file, List<int> owned) {
    final keep = <int>{};
    for (final i in owned) {
      keep.add(i);
      for (var j = i - 3; j <= i + 3; j++) {
        if (j >= 0 && j < file.entries.length && !file.entries[j].changed) {
          keep.add(j);
        }
      }
    }
    final sorted = keep.toList()..sort();
    final rows = <DiffRow>[];
    for (var k = 0; k < sorted.length; k++) {
      if (k > 0 && sorted[k] != sorted[k - 1] + 1) {
        rows.add(
          DiffRow(
            kind: DiffRowKind.gap,
            hiddenLines: sorted[k] - sorted[k - 1] - 1,
          ),
        );
      }
      rows.add(file.entries[sorted[k]].toRow());
    }
    return rows;
  }

  CallEdge _edge(
    SampleEdgeSpec spec,
    _Def caller,
    ChangeBlock target,
    Map<CallEdge, int> order,
  ) {
    final entries = _files[caller.spec.path]!.entries;
    final side = target.changeType == ChangeType.removed
        ? DiffSide.base
        : DiffSide.head;
    final pattern = RegExp(
      '(?<![\\w])${RegExp.escape(spec.callee)}(?=\\s*(\\(|<|!|::<))',
    );
    final sites = <CallSite>[];
    var first = -1;
    for (var i = caller.start; i <= caller.end; i++) {
      final e = entries[i];
      final line = side == DiffSide.head ? e.headLine : e.baseLine;
      if (line == null) continue;
      for (final m in pattern.allMatches(e.text)) {
        if (first < 0) first = i;
        sites.add(
          CallSite(side: side, line: line, column: m.start, endColumn: m.end),
        );
      }
    }
    if (sites.isEmpty) {
      throw StateError('no call of ${spec.callee} in ${spec.from}');
    }
    final edge = CallEdge(
      from: spec.from,
      to: spec.to,
      sites: sites,
      confidence: spec.confidence,
    );
    order[edge] = first;
    return edge;
  }

  static FileChange _fileChange(_File f) {
    final hunks = [
      for (final (s, e) in f.hunkRanges) _hunk(f.entries.sublist(s, e + 1)),
    ];
    return FileChange(
      path: f.spec.path,
      status: f.spec.status,
      hunks: f.spec.isBinary ? const [] : hunks,
      isBinary: f.spec.isBinary,
      additions: f.entries.where((e) => e.kind == DiffLineKind.added).length,
      deletions: f.entries.where((e) => e.kind == DiffLineKind.removed).length,
    );
  }

  static Hunk _hunk(List<_Entry> lines) {
    final bases = lines.map((e) => e.baseLine).whereType<int>().toList();
    final heads = lines.map((e) => e.headLine).whereType<int>().toList();
    return Hunk(
      baseStart: bases.isEmpty ? 0 : bases.first,
      baseCount: bases.length,
      headStart: heads.isEmpty ? 0 : heads.first,
      headCount: heads.length,
      lines: [
        for (final e in lines)
          DiffLine(
            kind: e.kind,
            text: e.text,
            baseLine: e.baseLine,
            headLine: e.headLine,
          ),
      ],
    );
  }

  static FileTexts _texts(_File f) {
    String? join(DiffLineKind skip) {
      final lines = [
        for (final e in f.entries)
          if (e.kind != skip) e.text,
      ];
      return lines.isEmpty ? null : '${lines.join('\n')}\n';
    }

    return FileTexts(
      base: f.spec.status == FileStatus.added ? null : join(DiffLineKind.added),
      head: f.spec.status == FileStatus.removed
          ? null
          : join(DiffLineKind.removed),
    );
  }
}
