import 'dart:io';

import 'package:ygg_cli/ygg_cli.dart';

Future<void> main(List<String> arguments) async {
  final code = await YggCli(
    out: stdout,
    err: stderr,
    workingDirectory: Directory.current.path,
    stdoutIsTerminal: stdout.hasTerminal,
    environment: Platform.environment,
  ).run(arguments);
  await stdout.flush();
  exit(code);
}
