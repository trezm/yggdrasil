/// Fetching the pinned sources of `grammars.json` into `third_party/`.
///
/// Used by `tool/fetch_grammars.dart` and, when `third_party/` is missing or
/// stale, by `hook/build.dart`.
library;

import 'dart:io';

import 'manifest.dart';

/// Fetching or verifying a pin failed.
final class FetchException implements Exception {
  FetchException(this.message);

  /// One line describing what failed.
  final String message;

  @override
  String toString() => message;
}

/// Brings `third_party/` below [root] in line with [manifest]: shallow-fetches
/// every pin whose stamp is missing or different (every pin when [force]),
/// verifies the checked-out commit, copies the listed files and writes the
/// generated wrapper sources and header.
///
/// Holds an exclusive lock on `third_party/.lock` meanwhile, so concurrent
/// builds (e.g. two target architectures) do not fetch over each other.
/// Throws [FetchException].
Future<void> fetchSources(
  Directory root,
  Manifest manifest, {
  bool force = false,
  void Function(String line) log = _ignore,
}) async {
  // File systems with coarse timestamps can record a file created just after
  // this point as slightly earlier, hence the margin.
  final started = DateTime.now().subtract(const Duration(minutes: 1));
  final dir = Directory('${root.path}/$thirdPartyDir')
    ..createSync(recursive: true);
  final lock = File('${dir.path}/.lock').openSync(mode: FileMode.append);
  try {
    await lock.lock(FileLock.blockingExclusive);
    final failures = <String>[];
    await Future.wait([
      for (final pin in manifest.pins)
        _fetchPin(root, pin, force: force, log: log).catchError((Object e) {
          failures.add('${pin.name}: $e');
        }),
    ]);
    if (failures.isNotEmpty) throw FetchException(failures.join('; '));

    for (final grammar in manifest.grammars) {
      grammar.wrappers.forEach((path, content) => _write(root, path, content));
    }
    _write(
      root,
      '$thirdPartyDir/$languagesHeaderName',
      manifest.languagesHeader,
    );
    final problems = manifest.problems(root);
    if (problems.isNotEmpty) throw FetchException(problems.join('; '));
  } finally {
    lock.closeSync();
  }
  _backdate(dir, started);
}

/// Sets the modification time of every file written since [started] to an
/// hour before it. When the build hook fetches, the hook runner would
/// otherwise see its own dependencies as "modified during build" and build
/// again next time. Change detection is unaffected: the runner re-hashes any
/// file whose size or modification time differs from what it recorded.
void _backdate(Directory dir, DateTime started) {
  final past = started.subtract(const Duration(hours: 1));
  for (final entity in dir.listSync(recursive: true, followLinks: false)) {
    if (entity is File && !entity.lastModifiedSync().isBefore(started)) {
      entity.setLastModifiedSync(past);
    }
  }
}

void _ignore(String line) {}

Future<void> _fetchPin(
  Directory root,
  SourcePin pin, {
  required bool force,
  required void Function(String) log,
}) async {
  final dest = Directory('${root.path}/${pin.dir}');
  final stamp = File('${dest.path}/$stampFileName');
  if (!force && stamp.existsSync() && stamp.readAsStringSync() == pin.stamp) {
    log('${pin.name}: up to date at ${pin.commit}');
    return;
  }

  final checkout = await Directory.systemTemp.createTemp('ygg_fetch_');
  try {
    await _git(checkout, ['init', '--quiet']);
    await _git(checkout, ['remote', 'add', 'origin', pin.repo]);
    await _git(checkout, [
      'fetch',
      '--quiet',
      '--depth',
      '1',
      'origin',
      pin.ref,
    ]);
    await _git(checkout, ['checkout', '--quiet', 'FETCH_HEAD']);
    final head = (await _git(checkout, ['rev-parse', 'HEAD'])).trim();
    if (head != pin.commit) {
      throw FetchException(
        'ref ${pin.ref} of ${pin.repo} is at $head, but grammars.json pins '
        '${pin.commit}; update the pin deliberately or fix the ref',
      );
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
        throw FetchException('$path does not exist in ${pin.repo}');
      }
    }
    // Written last: a fetch interrupted before this point is redone.
    stamp.writeAsStringSync(pin.stamp);
    log('${pin.name}: fetched ${pin.ref} (${pin.commit})');
  } finally {
    checkout.deleteSync(recursive: true);
  }
}

Future<String> _git(Directory cwd, List<String> args) async {
  final ProcessResult result;
  try {
    result = await Process.run('git', [
      '-c',
      'advice.detachedHead=false',
      ...args,
    ], workingDirectory: cwd.path);
  } on ProcessException catch (e) {
    throw FetchException('cannot run git (${e.message}); install git');
  }
  if (result.exitCode != 0) {
    final error = (result.stderr as String).trim().replaceAll('\n', ' ');
    throw FetchException('git ${args.join(' ')} failed: $error');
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
