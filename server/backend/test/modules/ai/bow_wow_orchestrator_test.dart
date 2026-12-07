import 'dart:convert';

import 'package:kantin_cerdas_backend/src/modules/ai/application/ai_circuit_breaker.dart';
import 'package:kantin_cerdas_backend/src/modules/ai/application/bow_wow_orchestrator.dart';
import 'package:kantin_cerdas_backend/src/modules/ai/application/bow_wow_tool_definitions.dart';
import 'package:kantin_cerdas_backend/src/modules/ai/application/bow_wow_tool_gateway.dart';
import 'package:kantin_cerdas_backend/src/modules/ai/data/gemini_turn_codec.dart';
import 'package:kantin_cerdas_backend/src/modules/ai/domain/ai_models.dart';
import 'package:kantin_cerdas_backend/src/modules/ai/domain/ai_provider.dart';
import 'package:kantin_cerdas_backend/src/modules/ai/domain/ai_provider_config.dart';
import 'package:kantin_cerdas_backend/src/modules/ai/domain/ai_store.dart';
import 'package:kantin_cerdas_backend/src/modules/ai/domain/ai_tool_contracts.dart';
import 'package:test/test.dart';

import 'support/fake_bow_wow_stores.dart';

AiCircuitBreaker _defaultBreaker({int rpmLimit = 15}) => AiCircuitBreaker(
  failureThreshold: 3,
  cooldown: const Duration(seconds: 60),
  rpmLimit: rpmLimit,
);

void main() {
  const testConfig = AiProviderConfig(
    enabled: true,
    apiKey: 'synthetic-key',
    baseUrl: 'https://generativelanguage.googleapis.com/v1beta',
    model: 'gemini-3.5-flash-lite',
    freeTierVerified: true,
    audiencePrivacyVerified: true,
    projectDailyTokenCap: 100000,
    maxOutputTokensPerTurn: 1024,
    maxThinkingReserveTokens: 1024,
    maxInputContextTokens: 12000,
    maxHistoryContextTokens: 6000,
    maxProviderTokensPerTurn: 32000,
    maxOrchestrationIterations: 6,
    maxToolCallsPerTurn: 12,
  );

  group('gemini_turn_codec — Gemini 3.x thoughtSignature & thought filtering', () {
    test('strips thought:true parts from visibleText while preserving rawModelContent with thoughtSignature verbatim', () {
      final rawJson = jsonEncode({
        'modelVersion': 'gemini-3.5-flash-lite-001',
        'candidates': [
          {
            'finishReason': 'STOP',
            'content': {
              'role': 'model',
              'parts': [
                {'thought': true, 'text': 'Internal chain of thought secret.'},
                {
                  'functionCall': {
                    'name': 'query_menu_items',
                    'args': {'search_text': 'nasi goreng'},
                  },
                  'thoughtSignature': 'opaque-sig-abc123XYZ==',
                },
                {'text': 'Sebentar ya, aku cek menunya.'},
              ],
            },
          },
        ],
        'usageMetadata': {
          'promptTokenCount': 300,
          'cachedContentTokenCount': 100,
          'candidatesTokenCount': 40,
          'thoughtsTokenCount': 60,
          'totalTokenCount': 400,
        },
      });

      final parsed = parseGeminiTurnResponse(rawJson);
      expect(parsed.visibleText, 'Sebentar ya, aku cek menunya.');
      expect(parsed.visibleText, isNot(contains('Internal chain of thought')));
      expect(parsed.toolCalls, hasLength(1));
      expect(parsed.toolCalls.single.name, 'query_menu_items');
      expect(parsed.rawModelContent.parts, hasLength(3));
      expect(
        parsed.rawModelContent.parts[1]['thoughtSignature'],
        'opaque-sig-abc123XYZ==',
      );

      // Pengkodean ulang raw model turn wajib mengembalikan thoughtSignature secara utuh.
      final encoded = buildGeminiGeneratePayload(
        AiLlmTurnRequest(
          systemInstruction: 'Bow Wow',
          contents: [
            AiLlmContent.userText('cari nasi goreng'),
            parsed.rawModelContent,
          ],
          tools: const [],
          maxOutputTokens: 256,
        ),
      );
      expect(jsonEncode(encoded), contains('opaque-sig-abc123XYZ=='));
      expect(parsed.usageMetadata.cachedContentTokenCount, 100);
      expect(parsed.usageMetadata.effectiveTotalTokens, 400);
    });
  });

  group('BowWowOrchestrator — multi-step agentic loop, menu cards & hard bounds', () {
    test('executes parallel tool calls, echoes thoughtSignature, verifies <menu_cards> against DB, strips forged IDs, and records durable invocations', () async {
      final retrieval = FakeBowWowRetrievalStore();
      var step = 0;
      final begun = <({int step, int reserved})>[];
      final completed = <({String id, String state, int? total})>[];

      final provider = ScriptedBowWowProvider(
        onGenerateTurn: (req) async {
          step++;
          if (step == 1) {
            return const AiLlmTurnResponse(
              rawModelContent: AiLlmContent(
                role: 'model',
                parts: [
                  {
                    'functionCall': {
                      'name': 'query_menu_items',
                      'args': {
                        'max_price': 20000,
                        'availability': 'orderable_only',
                      },
                    },
                    'thoughtSignature': 'sig-step-1-a',
                  },
                  {
                    'functionCall': {
                      'name': 'query_stalls',
                      'args': {'is_open': true},
                    },
                    'thoughtSignature': 'sig-step-1-b',
                  },
                ],
              ),
              visibleText: '',
              toolCalls: [
                AiToolCall(
                  name: BowWowToolNames.queryMenuItems,
                  args: {'max_price': 20000, 'availability': 'orderable_only'},
                ),
                AiToolCall(
                  name: BowWowToolNames.queryStalls,
                  args: {'is_open': true},
                ),
              ],
              usageMetadata: AiProviderUsageMetadata(
                promptTokenCount: 500,
                candidatesTokenCount: 50,
                thoughtsTokenCount: 30,
                totalTokenCount: 580,
                modelVersion: 'gemini-3.5-flash-lite-001',
              ),
              finishReason: 'STOP',
              actualModelVersion: 'gemini-3.5-flash-lite-001',
            );
          }

          // Pastikan permintaan langkah 2 menyertakan thoughtSignature utuh dan kedua functionResponse.
          expect(req.contents, hasLength(3));
          expect(
            req.contents[1].parts[0]['thoughtSignature'],
            'sig-step-1-a',
          );
          expect(req.contents[2].parts, hasLength(2));

          const replyWithCards =
              'Ada Nasi Goreng Kampung Rp15.000 di Kantin Bu Ani yang lagi buka.\n'
              '<menu_cards>["${FakeBowWowRetrievalStore.menuNasiGorengId}", '
              '"99999999-9999-4999-8999-999999999999", '
              '"${FakeBowWowRetrievalStore.menuNonaktifId}"]</menu_cards>';
          return AiLlmTurnResponse(
            rawModelContent: AiLlmContent.modelText(replyWithCards),
            visibleText: replyWithCards,
            toolCalls: const [],
            usageMetadata: const AiProviderUsageMetadata(
              promptTokenCount: 900,
              candidatesTokenCount: 80,
              thoughtsTokenCount: 20,
              totalTokenCount: 1000,
              modelVersion: 'gemini-3.5-flash-lite-001',
            ),
            finishReason: 'STOP',
            actualModelVersion: 'gemini-3.5-flash-lite-001',
          );
        },
      );

      final orchestrator = BowWowOrchestrator(
        provider: provider,
        retrievalStore: retrieval,
        toolGateway: BowWowToolGateway(retrievalStore: retrieval),
        config: testConfig,
        circuitBreaker: _defaultBreaker(),
      );

      final outcome = await orchestrator.run(
        history: const [],
        userMessage: 'Cari makan siang yang buka di bawah 20 ribu',
        effectiveMaxOutputTokens: 512,
        turnDeadline: DateTime.now().add(const Duration(seconds: 25)),
        onBeginInvocation: ({required iterationIndex, required conservativeTokens}) async {
          begun.add((step: iterationIndex, reserved: conservativeTokens));
          return AiProviderInvocationAuth(
            authorized: true,
            reason: 'ok',
            invocationId: 'inv-$iterationIndex',
            conservativeReserveTokens: conservativeTokens,
          );
        },
        onCompleteInvocation: ({
          required invocationId,
          required executionState,
          actualModelVersion,
          usage,
          latencyMs,
          errorCode,
        }) async {
          completed.add((
            id: invocationId,
            state: executionState,
            total: usage?.effectiveTotalTokens,
          ));
        },
      );

      expect(
        outcome.visibleReply,
        'Ada Nasi Goreng Kampung Rp15.000 di Kantin Bu Ani yang lagi buka.',
      );
      expect(outcome.visibleReply, isNot(contains('<menu_cards>')));
      expect(outcome.verifiedRecommendations, hasLength(1));
      expect(
        outcome.verifiedRecommendations.single.id,
        FakeBowWowRetrievalStore.menuNasiGorengId,
      );
      expect(outcome.orchestrationIterations, 2);
      expect(outcome.toolInvocations, 2);
      expect(outcome.cumulativeProviderTokens, 1580);
      expect(begun, hasLength(2));
      expect(completed, hasLength(2));
      expect(
        completed.every((c) => c.state == 'completed_measured'),
        isTrue,
      );
    });

    test('strips malformed/unclosed <menu_cards> tags safely without leaking markup to user', () async {
      final retrieval = FakeBowWowRetrievalStore();
      const rawReply = 'Coba Es Teh Manis Rp5.000.\n<menu_cards>["truncated';
      final provider = ScriptedBowWowProvider(
        onGenerateTurn: (_) async => AiLlmTurnResponse(
          rawModelContent: AiLlmContent.modelText(rawReply),
          visibleText: rawReply,
          toolCalls: const [],
          usageMetadata: const AiProviderUsageMetadata(
            promptTokenCount: 200,
            candidatesTokenCount: 20,
            totalTokenCount: 220,
          ),
        ),
      );
      final orchestrator = BowWowOrchestrator(
        provider: provider,
        retrievalStore: retrieval,
        toolGateway: BowWowToolGateway(retrievalStore: retrieval),
        config: testConfig,
        circuitBreaker: _defaultBreaker(),
      );
      final outcome = await orchestrator.run(
        history: const [],
        userMessage: 'minuman',
        effectiveMaxOutputTokens: 512,
        turnDeadline: DateTime.now().add(const Duration(seconds: 25)),
        onBeginInvocation: ({required iterationIndex, required conservativeTokens}) async =>
            AiProviderInvocationAuth(
              authorized: true,
              reason: 'ok',
              invocationId: 'inv-1',
              conservativeReserveTokens: conservativeTokens,
            ),
        onCompleteInvocation: ({
          required invocationId,
          required executionState,
          actualModelVersion,
          usage,
          latencyMs,
          errorCode,
        }) async {},
      );
      expect(outcome.visibleReply, 'Coba Es Teh Manis Rp5.000.');
      expect(outcome.visibleReply, isNot(contains('menu_cards')));
      expect(outcome.verifiedRecommendations, isEmpty);
    });

    test('enforces maxOrchestrationIterations and stops runaway tool loops (FINAL-002)', () async {
      final retrieval = FakeBowWowRetrievalStore();
      var callNum = 0;
      final provider = ScriptedBowWowProvider(
        onGenerateTurn: (_) async {
          callNum++;
          return AiLlmTurnResponse(
            rawModelContent: AiLlmContent(
              role: 'model',
              parts: [
                {
                  'functionCall': {
                    'name': 'query_menu_items',
                    'args': {'offset': callNum},
                  },
                },
              ],
            ),
            visibleText: '',
            toolCalls: [
              AiToolCall(
                name: BowWowToolNames.queryMenuItems,
                args: {'offset': callNum},
              ),
            ],
            usageMetadata: const AiProviderUsageMetadata(
              promptTokenCount: 300,
              candidatesTokenCount: 30,
              totalTokenCount: 330,
            ),
          );
        },
      );
      final orchestrator = BowWowOrchestrator(
        provider: provider,
        retrievalStore: retrieval,
        toolGateway: BowWowToolGateway(retrievalStore: retrieval),
        config: const AiProviderConfig(
          enabled: true,
          apiKey: 'k',
          baseUrl: 'https://generativelanguage.googleapis.com/v1beta',
          freeTierVerified: true,
          audiencePrivacyVerified: true,
          projectDailyTokenCap: 100000,
          maxOrchestrationIterations: 2,
        ),
        circuitBreaker: _defaultBreaker(),
      );

      await expectLater(
        () => orchestrator.run(
          history: const [],
          userMessage: 'loop',
          effectiveMaxOutputTokens: 256,
          turnDeadline: DateTime.now().add(const Duration(seconds: 25)),
          onBeginInvocation: ({required iterationIndex, required conservativeTokens}) async =>
              AiProviderInvocationAuth(
                authorized: true,
                reason: 'ok',
                invocationId: 'inv-$iterationIndex',
                conservativeReserveTokens: conservativeTokens,
              ),
          onCompleteInvocation: ({
            required invocationId,
            required executionState,
            actualModelVersion,
            usage,
            latencyMs,
            errorCode,
          }) async {},
        ),
        throwsA(
          isA<BowWowOrchestrationFailure>().having(
            (e) => e.reasonCode,
            'reasonCode',
            'max_iterations_exceeded',
          ),
        ),
      );
      expect(callNum, 2);
    });

    test('enforces per-turn cumulative provider budget ceiling before dispatching next step (REV-002, FINAL-002)', () async {
      final retrieval = FakeBowWowRetrievalStore();
      final provider = ScriptedBowWowProvider(
        onGenerateTurn: (_) async => const AiLlmTurnResponse(
          rawModelContent: AiLlmContent(
            role: 'model',
            parts: [
              {
                'functionCall': {'name': 'query_stalls', 'args': <String, Object?>{}},
              },
            ],
          ),
          visibleText: '',
          toolCalls: [AiToolCall(name: BowWowToolNames.queryStalls, args: {})],
            usageMetadata: AiProviderUsageMetadata(
            promptTokenCount: 4000,
            candidatesTokenCount: 500,
            totalTokenCount: 4500,
          ),
        ),
      );
      final orchestrator = BowWowOrchestrator(
        provider: provider,
        retrievalStore: retrieval,
        toolGateway: BowWowToolGateway(retrievalStore: retrieval),
        config: const AiProviderConfig(
          enabled: true,
          apiKey: 'k',
          baseUrl: 'https://generativelanguage.googleapis.com/v1beta',
          freeTierVerified: true,
          audiencePrivacyVerified: true,
          projectDailyTokenCap: 100000,
          maxProviderTokensPerTurn: 7500,
          maxOutputTokensPerTurn: 512,
          maxThinkingReserveTokens: 512,
        ),
        circuitBreaker: _defaultBreaker(),
      );

      await expectLater(
        () => orchestrator.run(
          history: const [],
          userMessage: 'cek kantin',
          effectiveMaxOutputTokens: 512,
          turnDeadline: DateTime.now().add(const Duration(seconds: 25)),
          onBeginInvocation: ({required iterationIndex, required conservativeTokens}) async =>
              AiProviderInvocationAuth(
                authorized: true,
                reason: 'ok',
                invocationId: 'inv-$iterationIndex',
                conservativeReserveTokens: conservativeTokens,
              ),
          onCompleteInvocation: ({
            required invocationId,
            required executionState,
            actualModelVersion,
            usage,
            latencyMs,
            errorCode,
          }) async {},
        ),
        throwsA(
          isA<BowWowOrchestrationFailure>().having(
            (e) => e.reasonCode,
            'reasonCode',
            'turn_provider_budget_exceeded',
          ),
        ),
      );
      expect(provider.turnRequests, hasLength(1));
    });

    test('records unknown_outcome conservative liability on provider timeout and definitively_not_dispatched on local RPM block (FINAL-001)', () async {
      final retrieval = FakeBowWowRetrievalStore();
      final states = <String>[];
      final provider = ScriptedBowWowProvider(
        onGenerateTurn: (_) async => throw const AiProviderException(
          AiProviderErrorKind.timeout,
          'timeout',
          uncertainOutcome: true,
          diagnosticCode: 'timeout',
        ),
      );
      final orchestrator = BowWowOrchestrator(
        provider: provider,
        retrievalStore: retrieval,
        toolGateway: BowWowToolGateway(retrievalStore: retrieval),
        config: testConfig,
        circuitBreaker: _defaultBreaker(),
      );

      await expectLater(
        () => orchestrator.run(
          history: const [],
          userMessage: 'halo',
          effectiveMaxOutputTokens: 256,
          turnDeadline: DateTime.now().add(const Duration(seconds: 25)),
          onBeginInvocation: ({required iterationIndex, required conservativeTokens}) async =>
              AiProviderInvocationAuth(
                authorized: true,
                reason: 'ok',
                invocationId: 'inv-$iterationIndex',
                conservativeReserveTokens: conservativeTokens,
              ),
          onCompleteInvocation: ({
            required invocationId,
            required executionState,
            actualModelVersion,
            usage,
            latencyMs,
            errorCode,
          }) async {
            states.add(executionState);
          },
        ),
        throwsA(
          isA<BowWowOrchestrationFailure>().having(
            (e) => e.isTimeout,
            'isTimeout',
            isTrue,
          ),
        ),
      );
      expect(states, ['unknown_outcome']);

      // Penolakan RPM lokal terjadi sebelum registrasi DB (0 penulisan DB, 0 panggilan provider).
      var rpmBeginCalls = 0;
      final tinyBreaker = _defaultBreaker(rpmLimit: 1);
      tinyBreaker.tryAcquireSlot(); // exhaust 1 slot
      final orch2 = BowWowOrchestrator(
        provider: ScriptedBowWowProvider(),
        retrievalStore: retrieval,
        toolGateway: BowWowToolGateway(retrievalStore: retrieval),
        config: testConfig,
        circuitBreaker: tinyBreaker,
      );
      await expectLater(
        () => orch2.run(
          history: const [],
          userMessage: 'halo',
          effectiveMaxOutputTokens: 256,
          turnDeadline: DateTime.now().add(const Duration(seconds: 25)),
          onBeginInvocation: ({required iterationIndex, required conservativeTokens}) async {
            rpmBeginCalls++;
            return AiProviderInvocationAuth(
              authorized: true,
              reason: 'ok',
              invocationId: 'inv-$iterationIndex',
              conservativeReserveTokens: conservativeTokens,
            );
          },
          onCompleteInvocation: ({
            required invocationId,
            required executionState,
            actualModelVersion,
            usage,
            latencyMs,
            errorCode,
          }) async {},
        ),
        throwsA(
          isA<BowWowOrchestrationFailure>().having(
            (e) => e.isRateLimited,
            'isRateLimited',
            isTrue,
          ),
        ),
      );
      expect(rpmBeginCalls, 0);

      // Permintaan yang dipastikan belum terkirim (mis. provider nonaktif tepat setelah begin) dicatat `not_dispatched`.
      final notDispStates = <String>[];
      final orch3 = BowWowOrchestrator(
        provider: ScriptedBowWowProvider(
          onGenerateTurn: (_) async => throw const AiProviderException(
            AiProviderErrorKind.disabled,
            'disabled',
          ),
        ),
        retrievalStore: retrieval,
        toolGateway: BowWowToolGateway(retrievalStore: retrieval),
        config: testConfig,
        circuitBreaker: _defaultBreaker(),
      );
      await expectLater(
        () => orch3.run(
          history: const [],
          userMessage: 'halo',
          effectiveMaxOutputTokens: 256,
          turnDeadline: DateTime.now().add(const Duration(seconds: 25)),
          onBeginInvocation: ({required iterationIndex, required conservativeTokens}) async =>
              AiProviderInvocationAuth(
                authorized: true,
                reason: 'ok',
                invocationId: 'inv-$iterationIndex',
                conservativeReserveTokens: conservativeTokens,
              ),
          onCompleteInvocation: ({
            required invocationId,
            required executionState,
            actualModelVersion,
            usage,
            latencyMs,
            errorCode,
          }) async {
            notDispStates.add(executionState);
          },
        ),
        throwsA(isA<BowWowOrchestrationFailure>()),
      );
      expect(notDispStates, ['not_dispatched']);
    });
  });
}
