import 'dart:async';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';

import 'package:kantin_cerdas/core/network/kc_api_exception.dart';
import 'package:kantin_cerdas/features/ai/application/ai_controller.dart';
import 'package:kantin_cerdas/features/ai/application/ai_state.dart';
import 'package:kantin_cerdas/features/ai/data/repositories/ai_repository.dart';
import 'package:kantin_cerdas/features/ai/data/storage/kc_ai_chat_storage.dart';
import 'package:kantin_cerdas/features/ai/presentation/pages/food_assistant_page.dart';
import 'package:kantin_cerdas/theme/kc_theme_exports.dart';

Widget _wrap(Widget child) => MaterialApp(theme: KcTheme.light, home: child);

AiMenuRecommendationDto _sampleRecommendation({
  String id = 'menu-1',
  bool isOrderable = true,
}) {
  return AiMenuRecommendationDto(
    id: id,
    name: 'Nasi Goreng Ayam',
    description: 'Nasi goreng hangat dengan telur',
    category: 'Makanan Berat',
    price: 15000,
    hasPhoto: false,
    isAvailable: isOrderable,
    isOrderable: isOrderable,
    availabilityLabel: isOrderable
        ? 'Tersedia · Kantin Buka'
        : 'Kantin Tutup (Informasi)',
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
}

AiQuotaSnapshotDto _tokenQuota({
  int limit = 4000,
  int used = 800,
  int reserved = 0,
  String date = '2026-12-07',
}) => AiQuotaSnapshotDto(
  jakartaDate: date,
  dailyTokenLimit: limit,
  usedTokens: used,
  reservedTokens: reserved,
  remainingTokens: (limit - used - reserved).clamp(0, limit),
  resetSchedule: '00:00 WIB (Asia/Jakarta)',
  projectCapConfigured: true,
  projectQuotaKnown: true,
  projectRemainingTokens: 150000,
);

class _FakeAiRepository implements AiRepository {
  int chatCalls = 0;
  int deleteCalls = 0;
  final List<String> seenIdempotencyKeys = [];
  final List<String?> seenConversationIds = [];
  bool providerReady = true;
  AiQuotaSnapshotDto statusQuota = _tokenQuota(used: 800);
  KcApiException? nextError;
  KcApiException? nextDeleteError;
  AiChatResultDto? nextChatResult;

  @override
  Future<AiStatusSnapshotDto> getStatus({required String bearerToken}) async {
    if (nextError != null) throw nextError!;
    return AiStatusSnapshotDto(
      providerEnabled: providerReady,
      providerReady: providerReady,
      reasonCode: providerReady ? 'ready' : 'provider_disabled',
      reasonMessage: providerReady
          ? 'Bow Wow siap digunakan.'
          : 'Bow Wow sedang dinonaktifkan sementara.',
      quota: statusQuota,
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
    seenIdempotencyKeys.add(idempotencyKey);
    seenConversationIds.add(conversationId);
    if (nextError != null) {
      final err = nextError!;
      nextError = null;
      throw err;
    }
    return nextChatResult ??
        AiChatResultDto(
          status: AiResponseStatus.aiResponse,
          conversationId:
              conversationId ?? '88888888-8888-4888-8888-000000000001',
          turnIndex: 1,
          reply: 'Coba Nasi Goreng Ayam di Kantin Bu Sari, harganya Rp15.000.',
          recommendations: [_sampleRecommendation()],
          quota: _tokenQuota(used: 860),
          turnUsage: const AiTurnTokenUsageDto(
            userInputTokens: 20,
            userOutputTokens: 40,
            userTotalTokens: 60,
            billedUserTokens: 60,
          ),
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
  }) async {
    deleteCalls++;
    if (nextDeleteError != null) {
      final err = nextDeleteError!;
      nextDeleteError = null;
      throw err;
    }
    return AiDeleteHistoryResultDto(
      deleted: true,
      conversationId: conversationId,
      deletedMessages: 2,
      scrubbedSnapshots: 1,
    );
  }
}

void main() {
  group('AiAssistantController (Bow Wow v2 — Token Quota, Idempotency & Hard Delete)', () {
    test(
      'tidak memalsukan kuota sebelum loadStatus, mengirim Idempotency-Key wajib, dan menjaga conversationId',
      () async {
        final fakeRepo = _FakeAiRepository();
        final storage = InMemoryKcAiChatStorage();
        final container = ProviderContainer(
          overrides: [
            aiRepositoryProvider.overrideWithValue(fakeRepo),
            kcAiChatStorageProvider.overrideWithValue(storage),
          ],
        );
        addTearDown(container.dispose);

        expect(
          container.read(aiAssistantControllerProvider).verifiedQuota,
          isNull,
        );

        await container
            .read(aiAssistantControllerProvider.notifier)
            .loadStatus(bearerToken: 'token-cust');

        final afterStatus = container.read(aiAssistantControllerProvider);
        expect(afterStatus.verifiedQuota?.dailyTokenLimit, 4000);
        expect(afterStatus.verifiedQuota?.remainingTokens, 3200);
        expect(afterStatus.canSendMessage, isTrue);

        final ok = await container
            .read(aiAssistantControllerProvider.notifier)
            .sendMessage('Rekomendasi makan siang', bearerToken: 'token-cust');
        expect(ok, isTrue);
        expect(fakeRepo.chatCalls, 1);
        expect(fakeRepo.seenIdempotencyKeys.single, startsWith('bw-'));
        expect(fakeRepo.seenConversationIds.single, isNull);

        final state = container.read(aiAssistantControllerProvider);
        expect(state.conversationId, '88888888-8888-4888-8888-000000000001');
        expect(state.verifiedQuota?.remainingTokens, 3140);
        expect(state.messages, hasLength(2));
      },
    );

    test(
      'clearHistory (FINAL-004) memanggil hard-delete di server dan menolak menipu user saat server gagal',
      () async {
        final fakeRepo = _FakeAiRepository();
        final storage = InMemoryKcAiChatStorage();
        final container = ProviderContainer(
          overrides: [
            aiRepositoryProvider.overrideWithValue(fakeRepo),
            kcAiChatStorageProvider.overrideWithValue(storage),
          ],
        );
        addTearDown(container.dispose);
        final ctrl = container.read(aiAssistantControllerProvider.notifier);

        expect(
          await ctrl.sendMessage('Halo Bow Wow', bearerToken: 'token-cust'),
          isTrue,
        );
        expect(container.read(aiAssistantControllerProvider).messages, hasLength(2));

        // Server network failure -> MUST NOT wipe messages locally or lie!
        fakeRepo.nextDeleteError = KcApiException.network();
        final failedDelete = await ctrl.clearHistory(
          accountId: 'cust-1',
          bearerToken: 'token-cust',
        );
        expect(failedDelete, isFalse);
        expect(fakeRepo.deleteCalls, 1);
        expect(container.read(aiAssistantControllerProvider).messages, hasLength(2));
        expect(container.read(aiAssistantControllerProvider).errorMessage, isNotNull);

        // Server confirms delete -> wipes server + local cleanly
        final okDelete = await ctrl.clearHistory(
          accountId: 'cust-1',
          bearerToken: 'token-cust',
        );
        expect(okDelete, isTrue);
        expect(fakeRepo.deleteCalls, 2);
        expect(container.read(aiAssistantControllerProvider).messages, isEmpty);
        expect(container.read(aiAssistantControllerProvider).conversationId, isNull);
      },
    );
  });

  group('UI-AI-001 FoodAssistantPage (Bow Wow Branding, Token Quota, Unavailable/Exhausted UX)', () {
    Future<void> exerciseProgressiveReveal(
      WidgetTester tester,
      Size size,
    ) async {
      tester.view.devicePixelRatio = 1;
      tester.view.physicalSize = size;
      addTearDown(tester.view.resetDevicePixelRatio);
      addTearDown(tester.view.resetPhysicalSize);
      var sends = 0;

      Future<void> tapVisibleButton(String label, {bool first = false}) async {
        final matches = find.widgetWithText(TextButton, label);
        final target = first ? matches.first : matches;
        expect(target, findsOneWidget);
        await Scrollable.ensureVisible(
          tester.element(target),
          alignment: 0.5,
          duration: Duration.zero,
        );
        await tester.pumpAndSettle();
        expect(target.hitTestable(), findsOneWidget);
        await tester.tap(target);
        await tester.pumpAndSettle();
      }

      String? opened;
      await tester.pumpWidget(
        _wrap(
          FoodAssistantPage(
            aiState: AiAssistantState(
              messages: [
                AiChatMessage(
                  id: 'many',
                  sender: AiMessageSender.assistant,
                  text: 'Ini beberapa pilihan menu yang cocok untukmu.',
                  createdAt: DateTime.utc(2026, 12, 7),
                  recommendations: [
                    for (var i = 0; i < 12; i++)
                      _sampleRecommendation(id: 'menu-$i'),
                  ],
                ),
              ],
            ),
            onSendMessage: (_) async {
              sends++;
              return true;
            },
            onOpenMenuDetail: (item) => opened = item.id,
          ),
        ),
      );
      expect(find.text('5 dari 12 menu'), findsOneWidget);
      expect(find.text('Lihat Detail'), findsNWidgets(5));
      await tapVisibleButton('Lihat lainnya');
      expect(find.text('10 dari 12 menu'), findsOneWidget);
      expect(find.text('Lihat Detail'), findsNWidgets(10));
      await tapVisibleButton('Lihat lainnya');
      expect(find.text('12 dari 12 menu'), findsOneWidget);
      expect(find.text('Lihat Detail'), findsNWidgets(12));
      await tapVisibleButton('Lihat Detail', first: true);
      expect(opened, 'menu-0');
      await tapVisibleButton('Ringkas');
      expect(find.text('5 dari 12 menu'), findsOneWidget);
      expect(sends, 0);
      expect(tester.takeException(), isNull);
    }

    testWidgets(
      'progressive reveal shows counts, preserves read-only Lihat Detail and works on narrow viewport',
      (tester) async {
        await exerciseProgressiveReveal(tester, const Size(390, 844));
        await exerciseProgressiveReveal(tester, const Size(320, 740));
      },
    );

    testWidgets(
      'menampilkan branding Bow Wow (bukan Gemini), format kuota token terverifikasi, dan privacy disclosure',
      (tester) async {
        await tester.pumpWidget(
          _wrap(
            FoodAssistantPage(
              aiState: AiAssistantState(
                verifiedQuota: _tokenQuota(limit: 4000, used: 750),
                statusSnapshot: AiStatusSnapshotDto(
                  providerEnabled: true,
                  providerReady: true,
                  reasonCode: 'ready',
                  reasonMessage: 'Bow Wow siap.',
                  quota: _tokenQuota(limit: 4000, used: 750),
                ),
              ),
              onSendMessage: (_) async => true,
              onOpenMenuDetail: (_) {},
            ),
          ),
        );

        expect(find.text('Bow Wow'), findsOneWidget);
        expect(find.text('Asisten Kantin Cerdas'), findsOneWidget);
        expect(find.textContaining('Gemini'), findsNothing);
        expect(find.text('3.250 / 4.000 token'), findsOneWidget);
        expect(find.textContaining('Reset 00:00 WIB'), findsOneWidget);
        expect(find.textContaining('layanan AI pihak ketiga'), findsOneWidget);
      },
    );

    testWidgets(
      'A3 #10-#12: saat kuota habis atau Bow Wow tidak tersedia, menonaktifkan kirim pesan baru, mempertahankan riwayat chat, dan menampilkan tombol Buka Pencarian Kantin',
      (tester) async {
        var openedSearch = 0;
        var sends = 0;
        await tester.pumpWidget(
          _wrap(
            FoodAssistantPage(
              aiState: AiAssistantState(
                verifiedQuota: _tokenQuota(limit: 4000, used: 4000),
                messages: [
                  AiChatMessage(
                    id: 'u1',
                    sender: AiMessageSender.user,
                    text: 'Riwayat sebelumnya yang tetap harus terbaca',
                    createdAt: DateTime.utc(2026, 12, 7, 5),
                  ),
                  AiChatMessage(
                    id: 'a1',
                    sender: AiMessageSender.assistant,
                    text: 'Jawaban Bow Wow sebelumnya tetap utuh.',
                    createdAt: DateTime.utc(2026, 12, 7, 5),
                    recommendations: [_sampleRecommendation()],
                  ),
                ],
              ),
              onSendMessage: (_) async {
                sends++;
                return true;
              },
              onOpenMenuDetail: (_) {},
              onOpenCatalogSearch: () => openedSearch++,
            ),
          ),
        );

        // History remains readable!
        expect(
          find.text('Riwayat sebelumnya yang tetap harus terbaca'),
          findsOneWidget,
        );
        expect(
          find.text('Jawaban Bow Wow sebelumnya tetap utuh.'),
          findsOneWidget,
        );
        expect(find.text('Lihat Detail'), findsOneWidget);
        expect(find.textContaining('Tambah ke Keranjang'), findsNothing);
        expect(find.textContaining('Checkout'), findsNothing);

        // Quota badge & exhausted banner + Cari button
        expect(find.text('0 / 4.000 token'), findsOneWidget);
        expect(find.text('Buka Pencarian Kantin'), findsOneWidget);

        // Send button is disabled (A3 #11)
        final sendBtn = tester.widget<IconButton>(
          find.widgetWithIcon(IconButton, Icons.send_rounded),
        );
        expect(sendBtn.onPressed, isNull);
        expect(sends, 0);

        // Clicking Buka Pencarian Kantin invokes navigation callback
        await tester.tap(find.text('Buka Pencarian Kantin'));
        await tester.pumpAndSettle();
        expect(openedSearch, 1);
      },
    );

    testWidgets(
      'header Bow Wow tetap rapi pada lebar sempit dan font scale 2x',
      (tester) async {
        tester.view.devicePixelRatio = 1;
        addTearDown(tester.view.resetDevicePixelRatio);
        addTearDown(tester.view.resetPhysicalSize);
        for (final width in [320.0, 360.0, 412.0]) {
          tester.view.physicalSize = Size(width, 800);
          await tester.pumpWidget(
            MaterialApp(
              theme: KcTheme.light,
              builder: (context, child) => MediaQuery(
                data: MediaQuery.of(
                  context,
                ).copyWith(textScaler: const TextScaler.linear(2)),
                child: child!,
              ),
              home: FoodAssistantPage(
                aiState: const AiAssistantState(),
                onSendMessage: (_) async => true,
                onOpenMenuDetail: (_) {},
              ),
            ),
          );
          await tester.pump();
          expect(find.byIcon(Icons.smart_toy_rounded), findsOneWidget);
          expect(find.text('Bow Wow'), findsOneWidget);
          expect(tester.takeException(), isNull);
        }
      },
    );

    testWidgets(
      'accepted composer clears immediately and retryable failure preserves draft and shows Coba lagi',
      (tester) async {
        final result = Completer<bool>();
        var calls = 0;
        await tester.pumpWidget(
          _wrap(
            FoodAssistantPage(
              aiState: const AiAssistantState(lastErrorRetryable: true),
              onSendMessage: (_) async => false,
              onSendWithAdmission: (text, accepted) {
                calls++;
                accepted();
                return result.future;
              },
              onOpenMenuDetail: (_) {},
            ),
          ),
        );
        await tester.enterText(find.byType(TextField), 'first message');
        await tester.tap(find.byTooltip('Kirim pertanyaan'));
        await tester.pump();
        expect(
          tester.widget<TextField>(find.byType(TextField)).controller!.text,
          isEmpty,
        );
        await tester.enterText(find.byType(TextField), 'new draft');
        expect(calls, 1);
        result.complete(false);
        await tester.pumpAndSettle();
        expect(
          tester.widget<TextField>(find.byType(TextField)).controller!.text,
          'new draft',
        );
        expect(find.text('Coba lagi'), findsOneWidget);
      },
    );
  });
}
