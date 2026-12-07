import 'package:kantin_cerdas_backend/src/core/errors/api_exception.dart';
import 'package:kantin_cerdas_backend/src/modules/ai/domain/ai_errors.dart';

ApiException aiFailureException(AiFailure failure) {
  final (statusCode, code, defaultMessage) = switch (failure.code) {
    AiFailureCode.customerRoleRequired => (
      403,
      'CUSTOMER_ROLE_REQUIRED',
      'Fitur Bow Wow hanya tersedia untuk akun Customer atau Owner dalam mode Customer.',
    ),
    AiFailureCode.customerInactive => (
      403,
      'ACCOUNT_INACTIVE',
      'Akun Anda sedang dinonaktifkan.',
    ),
    AiFailureCode.invalidInput => (
      400,
      'INVALID_INPUT',
      'Permintaan Bow Wow tidak valid.',
    ),
    AiFailureCode.idempotencyKeyRequired => (
      400,
      'IDEMPOTENCY_KEY_REQUIRED',
      'Header Idempotency-Key wajib disertakan.',
    ),
    AiFailureCode.clientUpgradeRequired => (
      426,
      'CLIENT_UPGRADE_REQUIRED',
      'Versi aplikasi perlu diperbarui untuk menggunakan Bow Wow.',
    ),
    AiFailureCode.endpointRemoved => (
      410,
      'ENDPOINT_REMOVED',
      'Endpoint AI lama telah dihapus. Gunakan Pencarian Kantin atau Bow Wow.',
    ),
    AiFailureCode.conversationNotFound => (
      404,
      'CONVERSATION_NOT_FOUND',
      'Percakapan Bow Wow tidak ditemukan.',
    ),
    AiFailureCode.conversationDeleted => (
      409,
      'CONVERSATION_DELETED',
      'Percakapan ini telah dihapus. Mulai percakapan baru.',
    ),
    AiFailureCode.conversationBusy => (
      409,
      'CONVERSATION_BUSY',
      'Masih ada pesan lain yang sedang diproses pada percakapan ini. Tunggu sebentar.',
    ),
    AiFailureCode.idempotencyConflict => (
      409,
      'IDEMPOTENCY_CONFLICT',
      'Idempotency-Key sudah digunakan untuk permintaan yang berbeda.',
    ),
    AiFailureCode.requestInProgress => (
      409,
      'REQUEST_IN_PROGRESS',
      'Permintaan yang sama sedang diproses. Tunggu sebentar sebelum mencoba lagi.',
    ),
    AiFailureCode.settledSnapshotUnavailable => (
      409,
      'SETTLED_SNAPSHOT_UNAVAILABLE',
      'Respons tersimpan untuk permintaan ini sudah tidak tersedia. Gunakan Idempotency-Key baru jika ingin bertanya kembali.',
    ),
    AiFailureCode.quotaExhausted => (
      429,
      'AI_QUOTA_EXHAUSTED',
      'Kuota token harian Bow Wow kamu sudah habis. Kuota akan direset pukul 00:00 WIB.',
    ),
    AiFailureCode.aiUnavailable => (
      503,
      'AI_UNAVAILABLE',
      'Bow Wow sedang tidak tersedia saat ini. Gunakan Pencarian Kantin.',
    ),
    AiFailureCode.providerRateLimited => (
      503,
      'AI_PROVIDER_RATE_LIMITED',
      'Layanan Bow Wow sedang sibuk sementara. Coba lagi sebentar lagi.',
    ),
    AiFailureCode.temporaryFailure => (
      503,
      'AI_TEMPORARY_FAILURE',
      'Bow Wow mengalami gangguan sementara. Silakan coba lagi.',
    ),
    AiFailureCode.timeout => (
      504,
      'AI_TIMEOUT',
      'Permintaan ke Bow Wow melebihi batas waktu. Coba lagi atau gunakan Pencarian Kantin.',
    ),
    AiFailureCode.unsupportedMediaType => (
      415,
      'UNSUPPORTED_MEDIA_TYPE',
      'Content-Type harus application/json.',
    ),
    AiFailureCode.payloadTooLarge => (
      413,
      'PAYLOAD_TOO_LARGE',
      'Ukuran payload melebihi batas yang diizinkan.',
    ),
    AiFailureCode.unavailable => (
      503,
      'AI_SERVICE_UNAVAILABLE',
      'Layanan Bow Wow sedang tidak tersedia.',
    ),
  };

  final retryAfter = failure.retryAfterSeconds;
  final headers = retryAfter != null && retryAfter > 0
      ? <String, String>{'retry-after': '$retryAfter'}
      : const <String, String>{};

  return ApiException(
    statusCode: statusCode,
    code: code,
    message: failure.message ?? defaultMessage,
    reason: failure.reasonCode,
    details: failure.details,
    headers: headers,
  );
}
