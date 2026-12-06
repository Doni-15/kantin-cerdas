import 'dart:async';

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:kantin_cerdas/core/config/app_config.dart';
import 'package:kantin_cerdas/core/network/kc_api_exception.dart';
import 'package:kantin_cerdas/core/router/kc_role_router.dart';
import 'package:kantin_cerdas/core/session/kc_session_epoch.dart';
import 'package:kantin_cerdas/features/ai/application/ai_controller.dart';
import 'package:kantin_cerdas/features/ai/data/models/ai_conversation_context_dto.dart';
import 'package:kantin_cerdas/features/ai/data/models/ai_models.dart';
import 'package:kantin_cerdas/features/ai/data/repositories/ai_repository.dart';

import 'ai_conversation_context_test.dart';

class _V3MatrixFakeRepository
    implements AiRepository, AiConversationalRepository {
  /// Highest protocol version supported by the simulated backend (`1`, `2`, `3`).
  int backendMaxVersion = 3;
  bool returnV2OnlyConstraints = true;
  int statusCalls = 0;
  int postCalls = 0;
  final List<Map<String, Object?>> sentEnvelopes = [];
  KcApiException? nextPostError;
  KcApiException? nextStatusError;
  Completer<void>? postGate;
  Completer<void>? statusGate;

  static const _quota = AiQuotaSnapshotDto(
    jakartaDate: '2026-12-06',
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
    final admittedMaxVersion = backendMaxVersion;
    if (statusGate != null) {
      final gate = statusGate!;
      statusGate = null;
      await gate.future;
    }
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
        'jakarta_date': '2026-12-06',
        'daily_limit': 10,
        'used_today': 0,
        'remaining_today': 10,
        'reset_schedule': '00:00 WIB',
        'project_cap_configured': true,
        'project_quota_known': true,
        'project_remaining_today': 450,
      },
      if (admittedMaxVersion >= 2)
        'conversation_context_capabilities': {
          'supported_versions': [
            for (var v = 1; v <= admittedMaxVersion; v++) v,
          ],
          'preferred_version': admittedMaxVersion,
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
    final admittedMaxVersion = backendMaxVersion;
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
    final sentV = wire['v'] as int;
    if (sentV > admittedMaxVersion) {
      throw const KcApiException(
        statusCode: 400,
        code: 'INVALID_INPUT',
        message: 'Konteks percakapan tidak valid.',
      );
    }
    final id = testId(1);
    final Map<String, Object?> respCtx;
    if (sentV == 3) {
      respCtx = {
        'v': 3,
        'state': {
          'topic': 'catalog',
          'last_active_at_ms': 1760000000000,
          'safety_scope': false,
          'pending': 'none',
          'mode': 'recommendation',
          'filters': {
            'keyword': '',
            'category': 'makanan',
            'stall_name': null,
            'exact_name': null,
            'min_price': returnV2OnlyConstraints ? 10000 : null,
            'max_price': 15000,
            'exclude_terms': returnV2OnlyConstraints ? ['siomay'] : <String>[],
            'sort': 'price_asc',
            'extreme': false,
            'availability_mode': 'orderable_only',
            'requested_count': null,
          },
          'preferences': ['taste'],
          'preference_traits': ['berkuah', 'hangat'],
          'refs': [id],
          'presented': 1,
          'focus': null,
        },
      };
    } else if (sentV == 2) {
      respCtx = {
        'v': 2,
        'state': {
          'topic': 'catalog',
          'last_active_at_ms': 1760000000000,
          'safety_scope': false,
          'pending': 'none',
          'mode': 'recommendation',
          'filters': {
            'keyword': '',
            'category': 'makanan',
            'stall_name': null,
            'exact_name': null,
            'min_price': returnV2OnlyConstraints ? 10000 : null,
            'max_price': 15000,
            'exclude_terms': returnV2OnlyConstraints ? ['siomay'] : <String>[],
            'sort': 'price_asc',
            'extreme': false,
            'availability_mode': 'orderable_only',
            'requested_count': null,
          },
          'preferences': ['taste'],
          'refs': [id],
          'presented': 1,
          'focus': null,
        },
      };
    } else {
      respCtx = catalogEnvelope([id], presented: 1);
    }

    return AiChatResultDto(
      status: AiResponseStatus.aiResponse,
      reply: 'Ada pilihan terverifikasi.',
      recommendations: [
        AiMenuRecommendationDto(
          id: id,
          name: 'Soto Ayam',
          description: 'Soto ayam kuah hangat',
          category: 'Makanan Utama',
          price: 14000,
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
      fallbackUsed: false,
      fallbackReason: null,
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

class _EnvNotifier extends Notifier<String> {
  @override
  String build() => 'https://v3-backend.example.invalid/v1';

  void setUrl(String next) => state = next;
}

final _envProvider = NotifierProvider<_EnvNotifier, String>(_EnvNotifier.new);

void main() {
  group('R03 / Correction D — Flutter v1/v2/v3 Capability Matrix & Rollback', () {
    test(
      'v3 client negotiates v3, persists preference_traits, and preserves v2 hard constraints on v3 -> v2 rollback with 0 POST auto-retry',
      () async {
        final repo = _V3MatrixFakeRepository()
          ..backendMaxVersion = 3
          ..returnV2OnlyConstraints = true;
        final container = ProviderContainer(
          overrides: [aiRepositoryProvider.overrideWithValue(repo)],
        );
        addTearDown(container.dispose);

        final ctrl = container.read(aiAssistantControllerProvider.notifier);

        // Before capability check: defaults safely to v1
        expect(
          await ctrl.sendMessage('Makanan 15rb', bearerToken: 'syn-tok'),
          isTrue,
        );
        expect(repo.sentEnvelopes.last['v'], 1);

        // Zero-quota status refresh confirms v3 capability
        await ctrl.loadStatus(bearerToken: 'syn-tok');
        expect(repo.statusCalls, 1);

        // Turn 2 sends v3; backend returns v3 with min_price=10k, exclude=['siomay'], preference_traits=['berkuah','hangat']
        expect(
          await ctrl.sendMessage(
            'Makanan berkuah hangat 10rb-15rb selain siomay',
            bearerToken: 'syn-tok',
          ),
          isTrue,
        );
        expect(repo.sentEnvelopes.last['v'], 3);

        // Turn 3 echoes v3 with preference_traits=['berkuah','hangat']
        expect(
          await ctrl.sendMessage('Kalau jadi 20rb?', bearerToken: 'syn-tok'),
          isTrue,
        );
        expect(repo.sentEnvelopes.last['v'], 3);
        expect((repo.sentEnvelopes.last['state'] as Map)['preference_traits'], [
          'berkuah',
          'hangat',
        ]);

        // BACKEND ROLLS BACK v3 -> v2: next POST gets 400 INVALID_INPUT!
        repo.backendMaxVersion = 2;
        final postsBefore = repo.postCalls;
        expect(
          await ctrl.sendMessage('Lanjut', bearerToken: 'syn-tok'),
          isFalse,
        );
        expect(
          repo.postCalls,
          postsBefore + 1,
          reason: 'Zero automatic POST retry allowed!',
        );

        // Subsequent user-initiated turn negotiates v2 AND preserves min_price=10000 & exclude_terms=['siomay']!
        expect(
          await ctrl.sendMessage('Lanjut lagi', bearerToken: 'syn-tok'),
          isTrue,
        );
        final downgradedWire = repo.sentEnvelopes.last;
        expect(downgradedWire['v'], 2);
        final state = downgradedWire['state'] as Map;
        expect(state.containsKey('preference_traits'), isFalse);
        final filters = state['filters'] as Map;
        expect(filters['min_price'], 10000);
        expect(filters['max_price'], 15000);
        expect(filters['exclude_terms'], ['siomay']);
      },
    );

    test(
      'ordinary HTTP 400 on v3 backend does NOT falsely downgrade protocol version to v1, while clearing rejected context with 0 auto-retry',
      () async {
        final repo = _V3MatrixFakeRepository()..backendMaxVersion = 3;
        final container = ProviderContainer(
          overrides: [aiRepositoryProvider.overrideWithValue(repo)],
        );
        addTearDown(container.dispose);

        final ctrl = container.read(aiAssistantControllerProvider.notifier);
        await ctrl.loadStatus(bearerToken: 'syn-tok');
        expect(
          await ctrl.sendMessage('Makanan 15rb', bearerToken: 'syn-tok'),
          isTrue,
        );
        expect(repo.sentEnvelopes.last['v'], 3);

        // Ordinary 400 INVALID_INPUT (backend STILL supports v3!)
        repo.nextPostError = const KcApiException(
          statusCode: 400,
          code: 'INVALID_INPUT',
          message: 'Pesan terlalu panjang.',
        );
        final postsBefore = repo.postCalls;
        expect(
          await ctrl.sendMessage('Pesan invalid', bearerToken: 'syn-tok'),
          isFalse,
        );
        expect(repo.postCalls, postsBefore + 1);

        // Next turn MUST STILL use v3 (not falsely pinned to v1!), with rejected context cleared!
        expect(
          await ctrl.sendMessage('Makanan 15rb', bearerToken: 'syn-tok'),
          isTrue,
        );
        expect(repo.sentEnvelopes.last, {'v': 3, 'state': null});
      },
    );

    test(
      'rollback v3 -> v1 preserves representable max_price when no v2-only constraints exist, and fails closed with user notice when min_price/exclude exist',
      () async {
        // Case A: Only v1-representable constraints (max_price=15000) -> preserved on v3 -> v1 rollback!
        final repoA = _V3MatrixFakeRepository()
          ..backendMaxVersion = 3
          ..returnV2OnlyConstraints = false;
        final containerA = ProviderContainer(
          overrides: [aiRepositoryProvider.overrideWithValue(repoA)],
        );
        addTearDown(containerA.dispose);
        final ctrlA = containerA.read(aiAssistantControllerProvider.notifier);
        await ctrlA.loadStatus(bearerToken: 'syn-tok');
        expect(
          await ctrlA.sendMessage('Makanan 15rb', bearerToken: 'syn-tok'),
          isTrue,
        );
        repoA.backendMaxVersion = 1;
        expect(
          await ctrlA.sendMessage('Lanjut', bearerToken: 'syn-tok'),
          isFalse,
        );
        expect(
          await ctrlA.sendMessage('Lanjut lagi', bearerToken: 'syn-tok'),
          isTrue,
        );
        expect(repoA.sentEnvelopes.last['v'], 1);
        final stateA = repoA.sentEnvelopes.last['state'] as Map?;
        expect(stateA, isNotNull);
        expect((stateA!['filters'] as Map)['max_price'], 15000);

        // Case B: Unrepresentable v2-only constraints (min_price=10000, exclude=['siomay']) -> FAIL CLOSED + notice!
        final repoB = _V3MatrixFakeRepository()
          ..backendMaxVersion = 3
          ..returnV2OnlyConstraints = true;
        final containerB = ProviderContainer(
          overrides: [aiRepositoryProvider.overrideWithValue(repoB)],
        );
        addTearDown(containerB.dispose);
        final ctrlB = containerB.read(aiAssistantControllerProvider.notifier);
        await ctrlB.loadStatus(bearerToken: 'syn-tok');
        expect(
          await ctrlB.sendMessage(
            'Makanan 10rb-15rb selain siomay',
            bearerToken: 'syn-tok',
          ),
          isTrue,
        );
        repoB.backendMaxVersion = 1;
        expect(
          await ctrlB.sendMessage('Lanjut', bearerToken: 'syn-tok'),
          isFalse,
        );
        final post400Notice = containerB
            .read(aiAssistantControllerProvider)
            .errorMessage;
        expect(post400Notice, isNotNull);
        expect(post400Notice!.toLowerCase(), contains('filter lanjutan'));
        expect(
          await ctrlB.sendMessage('Lanjut lagi', bearerToken: 'syn-tok'),
          isTrue,
        );
        expect(repoB.sentEnvelopes.last, {'v': 1, 'state': null});

        // Also test direct status-refresh downgrade notice when v3 -> v1 fails closed
        repoB.backendMaxVersion = 3;
        await ctrlB.loadStatus(bearerToken: 'syn-tok');
        expect(
          await ctrlB.sendMessage('Makanan 10rb-15rb', bearerToken: 'syn-tok'),
          isTrue,
        );
        repoB.backendMaxVersion = 1;
        await ctrlB.loadStatus(bearerToken: 'syn-tok');
        final errNotice = containerB
            .read(aiAssistantControllerProvider)
            .errorMessage;
        expect(errNotice, isNotNull);
        expect(errNotice!.toLowerCase(), contains('filter lanjutan'));
      },
    );

    test(
      'status refresh failure after 400 fails closed, and account/epoch/env/owner-mode switch + clearHistory reset context cleanly',
      () async {
        final repo = _V3MatrixFakeRepository()..backendMaxVersion = 3;
        final container = ProviderContainer(
          overrides: [
            aiRepositoryProvider.overrideWithValue(repo),
            kcAppConfigProvider.overrideWith(
              (ref) => KcAppConfig(
                apiBaseUrl: ref.watch(_envProvider),
                supabaseUrl: 'https://supabase.example.invalid',
                authGoogleEnabled: false,
              ),
            ),
          ],
        );
        addTearDown(container.dispose);

        final ctrl = container.read(aiAssistantControllerProvider.notifier);
        await ctrl.loadStatus(bearerToken: 'syn-tok');
        expect(
          await ctrl.sendMessage('Makanan 15rb', bearerToken: 'syn-tok'),
          isTrue,
        );

        // Status refresh fails after 400 -> fails closed (context cleared, no loop!)
        repo.nextPostError = const KcApiException(
          statusCode: 400,
          code: 'INVALID_INPUT',
          message: 'Invalid',
        );
        repo.nextStatusError = KcApiException.network();
        expect(
          await ctrl.sendMessage('Lanjut', bearerToken: 'syn-tok'),
          isFalse,
        );
        expect(
          await ctrl.sendMessage('Makanan 15rb', bearerToken: 'syn-tok'),
          isTrue,
        );
        expect(repo.sentEnvelopes.last['state'], isNull);

        // clearHistory clears active state while keeping negotiated v3
        await ctrl.clearHistory();
        expect(
          await ctrl.sendMessage('Makanan 15rb', bearerToken: 'syn-tok'),
          isTrue,
        );
        expect(repo.sentEnvelopes.last, {'v': 3, 'state': null});

        // Owner-mode toggle invalidates capability cache back to v1
        container
            .read(kcOwnerInCustomerModeProvider.notifier)
            .enterCustomerMode();
        expect(
          await ctrl.sendMessage('Makanan 15rb', bearerToken: 'syn-tok'),
          isTrue,
        );
        expect(repo.sentEnvelopes.last['v'], 1);

        // Re-confirm v3, then epoch invalidation (logout/account switch) resets capability back to v1
        await ctrl.loadStatus(bearerToken: 'syn-tok');
        expect(
          await ctrl.sendMessage('Makanan 15rb', bearerToken: 'syn-tok'),
          isTrue,
        );
        expect(repo.sentEnvelopes.last['v'], 3);
        container
            .read(kcSessionEpochProvider)
            .invalidate(nextAccountId: 'acct-b');
        expect(
          await ctrl.sendMessage('Makanan 15rb', bearerToken: 'syn-tok'),
          isTrue,
        );
        expect(repo.sentEnvelopes.last['v'], 1);

        // Re-confirm v3, then environment switch resets capability back to v1
        await ctrl.loadStatus(bearerToken: 'syn-tok');
        expect(
          await ctrl.sendMessage('Makanan 15rb', bearerToken: 'syn-tok'),
          isTrue,
        );
        expect(repo.sentEnvelopes.last['v'], 3);
        repo.backendMaxVersion = 1;
        container
            .read(_envProvider.notifier)
            .setUrl('https://legacy-v1.example.invalid/v1');
        expect(
          await ctrl.sendMessage('Makanan 15rb', bearerToken: 'syn-tok'),
          isTrue,
        );
        expect(repo.sentEnvelopes.last['v'], 1);
      },
    );

    test(
      'in-flight status race (v1 -> v3 upgrade and v3 -> v2 downgrade) reconciles committed context cleanly',
      () async {
        final repo = _V3MatrixFakeRepository()..backendMaxVersion = 1;
        final container = ProviderContainer(
          overrides: [aiRepositoryProvider.overrideWithValue(repo)],
        );
        addTearDown(container.dispose);

        final ctrl = container.read(aiAssistantControllerProvider.notifier);

        // In-flight upgrade v1 -> v3 while POST is pending
        final gate1 = Completer<void>();
        repo.postGate = gate1;
        final f1 = ctrl.sendMessage('Makanan 15rb', bearerToken: 'syn-tok');
        repo.backendMaxVersion = 3;
        await ctrl.loadStatus(bearerToken: 'syn-tok');
        gate1.complete();
        expect(await f1, isTrue);
        expect(repo.sentEnvelopes.last['v'], 1);

        // Next turn MUST send reconciled v3!
        expect(
          await ctrl.sendMessage('Yang berkuah', bearerToken: 'syn-tok'),
          isTrue,
        );
        expect(repo.sentEnvelopes.last['v'], 3);

        // In-flight downgrade v3 -> v2 while POST is pending -> preserves v2 hard constraints!
        final gate2 = Completer<void>();
        repo.postGate = gate2;
        final f2 = ctrl.sendMessage('Lanjut', bearerToken: 'syn-tok');
        repo.backendMaxVersion = 2;
        await ctrl.loadStatus(bearerToken: 'syn-tok');
        gate2.complete();
        expect(await f2, isTrue);

        expect(
          await ctrl.sendMessage('Lanjut lagi', bearerToken: 'syn-tok'),
          isTrue,
        );
        expect(repo.sentEnvelopes.last['v'], 2);
        expect(
          ((repo.sentEnvelopes.last['state'] as Map)['filters']
              as Map)['min_price'],
          10000,
        );
      },
    );

    test(
      'strict v1/v2/v3 DTO validation rejects invalid preference_traits, duplicates, >6 items, and cross-version field mixing',
      () {
        final validV3 = AiConversationContextDto.tryFromJson({
          'v': 3,
          'state': {
            'topic': 'catalog',
            'last_active_at_ms': 1760000000000,
            'safety_scope': false,
            'pending': 'none',
            'mode': 'recommendation',
            'filters': {
              'keyword': '',
              'category': 'makanan',
              'stall_name': null,
              'exact_name': null,
              'min_price': 10000,
              'max_price': 15000,
              'exclude_terms': ['siomay'],
              'sort': 'price_asc',
              'extreme': false,
              'availability_mode': 'orderable_only',
              'requested_count': null,
            },
            'preferences': ['taste'],
            'preference_traits': ['berkuah', 'hangat'],
            'refs': [testId(1)],
            'presented': 1,
            'focus': null,
          },
        });
        expect(validV3, isNotNull);
        expect(validV3!.version, 3);
        expect(validV3.hasV2OnlyConstraints, isTrue);

        // Downgrade v3 -> v2 succeeds keeping min_price & exclude_terms
        final asV2 = validV3.downgradeToVersion(2);
        expect(asV2, isNotNull);
        expect(asV2!.version, 2);
        expect(
          (asV2.toJson()['state'] as Map).containsKey('preference_traits'),
          isFalse,
        );
        expect(
          ((asV2.toJson()['state'] as Map)['filters'] as Map)['min_price'],
          10000,
        );

        // Downgrade v3 -> v1 fails closed because min_price & exclude_terms exist
        expect(validV3.downgradeToVersion(1), isNull);

        // v2 MUST reject preference_traits key
        expect(
          AiConversationContextDto.tryFromJson({
            'v': 2,
            'state': {
              ...(asV2.toJson()['state'] as Map),
              'preference_traits': ['berkuah'],
            },
          }),
          isNull,
        );

        // v3 MUST reject unknown/injection traits, duplicates, and >6 traits
        final baseState = validV3.toJson()['state'] as Map<String, Object?>;
        expect(
          AiConversationContextDto.tryFromJson({
            'v': 3,
            'state': {
              ...baseState,
              'preference_traits': ['allergen_free'],
            },
          }),
          isNull,
        );
        expect(
          AiConversationContextDto.tryFromJson({
            'v': 3,
            'state': {
              ...baseState,
              'preference_traits': ['berkuah', 'berkuah'],
            },
          }),
          isNull,
        );
        expect(
          AiConversationContextDto.tryFromJson({
            'v': 3,
            'state': {
              ...baseState,
              'preference_traits': [
                'berkuah',
                'hangat',
                'gurih',
                'pedas',
                'manis',
                'renyah',
                'hemat',
              ],
            },
          }),
          isNull,
        );
      },
    );

    test(
      'Audit H3: pre-400 in-flight loadStatus does NOT steal rollback check, and rapid resend during unrepresentable v3 -> v1 downgrade preserves notice without firing unfiltered POST',
      () async {
        // Part 1: Pre-400 in-flight status (F1 returning stale v3) MUST NOT consume rollback check!
        final repo1 = _V3MatrixFakeRepository()
          ..backendMaxVersion = 3
          ..returnV2OnlyConstraints = true;
        final container1 = ProviderContainer(
          overrides: [aiRepositoryProvider.overrideWithValue(repo1)],
        );
        addTearDown(container1.dispose);
        final ctrl1 = container1.read(aiAssistantControllerProvider.notifier);
        await ctrl1.loadStatus(bearerToken: 'syn-tok');
        expect(
          await ctrl1.sendMessage('Makanan 10rb-15rb', bearerToken: 'syn-tok'),
          isTrue,
        );

        // Start a routine pre-rollback loadStatus (F1) paused at statusGate
        // (F1 already captured admittedMaxVersion == 3 before pausing!)
        final f1Gate = Completer<void>();
        repo1.statusGate = f1Gate;
        final f1Future = ctrl1.loadStatus(bearerToken: 'syn-tok');

        // Backend rolls back v3 -> v2 while F1 is still in flight; POST hits 400
        // and awaits F1 followed by fresh post-400 status refresh F2!
        repo1.backendMaxVersion = 2;
        final post400Future = ctrl1.sendMessage(
          'Lanjut',
          bearerToken: 'syn-tok',
        );
        // Complete F1 (returns stale v3 with reqId < minStatusReqSeq -> ignored!).
        f1Gate.complete();
        await f1Future;
        expect(await post400Future, isFalse);

        // Next user send MUST use downgraded v2 keeping min_price=10000!
        expect(
          await ctrl1.sendMessage('Lanjut lagi', bearerToken: 'syn-tok'),
          isTrue,
        );
        final downgradedWire = repo1.sentEnvelopes.last;
        expect(downgradedWire['v'], 2);
        expect(
          ((downgradedWire['state'] as Map)['filters'] as Map)['min_price'],
          10000,
        );

        // Part 2: Rapid resend while v3 -> v1 unrepresentable downgrade status refresh is in flight
        // MUST reject concurrent resend (isSending locked), keep notice visible, and NOT fire unfiltered POST!
        final repo2 = _V3MatrixFakeRepository()
          ..backendMaxVersion = 3
          ..returnV2OnlyConstraints = true;
        final container2 = ProviderContainer(
          overrides: [aiRepositoryProvider.overrideWithValue(repo2)],
        );
        addTearDown(container2.dispose);
        final ctrl2 = container2.read(aiAssistantControllerProvider.notifier);
        await ctrl2.loadStatus(bearerToken: 'syn-tok');
        expect(
          await ctrl2.sendMessage('Makanan 10rb-15rb', bearerToken: 'syn-tok'),
          isTrue,
        );

        // Backend rolls back v3 -> v1; gate status refresh so user taps Send while refresh is in flight
        repo2.backendMaxVersion = 1;
        final rollbackStatusGate = Completer<void>();
        repo2.statusGate = rollbackStatusGate;
        final first400Future = ctrl2.sendMessage(
          'Lanjut',
          bearerToken: 'syn-tok',
        );
        await Future<void>.delayed(Duration.zero);
        final postsBeforeRapidTap = repo2.postCalls;
        expect(
          await ctrl2.sendMessage('Lanjut cepat', bearerToken: 'syn-tok'),
          isFalse,
          reason:
              'Rapid resend while rollback status verification is in flight MUST be rejected!',
        );
        expect(
          repo2.postCalls,
          postsBeforeRapidTap,
          reason: 'Zero unfiltered POST dispatched!',
        );
        rollbackStatusGate.complete();
        expect(await first400Future, isFalse);
        final notice = container2
            .read(aiAssistantControllerProvider)
            .errorMessage;
        expect(notice, isNotNull);
        expect(notice!.toLowerCase(), contains('filter lanjutan'));
        // After notice is shown, user-initiated fresh turn sends clean v1 null context
        expect(
          await ctrl2.sendMessage('Makanan 15rb', bearerToken: 'syn-tok'),
          isTrue,
        );
        expect(repo2.sentEnvelopes.last, {'v': 1, 'state': null});
      },
    );
  });
}
