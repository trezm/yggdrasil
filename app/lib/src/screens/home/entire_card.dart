import 'package:material_ui/material_ui.dart';
import 'package:ygg_sources/ygg_sources.dart';

import '../../session/review_spec.dart';
import '../../widgets/common/section_card.dart';

class EntireCard extends StatefulWidget {
  const EntireCard({super.key, required this.access, required this.onOpen});
  final EntireAccess access;
  final ValueChanged<ReviewSpec> onOpen;
  @override
  State<EntireCard> createState() => _EntireCardState();
}

class _EntireCardState extends State<EntireCard> {
  EntireInbox? _inbox;
  String? _error;
  bool _loading = false;
  int _limit = 5;

  @override
  void initState() {
    super.initState();
    _load();
  }

  Future<void> _load() async {
    setState(() {
      _loading = true;
      _error = null;
      _inbox = null;
    });
    try {
      final inbox = await widget.access.inbox();
      if (mounted) setState(() => _inbox = inbox);
    } on Object catch (e) {
      if (mounted) {
        setState(
          () => _error = e is EntireException
              ? e.message
              : 'Could not load Entire Changes. Check your CLI version.',
        );
      }
    } finally {
      if (mounted) setState(() => _loading = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final inbox = _inbox;
    final theme = Theme.of(context);
    final muted = theme.textTheme.bodySmall?.copyWith(
      color: theme.colorScheme.onSurfaceVariant,
    );
    return SectionCard(
      title: 'Entire Changes',
      icon: Icons.account_tree_outlined,
      trailing: IconButton(
        tooltip: 'Refresh Entire Changes',
        icon: const Icon(Icons.refresh),
        onPressed: _loading ? null : _load,
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          if (_loading) const LinearProgressIndicator(minHeight: 2),
          if (_error case final error?) Text(error, style: muted),
          if (inbox != null) ...[
            Text('${inbox.account} via Entire CLI', style: muted),
            for (final warning in inbox.warnings)
              Text(
                warning,
                style: theme.textTheme.bodySmall?.copyWith(
                  color: theme.colorScheme.error,
                ),
              ),
            if (inbox.trails.isEmpty && inbox.warnings.isEmpty)
              const Padding(
                padding: EdgeInsets.only(top: 8),
                child: Text('No open Changes.'),
              ),
            for (final trail in inbox.trails.take(_limit)) ...[
              const Divider(height: 18),
              Text(
                '${trail.project} · Trail #${trail.number}',
                style: theme.textTheme.labelSmall?.copyWith(
                  color: theme.colorScheme.primary,
                ),
              ),
              Text(
                trail.title,
                maxLines: 2,
                overflow: TextOverflow.ellipsis,
                style: theme.textTheme.titleSmall,
              ),
              for (final c in trail.changes)
                _ChangeRow(
                  change: c,
                  onOpen: () => widget.onOpen(EntireSpec(c.ref)),
                ),
            ],
            if (inbox.trails.length > _limit)
              TextButton(
                onPressed: () => setState(() => _limit += 10),
                child: Text(
                  'Show more trails (${inbox.trails.length - _limit} remaining)',
                ),
              ),
          ],
        ],
      ),
    );
  }
}

class _ChangeRow extends StatelessWidget {
  const _ChangeRow({required this.change, required this.onOpen});
  final EntireChange change;
  final VoidCallback onOpen;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    return InkWell(
      onTap: onOpen,
      borderRadius: BorderRadius.circular(5),
      child: Padding(
        padding: const EdgeInsets.symmetric(vertical: 9),
        child: Row(
          children: [
            Icon(
              Icons.call_split,
              size: 16,
              color: theme.colorScheme.onSurfaceVariant,
            ),
            const SizedBox(width: 6),
            Expanded(
              child: Text(
                '${change.ref.label} · ${change.title}',
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                style: theme.textTheme.bodyMedium,
              ),
            ),
            if (change.status != 'open')
              Text(change.status, style: theme.textTheme.labelSmall),
            const Icon(Icons.chevron_right, size: 18),
          ],
        ),
      ),
    );
  }
}

/// A Trail can contain changes in more than one repository. Each has its
/// own code, review conversation and approval.
Future<EntireSpec?> chooseEntireChange(
  BuildContext context,
  EntireTrail trail,
) async {
  if (trail.changes.isEmpty) {
    throw const EntireException('This Trail has no linked Changes yet.');
  }
  if (trail.changes.length == 1) return EntireSpec(trail.changes.single.ref);
  return showDialog<EntireSpec>(
    context: context,
    builder: (context) => AlertDialog(
      title: Text('Trail #${trail.number} · ${trail.title}'),
      scrollable: true,
      content: SizedBox(
        width: 500,
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            for (final c in trail.changes)
              _ChangeRow(
                change: c,
                onOpen: () => Navigator.pop(context, EntireSpec(c.ref)),
              ),
          ],
        ),
      ),
      actions: [
        TextButton(
          onPressed: () => Navigator.pop(context),
          child: const Text('Cancel'),
        ),
      ],
    ),
  );
}
