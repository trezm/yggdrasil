import 'dart:convert';

import 'package:test/test.dart';
import 'package:ygg_treesitter/src/source_text.dart';

void main() {
  test('UTF-8 encoding matches dart:convert for valid text', () {
    const text = 'aé中\u{1F600}\n\r\nz';
    expect(SourceText(text).utf8, utf8.encode(text));
  });

  test('unpaired surrogates become U+FFFD and keep the mapping exact', () {
    final text = 'a\uD800b\uDC00c';
    final source = SourceText(text);
    expect(source.utf8.length, 1 + 3 + 1 + 3 + 1);
    expect(source.column(0, 4), 2);
    expect(source.slice(4, 9), 'b\uDC00c');
  });

  test('rows, byte columns → UTF-16 columns', () {
    const text = 'ab\nñ\u{1F600}x\r\nlast';
    final source = SourceText(text);
    expect(source.lineCount, 3);
    expect(source.column(1, 0), 0);
    expect(source.column(1, 2), 1); // after ñ
    expect(source.column(1, 6), 3); // after the emoji (a surrogate pair)
    expect(source.column(1, 7), 4);
    expect(source.lineLength(1), 4); // \r excluded
    expect(source.rowOfByte(source.lineStartByte(2)), 2);
    expect(source.slice(3, 9), 'ñ\u{1F600}');
  });
}
