import 'package:material_ui/material_ui.dart';
import 'package:ygg_core/model.dart';

/// "Reading files 12 / 40" for [progress].
String describeProgress(AnalysisProgress? progress) {
  if (progress == null) return 'Starting…';
  final counts = progress.total > 0
      ? ' ${progress.completed} / ${progress.total}'
      : '';
  return switch (progress.stage) {
    AnalysisStage.fetchingChanges => 'Fetching the changes…',
    AnalysisStage.readingFiles => 'Reading files$counts',
    AnalysisStage.parsing => 'Parsing$counts',
    AnalysisStage.buildingGraph => 'Building the call graph…',
    AnalysisStage.done => 'Done',
  };
}

/// A centered spinner with what is happening and, when countable, a
/// progress bar.
class LoadingView extends StatelessWidget {
  const LoadingView({super.key, required this.label, this.progress});

  final String label;
  final AnalysisProgress? progress;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final p = progress;
    final fraction = p == null || p.total == 0 ? null : p.completed / p.total;
    return Center(
      child: SizedBox(
        width: 380,
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            const SizedBox.square(
              dimension: 28,
              child: CircularProgressIndicator(strokeWidth: 3),
            ),
            const SizedBox(height: 20),
            Text(label, style: theme.textTheme.titleMedium),
            if (p != null) ...[
              const SizedBox(height: 8),
              Text(
                describeProgress(p),
                key: const ValueKey('progress-text'),
                style: theme.textTheme.bodyMedium?.copyWith(
                  color: theme.colorScheme.onSurfaceVariant,
                  fontFeatures: const [FontFeature.tabularFigures()],
                ),
              ),
              const SizedBox(height: 12),
              ClipRRect(
                borderRadius: BorderRadius.circular(2),
                child: LinearProgressIndicator(value: fraction, minHeight: 4),
              ),
            ],
          ],
        ),
      ),
    );
  }
}

/// An icon, a title, an explanation, optional verbatim details and actions.
class MessageView extends StatelessWidget {
  const MessageView({
    super.key,
    required this.icon,
    required this.title,
    required this.message,
    this.details = const [],
    this.actions = const [],
    this.isError = false,
  });

  final IconData icon;
  final String title;
  final String message;
  final List<String> details;
  final List<Widget> actions;
  final bool isError;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final scheme = theme.colorScheme;
    return Center(
      child: SingleChildScrollView(
        padding: const EdgeInsets.all(24),
        child: ConstrainedBox(
          constraints: const BoxConstraints(maxWidth: 560),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              Icon(
                icon,
                size: 40,
                color: isError ? scheme.error : scheme.onSurfaceVariant,
              ),
              const SizedBox(height: 16),
              Text(
                title,
                style: theme.textTheme.titleLarge,
                textAlign: TextAlign.center,
              ),
              const SizedBox(height: 8),
              SelectableText(
                message,
                style: theme.textTheme.bodyMedium?.copyWith(
                  color: scheme.onSurfaceVariant,
                ),
                textAlign: TextAlign.center,
              ),
              if (details.isNotEmpty) ...[
                const SizedBox(height: 12),
                Container(
                  width: double.infinity,
                  padding: const EdgeInsets.all(10),
                  decoration: BoxDecoration(
                    color: scheme.surfaceContainer,
                    borderRadius: BorderRadius.circular(6),
                  ),
                  child: SelectableText(
                    details.join('\n'),
                    style: theme.textTheme.bodySmall,
                  ),
                ),
              ],
              if (actions.isNotEmpty) ...[
                const SizedBox(height: 20),
                Wrap(spacing: 8, runSpacing: 8, children: actions),
              ],
            ],
          ),
        ),
      ),
    );
  }
}
