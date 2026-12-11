import 'package:ygg_core/model.dart';
import 'package:ygg_treesitter/ygg_treesitter.dart';

/// Computes syntax highlighting for one version of a file.
abstract interface class Highlighter {
  /// Highlights of [text], the content of [path] on [side]; null when the
  /// file type is not supported.
  Future<FileHighlights?> highlight(String path, DiffSide side, String text);

  /// Releases resources. The highlighter must not be used afterwards.
  void dispose();
}

/// Tree-sitter highlighting on the calling isolate. The analyzer is created
/// on first use.
final class TreeSitterHighlighter implements Highlighter {
  TreeSitterAnalyzer? _analyzer;
  bool _disposed = false;

  @override
  Future<FileHighlights?> highlight(
    String path,
    DiffSide side,
    String text,
  ) async {
    if (_disposed) return null;
    return (_analyzer ??= TreeSitterAnalyzer()).highlights(path, text);
  }

  @override
  void dispose() {
    _disposed = true;
    _analyzer?.dispose();
    _analyzer = null;
  }
}

/// Lazily computed highlights per (path, side) of one analysis.
final class HighlightCache {
  /// [onReady] is called whenever a requested entry has been computed.
  HighlightCache(this._highlighter, {required void Function() onReady})
    : _onReady = onReady;

  final Highlighter _highlighter;
  final void Function() _onReady;
  final Map<String, FileHighlights?> _done = {};
  final Set<String> _pending = {};
  int _generation = 0;
  bool _disposed = false;

  /// Forgets everything (the analysis changed).
  void clear() {
    _generation++;
    _done.clear();
    _pending.clear();
  }

  /// The highlights of [file] on [side] in [analysis] if computed; otherwise
  /// starts computing them (after the current frame's work) and returns null.
  FileHighlights? get(ReviewAnalysis analysis, FileChange file, DiffSide side) {
    final key = '${side.name}:${file.path}';
    if (_done.containsKey(key)) return _done[key];
    final text = analysis.texts[file.path]?.on(side);
    final path = file.pathOn(side);
    if (text == null || path == null) {
      _done[key] = null;
      return null;
    }
    if (_pending.add(key)) {
      final generation = _generation;
      Future<void>(() async {
        FileHighlights? result;
        try {
          result = await _highlighter.highlight(path, side, text);
        } on Object {
          result = null;
        }
        if (_disposed || generation != _generation) return;
        _pending.remove(key);
        _done[key] = result;
        _onReady();
      });
    }
    return null;
  }

  /// Stops reporting results. The highlighter is owned by the caller.
  void dispose() => _disposed = true;
}
