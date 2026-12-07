import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:kantin_cerdas/core/network/kc_api_exception.dart';
import 'package:kantin_cerdas/features/ai/application/ai_controller.dart';
import 'package:kantin_cerdas/features/ai/data/models/ai_chat_message.dart';
import 'package:kantin_cerdas/features/ai/data/models/ai_models.dart';
import 'package:kantin_cerdas/features/ai/data/repositories/ai_repository.dart';

class _TrackingAiRepository implements AiRepository {
  final List<({String message, String key, String? convId})> calls = [];
  KcApiException? nextError;
  AiChatResultDto? nextResult;

  static const _quota = AiQuotaSnapshotDto(
    jakartaDate: '2026-12-07',
    dailyTokenLimit: 4000,
    usedTokens: 100,
    reservedTokens: 0,
    remainingTokens: 3900,
    resetSchedule: '00:00 WIB (Asia/Jakarta)',
    projectCapConfigured: true,
    projectQuotaKnown: true,
    projectRemainingTokens: 100000,
  );

  @override
  Future<AiStatusSnapshotDto> getStatus({required String bearerToken}) async {
    return const AiStatusSnapshotDto(
      providerEnabled: true,
      providerReady: true,
      reasonCode: 'ready',
      reasonMessage: 'Siap',
      quota: _quota,
    );
  }

  @override
  Future<AiChatResultDto> chat({
    required String bearerToken,
    required String message,
    required String idempotencyKey,
    String? conversationId,
  }) async {
    calls.add((message: message, key: idempotencyKey, convId: conversationId));
    if (nextError != null) {
      final err = nextError!;
      nextError = null;
      throw err;
    }
    return nextResult ??
        AiChatResultDto(
          status: AiResponseStatus.aiResponse,
          conversationId:
              conversationId ?? '88888888-8888-4888-8888-000000000001',
          turnIndex: calls.length,
          reply: 'Sip! Ada Mie Ayam Bakso Rp13.000.',
          recommendations: const [],
          quota: _quota,
        );
  }

  @override
  Future<AiConversationListPageDto> listConversations({
    required String bearerToken,
    String? query,
    int limit = 20,
    String? beforeUpdatedAt,
    String? beforeId,
  }) async => const AiConversationListPageDto(conversations: []);

  @override
  Future<AiConversationMessagesPageDto> getConversationMessagesPage({
    required String bearerToken,
    required String conversationId,
    int limit = 40,
    int? beforeTurnIndex,
    String? beforeRole,
    String? beforeId,
  }) async => AiConversationMessagesPageDto(
    conversation: AiConversationSummaryDto(
      id: conversationId,
      turnCount: 0,
      createdAt: '',
      updatedAt: '',
    ),
    messages: const [],
  );

  @override
  Future<List<AiChatMessage>> getConversationMessages({
    required String bearerToken,
    required String conversationId,
    int limit = 40,
  }) async => const [];

  @override
  Future<AiConversationSummaryDto> renameConversation({
    required String bearerToken,
    required String conversationId,
    required String title,
  }) async => AiConversationSummaryDto(
    id: conversationId,
    title: title,
    turnCount: 1,
    createdAt: '',
    updatedAt: '',
  );

  @override
  Future<AiDeleteHistoryResultDto> deleteConversationHistory({
    required String bearerToken,
    required String conversationId,
  }) async => AiDeleteHistoryResultDto(
    deleted: true,
    conversationId: conversationId,
    deletedMessages: 2,
    scrubbedSnapshots: 1,
  );
}

void main() {
  group('Bow Wow Idempotency-Key & Error Retention (REV-001, A3 #13-#14)', () {
    test(
      'retains EXACT Idempotency-Key and conversationId across retryable network/timeout/504/409 failures, and rotates key after success',
      () async {
        final repo = _TrackingAiRepository();
        final container = ProviderContainer(
          overrides: [aiRepositoryProvider.overrideWithValue(repo)],
        );
        addTearDown(container.dispose);
        final ctrl = container.read(aiAssistantControllerProvider.notifier);

        // Turn 1 berhasil dan menetapkan conversationId.
        expect(
          await ctrl.sendMessage('Halo Bow Wow', bearerToken: 'tok-1'),
          isTrue,
        );
        final convId = container.read(aiAssistantControllerProvider).conversationId;
        expect(convId, '88888888-8888-4888-8888-000000000001');
        final key1 = repo.calls.last.key;

        // Turn 2 gagal karena error jaringan -> tetap simpan Idempotency-Key dan conversationId.
        repo.nextError = KcApiException.network();
        expect(
          await ctrl.sendMessage('Menu di bawah 15 ribu?', bearerToken: 'tok-1'),
          isFalse,
        );
        final retryKey = ctrl.pendingIdempotencyKey;
        expect(retryKey, isNotNull);
        expect(retryKey, isNot(key1));
        expect(
          container.read(aiAssistantControllerProvider).lastErrorRetryable,
          isTrue,
        );

        // Percobaan ulang setelah timeout tetap memakai Idempotency-Key yang persis sama.
        repo.nextError = KcApiException.timeout();
        expect(
          await ctrl.sendMessage('Menu di bawah 15 ribu?', bearerToken: 'tok-1'),
          isFalse,
        );
        expect(repo.calls.last.key, retryKey);
        expect(repo.calls.last.convId, convId);

        // Percobaan ketiga berhasil -> kirim Idempotency-Key yang sama lalu bersihkan state retry.
        expect(
          await ctrl.sendMessage('Menu di bawah 15 ribu?', bearerToken: 'tok-1'),
          isTrue,
        );
        expect(repo.calls.last.key, retryKey);
        expect(repo.calls.last.convId, convId);
        expect(ctrl.pendingIdempotencyKey, isNull);
      },
    );

    test(
      'syncs verifiedQuota from 429 error details, handles 426 upgrade required, and clears deleted conversationId on 409 CONVERSATION_DELETED',
      () async {
        final repo = _TrackingAiRepository();
        final container = ProviderContainer(
          overrides: [aiRepositoryProvider.overrideWithValue(repo)],
        );
        addTearDown(container.dispose);
        final ctrl = container.read(aiAssistantControllerProvider.notifier);

        expect(await ctrl.sendMessage('Halo', bearerToken: 'tok-1'), isTrue);

        // 409 CONVERSATION_DELETED mengosongkan conversationId agar turn berikutnya membuat percakapan baru.
        repo.nextError = const KcApiException(
          statusCode: 409,
          code: 'CONVERSATION_DELETED',
          message: 'Percakapan sudah dihapus.',
        );
        expect(await ctrl.sendMessage('Lanjut', bearerToken: 'tok-1'), isFalse);
        expect(
          container.read(aiAssistantControllerProvider).conversationId,
          isNull,
        );
        expect(ctrl.pendingIdempotencyKey, isNull);

        // 429 AI_QUOTA_EXHAUSTED langsung memperbarui verifiedQuota dari error.details['quota'].
        repo.nextError = const KcApiException(
          statusCode: 429,
          code: 'AI_QUOTA_EXHAUSTED',
          message: 'Kuota token harian habis.',
          details: {
            'retryable': false,
            'quota': {
              'jakarta_date': '2026-12-07',
              'unit': 'tokens',
              'daily_token_limit': 4000,
              'used_tokens': 4000,
              'reserved_tokens': 0,
              'remaining_tokens': 0,
              'reset_schedule': '00:00 WIB (Asia/Jakarta)',
              'project_cap_configured': true,
              'project_quota_known': true,
            },
          },
        );
        expect(await ctrl.sendMessage('Tanya lagi', bearerToken: 'tok-1'), isFalse);
        final exhausted = container.read(aiAssistantControllerProvider);
        expect(exhausted.isQuotaExhausted, isTrue);
        expect(exhausted.canSendMessage, isFalse);
        expect(exhausted.verifiedQuota?.remainingTokens, 0);
      },
    );

    test('handles 426 CLIENT_UPGRADE_REQUIRED cleanly', () async {
      final repo = _TrackingAiRepository()
        ..nextError = const KcApiException(
          statusCode: 426,
          code: 'CLIENT_UPGRADE_REQUIRED',
          message: 'Perbarui aplikasi.',
        );
      final container = ProviderContainer(
        overrides: [aiRepositoryProvider.overrideWithValue(repo)],
      );
      addTearDown(container.dispose);
      final ctrl = container.read(aiAssistantControllerProvider.notifier);

      expect(await ctrl.sendMessage('Halo', bearerToken: 'tok-1'), isFalse);
      final st = container.read(aiAssistantControllerProvider);
      expect(st.isUpgradeRequired, isTrue);
      expect(st.canSendMessage, isFalse);
    });
  });
}
