import 'dart:io';
import 'package:ygg_treesitter/ygg_treesitter.dart';
Future<void> main(List<String> args) async {
  final a = TreeSitterAnalyzer();
  var files = 0, errors = 0, defs = 0, calls = 0;
  final sw = Stopwatch()..start();
  for (final dir in args) {
    for (final f in Directory(dir).listSync(recursive: true).whereType<File>()) {
      if (a.languageOf(f.path) == null) continue;
      String src; try { src = f.readAsStringSync(); } catch (_) { continue; }
      final s = (await a.symbols(f.path, src))!;
      await a.highlights(f.path, src);
      files++; defs += s.defs.length; calls += s.calls.length;
      if (s.hasErrors) { errors++; if (errors <= 8) print('ERR ${f.path}'); }
    }
  }
  print('files $files errors $errors defs $defs calls $calls ${sw.elapsedMilliseconds}ms');
}
