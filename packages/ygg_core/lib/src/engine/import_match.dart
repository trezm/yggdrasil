/// Matching an import against a file (design §1.2, "Matching an import
/// against a file").
library;

/// How well a file matches the module an import names.
enum ImportMatch {
  /// The import names the file itself.
  exact,

  /// The import points into the directory tree the file lies in, so the name
  /// may be re-exported from there.
  near,

  /// Neither.
  none,
}

/// Language ids of JavaScript and TypeScript.
const jsLanguages = {'javascript', 'typescript', 'tsx', 'jsx'};

/// Directories that may hold a Python package directly below them (the
/// anchoring rule for single-segment absolute imports).
const pythonSourceRoots = {'src', 'lib', 'python'};

const _rustPathKeywords = {'crate', 'self', 'super'};
const _rustStandardCrates = {'std', 'core', 'alloc'};
final _jsExtension = RegExp(r'\.(?:[cm]?[jt]sx?|d\.ts)$');
final _goMajorVersion = RegExp(r'^v\d+$');
final _goVersionSuffix = RegExp(r'\.v\d+$');

/// How the module [source], imported in a [language] file at [fromPath],
/// matches the file at [filePath]. [fileModules] are the names of the inline
/// modules and other enclosing scopes the candidate has in that file (Rust),
/// [filePackage] its `package` clause (Go). The standard library never
/// matches.
ImportMatch matchImport({
  required String language,
  required String source,
  required String fromPath,
  required String filePath,
  Iterable<String> fileModules = const [],
  String? filePackage,
}) {
  if (jsLanguages.contains(language)) {
    return source.startsWith('.')
        ? _jsRelative(source, fromPath, filePath)
        : _jsPackage(source, filePath);
  }
  return switch (language) {
    'python' =>
      source.startsWith('.')
          ? _pythonRelative(source, fromPath, filePath)
          : _pythonAbsolute(source, filePath),
    'go' => _go(source, filePath, filePackage),
    'rust' => _rust(source, filePath, fileModules),
    'dart' => _dart(source, fromPath, filePath),
    _ => ImportMatch.none,
  };
}

/// The module [source] extended by the member or receiver segments [rest],
/// in [language]'s notation (`a.b` + `c` → `a.b.c`, `crate::a` + `b` →
/// `crate::a::b`, `./m` + `x` → `./m/x`).
String extendModule(String language, String source, Iterable<String> rest) {
  if (rest.isEmpty) return source;
  final separator = switch (language) {
    'python' => '.',
    'rust' => '::',
    _ => '/',
  };
  final tail = rest.join(separator);
  if (source.isEmpty) return tail;
  if (language == 'python' && source.endsWith('.')) return '$source$tail';
  return '$source$separator$tail';
}

/// A JS/TS module [source] as the directory its members live in: without
/// the extension and a final `/index` (`./core/index.js` → `./core`).
String namespaceDirectory(String source) {
  final module = _stripJsExtension(source);
  if (module == 'index' || module == './index') return '.';
  return module.endsWith('/index')
      ? module.substring(0, module.length - '/index'.length)
      : module;
}

/// The name under which a file that [source] names exactly is found: its
/// stem, its directory name, an inline module or its `package` clause. Null
/// when no file can match exactly.
String? moduleKey(String language, String source, String fromPath) {
  String? lastOf(String path) {
    final parts = path.split('/').where((p) => p.isNotEmpty).toList();
    if (parts.isEmpty) return null;
    return parts.last == 'index' && parts.length > 1
        ? parts[parts.length - 2]
        : parts.last;
  }

  if (jsLanguages.contains(language)) {
    if (source.startsWith('.')) {
      return lastOf(_resolve(dirOf(fromPath), _stripJsExtension(source)));
    }
    final segments = _jsSegments(source);
    return segments.isEmpty ? null : lastOf(segments.join('/'));
  }
  switch (language) {
    case 'python':
      if (!source.startsWith('.')) return source.split('.').last;
      return lastOf(_pythonResolve(source, fromPath));
    case 'go':
      final parts = _goComponents(source);
      return parts.isEmpty ? null : parts.last;
    case 'rust':
      final parts = _rustSegments(source);
      return parts.isEmpty ? null : parts.last;
    case 'dart':
      final path = _dartPath(source, fromPath);
      return path == null ? null : stemOf(path);
  }
  return null;
}

/// The directory of [path] (`''` at the root).
String dirOf(String path) {
  final slash = path.lastIndexOf('/');
  return slash < 0 ? '' : path.substring(0, slash);
}

/// The file name of [path] without its last extension.
String stemOf(String path) {
  final name = path.substring(path.lastIndexOf('/') + 1);
  final dot = name.lastIndexOf('.');
  return dot > 0 ? name.substring(0, dot) : name;
}

/// [path] without the last extension of its file name.
String withoutExtension(String path) {
  final dir = dirOf(path);
  return dir.isEmpty ? stemOf(path) : '$dir/${stemOf(path)}';
}

List<String> _directories(String path) =>
    dirOf(path).split('/').where((p) => p.isNotEmpty).toList();

bool _isUnder(String path, String dir) =>
    dir.isEmpty || path.startsWith('$dir/');

/// [relative] (with `.` and `..` segments) resolved against [dir].
String _resolve(String dir, String relative) {
  final parts = dir.split('/').where((p) => p.isNotEmpty).toList();
  for (final p in relative.split('/')) {
    if (p.isEmpty || p == '.') continue;
    if (p == '..') {
      if (parts.isNotEmpty) parts.removeLast();
    } else {
      parts.add(p);
    }
  }
  return parts.join('/');
}

String _stripJsExtension(String source) =>
    source.replaceFirst(_jsExtension, '');

ImportMatch _jsRelative(String source, String fromPath, String filePath) {
  final resolved = _resolve(dirOf(fromPath), _stripJsExtension(source));
  final file = withoutExtension(filePath);
  if (file == resolved || file == '$resolved/index') return ImportMatch.exact;
  return _isUnder(filePath, dirOf(resolved))
      ? ImportMatch.near
      : ImportMatch.none;
}

List<String> _jsSegments(String source) => [
  for (final s in source.split('/'))
    if (s.replaceFirst('@', '').isNotEmpty) s.replaceFirst('@', ''),
];

ImportMatch _jsPackage(String source, String filePath) {
  if (source.startsWith('node:')) return ImportMatch.none;
  final segments = _jsSegments(source);
  if (segments.isEmpty) return ImportMatch.none;
  var file = withoutExtension(filePath);
  if (file.endsWith('/index')) file = dirOf(file);
  final tail = segments.join('/');
  if (segments.length >= 2 && (file == tail || file.endsWith('/$tail'))) {
    return ImportMatch.exact;
  }
  final dirs = _directories(filePath);
  final stem = stemOf(filePath);
  return segments.any((s) => dirs.contains(s) || s == stem)
      ? ImportMatch.near
      : ImportMatch.none;
}

/// A relative Python module (`.`, `..a.b`) as a path from the root.
String _pythonResolve(String source, String fromPath) {
  var dots = 0;
  while (dots < source.length && source[dots] == '.') {
    dots++;
  }
  var dir = dirOf(fromPath);
  for (var i = 1; i < dots; i++) {
    dir = dirOf(dir);
  }
  final rest = source.substring(dots).split('.').where((s) => s.isNotEmpty);
  return [if (dir.isNotEmpty) dir, ...rest].join('/');
}

ImportMatch _pythonRelative(String source, String fromPath, String filePath) {
  final resolved = _pythonResolve(source, fromPath);
  final file = withoutExtension(filePath);
  if (file == resolved || file == '$resolved/__init__') {
    return ImportMatch.exact;
  }
  return _isUnder(filePath, resolved) ? ImportMatch.near : ImportMatch.none;
}

/// Whether [segments] occur in [parts] at [start], anchored: two or more
/// segments, or a match at the root or directly after a source root.
bool _anchoredAt(List<String> parts, List<String> segments, int start) {
  if (start < 0 || start + segments.length > parts.length) return false;
  for (var i = 0; i < segments.length; i++) {
    if (parts[start + i] != segments[i]) return false;
  }
  return segments.length >= 2 ||
      start == 0 ||
      pythonSourceRoots.contains(parts[start - 1]);
}

ImportMatch _pythonAbsolute(String source, String filePath) {
  final segments = source.split('.').where((s) => s.isNotEmpty).toList();
  if (segments.isEmpty) return ImportMatch.none;
  var module = withoutExtension(filePath);
  if (module.endsWith('/__init__')) module = dirOf(module);
  final parts = module.split('/');
  if (_anchoredAt(parts, segments, parts.length - segments.length)) {
    return ImportMatch.exact;
  }
  final dirs = _directories(filePath);
  for (var i = 0; i + segments.length <= dirs.length; i++) {
    if (_anchoredAt(dirs, segments, i)) return ImportMatch.near;
  }
  return ImportMatch.none;
}

/// The components of a Go import path without a major version (`/v2`,
/// `.v3`); empty for the standard library.
List<String> _goComponents(String source) {
  final parts = source.split('/').where((p) => p.isNotEmpty).toList();
  if (parts.isEmpty || !parts.first.contains('.')) return const [];
  if (parts.length > 1 && _goMajorVersion.hasMatch(parts.last)) {
    parts.removeLast();
  }
  parts[parts.length - 1] = parts.last.replaceFirst(_goVersionSuffix, '');
  return parts;
}

ImportMatch _go(String source, String filePath, String? filePackage) {
  final parts = _goComponents(source);
  if (parts.isEmpty) return ImportMatch.none;
  final dirs = _directories(filePath);
  if (dirs.isEmpty) {
    return filePackage == parts.last ? ImportMatch.exact : ImportMatch.none;
  }
  final tail = dirs.length == 1 ? dirs : dirs.sublist(dirs.length - 2);
  if (tail.length > parts.length) return ImportMatch.none;
  for (var i = 0; i < tail.length; i++) {
    if (parts[parts.length - tail.length + i] != tail[i]) {
      return ImportMatch.none;
    }
  }
  return ImportMatch.exact;
}

/// Whether the Rust path [source] is in the standard library (`std`,
/// `core`, `alloc`, also written `::std`).
bool isRustStandardLibrary(String source) {
  final first = source.split('::').where((p) => p.isNotEmpty).firstOrNull;
  return first != null && _rustStandardCrates.contains(first);
}

/// The segments of a Rust path after the leading path keywords; null for
/// the standard library.
List<String>? _rustSegmentsOrNull(String source) {
  if (isRustStandardLibrary(source)) return null;
  final parts = source.split('::').where((p) => p.isNotEmpty).toList();
  var i = 0;
  while (i < parts.length && _rustPathKeywords.contains(parts[i])) {
    i++;
  }
  return parts.sublist(i);
}

List<String> _rustSegments(String source) =>
    _rustSegmentsOrNull(source) ?? const [];

ImportMatch _rust(String source, String filePath, Iterable<String> modules) {
  final segments = _rustSegmentsOrNull(source);
  if (segments == null) return ImportMatch.none;
  if (segments.isEmpty) return ImportMatch.near;
  final dirs = _directories(filePath);
  final stem = stemOf(filePath);
  if (segments.last == stem ||
      (dirs.isNotEmpty && segments.last == dirs.last) ||
      modules.contains(segments.last)) {
    return ImportMatch.exact;
  }
  return segments.any((s) => s == stem || dirs.contains(s))
      ? ImportMatch.near
      : ImportMatch.none;
}

/// The path a Dart import names (relative to the package root for
/// `package:` URIs); null for `dart:` libraries.
String? _dartPath(String source, String fromPath) {
  if (source.startsWith('dart:')) return null;
  if (source.startsWith('package:')) {
    final rest = source.substring('package:'.length);
    final slash = rest.indexOf('/');
    return slash < 0 ? null : rest.substring(slash + 1);
  }
  return _resolve(dirOf(fromPath), source);
}

ImportMatch _dart(String source, String fromPath, String filePath) {
  if (source.startsWith('dart:')) return ImportMatch.none;
  if (source.startsWith('package:')) {
    final rest = source.substring('package:'.length);
    final slash = rest.indexOf('/');
    if (slash < 0) return ImportMatch.none;
    final path = rest.substring(slash + 1);
    if (filePath == path || filePath.endsWith('/$path')) {
      return ImportMatch.exact;
    }
    return _directories(filePath).contains(rest.substring(0, slash))
        ? ImportMatch.near
        : ImportMatch.none;
  }
  final resolved = _resolve(dirOf(fromPath), source);
  if (filePath == resolved) return ImportMatch.exact;
  return _isUnder(filePath, dirOf(resolved))
      ? ImportMatch.near
      : ImportMatch.none;
}
