import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:kantin_cerdas/features/ai/application/ai_state.dart';
import 'package:kantin_cerdas/features/ai/presentation/pages/food_assistant_page.dart';
import 'package:kantin_cerdas/features/ai/presentation/widgets/conversation_history_panel.dart';
import 'package:kantin_cerdas/theme/kc_theme_exports.dart';

AiQuotaSnapshotDto _sampleQuota({int used = 600}) => AiQuotaSnapshotDto(
  jakartaDate: '2026-12-07',
  dailyTokenLimit: 4000,
  usedTokens: used,
  reservedTokens: 0,
  remainingTokens: (4000 - used).clamp(0, 4000),
  resetSchedule: '00:00 WIB (Asia/Jakarta)',
  projectCapConfigured: true,
  projectQuotaKnown: true,
  projectRemainingTokens: 150000,
);

List<AiConversationSummaryDto> _sampleConversations() => const [
  AiConversationSummaryDto(
    id: 'c-1',
    title: 'Rekomendasi makan siang hemat',
    turnCount: 2,
    createdAt: '2026-12-07T04:00:00Z',
    updatedAt: '2026-12-07T04:00:00Z', // 11:00 WIB -> Hari ini
  ),
  AiConversationSummaryDto(
    id: 'c-2',
    title: 'Minuman dingin blok B',
    turnCount: 1,
    createdAt: '2026-12-06T05:00:00Z',
    updatedAt: '2026-12-06T05:00:00Z', // 12:00 WIB kemarin -> Kemarin
  ),
  AiConversationSummaryDto(
    id: 'c-3',
    title: 'Menu diet rendah kalori',
    turnCount: 3,
    createdAt: '2026-12-02T05:00:00Z',
    updatedAt: '2026-12-02T05:00:00Z', // 5 hari lalu -> 7 hari terakhir
  ),
  AiConversationSummaryDto(
    id: 'c-4',
    title: 'Perbandingan harga mie ayam',
    turnCount: 1,
    createdAt: '2026-11-20T05:00:00Z',
    updatedAt: '2026-11-20T05:00:00Z', // > 7 hari -> Lebih lama
  ),
];

AiMenuRecommendationDto _sampleRec() => const AiMenuRecommendationDto(
  id: 'menu-detail-1',
  name: 'Nasi Goreng Kampung',
  description: 'Nasi goreng hangat spesial',
  category: 'Makanan Berat',
  price: 15000,
  hasPhoto: false,
  isAvailable: true,
  isOrderable: true,
  availabilityLabel: 'Tersedia · Kantin Buka',
  stall: AiStallSummaryDto(
    id: 'stall-1',
    name: 'Kantin Bu Ani',
    campus: 'Kampus Utama',
    block: 'Blok A',
    waitMinutes: 8,
    isOpen: true,
    ownerIsActive: true,
  ),
);

void main() {
  DateTime fixedClock() => DateTime.utc(2026, 12, 7, 5, 0); // 12:00 WIB

  group('Bow Wow Multi-Conversation UI & Adaptive Navigation (Decision 2, CHAT-001..035)', () {
    testWidgets(
      'mobile (< 840dp): preserves Back button, disables edge-swipe drawer, opens History Drawer with Asia/Jakarta groups, Rename validation, Delete confirm & cancel',
      (tester) async {
        tester.view.devicePixelRatio = 1;
        tester.view.physicalSize = const Size(390, 844);
        addTearDown(tester.view.resetDevicePixelRatio);
        addTearDown(tester.view.resetPhysicalSize);

        var newChatCount = 0;
        String? selectedId;
        String? renamedTitle;
        final deletedIds = <String>[];
        final searches = <String>[];

        final page = FoodAssistantPage(
          aiState: AiAssistantState(
            conversationId: 'c-1',
            activeConversationTitle: 'Rekomendasi makan siang hemat',
            verifiedQuota: _sampleQuota(),
            conversations: _sampleConversations(),
            messages: [
              AiChatMessage(
                id: 'u1',
                sender: AiMessageSender.user,
                text: 'Rekomendasi makan siang hemat',
                createdAt: DateTime.utc(2026, 12, 7, 4),
              ),
              AiChatMessage(
                id: 'a1',
                sender: AiMessageSender.assistant,
                text: 'Ini menu hemat pilihan Bow Wow.',
                createdAt: DateTime.utc(2026, 12, 7, 4),
                recommendations: [_sampleRec()],
              ),
            ],
          ),
          onSendMessage: (_) async => true,
          onOpenMenuDetail: (_) {},
          onNewChat: () => newChatCount++,
          onSelectConversation: (id) => selectedId = id,
          onRenameConversation: (id, title) async {
            renamedTitle = '$id:$title';
            return null;
          },
          onDeleteConversation: (id) async {
            deletedIds.add(id);
            return true;
          },
          onSearchConversations: searches.add,
          onLoadMoreConversations: () {},
          onRefreshConversations: () {},
          clock: fixedClock,
        );

        // Push FoodAssistantPage ke Navigator agar canPop == true untuk uji tombol Back.
        await tester.pumpWidget(
          MaterialApp(
            theme: KcTheme.light,
            home: Builder(
              builder: (context) => Scaffold(
                body: Center(
                  child: ElevatedButton(
                    onPressed: () => Navigator.of(context).push(
                      MaterialPageRoute<void>(builder: (_) => page),
                    ),
                    child: const Text('Buka Bow Wow'),
                  ),
                ),
              ),
            ),
          ),
        );
        await tester.tap(find.text('Buka Bow Wow'));
        await tester.pumpAndSettle();

        // Tombol Back, identitas Bow Wow, judul aktif, serta tombol Riwayat dan New Chat tersedia.
        expect(find.byType(BackButton), findsOneWidget);
        expect(find.text('Bow Wow'), findsOneWidget);
        expect(
          find.descendant(
            of: find.byType(AppBar),
            matching: find.text('Rekomendasi makan siang hemat'),
          ),
          findsOneWidget,
        );
        expect(find.byTooltip('Riwayat percakapan'), findsOneWidget);
        expect(find.byTooltip('Percakapan baru'), findsOneWidget);

        // Edge-swipe untuk membuka drawer dinonaktifkan.
        final scaffold = tester.widget<Scaffold>(find.byType(Scaffold).last);
        expect(scaffold.drawerEnableOpenDragGesture, isFalse);

        // Buka Drawer Riwayat.
        await tester.tap(find.byTooltip('Riwayat percakapan'));
        await tester.pumpAndSettle();

        // Grup tanggal Asia/Jakarta dirender (CHAT-016).
        expect(find.text('Hari ini'), findsOneWidget);
        expect(find.text('Kemarin'), findsOneWidget);
        expect(find.text('7 hari terakhir'), findsOneWidget);
        expect(find.text('Lebih lama'), findsOneWidget);
        expect(find.text('Minuman dingin blok B'), findsOneWidget);

        // Uji validasi dialog Ubah Judul (CHAT-010) dan penyimpanan judul valid (CHAT-009).
        final firstMenu = find.byTooltip('Opsi percakapan').first;
        await tester.tap(firstMenu);
        await tester.pumpAndSettle();
        await tester.tap(find.text('Ganti judul'));
        await tester.pumpAndSettle();
        expect(find.byType(RenameConversationDialog), findsOneWidget);

        // Input spasi kosong memunculkan pesan error validasi.
        await tester.enterText(
          find.descendant(
            of: find.byType(RenameConversationDialog),
            matching: find.byType(TextField),
          ),
          '   ',
        );
        await tester.tap(find.text('Simpan'));
        await tester.pumpAndSettle();
        expect(find.text('Judul percakapan tidak boleh kosong.'), findsOneWidget);
        expect(renamedTitle, isNull);

        // Input judul Unicode valid disimpan dan menutup dialog.
        await tester.enterText(
          find.descendant(
            of: find.byType(RenameConversationDialog),
            matching: find.byType(TextField),
          ),
          '🍜 Makan Siang Hemat',
        );
        await tester.tap(find.text('Simpan'));
        await tester.pumpAndSettle();
        expect(renamedTitle, 'c-1:🍜 Makan Siang Hemat');
        expect(find.byType(RenameConversationDialog), findsNothing);

        // Uji pembatalan penghapusan percakapan (CHAT-012).
        await tester.tap(find.byTooltip('Opsi percakapan').first);
        await tester.pumpAndSettle();
        await tester.tap(find.text('Hapus'));
        await tester.pumpAndSettle();
        expect(find.text('Hapus percakapan?'), findsOneWidget);
        await tester.tap(find.text('Batal'));
        await tester.pumpAndSettle();
        expect(deletedIds, isEmpty);

        // Uji konfirmasi penghapusan percakapan (CHAT-011).
        await tester.tap(find.byTooltip('Opsi percakapan').first);
        await tester.pumpAndSettle();
        await tester.tap(find.text('Hapus'));
        await tester.pumpAndSettle();
        await tester.tap(find.widgetWithText(FilledButton, 'Hapus'));
        await tester.pumpAndSettle();
        expect(deletedIds, ['c-1']);

        // Memilih percakapan menutup Drawer mobile (CHAT-005).
        await tester.tap(find.text('Minuman dingin blok B'));
        await tester.pumpAndSettle();
        expect(selectedId, 'c-2');
        expect(find.byType(Drawer), findsNothing);

        // Aksi Percakapan Baru di AppBar bekerja.
        await tester.tap(find.byTooltip('Percakapan baru'));
        await tester.pumpAndSettle();
        expect(newChatCount, 1);

        // Tombol Back kembali dengan bersih ke root Customer.
        await tester.tap(find.byType(BackButton));
        await tester.pumpAndSettle();
        expect(find.text('Buka Bow Wow'), findsOneWidget);
      },
    );

    testWidgets(
      'wide layout (>= 840dp): renders persistent 288dp left Sidebar and hides redundant mobile History button (Decision 2)',
      (tester) async {
        tester.view.devicePixelRatio = 1;
        tester.view.physicalSize = const Size(1024, 768);
        addTearDown(tester.view.resetDevicePixelRatio);
        addTearDown(tester.view.resetPhysicalSize);

        await tester.pumpWidget(
          MaterialApp(
            theme: KcTheme.light,
            home: FoodAssistantPage(
              aiState: AiAssistantState(
                conversations: _sampleConversations(),
                verifiedQuota: _sampleQuota(),
              ),
              onSendMessage: (_) async => true,
              onOpenMenuDetail: (_) {},
              onNewChat: () {},
              onSelectConversation: (_) {},
              onRenameConversation: (_, _) async => null,
              onDeleteConversation: (_) async => true,
              onSearchConversations: (_) {},
              onLoadMoreConversations: () {},
              onRefreshConversations: () {},
              clock: fixedClock,
            ),
          ),
        );
        await tester.pumpAndSettle();

        expect(find.byType(ConversationHistoryPanel), findsOneWidget);
        final panelBox = tester.renderObject<RenderBox>(
          find.byType(ConversationHistoryPanel),
        );
        expect(panelBox.size.width, kcBowWowSidebarWidth);
        // Tombol ikon Riwayat mobile disembunyikan pada lebar >= 840dp.
        expect(find.byTooltip('Riwayat percakapan'), findsNothing);
        // Aksi Percakapan Baru tetap tersedia.
        expect(find.byTooltip('Percakapan baru'), findsOneWidget);
        expect(tester.takeException(), isNull);
      },
    );

    testWidgets(
      'MC-001 UI: load-older button triggers pagination and preserves scroll position without jumping to top',
      (tester) async {
        tester.view.devicePixelRatio = 1;
        tester.view.physicalSize = const Size(390, 600);
        addTearDown(tester.view.resetDevicePixelRatio);
        addTearDown(tester.view.resetPhysicalSize);

        var loadOlderCalls = 0;
        var messages = [
          for (var i = 11; i <= 25; i++)
            AiChatMessage(
              id: 'm-$i',
              sender: i.isEven ? AiMessageSender.assistant : AiMessageSender.user,
              text: 'Pesan historis nomor $i untuk pengujian scroll preservation.',
              createdAt: DateTime.utc(2026, 12, 7, 4, i),
              turnIndex: i,
            ),
        ];
        var hasMore = true;

        late StateSetter rebuild;
        await tester.pumpWidget(
          MaterialApp(
            theme: KcTheme.light,
            home: StatefulBuilder(
              builder: (context, setState) {
                rebuild = setState;
                return FoodAssistantPage(
                  aiState: AiAssistantState(
                    conversationId: 'c-scroll',
                    activeConversationTitle: 'Chat Panjang',
                    messages: messages,
                    hasMoreOlderMessages: hasMore,
                  ),
                  onSendMessage: (_) async => true,
                  onOpenMenuDetail: (_) {},
                  onLoadOlderMessages: () async {
                    loadOlderCalls++;
                    rebuild(() {
                      messages = [
                        for (var i = 1; i <= 10; i++)
                          AiChatMessage(
                            id: 'm-$i',
                            sender: i.isEven
                                ? AiMessageSender.assistant
                                : AiMessageSender.user,
                            text:
                                'Pesan lebih lama nomor $i untuk pengujian scroll preservation.',
                            createdAt: DateTime.utc(2026, 12, 7, 3, i),
                            turnIndex: i,
                          ),
                        ...messages,
                      ];
                      hasMore = false;
                    });
                    return true;
                  },
                );
              },
            ),
          ),
        );
        await tester.pumpAndSettle();

        expect(find.text('Muat pesan sebelumnya'), findsOneWidget);
        await tester.tap(find.text('Muat pesan sebelumnya'));
        await tester.pumpAndSettle();

        expect(loadOlderCalls, 1);
        expect(find.text('Muat pesan sebelumnya'), findsNothing);
        // Setelah menyisipkan 10 pesan lebih lama, offset scroll disesuaikan > 0 agar posisi tidak melompat ke 0.
        final scrollable = tester.state<ScrollableState>(
          find.byType(Scrollable).first,
        );
        expect(scrollable.position.pixels, greaterThan(0));
        expect(tester.takeException(), isNull);
      },
    );

    testWidgets(
      'CHAT-028/029/033/034/035: Light & Dark themes, narrow 320dp + keyboard inset + landscape, unavailable/exhausted still allows history management, Lihat Detail preserved',
      (tester) async {
        tester.view.devicePixelRatio = 1;
        addTearDown(tester.view.resetDevicePixelRatio);
        addTearDown(tester.view.resetPhysicalSize);

        String? openedMenuId;
        for (final theme in [KcTheme.light, KcTheme.dark]) {
          for (final config in [
            (size: const Size(320, 640), keyboard: 240.0, scale: 1.5),
            (size: const Size(640, 360), keyboard: 0.0, scale: 1.0),
          ]) {
            tester.view.physicalSize = config.size;
            await tester.pumpWidget(
              MaterialApp(
                theme: theme,
                builder: (context, child) => MediaQuery(
                  data: MediaQuery.of(context).copyWith(
                    viewInsets: EdgeInsets.only(bottom: config.keyboard),
                    textScaler: TextScaler.linear(config.scale),
                  ),
                  child: child!,
                ),
                home: FoodAssistantPage(
                  aiState: AiAssistantState(
                    conversationId: 'c-1',
                    activeConversationTitle:
                        'Judul Percakapan Sangat Panjang Sekali Untuk Menguji Ellipsis Pada Layar Sempit',
                    verifiedQuota: _sampleQuota(used: 4000),
                    conversations: _sampleConversations(),
                    messages: [
                      AiChatMessage(
                        id: 'a-rec',
                        sender: AiMessageSender.assistant,
                        text: 'Berikut rekomendasi menu terbaik.',
                        createdAt: DateTime.utc(2026, 12, 7, 4),
                        recommendations: [_sampleRec()],
                      ),
                    ],
                  ),
                  onSendMessage: (_) async => true,
                  onOpenMenuDetail: (rec) => openedMenuId = rec.id,
                  onOpenCatalogSearch: () {},
                  onNewChat: () {},
                  onSelectConversation: (_) {},
                  onRenameConversation: (_, _) async => null,
                  onDeleteConversation: (_) async => true,
                  onSearchConversations: (_) {},
                  onLoadMoreConversations: () {},
                  onRefreshConversations: () {},
                  clock: fixedClock,
                ),
              ),
            );
            await tester.pumpAndSettle();

            // Tombol Riwayat tetap aktif meskipun kuota habis (CHAT-029).
            final historyBtn = tester.widget<IconButton>(
              find.widgetWithIcon(IconButton, Icons.history_rounded),
            );
            expect(historyBtn.onPressed, isNotNull);

            // Tombol kirim dinonaktifkan sementara Buka Pencarian Kantin tetap terjangkau tanpa overflow.
            final sendBtn = tester.widget<IconButton>(
              find.widgetWithIcon(IconButton, Icons.send_rounded),
            );
            expect(sendBtn.onPressed, isNull);
            expect(
              find.text('Buka Pencarian Kantin', skipOffstage: false),
              findsOneWidget,
            );
            expect(tester.takeException(), isNull);
          }
        }

        // Pastikan navigasi read-only Lihat Detail bekerja dengan baik (CHAT-035).
        tester.view.physicalSize = const Size(390, 844);
        await tester.pumpAndSettle();
        final detailBtn = find.widgetWithText(TextButton, 'Lihat Detail');
        await Scrollable.ensureVisible(tester.element(detailBtn));
        await tester.tap(detailBtn);
        await tester.pumpAndSettle();
        expect(openedMenuId, 'menu-detail-1');
      },
    );

    testWidgets(
      'UI polish: compact single-line composer expands multiline, non-repetitive quota exhausted state, wide column maxWidth, and historical recommendation snapshot notice',
      (tester) async {
        tester.view.devicePixelRatio = 1;
        tester.view.physicalSize = const Size(390, 844);
        addTearDown(tester.view.resetDevicePixelRatio);
        addTearDown(tester.view.resetPhysicalSize);

        String? sentText;
        String? openedMenu;

        // 1. Composer ringkas satu baris ("Tanya Bow Wow...") meluas multiline + kartu live vs historis.
        final now = DateTime.utc(2026, 12, 7, 5, 0);
        await tester.pumpWidget(
          MaterialApp(
            theme: KcTheme.light,
            home: FoodAssistantPage(
              aiState: AiAssistantState(
                conversationId: 'c-1',
                activeConversationTitle: 'Makan siang di bawah Rp15.000',
                verifiedQuota: _sampleQuota(used: 500),
                messages: [
                  AiChatMessage(
                    id: 'a-old',
                    sender: AiMessageSender.assistant,
                    text: 'Rekomendasi dari percakapan sebelumnya.',
                    createdAt: DateTime.utc(2026, 12, 7, 3, 0),
                    isHistoricalSnapshot: true,
                    recommendations: const [
                      AiMenuRecommendationDto(
                        id: 'menu-under-15k',
                        name: 'Mie Ayam Bakso',
                        description: 'Mie ayam dengan bakso sapi',
                        category: 'Makanan Berat',
                        price: 13000,
                        hasPhoto: false,
                        isAvailable: true,
                        isOrderable: true,
                        availabilityLabel: 'Tersedia · Kantin Buka',
                        stall: AiStallSummaryDto(
                          id: 'stall-1',
                          name: 'Kantin Bu Ani',
                          campus: 'Kampus Utama',
                          block: 'Blok A',
                          waitMinutes: 6,
                          isOpen: true,
                          ownerIsActive: true,
                        ),
                      ),
                    ],
                  ),
                ],
              ),
              onSendMessage: (t) async {
                sentText = t;
                return true;
              },
              onOpenMenuDetail: (rec) => openedMenu = rec.id,
              clock: () => now,
            ),
          ),
        );
        await tester.pumpAndSettle();

        // Placeholder ringkas dan tinggi composer kosong tetap kompak.
        expect(find.text('Tanya Bow Wow...'), findsOneWidget);
        final fieldFinder = find.byType(TextField);
        final emptyHeight = tester.getSize(fieldFinder).height;
        expect(emptyHeight, lessThanOrEqualTo(56));

        // Input teks panjang memperluas tinggi composer secara dinamis.
        await tester.enterText(
          fieldFinder,
          'Rekomendasi makan siang hemat di bawah Rp15.000\n'
          'dan minuman segar di kantin blok A\n'
          'yang sedang buka hari ini',
        );
        await tester.pumpAndSettle();
        final multilineHeight = tester.getSize(fieldFinder).height;
        expect(multilineHeight, greaterThan(emptyHeight));

        // Aksi kirim dari keyboard mengirimkan pesan dengan bersih.
        await tester.testTextInput.receiveAction(TextInputAction.send);
        await tester.pumpAndSettle();
        expect(sentText, contains('di bawah Rp15.000'));

        // Snapshot rekomendasi historis ditandai jelas dan aksi Lihat Detail tetap berfungsi.
        expect(
          find.textContaining('Snapshot saat percakapan'),
          findsOneWidget,
        );
        await tester.tap(find.widgetWithText(TextButton, 'Lihat Detail'));
        await tester.pumpAndSettle();
        expect(openedMenu, 'menu-under-15k');

        // 2. Pesan kuota habis tanpa pengulangan berlebih dan composer nonaktif ringkas.
        await tester.pumpWidget(
          MaterialApp(
            theme: KcTheme.dark,
            home: FoodAssistantPage(
              aiState: AiAssistantState(
                verifiedQuota: _sampleQuota(used: 4000),
              ),
              onSendMessage: (_) async => true,
              onOpenMenuDetail: (_) {},
              onOpenCatalogSearch: () {},
              clock: () => now,
            ),
          ),
        );
        await tester.pumpAndSettle();

        expect(find.text('0 / 4.000 token'), findsOneWidget);
        expect(find.text('· Reset 00:00 WIB'), findsOneWidget);
        expect(find.text('Buka Pencarian Kantin'), findsOneWidget);
        expect(find.text('Kuota harian habis'), findsOneWidget);
        // Tidak ada pengulangan "(0 / 4.000 token)" atau "Reset pada 00:00 WIB" pada banner.
        expect(find.textContaining('(0 / 4.000 token)'), findsNothing);
        expect(find.textContaining('Reset pada'), findsNothing);

        // 3. Kolom seimbang pada layar lebar (1200x800): kartu asisten dibatasi <= 560dp.
        tester.view.physicalSize = const Size(1200, 800);
        await tester.pumpWidget(
          MaterialApp(
            theme: KcTheme.light,
            home: FoodAssistantPage(
              aiState: AiAssistantState(
                conversationId: 'c-1',
                activeConversationTitle: 'Makan siang di bawah Rp15.000',
                verifiedQuota: _sampleQuota(used: 500),
                conversations: _sampleConversations(),
                messages: [
                  AiChatMessage(
                    id: 'a-wide',
                    sender: AiMessageSender.assistant,
                    text:
                        'Untuk pilihan makan siang di bawah Rp15.000, kamu bisa coba Mie Ayam Bakso Rp13.000 di Kantin Bu Ani.',
                    createdAt: now,
                    recommendations: const [
                      AiMenuRecommendationDto(
                        id: 'menu-under-15k',
                        name: 'Mie Ayam Bakso',
                        description: 'Mie ayam dengan bakso sapi',
                        category: 'Makanan Berat',
                        price: 13000,
                        hasPhoto: false,
                        isAvailable: true,
                        isOrderable: true,
                        availabilityLabel: 'Tersedia · Kantin Buka',
                        stall: AiStallSummaryDto(
                          id: 'stall-1',
                          name: 'Kantin Bu Ani',
                          campus: 'Kampus Utama',
                          block: 'Blok A',
                          waitMinutes: 6,
                          isOpen: true,
                          ownerIsActive: true,
                        ),
                      ),
                    ],
                  ),
                ],
              ),
              onSendMessage: (_) async => true,
              onOpenMenuDetail: (_) {},
              onNewChat: () {},
              onSelectConversation: (_) {},
              onRenameConversation: (_, _) async => null,
              onDeleteConversation: (_) async => true,
              onSearchConversations: (_) {},
              onLoadMoreConversations: () {},
              onRefreshConversations: () {},
              clock: () => now,
            ),
          ),
        );
        await tester.pumpAndSettle();

        final cardWidth = tester.getSize(find.byType(Card).first).width;
        expect(cardWidth, lessThanOrEqualTo(560.5));
        expect(cardWidth, greaterThanOrEqualTo(420));
        // Pesan baru (< 5 menit, isHistoricalSnapshot: false) tidak menampilkan catatan snapshot historis.
        expect(find.textContaining('Snapshot saat percakapan'), findsNothing);
        expect(tester.takeException(), isNull);
      },
    );
  });
}
