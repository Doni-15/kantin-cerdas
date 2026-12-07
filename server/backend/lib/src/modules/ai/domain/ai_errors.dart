enum AiFailureCode {
  customerRoleRequired,
  customerInactive,
  invalidInput,
  idempotencyKeyRequired,
  clientUpgradeRequired,
  endpointRemoved,
  conversationNotFound,
  conversationDeleted,
  conversationBusy,
  idempotencyConflict,
  requestInProgress,
  settledSnapshotUnavailable,
  quotaExhausted,
  aiUnavailable,
  providerRateLimited,
  temporaryFailure,
  timeout,
  unsupportedMediaType,
  payloadTooLarge,
  unavailable,
}

class AiFailure implements Exception {
  const AiFailure(
    this.code, [
    this.message,
    this.reasonCode,
    this.details,
    this.retryAfterSeconds,
  ]);

  final AiFailureCode code;
  final String? message;
  final String? reasonCode;
  final Map<String, Object?>? details;
  final int? retryAfterSeconds;

  @override
  String toString() => 'AiFailure(${code.name}, $reasonCode, $message)';
}
