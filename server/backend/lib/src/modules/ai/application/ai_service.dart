import 'package:kantin_cerdas_backend/src/core/crypto/sha256.dart';
import 'package:kantin_cerdas_backend/src/modules/ai/application/ai_circuit_breaker.dart';
import 'package:kantin_cerdas_backend/src/modules/ai/application/ai_observability.dart';
import 'package:kantin_cerdas_backend/src/modules/ai/application/bow_wow_orchestrator.dart';
import 'package:kantin_cerdas_backend/src/modules/ai/application/bow_wow_tool_gateway.dart';
import 'package:kantin_cerdas_backend/src/modules/ai/domain/ai_errors.dart';
import 'package:kantin_cerdas_backend/src/modules/ai/domain/ai_models.dart';
import 'package:kantin_cerdas_backend/src/modules/ai/domain/ai_provider.dart';
import 'package:kantin_cerdas_backend/src/modules/ai/domain/ai_provider_config.dart';
import 'package:kantin_cerdas_backend/src/modules/ai/domain/ai_store.dart';

/// Top-level Bow Wow application coordinator (Phase D & E).
///
/// Enforces:
/// - Idempotency-first lookup/claim before activation gates, conversation creation,
///   or external `countTokens` calls (REV-001).
/// - Lightweight quota preflight before any external call (FINAL-001).
/// - Exact user-visible token accounting via Gemini `:countTokens` separated from
///   durable invocation-level actual provider accounting (A1, REV-002, FINAL-001/002).
/// - Zero legacy regex/intent routing or rule-based fallback (A3).
class AiService {
  AiService({
    required AiStore store,
    required AiRetrievalStore retrievalStore,
    required AiProvider provider,
    required AiProviderConfig config,
    AiCircuitBreaker? circuitBreaker,
    AiObservabilityLogger? logger,
    DateTime Function()? clock,
  }) : this._(
         store,
         retrievalStore,
         provider,
         config,
         circuitBreaker ??
             AiCircuitBreaker(
               failureThreshold: config.circuitBreakerThreshold,
               cooldown: config.circuitBreakerCooldown,
               rpmLimit: config.projectRpmLimit,
               countTokensRpmLimit: config.countTokensRpmLimit,
               clock: clock,
             ),
         logger ?? AiObservabilityLogger(enabled: false),
         clock ?? DateTime.now,
       );

  AiService._(
    this._store,
    AiRetrievalStore retrievalStore,
    this._provider,
    this._config,
    this._circuitBreaker,
    this._logger,
    this._clock,
  ) : _orchestrator = BowWowOrchestrator(
        provider: _provider,
        retrievalStore: retrievalStore,
        toolGateway: BowWowToolGateway(
          retrievalStore: retrievalStore,
          logger: _logger,
          clock: _clock,
        ),
        config: _config,
        circuitBreaker: _circuitBreaker,
        logger: _logger,
        clock: _clock,
      );

  final AiStore _store;
  final AiProvider _provider;
  final AiProviderConfig _config;
  final AiCircuitBreaker _circuitBreaker;
  final AiObservabilityLogger _logger;
  final DateTime Function() _clock;
  final BowWowOrchestrator _orchestrator;

  Future<AiStatusSnapshot> getStatus(String customerId) async {
    final quota = await _store.getTokenQuotaStatus(
      customerId,
      dailyUserTokenLimitOverride: _config.dailyUserTokenLimitOverride,
      projectDailyTokenCapOverride: _config.projectDailyTokenCap,
      now: _clock(),
    );
    final activation = _provider.checkActivation();
    final breakerOpen = _circuitBreaker.isCircuitOpen;
    final ready = activation.isValid && !breakerOpen;
    return AiStatusSnapshot(
      providerEnabled: _config.enabled,
      providerReady: ready,
      reasonCode: breakerOpen ? 'circuit_open' : activation.reasonCode,
      reasonMessage: breakerOpen
          ? 'Bow Wow sedang dalam masa jeda perlindungan otomatis. Gunakan Pencarian Kantin.'
          : activation.message,
      quota: quota,
    );
  }

  Future<AiConversationListPage> listConversations(
    String customerId, {
    String? search,
    int limit = 20,
    String? beforeUpdatedAt,
    String? beforeId,
  }) => _store.listConversations(
    customerId,
    search: search,
    limit: limit,
    beforeUpdatedAt: beforeUpdatedAt,
    beforeId: beforeId,
    now: _clock(),
  );

  Future<AiConversationMessagesPage> getConversationMessages(
    String customerId,
    String conversationId, {
    int limit = 40,
    int? beforeTurnIndex,
    String? beforeRole,
    String? beforeId,
  }) => _store.getConversationMessages(
    customerId,
    conversationId,
    limit: limit,
    beforeTurnIndex: beforeTurnIndex,
    beforeRole: beforeRole,
    beforeId: beforeId,
    now: _clock(),
  );

  Future<AiConversationSummary> renameConversation(
    String customerId,
    String conversationId, {
    required String title,
  }) => _store.renameConversation(
    customerId,
    conversationId,
    title: title,
    now: _clock(),
  );

  Future<AiDeleteHistoryResult> deleteConversationHistory(
    String customerId,
    String conversationId,
  ) => _store.deleteConversationHistory(
    customerId,
    conversationId,
    now: _clock(),
  );

  /// Canonical SHA-256 request fingerprint for idempotency conflict detection (REV-001).
  static String computeRequestHash({
    required String? conversationId,
    required String trimmedMessage,
  }) {
    final convKey = (conversationId == null || conversationId.trim().isEmpty)
        ? 'NEW'
        : conversationId.trim().toLowerCase();
    return sha256Hex('v1\n$convKey\n$trimmedMessage');
  }

  Future<AiChatResult> chat(
    String customerId, {
    required String message,
    required String idempotencyKey,
    String? conversationId,
    String? requestId,
  }) async {
    final watch = Stopwatch()..start();
    final trimmedMessage = message.trim();
    final requestHash = computeRequestHash(
      conversationId: conversationId,
      trimmedMessage: trimmedMessage,
    );

    final activation = _provider.checkActivation();
    final breakerOpen = _circuitBreaker.isCircuitOpen;
    final providerReady = activation.isValid && !breakerOpen;

    // Step 4: Atomic idempotency lookup/claim + lightweight preflight BEFORE any external call (REV-001, FINAL-001).
    final claim = await _store.lookupOrClaimChatTurn(
      customerId: customerId,
      idempotencyKey: idempotencyKey,
      requestHash: requestHash,
      conversationId: conversationId,
      providerReady: providerReady,
      dailyUserTokenLimitOverride: _config.dailyUserTokenLimitOverride,
      projectDailyTokenCapOverride: _config.projectDailyTokenCap,
      maxOutputTokensOverride: _config.maxOutputTokensPerTurn,
      reservationTtlSecondsOverride: _config.reservationTtl.inSeconds,
      historyLimit: _config.maxHistoryMessages,
      now: _clock(),
    );

    switch (claim.outcome) {
      case 'idempotent_replay':
        final snap = claim.responseSnapshot;
        if (snap == null) {
          throw _settledSnapshotUnavailableFailure(claim);
        }
        _logger.recordEvent(
          'ai.chat.idempotent_replay',
          requestId: requestId,
          fields: {'duration_ms': watch.elapsedMilliseconds},
        );
        return AiChatResult.fromSnapshot(
          snap,
          quota: claim.quota,
          idempotentReplay: true,
        );

      case 'settled_snapshot_unavailable':
        throw _settledSnapshotUnavailableFailure(claim);

      case 'idempotency_conflict':
        throw const AiFailure(
          AiFailureCode.idempotencyConflict,
          'Idempotency-Key sudah digunakan untuk permintaan yang berbeda.',
          'idempotency_conflict',
          {'retryable': false},
        );

      case 'in_progress':
        throw const AiFailure(
          AiFailureCode.requestInProgress,
          'Permintaan yang sama sedang diproses. Tunggu sebentar sebelum mencoba lagi.',
          'request_in_progress',
          {'retryable': true},
        );

      case 'provider_unavailable':
        if (breakerOpen) {
          throw AiFailure(
            AiFailureCode.providerRateLimited,
            'Bow Wow sedang dalam jeda perlindungan sementara. Coba lagi sebentar lagi atau gunakan Pencarian Kantin.',
            'circuit_open',
            {
              'status': AiResponseStatus.aiUnavailable.wireValue,
              'failure_category': 'provider_rate_limited',
              'retryable': true,
              'quota': claim.quota.toJson(),
            },
            _circuitBreaker.retryAfterSeconds,
          );
        }
        throw AiFailure(
          AiFailureCode.aiUnavailable,
          activation.message,
          activation.reasonCode,
          {
            'status': AiResponseStatus.aiUnavailable.wireValue,
            'failure_category': 'permanent_configuration',
            'retryable': false,
            'quota': claim.quota.toJson(),
          },
        );

      case 'policy_unconfigured':
        throw AiFailure(
          AiFailureCode.aiUnavailable,
          'Kebijakan kuota token Bow Wow belum dikonfigurasi.',
          claim.reason ?? 'quota_policy_unconfigured',
          {
            'status': AiResponseStatus.aiUnavailable.wireValue,
            'failure_category': 'permanent_configuration',
            'retryable': false,
            'quota': claim.quota.toJson(),
          },
        );

      case 'user_quota_exhausted':
        throw AiFailure(
          AiFailureCode.quotaExhausted,
          'Kuota token harian Bow Wow kamu sudah habis. Kuota akan direset pada ${claim.quota.resetSchedule}.',
          'user_quota_exhausted',
          {
            'status': AiResponseStatus.quotaExhausted.wireValue,
            'failure_category': 'quota_exhausted',
            'retryable': false,
            'quota': claim.quota.toJson(),
          },
        );

      case 'project_quota_exhausted':
        throw AiFailure(
          AiFailureCode.aiUnavailable,
          'Kapasitas harian layanan Bow Wow sementara penuh. Gunakan fitur Pencarian Kantin.',
          'project_quota_exhausted',
          {
            'status': AiResponseStatus.aiUnavailable.wireValue,
            'failure_category': 'project_quota_exhausted',
            'retryable': false,
            'quota': claim.quota.toJson(),
          },
        );

      case 'conversation_not_found':
        throw const AiFailure(
          AiFailureCode.conversationNotFound,
          'Percakapan tidak ditemukan.',
          'conversation_not_found',
        );

      case 'conversation_deleted':
        throw const AiFailure(
          AiFailureCode.conversationDeleted,
          'Percakapan ini sudah dihapus. Mulai percakapan baru.',
          'conversation_deleted',
        );

      case 'conversation_busy':
        throw const AiFailure(
          AiFailureCode.conversationBusy,
          'Masih ada pesan lain yang sedang diproses pada percakapan ini. Tunggu sebentar.',
          'conversation_busy',
          {'retryable': true},
        );

      case 'claimed':
        break;

      default:
        throw const AiFailure(AiFailureCode.unavailable);
    }

    final claimToken = claim.claimToken!;
    final turnDeadline = _clock().add(_config.maxTurnDuration);
    String? reservationId;

    Future<AiTokenQuotaSnapshot> safeRelease(String reason) async {
      try {
        return await _store.releaseChatTurn(
          customerId: customerId,
          idempotencyKey: idempotencyKey,
          claimToken: claimToken,
          reservationId: reservationId,
          failureReason: reason,
          dailyUserTokenLimitOverride: _config.dailyUserTokenLimitOverride,
          projectDailyTokenCapOverride: _config.projectDailyTokenCap,
          now: _clock(),
        );
      } catch (_) {
        return claim.quota;
      }
    }

    // Block direct-API reopening/continuation of expired conversations whose
    // retained messages were already purged after 30 days (Section 5, MC-004).
    if (conversationId != null &&
        _config.maxHistoryMessages > 0 &&
        claim.history.isEmpty) {
      await safeRelease('conversation_expired');
      throw const AiFailure(
        AiFailureCode.conversationNotFound,
        'Percakapan ini sudah kedaluwarsa atau tidak tersedia. Mulai percakapan baru.',
        'conversation_expired',
      );
    }

    // Step 5: Exact user-visible input token counting via Gemini `:countTokens`.
    final int userInputTokens;
    try {
      userInputTokens = await _countUserTokensWithRetry(
        AiLlmContent.userText(trimmedMessage),
        turnDeadline: turnDeadline,
      );
    } on AiProviderException catch (error) {
      final quota = await safeRelease(
        error.diagnosticCode ?? 'input_count_tokens_failed',
      );
      _logFailure(
        requestId: requestId,
        durationMs: watch.elapsedMilliseconds,
        reason: error.diagnosticCode ?? error.kind.name,
      );
      throw _mapProviderErrorToFailure(error, quota);
    } catch (_) {
      final quota = await safeRelease('input_count_tokens_failed');
      throw AiFailure(
        AiFailureCode.temporaryFailure,
        'Gagal memverifikasi jumlah token pesan. Coba lagi.',
        'missing_token_metadata',
        {
          'status': AiResponseStatus.aiUnavailable.wireValue,
          'failure_category': 'temporary_provider_failure',
          'retryable': true,
          'quota': quota.toJson(),
        },
      );
    }

    if (userInputTokens <= 0) {
      final quota = await safeRelease('invalid_input_token_count');
      throw AiFailure(
        AiFailureCode.temporaryFailure,
        'Metadata token tidak valid dari provider. Coba lagi.',
        'missing_token_metadata',
        {
          'status': AiResponseStatus.aiUnavailable.wireValue,
          'failure_category': 'temporary_provider_failure',
          'retryable': true,
          'quota': quota.toJson(),
        },
      );
    }

    // Step 6: Atomic user token budget reservation (fenced by claim_token).
    final reservation = await _store.reserveTurnBudget(
      customerId: customerId,
      idempotencyKey: idempotencyKey,
      claimToken: claimToken,
      configuredModel: _provider.modelName,
      userInputTokens: userInputTokens,
      dailyUserTokenLimitOverride: _config.dailyUserTokenLimitOverride,
      projectDailyTokenCapOverride: _config.projectDailyTokenCap,
      maxOutputTokensOverride: _config.maxOutputTokensPerTurn,
      reservationTtlSecondsOverride: _config.reservationTtl.inSeconds,
      now: _clock(),
    );

    if (!reservation.reserved || reservation.reservationId == null) {
      if (reservation.reason == 'user_quota_exhausted') {
        throw AiFailure(
          AiFailureCode.quotaExhausted,
          'Sisa kuota token harian tidak mencukupi untuk pesan ini (${reservation.quota.remainingTokens} token tersisa). Reset ${reservation.quota.resetSchedule}.',
          'insufficient_quota',
          {
            'status': AiResponseStatus.quotaExhausted.wireValue,
            'failure_category': 'quota_exhausted',
            'retryable': false,
            'quota': reservation.quota.toJson(),
          },
        );
      }
      if (reservation.reason == 'conversation_deleted') {
        throw const AiFailure(
          AiFailureCode.conversationDeleted,
          'Percakapan ini sudah dihapus.',
          'conversation_deleted',
        );
      }
      throw AiFailure(
        AiFailureCode.aiUnavailable,
        'Layanan Bow Wow tidak dapat memproses permintaan saat ini.',
        reservation.reason,
        {
          'status': AiResponseStatus.aiUnavailable.wireValue,
          'failure_category': reservation.reason == 'project_quota_exhausted'
              ? 'project_quota_exhausted'
              : 'temporary_provider_failure',
          'retryable': reservation.reason == 'stale_claim_fenced',
          'quota': reservation.quota.toJson(),
        },
      );
    }

    reservationId = reservation.reservationId!;

    // Step 7: Bounded LLM-first agentic orchestration loop with durable invocation tracking.
    final BowWowOrchestrationOutcome outcome;
    try {
      outcome = await _orchestrator.run(
        userMessage: trimmedMessage,
        history: claim.history,
        effectiveMaxOutputTokens: reservation.effectiveMaxOutputTokens,
        turnDeadline: turnDeadline,
        requestId: requestId,
        onBeginInvocation: ({
          required int iterationIndex,
          required int conservativeTokens,
        }) => _store.beginProviderInvocation(
          customerId: customerId,
          reservationId: reservationId!,
          claimToken: claimToken,
          iterationIndex: iterationIndex,
          invocationKind: 'generate_content',
          configuredModel: _provider.modelName,
          conservativeTokens: conservativeTokens,
          projectDailyTokenCapOverride: _config.projectDailyTokenCap,
          now: _clock(),
        ),
        onCompleteInvocation: ({
          required String invocationId,
          required String executionState,
          String? actualModelVersion,
          AiProviderUsageMetadata? usage,
          int? latencyMs,
          String? errorCode,
        }) => _store.completeProviderInvocation(
          customerId: customerId,
          invocationId: invocationId,
          executionState: executionState,
          actualModelVersion: actualModelVersion,
          measuredPromptTokens: usage?.promptTokenCount,
          measuredCachedTokens: usage?.cachedContentTokenCount,
          measuredCandidatesTokens: usage?.candidatesTokenCount,
          measuredThoughtsTokens: usage?.thoughtsTokenCount,
          measuredToolUsePromptTokens: usage?.toolUsePromptTokenCount,
          measuredTotalTokens: usage?.effectiveTotalTokens,
          latencyMs: latencyMs,
          errorCode: errorCode,
          now: _clock(),
        ),
      );
    } on BowWowOrchestrationFailure catch (err) {
      final quota = await safeRelease(err.reasonCode);
      _logFailure(
        requestId: requestId,
        durationMs: watch.elapsedMilliseconds,
        reason: err.reasonCode,
      );
      if (err.isConversationDeleted) {
        throw const AiFailure(
          AiFailureCode.conversationDeleted,
          'Percakapan ini telah dihapus saat pesan diproses.',
          'conversation_deleted',
        );
      }
      throw AiFailure(
        err.isTimeout
            ? AiFailureCode.timeout
            : err.isRateLimited
            ? AiFailureCode.providerRateLimited
            : err.isProjectQuotaExhausted
            ? AiFailureCode.aiUnavailable
            : AiFailureCode.temporaryFailure,
        err.userMessage,
        err.reasonCode,
        {
          'status': AiResponseStatus.aiUnavailable.wireValue,
          'failure_category': err.isRateLimited
              ? 'provider_rate_limited'
              : err.isProjectQuotaExhausted
              ? 'project_quota_exhausted'
              : 'temporary_provider_failure',
          'retryable': err.retryable,
          'quota': quota.toJson(),
        },
        err.isRateLimited ? _circuitBreaker.retryAfterSeconds : null,
      );
    } catch (_) {
      final quota = await safeRelease('orchestration_unexpected_error');
      _logFailure(
        requestId: requestId,
        durationMs: watch.elapsedMilliseconds,
        reason: 'orchestration_unexpected_error',
      );
      throw AiFailure(
        AiFailureCode.temporaryFailure,
        'Layanan Bow Wow mengalami gangguan sementara. Silakan coba lagi.',
        'orchestration_unexpected_error',
        {
          'status': AiResponseStatus.aiUnavailable.wireValue,
          'failure_category': 'temporary_provider_failure',
          'retryable': true,
          'quota': quota.toJson(),
        },
      );
    }

    // Step 8: Exact user-visible output token counting via Gemini `:countTokens`
    // against ONLY the final stripped visible reply sent to Flutter (REV-007, FINAL-002).
    final int userOutputTokens;
    try {
      userOutputTokens = await _countUserTokensWithRetry(
        AiLlmContent.modelText(outcome.visibleReply),
        turnDeadline: turnDeadline.add(const Duration(seconds: 3)),
      );
    } catch (_) {
      final quota = await safeRelease('output_count_tokens_failed');
      _logFailure(
        requestId: requestId,
        durationMs: watch.elapsedMilliseconds,
        reason: 'output_count_tokens_failed',
      );
      throw AiFailure(
        AiFailureCode.temporaryFailure,
        'Gagal memverifikasi jumlah token respons secara akurat. Kuota kamu tidak dikurangi; silakan coba lagi.',
        'missing_token_metadata',
        {
          'status': AiResponseStatus.aiUnavailable.wireValue,
          'failure_category': 'temporary_provider_failure',
          'retryable': true,
          'quota': quota.toJson(),
        },
      );
    }

    // Step 9: Fenced atomic settlement (FINAL-002, FINAL-004).
    final settlement = await _store.settleChatTurn(
      customerId: customerId,
      reservationId: reservationId,
      claimToken: claimToken,
      userMessage: trimmedMessage,
      assistantReply: outcome.visibleReply,
      recommendations: outcome.verifiedRecommendations,
      userOutputTokens: userOutputTokens,
      toolInvocationCount: outcome.toolInvocations,
      orchestrationIterations: outcome.orchestrationIterations,
      dailyUserTokenLimitOverride: _config.dailyUserTokenLimitOverride,
      projectDailyTokenCapOverride: _config.projectDailyTokenCap,
      now: _clock(),
    );

    if (!settlement.settled || settlement.responseSnapshot == null) {
      final reason = settlement.reason ?? 'settlement_failed';
      _logFailure(
        requestId: requestId,
        durationMs: watch.elapsedMilliseconds,
        reason: reason,
      );
      if (reason == 'conversation_deleted') {
        throw const AiFailure(
          AiFailureCode.conversationDeleted,
          'Percakapan ini telah dihapus sebelum jawaban selesai disimpan.',
          'conversation_deleted',
        );
      }
      throw AiFailure(
        AiFailureCode.temporaryFailure,
        'Gagal menyelesaikan pencatatan kuota secara konsisten. Silakan coba lagi.',
        reason,
        {
          'status': AiResponseStatus.aiUnavailable.wireValue,
          'failure_category': 'temporary_provider_failure',
          'retryable': true,
          if (settlement.quota != null) 'quota': settlement.quota!.toJson(),
        },
      );
    }

    watch.stop();
    _logger.recordEvent(
      'ai.chat.completed',
      requestId: requestId,
      fields: {
        'duration_ms': watch.elapsedMilliseconds,
        'configured_model': _provider.modelName,
        if (outcome.actualModelVersion != null)
          'actual_model_version': outcome.actualModelVersion,
        'iterations': outcome.orchestrationIterations,
        'provider_invocations': outcome.providerInvocations,
        'tool_invocations': outcome.toolInvocations,
        'user_input_tokens': userInputTokens,
        'user_output_tokens': userOutputTokens,
        'provider_total_tokens': outcome.cumulativeProviderTokens,
        'verified_cards': outcome.verifiedRecommendations.length,
      },
    );

    return AiChatResult.fromSnapshot(
      settlement.responseSnapshot!,
      quota: settlement.quota ?? reservation.quota,
      idempotentReplay: settlement.alreadySettled,
    );
  }

  Future<int> _countUserTokensWithRetry(
    AiLlmContent content, {
    required DateTime turnDeadline,
  }) async {
    Object? lastError;
    for (var attempt = 0; attempt < 2; attempt++) {
      if (!_circuitBreaker.tryAcquireCountTokensSlot()) {
        throw const AiProviderException(
          AiProviderErrorKind.rateLimited,
          'Batas permintaan token counting tercapai sementara.',
          diagnosticCode: 'count_tokens_rpm_limited',
        );
      }
      final rem = turnDeadline.difference(_clock());
      if (rem <= const Duration(milliseconds: 300)) {
        throw const AiProviderException(
          AiProviderErrorKind.timeout,
          'Batas waktu permintaan habis saat menghitung token.',
          diagnosticCode: 'count_tokens_deadline',
        );
      }
      final timeout = rem < const Duration(seconds: 5)
          ? rem
          : const Duration(seconds: 5);
      try {
        return await _provider.countTokens(
          contents: [content],
          timeoutOverride: timeout,
        );
      } on AiProviderException catch (error) {
        lastError = error;
        final canRetry =
            attempt == 0 &&
            (error.kind == AiProviderErrorKind.serverError ||
                error.kind == AiProviderErrorKind.networkError);
        if (!canRetry) rethrow;
      }
    }
    throw lastError ??
        const AiProviderException(
          AiProviderErrorKind.missingTokenMetadata,
          'Gagal menghitung token.',
        );
  }

  AiFailure _settledSnapshotUnavailableFailure(AiClaimOutcome claim) {
    final reason = claim.reason ?? 'expired';
    return AiFailure(
      AiFailureCode.settledSnapshotUnavailable,
      reason == 'deleted_by_user'
          ? 'Permintaan ini sudah pernah diproses sebelumnya, tetapi riwayat percakapannya telah dihapus.'
          : 'Permintaan ini sudah pernah diproses sebelumnya, namun salinan respons replay telah kedaluwarsa.',
      'settled_snapshot_$reason',
      {
        'status': 'settled_snapshot_unavailable',
        'snapshot_purged_reason': reason,
        'retryable': false,
        'quota': claim.quota.toJson(),
      },
    );
  }

  AiFailure _mapProviderErrorToFailure(
    AiProviderException error,
    AiTokenQuotaSnapshot quota,
  ) {
    final isRate = error.kind == AiProviderErrorKind.rateLimited;
    final isTimeout = error.kind == AiProviderErrorKind.timeout;
    return AiFailure(
      isTimeout
          ? AiFailureCode.timeout
          : isRate
          ? AiFailureCode.providerRateLimited
          : AiFailureCode.temporaryFailure,
      isRate
          ? 'Layanan Bow Wow sedang sibuk sementara. Coba lagi sebentar lagi.'
          : 'Layanan Bow Wow mengalami gangguan sementara. Silakan coba lagi.',
      error.diagnosticCode ?? error.kind.name,
      {
        'status': AiResponseStatus.aiUnavailable.wireValue,
        'failure_category': isRate
            ? 'provider_rate_limited'
            : 'temporary_provider_failure',
        'retryable': error.isRetryable,
        'quota': quota.toJson(),
      },
      isRate ? _circuitBreaker.retryAfterSeconds : null,
    );
  }

  void _logFailure({
    required String? requestId,
    required int durationMs,
    required String reason,
  }) {
    _logger.recordEvent(
      'ai.chat.failed',
      requestId: requestId,
      level: 'warning',
      fields: {
        'duration_ms': durationMs,
        'configured_model': _provider.modelName,
        'reason': reason,
      },
    );
  }
}
