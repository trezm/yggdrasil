import 'dart:io';

import 'package:flutter/services.dart';
import 'package:yggdrasil/src/theme/code_font.dart';

// flutter_tester runs from <artifacts>/engine/<platform>. Also support
// SDKs outside /opt and the standard macOS monospace font.
final _material = [
  if (Platform.environment['FLUTTER_ROOT'] case final root?)
    '$root/bin/cache/artifacts/material_fonts',
  '${File(Platform.resolvedExecutable).parent.parent.parent.path}/material_fonts',
  '/opt/flutter/bin/cache/artifacts/material_fonts',
].firstWhere((path) => Directory(path).existsSync(), orElse: () => '');
const _jetbrains = '/usr/share/fonts/truetype/jetbrains-mono';
const _dejavu = '/usr/share/fonts/truetype/dejavu/DejaVuSansMono.ttf';

bool? _loaded;

/// Loads Roboto, MaterialIcons and a monospace font (registered under
/// [kCodeFontFamily]) so that screenshots show real glyphs instead of boxes.
/// Returns false, loading nothing, when the font files are not installed.
Future<bool> loadRealFonts() async {
  if (_loaded != null) return _loaded!;
  final roboto = [
    for (final s in [
      'Regular',
      'Medium',
      'Bold',
      'Italic',
      'BoldItalic',
      'MediumItalic',
    ])
      '$_material/Roboto-$s.ttf',
  ];
  final icons = '$_material/MaterialIcons-Regular.otf';
  var mono = [
    for (final s in ['Regular', 'Bold', 'Italic', 'Medium'])
      '$_jetbrains/JetBrainsMono-$s.ttf',
  ];
  if (!mono.every((p) => File(p).existsSync())) {
    mono = [Platform.isMacOS ? '/System/Library/Fonts/SFNSMono.ttf' : _dejavu];
  }
  if (![...roboto, icons, ...mono].every((p) => File(p).existsSync())) {
    return _loaded = false;
  }
  Future<ByteData> read(String path) async =>
      ByteData.sublistView(Uint8List.fromList(File(path).readAsBytesSync()));
  Future<void> load(String family, List<String> paths) async {
    final loader = FontLoader(family);
    for (final p in paths) {
      loader.addFont(read(p));
    }
    await loader.load();
  }

  await load('Roboto', roboto);
  await load('MaterialIcons', [icons]);
  await load(kCodeFontFamily, mono);
  return _loaded = true;
}
