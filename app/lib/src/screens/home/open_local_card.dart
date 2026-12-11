import 'package:material_ui/material_ui.dart';
import 'package:ygg_sources/ygg_sources.dart';

import '../../app/app_services.dart';
import '../../session/review_spec.dart';
import '../../widgets/common/folder_field.dart';
import '../../widgets/common/section_card.dart';
import 'open_validation.dart';
import 'revision_field.dart';

/// "Open local repository": a folder, then base and head revisions
/// pre-filled from the repository (suggested base, current branch).
class OpenLocalCard extends StatefulWidget {
  const OpenLocalCard({super.key, required this.onOpen});

  final ValueChanged<ReviewSpec> onOpen;

  @override
  State<OpenLocalCard> createState() => _OpenLocalCardState();
}

class _OpenLocalCardState extends State<OpenLocalCard> {
  final _folder = TextEditingController();
  final _base = TextEditingController();
  final _head = TextEditingController();
  GitRepositoryInfo? _repo;
  String? _folderError, _baseError, _headError;
  bool _busy = false;

  /// Path of the latest inspection, so a slow answer for an older path is
  /// ignored.
  String? _inspecting;

  @override
  void dispose() {
    _folder.dispose();
    _base.dispose();
    _head.dispose();
    super.dispose();
  }

  Future<void> _inspect(String path) async {
    final trimmed = path.trim();
    _inspecting = trimmed;
    setState(() {
      _repo = null;
      _folderError = null;
    });
    if (trimmed.isEmpty) return;
    final info = await AppScope.of(context).inspectRepository(trimmed);
    if (!mounted || _inspecting != trimmed) return;
    setState(() {
      _repo = info;
      _folderError = info == null
          ? 'Not a git repository. Pick the folder of a clone.'
          : null;
      if (info != null) {
        _base.text = info.defaultBase ?? '';
        _head.text = info.currentBranch ?? 'HEAD';
        _baseError = info.defaultBase == null
            ? 'Could not guess the base branch; enter one.'
            : null;
        _headError = null;
      }
    });
  }

  Future<void> _open() async {
    final repo = _repo;
    if (repo == null) return;
    setState(() => _busy = true);
    final check = await checkLocalForm(
      repository: repo,
      base: _base.text,
      head: _head.text,
      revisionExists: AppScope.of(context).revisionExists,
    );
    if (!mounted) return;
    setState(() {
      _busy = false;
      _baseError = check.baseError;
      _headError = check.headError;
    });
    if (check.spec case final spec?) widget.onOpen(spec);
  }

  @override
  Widget build(BuildContext context) {
    final services = AppScope.of(context);
    final repo = _repo;
    return SectionCard(
      title: 'Open local repository',
      icon: Icons.folder_open_outlined,
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Focus(
            onFocusChange: (focused) {
              if (!focused && _folder.text.trim() != _inspecting) {
                _inspect(_folder.text);
              }
            },
            child: FolderField(
              key: const ValueKey('local-folder'),
              controller: _folder,
              onBrowse: services.pickDirectory,
              label: 'Repository folder',
              errorText: _folderError,
              onSubmitted: _inspect,
              onChanged: (path) {
                if (_repo != null || _folderError != null) {
                  setState(() {
                    _repo = null;
                    _folderError = null;
                  });
                }
                _inspecting = null;
              },
            ),
          ),
          if (repo != null) ...[
            const SizedBox(height: 10),
            Row(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Expanded(
                  child: RevisionField(
                    key: const ValueKey('local-base'),
                    controller: _base,
                    label: 'Base',
                    suggestions: repo.branches,
                    errorText: _baseError,
                  ),
                ),
                const Padding(
                  padding: EdgeInsets.fromLTRB(8, 10, 8, 0),
                  child: Icon(Icons.arrow_back, size: 16),
                ),
                Expanded(
                  child: RevisionField(
                    key: const ValueKey('local-head'),
                    controller: _head,
                    label: 'Head',
                    suggestions: repo.branches,
                    errorText: _headError,
                  ),
                ),
              ],
            ),
          ],
          const SizedBox(height: 12),
          Align(
            alignment: Alignment.centerRight,
            child: _folder.text.trim().isNotEmpty && repo == null
                ? OutlinedButton(
                    onPressed: () => _inspect(_folder.text),
                    child: const Text('Inspect'),
                  )
                : FilledButton(
                    onPressed: repo == null || _busy ? null : _open,
                    child: Text(_busy ? 'Checking…' : 'Review'),
                  ),
          ),
        ],
      ),
    );
  }
}
