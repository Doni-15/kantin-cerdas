/// Request-local accounting: failures consume attempts; quota RPCs do not.
final class AiCatalogRpcBudget {
  int _attempts = 0, _retrievalRows = 0, _verificationRows = 0;
  int get attempts => _attempts;
  int get retrievalRows => _retrievalRows;
  int get verificationRows => _verificationRows;
  Future<T> run<T>(
    Future<T> Function() call,
    int Function(T) rows, {
    bool verification = false,
  }) async {
    if (_attempts >= 5) throw StateError('Catalog request budget exhausted');
    _attempts++;
    final result = await call();
    if (verification) {
      _verificationRows += rows(result);
    } else {
      _retrievalRows += rows(result);
    }
    return result;
  }
}
