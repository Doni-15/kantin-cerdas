import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:kantin_cerdas/core/network/kc_api_exception.dart';
import 'package:kantin_cerdas/features/ai/application/ai_controller.dart';
import 'package:kantin_cerdas/features/ai/data/models/ai_conversation_context_dto.dart';
import 'package:kantin_cerdas/features/ai/data/models/ai_models.dart';
import 'package:kantin_cerdas/features/ai/data/repositories/ai_repository.dart';

import 'ai_conversation_context_test.dart';

class _TrackingAiRepository
    implements AiRepository, AiConversationalRepository {
  final List<AiConversationContextDto?> sentContexts = [];
  KcApiException? nextError;
  Object? nextRawException;
  AiChatResultDto? nextResult;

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
    return const AiStatusSnapshotDto(
      providerEnabled: true,
      providerReady: true,
      model: 'gemini-3.5-flash-lite',
      fallbackActive: false,
      reasonCode: 'ready',
      reasonMessage: 'Siap',
      quota: _quota,
    );
  }

  @override
  Future<AiChatResultDto> chat({
    required String bearerToken,
    required String message,
    int? maxBudget,
    bool? includeUnavailable,
  }) async {
    sentContexts.add(null);
    if (nextRawException != null) {
      final err = nextRawException!;
      nextRawException = null;
      throw err;
    }
    if (nextError != null) {
      final err = nextError!;
      nextError = null;
      throw err;
    }
    return nextResult!;
  }

  @override
  Future<AiChatResultDto> chatWithContext({
    required String bearerToken,
    required String message,
    int? maxBudget,
    bool? includeUnavailable,
    required AiConversationContextDto context,
  }) async {
    sentContexts.add(context);
    if (nextRawException != null) {
      final err = nextRawException!;
      nextRawException = null;
      throw err;
    }
    if (nextError != null) {
      final err = nextError!;
      nextError = null;
      throw err;
    }
    return nextResult!;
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

AiChatResultDto _catalogTurnResult(String id) => AiChatResultDto(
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
  quota: _TrackingAiRepository._quota,
  providerEnabled: true,
  providerModel: 'gemini-3.5-flash-lite',
  appliedMaxBudget: 15000,
  conversationContext: AiConversationContextDto.tryFromJson(
    catalogEnvelope([id], presented: 1),
  ),
);

void main() {
  group('Wave 0 — F-15 Flutter Transient Error Context Retention', () {
    test(
      'retains confirmed conversation context across transient network/timeout/5xx errors',
      () async {
        final repo = _TrackingAiRepository();
        final container = ProviderContainer(
          overrides: [aiRepositoryProvider.overrideWithValue(repo)],
        );
        addTearDown(container.dispose);

        final controller = container.read(
          aiAssistantControllerProvider.notifier,
        );
        final id = testId(1);
        repo.nextResult = _catalogTurnResult(id);

        final ok1 = await controller.sendMessage(
          'Makanan maksimal Rp15.000',
          bearerToken: 'synthetic-token',
        );
        expect(ok1, isTrue);

        // Transient network error MUST NOT wipe prior confirmed context.
        repo.nextError = KcApiException.network();
        final failedNet = await controller.sendMessage(
          'Yang pertama harganya berapa?',
          bearerToken: 'synthetic-token',
        );
        expect(failedNet, isFalse);

        // Retry MUST carry prior confirmed context!
        repo.nextResult = _catalogTurnResult(id);
        final okRetry = await controller.sendMessage(
          'Yang pertama harganya berapa?',
          bearerToken: 'synthetic-token',
        );
        expect(okRetry, isTrue);
        expect(repo.sentContexts.last?.topic, AiConversationTopic.catalog);
        expect(repo.sentContexts.last?.refs, [id]);

        // Transient timeout and HTTP 500 MUST ALSO retain confirmed context.
        repo.nextError = KcApiException.timeout();
        expect(
          await controller.sendMessage(
            'Ada yang lebih murah?',
            bearerToken: 'synthetic-token',
          ),
          isFalse,
        );
        repo.nextError = KcApiException.invalidResponse(statusCode: 500);
        expect(
          await controller.sendMessage(
            'Ada yang lebih murah?',
            bearerToken: 'synthetic-token',
          ),
          isFalse,
        );
        repo.nextResult = _catalogTurnResult(id);
        expect(
          await controller.sendMessage(
            'Ada yang lebih murah?',
            bearerToken: 'synthetic-token',
          ),
          isTrue,
        );
        expect(repo.sentContexts.last?.topic, AiConversationTopic.catalog);
        expect(repo.sentContexts.last?.refs, [id]);
      },
    );

    test(
      'still clears conversation context on 401 unauthorized and 400 INVALID_INPUT',
      () async {
        for (final error in [
          const KcApiException(
            statusCode: 401,
            code: 'UNAUTHORIZED',
            message: 'Sesi habis',
          ),
          const KcApiException(
            statusCode: 400,
            code: 'INVALID_INPUT',
            message: 'Konteks percakapan tidak valid.',
          ),
          const KcApiException(
            statusCode: 413,
            code: 'PAYLOAD_TOO_LARGE',
            message: 'Payload terlalu besar.',
          ),
          const KcApiException(
            statusCode: 422,
            code: 'UNPROCESSABLE_ENTITY',
            message: 'Input tidak dapat diproses.',
          ),
        ]) {
          final repo = _TrackingAiRepository();
          final container = ProviderContainer(
            overrides: [aiRepositoryProvider.overrideWithValue(repo)],
          );
          addTearDown(container.dispose);

          final controller = container.read(
            aiAssistantControllerProvider.notifier,
          );
          final id = testId(1);
          repo.nextResult = _catalogTurnResult(id);

          expect(
            await controller.sendMessage(
              'Makanan maksimal Rp15.000',
              bearerToken: 'synthetic-token',
            ),
            isTrue,
          );

          repo.nextError = error;
          expect(
            await controller.sendMessage(
              'Lanjut',
              bearerToken: 'synthetic-token',
            ),
            isFalse,
          );

          repo.nextResult = _catalogTurnResult(id);
          expect(
            await controller.sendMessage(
              'Coba lagi',
              bearerToken: 'synthetic-token',
            ),
            isTrue,
          );
          expect(
            repo.sentContexts.last?.topic,
            isNull,
            reason: 'Must clear context on ${error.statusCode} ${error.code}',
          );
        }

        // Audit #7: unexpected non-KcApiException (e.g. FormatException) MUST fail closed and clear context.
        final repo = _TrackingAiRepository();
        final container = ProviderContainer(
          overrides: [aiRepositoryProvider.overrideWithValue(repo)],
        );
        addTearDown(container.dispose);
        final controller = container.read(
          aiAssistantControllerProvider.notifier,
        );
        final id = testId(1);
        repo.nextResult = _catalogTurnResult(id);
        expect(
          await controller.sendMessage(
            'Makanan maksimal Rp15.000',
            bearerToken: 'synthetic-token',
          ),
          isTrue,
        );
        repo.nextRawException = const FormatException('Corrupt JSON');
        expect(
          await controller.sendMessage(
            'Lanjut',
            bearerToken: 'synthetic-token',
          ),
          isFalse,
        );
        repo.nextResult = _catalogTurnResult(id);
        expect(
          await controller.sendMessage(
            'Coba lagi',
            bearerToken: 'synthetic-token',
          ),
          isTrue,
        );
        expect(repo.sentContexts.last?.topic, isNull);
      },
    );
  });
}
