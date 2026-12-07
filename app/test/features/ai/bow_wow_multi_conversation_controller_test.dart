import 'dart:async';

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:kantin_cerdas/core/config/app_config.dart';
import 'package:kantin_cerdas/core/network/kc_api_exception.dart';
import 'package:kantin_cerdas/core/session/kc_session_epoch.dart';
import 'package:kantin_cerdas/features/ai/application/ai_controller.dart';
import 'package:kantin_cerdas/features/ai/application/ai_conversation_grouping.dart';
import 'package:kantin_cerdas/features/ai/application/ai_quota_reconciler.dart';
import 'package:kantin_cerdas/features/ai/application/ai_state.dart';
import 'package:kantin_cerdas/features/ai/data/repositories/ai_repository.dart';
import 'package:kantin_cerdas/features/ai/data/storage/kc_ai_chat_storage.dart';

AiQuotaSnapshotDto _quota({
  String day = '2026-12-07',
  int used = 0,
  int reserved = 0,
  int limit = 4000,
}) => AiQuotaSnapshotDto(
  jakartaDate: day,
  dailyTokenLimit: limit,
  usedTokens: used,
  reservedTokens: reserved,
  remainingTokens: (limit - used - reserved).clamp(0, limit),
  resetSchedule: '00:00 WIB (Asia/Jakarta)',
  projectCapConfigured: true,
  projectQuotaKnown: true,
  projectRemainingTokens: 100000,
);

AiMenuRecommendationDto _rec(String id, String name) => AiMenuRecommendationDto(
  id: id,
  name: name,
  description: 'Menu segar kampus',
  category: 'Makanan Berat',
  price: 15000,
  hasPhoto: false,
  isAvailable: true,
  isOrderable: true,
  availabilityLabel: 'Tersedia · Kantin Buka',
  stall: const AiStallSummaryDto(
    id: 'stall-1',
    name: 'Kantin Bu Sari',
    campus: 'Kampus Utama',
    block: 'Blok A',
    waitMinutes: 10,
    isOpen: true,
    ownerIsActive: true,
  ),
);

class _MultiConvFakeRepo implements AiRepository {
  _MultiConvFakeRepo({required this.now});

  DateTime Function() now;
  bool providerReady = true;
  int usedTokens = 0;
  String jakartaDay = '2026-12-07';

  int statusCalls = 0;
  int chatCalls = 0;
  int listCalls = 0;
  int messagesCalls = 0;
  int renameCalls = 0;
  int deleteCalls = 0;

  final List<({String message, String key, String? convId})> chatLog = [];
  final Map<String, AiConversationSummaryDto> conversations = {};
  final Map<String, List<AiChatMessage>> messagesByConv = {};
  final Set<String> deletedIds = {};

  Future<AiChatResultDto> Function(
    String message,
    String key,
    String? convId,
  )?
  onChat;
  Future<AiConversationListPageDto> Function(
    String? query,
    int limit,
    String? beforeUpdatedAt,
    String? beforeId,
  )?
  onList;

  int _convSeq = 0;
  int _msgSeq = 0;

  void seedConversation({
    required String id,
    required String title,
    required DateTime updatedAt,
    required List<AiChatMessage> messages,
  }) {
    conversations[id] = AiConversationSummaryDto(
      id: id,
      title: title,
      turnCount: (messages.length / 2).ceil(),
      createdAt: updatedAt.toUtc().toIso8601String(),
      updatedAt: updatedAt.toUtc().toIso8601String(),
    );
    messagesByConv[id] = List.of(messages);
  }

  @override
  Future<AiStatusSnapshotDto> getStatus({required String bearerToken}) async {
    statusCalls++;
    return AiStatusSnapshotDto(
      providerEnabled: providerReady,
      providerReady: providerReady,
      reasonCode: providerReady ? 'ready' : 'provider_disabled',
      reasonMessage: providerReady
          ? 'Bow Wow siap digunakan.'
          : 'Bow Wow dinonaktifkan sementara.',
      quota: _quota(day: jakartaDay, used: usedTokens),
    );
  }

  @override
  Future<AiChatResultDto> chat({
    required String bearerToken,
    required String message,
    required String idempotencyKey,
    String? conversationId,
  }) async {
    chatCalls++;
    chatLog.add((message: message, key: idempotencyKey, convId: conversationId));
    if (onChat != null) {
      return onChat!(message, idempotencyKey, conversationId);
    }
    if (!providerReady) {
      throw const KcApiException(
        statusCode: 503,
        code: 'AI_UNAVAILABLE',
        message: 'Bow Wow sedang tidak tersedia.',
        details: {'retryable': false},
      );
    }
    final ts = now().toUtc();
    final convId =
        conversationId ??
        '77777777-7777-4777-8777-${(++_convSeq).toString().padLeft(12, '0')}';
    final existing = conversations[convId];
    final nextTurn = (existing?.turnCount ?? 0) + 1;
    final replyText = 'Balasan Bow Wow ($convId#$nextTurn): $message';
    final exp = ts.add(const Duration(days: 30));

    final list = messagesByConv.putIfAbsent(convId, () => <AiChatMessage>[]);
    list.add(
      AiChatMessage(
        id: 'm-${++_msgSeq}',
        sender: AiMessageSender.user,
        text: message,
        createdAt: ts,
        expiresAt: exp,
        turnIndex: nextTurn,
      ),
    );
    list.add(
      AiChatMessage(
        id: 'm-${++_msgSeq}',
        sender: AiMessageSender.assistant,
        text: replyText,
        createdAt: ts,
        expiresAt: exp,
        turnIndex: nextTurn,
        status: AiResponseStatus.aiResponse,
        recommendations: [_rec('menu-$nextTurn', 'Menu $nextTurn')],
      ),
    );
    conversations[convId] = AiConversationSummaryDto(
      id: convId,
      title: existing?.title ?? normalizeConversationTitle(message),
      turnCount: nextTurn,
      createdAt: existing?.createdAt ?? ts.toIso8601String(),
      updatedAt: ts.toIso8601String(),
    );
    usedTokens += 100;
    return AiChatResultDto(
      status: AiResponseStatus.aiResponse,
      conversationId: convId,
      turnIndex: nextTurn,
      reply: replyText,
      recommendations: [_rec('menu-$nextTurn', 'Menu $nextTurn')],
      quota: _quota(day: jakartaDay, used: usedTokens),
    );
  }

  @override
  Future<AiConversationListPageDto> listConversations({
    required String bearerToken,
    String? query,
    int limit = 20,
    String? beforeUpdatedAt,
    String? beforeId,
  }) async {
    listCalls++;
    if (onList != null) {
      return onList!(query, limit, beforeUpdatedAt, beforeId);
    }
    final nowUtc = now().toUtc();
    final q = query?.trim().toLowerCase();
    final active = conversations.values.where((c) {
      if (deletedIds.contains(c.id)) return false;
      final msgs = (messagesByConv[c.id] ?? const [])
          .where((m) => !m.isExpiredAt(nowUtc))
          .toList();
      if (msgs.isEmpty) return false;
      if (q != null && q.isNotEmpty) {
        return c.displayTitle.toLowerCase().contains(q);
      }
      return true;
    }).toList()
      ..sort((a, b) {
        final cmp = b.updatedAt.compareTo(a.updatedAt);
        return cmp != 0 ? cmp : b.id.compareTo(a.id);
      });

    final totalCount = active.length;
    var filtered = active;
    if (beforeUpdatedAt != null && beforeId != null) {
      filtered = active.where((c) {
        final cmp = c.updatedAt.compareTo(beforeUpdatedAt);
        if (cmp < 0) return true;
        if (cmp > 0) return false;
        return c.id.compareTo(beforeId) < 0;
      }).toList();
    }
    final hasMore = filtered.length > limit;
    final page = filtered.take(limit).toList();
    return AiConversationListPageDto(
      conversations: page,
      hasMore: hasMore,
      totalCount: totalCount,
      nextCursor: hasMore && page.isNotEmpty
          ? AiConversationCursorDto(
              updatedAt: page.last.updatedAt,
              id: page.last.id,
            )
          : null,
    );
  }

  @override
  Future<AiConversationMessagesPageDto> getConversationMessagesPage({
    required String bearerToken,
    required String conversationId,
    int limit = 40,
    int? beforeTurnIndex,
    String? beforeRole,
    String? beforeId,
  }) async {
    messagesCalls++;
    if (deletedIds.contains(conversationId)) {
      throw const KcApiException(
        statusCode: 409,
        code: 'CONVERSATION_DELETED',
        message: 'Percakapan telah dihapus.',
      );
    }
    final conv = conversations[conversationId];
    final nowUtc = now().toUtc();
    final retained = (messagesByConv[conversationId] ?? const [])
        .where((m) => !m.isExpiredAt(nowUtc))
        .toList();
    if (conv == null || retained.isEmpty) {
      throw const KcApiException(
        statusCode: 404,
        code: 'CONVERSATION_NOT_FOUND',
        message: 'Percakapan tidak ditemukan.',
      );
    }

    int rank(AiMessageSender s) => s == AiMessageSender.user ? 0 : 1;
    var msgs = List<AiChatMessage>.of(retained);
    if (beforeTurnIndex != null) {
      if (beforeRole != null && beforeId != null) {
        final cRank = beforeRole == 'user' ? 0 : 1;
        msgs = msgs.where((m) {
          final t = m.turnIndex ?? 0;
          if (t < beforeTurnIndex) return true;
          if (t > beforeTurnIndex) return false;
          final rCmp = rank(m.sender).compareTo(cRank);
          if (rCmp < 0) return true;
          if (rCmp > 0) return false;
          return m.id.compareTo(beforeId) < 0;
        }).toList();
      } else {
        msgs = msgs
            .where((m) => (m.turnIndex ?? 0) < beforeTurnIndex)
            .toList();
      }
    }

    final hasMore = msgs.length > limit;
    final sliced = hasMore ? msgs.sublist(msgs.length - limit) : msgs;
    final oldest = sliced.isEmpty ? null : sliced.first;
    return AiConversationMessagesPageDto(
      conversation: conv,
      messages: sliced,
      hasMore: hasMore,
      nextCursor: hasMore && oldest != null
          ? AiMessageCursorDto(
              beforeTurnIndex: oldest.turnIndex ?? 1,
              beforeRole: oldest.sender == AiMessageSender.user
                  ? 'user'
                  : 'assistant',
              beforeId: oldest.id,
            )
          : null,
    );
  }

  @override
  Future<List<AiChatMessage>> getConversationMessages({
    required String bearerToken,
    required String conversationId,
    int limit = 40,
  }) async => (await getConversationMessagesPage(
    bearerToken: bearerToken,
    conversationId: conversationId,
    limit: limit,
  )).messages;

  @override
  Future<AiConversationSummaryDto> renameConversation({
    required String bearerToken,
    required String conversationId,
    required String title,
  }) async {
    renameCalls++;
    if (deletedIds.contains(conversationId)) {
      throw const KcApiException(
        statusCode: 409,
        code: 'CONVERSATION_DELETED',
        message: 'Percakapan telah dihapus.',
      );
    }
    final conv = conversations[conversationId];
    if (conv == null) {
      throw const KcApiException(
        statusCode: 404,
        code: 'CONVERSATION_NOT_FOUND',
        message: 'Percakapan tidak ditemukan.',
      );
    }
    // Pertahankan updatedAt saat mengganti judul percakapan.
    final updated = conv.copyWith(title: normalizeConversationTitle(title));
    conversations[conversationId] = updated;
    return updated;
  }

  @override
  Future<AiDeleteHistoryResultDto> deleteConversationHistory({
    required String bearerToken,
    required String conversationId,
  }) async {
    deleteCalls++;
    deletedIds.add(conversationId);
    conversations.remove(conversationId);
    final removed = messagesByConv.remove(conversationId)?.length ?? 0;
    return AiDeleteHistoryResultDto(
      deleted: true,
      conversationId: conversationId,
      deletedMessages: removed,
      scrubbedSnapshots: 1,
    );
  }
}

void main() {
  group('Asia/Jakarta Date Grouping & Title Validation (CHAT-016, Decision 3)', () {
    test('classifies exact WIB midnight boundaries without overlap and omits empty groups', () {
      // 2026-12-07 12:00:00 WIB = 2026-12-07 05:00:00 UTC
      final now = DateTime.utc(2026, 12, 7, 5, 0);
      final convs = [
        // 2026-12-07 00:00:00 WIB = 2026-12-06 17:00:00 UTC -> Hari ini
        const AiConversationSummaryDto(
          id: 'c-today',
          title: 'Chat Hari Ini',
          turnCount: 1,
          createdAt: '2026-12-06T17:00:00Z',
          updatedAt: '2026-12-06T17:00:00Z',
        ),
        // 2026-12-06 23:59:59 WIB = 2026-12-06 16:59:59 UTC -> Kemarin
        const AiConversationSummaryDto(
          id: 'c-yesterday',
          title: 'Chat Kemarin',
          turnCount: 1,
          createdAt: '2026-12-06T16:59:59Z',
          updatedAt: '2026-12-06T16:59:59Z',
        ),
        // 2026-11-30 00:00:00 WIB (7 hari lalu) -> 7 hari terakhir
        const AiConversationSummaryDto(
          id: 'c-7days',
          title: 'Chat 7 Hari',
          turnCount: 1,
          createdAt: '2026-11-29T17:00:00Z',
          updatedAt: '2026-11-29T17:00:00Z',
        ),
        // 2026-11-29 23:59:59 WIB (8 hari lalu) -> Lebih lama
        const AiConversationSummaryDto(
          id: 'c-older',
          title: 'Chat Lebih Lama',
          turnCount: 1,
          createdAt: '2026-11-29T16:59:59Z',
          updatedAt: '2026-11-29T16:59:59Z',
        ),
      ];

      final sections = groupConversationsByJakartaDate(convs, now);
      expect(sections.map((s) => s.group), [
        AiConversationDateGroup.today,
        AiConversationDateGroup.yesterday,
        AiConversationDateGroup.last7Days,
        AiConversationDateGroup.older,
      ]);
      expect(sections[0].conversations.single.id, 'c-today');
      expect(sections[1].conversations.single.id, 'c-yesterday');
      expect(sections[2].conversations.single.id, 'c-7days');
      expect(sections[3].conversations.single.id, 'c-older');

      // Grup kosong selalu disembunyikan.
      final onlyToday = groupConversationsByJakartaDate([convs.first], now);
      expect(onlyToday, hasLength(1));
      expect(onlyToday.single.group, AiConversationDateGroup.today);
    });

    test('validates Unicode title length consistently with PostgreSQL char_length (1..80 code points)', () {
      expect(validateConversationTitle(''), isNotNull);
      expect(validateConversationTitle('   '), isNotNull);
      expect(validateConversationTitle('Baris\nBaru'), isNotNull);
      expect(validateConversationTitle('🍜' * 80), isNull);
      expect(validateConversationTitle('🍜' * 81), isNotNull);
    });
  });

  group('Multi-Conversation Controller (CHAT-001..032, MC-001..MC-004)', () {
    late DateTime now;
    late _MultiConvFakeRepo repo;
    late InMemoryKcAiChatStorage storage;
    late KcSessionEpoch epoch;
    late ProviderContainer container;

    setUp(() {
      now = DateTime.utc(2026, 12, 7, 5, 0);
      repo = _MultiConvFakeRepo(now: () => now);
      storage = InMemoryKcAiChatStorage(clock: () => now);
      epoch = KcSessionEpoch()..beginSession('cust-a');
      container = ProviderContainer(
        overrides: [
          aiRepositoryProvider.overrideWithValue(repo),
          kcAiChatStorageProvider.overrideWithValue(storage),
          kcSessionEpochProvider.overrideWithValue(epoch),
          aiStatusClockProvider.overrideWithValue(() => now),
        ],
      );
      addTearDown(container.dispose);
    });

    test(
      'CHAT-001..008, CHAT-025..027, CHAT-031: create multi chats, New Chat no empty records, reopen & continue without quota reset',
      () async {
        final ctrl = container.read(aiAssistantControllerProvider.notifier);
        await ctrl.loadStatus(bearerToken: 'tok-a');
        await ctrl.loadConversations(bearerToken: 'tok-a');

        expect(container.read(aiAssistantControllerProvider).conversations, isEmpty);

        // Penekanan Percakapan Baru berulang tetap memakai slot draft idle yang sama dengan 0 panggilan API (CHAT-031).
        final initialSlot = ctrl.activeSlotKey;
        ctrl.startNewChat();
        ctrl.startNewChat();
        expect(ctrl.activeSlotKey, initialSlot);
        expect(repo.chatCalls, 0);

        // Buat Percakapan A (CHAT-002).
        expect(
          await ctrl.sendMessage('Rekomendasi makan siang', bearerToken: 'tok-a'),
          isTrue,
        );
        final convA = container.read(aiAssistantControllerProvider).conversationId!;
        expect(
          container.read(aiAssistantControllerProvider).activeConversationTitle,
          'Rekomendasi makan siang',
        );
        expect(
          container.read(aiAssistantControllerProvider).verifiedQuota?.usedTokens,
          100,
        );

        // Percakapan Baru mempertahankan Percakapan A dan tidak mereset kuota (CHAT-003, CHAT-026).
        ctrl.startNewChat();
        final afterNew = container.read(aiAssistantControllerProvider);
        expect(afterNew.conversationId, isNull);
        expect(afterNew.messages, isEmpty);
        expect(afterNew.conversations.map((c) => c.id), [convA]);
        expect(afterNew.verifiedQuota?.usedTokens, 100);

        // Buat Percakapan B (CHAT-004) -> kuota akun bersama terakumulasi menjadi 200 (CHAT-025).
        now = now.add(const Duration(minutes: 5));
        expect(
          await ctrl.sendMessage('Minuman segar', bearerToken: 'tok-a'),
          isTrue,
        );
        final convB = container.read(aiAssistantControllerProvider).conversationId!;
        expect(convB, isNot(convA));
        expect(
          container.read(aiAssistantControllerProvider).verifiedQuota?.usedTokens,
          200,
        );

        // Buka Percakapan A -> 0 panggilan chat, 0 pengurangan kuota (CHAT-005).
        final chatsBeforeOpen = repo.chatCalls;
        expect(await ctrl.openConversation(convA, bearerToken: 'tok-a'), isTrue);
        expect(repo.chatCalls, chatsBeforeOpen);
        expect(
          container.read(aiAssistantControllerProvider).conversationId,
          convA,
        );
        expect(
          container.read(aiAssistantControllerProvider).messages.first.text,
          'Rekomendasi makan siang',
        );
        expect(
          container.read(aiAssistantControllerProvider).verifiedQuota?.usedTokens,
          200,
        );

        // Lanjutkan Percakapan A dengan mengirim ID convA otoritatif (CHAT-006).
        now = now.add(const Duration(minutes: 5));
        expect(
          await ctrl.sendMessage('Yang pedas', bearerToken: 'tok-a'),
          isTrue,
        );
        expect(repo.chatLog.last.convId, convA);
        expect(
          container.read(aiAssistantControllerProvider).messages,
          hasLength(4),
        );
        expect(
          container.read(aiAssistantControllerProvider).verifiedQuota?.usedTokens,
          300,
        );
      },
    );

    test(
      'MC-002: concurrent New Chat A and New Chat B bind independently without overwriting messages, titles, loading, or retry state',
      () async {
        final completerA = Completer<AiChatResultDto>();
        final completerB = Completer<AiChatResultDto>();
        repo.onChat = (message, key, convId) {
          if (message == 'Pesan Draft A') return completerA.future;
          if (message == 'Pesan Draft B') return completerB.future;
          throw StateError('Unexpected message: $message');
        };

        final ctrl = container.read(aiAssistantControllerProvider.notifier);

        // 1-2. Mulai Percakapan Baru A dan kirim pesan A.
        ctrl.startNewChat();
        final draftSlotA = ctrl.activeSlotKey;
        final futureA = ctrl.sendMessage('Pesan Draft A', bearerToken: 'tok-a');
        expect(container.read(aiAssistantControllerProvider).isSending, isTrue);

        // 3. Mulai Percakapan Baru B saat A masih diproses.
        ctrl.startNewChat();
        final draftSlotB = ctrl.activeSlotKey;
        expect(draftSlotB, isNot(draftSlotA));
        expect(container.read(aiAssistantControllerProvider).isSending, isFalse);
        expect(container.read(aiAssistantControllerProvider).messages, isEmpty);

        // 4. Kirim pesan pada B secara bersamaan.
        final futureB = ctrl.sendMessage('Pesan Draft B', bearerToken: 'tok-a');
        expect(container.read(aiAssistantControllerProvider).isSending, isTrue);
        expect(
          container.read(aiAssistantControllerProvider).messages.single.text,
          'Pesan Draft B',
        );

        // 5. Terima respons A -> ikat draft A ke conv-A tanpa mengganggu Draft B yang aktif.
        const convAId = '11111111-1111-4111-8111-aaaaaaaaaaaa';
        const convBId = '22222222-2222-4222-8222-bbbbbbbbbbbb';
        repo.seedConversation(
          id: convAId,
          title: 'Pesan Draft A',
          updatedAt: now,
          messages: [
            AiChatMessage(
              id: 'a-u1',
              sender: AiMessageSender.user,
              text: 'Pesan Draft A',
              createdAt: now,
              expiresAt: now.add(const Duration(days: 30)),
              turnIndex: 1,
            ),
            AiChatMessage(
              id: 'a-a1',
              sender: AiMessageSender.assistant,
              text: 'Jawaban khusus A',
              createdAt: now,
              expiresAt: now.add(const Duration(days: 30)),
              turnIndex: 1,
            ),
          ],
        );
        completerA.complete(
          AiChatResultDto(
            status: AiResponseStatus.aiResponse,
            conversationId: convAId,
            turnIndex: 1,
            reply: 'Jawaban khusus A',
            recommendations: const [],
            quota: _quota(used: 120),
          ),
        );
        expect(await futureA, isTrue);

        // Tampilan aktif wajib tetap pada Draft B (sedang mengirim, tanpa kebocoran dari A).
        final midState = container.read(aiAssistantControllerProvider);
        expect(midState.activeSlotKey, draftSlotB);
        expect(midState.isSending, isTrue);
        expect(midState.messages.map((m) => m.text), ['Pesan Draft B']);
        expect(midState.verifiedQuota?.usedTokens, 120);
        expect(midState.conversations.map((c) => c.id), [convAId]);

        // 6. Terima respons B -> ikat draft B ke conv-B.
        repo.seedConversation(
          id: convBId,
          title: 'Pesan Draft B',
          updatedAt: now.add(const Duration(seconds: 5)),
          messages: [
            AiChatMessage(
              id: 'b-u1',
              sender: AiMessageSender.user,
              text: 'Pesan Draft B',
              createdAt: now,
              expiresAt: now.add(const Duration(days: 30)),
              turnIndex: 1,
            ),
            AiChatMessage(
              id: 'b-a1',
              sender: AiMessageSender.assistant,
              text: 'Jawaban khusus B',
              createdAt: now,
              expiresAt: now.add(const Duration(days: 30)),
              turnIndex: 1,
            ),
          ],
        );
        completerB.complete(
          AiChatResultDto(
            status: AiResponseStatus.aiResponse,
            conversationId: convBId,
            turnIndex: 1,
            reply: 'Jawaban khusus B',
            recommendations: const [],
            quota: _quota(used: 260),
          ),
        );
        expect(await futureB, isTrue);

        final afterB = container.read(aiAssistantControllerProvider);
        expect(afterB.conversationId, convBId);
        expect(afterB.isSending, isFalse);
        expect(afterB.messages.map((m) => m.text), [
          'Pesan Draft B',
          'Jawaban khusus B',
        ]);
        expect(afterB.verifiedQuota?.usedTokens, 260);

        // 7. Buka ulang A -> riwayat A persis; buka ulang B -> riwayat B persis.
        expect(await ctrl.openConversation(convAId, bearerToken: 'tok-a'), isTrue);
        expect(
          container.read(aiAssistantControllerProvider).messages.map((m) => m.text),
          ['Pesan Draft A', 'Jawaban khusus A'],
        );
        expect(await ctrl.openConversation(convBId, bearerToken: 'tok-a'), isTrue);
        expect(
          container.read(aiAssistantControllerProvider).messages.map((m) => m.text),
          ['Pesan Draft B', 'Jawaban khusus B'],
        );
      },
    );

    test(
      'MC-003: out-of-order concurrent responses cannot roll back global quota and WIB midnight rollover resets cleanly',
      () async {
        // Pengujian unit fungsi rekonsiliasi kuota.
        final newer = _quota(day: '2026-12-07', used: 250);
        final stale = _quota(day: '2026-12-07', used: 100);
        final res = reconcileGlobalQuota(current: newer, incoming: stale);
        expect(res.quota?.usedTokens, 250);
        expect(res.quota?.remainingTokens, 3750);
        expect(res.needsStatusReconciliation, isTrue);

        // Pergantian tanggal WIB pukul 00:00.
        final nextDay = _quota(day: '2026-12-08', used: 0);
        final midnight = reconcileGlobalQuota(current: newer, incoming: nextDay);
        expect(midnight.quota?.jakartaDate, '2026-12-08');
        expect(midnight.quota?.remainingTokens, 4000);

        // Integrasi controller: Conv B selesai duluan dengan used=250, respons lambat Conv A tiba belakangan dengan used=100.
        final cA = Completer<AiChatResultDto>();
        final cB = Completer<AiChatResultDto>();
        repo.usedTokens = 250;
        repo.onChat = (msg, key, convId) => msg == 'A' ? cA.future : cB.future;

        final ctrl = container.read(aiAssistantControllerProvider.notifier);
        final fA = ctrl.sendMessage('A', bearerToken: 'tok-a');
        ctrl.startNewChat();
        final fB = ctrl.sendMessage('B', bearerToken: 'tok-a');

        cB.complete(
          AiChatResultDto(
            status: AiResponseStatus.aiResponse,
            conversationId: '22222222-2222-4222-8222-000000000002',
            turnIndex: 1,
            reply: 'Reply B',
            recommendations: const [],
            quota: _quota(day: '2026-12-07', used: 250),
          ),
        );
        await fB;
        expect(
          container.read(aiAssistantControllerProvider).verifiedQuota?.usedTokens,
          250,
        );

        cA.complete(
          AiChatResultDto(
            status: AiResponseStatus.aiResponse,
            conversationId: '11111111-1111-4111-8111-000000000001',
            turnIndex: 1,
            reply: 'Reply A',
            recommendations: const [],
            quota: _quota(day: '2026-12-07', used: 100),
          ),
        );
        await fA;
        await Future<void>.delayed(Duration.zero);
        // Angka usedTokens tidak boleh mundur ke 100.
        expect(
          container.read(aiAssistantControllerProvider).verifiedQuota?.usedTokens,
          250,
        );
        expect(
          container
              .read(aiAssistantControllerProvider)
              .verifiedQuota
              ?.remainingTokens,
          3750,
        );
      },
    );

    test(
      'CHAT-022, CHAT-023, CHAT-024: switching during active request isolates loading/messages, and deleting during active request fences resurrection',
      () async {
        const convA = 'aaaa1111-1111-4111-8111-111111111111';
        const convB = 'bbbb2222-2222-4222-8222-222222222222';
        repo.seedConversation(
          id: convA,
          title: 'Chat A',
          updatedAt: now,
          messages: [
            AiChatMessage(
              id: 'a0',
              sender: AiMessageSender.user,
              text: 'Awal A',
              createdAt: now,
              expiresAt: now.add(const Duration(days: 30)),
              turnIndex: 1,
            ),
          ],
        );
        repo.seedConversation(
          id: convB,
          title: 'Chat B',
          updatedAt: now.subtract(const Duration(minutes: 1)),
          messages: [
            AiChatMessage(
              id: 'b0',
              sender: AiMessageSender.user,
              text: 'Awal B',
              createdAt: now,
              expiresAt: now.add(const Duration(days: 30)),
              turnIndex: 1,
            ),
          ],
        );

        final inFlightA = Completer<AiChatResultDto>();
        repo.onChat = (msg, key, convId) => inFlightA.future;

        final ctrl = container.read(aiAssistantControllerProvider.notifier);
        await ctrl.loadConversations(bearerToken: 'tok-a');
        await ctrl.openConversation(convA, bearerToken: 'tok-a');

        final sendA = ctrl.sendMessage('Tanya di A', bearerToken: 'tok-a');
        expect(container.read(aiAssistantControllerProvider).isSending, isTrue);
        expect(
          container.read(aiAssistantControllerProvider).inFlightConversationIds,
          contains(convA),
        );

        // Pindah ke Conv B saat permintaan A masih berlangsung (CHAT-022).
        await ctrl.openConversation(convB, bearerToken: 'tok-a');
        expect(container.read(aiAssistantControllerProvider).isSending, isFalse);
        expect(
          container.read(aiAssistantControllerProvider).messages.map((m) => m.text),
          ['Awal B'],
        );

        // Hapus Conv A saat permintaan A masih berlangsung (CHAT-024).
        expect(
          await ctrl.deleteConversation(
            convA,
            accountId: 'cust-a',
            bearerToken: 'tok-a',
          ),
          isTrue,
        );
        expect(
          container.read(aiAssistantControllerProvider).conversations.map((c) => c.id),
          [convB],
        );

        // Respons lambat untuk Conv A yang sudah dihapus hanya memperbarui kuota dan tidak menghidupkannya kembali.
        inFlightA.complete(
          AiChatResultDto(
            status: AiResponseStatus.aiResponse,
            conversationId: convA,
            turnIndex: 2,
            reply: 'Late reply for deleted A',
            recommendations: const [],
            quota: _quota(used: 450),
          ),
        );
        expect(await sendA, isFalse);

        final finalState = container.read(aiAssistantControllerProvider);
        expect(finalState.conversationId, convB);
        expect(finalState.messages.map((m) => m.text), ['Awal B']);
        expect(finalState.conversations.map((c) => c.id), [convB]);
        expect(finalState.verifiedQuota?.usedTokens, 450);
      },
    );

    test(
      'MC-001: loads older message pages chronologically with zero duplicates/skips and historical recommendation cards',
      () async {
        const convLong = 'cccc3333-3333-4333-8333-333333333333';
        // Siapkan 45 turn (90 pesan) agar halaman 1 memuat 40 terbaru, halaman 2 40 berikutnya, halaman 3 10 terlama.
        final allMsgs = <AiChatMessage>[];
        for (var t = 1; t <= 45; t++) {
          final ts = now.add(Duration(minutes: t));
          allMsgs.add(
            AiChatMessage(
              id: 'u-$t',
              sender: AiMessageSender.user,
              text: 'User turn $t',
              createdAt: ts,
              expiresAt: ts.add(const Duration(days: 30)),
              turnIndex: t,
            ),
          );
          allMsgs.add(
            AiChatMessage(
              id: 'a-$t',
              sender: AiMessageSender.assistant,
              text: 'Assistant turn $t',
              createdAt: ts,
              expiresAt: ts.add(const Duration(days: 30)),
              turnIndex: t,
              recommendations: t == 1 ? [_rec('old-menu', 'Menu Lama')] : const [],
            ),
          );
        }
        repo.seedConversation(
          id: convLong,
          title: 'Percakapan Panjang',
          updatedAt: now.add(const Duration(minutes: 45)),
          messages: allMsgs,
        );

        final ctrl = container.read(aiAssistantControllerProvider.notifier);
        await ctrl.openConversation(convLong, bearerToken: 'tok-a');
        expect(container.read(aiAssistantControllerProvider).messages, hasLength(40));
        expect(
          container.read(aiAssistantControllerProvider).hasMoreOlderMessages,
          isTrue,
        );

        // Muat halaman pesan lebih lama 2 -> 80 pesan.
        expect(await ctrl.loadOlderMessages(bearerToken: 'tok-a'), isTrue);
        expect(container.read(aiAssistantControllerProvider).messages, hasLength(80));
        expect(
          container.read(aiAssistantControllerProvider).hasMoreOlderMessages,
          isTrue,
        );

        // Muat halaman pesan lebih lama 3 -> seluruh 90 pesan berurutan tepat, 0 duplikasi, kartu historis utuh.
        expect(await ctrl.loadOlderMessages(bearerToken: 'tok-a'), isTrue);
        final finalMsgs = container.read(aiAssistantControllerProvider).messages;
        expect(finalMsgs, hasLength(90));
        expect(
          container.read(aiAssistantControllerProvider).hasMoreOlderMessages,
          isFalse,
        );
        expect(finalMsgs.map((m) => m.id).toSet(), hasLength(90));
        expect(finalMsgs.first.id, 'u-1');
        expect(finalMsgs[1].recommendations.single.name, 'Menu Lama');
        expect(finalMsgs.last.id, 'a-45');
        expect(repo.chatCalls, 0);
      },
    );

    test(
      'CHAT-009..015, CHAT-028..030, CHAT-032, MC-004: rename preserves order, expired cache evicted on server reconciliation, stale list cannot revive deleted chat, management works when provider unavailable',
      () async {
        // Siapkan 25 percakapan sehingga paginasi terbagi 2 halaman (20 + 5).
        for (var i = 1; i <= 25; i++) {
          final ts = now.subtract(Duration(hours: 26 - i));
          final id = 'dddd0000-0000-4000-8000-${i.toString().padLeft(12, '0')}';
          repo.seedConversation(
            id: id,
            title: i == 1 ? 'Soto Ayam Spesial' : 'Percakapan Ke-$i',
            updatedAt: ts,
            messages: [
              AiChatMessage(
                id: 'msg-$i',
                sender: AiMessageSender.user,
                text: 'Halo $i',
                createdAt: ts,
                expiresAt: ts.add(const Duration(days: 30)),
                turnIndex: 1,
              ),
            ],
          );
        }

        // Nonaktifkan Gemini dan habiskan kuota -> manajemen riwayat tetap berfungsi (CHAT-028, CHAT-029).
        repo.providerReady = false;
        repo.usedTokens = 4000;

        final ctrl = container.read(aiAssistantControllerProvider.notifier);
        await ctrl.loadStatus(bearerToken: 'tok-a');
        expect(container.read(aiAssistantControllerProvider).canSendMessage, isFalse);

        // Halaman 1 memuat 20 dari 25 percakapan.
        await ctrl.loadConversations(bearerToken: 'tok-a');
        expect(container.read(aiAssistantControllerProvider).conversations, hasLength(20));
        expect(container.read(aiAssistantControllerProvider).hasMoreConversations, isTrue);

        // Pencarian menemukan item #1 (dari halaman 2) lintas seluruh percakapan tersimpan (CHAT-014, CHAT-032).
        await ctrl.searchConversations('Soto Ayam', bearerToken: 'tok-a');
        expect(container.read(aiAssistantControllerProvider).conversations, hasLength(1));
        final oldestId =
            container.read(aiAssistantControllerProvider).conversations.single.id;

        // Reset pencarian dan muat halaman 2 -> total 25 percakapan.
        await ctrl.searchConversations('', bearerToken: 'tok-a');
        await ctrl.loadMoreConversations(bearerToken: 'tok-a');
        expect(container.read(aiAssistantControllerProvider).conversations, hasLength(25));
        expect(
          container.read(aiAssistantControllerProvider).conversations.last.id,
          oldestId,
        );

        // Ubah judul percakapan terlama -> judul diperbarui di tempat, urutan tetap paling akhir (CHAT-009, CHAT-015).
        expect(
          await ctrl.renameConversation(
            oldestId,
            'Soto Kampus Favorit',
            bearerToken: 'tok-a',
          ),
          isNull,
        );
        expect(
          container.read(aiAssistantControllerProvider).conversations.last.title,
          'Soto Kampus Favorit',
        );
        expect(
          container.read(aiAssistantControllerProvider).conversations.last.id,
          oldestId,
        );

        // Judul tidak valid ditolak di klien tanpa memanggil API rename (CHAT-010).
        final callsBeforeInvalid = repo.renameCalls;
        expect(
          await ctrl.renameConversation(oldestId, '   ', bearerToken: 'tok-a'),
          isNotNull,
        );
        expect(repo.renameCalls, callsBeforeInvalid);

        // Respons daftar lama yang dimulai sebelum penghapusan tidak boleh menghidupkan kembali percakapan terhapus.
        final delayedList = Completer<AiConversationListPageDto>();
        repo.onList = (q, limit, bu, bi) => delayedList.future;
        final staleListFuture = ctrl.loadConversations(bearerToken: 'tok-a');
        expect(
          await ctrl.deleteConversation(
            oldestId,
            accountId: 'cust-a',
            bearerToken: 'tok-a',
          ),
          isTrue,
        );
        delayedList.complete(
          AiConversationListPageDto(
            conversations: [
              AiConversationSummaryDto(
                id: oldestId,
                title: 'Zombie',
                turnCount: 1,
                createdAt: now.toIso8601String(),
                updatedAt: now.toIso8601String(),
              ),
            ],
          ),
        );
        await staleListFuture;
        expect(
          container
              .read(aiAssistantControllerProvider)
              .conversations
              .any((c) => c.id == oldestId),
          isFalse,
        );

        // CHAT-030: Percakapan kedaluwarsa di cache lokal tidak boleh muncul lagi setelah rekonsiliasi server.
        const expiredConvId = 'eeee9999-9999-4999-8999-999999999999';
        final coldRepo = _MultiConvFakeRepo(now: () => now);
        // Server sudah tidak menyimpan expiredConvId (kedaluwarsa melewati retensi 30 hari).
        final coldContainer = ProviderContainer(
          overrides: [
            aiRepositoryProvider.overrideWithValue(coldRepo),
            kcAiChatStorageProvider.overrideWithValue(storage),
            aiStatusClockProvider.overrideWithValue(() => now),
          ],
        );
        addTearDown(coldContainer.dispose);
        final envOrigin = coldContainer.read(kcAppConfigProvider).apiBaseUrl;
        await storage.writeHistory(
          envOrigin: envOrigin,
          accountId: 'cust-a',
          conversationId: expiredConvId,
          conversationTitle: 'Chat Expired',
          messages: [
            AiChatMessage(
              id: 'exp-1',
              sender: AiMessageSender.user,
              text: 'Pesan lama',
              createdAt: now.subtract(const Duration(days: 2)),
              expiresAt: now.add(const Duration(hours: 1)), // valid on disk initially
              turnIndex: 1,
            ),
          ],
        );
        final coldCtrl = coldContainer.read(
          aiAssistantControllerProvider.notifier,
        );
        await coldCtrl.restoreHistoryForAccount('cust-a');
        expect(
          coldContainer.read(aiAssistantControllerProvider).isShowingOfflineCache,
          isTrue,
        );
        // Rekonsiliasi terhadap server otoritatif mengeluarkan expiredConvId dari UI dan storage.
        await coldCtrl.loadConversations(bearerToken: 'tok-a');
        expect(
          coldContainer.read(aiAssistantControllerProvider).conversationId,
          isNull,
        );
        expect(
          coldContainer.read(aiAssistantControllerProvider).messages,
          isEmpty,
        );
        expect(
          (await storage.readHistory(
            envOrigin: envOrigin,
            accountId: 'cust-a',
          ))
              .isEmpty,
          isTrue,
        );
      },
    );
  });
}
