/// Running the analysis of a target off the UI thread.
library;

import 'dart:async';
import 'dart:isolate';

import 'package:http/http.dart' as http;
import 'package:ygg_core/ygg_core.dart';
import 'package:ygg_treesitter/ygg_treesitter.dart';

import 'change_sources.dart';
import 'review_spec.dart';

/// One running analysis.
abstract interface class AnalysisJob {
  /// Completes with the analysis, or with the error that stopped it. Never
  /// completes after [cancel].
  Future<ReviewAnalysis> get result;

  /// Stops the job; no progress or result is reported afterwards.
  void cancel();
}

/// Fetches and analyses a target.
abstract interface class AnalysisLoader {
  /// Starts analysing [target], reporting progress to [onProgress].
  AnalysisJob start(
    ReviewTarget target,
    void Function(AnalysisProgress progress) onProgress,
  );
}

/// Runs fetch + analysis in a background isolate that builds its own change
/// source (with [sourceFactory]) and [TreeSitterAnalyzer]. Only the target
/// goes in; progress and the finished [ReviewAnalysis] (plain data) come
/// back.
final class IsolateAnalysisLoader implements AnalysisLoader {
  const IsolateAnalysisLoader({this.sourceFactory = createChangeSource});

  /// Must be a top-level or static function: it is sent to the isolate.
  final ChangeSourceFactory sourceFactory;

  @override
  AnalysisJob start(
    ReviewTarget target,
    void Function(AnalysisProgress progress) onProgress,
  ) => _IsolateJob(target, sourceFactory, onProgress);
}

/// Runs the analysis on the calling isolate. For tests with fake sources and
/// analyzers, and for anything that must not spawn isolates.
final class InProcessAnalysisLoader implements AnalysisLoader {
  InProcessAnalysisLoader({required this.sourceOf, required this.analyzerOf});

  final ChangeSource Function(ReviewTarget target) sourceOf;
  final SyntaxAnalyzer Function() analyzerOf;

  @override
  AnalysisJob start(
    ReviewTarget target,
    void Function(AnalysisProgress progress) onProgress,
  ) {
    final job = _CompleterJob();
    Future<ReviewAnalysis>(
      () => analyzeChangeSet(
        source: sourceOf(target),
        analyzer: analyzerOf(),
        onProgress: (p) {
          if (!job.cancelled) onProgress(p);
        },
      ),
    ).then(job.complete, onError: job.fail);
    return job;
  }
}

class _CompleterJob implements AnalysisJob {
  final _completer = Completer<ReviewAnalysis>();
  bool cancelled = false;

  @override
  Future<ReviewAnalysis> get result => _completer.future;

  void complete(ReviewAnalysis analysis) {
    if (!cancelled && !_completer.isCompleted) _completer.complete(analysis);
  }

  void fail(Object error, [StackTrace? stack]) {
    if (!cancelled && !_completer.isCompleted) {
      _completer.completeError(error, stack);
    }
  }

  @override
  void cancel() => cancelled = true;
}

/// The analysis stopped without a result (isolate crash or exit).
class AnalysisCrashedException implements Exception {
  const AnalysisCrashedException(this.details);

  /// The error message reported by the isolate, without its stack trace.
  final String details;

  @override
  String toString() => details.isEmpty
      ? 'The analysis stopped unexpectedly.'
      : 'The analysis stopped unexpectedly: $details';
}

final class _Request {
  const _Request(this.target, this.sourceFactory, this.reply);

  final ReviewTarget target;
  final ChangeSourceFactory sourceFactory;
  final SendPort reply;
}

final class _Done {
  const _Done(this.analysis);
  final ReviewAnalysis analysis;
}

final class _Failed {
  const _Failed(this.error);
  final Object error;
}

final class _Cancelled implements Exception {
  const _Cancelled();
}

class _IsolateJob extends _CompleterJob {
  _IsolateJob(
    ReviewTarget target,
    ChangeSourceFactory sourceFactory,
    this._onProgress,
  ) {
    _port.listen(_onMessage);
    Isolate.spawn(
      _main,
      _Request(target, sourceFactory, _port.sendPort),
      onError: _port.sendPort,
      onExit: _port.sendPort,
      debugName: 'analysis',
    ).then(
      (isolate) {
        if (cancelled) isolate.kill();
      },
      onError: (Object e, StackTrace s) {
        _port.close();
        fail(e, s);
      },
    );
  }

  final void Function(AnalysisProgress progress) _onProgress;
  final _port = ReceivePort();
  SendPort? _control;

  void _onMessage(Object? message) {
    switch (message) {
      case SendPort control:
        _control = control;
        if (cancelled) control.send(null);
      case AnalysisProgress progress:
        if (!cancelled) _onProgress(progress);
      case _Done(:final analysis):
        _port.close();
        complete(analysis);
      case _Failed(:final error):
        _port.close();
        fail(error);
      case [final Object? error, _]:
        // Uncaught error: [message, stack trace] as strings. Only the message
        // is kept.
        _port.close();
        fail(AnalysisCrashedException('$error'));
      default:
        // onExit without a result.
        _port.close();
        fail(const AnalysisCrashedException(''));
    }
  }

  @override
  void cancel() {
    if (cancelled) return;
    super.cancel();
    _control?.send(null);
    _port.close();
  }

  static Future<void> _main(_Request request) async {
    final control = ReceivePort();
    var cancelled = false;
    control.listen((_) {
      cancelled = true;
      control.close();
    });
    request.reply.send(control.sendPort);
    final client = http.Client();
    final analyzer = TreeSitterAnalyzer();
    void release() {
      control.close();
      analyzer.dispose();
      client.close();
    }

    try {
      final source = _CancellableSource(
        request.sourceFactory(request.target, client),
        () => cancelled,
      );
      final analysis = await analyzeChangeSet(
        source: source,
        analyzer: analyzer,
        onProgress: (p) {
          if (!cancelled) request.reply.send(p);
        },
      );
      release();
      if (cancelled) return;
      Isolate.exit(request.reply, _Done(analysis));
    } on _Cancelled {
      release();
    } on Object catch (e) {
      release();
      if (cancelled) return;
      try {
        request.reply.send(_Failed(e));
      } on ArgumentError {
        // The error holds something that cannot cross isolates.
        request.reply.send(_Failed(AnalysisCrashedException('$e')));
      }
    }
  }
}

/// Stops reading as soon as the job is cancelled, so a cancelled isolate
/// winds down without running git or HTTP requests for every file.
final class _CancellableSource implements ChangeSource {
  _CancellableSource(this._inner, this._cancelled);

  final ChangeSource _inner;
  final bool Function() _cancelled;

  void _check() {
    if (_cancelled()) throw const _Cancelled();
  }

  @override
  Future<ChangeSetInfo> info() async {
    _check();
    return _inner.info();
  }

  @override
  Future<List<FileChange>> files() async {
    _check();
    final files = await _inner.files();
    _check();
    return files;
  }

  @override
  Future<String?> read(String path, DiffSide side) async {
    _check();
    return _inner.read(path, side);
  }
}
