import 'dart:async';

/// Caches the result of an asynchronous computation. A failed computation is
/// forgotten so that the next call retries it.
final class AsyncMemo<T> {
  AsyncMemo(this._compute);

  final Future<T> Function() _compute;
  Future<T>? _future;

  Future<T> call() {
    final cached = _future;
    if (cached != null) return cached;
    final future = _compute();
    _future = future;
    unawaited(
      future.then<void>(
        (_) {},
        onError: (Object _) {
          if (identical(_future, future)) _future = null;
        },
      ),
    );
    return future;
  }
}
