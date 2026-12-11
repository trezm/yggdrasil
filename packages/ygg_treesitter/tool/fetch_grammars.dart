/// Fetches the pinned tree-sitter runtime and grammar sources listed in
/// `grammars.json` into `third_party/`.
///
/// ```
/// dart run tool/fetch_grammars.dart [--force]
/// ```
///
/// Each pin is shallow-fetched at its `ref`, the checked-out commit is
/// compared with the pinned `commit`, and only the listed files plus the
/// licence are copied. A stamp file makes reruns no-ops; `--force` refetches
/// everything.
library;

import 'dart:io';

import 'package:ygg_treesitter/src/manifest.dart';

Future<void> main(List<String> args) async {
  final unknown = args.where((a) => a != '--force').toList();
  if (unknown.isNotEmpty) {
    stderr.writeln('usage: $fetchCommand [--force]');
    exit(64);
  }
  final force = args.contains('--force');
  final root = Directory.fromUri(Platform.script.resolve('..'));

  final Manifest manifest;
  try {
    manifest = Manifest.load(root);
  } on Object catch (e) {
    stderr.writeln('error: cannot read grammars.json: $e');
    exit(1);
  }

  final failures = <String>[];
  await Future.wait([
    for (final pin in manifest.pins)
      _fetchPin(root, pin, force: force).catchError((Object e) {
        failures.add('${pin.name}: $e');
      }),
  ]);
  if (failures.isNotEmpty) {
    for (final failure in failures) {
      stderr.writeln('error: $failure');
    }
    exit(1);
  }

  for (final grammar in manifest.grammars) {
    grammar.wrappers.forEach((path, content) => _write(root, path, content));
  }
  _write(
    root,
    '$thirdPartyDir/$languagesHeaderName',
    manifest.languagesHeader,
  );

  final problems = manifest.problems(root);
  if (problems.isNotEmpty) {
    stderr.writeln('error: ${problems.join('; ')}');
    exit(1);
  }
  stdout.writeln('third_party/ is complete (${manifest.pins.length} pins).');
}

Future<void> _fetchPin(
  Directory root,
  SourcePin pin,
  {required bool force}
) async {
  final dest = Directory('${root.path}/${pin.dir}');
  final stamp = File('${dest.path}/$stampFileName');
  if (!force && stamp.existsSync() && stamp.readAsStringSync() == pin.stamp) {
    stdout.writeln('${pin.name}: up to date at ${pin.commit}');
    return;
  }

  final checkout = await Directory.systemTemp.createTemp('ygg_fetch_');
  try {
    await _git(checkout, ['init', '--quiet']);
    await _git(checkout, ['remote', 'add', 'origin', pin.repo]);
    await _git(checkout, ['fetch', '--quiet', '--depth', '1', 'origin', pin.ref]);
    await _git(checkout, ['checkout', '--quiet', 'FETCH_HEAD']);
    final head = (await _git(checkout, ['rev-parse', 'HEAD'])).trim();
    if (head != pin.commit) {
      throw 'ref ${pin.ref} of ${pin.repo} is at $head, but grammars.json '
          'pins ${pin.commit}. Update the pin deliberately or fix the ref.';
    }

    if (dest.existsSync()) dest.deleteSync(recursive: true);
    for (final path in pin.copiedPaths) {
      final source = '${checkout.path}/$path';
      final target = '${dest.path}/$path';
      if (FileSystemEntity.isDirectorySync(source)) {
        _copyDirectory(Directory(source), Directory(target));
      } else if (FileSystemEntity.isFileSync(source)) {
        File(target).parent.createSync(recursive: true);
        File(source).copySync(target);
      } else {
        throw '$path does not exist in ${pin.repo} at ${pin.commit}.';
      }
    }
    stamp.writeAsStringSync(pin.stamp);
    stdout.writeln('${pin.name}: fetched ${pin.ref} (${pin.commit})');
  } finally {
    checkout.deleteSync(recursive: true);
  }
}

Future<String> _git(Directory cwd, List<String> args) async {
  final ProcessResult result;
  try {
    result = await Process.run(
      'git',
      ['-c', 'advice.detachedHead=false', ...args],
      workingDirectory: cwd.path,
    );
  } on ProcessException catch (e) {
    throw 'cannot run git (${e.message}); install git and put it on PATH.';
  }
  if (result.exitCode != 0) {
    throw 'git ${args.join(' ')} failed: ${(result.stderr as String).trim()}';
  }
  return result.stdout as String;
}

void _copyDirectory(Directory source, Directory target) {
  for (final entity in source.listSync(recursive: true, followLinks: false)) {
    if (entity is! File) continue;
    final relative = entity.path.substring(source.path.length + 1);
    final destination = File('${target.path}/$relative');
    destination.parent.createSync(recursive: true);
    entity.copySync(destination.path);
  }
}

void _write(Directory root, String relative, String content) {
  final file = File('${root.path}/$relative');
  if (file.existsSync() && file.readAsStringSync() == content) return;
  file.parent.createSync(recursive: true);
  file.writeAsStringSync(content);
}
