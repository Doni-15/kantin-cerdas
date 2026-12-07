import 'package:kantin_cerdas/features/ai/data/models/ai_models.dart';

/// Hasil rekonsiliasi kuota global antar-percakapan (MC-003).
class AiQuotaReconcileResult {
  const AiQuotaReconcileResult({
    required this.quota,
    this.needsStatusReconciliation = false,
  });

  final AiQuotaSnapshotDto? quota;
  final bool needsStatusReconciliation;
}

/// Rekonsiliasi kuota token harian global antar-percakapan (MC-003).
///
/// Invarian kuota Bow Wow:
/// - Pergantian hari WIB (`jakartaDate` lebih baru) selalu menggantikan hari lama.
/// - Pada `jakartaDate` yang sama, `usedTokens` bersifat monotonik tidak turun
///   (New Chat / Delete tidak pernah me-reset atau me-refund kuota).
/// - Respons lambat / out-of-order dengan `usedTokens` lebih kecil pada hari yang
///   sama tidak boleh menimpa angka kuota yang lebih baru.
/// - Jika `usedTokens` sama tetapi `remainingTokens` tampak naik dari respons chat
///   non-status (misalnya respons konkuren tiba tidak berurutan saat reservasi berubah),
///   pertahankan nilai konservatif dan jadwalkan sinkronisasi `GET /v1/ai/status`.
AiQuotaReconcileResult reconcileGlobalQuota({
  required AiQuotaSnapshotDto? current,
  required AiQuotaSnapshotDto? incoming,
  bool fromAuthoritativeStatus = false,
}) {
  if (incoming == null) {
    return AiQuotaReconcileResult(quota: current);
  }
  if (current == null) {
    return AiQuotaReconcileResult(quota: incoming);
  }

  final currentDay = current.jakartaDate.trim();
  final incomingDay = incoming.jakartaDate.trim();
  if (currentDay.isNotEmpty && incomingDay.isNotEmpty) {
    final dayCmp = incomingDay.compareTo(currentDay);
    if (dayCmp < 0) {
      return AiQuotaReconcileResult(quota: current);
    }
    if (dayCmp > 0) {
      return AiQuotaReconcileResult(quota: incoming);
    }
  }

  // Same Jakarta business date: settled usedTokens never decreases.
  if (incoming.usedTokens < current.usedTokens) {
    return AiQuotaReconcileResult(
      quota: current,
      needsStatusReconciliation: !fromAuthoritativeStatus,
    );
  }
  if (incoming.usedTokens > current.usedTokens) {
    return AiQuotaReconcileResult(quota: incoming);
  }

  // Equal usedTokens on the same day.
  if (fromAuthoritativeStatus) {
    return AiQuotaReconcileResult(quota: incoming);
  }
  if (incoming.remainingTokens <= current.remainingTokens) {
    return AiQuotaReconcileResult(quota: incoming);
  }

  // Out-of-order non-status response with higher remainingTokens on equal usedTokens:
  // keep conservative snapshot and trigger authoritative status reconciliation.
  return AiQuotaReconcileResult(
    quota: current,
    needsStatusReconciliation: true,
  );
}
