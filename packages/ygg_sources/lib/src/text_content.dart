/// Shared rules for turning raw file bytes into reviewable text.
library;

import 'dart:convert';

/// Files larger than this many bytes are not read (2 MB).
const maxTextFileBytes = 2 * 1024 * 1024;

/// How many leading bytes are scanned for a NUL byte, like git's own binary
/// detection.
const _binarySniffBytes = 8000;

/// Decodes [bytes] as UTF-8 text, or returns null when the content is
/// considered binary (a NUL byte in the first 8,000 bytes, or invalid UTF-8)
/// or is larger than [maxTextFileBytes].
String? decodeTextContent(List<int> bytes) {
  if (bytes.length > maxTextFileBytes) return null;
  final sniff = bytes.length < _binarySniffBytes
      ? bytes.length
      : _binarySniffBytes;
  for (var i = 0; i < sniff; i++) {
    if (bytes[i] == 0) return null;
  }
  try {
    return utf8.decode(bytes);
  } on FormatException {
    return null;
  }
}
