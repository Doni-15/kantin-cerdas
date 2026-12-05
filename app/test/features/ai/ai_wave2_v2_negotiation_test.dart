import 'dart:async';

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:kantin_cerdas/core/config/app_config.dart';
import 'package:kantin_cerdas/core/network/kc_api_exception.dart';
import 'package:kantin_cerdas/features/ai/application/ai_controller.dart';
import 'package:kantin_cerdas/features/ai/data/models/ai_conversation_context_dto.dart';
import 'package:kantin_cerdas/features/ai/data/models/ai_models.dart';
import 'package:kantin_cerdas/features/ai/data/repositories/ai_repository.dart';

import 'ai_conversation_context_test.dart';

class _NegotiatingFakeAiRepository
    implements AiRepository, AiConversationalRepository {
  bool backendSupportsV2 = false;
  int statusCalls = 0;
  int postCalls = 0;
  final List<Map<String, Object?>> sentEnvelopes = [];
  KcApiException? nextPostError;
  KcApiException? nextStatusError;
  Completer<void>? postGate;

  static const _quota = AiQuotaSnapshotDto(
    jakartaDate: '2026-12-05',
    dailyLimit: 10,
    usedToday: 0,
    remainingToday: 10,
    resetSchedule: '00:00 WIB',
    projectCapConfigured: true,
    projectQuotaKnown: true,
    projectRemainingToday: 450,
  );

  @override
  Future<AiStatusSnapshotDto> getStatus({required String bearerToken}) async {
    statusCalls++;
    if (nextStatusError != null) {
      final err = nextStatusError!;
      nextStatusError = null;
      throw err;
    }
    return AiStatusSnapshotDto.fromJson({
      'provider_enabled': true,
      'provider_ready': true,
      'model': 'gemini-3.5-flash-lite',
      'fallback_active': false,
      'reason_code': 'ready',
      'reason_message': 'Siap',
      'quota': {
        'jakarta_date': '2026-12-05',
        'daily_limit': 10,
        'used_today': 0,
        'remaining_today': 10,
        'reset_schedule': '00:00 WIB',
        'project_cap_configured': true,
        'project_quota_known': true,
        'project_remaining_today': 450,
      },
      if (backendSupportsV2)
        'conversation_context_capabilities': {
          'supported_versions': [1, 2],
          'preferred_version': 2,
        },
    });
  }

  @override
  Future<AiChatResultDto> chat({
    required String bearerToken,
    required String message,
    int? maxBudget,
    bool? includeUnavailable,
  }) async {
    throw StateError('Conversational client must call chatWithContext');
  }

  @override
  Future<AiChatResultDto> chatWithContext({
    required String bearerToken,
    required String message,
    int? maxBudget,
    bool? includeUnavailable,
    required AiConversationContextDto context,
  }) async {
    postCalls++;
    final wire = context.toJson();
    sentEnvelopes.add(wire);
    if (postGate != null) {
      final gate = postGate!;
      postGate = null;
      await gate.future;
    }
    if (nextPostError != null) {
      final err = nextPostError!;
      nextPostError = null;
      throw err;
    }
    if (!backendSupportsV2 && wire['v'] != 1) {
      // Simulate Old Backend strict v1 rejection!
      throw const KcApiException(
        statusCode: 400,
        code: 'INVALID_INPUT',
        message: 'Konteks percakapan tidak valid.',
      );
    }
    final id = testId(1);
    final respCtx = backendSupportsV2 && wire['v'] == 2
        ? {
            'v': 2,
            'state': {
              'topic': 'catalog',
              'last_active_at_ms': 1760000000000,
              'safety_scope': false,
              'pending': 'none',
              'mode': 'list',
              'filters': {
                'keyword': '',
                'category': 'makanan',
                'stall_name': null,
                'exact_name': null,
                'min_price': 10000,
                'max_price': 15000,
                'exclude_terms': <String>[],
                'sort': 'price_asc',
                'extreme': false,
                'availability_mode': 'orderable_only',
                'requested_count': null,
              },
              'preferences': <String>[],
              'refs': [id],
              'presented': 1,
              'focus': null,
            },
          }
        : catalogEnvelope([id], presented: 1);
    return AiChatResultDto(
      status: AiResponseStatus.catalogFallback,
      reply: 'Menu tersedia.',
      recommendations: [
        AiMenuRecommendationDto(
          id: id,
          name: 'Nasi Goreng',
          description: 'Nasi goreng',
          category: 'Makanan Utama',
          price: 12000,
          hasPhoto: false,
          isAvailable: true,
          isOrderable: true,
          availabilityLabel: 'Tersedia',
          stall: const AiStallSummaryDto(
            id: '20000000-0000-0000-0000-000000000001',
            name: 'Warung Berkah',
            block: 'A',
            waitMinutes: 5,
            isOpen: true,
            ownerIsActive: true,
          ),
        ),
      ],
      isGeneralCulinary: false,
      isVerifiedCatalogData: true,
      hasUncertaintyNotice: false,
      fallbackUsed: true,
      fallbackReason: 'deterministic_catalog',
      quota: _quota,
      providerEnabled: true,
      providerModel: 'gemini-3.5-flash-lite',
      appliedMaxBudget: 15000,
      conversationContext: AiConversationContextDto.tryFromJson(respCtx),
    );
  }

  @override
  Future<AiCatalogRecommendationsDto> recommendCatalog({
    required String bearerToken,
    String query = '',
    int? maxBudget,
    bool includeUnavailable = false,
  }) async {
    return const AiCatalogRecommendationsDto(items: [], quota: _quota);
  }
}

class _EnvUrlNotifier extends Notifier<String> {
  @override
  String build() => 'https://staging-v2.example.invalid/v1';

  void setUrl(String next) => state = next;
}

final _envUrlProvider = NotifierProvider<_EnvUrlNotifier, String>(
  _EnvUrlNotifier.new,
);

void main() {
  group('Wave 2 — Flutter Option 2-B Context Version Negotiation & Rollback', () {
    test(
      'New Flutter defaults to v1 before capability confirmation, upgrades to v2 after status, and safely downgrades on backend rollback WITHOUT auto-retry',
      () async {
        final repo = _NegotiatingFakeAiRepository()..backendSupportsV2 = false;
        final container = ProviderContainer(
          overrides: [aiRepositoryProvider.overrideWithValue(repo)],
        );
        addTearDown(container.dispose);

        final ctrl = container.read(aiAssistantControllerProvider.notifier);

        // Cell 3 (New Flutter -> Old Backend): sends v1 cleanly BEFORE status!
        expect(
          await ctrl.sendMessage('Makanan 15k', bearerToken: 'syn-token'),
          isTrue,
        );
        expect(repo.sentEnvelopes.last['v'], 1);

        // Backend upgrades to v2 -> zero-quota loadStatus confirms capability.
        repo.backendSupportsV2 = true;
        await ctrl.loadStatus(bearerToken: 'syn-token');
        expect(repo.statusCalls, 1);

        // Cell 4 (New Flutter -> New Backend): upgrades empty/follow-up cleanly to v2!
        await ctrl.clearHistory();
        await ctrl.loadStatus(bearerToken: 'syn-token');
        expect(
          await ctrl.sendMessage(
            'Makanan antara 10rb sampai 15rb',
            bearerToken: 'syn-token',
          ),
          isTrue,
        );
        expect(repo.sentEnvelopes.last['v'], 2);
        // Turn 2 echoes v2 context with min_price=10000!
        expect(
          await ctrl.sendMessage('Yang nasi aja', bearerToken: 'syn-token'),
          isTrue,
        );
        expect(repo.sentEnvelopes.last['v'], 2);
        expect(
          ((repo.sentEnvelopes.last['state'] as Map)['filters']
              as Map)['min_price'],
          10000,
        );

        // BACKEND ROLLBACK to Old Backend (v1-only):
        // Next POST receives 400 INVALID_INPUT -> MUST NOT auto-retry POST!
        repo.backendSupportsV2 = false;
        final postsBeforeRollback = repo.postCalls;
        expect(
          await ctrl.sendMessage('Lanjut', bearerToken: 'syn-token'),
          isFalse,
        );
        expect(
          repo.postCalls,
          postsBeforeRollback + 1,
          reason: 'MUST NEVER auto-retry POST /v1/ai/chat!',
        );

        // Subsequent user-initiated turn automatically uses downgraded v1!
        expect(
          await ctrl.sendMessage('Makanan 15k', bearerToken: 'syn-token'),
          isTrue,
        );
        expect(repo.sentEnvelopes.last['v'], 1);
      },
    );

    test(
      'environment switch and session epoch switch invalidate v2 capability cache and prevent stale v2 bleed',
      () async {
        final repo = _NegotiatingFakeAiRepository()..backendSupportsV2 = true;
        final container = ProviderContainer(
          overrides: [
            aiRepositoryProvider.overrideWithValue(repo),
            kcAppConfigProvider.overrideWith(
              (ref) => KcAppConfig(
                apiBaseUrl: ref.watch(_envUrlProvider),
                supabaseUrl: 'https://supabase.example.invalid',
                authGoogleEnabled: false,
              ),
            ),
          ],
        );
        addTearDown(container.dispose);

        final ctrl = container.read(aiAssistantControllerProvider.notifier);
        await ctrl.loadStatus(bearerToken: 'syn-token');
        expect(
          await ctrl.sendMessage('Makanan 15k', bearerToken: 'syn-token'),
          isTrue,
        );
        expect(repo.sentEnvelopes.last['v'], 2);

        // Switch environment to an Old Backend origin -> capability cache MUST reset to v1!
        repo.backendSupportsV2 = false;
        container
            .read(_envUrlProvider.notifier)
            .setUrl('https://old-v1.example.invalid/v1');
        expect(
          await ctrl.sendMessage('Makanan 15k', bearerToken: 'syn-token'),
          isTrue,
        );
        expect(repo.sentEnvelopes.last['v'], 1);
      },
    );

    test(
      '401 auth error resets v2 capability cache to v1 and v2->v1 status downgrade fails closed on v2-only constraints',
      () async {
        final repo = _NegotiatingFakeAiRepository()..backendSupportsV2 = true;
        final container = ProviderContainer(
          overrides: [aiRepositoryProvider.overrideWithValue(repo)],
        );
        addTearDown(container.dispose);

        final ctrl = container.read(aiAssistantControllerProvider.notifier);
        await ctrl.loadStatus(bearerToken: 'syn-token');
        expect(
          await ctrl.sendMessage(
            'Makanan antara 10rb sampai 15rb',
            bearerToken: 'syn-token',
          ),
          isTrue,
        );
        expect(repo.sentEnvelopes.last['v'], 2);

        // Backend announces v1-only on status refresh -> active v2 state with min_price=10000
        // MUST fail closed (cleared to empty v1, NEVER silently stripping min_price)!
        repo.backendSupportsV2 = false;
        await ctrl.loadStatus(bearerToken: 'syn-token');
        expect(
          await ctrl.sendMessage('Yang nasi aja', bearerToken: 'syn-token'),
          isTrue,
        );
        expect(repo.sentEnvelopes.last, {'v': 1, 'state': null});

        // Re-upgrade to v2, then hit 401 -> capability cache resets to v1!
        repo.backendSupportsV2 = true;
        await ctrl.loadStatus(bearerToken: 'syn-token');
        expect(
          await ctrl.sendMessage('Makanan 15k', bearerToken: 'syn-token'),
          isTrue,
        );
        expect(repo.sentEnvelopes.last['v'], 2);

        repo.nextPostError = const KcApiException(
          statusCode: 401,
          code: 'UNAUTHORIZED',
          message: 'Sesi berakhir.',
        );
        repo.backendSupportsV2 = false;
        expect(
          await ctrl.sendMessage('Lanjut', bearerToken: 'syn-token'),
          isFalse,
        );
        expect(
          await ctrl.sendMessage('Makanan 15k', bearerToken: 'syn-token'),
          isTrue,
        );
        expect(repo.sentEnvelopes.last['v'], 1);
      },
    );

    test(
      'Audit HIGH-06 & MEDIUM-01: in-flight status downgrade/upgrade reconciles committed context version and 401 on loadStatus resets capability',
      () async {
        final repo = _NegotiatingFakeAiRepository()..backendSupportsV2 = false;
        final container = ProviderContainer(
          overrides: [aiRepositoryProvider.overrideWithValue(repo)],
        );
        addTearDown(container.dispose);

        final ctrl = container.read(aiAssistantControllerProvider.notifier);

        // Race 1 (in-flight upgrade): Turn 1 starts at v1 while loadStatus upgrades to v2.
        final upgradeGate = Completer<void>();
        repo.postGate = upgradeGate;
        final t1Future = ctrl.sendMessage(
          'Makanan 15k',
          bearerToken: 'syn-token',
        );
        repo.backendSupportsV2 = true;
        await ctrl.loadStatus(bearerToken: 'syn-token');
        upgradeGate.complete();
        expect(await t1Future, isTrue);
        expect(repo.sentEnvelopes.last['v'], 1);

        // Next turn MUST automatically send reconciled v2 (not stuck on v1)!
        expect(
          await ctrl.sendMessage('Yang nasi aja', bearerToken: 'syn-token'),
          isTrue,
        );
        expect(repo.sentEnvelopes.last['v'], 2);

        // Race 2 (in-flight downgrade): Turn 3 starts at v2 while loadStatus downgrades to v1.
        final downgradeGate = Completer<void>();
        repo.postGate = downgradeGate;
        final t3Future = ctrl.sendMessage(
          'Yang pedas',
          bearerToken: 'syn-token',
        );
        repo.backendSupportsV2 = false;
        await ctrl.loadStatus(bearerToken: 'syn-token');
        downgradeGate.complete();
        // Server still responded with v2 for the in-flight request (respCtx was v2 since flag flipped after capture, or even if v2 came back):
        // Simulate server returning v2 before rollback finished -> commit MUST reconcile to v1 (clearing v2-only constraints)!
        await t3Future;
        expect(
          await ctrl.sendMessage('Makanan 15k', bearerToken: 'syn-token'),
          isTrue,
        );
        expect(
          repo.sentEnvelopes.last['v'],
          1,
          reason: 'MUST NEVER send stale v2 after status downgraded to v1!',
        );

        // MEDIUM-01: 401 on loadStatus resets v2 capability cache to v1!
        repo.backendSupportsV2 = true;
        await ctrl.loadStatus(bearerToken: 'syn-token');
        expect(
          await ctrl.sendMessage('Makanan 15k', bearerToken: 'syn-token'),
          isTrue,
        );
        expect(repo.sentEnvelopes.last['v'], 2);

        repo.nextStatusError = const KcApiException(
          statusCode: 401,
          code: 'UNAUTHORIZED',
          message: 'Sesi berakhir.',
        );
        repo.backendSupportsV2 = false;
        await ctrl.loadStatus(bearerToken: 'syn-token');
        expect(
          await ctrl.sendMessage('Makanan 15k', bearerToken: 'syn-token'),
          isTrue,
        );
        expect(repo.sentEnvelopes.last['v'], 1);
      },
    );
  });
}
