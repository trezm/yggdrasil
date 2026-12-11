import 'dart:convert';
import 'dart:ffi';
import 'dart:io';

import 'package:ffi/ffi.dart';
import 'package:ygg_treesitter/src/native.dart';

void main(List<String> args) {
  final lang = args[0];
  final bytes = utf8.encode(File(args[1]).readAsStringSync());
  final buf = malloc<Uint8>(bytes.length + 1);
  buf.asTypedList(bytes.length).setAll(0, bytes);
  final name = lang.toNativeUtf8();
  final s = yggSexp(name, buf, bytes.length);
  print(s == nullptr ? 'null' : s.toDartString());
}
