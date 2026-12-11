import 'package:ygg_core/model.dart';

/// A hand-built analysis with every kind of node and marker:
///
/// - `main` calls `parse` (resolved), `helper` (ambiguous) and the removed
///   `old` (resolved, base-side site); `parse` calls `main` back (a cycle);
/// - `run` calls `parse` (ambiguous), which is expanded under `main` already
///   (a repeat);
/// - the test `test_run` calls `run` (resolved), shown as a repeat under
///   TESTS & EXAMPLES;
/// - a container, a file-scope block and a whole-file block.
ReviewAnalysis sampleAnalysis({List<String> warnings = const []}) {
  const blocks = [
    ChangeBlock(
      id: 'src/a.rs#main',
      kind: BlockKind.callable,
      changeType: ChangeType.modified,
      path: 'src/a.rs',
      name: 'main',
      qualifiedName: 'main',
      symbolKind: SymbolKind.function,
      headSpan: LineSpan(1, 6),
      baseSpan: LineSpan(1, 5),
      additions: 2,
      deletions: 1,
      language: 'rust',
    ),
    ChangeBlock(
      id: 'src/a.rs#Parser::parse',
      kind: BlockKind.callable,
      changeType: ChangeType.added,
      path: 'src/a.rs',
      name: 'parse',
      qualifiedName: 'Parser::parse',
      symbolKind: SymbolKind.method,
      scope: ['Parser'],
      headSpan: LineSpan(8, 10),
      additions: 3,
      language: 'rust',
    ),
    ChangeBlock(
      id: 'src/a.rs#old',
      kind: BlockKind.callable,
      changeType: ChangeType.removed,
      path: 'src/a.rs',
      name: 'old',
      qualifiedName: 'old',
      symbolKind: SymbolKind.function,
      baseSpan: LineSpan(10, 13),
      deletions: 4,
      language: 'rust',
    ),
    ChangeBlock(
      id: 'src/a.rs#Config@Display',
      kind: BlockKind.container,
      changeType: ChangeType.modified,
      path: 'src/a.rs',
      name: 'Config',
      qualifiedName: 'Config',
      symbolKind: SymbolKind.impl,
      qualifier: 'Display',
      headSpan: LineSpan(12, 14),
      baseSpan: LineSpan(15, 16),
      additions: 1,
      language: 'rust',
    ),
    ChangeBlock(
      id: 'src/a.rs#',
      kind: BlockKind.fileScope,
      changeType: ChangeType.modified,
      path: 'src/a.rs',
      name: 'a.rs',
      qualifiedName: 'src/a.rs',
      additions: 1,
      language: 'rust',
    ),
    ChangeBlock(
      id: 'tools/b.py#helper',
      kind: BlockKind.callable,
      changeType: ChangeType.modified,
      path: 'tools/b.py',
      name: 'helper',
      qualifiedName: 'helper',
      symbolKind: SymbolKind.function,
      headSpan: LineSpan(3, 4),
      baseSpan: LineSpan(3, 4),
      additions: 1,
      deletions: 1,
      language: 'python',
    ),
    ChangeBlock(
      id: 'tools/b.py#run',
      kind: BlockKind.callable,
      changeType: ChangeType.added,
      path: 'tools/b.py',
      name: 'run',
      qualifiedName: 'run',
      symbolKind: SymbolKind.function,
      headSpan: LineSpan(6, 7),
      additions: 2,
      language: 'python',
    ),
    ChangeBlock(
      id: 'tests/test_b.py#test_run',
      kind: BlockKind.callable,
      changeType: ChangeType.added,
      path: 'tests/test_b.py',
      name: 'test_run',
      qualifiedName: 'test_run',
      symbolKind: SymbolKind.function,
      headSpan: LineSpan(1, 2),
      additions: 2,
      language: 'python',
      isTest: true,
    ),
    ChangeBlock(
      id: 'README.md',
      kind: BlockKind.file,
      changeType: ChangeType.modified,
      path: 'README.md',
      name: 'README.md',
      qualifiedName: 'README.md',
      additions: 2,
    ),
  ];
  const mainToParse = CallEdge(
    from: 'src/a.rs#main',
    to: 'src/a.rs#Parser::parse',
    sites: [CallSite(side: DiffSide.head, line: 2, column: 4, endColumn: 9)],
  );
  const mainToHelper = CallEdge(
    from: 'src/a.rs#main',
    to: 'tools/b.py#helper',
    sites: [CallSite(side: DiffSide.head, line: 3, column: 4, endColumn: 10)],
    confidence: EdgeConfidence.ambiguous,
  );
  const mainToOld = CallEdge(
    from: 'src/a.rs#main',
    to: 'src/a.rs#old',
    sites: [
      CallSite(side: DiffSide.head, line: 4, column: 4, endColumn: 7),
      CallSite(side: DiffSide.base, line: 4, column: 4, endColumn: 7),
    ],
  );
  const parseToMain = CallEdge(
    from: 'src/a.rs#Parser::parse',
    to: 'src/a.rs#main',
    sites: [CallSite(side: DiffSide.head, line: 9, column: 8, endColumn: 12)],
  );
  const runToParse = CallEdge(
    from: 'tools/b.py#run',
    to: 'src/a.rs#Parser::parse',
    sites: [CallSite(side: DiffSide.head, line: 7, column: 4, endColumn: 9)],
    confidence: EdgeConfidence.ambiguous,
  );
  const testToRun = CallEdge(
    from: 'tests/test_b.py#test_run',
    to: 'tools/b.py#run',
    sites: [CallSite(side: DiffSide.head, line: 2, column: 4, endColumn: 7)],
  );
  return ReviewAnalysis(
    info: const ChangeSetInfo(
      title: 'Add a parser',
      baseSha: '0123456789abcdef0123456789abcdef01234567',
      headSha: 'fedcba9876543210fedcba9876543210fedcba98',
      baseLabel: 'main',
      headLabel: 'feature',
    ),
    files: const [
      FileChange(
        path: 'src/a.rs',
        status: FileStatus.modified,
        additions: 7,
        deletions: 5,
      ),
      FileChange(
        path: 'tools/b.py',
        status: FileStatus.modified,
        additions: 3,
        deletions: 1,
      ),
      FileChange(
        path: 'tests/test_b.py',
        status: FileStatus.added,
        additions: 2,
      ),
      FileChange(path: 'README.md', status: FileStatus.modified, additions: 2),
    ],
    graph: ChangeGraph(
      blocks: {for (final b in blocks) b.id: b},
      edges: const [
        mainToParse,
        mainToHelper,
        mainToOld,
        parseToMain,
        runToParse,
        testToRun,
      ],
    ),
    forest: const ChangeForest(
      callTrees: [
        TreeNode(
          blockId: 'src/a.rs#main',
          children: [
            TreeNode(
              blockId: 'src/a.rs#Parser::parse',
              via: mainToParse,
              children: [
                TreeNode(
                  blockId: 'src/a.rs#main',
                  kind: TreeNodeKind.cycle,
                  via: parseToMain,
                ),
              ],
            ),
            TreeNode(blockId: 'tools/b.py#helper', via: mainToHelper),
            TreeNode(blockId: 'src/a.rs#old', via: mainToOld),
          ],
        ),
        TreeNode(
          blockId: 'tools/b.py#run',
          children: [
            TreeNode(
              blockId: 'src/a.rs#Parser::parse',
              kind: TreeNodeKind.repeat,
              via: runToParse,
            ),
          ],
        ),
      ],
      tests: [
        TreeNode(
          blockId: 'tests/test_b.py#test_run',
          children: [
            TreeNode(
              blockId: 'tools/b.py#run',
              kind: TreeNodeKind.repeat,
              via: testToRun,
            ),
          ],
        ),
      ],
      declarations: [TreeNode(blockId: 'src/a.rs#Config@Display')],
      others: [
        TreeNode(blockId: 'src/a.rs#'),
        TreeNode(blockId: 'README.md'),
      ],
    ),
    diffs: const {},
    warnings: warnings,
  );
}
