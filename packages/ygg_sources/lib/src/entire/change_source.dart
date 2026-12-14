import 'dart:convert';

import 'package:http/http.dart' as http;
import 'package:ygg_core/diff.dart';
import 'package:ygg_core/model.dart';

import '../memo.dart';
import '../text_content.dart';
import 'cli.dart';

/// Read both native and GitHub-mirrored changes directly from Entire. Pin
/// all file reads and the patch to the same pair, even during a new push.
final class EntireChangeSource implements ChangeSource {
  EntireChangeSource(this.client, this.ref, {this.cli = const EntireCli()});

  final http.Client client;
  final EntireChangeRef ref;
  final EntireCli cli;
  late final _api = AsyncMemo(() => EntireApi.connect(client, ref, cli));
  late final _info = AsyncMemo(_load);

  @override
  Future<ChangeSetInfo> info() => _info();

  Future<ChangeSetInfo> _load() async {
    final api = await _api();
    final d = await api.detail();
    final base = string(d['base']);
    final branch = string(d['branch'] ?? d['original_branch']);
    // Merged changes retain the original comparison. In particular, never
    // substitute today's default branch for the base of a merged Change.
    var merge = d['merge_base_sha'];
    var head = d['head_sha'];
    if (merge == null || head == null) {
      if (d['status'] == 'merged' && (d['base_sha'] == null || head == null)) {
        throw const EntireException(
          'Entire has no saved revisions for this merged Change.',
        );
      }
      final mb = await api.requestJson(
        '${api.git}/merge-base',
        query: {
          'commitA': d['base_sha'] == null ? base : sha(d['base_sha']),
          'commitB': head == null ? branch : sha(head),
        },
      );
      final resolved = mb['resolvedSHAs'];
      if (resolved is! List ||
          resolved.length != 2 ||
          (head != null && resolved.last != head)) {
        throw const EntireException(
          'The Entire Change moved. Reload to review the latest revision.',
        );
      }
      merge ??= mb['mergeBaseSHA'];
      head ??= resolved.last;
    }
    final approval = d['actions']?['approve'];
    return ChangeSetInfo(
      title: string(d['title']),
      description: d['body_document']?['text_snapshot'] as String? ?? '',
      author: d['author']?['login'] as String?,
      baseSha: sha(merge),
      headSha: sha(head),
      baseLabel: base,
      headLabel: branch,
      url: ref.url,
      state: d['status'] as String?,
      isDraft: d['ready_for_review'] == false && d['status'] == 'open',
      approvalRestriction: approval?['state'] == 'unavailable'
          ? (approval?['reason'] as String? ?? 'approval unavailable')
                .replaceAll('_', ' ')
          : null,
    );
  }

  @override
  Future<List<FileChange>> files() async {
    final info = await _info();
    final api = await _api();
    final bytes = await api.read(
      '${api.git}/diff',
      query: {'base': info.baseSha, 'head': info.headSha},
    );
    final patch = utf8.decode(bytes!, allowMalformed: true);
    final files = parseGitDiff(patch);
    if (patch.trim().isNotEmpty && files.isEmpty) {
      throw const EntireException('Entire returned an unreadable patch.');
    }
    for (final file in files) {
      for (final h in file.hunks) {
        if (h.lines.where((l) => l.kind != DiffLineKind.added).length !=
                h.baseCount ||
            h.lines.where((l) => l.kind != DiffLineKind.removed).length !=
                h.headCount) {
          throw const EntireException('Entire returned an incomplete diff.');
        }
      }
    }
    return files;
  }

  @override
  Future<String?> read(String path, DiffSide side) async {
    final info = await _info();
    final api = await _api();
    final bytes = await api.read(
      '${api.git}/raw',
      query: {
        'ref': side == DiffSide.base ? info.baseSha : info.headSha,
        'path': path,
      },
      fileLimit: maxTextFileBytes,
    );
    return bytes == null ? null : decodeTextContent(bytes);
  }
}
