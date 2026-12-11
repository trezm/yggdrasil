/// Preparing a call's receiver, and the name evidence used in resolution
/// (design §1.2, "Preparing the call" and "Name affinity").
library;

/// A call receiver after normalisation.
final class PreparedReceiver {
  const PreparedReceiver(
    this.text,
    this.segments, {
    this.constructed,
    this.isValue = false,
  });

  /// The normalised receiver text; empty when nothing nameable is left.
  final String text;

  /// [text] split on `.`, `::`, `->` and `?.`.
  final List<String> segments;

  /// The type of a receiver that constructs its value (`new Foo()`, `Foo{}`,
  /// `Foo()`, `Foo::new()`), qualified segments joined with `.` like a
  /// declared type (`render.JSON`); null otherwise.
  final String? constructed;

  /// Whether the receiver is a value of unknown type (§1.2, "Values"): the
  /// result of a call or an index that does not construct its value
  /// (`App::create(x)`, `make().b`, `xs[0]`), or one with an unread part
  /// (`_.params`). `super()` is not a value.
  final bool isValue;

  /// The last segment, or `''`.
  String get last => segments.isEmpty ? '' : segments.last;
}

final _leadingWord = RegExp(r'^(mut|new|await)\s+');
final _whitespace = RegExp(r'\s+');
final _segmentSeparator = RegExp(r'::|->|\?\.|\.');
final _identifier = RegExp(r'^[A-Za-z_$][\w$]*$');
const _constructorNames = {'new', 'default'};

/// Whether [s] is an identifier.
bool isIdentifier(String s) => _identifier.hasMatch(s);

/// Normalises [receiver] (§1.2): drops whitespace, wrapping parentheses,
/// leading `&`/`*`/`mut`/`new`/`await`, generic argument lists (`::<T>`,
/// `<T>`), composite literal bodies (`Foo{…}`) and trailing `(...)`/`?`/`!`,
/// and recognises receivers that construct their value.
PreparedReceiver prepareReceiver(String receiver) {
  var r = receiver.trim();
  var isNew = false;
  while (true) {
    r = r.trim();
    if (r.startsWith('&') || r.startsWith('*')) {
      // Receivers come without whitespace: `&mut self` arrives as `&mutself`.
      r = r.substring(1).replaceFirst(RegExp(r'^\s*mut(?=[\s\w])'), '');
    } else if (_leadingWord.firstMatch(r) case final m?) {
      isNew = isNew || m[1] == 'new';
      r = r.substring(m.end);
    } else if (r.startsWith('(') && _matchingClose(r, 0) == r.length - 1) {
      r = r.substring(1, r.length - 1);
    } else {
      break;
    }
  }
  r = _dropGenerics(r.replaceAll(_whitespace, ''));

  String? constructed;
  var outermost = true;
  var called = false;
  var changed = true;
  while (changed && r.isNotEmpty) {
    changed = false;
    final last = r[r.length - 1];
    if (last == '?' || last == '!') {
      r = r.substring(0, r.length - 1);
      changed = true;
    } else if (last == ')' || last == '}') {
      // At 0 the brackets are the whole receiver (an object literal): keep.
      final open = _matchingOpen(r, last == ')' ? '(' : '{', last);
      if (open > 0) {
        final head = r.substring(0, open);
        if (outermost) constructed = _constructedType(head, last, isNew);
        outermost = false;
        called = true;
        r = head;
        changed = true;
      }
    } else if (r.endsWith('::') || last == '.') {
      // Left behind by a dropped generic argument list: `foo::<T>()`.
      r = r.substring(0, r.length - (last == '.' ? 1 : 2));
      changed = true;
    }
  }
  final segments = receiverSegments(r);
  if (isNew &&
      outermost &&
      segments.isNotEmpty &&
      segments.every(isIdentifier)) {
    // `new Foo` without an argument list.
    constructed = segments.join('.');
  }
  final isValue =
      constructed == null &&
      r != 'super' &&
      (called || r.contains('(') || r.contains('[') || segments.contains('_'));
  return PreparedReceiver(
    r,
    segments,
    constructed: constructed,
    isValue: isValue,
  );
}

/// The constructed type when a receiver is [head] followed by a call (`)`)
/// or a composite literal (`}`), or null.
String? _constructedType(String head, String closing, bool isNew) {
  final segments = receiverSegments(head);
  if (segments.isEmpty || !segments.every(isIdentifier)) return null;
  if (closing == '}' || isNew) return segments.join('.');
  if (segments.length > 1 &&
      head.contains('::') &&
      _constructorNames.contains(segments.last)) {
    return segments.sublist(0, segments.length - 1).join('.');
  }
  return startsUpperCase(segments.last) ? segments.join('.') : null;
}

/// [receiver] normalised as by [prepareReceiver].
String normalizeReceiver(String receiver) => prepareReceiver(receiver).text;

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

/// Index of the [open] bracket matching the final [close] of [s], or -1.
int _matchingOpen(String s, String open, String close) {
  var depth = 0;
  for (var i = s.length - 1; i >= 0; i--) {
    if (s[i] == close) depth++;
    if (s[i] == open && --depth == 0) return i;
  }
  return -1;
}

/// Index of the `)` matching the `(` at [start] of [s], or -1.
int _matchingClose(String s, int start) {
  var depth = 0;
  for (var i = start; i < s.length; i++) {
    if (s[i] == '(') depth++;
    if (s[i] == ')' && --depth == 0) return i;
  }
  return -1;
}

/// The segments of a normalised receiver: split on `.`, `::`, `->` and `?.`.
List<String> receiverSegments(String normalized) =>
    normalized.split(_segmentSeparator).where((p) => p.isNotEmpty).toList();

/// The last segment of a [receiver] after normalisation, or `''`.
String lastSegment(String receiver) => prepareReceiver(receiver).last;

/// Whether [s] starts with an upper-case letter.
bool startsUpperCase(String s) {
  if (s.isEmpty) return false;
  final c = s[0];
  return c != c.toLowerCase() && c == c.toUpperCase();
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

/// Universal protocol methods: multi-word names that many unrelated types
/// implement, so they are never distinctive (row 31).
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

/// Universal traits: so many unrelated types implement them that a
/// trait-qualified call `Tr::f(x)` says nothing about the target (row 22).
const universalTraits = {
  'Default',
  'Clone',
  'Copy',
  'From',
  'Into',
  'TryFrom',
  'TryInto',
  'ToString',
  'Display',
  'Debug',
  'Iterator',
  'IntoIterator',
  'PartialEq',
  'Eq',
  'PartialOrd',
  'Ord',
  'Hash',
  'AsRef',
  'AsMut',
  'Deref',
  'DerefMut',
  'Drop',
  'FromStr',
  'Future',
  'Send',
  'Sync',
  'Serialize',
  'Deserialize',
};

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

/// Name affinity between a [receiver] name and a [type] name (§1.2): the
/// receiver stands for the whole type name. It has as many words as the type
/// and each abbreviates the corresponding one (`ctx` → `Context`, `app_ctx`
/// → `AppContext`), or it is the initials of the type's words (`rg` →
/// `RouterGroup`), or it is the initial of the type's last word (`c` →
/// `BasicContext`). Matching only part of the name (`request` and
/// `ActixRequest`) is no affinity.
bool hasNameAffinity(String receiver, String type) {
  final r = splitWords(receiver);
  final t = splitWords(type);
  if (r.isEmpty || t.isEmpty) return false;
  if (r.length == t.length) {
    var all = true;
    for (var i = 0; i < r.length && all; i++) {
      all = abbreviates(r[i], t[i]);
    }
    if (all) return true;
  }
  final joined = r.join();
  if (joined == t.map((w) => w[0]).join()) return true;
  return joined.length == 1 && joined == t.last[0];
}

/// Whether a method name is distinctive enough to link on its own (row 31):
/// two or more alphabetic words (digit runs do not count: `sha256`, `utf8`)
/// and not a [protocolMethods] name.
bool isDistinctiveName(String name) =>
    splitWords(name).where((w) => _alphabetic.hasMatch(w)).length >= 2 &&
    !protocolMethods.contains(name);

final _alphabetic = RegExp(r'^[a-z]+$');
