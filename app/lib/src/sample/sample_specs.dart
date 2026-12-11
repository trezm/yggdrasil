/// Specs the sample is written in; see `SampleBuilder`.
library;

import 'package:ygg_core/model.dart';

/// One changed file, written as a unified whole-file view.
final class SampleFileSpec {
  const SampleFileSpec(
    this.path,
    this.unified, {
    this.language,
    this.status = FileStatus.modified,
    this.isBinary = false,
    this.hasSymbols = true,
  });

  final String path;
  final String unified;
  final String? language;
  final FileStatus status;
  final bool isBinary;

  /// False for files the analyzer cannot break into definitions (they become
  /// one `file` block) even though they can be highlighted.
  final bool hasSymbols;
}

/// A definition (callable or container) located by a text [anchor] on its
/// name line; its extent runs to the closing `}` at the anchor's indentation.
final class SampleDefSpec {
  const SampleDefSpec(
    this.path,
    this.name, {
    required this.kind,
    required this.symbolKind,
    required this.anchor,
    this.scope = const [],
    this.separator = '::',
    this.leading = 0,
  });

  final String path;
  final String name;
  final BlockKind kind;
  final SymbolKind symbolKind;
  final String anchor;
  final List<String> scope;
  final String separator;

  /// Doc-comment / attribute lines above the anchor that belong to the span.
  final int leading;

  String get qualifiedName => [...scope, name].join(separator);
  String get id => '$path#$qualifiedName';
}

/// "[from] calls [callee]" which resolves to block [to].
final class SampleEdgeSpec {
  const SampleEdgeSpec(
    this.from,
    this.to,
    this.callee, {
    this.confidence = EdgeConfidence.resolved,
  });

  final String from;
  final String to;
  final String callee;
  final EdgeConfidence confidence;
}
