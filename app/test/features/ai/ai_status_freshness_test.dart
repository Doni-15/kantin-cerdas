import 'dart:async';

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:kantin_cerdas/core/network/kc_api_exception.dart';
import 'package:kantin_cerdas/core/session/kc_session_epoch.dart';
import 'package:kantin_cerdas/features/ai/application/ai_controller.dart';
import 'package:kantin_cerdas/features/ai/application/ai_state.dart';
import 'package:kantin_cerdas/features/ai/data/repositories/ai_repository.dart';

AiQuotaSnapshotDto quota(String day, int usedTokens) => AiQuotaSnapshotDto(
  jakartaDate: day,
  dailyTokenLimit: 4000,
  usedTokens: usedTokens,
  reservedTokens: 0,
  remainingTokens: (4000 - usedTokens).clamp(0, 4000),
  resetSchedule: '00:00 WIB (Asia/Jakarta)',
  projectCapConfigured: true,
  projectQuotaKnown: true,
  projectRemainingTokens: 100000,
);

AiStatusSnapshotDto status(String day, int usedTokens) => AiStatusSnapshotDto(
  providerEnabled: true,
  providerReady: true,
  reasonCode: 'ready',
  reasonMessage: 'Bow Wow siap digunakan.',
  quota: quota(day, usedTokens),
);

class _StatusRepo implements AiRepository {
  late Future<AiStatusSnapshotDto> Function() respondStatus;
  late Future<AiChatResultDto> Function() respondChat;
  final statusTokens = <String>[];
  int chatCalls = 0;

  @override
  Future<AiStatusSnapshotDto> getStatus({required String bearerToken}) {
    statusTokens.add(bearerToken);
    return respondStatus();
  }

  @override
  Future<AiChatResultDto> chat({
    required String bearerToken,
    required String message,
    required String idempotencyKey,
    String? conversationId,
  }) {
    chatCalls++;
    return respondChat();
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
    deletedMessages: 0,
    scrubbedSnapshots: 0,
  );
}

AiChatResultDto reply(String day, int usedTokens) => AiChatResultDto(
  status: AiResponseStatus.aiResponse,
  conversationId: '88888888-8888-4888-8888-000000000001',
  turnIndex: 1,
  reply: 'Verified Bow Wow result',
  recommendations: const [],
  quota: quota(day, usedTokens),
);

void main() {
  late DateTime now;
  late _StatusRepo repo;
  late KcSessionEpoch epoch;
  late ProviderContainer container;
  const day = '2026-12-07';
  const nextDay = '2026-12-08';

  setUp(() {
    now = DateTime.utc(2026, 12, 7, 16, 59, 50); // 23:59:50 WIB
    repo = _StatusRepo();
    epoch = KcSessionEpoch()..beginSession('fixture-a');
    container = ProviderContainer(
      overrides: [
        aiRepositoryProvider.overrideWithValue(repo),
        kcSessionEpochProvider.overrideWithValue(epoch),
        aiStatusClockProvider.overrideWithValue(() => now),
      ],
    );
    addTearDown(container.dispose);
  });

  test(
    'same day fresh, WIB midnight rollover and TTL expiry exact request counts',
    () async {
      repo.respondStatus = () async => status(day, 200);
      final controller = container.read(aiAssistantControllerProvider.notifier);
      await controller.ensureStatusLoaded(bearerToken: 'fixture-a');
      now = now.add(const Duration(seconds: 5));
      await controller.ensureStatusLoaded(bearerToken: 'fixture-a');
      expect(repo.statusTokens, ['fixture-a']);
      now = now.add(const Duration(seconds: 5)); // 00:00:00 WIB, TTL still fresh
      repo.respondStatus = () async => status(nextDay, 0);
      await controller.ensureStatusLoaded(bearerToken: 'fixture-a');
      expect(repo.statusTokens, ['fixture-a', 'fixture-a']);
      expect(
        container.read(aiAssistantControllerProvider).verifiedQuota?.jakartaDate,
        nextDay,
      );
      expect(
        container.read(aiAssistantControllerProvider).verifiedQuota?.remainingTokens,
        4000,
      );
      now = now.add(const Duration(seconds: 60));
      await controller.ensureStatusLoaded(bearerToken: 'fixture-a');
      expect(repo.statusTokens, ['fixture-a', 'fixture-a', 'fixture-a']);
    },
  );

  test(
    'coalesces status and protects chat token quota from late stale status response',
    () async {
      final pending = Completer<AiStatusSnapshotDto>();
      repo.respondStatus = () => pending.future;
      repo.respondChat = () async => reply(day, 400);
      final controller = container.read(aiAssistantControllerProvider.notifier);
      final load = controller.loadStatus(bearerToken: 'fixture-a');
      final duplicate = controller.ensureStatusLoaded(bearerToken: 'fixture-a');
      expect(repo.statusTokens, ['fixture-a']);
      expect(
        await controller.sendMessage('query', bearerToken: 'fixture-a'),
        isTrue,
      );
      pending.complete(status(day, 300));
      await Future.wait([load, duplicate]);
      expect(
        container.read(aiAssistantControllerProvider).verifiedQuota?.usedTokens,
        400,
      );
      repo.respondStatus = () async => status('2026-12-06', 900);
      await controller.loadStatus(bearerToken: 'fixture-a');
      expect(
        container.read(aiAssistantControllerProvider).verifiedQuota?.jakartaDate,
        day,
      );
      expect(
        container.read(aiAssistantControllerProvider).verifiedQuota?.usedTokens,
        400,
      );
    },
  );

  test(
    'uncertain delivery verifies status using original session token without auto-replaying chat',
    () async {
      final pending = Completer<AiStatusSnapshotDto>();
      final verified = Completer<AiStatusSnapshotDto>();
      repo.respondStatus = () =>
          repo.statusTokens.length == 1 ? pending.future : verified.future;
      repo.respondChat = () async => throw KcApiException.timeout();
      final controller = container.read(aiAssistantControllerProvider.notifier);
      final initial = controller.loadStatus(bearerToken: 'fixture-a');
      expect(
        await controller.sendMessage('query', bearerToken: 'fixture-a'),
        isFalse,
      );
      expect(repo.chatCalls, 1);
      expect(repo.statusTokens, ['fixture-a']);
      pending.complete(status(day, 100));
      await initial;
      await Future<void>.delayed(Duration.zero);
      expect(repo.statusTokens, ['fixture-a', 'fixture-a']);
      verified.complete(status(day, 200));
      await Future<void>.delayed(Duration.zero);
      expect(repo.chatCalls, 1);
      expect(
        container.read(aiAssistantControllerProvider).verifiedQuota?.usedTokens,
        200,
      );
      expect(
        container.read(aiAssistantControllerProvider).errorMessage,
        isNotNull,
      );
    },
  );

  test('late prior-session status cannot overwrite account B', () async {
    final pending = Completer<AiStatusSnapshotDto>();
    repo.respondStatus = () => pending.future;
    final first = container.read(aiAssistantControllerProvider.notifier);
    final old = first.loadStatus(bearerToken: 'fixture-a');
    epoch.beginTermination();
    container.invalidate(aiAssistantControllerProvider);
    epoch.beginSession('fixture-b');
    repo.respondStatus = () async => status(nextDay, 0);
    final second = container.read(aiAssistantControllerProvider.notifier);
    await second.loadStatus(bearerToken: 'fixture-b');
    pending.complete(status(day, 900));
    await old;
    expect(repo.statusTokens, ['fixture-a', 'fixture-b']);
    expect(
      container.read(aiAssistantControllerProvider).verifiedQuota?.jakartaDate,
      nextDay,
    );
    expect(
      container.read(aiAssistantControllerProvider).verifiedQuota?.usedTokens,
      0,
    );
  });
}
