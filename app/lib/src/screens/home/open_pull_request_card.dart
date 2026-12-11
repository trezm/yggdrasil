import 'package:material_ui/material_ui.dart';

import '../../app/app_services.dart';
import '../../session/review_spec.dart';
import '../../widgets/common/folder_field.dart';
import '../../widgets/common/section_card.dart';
import 'open_validation.dart';

/// "Open pull request": one field for a URL or `owner/repo#123`, plus an
/// optional local clone for the fast path.
class OpenPullRequestCard extends StatefulWidget {
  const OpenPullRequestCard({super.key, required this.onOpen});

  final ValueChanged<ReviewSpec> onOpen;

  @override
  State<OpenPullRequestCard> createState() => _OpenPullRequestCardState();
}

class _OpenPullRequestCardState extends State<OpenPullRequestCard> {
  final _input = TextEditingController();
  final _clone = TextEditingController();
  String? _inputError;
  String? _cloneError;
  bool _checking = false;

  @override
  void dispose() {
    _input.dispose();
    _clone.dispose();
    super.dispose();
  }

  Future<void> _open() async {
    final services = AppScope.of(context);
    setState(() {
      _checking = true;
      _inputError = null;
      _cloneError = null;
    });
    final check = await checkPullRequestForm(
      input: _input.text,
      clonePath: _clone.text,
      detectRemote: services.detectRemote,
    );
    if (!mounted) return;
    setState(() {
      _checking = false;
      _inputError = check.inputError;
      _cloneError = check.cloneError;
    });
    if (check.spec case final spec?) widget.onOpen(spec);
  }

  @override
  Widget build(BuildContext context) {
    final services = AppScope.of(context);
    final theme = Theme.of(context);
    return SectionCard(
      title: 'Open pull request',
      icon: Icons.merge_type,
      child: ListenableBuilder(
        listenable: services.auth,
        builder: (context, _) {
          final signedIn = services.auth.isSignedIn;
          return Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              TextField(
                key: const ValueKey('pr-input'),
                controller: _input,
                onSubmitted: (_) => _open(),
                decoration: InputDecoration(
                  labelText: 'Pull request',
                  hintText:
                      'https://github.com/owner/repo/pull/123 or '
                      'owner/repo#123',
                  errorText: _inputError,
                  errorMaxLines: 3,
                ),
              ),
              const SizedBox(height: 10),
              FolderField(
                key: const ValueKey('pr-clone'),
                controller: _clone,
                onBrowse: services.pickDirectory,
                label: 'Local clone (optional, faster)',
                hint: 'Read files with git instead of the GitHub API',
                errorText: _cloneError,
              ),
              const SizedBox(height: 12),
              Row(
                children: [
                  if (!signedIn)
                    Expanded(
                      child: Text(
                        'Sign in to GitHub to open pull requests.',
                        style: theme.textTheme.bodySmall?.copyWith(
                          color: theme.colorScheme.onSurfaceVariant,
                        ),
                      ),
                    )
                  else
                    const Spacer(),
                  FilledButton(
                    onPressed: !signedIn || _checking ? null : _open,
                    child: Text(_checking ? 'Checking…' : 'Open'),
                  ),
                ],
              ),
            ],
          );
        },
      ),
    );
  }
}
