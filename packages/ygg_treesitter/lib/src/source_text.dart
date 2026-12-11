import 'dart:typed_data';

/// A source string, its UTF-8 encoding as handed to tree-sitter, and the
/// mapping from tree-sitter positions (row, byte column) back to UTF-16.
///
/// Lines are split on `\n` only, like tree-sitter rows; a `\r` before it is
/// part of the line. Unpaired surrogates are encoded as U+FFFD (3 bytes), so
/// every UTF-16 code unit maps to a whole number of bytes and the mapping is
/// exact for any Dart string.
final class SourceText {
  SourceText(this.text) {
    // At most 3 bytes per UTF-16 code unit (a surrogate pair is 4 for 2).
    final buffer = Uint8List(text.length * 3);
    var used = 0;
    var lineAscii = true;
    _lineStartBytes.add(0);
    _lineStartUnits.add(0);
    for (var i = 0; i < text.length; i++) {
      final unit = text.codeUnitAt(i);
      if (unit < 0x80) {
        buffer[used++] = unit;
        if (unit == 0x0A) {
          _lineAscii.add(lineAscii);
          lineAscii = true;
          _lineStartBytes.add(used);
          _lineStartUnits.add(i + 1);
        }
        continue;
      }
      lineAscii = false;
      if (unit < 0x800) {
        buffer[used++] = 0xC0 | (unit >> 6);
        buffer[used++] = 0x80 | (unit & 0x3F);
      } else if (_isLead(unit) &&
          i + 1 < text.length &&
          _isTrail(text.codeUnitAt(i + 1))) {
        final rune =
            0x10000 + ((unit - 0xD800) << 10) + (text.codeUnitAt(++i) - 0xDC00);
        buffer[used++] = 0xF0 | (rune >> 18);
        buffer[used++] = 0x80 | ((rune >> 12) & 0x3F);
        buffer[used++] = 0x80 | ((rune >> 6) & 0x3F);
        buffer[used++] = 0x80 | (rune & 0x3F);
      } else {
        final rune = _isLead(unit) || _isTrail(unit) ? 0xFFFD : unit;
        buffer[used++] = 0xE0 | (rune >> 12);
        buffer[used++] = 0x80 | ((rune >> 6) & 0x3F);
        buffer[used++] = 0x80 | (rune & 0x3F);
      }
    }
    _lineAscii.add(lineAscii);
    utf8 = Uint8List.sublistView(buffer, 0, used);
  }

  /// The source.
  final String text;

  /// UTF-8 encoding of [text].
  late final Uint8List utf8;

  final _lineStartBytes = <int>[];
  final _lineStartUnits = <int>[];
  final _lineAscii = <bool>[];

  /// Number of lines (rows); a trailing newline starts an empty last line.
  int get lineCount => _lineStartBytes.length;

  /// UTF-8 offset of the start of [row].
  int lineStartByte(int row) => _lineStartBytes[row];

  /// UTF-16 length of [row] without its `\n` and a `\r` before it.
  int lineLength(int row) {
    final start = _lineStartUnits[row];
    var end = row + 1 < lineCount ? _lineStartUnits[row + 1] - 1 : text.length;
    if (end > start && text.codeUnitAt(end - 1) == 0x0D) end--;
    return end - start;
  }

  /// The row containing UTF-8 offset [byte].
  int rowOfByte(int byte) {
    var low = 0;
    var high = _lineStartBytes.length - 1;
    while (low < high) {
      final mid = (low + high + 1) >> 1;
      if (_lineStartBytes[mid] <= byte) {
        low = mid;
      } else {
        high = mid - 1;
      }
    }
    return low;
  }

  /// UTF-16 column of byte column [byteColumn] in [row].
  int column(int row, int byteColumn) {
    if (_lineAscii[row]) return byteColumn;
    final lineUnit = _lineStartUnits[row];
    final lineByte = _lineStartBytes[row];
    final target = lineByte + byteColumn;
    // Start from the nearest checkpoint at or before the target within the
    // line, so a column costs O(checkpoint interval), not O(line length).
    var unit = lineUnit;
    var byte = lineByte;
    final checkpoint = _checkpoints[target >> _checkpointShift];
    final checkpointByte = checkpoint >> 32;
    if (checkpointByte >= lineByte && checkpointByte <= target) {
      byte = checkpointByte;
      unit = checkpoint & 0xFFFFFFFF;
    }
    while (byte < target && unit < text.length) {
      final width = _utf8Width(unit);
      if (byte + width > target) break;
      byte += width;
      unit += width == 4 ? 2 : 1;
    }
    return unit - lineUnit;
  }

  static const _checkpointShift = 6;

  /// For every block of 2^[_checkpointShift] bytes: the byte offset (high 32
  /// bits) and UTF-16 offset (low 32 bits) of the first character starting
  /// in the block, or of the block's last character start before it.
  late final Int64List _checkpoints = () {
    final checkpoints = Int64List((utf8.length >> _checkpointShift) + 1);
    var byte = 0;
    var unit = 0;
    for (var block = 0; block < checkpoints.length; block++) {
      final blockStart = block << _checkpointShift;
      while (byte < blockStart && unit < text.length) {
        final width = _utf8Width(unit);
        byte += width;
        unit += width == 4 ? 2 : 1;
      }
      checkpoints[block] = (byte << 32) | unit;
    }
    return checkpoints;
  }();

  /// UTF-16 offset of UTF-8 offset [byte].
  int unitOffset(int byte) {
    final row = rowOfByte(byte);
    return _lineStartUnits[row] + column(row, byte - _lineStartBytes[row]);
  }

  /// The source text of the UTF-8 range `[startByte, endByte)`.
  String slice(int startByte, int endByte) =>
      text.substring(unitOffset(startByte), unitOffset(endByte));

  int _utf8Width(int index) {
    final unit = text.codeUnitAt(index);
    if (unit < 0x80) return 1;
    if (unit < 0x800) return 2;
    if (_isLead(unit) &&
        index + 1 < text.length &&
        _isTrail(text.codeUnitAt(index + 1))) {
      return 4;
    }
    return 3;
  }

  static bool _isLead(int unit) => unit >= 0xD800 && unit <= 0xDBFF;
  static bool _isTrail(int unit) => unit >= 0xDC00 && unit <= 0xDFFF;
}
