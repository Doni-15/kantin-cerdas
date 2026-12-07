import 'package:kantin_cerdas_backend/src/modules/ai/application/ai_circuit_breaker.dart';
import 'package:kantin_cerdas_backend/src/modules/ai/application/ai_service.dart';
import 'package:kantin_cerdas_backend/src/modules/ai/domain/ai_errors.dart';
import 'package:kantin_cerdas_backend/src/modules/ai/domain/ai_models.dart';
import 'package:kantin_cerdas_backend/src/modules/ai/domain/ai_provider.dart';
import 'package:kantin_cerdas_backend/src/modules/ai/domain/ai_provider_config.dart';
import 'package:test/test.dart';

import 'support/fake_bow_wow_stores.dart';

void main() {
  const custA = '11111111-1111-4111-8111-111111111111';
  const enabledCfg = AiProviderConfig(
    enabled: true,
    apiKey: 'synthetic-key',
    baseUrl: 'https://generativelanguage.googleapis.com/v1beta',
    model: 'gemini-3.5-flash-lite',
    freeTierVerified: true,
    audiencePrivacyVerified: true,
    projectDailyTokenCap: 200000,
    maxOutputTokensPerTurn: 1024,
  );

  group('Bow Wow Token Accounting, Idempotency & Lifecycle (A1, REV-001/002, FINAL-001..005, TOK-001..030)', () {
    test('TOK-001..006: counts exact user-visible input+output tokens separated from provider usage across short, unicode, emoji, and multilingual inputs', () async {
      final store = FakeBowWowStore();
      final retrieval = FakeBowWowRetrievalStore();
      final provider = ScriptedBowWowProvider(
        onCountTokens: (contents) async {
          final text = (contents.first.parts.first['text'] as String?) ?? '';
          return text.runes.length;
        },
        onGenerateTurn: (_) async => AiLlmTurnResponse(
          rawModelContent: AiLlmContent.modelText('Siap! 🍜'),
          visibleText: 'Siap! 🍜',
          toolCalls: const [],
          usageMetadata: const AiProviderUsageMetadata(
            promptTokenCount: 2500,
            cachedContentTokenCount: 400,
            candidatesTokenCount: 30,
            thoughtsTokenCount: 500,
            totalTokenCount: 3030,
            modelVersion: 'gemini-3.5-flash-lite-001',
          ),
        ),
      );
      final service = AiService(
        store: store,
        retrievalStore: retrieval,
        provider: provider,
        config: enabledCfg,
      );

      final res1 = await service.chat(
        custA,
        message: '  P  ',
        idempotencyKey: 'tok-edge-001',
      );
      expect(res1.turnUsage!.userInputTokens, 1);
      expect(res1.turnUsage!.userOutputTokens, 'Siap! 🍜'.runes.length);
      expect(res1.turnUsage!.billedUserTokens, 1 + 'Siap! 🍜'.runes.length);
      // Token yang ditagihkan ke pengguna tidak boleh mencakup system prompt (2500) maupun thinking (500).
      expect(res1.quota.usedTokens, 1 + 'Siap! 🍜'.runes.length);
      expect(res1.quota.reservedTokens, 0);
      expect(store.projectUsageFor().used, 3030);
      expect(store.projectUsageFor().reserved, 0);

      final multi = 'Halo Bow Wow! What spicy 🌶️ halal food under Rp15.000? 日本語';
      final res2 = await service.chat(
        custA,
        message: multi,
        conversationId: res1.conversationId,
        idempotencyKey: 'tok-edge-002',
      );
      expect(res2.turnUsage!.userInputTokens, multi.runes.length);
      expect(
        res2.quota.usedTokens,
        res1.turnUsage!.billedUserTokens + res2.turnUsage!.billedUserTokens,
      );
      expect(store.projectUsageFor().used, 6060);
    });

    test('TOK-007..008 / FINAL-001: lightweight preflight blocks exhausted user, disabled provider, or exhausted project cap BEFORE any countTokens or generateContent call', () async {
      final store = FakeBowWowStore();
      store.seedUserUsage(custA, used: 4000);
      final provider = ScriptedBowWowProvider();
      final service = AiService(
        store: store,
        retrievalStore: FakeBowWowRetrievalStore(),
        provider: provider,
        config: enabledCfg,
      );

      await expectLater(
        () => service.chat(
          custA,
          message: 'Halo',
          idempotencyKey: 'tok-exhausted-001',
        ),
        throwsA(
          isA<AiFailure>().having(
            (e) => e.code,
            'code',
            AiFailureCode.quotaExhausted,
          ),
        ),
      );
      expect(provider.countRequests, isEmpty);
      expect(provider.turnRequests, isEmpty);

      final disabledProvider = ScriptedBowWowProvider(
        activation: const AiActivationCheck(
          isValid: false,
          reasonCode: 'provider_disabled',
          message: 'Disabled',
        ),
      );
      final disabledSvc = AiService(
        store: FakeBowWowStore(),
        retrievalStore: FakeBowWowRetrievalStore(),
        provider: disabledProvider,
        config: const AiProviderConfig.disabled(),
      );
      await expectLater(
        () => disabledSvc.chat(
          custA,
          message: 'Halo',
          idempotencyKey: 'tok-disabled-001',
        ),
        throwsA(
          isA<AiFailure>().having(
            (e) => e.code,
            'code',
            AiFailureCode.aiUnavailable,
          ),
        ),
      );
      expect(disabledProvider.countRequests, isEmpty);
      expect(disabledProvider.turnRequests, isEmpty);

      final capStore = FakeBowWowStore();
      capStore.seedProjectUsage(used: 200000);
      final capProvider = ScriptedBowWowProvider();
      final capSvc = AiService(
        store: capStore,
        retrievalStore: FakeBowWowRetrievalStore(),
        provider: capProvider,
        config: enabledCfg,
      );
      await expectLater(
        () => capSvc.chat(
          custA,
          message: 'Halo',
          idempotencyKey: 'tok-projcap-001',
        ),
        throwsA(
          isA<AiFailure>()
              .having((e) => e.code, 'code', AiFailureCode.aiUnavailable)
              .having((e) => e.reasonCode, 'reason', 'project_quota_exhausted'),
        ),
      );
      expect(capProvider.countRequests, isEmpty);
      expect(capProvider.turnRequests, isEmpty);
    });

    test('TOK-009 / FINAL-002: exact quota boundary succeeds with 0 remaining; accounting mismatch clamps billed tokens without negative balance', () async {
      final store = FakeBowWowStore();
      store.seedUserUsage(custA, used: 3950); // 50 tokens remaining!
      var countCall = 0;
      final provider = ScriptedBowWowProvider(
        onCountTokens: (_) async {
          countCall++;
          return countCall == 1 ? 20 : 45;
        },
        onGenerateTurn: (req) async {
          expect(req.maxOutputTokens, 30);
          return AiLlmTurnResponse(
            rawModelContent: AiLlmContent.modelText('Jawaban agak panjang sedikit.'),
            visibleText: 'Jawaban agak panjang sedikit.',
            toolCalls: const [],
            usageMetadata: const AiProviderUsageMetadata(
              promptTokenCount: 200,
              candidatesTokenCount: 30,
              totalTokenCount: 230,
            ),
          );
        },
      );
      final service = AiService(
        store: store,
        retrievalStore: FakeBowWowRetrievalStore(),
        provider: provider,
        config: enabledCfg,
      );

      final res = await service.chat(
        custA,
        message: 'Tes batas akhir',
        idempotencyKey: 'tok-boundary-001',
      );
      expect(res.turnUsage!.userTotalTokens, 65);
      expect(res.turnUsage!.billedUserTokens, 50);
      expect(res.quota.usedTokens, 4000);
      expect(res.quota.remainingTokens, 0);
      expect(res.quota.reservedTokens, 0);
    });

    test('REV-001: settled idempotent replay succeeds with ZERO provider calls and ZERO deduction even after quota exhausted or provider disabled', () async {
      final store = FakeBowWowStore();
      final retrieval = FakeBowWowRetrievalStore();
      final provider = ScriptedBowWowProvider(onCountTokens: (_) async => 50);
      final service = AiService(
        store: store,
        retrievalStore: retrieval,
        provider: provider,
        config: enabledCfg,
      );

      final first = await service.chat(
        custA,
        message: 'Halo Bow Wow',
        idempotencyKey: 'idem-replay-001',
      );
      expect(first.idempotentReplay, isFalse);
      expect(provider.countRequests, hasLength(2));
      expect(provider.turnRequests, hasLength(1));
      expect(first.quota.usedTokens, 100);

      // Habiskan kuota pengguna lalu ubah provider menjadi nonaktif.
      store.seedUserUsage(custA, used: 4000);
      final disabledProvider = ScriptedBowWowProvider(
        activation: const AiActivationCheck(
          isValid: false,
          reasonCode: 'provider_disabled',
          message: 'Disabled',
        ),
      );
      final disabledSvc = AiService(
        store: store,
        retrievalStore: retrieval,
        provider: disabledProvider,
        config: const AiProviderConfig.disabled(),
      );

      final replay = await disabledSvc.chat(
        custA,
        message: 'Halo Bow Wow',
        idempotencyKey: 'idem-replay-001',
      );
      expect(replay.idempotentReplay, isTrue);
      expect(replay.conversationId, first.conversationId);
      expect(replay.reply, first.reply);
      expect(disabledProvider.countRequests, isEmpty);
      expect(disabledProvider.turnRequests, isEmpty);

      await expectLater(
        () => disabledSvc.chat(
          custA,
          message: 'Pesan berbeda',
          idempotencyKey: 'idem-replay-001',
        ),
        throwsA(
          isA<AiFailure>().having(
            (e) => e.code,
            'code',
            AiFailureCode.idempotencyConflict,
          ),
        ),
      );

      store.scrubSnapshotFor(custA, 'idem-replay-001');
      await expectLater(
        () => service.chat(
          custA,
          message: 'Halo Bow Wow',
          idempotencyKey: 'idem-replay-001',
        ),
        throwsA(
          isA<AiFailure>().having(
            (e) => e.code,
            'code',
            AiFailureCode.settledSnapshotUnavailable,
          ),
        ),
      );
      expect(provider.turnRequests, hasLength(1));
    });

    test('FINAL-001 / TOK-018: provider failure releases user tokens (0 charge) while retaining conservative provider liability, and allows safe retry with same key', () async {
      final store = FakeBowWowStore();
      var shouldFail = true;
      final provider = ScriptedBowWowProvider(
        onCountTokens: (_) async => 20,
        onGenerateTurn: (_) async {
          if (shouldFail) {
            throw const AiProviderException(
              AiProviderErrorKind.timeout,
              'upstream timeout',
              uncertainOutcome: true,
              diagnosticCode: 'timeout',
            );
          }
          return AiLlmTurnResponse(
            rawModelContent: AiLlmContent.modelText('Berhasil setelah coba lagi!'),
            visibleText: 'Berhasil setelah coba lagi!',
            toolCalls: const [],
            usageMetadata: const AiProviderUsageMetadata(
              promptTokenCount: 150,
              candidatesTokenCount: 25,
              totalTokenCount: 175,
            ),
          );
        },
      );
      final service = AiService(
        store: store,
        retrievalStore: FakeBowWowRetrievalStore(),
        provider: provider,
        config: enabledCfg,
      );

      await expectLater(
        () => service.chat(
          custA,
          message: 'Coba timeout',
          idempotencyKey: 'idem-retry-001',
        ),
        throwsA(
          isA<AiFailure>().having((e) => e.code, 'code', AiFailureCode.timeout),
        ),
      );
      expect(store.userUsageFor(custA).used, 0);
      expect(store.userUsageFor(custA).reserved, 0);
      expect(store.projectUsageFor().unmeasured, greaterThan(0));
      expect(store.invocations.values.single.executionState, 'unknown_outcome');

      shouldFail = false;
      final retried = await service.chat(
        custA,
        message: 'Coba timeout',
        idempotencyKey: 'idem-retry-001',
      );
      expect(retried.reply, 'Berhasil setelah coba lagi!');
      expect(store.userUsageFor(custA).used, 40);
      expect(store.userUsageFor(custA).reserved, 0);
    });

    test('FINAL-001: countTokens RPM protection blocks excessive countTokens bursts', () async {
      final store = FakeBowWowStore();
      final provider = ScriptedBowWowProvider();
      final tinyBreaker = AiCircuitBreaker(
        failureThreshold: 3,
        cooldown: const Duration(seconds: 60),
        rpmLimit: 15,
        countTokensRpmLimit: 1,
      );
      tinyBreaker.tryAcquireCountTokensSlot();
      final service = AiService(
        store: store,
        retrievalStore: FakeBowWowRetrievalStore(),
        provider: provider,
        config: enabledCfg,
        circuitBreaker: tinyBreaker,
      );

      await expectLater(
        () => service.chat(
          custA,
          message: 'Burst check',
          idempotencyKey: 'idem-rpm-001',
        ),
        throwsA(
          isA<AiFailure>().having(
            (e) => e.code,
            'code',
            AiFailureCode.providerRateLimited,
          ),
        ),
      );
      expect(provider.countRequests, isEmpty);
      expect(store.userUsageFor(custA).used, 0);
    });

    test('A1 #6 & FINAL-004: cross-midnight WIB resets quota cleanly without rollover, and Hapus Riwayat deletes content without resetting daily quota', () async {
      var now = DateTime.utc(2026, 12, 7, 16, 59, 55); // 23:59:55 WIB
      final store = FakeBowWowStore();
      final provider = ScriptedBowWowProvider(onCountTokens: (_) async => 100);
      final service = AiService(
        store: store,
        retrievalStore: FakeBowWowRetrievalStore(),
        provider: provider,
        config: enabledCfg,
        clock: () => now,
      );

      final turn1 = await service.chat(
        custA,
        message: 'Sebelum tengah malam',
        idempotencyKey: 'idem-midnight-1',
      );
      expect(turn1.quota.jakartaDate, '2026-12-07');
      expect(turn1.quota.usedTokens, 200);
      expect(turn1.quota.remainingTokens, 3800);

      final del = await service.deleteConversationHistory(
        custA,
        turn1.conversationId,
      );
      expect(del.deleted, isTrue);
      expect(del.deletedMessages, 2);
      expect(del.scrubbedSnapshots, 1);
      final afterDelStatus = await service.getStatus(custA);
      expect(afterDelStatus.quota.usedTokens, 200);
      expect(afterDelStatus.quota.remainingTokens, 3800);

      now = DateTime.utc(2026, 12, 7, 17, 0, 5); // 00:00:05 WIB Dec 8
      final nextDayStatus = await service.getStatus(custA);
      expect(nextDayStatus.quota.jakartaDate, '2026-12-08');
      expect(nextDayStatus.quota.usedTokens, 0);
      expect(nextDayStatus.quota.remainingTokens, 4000);
    });
  });
}
