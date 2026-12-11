/// Turns the `@import.*` captures of a `symbols.scm` query into
/// `ImportRef`s (README.md, "Capture convention").
library;

import 'package:ygg_core/model.dart';

import 'query.dart';
import 'source_text.dart';

/// The `@import.*` captures of one match.
final class ImportCaptures {
  Capture? name;

  /// The name is a module's default export (`original` = `default`).
  bool defaultMember = false;
  Capture? module;
  Capture? original;
  Capture? wildcard;

  /// Nodes of a path tree (`a::b::{c, d as e}`), first to last.
  final tree = <Capture>[];

  bool get isEmpty =>
      name == null && module == null && wildcard == null && tree.isEmpty;
}

/// Collects the imports of one file, deduplicated by position and name.
final class ImportCollector {
  ImportCollector(this._source, this._separator);

  final SourceText _source;

  /// The path separator of path trees (`::`).
  final String _separator;
  final _imports = <(int, String), ImportRef>{};

  void add(ImportCaptures captures) {
    if (captures.tree.isNotEmpty) {
      var start = captures.tree.first.startByte;
      var end = captures.tree.first.endByte;
      for (final node in captures.tree) {
        if (node.startByte < start) start = node.startByte;
        if (node.endByte > end) end = node.endByte;
      }
      _PathTree(this, _source.slice(start, end), start).parse();
      return;
    }
    final module = captures.module;
    if (module == null) return;
    final from = _unquote(_text(module));
    if (captures.wildcard case final wildcard?) {
      _add(wildcard.startByte, ImportRef.wildcard, from, null);
    } else if (captures.name case final name?) {
      _add(
        name.startByte,
        _text(name),
        from,
        captures.defaultMember
            ? 'default'
            : captures.original == null
            ? null
            : _text(captures.original!),
      );
    } else {
      final derived = defaultImportName(from);
      if (derived.isNotEmpty) _add(module.startByte, derived, from, null);
    }
  }

  /// The imports in source order.
  List<ImportRef> build() {
    final keys = _imports.keys.toList()
      ..sort((a, b) {
        final byOffset = a.$1.compareTo(b.$1);
        return byOffset != 0 ? byOffset : a.$2.compareTo(b.$2);
      });
    return [for (final key in keys) _imports[key]!];
  }

  void _add(int offset, String name, String from, String? original) {
    // `use x as _` and Go `import _ "x"` bind nothing.
    if (name.isEmpty || name == '_') return;
    _imports[(offset, name)] = ImportRef(
      name: name,
      source: from,
      original: original,
      line: _source.rowOfByte(offset) + 1,
    );
  }

  /// Adds a leaf of a path tree whose name token starts at [offset].
  void _addPath(int offset, List<String> path, String? alias) {
    final last = path.last;
    if (last == 'self') {
      // `a::b::{self}` imports `b` from `a`.
      if (path.length < 2) return;
      final module = path[path.length - 2];
      _add(
        offset,
        alias ?? module,
        path.sublist(0, path.length - 2).join(_separator),
        module,
      );
    } else {
      _add(
        offset,
        alias ?? last,
        path.sublist(0, path.length - 1).join(_separator),
        last,
      );
    }
  }

  String _text(Capture node) => _source.slice(node.startByte, node.endByte);
}

/// The name a path import binds when none is written: the last segment of
/// the path, or the one before it when the last is a major version
/// (`github.com/x/y/v2` → `y`), without a `.vN` suffix (`gopkg.in/yaml.v3` →
/// `yaml`).
String defaultImportName(String path) {
  final segments = path.split('/').where((s) => s.isNotEmpty).toList();
  if (segments.isEmpty) return '';
  var last = segments.last;
  if (_majorVersion.hasMatch(last) && segments.length > 1) {
    last = segments[segments.length - 2];
  }
  return last.replaceFirst(_versionSuffix, '');
}

final _majorVersion = RegExp(r'^v[0-9]+$');
final _versionSuffix = RegExp(r'\.v[0-9]+$');

String _unquote(String text) {
  if (text.length >= 2) {
    final quote = text[0];
    if ((quote == '"' || quote == "'" || quote == '`') &&
        text.endsWith(quote)) {
      return text.substring(1, text.length - 1);
    }
  }
  return text;
}

/// A recursive-descent reader of a path tree such as Rust's
/// `a::b::{c, d::e as f, self, *}`, reporting each leaf to the collector.
final class _PathTree {
  _PathTree(this._collector, this._text, this._base);

  final ImportCollector _collector;
  final String _text;

  /// UTF-8 offset of [_text] in the source.
  final int _base;
  var _position = 0;

  void parse() {
    _tree(const []);
  }

  void _tree(List<String> prefix) {
    _skipSpace();
    if (_peek('{')) {
      _list(prefix);
      return;
    }
    if (_peek('*')) {
      final offset = _offset();
      _position++;
      _collector._add(
        offset,
        ImportRef.wildcard,
        prefix.join(_collector._separator),
        null,
      );
      return;
    }
    final path = [...prefix];
    if (_peek(_collector._separator)) {
      // A leading separator (`::std::io`) is an empty first segment.
      path.add('');
      _position += _collector._separator.length;
    }
    int offset;
    while (true) {
      _skipSpace();
      offset = _offset();
      final segment = _identifier();
      if (segment == null) return;
      path.add(segment);
      _skipSpace();
      if (!_peek(_collector._separator)) break;
      _position += _collector._separator.length;
      _skipSpace();
      if (_peek('{')) {
        _list(path);
        return;
      }
      if (_peek('*')) {
        final wildcardOffset = _offset();
        _position++;
        _collector._add(
          wildcardOffset,
          ImportRef.wildcard,
          path.join(_collector._separator),
          null,
        );
        return;
      }
    }
    String? alias;
    if (_keyword('as')) {
      _skipSpace();
      offset = _offset();
      alias = _identifier();
    }
    _collector._addPath(offset, path, alias);
  }

  void _list(List<String> prefix) {
    _position++; // `{`
    while (true) {
      _skipSpace();
      if (_position >= _text.length) return;
      if (_peek('}')) {
        _position++;
        return;
      }
      final before = _position;
      _tree(prefix);
      _skipSpace();
      if (_peek(',')) {
        _position++;
      } else if (_position == before) {
        // Unparseable (error recovery): stop instead of looping.
        return;
      }
    }
  }

  bool _peek(String token) => _text.startsWith(token, _position);

  bool _keyword(String word) {
    _skipSpace();
    if (!_peek(word)) return false;
    final end = _position + word.length;
    if (end < _text.length && _isIdentifierChar(_text.codeUnitAt(end))) {
      return false;
    }
    _position = end;
    return true;
  }

  String? _identifier() {
    final start = _position;
    if (_peek('r#')) _position += 2;
    while (_position < _text.length &&
        _isIdentifierChar(_text.codeUnitAt(_position))) {
      _position++;
    }
    return _position > start ? _text.substring(start, _position) : null;
  }

  void _skipSpace() {
    while (_position < _text.length) {
      final c = _text.codeUnitAt(_position);
      if (c == 0x20 || c == 0x09 || c == 0x0A || c == 0x0D) {
        _position++;
      } else if (_peek('//')) {
        while (_position < _text.length &&
            _text.codeUnitAt(_position) != 0x0A) {
          _position++;
        }
      } else if (_peek('/*')) {
        final end = _text.indexOf('*/', _position + 2);
        _position = end < 0 ? _text.length : end + 2;
      } else {
        return;
      }
    }
  }

  late final bool _ascii = !_text.codeUnits.any((c) => c >= 0x80);

  int _offset() =>
      _base + (_ascii ? _position : _utf8Length(_text, 0, _position));

  static bool _isIdentifierChar(int c) =>
      (c >= 0x30 && c <= 0x39) ||
      (c >= 0x41 && c <= 0x5A) ||
      (c >= 0x61 && c <= 0x7A) ||
      c == 0x5F ||
      c >= 0x80;
}

int _utf8Length(String text, int from, int to) {
  var bytes = 0;
  for (var i = from; i < to; i++) {
    final c = text.codeUnitAt(i);
    if (c < 0x80) {
      bytes += 1;
    } else if (c < 0x800) {
      bytes += 2;
    } else if (c >= 0xD800 && c <= 0xDBFF) {
      bytes += 4;
      i++;
    } else {
      bytes += 3;
    }
  }
  return bytes;
}
