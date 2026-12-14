import 'package:file_selector/file_selector.dart';
import 'package:http/http.dart' as http;
import 'package:material_ui/material_ui.dart';
import 'package:url_launcher/url_launcher.dart';
import 'package:ygg_core/model.dart';
import 'package:ygg_sources/ygg_sources.dart';

import '../auth/auth_controller.dart';
import '../auth/github_access.dart';
import '../screens/home/open_validation.dart';
import '../session/analysis_loader.dart';
import '../session/github_host.dart';
import '../session/highlighting.dart';
import '../session/review_session.dart';
import '../session/review_spec.dart';
import '../session/sample_services.dart';
import '../session/session_services.dart';
import '../session/session_store.dart';

/// Creates the session for [spec]; [token] is the GitHub token, if signed in.
typedef SessionFactory = ReviewSession Function(ReviewSpec spec, String? token);

/// Everything the screens need from the outside world. Provided by
/// [AppScope]; tests provide fakes.
class AppServices {
  AppServices({
    required this.auth,
    required this.github,
    required this.store,
    required this.createSession,
    this.entire,
    ValueNotifier<ThemeMode>? themeMode,
    this.pickDirectory = _pickDirectory,
    this.pickSaveLocation = _pickSaveLocation,
    this.openUrl = _openUrl,
    this.inspectRepository = GitRepositoryInfo.inspect,
    this.detectRemote = _detectRemote,
    this.revisionExists = gitRevisionExists,
  }) : themeMode = themeMode ?? ValueNotifier(ThemeMode.system);

  final AuthController auth;
  final GitHubAccess github;
  final EntireAccess? entire;
  final SessionStore store;
  final SessionFactory createSession;

  /// Light / dark / follow the system.
  final ValueNotifier<ThemeMode> themeMode;

  /// Shows a folder picker; null when cancelled.
  final Future<String?> Function() pickDirectory;

  /// Shows a save dialog for [suggestedName]; null when cancelled.
  final Future<String?> Function(String suggestedName) pickSaveLocation;

  /// Opens [url] in the browser; false when that failed.
  final Future<bool> Function(Uri url) openUrl;

  /// See [GitRepositoryInfo.inspect].
  final Future<GitRepositoryInfo?> Function(String path) inspectRepository;

  /// The remote of the clone at [path] that points at [pullRequest]'s
  /// repository; null when none does. Throws [GitException] when [path] is
  /// not a repository.
  final Future<GitHubRemote?> Function(String path, PullRequestRef pullRequest)
  detectRemote;

  /// Whether `rev` names a commit in the repository at `repo`.
  final Future<bool> Function(String repo, String rev) revisionExists;

  /// Releases what the services own.
  void dispose() {
    auth.dispose();
    themeMode.dispose();
  }

  static Future<String?> _pickDirectory() => getDirectoryPath();

  static Future<String?> _pickSaveLocation(String suggestedName) async =>
      (await getSaveLocation(suggestedName: suggestedName))?.path;

  static Future<bool> _openUrl(Uri url) async {
    try {
      return await launchUrl(url);
    } on Object {
      return false;
    }
  }

  static Future<GitHubRemote?> _detectRemote(
    String path,
    PullRequestRef pullRequest,
  ) => GitHubRemote.detect(path, matching: pullRequest);
}

/// Makes [AppServices] available to the widget tree.
class AppScope extends InheritedWidget {
  const AppScope({super.key, required this.services, required super.child});

  final AppServices services;

  static AppServices of(BuildContext context) =>
      context.dependOnInheritedWidgetOfExactType<AppScope>()!.services;

  @override
  bool updateShouldNotify(AppScope oldWidget) =>
      !identical(services, oldWidget.services);
}

/// The production [SessionFactory]: analysis in a background isolate,
/// tree-sitter highlighting, the GitHub review API for pull requests, the
/// sample's in-memory services for the sample.
SessionFactory liveSessionFactory(SessionStore store) => (spec, token) {
  if (spec is SampleSpec) {
    return ReviewSession(
      target: const ReviewTarget(SampleSpec()),
      services: sampleServices(),
    );
  }
  http.Client? client;
  ReviewBackend? backend;
  void Function(String)? updateToken;
  if (spec case EntireSpec(:final change)) {
    backend = EntireReviewBackend(client = http.Client(), change);
  }
  if (spec case PullRequestSpec(
    :final pullRequest,
  ) when token != null && isSupportedHost(pullRequest.host)) {
    final githubBackend = GitHubReviewBackend(
      gitHubApiFor(pullRequest, token, client: () => client = http.Client()),
      pullRequest,
    );
    backend = githubBackend;
    updateToken = githubBackend.api.updateToken;
  }
  return ReviewSession(
    target: ReviewTarget(spec, token: spec is PullRequestSpec ? token : null),
    services: SessionServices(
      loader: const IsolateAnalysisLoader(),
      store: store,
      highlighter: TreeSitterHighlighter(),
      backend: backend,
      onTokenChanged: updateToken,
      onClose: client?.close,
    ),
  );
};
