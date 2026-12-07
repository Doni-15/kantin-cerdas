import 'package:http/http.dart' as http;
import 'package:kantin_cerdas_backend/src/infrastructure/supabase/supabase_client_factory.dart';
import 'package:kantin_cerdas_backend/src/infrastructure/supabase/supabase_rpc_helper.dart';
import 'package:kantin_cerdas_backend/src/modules/ai/domain/ai_errors.dart';
import 'package:kantin_cerdas_backend/src/modules/ai/domain/ai_models.dart';
import 'package:kantin_cerdas_backend/src/modules/ai/domain/ai_store.dart';
import 'package:kantin_cerdas_backend/src/modules/ai/domain/ai_tool_contracts.dart';
import 'package:supabase/supabase.dart';

/// Adapter persistensi akuntansi kuota dan percakapan berhak istimewa (`service_role`).
/// Dipisahkan secara fisik dari [SupabaseAiRetrievalStore] agar eksekusi tool
/// tidak pernah mengakses tabel akuntansi, kuota, maupun percakapan.
class SupabaseAiStore implements AiStore {
  const SupabaseAiStore(this._factory, {this._httpClient});

  final SupabaseClientFactory _factory;
  final http.Client? _httpClient;

  @override
  Future<AiTokenQuotaSnapshot> getTokenQuotaStatus(
    String customerId, {
    int? dailyUserTokenLimitOverride,
    int? projectDailyTokenCapOverride,
    DateTime? now,
  }) async {
    final map = await _rpcObject('kc_ai_get_token_quota_status', {
      'p_customer_id': customerId,
      'p_daily_user_token_limit_override': dailyUserTokenLimitOverride,
      'p_project_daily_token_cap_override': projectDailyTokenCapOverride,
      'p_now': now?.toUtc().toIso8601String(),
    });
    return AiTokenQuotaSnapshot.fromJson(map);
  }

  @override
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
  }) async {
    final map = await _rpcObject('kc_ai_lookup_or_claim_chat_turn', {
      'p_customer_id': customerId,
      'p_idempotency_key': idempotencyKey,
      'p_request_hash': requestHash,
      'p_conversation_id': conversationId,
      'p_provider_ready': providerReady,
      'p_daily_user_token_limit_override': dailyUserTokenLimitOverride,
      'p_project_daily_token_cap_override': projectDailyTokenCapOverride,
      'p_max_output_tokens_override': maxOutputTokensOverride,
      'p_reservation_ttl_seconds_override': reservationTtlSecondsOverride,
      'p_history_limit': historyLimit,
      'p_now': now?.toUtc().toIso8601String(),
    });
    final rawQuota = map['quota'];
    final quota = AiTokenQuotaSnapshot.fromJson(
      rawQuota is Map ? Map<String, Object?>.from(rawQuota) : const {},
    );
    final rawHistory = map['history'];
    final history = rawHistory is List
        ? [
            for (final entry in rawHistory)
              if (entry is Map)
                AiConversationMessageRecord.fromJson(
                  Map<String, Object?>.from(entry),
                ),
          ]
        : const <AiConversationMessageRecord>[];
    final rawSnap = map['response_snapshot'];
    return AiClaimOutcome(
      outcome: map['outcome'] as String? ?? 'unknown',
      reason: map['reason'] as String?,
      claimToken: map['claim_token'] as String?,
      claimExpiresAt: map['claim_expires_at']?.toString(),
      conversationId: map['conversation_id'] as String?,
      jakartaDate: map['jakarta_date'] as String?,
      history: history,
      responseSnapshot: rawSnap is Map ? Map<String, Object?>.from(rawSnap) : null,
      quota: quota,
    );
  }

  @override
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
  }) async {
    final map = await _rpcObject('kc_ai_reserve_turn_budget', {
      'p_customer_id': customerId,
      'p_idempotency_key': idempotencyKey,
      'p_claim_token': claimToken,
      'p_configured_model': configuredModel,
      'p_user_input_tokens': userInputTokens,
      'p_daily_user_token_limit_override': dailyUserTokenLimitOverride,
      'p_project_daily_token_cap_override': projectDailyTokenCapOverride,
      'p_max_output_tokens_override': maxOutputTokensOverride,
      'p_reservation_ttl_seconds_override': reservationTtlSecondsOverride,
      'p_now': now?.toUtc().toIso8601String(),
    });
    final rawQuota = map['quota'];
    return AiTokenReservationResult(
      reserved: map['reserved'] == true,
      reason: map['reason'] as String? ?? 'unknown',
      reservationId: map['reservation_id'] as String?,
      jakartaDate: map['jakarta_date'] as String?,
      reservedUserTokens: (map['reserved_user_tokens'] as num?)?.toInt() ?? 0,
      effectiveMaxOutputTokens:
          (map['effective_max_output_tokens'] as num?)?.toInt() ?? 0,
      quota: AiTokenQuotaSnapshot.fromJson(
        rawQuota is Map ? Map<String, Object?>.from(rawQuota) : const {},
      ),
    );
  }

  @override
  Future<AiProviderInvocationAuth> beginProviderInvocation({
    required String customerId,
    required String reservationId,
    required String claimToken,
    required int iterationIndex,
    required String invocationKind,
    required String configuredModel,
    required int conservativeTokens,
    int? projectDailyTokenCapOverride,
    DateTime? now,
  }) async {
    final map = await _rpcObject('kc_ai_begin_provider_invocation', {
      'p_customer_id': customerId,
      'p_reservation_id': reservationId,
      'p_claim_token': claimToken,
      'p_iteration_index': iterationIndex,
      'p_invocation_kind': invocationKind,
      'p_configured_model': configuredModel,
      'p_conservative_tokens': conservativeTokens,
      'p_project_daily_token_cap_override': projectDailyTokenCapOverride,
      'p_now': now?.toUtc().toIso8601String(),
    });
    return AiProviderInvocationAuth(
      authorized: map['authorized'] == true,
      reason: map['reason'] as String?,
      invocationId: map['invocation_id'] as String?,
      conservativeReserveTokens:
          (map['conservative_reserve_tokens'] as num?)?.toInt() ?? 0,
    );
  }

  @override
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
  }) async {
    await _rpcObject('kc_ai_complete_provider_invocation', {
      'p_customer_id': customerId,
      'p_invocation_id': invocationId,
      'p_execution_state': executionState,
      'p_actual_model_version': actualModelVersion,
      'p_measured_prompt_tokens': measuredPromptTokens,
      'p_measured_cached_tokens': measuredCachedTokens,
      'p_measured_candidates_tokens': measuredCandidatesTokens,
      'p_measured_thoughts_tokens': measuredThoughtsTokens,
      'p_measured_tool_use_prompt_tokens': measuredToolUsePromptTokens,
      'p_measured_total_tokens': measuredTotalTokens,
      'p_latency_ms': latencyMs,
      'p_error_code': errorCode,
      'p_now': now?.toUtc().toIso8601String(),
    });
  }

  @override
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
  }) async {
    final map = await _rpcObject('kc_ai_settle_chat_turn', {
      'p_customer_id': customerId,
      'p_reservation_id': reservationId,
      'p_claim_token': claimToken,
      'p_user_message': userMessage,
      'p_assistant_reply': assistantReply,
      'p_recommendations': [for (final item in recommendations) item.toJson()],
      'p_user_output_tokens': userOutputTokens,
      'p_tool_invocation_count': toolInvocationCount,
      'p_orchestration_iterations': orchestrationIterations,
      'p_daily_user_token_limit_override': dailyUserTokenLimitOverride,
      'p_project_daily_token_cap_override': projectDailyTokenCapOverride,
      'p_now': now?.toUtc().toIso8601String(),
    });
    final rawQuota = map['quota'];
    final rawSnap = map['response_snapshot'];
    return AiSettlementResult(
      settled: map['settled'] == true,
      alreadySettled: map['already_settled'] == true,
      reason: map['reason'] as String?,
      responseSnapshot: rawSnap is Map ? Map<String, Object?>.from(rawSnap) : null,
      quota: rawQuota is Map
          ? AiTokenQuotaSnapshot.fromJson(Map<String, Object?>.from(rawQuota))
          : null,
    );
  }

  @override
  Future<AiTokenQuotaSnapshot> releaseChatTurn({
    required String customerId,
    required String idempotencyKey,
    required String claimToken,
    String? reservationId,
    required String failureReason,
    int? dailyUserTokenLimitOverride,
    int? projectDailyTokenCapOverride,
    DateTime? now,
  }) async {
    final map = await _rpcObject('kc_ai_release_chat_turn', {
      'p_customer_id': customerId,
      'p_idempotency_key': idempotencyKey,
      'p_claim_token': claimToken,
      'p_reservation_id': reservationId,
      'p_failure_reason': failureReason,
      'p_daily_user_token_limit_override': dailyUserTokenLimitOverride,
      'p_project_daily_token_cap_override': projectDailyTokenCapOverride,
      'p_now': now?.toUtc().toIso8601String(),
    });
    final rawQuota = map['quota'];
    return AiTokenQuotaSnapshot.fromJson(
      rawQuota is Map ? Map<String, Object?>.from(rawQuota) : const {},
    );
  }

  @override
  Future<AiConversationListPage> listConversations(
    String customerId, {
    String? search,
    int limit = 20,
    String? beforeUpdatedAt,
    String? beforeId,
    DateTime? now,
  }) async {
    final map = await _rpcObject('kc_ai_list_conversations_page', {
      'p_customer_id': customerId,
      'p_search': search,
      'p_limit': limit,
      'p_before_updated_at': beforeUpdatedAt,
      'p_before_id': beforeId,
      'p_now': now?.toUtc().toIso8601String(),
    });
    final raw = map['conversations'];
    final items = raw is List
        ? [
            for (final entry in raw)
              if (entry is Map)
                AiConversationSummary.fromJson(
                  Map<String, Object?>.from(entry),
                ),
          ]
        : const <AiConversationSummary>[];
    return AiConversationListPage(
      conversations: items,
      hasMore: map['has_more'] == true,
      totalCount: (map['total_count'] as num?)?.toInt() ?? items.length,
      nextCursor: AiConversationCursor.tryFromJson(map['next_cursor']),
    );
  }

  @override
  Future<AiConversationMessagesPage> getConversationMessages(
    String customerId,
    String conversationId, {
    int limit = 40,
    int? beforeTurnIndex,
    String? beforeRole,
    String? beforeId,
    DateTime? now,
  }) async {
    final map = await _rpcObject('kc_ai_get_conversation_messages_page', {
      'p_customer_id': customerId,
      'p_conversation_id': conversationId,
      'p_limit': limit,
      'p_before_turn_index': beforeTurnIndex,
      'p_before_role': beforeRole,
      'p_before_id': beforeId,
      'p_now': now?.toUtc().toIso8601String(),
    });
    final rawConv = map['conversation'];
    final rawMsgs = map['messages'];
    return AiConversationMessagesPage(
      conversation: AiConversationSummary.fromJson(
        rawConv is Map ? Map<String, Object?>.from(rawConv) : const {},
      ),
      messages: rawMsgs is List
          ? [
              for (final entry in rawMsgs)
                if (entry is Map)
                  AiConversationMessageRecord.fromJson(
                    Map<String, Object?>.from(entry),
                  ),
            ]
          : const [],
      hasMore: map['has_more'] == true,
      nextCursor: AiMessageCursor.tryFromJson(map['next_cursor']),
    );
  }

  @override
  Future<AiConversationSummary> renameConversation(
    String customerId,
    String conversationId, {
    required String title,
    DateTime? now,
  }) async {
    final map = await _rpcObject('kc_ai_rename_conversation', {
      'p_customer_id': customerId,
      'p_conversation_id': conversationId,
      'p_title': title,
      'p_now': now?.toUtc().toIso8601String(),
    });
    final rawConv = map['conversation'];
    if (rawConv is! Map) {
      throw const AiFailure(AiFailureCode.unavailable);
    }
    return AiConversationSummary.fromJson(Map<String, Object?>.from(rawConv));
  }

  @override
  Future<AiDeleteHistoryResult> deleteConversationHistory(
    String customerId,
    String conversationId, {
    DateTime? now,
  }) async {
    final map = await _rpcObject('kc_ai_delete_conversation_history', {
      'p_customer_id': customerId,
      'p_conversation_id': conversationId,
      'p_now': now?.toUtc().toIso8601String(),
    });
    return AiDeleteHistoryResult(
      deleted: map['deleted'] == true,
      conversationId: map['conversation_id'] as String? ?? conversationId,
      deletedMessages: (map['deleted_messages'] as num?)?.toInt() ?? 0,
      scrubbedSnapshots: (map['scrubbed_snapshots'] as num?)?.toInt() ?? 0,
    );
  }

  Future<Map<String, Object?>> _rpcObject(
    String fn,
    Map<String, Object?> params,
  ) => runSupabaseRpc(
    factory: _factory,
    httpClient: _httpClient,
    fn: fn,
    params: params,
    decode: (result) => decodeRpcObject(
      result,
      () => const AiFailure(AiFailureCode.unavailable),
    ),
    onPostgrestError: _mapPostgrestException,
    onUnavailable: () => const AiFailure(AiFailureCode.unavailable),
  );
}

/// Adapter retrieval read-only yang terpisah ketat dan hanya memanggil 4 RPC
/// `SECURITY DEFINER STABLE` milik `ai_reader` di atas schema `ai_context.*`.
class SupabaseAiRetrievalStore implements AiRetrievalStore {
  const SupabaseAiRetrievalStore(this._factory, {this._httpClient});

  final SupabaseClientFactory _factory;
  final http.Client? _httpClient;

  @override
  Future<Map<String, Object?>> queryMenuItems(AiMenuQueryInput input) =>
      _rpcObject('kc_ai_tool_query_menu_items', {
        'p_search_text': input.searchText,
        'p_search_mode': input.searchMode,
        'p_exclude_terms': input.excludeTerms.isEmpty ? null : input.excludeTerms,
        'p_stall_id': input.stallId,
        'p_stall_name': input.stallName,
        'p_exclude_stall_ids':
            input.excludeStallIds.isEmpty ? null : input.excludeStallIds,
        'p_exclude_stall_names':
            input.excludeStallNames.isEmpty ? null : input.excludeStallNames,
        'p_category': input.category,
        'p_exclude_categories':
            input.excludeCategories.isEmpty ? null : input.excludeCategories,
        'p_campus': input.campus,
        'p_block': input.block,
        'p_min_price': input.minPrice,
        'p_max_price': input.maxPrice,
        'p_max_wait_minutes': input.maxWaitMinutes,
        'p_availability': input.availability,
        'p_sort_by': input.sortBy,
        'p_limit': input.limit,
        'p_offset': input.offset,
      });

  @override
  Future<Map<String, Object?>> queryStalls(AiStallQueryInput input) =>
      _rpcObject('kc_ai_tool_query_stalls', {
        'p_search_text': input.searchText,
        'p_campus': input.campus,
        'p_block': input.block,
        'p_is_open': input.isOpen,
        'p_accepting_orders_only': input.acceptingOrdersOnly,
        'p_include_schedules': input.includeSchedules,
        'p_include_categories': input.includeCategories,
        'p_sort_by': input.sortBy,
        'p_limit': input.limit,
        'p_offset': input.offset,
      });

  @override
  Future<Map<String, Object?>> getMenuItemsByIds(List<String> menuIds) =>
      _rpcObject('kc_ai_tool_get_menu_items_by_ids', {'p_menu_ids': menuIds});

  @override
  Future<Map<String, Object?>> aggregateCatalog(
    AiAggregateCatalogInput input,
  ) => _rpcObject('kc_ai_tool_aggregate_catalog', {
    'p_entity': input.entity,
    'p_group_by': input.groupBy,
    'p_availability': input.availability,
    'p_stall_id': input.stallId,
    'p_stall_name': input.stallName,
    'p_category': input.category,
    'p_campus': input.campus,
    'p_block': input.block,
    'p_min_price': input.minPrice,
    'p_max_price': input.maxPrice,
    'p_search_text': input.searchText,
    'p_exclude_terms': input.excludeTerms.isEmpty ? null : input.excludeTerms,
    'p_is_open': input.isOpen,
    'p_limit': input.limit,
  });

  Future<Map<String, Object?>> _rpcObject(
    String fn,
    Map<String, Object?> params,
  ) => runSupabaseRpc(
    factory: _factory,
    httpClient: _httpClient,
    fn: fn,
    params: params,
    decode: (result) => decodeRpcObject(
      result,
      () => const AiFailure(AiFailureCode.unavailable),
    ),
    onPostgrestError: _mapPostgrestException,
    onUnavailable: () => const AiFailure(AiFailureCode.unavailable),
  );
}

AiFailure _mapPostgrestException(PostgrestException error) {
  const mapping = {
    'KC_AI_CUSTOMER_REQUIRED': AiFailureCode.customerRoleRequired,
    'KC_CUSTOMER_INACTIVE': AiFailureCode.customerInactive,
    'KC_AI_INVALID_INPUT': AiFailureCode.invalidInput,
    'KC_AI_CONVERSATION_NOT_FOUND': AiFailureCode.conversationNotFound,
    'KC_AI_CONVERSATION_DELETED': AiFailureCode.conversationDeleted,
  };
  final code = matchPostgrestErrorToken(error, mapping);
  return code == null
      ? const AiFailure(AiFailureCode.unavailable)
      : AiFailure(code);
}
