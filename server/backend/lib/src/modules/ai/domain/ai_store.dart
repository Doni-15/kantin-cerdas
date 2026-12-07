import 'package:kantin_cerdas_backend/src/modules/ai/domain/ai_models.dart';
import 'package:kantin_cerdas_backend/src/modules/ai/domain/ai_tool_contracts.dart';

/// Hasil klaim idempotency atomik dan preflight kuota ringan.
class AiClaimOutcome {
  const AiClaimOutcome({
    required this.outcome,
    required this.quota,
    this.reason,
    this.claimToken,
    this.claimExpiresAt,
    this.conversationId,
    this.jakartaDate,
    this.history = const [],
    this.responseSnapshot,
  });

  /// Salah satu dari: `claimed`, `idempotent_replay`, `settled_snapshot_unavailable`,
  /// `idempotency_conflict`, `in_progress`, `provider_unavailable`,
  /// `policy_unconfigured`, `user_quota_exhausted`, `project_quota_exhausted`,
  /// `conversation_not_found`, `conversation_deleted`, `conversation_busy`.
  final String outcome;
  final String? reason;
  final String? claimToken;
  final String? claimExpiresAt;
  final String? conversationId;
  final String? jakartaDate;
  final List<AiConversationMessageRecord> history;
  final Map<String, Object?>? responseSnapshot;
  final AiTokenQuotaSnapshot quota;
}

class AiTokenReservationResult {
  const AiTokenReservationResult({
    required this.reserved,
    required this.reason,
    required this.quota,
    this.reservationId,
    this.jakartaDate,
    this.reservedUserTokens = 0,
    this.effectiveMaxOutputTokens = 0,
  });

  final bool reserved;
  final String reason;
  final String? reservationId;
  final String? jakartaDate;
  final int reservedUserTokens;
  final int effectiveMaxOutputTokens;
  final AiTokenQuotaSnapshot quota;
}

class AiProviderInvocationAuth {
  const AiProviderInvocationAuth({
    required this.authorized,
    this.reason,
    this.invocationId,
    this.conservativeReserveTokens = 0,
  });

  final bool authorized;
  final String? reason;
  final String? invocationId;
  final int conservativeReserveTokens;
}

class AiSettlementResult {
  const AiSettlementResult({
    required this.settled,
    required this.alreadySettled,
    this.reason,
    this.responseSnapshot,
    this.quota,
  });

  final bool settled;
  final bool alreadySettled;
  final String? reason;
  final Map<String, Object?>? responseSnapshot;
  final AiTokenQuotaSnapshot? quota;
}

class AiDeleteHistoryResult {
  const AiDeleteHistoryResult({
    required this.deleted,
    required this.conversationId,
    required this.deletedMessages,
    required this.scrubbedSnapshots,
  });

  final bool deleted;
  final String conversationId;
  final int deletedMessages;
  final int scrubbedSnapshots;
}

/// Gateway persistensi akuntansi kuota dan percakapan berhak istimewa (`service_role`).
/// Tidak pernah diinjeksikan ke [BowWowToolGateway] maupun [BowWowOrchestrator].
abstract class AiStore {
  Future<AiTokenQuotaSnapshot> getTokenQuotaStatus(
    String customerId, {
    int? dailyUserTokenLimitOverride,
    int? projectDailyTokenCapOverride,
    DateTime? now,
  });

  Future<AiClaimOutcome> lookupOrClaimChatTurn({
    required String customerId,
    required String idempotencyKey,
    required String requestHash,
    String? conversationId,
    required bool providerReady,
    int? dailyUserTokenLimitOverride,
    int? projectDailyTokenCapOverride,
    int? maxOutputTokensOverride,
    int? reservationTtlSecondsOverride,
    int historyLimit = 20,
    DateTime? now,
  });

  Future<AiTokenReservationResult> reserveTurnBudget({
    required String customerId,
    required String idempotencyKey,
    required String claimToken,
    required String configuredModel,
    required int userInputTokens,
    int? dailyUserTokenLimitOverride,
    int? projectDailyTokenCapOverride,
    int? maxOutputTokensOverride,
    int? reservationTtlSecondsOverride,
    DateTime? now,
  });

  Future<AiProviderInvocationAuth> beginProviderInvocation({
    required String customerId,
    required String reservationId,
    required String claimToken,
    required int iterationIndex,
    required String invocationKind, // 'generate_content' | 'count_tokens'
    required String configuredModel,
    required int conservativeTokens,
    int? projectDailyTokenCapOverride,
    DateTime? now,
  });

  Future<void> completeProviderInvocation({
    required String customerId,
    required String invocationId,
    required String executionState,
    String? actualModelVersion,
    int? measuredPromptTokens,
    int? measuredCachedTokens,
    int? measuredCandidatesTokens,
    int? measuredThoughtsTokens,
    int? measuredToolUsePromptTokens,
    int? measuredTotalTokens,
    int? latencyMs,
    String? errorCode,
    DateTime? now,
  });

  Future<AiSettlementResult> settleChatTurn({
    required String customerId,
    required String reservationId,
    required String claimToken,
    required String userMessage,
    required String assistantReply,
    required List<AiMenuRecommendation> recommendations,
    required int userOutputTokens,
    required int toolInvocationCount,
    required int orchestrationIterations,
    int? dailyUserTokenLimitOverride,
    int? projectDailyTokenCapOverride,
    DateTime? now,
  });

  Future<AiTokenQuotaSnapshot> releaseChatTurn({
    required String customerId,
    required String idempotencyKey,
    required String claimToken,
    String? reservationId,
    required String failureReason,
    int? dailyUserTokenLimitOverride,
    int? projectDailyTokenCapOverride,
    DateTime? now,
  });

  Future<AiConversationListPage> listConversations(
    String customerId, {
    String? search,
    int limit = 20,
    String? beforeUpdatedAt,
    String? beforeId,
    DateTime? now,
  });

  Future<AiConversationMessagesPage> getConversationMessages(
    String customerId,
    String conversationId, {
    int limit = 40,
    int? beforeTurnIndex,
    String? beforeRole,
    String? beforeId,
    DateTime? now,
  });

  Future<AiConversationSummary> renameConversation(
    String customerId,
    String conversationId, {
    required String title,
    DateTime? now,
  });

  Future<AiDeleteHistoryResult> deleteConversationHistory(
    String customerId,
    String conversationId, {
    DateTime? now,
  });
}

/// Gateway retrieval read-only yang terpisah ketat dan hanya memanggil RPC
/// `SECURITY DEFINER STABLE` milik `ai_reader` di atas schema `ai_context.*`.
/// Satu-satunya antarmuka store yang diberikan kepada `BowWowToolGateway`.
abstract class AiRetrievalStore {
  Future<Map<String, Object?>> queryMenuItems(AiMenuQueryInput input);
  Future<Map<String, Object?>> queryStalls(AiStallQueryInput input);
  Future<Map<String, Object?>> getMenuItemsByIds(List<String> menuIds);
  Future<Map<String, Object?>> aggregateCatalog(AiAggregateCatalogInput input);
}
