import 'dart:io';

import 'package:material_ui/material_ui.dart';
import 'package:path_provider/path_provider.dart';
import 'package:ygg_sources/ygg_sources.dart';

import 'src/app/app_services.dart';
import 'src/app/launch.dart';
import 'src/app/yggdrasil_app.dart';
import 'src/auth/auth_controller.dart';
import 'src/auth/github_access.dart';
import 'src/auth/token_store.dart';
import 'src/session/review_spec.dart';
import 'src/session/session_store.dart';

/// Starts the app; the arguments are described by [launchUsage].
Future<void> main(List<String> args) async {
  var request = parseLaunchArguments(args);
  if (request is LaunchLocal) request = await resolveLocalLaunch(request);
  final ReviewSpec? initial;
  switch (request) {
    case LaunchHelp():
      stdout.writeln(launchUsage);
      exit(0);
    case LaunchError(:final message, :final exitCode):
      stderr
        ..writeln('yggdrasil: $message')
        ..writeln()
        ..writeln(launchUsage);
      exit(exitCode);
    case LaunchReview(:final spec):
      initial = spec;
    case LaunchHome() || LaunchLocal():
      initial = null;
  }

  WidgetsFlutterBinding.ensureInitialized();
  final store = FileSessionStore(await getApplicationSupportDirectory());
  const github = LiveGitHubAccess();
  final auth = AuthController(store: const SecureTokenStore(), github: github);
  final services = AppServices(
    auth: auth,
    github: github,
    store: store,
    createSession: liveSessionFactory(store),
    entire: const EntireCli(),
  );
  runApp(YggdrasilApp(services: services, initialReview: initial));
  await auth.resolve();
}
