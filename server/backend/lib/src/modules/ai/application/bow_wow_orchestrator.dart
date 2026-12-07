import 'dart:async';
import 'dart:convert';

import 'package:kantin_cerdas_backend/src/modules/ai/application/ai_circuit_breaker.dart';
import 'package:kantin_cerdas_backend/src/modules/ai/application/ai_observability.dart';
import 'package:kantin_cerdas_backend/src/modules/ai/application/bow_wow_system_prompt.dart';
import 'package:kantin_cerdas_backend/src/modules/ai/application/bow_wow_tool_definitions.dart';
import 'package:kantin_cerdas_backend/src/modules/ai/application/bow_wow_tool_gateway.dart';
import 'package:kantin_cerdas_backend/src/modules/ai/domain/ai_models.dart';
import 'package:kantin_cerdas_backend/src/modules/ai/domain/ai_provider.dart';
import 'package:kantin_cerdas_backend/src/modules/ai/domain/ai_provider_config.dart';
import 'package:kantin_cerdas_backend/src/modules/ai/domain/ai_store.dart';
import 'package:kantin_cerdas_backend/src/modules/ai/domain/ai_tool_contracts.dart';

final _menuCardsBlockRe = RegExp(
  r'<menu_cards>([\s\S]*?)</menu_cards>',
  caseSensitive: false,
);
final _unclosedMenuCardsRe = RegExp(
  r'<menu_cards\b[^>]*>[\s\S]*$',
  caseSensitive: false,
);
final _danglingMenuCardsRe = RegExp(
  r'</?menu_cards\b[^>]*>?',
  caseSensitive: false,
);
final _uuidRe = RegExp(
  r'^[0-9a-fA-F]{8}-[0-9a-fA-F]{4}-[0-9a-fA-F]{4}-[0-9a-fA-F]{4}-[0-9a-fA-F]{12}$',
);

/// Callback invoked right before dispatching each `generateContent` HTTP call
/// to atomically register and authorize conservative provider budget (FINAL-001).
typedef BeginInvocationCallback =
    Future<AiProviderInvocationAuth> Function({
      required int iterationIndex,
      required int conservativeTokens,
    });

/// Callback invoked right after each `generateContent` attempt finishes or fails
/// to durably reconcile measured usage or conservative liability (FINAL-001).
typedef CompleteInvocationCallback =
    Future<void> Function({
      required String invocationId,
      required String executionState,
      String? actualModelVersion,
      AiProviderUsageMetadata? usage,
      int? latencyMs,
      String? errorCode,
    });

class BowWowOrchestrationOutcome {
  const BowWowOrchestrationOutcome({
    required this.visibleReply,
    required this.verifiedRecommendations,
    required this.orchestrationIterations,
    required this.providerInvocations,
    required this.toolInvocations,
    required this.cumulativeProviderTokens,
    this.actualModelVersion,
    this.toolTrace = const [],
  });

  final String visibleReply;
  final List<AiMenuRecommendation> verifiedRecommendations;
  final int orchestrationIterations;
  final int providerInvocations;
  final int toolInvocations;
  final int cumulativeProviderTokens;
  final String? actualModelVersion;

  /// Sanitized execution trace (tool names & timings only; zero raw prompts/secrets).
  final List<Map<String, Object?>> toolTrace;
}

class BowWowOrchestrationFailure implements Exception {
  const BowWowOrchestrationFailure({
    required this.reasonCode,
    required this.userMessage,
    required this.retryable,
    this.isTimeout = false,
    this.isRateLimited = false,
    this.isProjectQuotaExhausted = false,
    this.isConversationDeleted = false,
    this.isStaleClaim = false,
  });

  final String reasonCode;
  final String userMessage;
  final bool retryable;
  final bool isTimeout;
  final bool isRateLimited;
  final bool isProjectQuotaExhausted;
  final bool isConversationDeleted;
  final bool isStaleClaim;
}

/// Bounded LLM-first agentic orchestration loop for Bow Wow (Sections 12, REV-002/004/007/009, FINAL-001/002).
class BowWowOrchestrator {
  BowWowOrchestrator({
    required AiProvider provider,
    required AiRetrievalStore retrievalStore,
    required BowWowToolGateway toolGateway,
    required AiProviderConfig config,
    required AiCircuitBreaker circuitBreaker,
    AiObservabilityLogger? logger,
    DateTime Function()? clock,
  }) : this._(
         provider,
         retrievalStore,
         toolGateway,
         config,
         circuitBreaker,
         logger ?? AiObservabilityLogger(enabled: false),
         clock ?? DateTime.now,
       );

  BowWowOrchestrator._(
    this._provider,
    this._retrieval,
    this._toolGateway,
    this._config,
    this._circuitBreaker,
    this._logger,
    this._clock,
  );

  final AiProvider _provider;
  final AiRetrievalStore _retrieval;
  final BowWowToolGateway _toolGateway;
  final AiProviderConfig _config;
  final AiCircuitBreaker _circuitBreaker;
  final AiObservabilityLogger _logger;
  final DateTime Function() _clock;

  /// Precomputed conservative token baseline for static system prompt + 6 tool declarations.
  late final int _staticPromptOverheadTokens = _conservativeTextTokens(
    bowWowSystemPrompt +
        jsonEncode([for (final t in bowWowToolDeclarations) t.toGeminiJson()]),
  );

  Future<BowWowOrchestrationOutcome> run({
    required String userMessage,
    required List<AiConversationMessageRecord> history,
    required int effectiveMaxOutputTokens,
    required DateTime turnDeadline,
    required BeginInvocationCallback onBeginInvocation,
    required CompleteInvocationCallback onCompleteInvocation,
    String? requestId,
  }) async {
    final contents = _buildTokenBudgetedContents(history, userMessage);
    final seenToolSignatures = <String>{};
    final toolTrace = <Map<String, Object?>>[];

    var iterations = 0;
    var providerInvocations = 0;
    var toolCallsExecuted = 0;
    var cumulativeProviderTokens = 0;
    String? latestModelVersion;

    while (iterations < _config.maxOrchestrationIterations) {
      final remaining = turnDeadline.difference(_clock());
      if (remaining <= const Duration(milliseconds: 500)) {
        throw const BowWowOrchestrationFailure(
          reasonCode: 'turn_deadline_exceeded',
          userMessage:
              'Permintaan membutuhkan waktu terlalu lama. Silakan coba lagi.',
          retryable: true,
          isTimeout: true,
        );
      }

      iterations++;

      // Enforce full-payload input context ceiling (FINAL-002, REV-004).
      var estimatedInputTokens = _estimateFullPayloadTokens(contents);
      if (estimatedInputTokens > _config.maxInputContextTokens) {
        _trimOldestHistoryPairs(contents);
        estimatedInputTokens = _estimateFullPayloadTokens(contents);
      }
      if (estimatedInputTokens > _config.maxInputContextTokens) {
        throw const BowWowOrchestrationFailure(
          reasonCode: 'context_window_exceeded',
          userMessage:
              'Konteks percakapan terlalu panjang untuk diproses. Mulai percakapan baru atau ringkas pertanyaanmu.',
          retryable: false,
        );
      }

      // Per-invocation conservative provider reserve includes input + maxOutput + thinking reserve.
      final conservativeStepTokens =
          estimatedInputTokens +
          effectiveMaxOutputTokens +
          _config.maxThinkingReserveTokens;

      if (cumulativeProviderTokens + conservativeStepTokens >
          _config.maxProviderTokensPerTurn) {
        throw const BowWowOrchestrationFailure(
          reasonCode: 'turn_provider_budget_exceeded',
          userMessage:
              'Pertanyaan membutuhkan terlalu banyak langkah pemrosesan. Coba ajukan pertanyaan yang lebih spesifik.',
          retryable: false,
        );
      }

      if (!_circuitBreaker.tryAcquireSlot()) {
        throw BowWowOrchestrationFailure(
          reasonCode: _circuitBreaker.isCircuitOpen
              ? 'circuit_open'
              : 'project_rpm_limited',
          userMessage:
              'Layanan Bow Wow sedang sibuk sementara. Coba lagi sebentar lagi.',
          retryable: true,
          isRateLimited: true,
        );
      }

      // FINAL-001: Durable pre-dispatch registration & atomic project cap authorization!
      final auth = await onBeginInvocation(
        iterationIndex: iterations,
        conservativeTokens: conservativeStepTokens,
      );
      if (!auth.authorized || auth.invocationId == null) {
        final reason = auth.reason ?? 'invocation_unauthorized';
        throw BowWowOrchestrationFailure(
          reasonCode: reason,
          userMessage: reason == 'project_quota_exhausted'
              ? 'Batas kapasitas harian layanan Bow Wow sedang penuh. Gunakan fitur Pencarian Kantin.'
              : 'Permintaan tidak dapat dilanjutkan.',
          retryable: false,
          isProjectQuotaExhausted: reason == 'project_quota_exhausted',
          isConversationDeleted: reason == 'conversation_deleted',
          isStaleClaim: reason == 'stale_claim_fenced',
        );
      }

      final invocationId = auth.invocationId!;
      final callTimeout = remaining < _config.requestTimeout
          ? remaining
          : _config.requestTimeout;

      providerInvocations++;
      final callWatch = Stopwatch()..start();
      AiLlmTurnResponse turnResponse;
      try {
        turnResponse = await _provider.generateTurn(
          AiLlmTurnRequest(
            systemInstruction: bowWowSystemPrompt,
            contents: List<AiLlmContent>.unmodifiable(contents),
            tools: bowWowToolDeclarations,
            maxOutputTokens: effectiveMaxOutputTokens,
            timeoutOverride: callTimeout,
          ),
        );
      } on AiProviderException catch (error) {
        callWatch.stop();
        final state = _mapExceptionToExecutionState(error);
        await onCompleteInvocation(
          invocationId: invocationId,
          executionState: state,
          usage: error.usageMetadata,
          latencyMs: callWatch.elapsedMilliseconds,
          errorCode: error.diagnosticCode ?? error.kind.name,
        );
        if (error.kind == AiProviderErrorKind.rateLimited) {
          _circuitBreaker.recordFailure(immediateOpen: true);
          throw const BowWowOrchestrationFailure(
            reasonCode: 'provider_rate_limited',
            userMessage:
                'Layanan Bow Wow sedang mencapai batas permintaan sementara. Coba lagi sebentar lagi.',
            retryable: true,
            isRateLimited: true,
          );
        }
        if (error.kind == AiProviderErrorKind.serverError ||
            error.kind == AiProviderErrorKind.timeout ||
            error.kind == AiProviderErrorKind.networkError) {
          _circuitBreaker.recordFailure();
        }
        throw BowWowOrchestrationFailure(
          reasonCode: error.diagnosticCode ?? error.kind.name,
          userMessage: error.kind == AiProviderErrorKind.safetyBlocked
              ? 'Maaf, permintaan tersebut tidak dapat diproses oleh layanan AI.'
              : 'Layanan Bow Wow mengalami gangguan sementara. Silakan coba lagi.',
          retryable: error.isRetryable,
          isTimeout: error.kind == AiProviderErrorKind.timeout,
        );
      } catch (_) {
        callWatch.stop();
        _circuitBreaker.recordFailure();
        await onCompleteInvocation(
          invocationId: invocationId,
          executionState: 'unknown_outcome',
          latencyMs: callWatch.elapsedMilliseconds,
          errorCode: 'unexpected_provider_error',
        );
        throw const BowWowOrchestrationFailure(
          reasonCode: 'provider_unexpected_error',
          userMessage:
              'Layanan Bow Wow mengalami gangguan sementara. Silakan coba lagi.',
          retryable: true,
        );
      }

      callWatch.stop();
      _circuitBreaker.recordSuccess();
      if (turnResponse.actualModelVersion != null &&
          turnResponse.actualModelVersion!.isNotEmpty) {
        latestModelVersion = turnResponse.actualModelVersion;
      }

      final usage = turnResponse.usageMetadata;
      final execState = usage.isComplete
          ? 'completed_measured'
          : usage.isPartial
          ? 'completed_partial'
          : 'unknown_outcome';

      await onCompleteInvocation(
        invocationId: invocationId,
        executionState: execState,
        actualModelVersion: turnResponse.actualModelVersion,
        usage: usage,
        latencyMs: callWatch.elapsedMilliseconds,
      );

      cumulativeProviderTokens +=
          usage.effectiveTotalTokens ?? conservativeStepTokens;

      // Preserve exact raw model content (including opaque thoughtSignature & functionCall) (REV-009 #5-#6).
      contents.add(turnResponse.rawModelContent);

      if (!turnResponse.hasToolCalls) {
        final extracted = extractAndStripMenuCards(turnResponse.visibleText);
        if (extracted.visibleReply.isEmpty) {
          throw const BowWowOrchestrationFailure(
            reasonCode: 'empty_final_reply',
            userMessage:
                'Bow Wow belum berhasil menyusun jawaban. Silakan coba lagi.',
            retryable: true,
          );
        }

        final verifiedCards = await _verifyMenuCards(
          extracted.candidateIds,
          requestId: requestId,
        );

        return BowWowOrchestrationOutcome(
          visibleReply: extracted.visibleReply,
          verifiedRecommendations: verifiedCards,
          orchestrationIterations: iterations,
          providerInvocations: providerInvocations,
          toolInvocations: toolCallsExecuted,
          cumulativeProviderTokens: cumulativeProviderTokens,
          actualModelVersion: latestModelVersion,
          toolTrace: toolTrace,
        );
      }

      // Execute requested tool calls (parallel when multiple independent calls returned in one step).
      final batch = turnResponse.toolCalls;
      if (toolCallsExecuted + batch.length > _config.maxToolCallsPerTurn) {
        throw const BowWowOrchestrationFailure(
          reasonCode: 'max_tool_calls_exceeded',
          userMessage:
              'Permintaan membutuhkan terlalu banyak langkah pencarian data. Coba sederhanakan pertanyaanmu.',
          retryable: false,
        );
      }
      toolCallsExecuted += batch.length;

      final results = await Future.wait<AiToolExecutionResult>([
        for (final call in batch)
          _toolGateway.execute(
            call,
            requestId: requestId,
            seenCallSignatures: seenToolSignatures,
          ),
      ]);

      for (final res in results) {
        toolTrace.add({
          'tool': res.name,
          'ok': !res.isError,
          if (res.errorCode != null) 'error_code': res.errorCode,
          'duration_ms': res.durationMs,
        });
      }

      contents.add(AiLlmContent.functionResponses(results));
    }

    throw const BowWowOrchestrationFailure(
      reasonCode: 'max_iterations_exceeded',
      userMessage:
          'Permintaan melebihi batas langkah pemrosesan. Coba ajukan pertanyaan yang lebih ringkas.',
      retryable: false,
    );
  }

  /// Builds chronological history respecting BOTH `maxHistoryMessages` and
  /// `maxHistoryContextTokens` while preserving valid `(user, model)` turn pairs (REV-004).
  List<AiLlmContent> _buildTokenBudgetedContents(
    List<AiConversationMessageRecord> history,
    String newUserMessage,
  ) {
    final bounded = history.length > _config.maxHistoryMessages
        ? history.sublist(history.length - _config.maxHistoryMessages)
        : history;

    // Group into complete (user, assistant) pairs from newest to oldest.
    final pairs = <List<AiLlmContent>>[];
    var i = bounded.length - 1;
    var usedHistoryTokens = 0;

    while (i >= 1) {
      final second = bounded[i];
      final first = bounded[i - 1];
      if (first.role == 'user' && second.role == 'assistant') {
        final assistantText = _formatAssistantHistoryText(second);
        final pairTokens =
            _conservativeTextTokens(first.content) +
            _conservativeTextTokens(assistantText);
        if (usedHistoryTokens + pairTokens > _config.maxHistoryContextTokens) {
          break;
        }
        usedHistoryTokens += pairTokens;
        pairs.add([
          AiLlmContent.userText(first.content),
          AiLlmContent.modelText(assistantText),
        ]);
        i -= 2;
      } else {
        i -= 1;
      }
    }

    final contents = <AiLlmContent>[];
    for (final pair in pairs.reversed) {
      contents.addAll(pair);
    }
    contents.add(AiLlmContent.userText(newUserMessage));
    return contents;
  }

  /// Includes compact verified menu IDs referenced in prior assistant messages
  /// so follow-up turns ("Bandingkan dua menu tadi") can re-verify live prices
  /// cleanly via `get_menu_items_by_ids` without trusting stale prose prices.
  String _formatAssistantHistoryText(AiConversationMessageRecord record) {
    if (record.recommendations.isEmpty) return record.content;
    final refs = record.recommendations
        .take(10)
        .map((r) => '${r.name} (id:${r.id})')
        .join(', ');
    return '${record.content}\n[Referenced catalog items: $refs]';
  }

  void _trimOldestHistoryPairs(List<AiLlmContent> contents) {
    // Keep at least the active user turn and any in-turn tool loop contents.
    while (contents.length > 3 &&
        contents[0].role == 'user' &&
        contents[1].role == 'model' &&
        !contents[1].parts.any((p) => p.containsKey('functionCall'))) {
      contents.removeRange(0, 2);
      if (_estimateFullPayloadTokens(contents) <=
          _config.maxInputContextTokens) {
        return;
      }
    }
  }

  int _estimateFullPayloadTokens(List<AiLlmContent> contents) {
    final encoded = jsonEncode([for (final c in contents) c.toGeminiJson()]);
    return _staticPromptOverheadTokens + _conservativeTextTokens(encoded);
  }

  /// Conservative upper-bound token estimate strictly for pre-dispatch provider
  /// budget protection (NEVER used for user-visible token quota billing).
  static int _conservativeTextTokens(String text) {
    final bytes = utf8.encode(text).length;
    return (bytes ~/ 2) + 32;
  }

  String _mapExceptionToExecutionState(AiProviderException error) {
    if (error.kind == AiProviderErrorKind.disabled ||
        error.kind == AiProviderErrorKind.invalidConfig) {
      return 'not_dispatched';
    }
    final usage = error.usageMetadata;
    if (usage != null && usage.isComplete) return 'completed_measured';
    if (usage != null && usage.isPartial) return 'completed_partial';
    return error.uncertainOutcome ? 'unknown_outcome' : 'unknown_outcome';
  }

  Future<List<AiMenuRecommendation>> _verifyMenuCards(
    List<String> candidateIds, {
    String? requestId,
  }) async {
    if (candidateIds.isEmpty) return const [];
    try {
      final raw = await _retrieval
          .getMenuItemsByIds(candidateIds)
          .timeout(BowWowToolGateway.rpcTimeout);
      final items = raw['items'];
      if (items is! List) return const [];
      return [
        for (final entry in items)
          if (entry is Map)
            AiMenuRecommendation.fromJson(Map<String, Object?>.from(entry)),
      ];
    } catch (_) {
      _logger.recordEvent(
        'ai.cards.verification_failed',
        requestId: requestId,
        level: 'warning',
        fields: {'requested_count': candidateIds.length},
      );
      return const [];
    }
  }

  /// Fail-safe technical UI card tag extraction (REV-007).
  /// Never throws on malformed markup; always strips hidden tags before user
  /// display and before final visible `:countTokens` measurement.
  static ({String visibleReply, List<String> candidateIds})
  extractAndStripMenuCards(String rawText) {
    final ids = <String>[];
    final seen = <String>{};

    for (final match in _menuCardsBlockRe.allMatches(rawText)) {
      final inner = (match.group(1) ?? '').trim();
      if (inner.isEmpty) continue;
      try {
        final decoded = jsonDecode(inner);
        if (decoded is List) {
          for (final entry in decoded) {
            if (entry is String) {
              final clean = entry.trim().toLowerCase();
              if (_uuidRe.hasMatch(clean) && seen.add(clean)) {
                ids.add(clean);
                if (ids.length >= 10) break;
              }
            }
          }
        }
      } catch (_) {
        // Malformed card markup never fails the chat turn (REV-007).
      }
      if (ids.length >= 10) break;
    }

    final stripped = rawText
        .replaceAll(_menuCardsBlockRe, '')
        .replaceAll(_unclosedMenuCardsRe, '')
        .replaceAll(_danglingMenuCardsRe, '')
        .trim();

    return (visibleReply: stripped, candidateIds: ids);
  }
}
