import 'package:kantin_cerdas/features/ai/data/models/ai_models.dart';

/// Hasil rekonsiliasi kuota global antar-percakapan.
class AiQuotaReconcileResult {
  const AiQuotaReconcileResult({
    required this.quota,
    this.needsStatusReconciliation = false,
  });

  final AiQuotaSnapshotDto? quota;
  final bool needsStatusReconciliation;
}

/// Rekonsiliasi kuota token harian global antar-percakapan.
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

  // Tanggal bisnis Jakarta yang sama: `usedTokens` terselesaikan tidak pernah turun.
  if (incoming.usedTokens < current.usedTokens) {
    return AiQuotaReconcileResult(
      quota: current,
      needsStatusReconciliation: !fromAuthoritativeStatus,
    );
  }
  if (incoming.usedTokens > current.usedTokens) {
    return AiQuotaReconcileResult(quota: incoming);
  }

  // Nilai `usedTokens` sama pada hari yang sama.
  if (fromAuthoritativeStatus) {
    return AiQuotaReconcileResult(quota: incoming);
  }
  if (incoming.remainingTokens <= current.remainingTokens) {
    return AiQuotaReconcileResult(quota: incoming);
  }

  // Respons non-status out-of-order dengan `remainingTokens` lebih besar pada `usedTokens` sama:
  // pertahankan snapshot konservatif dan picu rekonsiliasi status otoritatif.
  return AiQuotaReconcileResult(
    quota: current,
    needsStatusReconciliation: true,
  );
}
