import 'dart:async';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';

import 'package:kantin_cerdas/core/network/kc_api_exception.dart';
import 'package:kantin_cerdas/features/ai/application/ai_controller.dart';
import 'package:kantin_cerdas/features/ai/application/ai_state.dart';
import 'package:kantin_cerdas/features/ai/data/repositories/ai_repository.dart';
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
      block: 'Blok A',
      waitMinutes: 10,
      isOpen: true,
      ownerIsActive: true,
    ),
  );
}

class _FakeAiRepository implements AiRepository {
  int chatCalls = 0;
  int recommendationCalls = 0;
  KcApiException? nextError;
  AiChatResultDto? nextChatResult;

  @override
  Future<AiStatusSnapshotDto> getStatus({required String bearerToken}) async {
    if (nextError != null) throw nextError!;
    return const AiStatusSnapshotDto(
      providerEnabled: false,
      providerReady: false,
      model: 'gemini',
      fallbackActive: true,
      reasonCode: 'AI_PROVIDER_DISABLED',
      reasonMessage: 'Mode Catalog Fallback aktif.',
      quota: AiQuotaSnapshotDto(
        jakartaDate: '2026-11-27',
        dailyLimit: 10,
        usedToday: 3,
        remainingToday: 7,
        resetSchedule: '00:00 WIB (Asia/Jakarta)',
        projectCapConfigured: false,
        projectQuotaKnown: false,
      ),
    );
  }

  @override
  Future<AiChatResultDto> chat({
    required String bearerToken,
    required String message,
    int? maxBudget,
    bool? includeUnavailable,
  }) async {
    chatCalls++;
    if (nextError != null) throw nextError!;
    return nextChatResult ??
        AiChatResultDto(
          status: AiResponseStatus.catalogFallback,
          reply: 'Berikut menu dari katalog nyata.',
          recommendations: [_sampleRecommendation()],
          isGeneralCulinary: false,
          isVerifiedCatalogData: true,
          hasUncertaintyNotice: false,
          fallbackUsed: true,
          fallbackReason: 'provider_disabled',
          providerEnabled: false,
          providerModel: '',
          quota: const AiQuotaSnapshotDto(
            jakartaDate: '2026-11-27',
            dailyLimit: 10,
            usedToday: 3,
            remainingToday: 7,
            resetSchedule: '00:00 WIB (Asia/Jakarta)',
            projectCapConfigured: false,
            projectQuotaKnown: false,
          ),
        );
  }

  @override
  Future<AiCatalogRecommendationsDto> recommendCatalog({
    required String bearerToken,
    String query = '',
    int? maxBudget,
    bool includeUnavailable = false,
  }) async {
    recommendationCalls++;
    if (nextError != null) throw nextError!;
    return AiCatalogRecommendationsDto(
      items: [_sampleRecommendation(id: 'menu-fallback')],
      quota: const AiQuotaSnapshotDto(
        jakartaDate: '2026-11-27',
        dailyLimit: 10,
        usedToday: 3,
        remainingToday: 7,
        resetSchedule: '00:00 WIB (Asia/Jakarta)',
        projectCapConfigured: false,
        projectQuotaKnown: false,
      ),
    );
  }
}

void main() {
  group('AiAssistantController (Kuota Terverifikasi & Catalog Fallback)', () {
    test(
      'tidak hardcode 10/10 sebelum loadStatus; fallback katalog tidak memanggil /ai/chat',
      () async {
        final fakeRepo = _FakeAiRepository();
        final container = ProviderContainer(
          overrides: [aiRepositoryProvider.overrideWithValue(fakeRepo)],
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
        expect(afterStatus.verifiedQuota?.remainingToday, 7);
        expect(afterStatus.isFallbackModeActive, isTrue);

        // Catalog fallback langsung ke /ai/recommendations (0 panggilan /ai/chat)
        final ok = await container
            .read(aiAssistantControllerProvider.notifier)
            .searchCatalogFallback('nasi', bearerToken: 'token-cust');

        expect(ok, isTrue);
        expect(fakeRepo.recommendationCalls, 1);
        expect(fakeRepo.chatCalls, 0);
        final state = container.read(aiAssistantControllerProvider);
        expect(state.verifiedQuota?.remainingToday, 7);
        expect(state.messages.last.recommendations.first.id, 'menu-fallback');
      },
    );

    test(
      'sendMessage saat error mengembalikan false agar input user tidak hilang',
      () async {
        final fakeRepo = _FakeAiRepository()
          ..nextError = KcApiException.network();
        final container = ProviderContainer(
          overrides: [aiRepositoryProvider.overrideWithValue(fakeRepo)],
        );
        addTearDown(container.dispose);

        final ok = await container
            .read(aiAssistantControllerProvider.notifier)
            .sendMessage('Rekomendasi hemat', bearerToken: 'token-cust');

        expect(ok, isFalse);
        final state = container.read(aiAssistantControllerProvider);
        expect(state.messages, isEmpty);
        expect(state.errorMessage, isNotNull);
      },
    );
  });

  group('UI-AI-001 FoodAssistantPage', () {
    Future<void> exerciseProgressiveReveal(
      WidgetTester tester,
      Size size,
    ) async {
      tester.view.devicePixelRatio = 1;
      tester.view.physicalSize = size;
      addTearDown(tester.view.resetDevicePixelRatio);
      addTearDown(tester.view.resetPhysicalSize);
      var sends = 0;
      var catalogSearches = 0;
      final disclosed = <(String, int)>[];
      Future<void> tapVisibleButton(String label, {bool first = false}) async {
        final matches = find.widgetWithText(TextButton, label);
        final target = first ? matches.first : matches;
        expect(target, findsOneWidget);
        // Scroll the actual button (not its Text child) to the center, then
        // pump the viewport before checking hit testing and tapping.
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
                  text: 'Menampilkan 12 dari 211 menu yang cocok.',
                  createdAt: DateTime.utc(2026, 12, 4),
                  recommendations: [
                    for (var i = 0; i < 12; i++)
                      _sampleRecommendation(id: 'menu-$i'),
                  ],
                  fallbackUsed: true,
                  fallbackReason: 'deterministic_catalog',
                ),
              ],
            ),
            onSendMessage: (_) async {
              sends++;
              return true;
            },
            onSearchCatalogFallback: (_) async {
              catalogSearches++;
              return true;
            },
            onOpenMenuDetail: (item) => opened = item.id,
            onCardsDisclosed: (id, count) => disclosed.add((id, count)),
          ),
        ),
      );
      expect(find.text('5 dari 12 kartu'), findsOneWidget);
      expect(find.text('Lihat Detail'), findsNWidgets(5));
      expect(
        find.text('Menampilkan 12 dari 211 menu yang cocok.'),
        findsOneWidget,
      );
      await tapVisibleButton('Lihat lainnya');
      expect(find.text('10 dari 12 kartu'), findsOneWidget);
      expect(find.text('Lihat Detail'), findsNWidgets(10));
      await tapVisibleButton('Lihat lainnya');
      expect(find.text('12 dari 12 kartu'), findsOneWidget);
      expect(find.text('Lihat Detail'), findsNWidgets(12));
      await tapVisibleButton('Lihat Detail', first: true);
      expect(opened, 'menu-0');
      await tapVisibleButton('Ringkas');
      expect(find.text('5 dari 12 kartu'), findsOneWidget);
      expect(find.text('Lihat Detail'), findsNWidgets(5));
      expect(sends, 0);
      expect(catalogSearches, 0);
      expect(disclosed, [('many', 10), ('many', 12)]);
      expect(tester.takeException(), isNull);
    }

    testWidgets(
      'v2.0.2 progressive reveal shows counts, preserves detail action and never resends',
      (tester) async {
        await exerciseProgressiveReveal(tester, const Size(390, 844));
      },
    );

    testWidgets(
      'HOTFIX-004 progressive reveal hit tests and collapses on narrow viewport',
      (tester) async {
        await exerciseProgressiveReveal(tester, const Size(320, 740));
      },
    );

    testWidgets(
      'v2.0.2 narrow large-text recommendation layout and legacy diagnostics',
      (tester) async {
        tester.view.devicePixelRatio = 1;
        tester.view.physicalSize = const Size(320, 1000);
        addTearDown(tester.view.resetDevicePixelRatio);
        addTearDown(tester.view.resetPhysicalSize);
        final old = _sampleRecommendation();
        final long = AiMenuRecommendationDto.fromJson({
          ...old.toJson(),
          'name':
              'Nasi goreng dengan nama menu yang sangat panjang untuk pengujian',
        });
        for (final theme in [KcTheme.light, KcTheme.dark]) {
          await tester.pumpWidget(
            MaterialApp(
              theme: theme,
              builder: (context, child) => MediaQuery(
                data: MediaQuery.of(
                  context,
                ).copyWith(textScaler: const TextScaler.linear(2)),
                child: child!,
              ),
              home: FoodAssistantPage(
                aiState: AiAssistantState(
                  messages: [
                    AiChatMessage(
                      id: 'one',
                      sender: AiMessageSender.assistant,
                      text: 'AI sementara tidak tersedia (invalidOutput).',
                      createdAt: DateTime.utc(2026, 12, 4),
                      recommendations: [long],
                      fallbackUsed: true,
                      fallbackReason: 'invalidOutput',
                    ),
                  ],
                ),
                onSendMessage: (_) async => true,
                onOpenMenuDetail: (_) {},
              ),
            ),
          );
          await tester.pump();
          expect(find.textContaining('invalidOutput'), findsNothing);
          expect(find.text(long.name), findsOneWidget);
          expect(find.text('Lihat Detail'), findsOneWidget);
          expect(tester.takeException(), isNull);
        }
      },
    );

    testWidgets(
      'FIX-004 header remains readable at narrow widths and large text',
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
          expect(find.text('Food Assistant'), findsOneWidget);
          expect(tester.takeException(), isNull);
        }
      },
    );

    testWidgets(
      'tanpa kuota hardcoded 10/10 bila null, kartu katalog hanya punya Lihat Detail tanpa tambah keranjang',
      (tester) async {
        AiMenuRecommendationDto? openedMenu;
        await tester.pumpWidget(
          _wrap(
            FoodAssistantPage(
              aiState: AiAssistantState(
                messages: [
                  AiChatMessage(
                    id: 'm1',
                    sender: AiMessageSender.assistant,
                    text: 'Ditemukan 1 menu dari katalog nyata.',
                    createdAt: DateTime.utc(2026, 11, 27, 5),
                    recommendations: [_sampleRecommendation()],
                    fallbackUsed: true,
                  ),
                ],
              ),
              onSendMessage: (_) async => true,
              onOpenMenuDetail: (item) => openedMenu = item,
            ),
          ),
        );

        expect(find.byIcon(Icons.smart_toy_rounded), findsOneWidget);
        expect(find.text('Food Assistant'), findsOneWidget);
        expect(find.textContaining('10/10'), findsNothing);
        expect(find.text('Kantin Bu Sari'), findsOneWidget);
        expect(find.text('Nasi Goreng Ayam'), findsOneWidget);
        expect(find.text('Rp15.000'), findsOneWidget);
        expect(find.text('Lihat Detail'), findsOneWidget);
        expect(find.textContaining('Tambah ke Keranjang'), findsNothing);
        expect(find.textContaining('Checkout'), findsNothing);

        await tester.tap(find.text('Lihat Detail'));
        await tester.pumpAndSettle();
        expect(openedMenu?.id, 'menu-1');
      },
    );

    testWidgets(
      'balasan kuliner umum menampilkan label bukan item katalog & kuota terverifikasi tampil jika ada',
      (tester) async {
        await tester.pumpWidget(
          _wrap(
            FoodAssistantPage(
              aiState: AiAssistantState(
                verifiedQuota: const AiQuotaSnapshotDto(
                  jakartaDate: '2026-11-27',
                  dailyLimit: 10,
                  usedToday: 4,
                  remainingToday: 6,
                  resetSchedule: '00:00 WIB (Asia/Jakarta)',
                  projectCapConfigured: false,
                  projectQuotaKnown: false,
                ),
                messages: [
                  AiChatMessage(
                    id: 'm-gen',
                    sender: AiMessageSender.assistant,
                    text: 'Kamu bisa membuat telur dadar sayur sederhana.',
                    createdAt: DateTime.utc(2026, 11, 27, 5),
                    isGeneralCulinary: true,
                  ),
                ],
              ),
              onSendMessage: (_) async => true,
              onOpenMenuDetail: (_) {},
            ),
          ),
        );

        expect(find.text('6/10 · WIB'), findsOneWidget);
        expect(
          find.textContaining('Bukan item katalog yang dapat dibeli'),
          findsOneWidget,
        );
      },
    );

    testWidgets('ketikan user tetap dipertahankan ketika onSendMessage gagal', (
      tester,
    ) async {
      await tester.pumpWidget(
        _wrap(
          FoodAssistantPage(
            aiState: const AiAssistantState(),
            onSendMessage: (_) async => false,
            onOpenMenuDetail: (_) {},
          ),
        ),
      );

      await tester.enterText(find.byType(TextField), 'Menu pedas di bawah 20k');
      await tester.tap(find.byTooltip('Kirim pertanyaan'));
      await tester.pumpAndSettle();

      expect(find.text('Menu pedas di bawah 20k'), findsOneWidget);
    });
    testWidgets(
      'accepted composer clears immediately and failure preserves newer draft',
      (tester) async {
        final result = Completer<bool>();
        var calls = 0;
        await tester.pumpWidget(
          _wrap(
            FoodAssistantPage(
              aiState: const AiAssistantState(),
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
        expect(find.textContaining('Coba lagi'), findsOneWidget);
      },
    );
  });
}
