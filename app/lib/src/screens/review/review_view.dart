import 'package:flutter/services.dart';
import 'package:material_ui/material_ui.dart';
import 'package:ygg_core/model.dart';

import '../../app/app_services.dart';
import '../../auth/sign_in_dialog.dart';
import '../../session/error_text.dart';
import '../../session/review_session.dart';
import '../../widgets/forest/forest_controller.dart';
import '../../widgets/forest/forest_view.dart';
import '../../widgets/review/submit_review_dialog.dart';
import 'block_pane.dart';
import 'entire_threads.dart';
import 'export_dialog.dart';
import 'review_banners.dart';
import 'review_dialogs.dart';
import 'review_shortcuts.dart';
import 'review_top_bar.dart';
import 'split_view.dart';
import 'status_views.dart';

/// The review screen for a session: top bar, the tree and the selected
/// block side by side, loading / error / empty states, and the keyboard.
class ReviewView extends StatefulWidget {
  const ReviewView({super.key, required this.session});

  final ReviewSession session;

  @override
  State<ReviewView> createState() => _ReviewViewState();
}

class _ReviewViewState extends State<ReviewView> {
  final _screenFocus = FocusNode(debugLabel: 'review');
  final _filterFocus = FocusNode(debugLabel: 'filter');
  ForestController? _forest;
  ({int id, int request})? _revealThread;
  ReviewAnalysis? _forestOf;
  SubmitState _lastSubmit = const SubmitIdle();

  ReviewSession get _session => widget.session;

  @override
  void initState() {
    super.initState();
    _session.addListener(_onSession);
    _onSession();
  }

  @override
  void dispose() {
    _session.removeListener(_onSession);
    _forest?.dispose();
    _screenFocus.dispose();
    _filterFocus.dispose();
    super.dispose();
  }

  void _onSession() {
    final analysis = _session.analysis;
    if (analysis != null && !identical(analysis, _forestOf)) {
      _forestOf = analysis;
      final forest = _forest;
      if (forest == null) {
        _forest = ForestController(
          forest: analysis.forest,
          graph: analysis.graph,
        );
      } else {
        forest.setData(analysis.forest, analysis.graph);
      }
    }
    final submit = _session.submitState;
    if (!identical(submit, _lastSubmit)) {
      _lastSubmit = submit;
      WidgetsBinding.instance.addPostFrameCallback(
        (_) => _onSubmitState(submit),
      );
    }
    if (mounted) setState(() {});
  }

  Future<void> _onSubmitState(SubmitState state) async {
    if (!mounted) return;
    switch (state) {
      case SubmitSucceeded(:final review, :final commentCount):
        _session.acknowledgeSubmit();
        final url = review.url;
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(
            content: Text(
              'Review submitted'
              '${commentCount == 0 ? '' : ' with $commentCount comment${commentCount == 1 ? '' : 's'}'}'
              '${url == null ? ' (demo: nothing was sent).' : '.'}',
            ),
            action: url == null
                ? null
                : SnackBarAction(label: 'Open', onPressed: () => _openUrl(url)),
          ),
        );
      case SubmitFailed(:final error, :final partial):
        _session.acknowledgeSubmit();
        if (await showSubmitFailedDialog(context, error, partial: partial) ==
                true &&
            mounted) {
          await _signIn();
        }
      case SubmitIdle() || SubmitInProgress():
        break;
    }
  }

  Future<void> _signIn() {
    final services = AppScope.of(context);
    return showSignInDialog(
      context,
      auth: services.auth,
      openUrl: services.openUrl,
    );
  }

  void _openBlock(String id) {
    _session.select(id);
    _forest?.reveal(id);
  }

  Future<void> _openUrl(String url) async {
    final uri = Uri.tryParse(url);
    final ok = uri != null && await AppScope.of(context).openUrl(uri);
    if (!ok && mounted) _toast('Could not open $url');
  }

  Future<void> _copyLocation(String location) async {
    await Clipboard.setData(ClipboardData(text: location));
    _toast('Copied $location');
  }

  void _toast(String message) {
    if (!mounted) return;
    ScaffoldMessenger.of(context)
      ..hideCurrentSnackBar()
      ..showSnackBar(SnackBar(content: Text(message)));
  }

  Future<void> _finish() async {
    if (!_session.hasBackend) {
      await showDialog<void>(
        context: context,
        builder: (_) => ExportDialog(
          session: _session,
          pickSaveLocation: AppScope.of(context).pickSaveLocation,
        ),
      );
      return;
    }
    final services = AppScope.of(context);
    final me = services.auth.user?.login;
    final author = _session.analysis?.info.author;
    final result = await showSubmitReviewDialog(
      context,
      pendingCount: _session.postableDrafts.length,
      canApprove: _session.isEntire
          ? _session.analysis?.info.approvalRestriction == null
          : me == null || author == null || me != author,
      entire: _session.isEntire,
      account: _session.entireAccount,
      restriction: _session.analysis?.info.approvalRestriction,
      requestChangesRestriction:
          _session.analysis?.info.requestChangesRestriction,
      initialBody: _session.reviewBody,
    );
    if (result == null) return;
    await _session.submit(result.$1, result.$2);
  }

  void _toggleViewedAndAdvance() {
    final id = _session.selectedBlockId;
    if (id == null) return;
    final viewed = !_session.isViewed(id);
    _session.setViewed(id, viewed);
    if (viewed) _step(1);
  }

  void _step(int direction) {
    final forest = _forest;
    if (forest == null) return;
    final current = _session.selectedBlockId;
    final target = direction > 0
        ? forest.next(current)
        : forest.previous(current);
    if (target != null) _openBlock(target);
  }

  @override
  Widget build(BuildContext context) {
    final services = AppScope.of(context);
    return Scaffold(
      body: ReviewShortcuts(
        focusNode: _screenFocus,
        onNext: () => _step(1),
        onPrevious: () => _step(-1),
        onToggleViewed: _toggleViewedAndAdvance,
        onFocusFilter: () {
          if (_forest != null) _filterFocus.requestFocus();
        },
        onReload: () {
          if (_session.phase != LoadPhase.loading) _session.reload();
        },
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            ReviewTopBar(
              session: _session,
              themeMode: services.themeMode,
              onOpenUrl: _openUrl,
              onShowThreads: () async {
                final comment = await showDialog<ReviewComment>(
                  context: context,
                  builder: (_) =>
                      EntireThreads(session: _session, onTapLink: _openUrl),
                );
                if (!mounted || comment == null) return;
                final block = _session.blockFor(comment);
                if (block == null) return;
                setState(
                  () => _revealThread = (
                    id: comment.id,
                    request: (_revealThread?.request ?? 0) + 1,
                  ),
                );
                _openBlock(block);
              },
              onShowWarnings: () =>
                  showWarningsDialog(context, _session.warnings),
              onFinish: _finish,
            ),
            const Divider(),
            SizedBox(
              height: 2,
              child:
                  _session.isReloading ||
                      _session.submitState is SubmitInProgress
                  ? const LinearProgressIndicator(minHeight: 2)
                  : null,
            ),
            ReviewBanners(
              session: _session,
              onRetry: _session.reload,
              onSignIn: _signIn,
              onShowOrphaned: () => showOrphanedDraftsDialog(context, _session),
            ),
            Expanded(child: _body()),
          ],
        ),
      ),
    );
  }

  Widget _body() {
    final analysis = _session.analysis;
    if (analysis == null) {
      if (_session.loadError case final error?) {
        return MessageView(
          icon: Icons.error_outline,
          isError: true,
          title: 'Could not open ${_session.spec.label}',
          message: error.message,
          details: error.details,
          actions: [
            FilledButton(
              onPressed: _session.reload,
              child: const Text('Retry'),
            ),
            if (error.remedy == ErrorRemedy.signIn)
              OutlinedButton(onPressed: _signIn, child: const Text('Sign in')),
            OutlinedButton(
              onPressed: () => Navigator.of(context).maybePop(),
              child: const Text('Back'),
            ),
          ],
        );
      }
      return LoadingView(
        label: 'Analysing ${_session.spec.label}',
        progress:
            _session.progress ??
            const AnalysisProgress(AnalysisStage.fetchingChanges),
      );
    }
    if (analysis.files.isEmpty) {
      return MessageView(
        icon: Icons.check_circle_outline,
        title: 'Nothing to review',
        message:
            'There are no changes between ${analysis.info.baseLabel} and '
            '${analysis.info.headLabel}.',
        actions: [
          OutlinedButton(
            onPressed: () => Navigator.of(context).maybePop(),
            child: const Text('Back'),
          ),
        ],
      );
    }
    final selected = _session.selectedBlockId;
    return SplitView(
      left: ColoredBox(
        color: Theme.of(context).colorScheme.surfaceContainerLow,
        child: ForestView(
          controller: _forest!,
          selectedBlockId: selected,
          viewed: _session.viewedIds,
          draftCounts: _session.draftCounts,
          threadCounts: _session.threadCounts,
          filterFocusNode: _filterFocus,
          onSelect: _session.select,
          onViewedChanged: _session.setViewed,
        ),
      ),
      right: selected == null
          ? const SizedBox.shrink()
          : BlockPane(
              session: _session,
              blockId: selected,
              revealThread: _revealThread,
              onOpenBlock: _openBlock,
              onTapLocation: _copyLocation,
              onTapLink: _openUrl,
            ),
    );
  }
}
