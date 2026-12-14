import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:material_ui/material_ui.dart';
import 'package:ygg_core/model.dart';
import 'package:ygg_sources/ygg_sources.dart';
import 'package:yggdrasil/src/app/app_services.dart';
import 'package:yggdrasil/src/app/yggdrasil_app.dart';
import 'package:yggdrasil/src/auth/auth_controller.dart';
import 'package:yggdrasil/src/auth/github_access.dart';
import 'package:yggdrasil/src/auth/token_store.dart';
import 'package:yggdrasil/src/session/review_spec.dart';
import 'package:yggdrasil/src/session/session_store.dart';

/// A scriptable [GitHubAccess].
class FakeGitHubAccess implements GitHubAccess {
  FakeGitHubAccess({this.cliToken, Map<String, GitHubUser>? users})
    : users = users ?? {};

  /// What `gh auth token` returns.
  String? cliToken;

  /// Valid tokens; anything else is rejected with HTTP 401.
  final Map<String, GitHubUser> users;

  /// When set, [viewer] throws it (e.g. a network error).
  Object? viewerError;

  List<ReviewRequest> requests = const [];
  Object? requestsError;
  int requestCalls = 0;

  /// Handles device-flow HTTP requests.
  http.Client Function() clientFactory = () =>
      MockClient((_) async => http.Response('{}', 500));

  @override
  Future<String?> ghToken() async => cliToken;

  @override
  Future<GitHubUser> viewer(String token) async {
    if (viewerError case final e?) throw e;
    final user = users[token];
    if (user == null) {
      throw GitHubAuthException(message: 'Bad credentials');
    }
    return user;
  }

  @override
  Future<List<ReviewRequest>> reviewRequests(String token) async {
    requestCalls++;
    if (requestsError case final e?) throw e;
    return requests;
  }

  @override
  http.Client newClient() => clientFactory();

  @override
  DeviceFlow deviceFlow(http.Client client) => DeviceFlow(
    client: client,
    sleep: (_) => Future<void>.delayed(const Duration(seconds: 1)),
  );
}

/// Services with fakes; [createSession] must be given for review screens.
AppServices fakeAppServices({
  FakeGitHubAccess? github,
  EntireAccess? entire,
  TokenStore? tokens,
  SessionStore? store,
  SessionFactory? createSession,
  String clientId = '',
  Future<String?> Function()? pickDirectory,
  Future<GitRepositoryInfo?> Function(String path)? inspectRepository,
  Future<GitHubRemote?> Function(String path, PullRequestRef ref)? detectRemote,
  Future<bool> Function(String repo, String rev)? revisionExists,
  List<Uri>? openedUrls,
}) {
  final access = github ?? FakeGitHubAccess();
  return AppServices(
    auth: AuthController(
      store: tokens ?? MemoryTokenStore(),
      github: access,
      clientId: clientId,
    ),
    github: access,
    entire: entire,
    store: store ?? MemorySessionStore(),
    createSession:
        createSession ??
        (spec, token) => throw StateError('no session factory'),
    themeMode: ValueNotifier(ThemeMode.light),
    pickDirectory: pickDirectory ?? () async => null,
    pickSaveLocation: (_) async => null,
    openUrl: (url) async {
      openedUrls?.add(url);
      return true;
    },
    inspectRepository: inspectRepository ?? (_) async => null,
    detectRemote: detectRemote ?? (_, _) async => null,
    revisionExists: revisionExists ?? (_, _) async => true,
  );
}

/// Pumps the app with [services], optionally opening [review] directly.
/// [wrap] can put widgets around the app (e.g. a repaint boundary).
Future<void> pumpApp(
  WidgetTester tester,
  AppServices services, {
  ReviewSpec? review,
  bool resolveAuth = true,
  Widget Function(Widget app)? wrap,
}) async {
  addTearDown(services.dispose);
  final app = YggdrasilApp(services: services, initialReview: review);
  await tester.pumpWidget(wrap == null ? app : wrap(app));
  if (resolveAuth) await services.auth.resolve();
  await tester.pump();
}
