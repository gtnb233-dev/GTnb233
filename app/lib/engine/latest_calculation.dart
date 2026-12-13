import 'dart:async';

/// One in-flight job and one replaceable request per workspace. Running native
/// calls finish normally so their finally blocks can release native memory.
class LatestCalculation {
  static const debounce = Duration(milliseconds: 250);
  Timer? _timer;
  int _revision = 0;
  bool _disposed = false;
  bool _running = false;
  Future<void> Function()? _queued;

  void cancel() {
    _revision++;
    _timer?.cancel();
    _timer = null;
    _queued = null;
  }

  void submit<T>({
    required Future<T> Function() work,
    required void Function(T) accept,
    required void Function(Object, StackTrace) onError,
    bool delayed = false,
  }) {
    if (_disposed) return;
    // Invalidate before the debounce interval, including stale failures.
    cancel();
    final revision = _revision;
    void enqueue() {
      _timer = null;
      _queued = () async {
        final T value;
        try {
          value = await work();
        } catch (error, stack) {
          if (revision == _revision) onError(error, stack);
          return;
        }
        if (revision == _revision) accept(value);
      };
      if (!_running) unawaited(_drain());
    }

    if (delayed) {
      _timer = Timer(debounce, enqueue);
    } else {
      enqueue();
    }
  }

  Future<void> _drain() async {
    _running = true;
    try {
      while (_queued != null) {
        final next = _queued!;
        _queued = null;
        await next();
      }
    } finally {
      _running = false;
    }
  }

  void dispose() {
    _disposed = true;
    cancel();
  }
}
