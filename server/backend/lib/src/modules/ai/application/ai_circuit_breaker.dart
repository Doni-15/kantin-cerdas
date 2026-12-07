/// Pembatas RPM proyek in-memory (`generateContent` dan `countTokens`) serta
/// circuit breaker kegagalan beruntun yang terpisah dari kuota token pengguna.
class AiCircuitBreaker {
  AiCircuitBreaker({
    required this.failureThreshold,
    required this.cooldown,
    required this.rpmLimit,
    this.countTokensRpmLimit = 120,
    DateTime Function()? clock,
  }) : _clock = clock ?? DateTime.now;

  final int failureThreshold;
  final Duration cooldown;
  final int rpmLimit;
  final int countTokensRpmLimit;
  final DateTime Function() _clock;

  int _consecutiveFailures = 0;
  DateTime? _openUntil;
  final List<DateTime> _recentGenerateRequests = [];
  final List<DateTime> _recentCountTokensRequests = [];

  bool get isCircuitOpen {
    final openUntil = _openUntil;
    if (openUntil == null) return false;
    if (_clock().isBefore(openUntil)) return true;
    _openUntil = null;
    _consecutiveFailures = 0;
    return false;
  }

  int get retryAfterSeconds {
    final openUntil = _openUntil;
    if (openUntil == null) return 10;
    final diff = openUntil.difference(_clock()).inSeconds;
    return diff > 0 ? diff : 1;
  }

  /// Mengambil slot kuota per menit untuk inferensi (`generateContent`).
  bool tryAcquireSlot() {
    if (isCircuitOpen) return false;
    return _tryAcquireWindow(_recentGenerateRequests, rpmLimit);
  }

  /// Mengambil slot kuota per menit untuk penghitungan token (`countTokens`).
  bool tryAcquireCountTokensSlot() {
    if (isCircuitOpen) return false;
    return _tryAcquireWindow(_recentCountTokensRequests, countTokensRpmLimit);
  }

  bool _tryAcquireWindow(List<DateTime> bucket, int limit) {
    final now = _clock();
    final cutoff = now.subtract(const Duration(minutes: 1));
    bucket.removeWhere((ts) => ts.isBefore(cutoff));
    if (bucket.length >= limit) {
      return false;
    }
    bucket.add(now);
    return true;
  }

  void recordSuccess() {
    _consecutiveFailures = 0;
    _openUntil = null;
  }

  void recordFailure({bool immediateOpen = false}) {
    if (immediateOpen) {
      _consecutiveFailures = failureThreshold;
      _openUntil = _clock().add(cooldown);
      return;
    }
    _consecutiveFailures += 1;
    if (_consecutiveFailures >= failureThreshold) {
      _openUntil = _clock().add(cooldown);
    }
  }
}
