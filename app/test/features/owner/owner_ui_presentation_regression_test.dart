import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';

import 'package:kantin_cerdas/features/auth/application/auth_state.dart';
import 'package:kantin_cerdas/features/owner/application/owner_state.dart';
import 'package:kantin_cerdas/features/owner/presentation/pages/owner_account_page.dart';
import 'package:kantin_cerdas/features/owner/presentation/pages/owner_categories_page.dart';
import 'package:kantin_cerdas/features/owner/presentation/pages/owner_home_page.dart';
import 'package:kantin_cerdas/features/owner/presentation/pages/owner_menu_form_page.dart';
import 'package:kantin_cerdas/features/owner/presentation/pages/owner_menu_list_page.dart';
import 'package:kantin_cerdas/features/owner/presentation/pages/owner_order_detail_page.dart';
import 'package:kantin_cerdas/features/owner/presentation/pages/owner_order_scan_page.dart';
import 'package:kantin_cerdas/features/owner/presentation/pages/owner_orders_page.dart';
import 'package:kantin_cerdas/features/owner/presentation/pages/owner_stall_profile_page.dart';
import 'package:kantin_cerdas/features/owner/presentation/widgets/owner_bottom_nav.dart';
import 'package:kantin_cerdas/shared/widgets/kc_primary_button.dart';
import 'package:kantin_cerdas/theme/kc_theme_exports.dart';

Future<void> _loadPlusJakartaSans() async {
  final loader = FontLoader('PlusJakartaSans');
  for (final asset in const [
    'assets/fonts/plus-jakarta-400.ttf',
    'assets/fonts/plus-jakarta-500.ttf',
    'assets/fonts/plus-jakarta-600.ttf',
  ]) {
    loader.addFont(rootBundle.load(asset));
  }
  await loader.load();
}

OwnerStallDto _sampleStall({bool isOpen = true, bool isListed = true}) =>
    OwnerStallDto(
      id: 'stall-1',
      ownerId: 'owner-1',
      name: 'Kantin Bu Sari Nusantara',
      campus: 'Universitas Sumatera Utara',
      block: 'Kantin Fasilkom-TI Blok A No. 3',
      isListed: isListed,
      isOpen: isOpen,
      description: 'Masakan rumahan hangat dan minuman segar harian.',
      waitMinutes: 15,
    );

List<StallScheduleDto> _sampleSchedules() => const [
  StallScheduleDto(
    dayOfWeek: 1,
    isOpenDay: true,
    openTime: '07:30',
    closeTime: '16:30',
  ),
  StallScheduleDto(dayOfWeek: 7, isOpenDay: false),
];

List<OwnerMenuDto> _sampleMenus(int count) => [
  for (var i = 0; i < count; i++)
    OwnerMenuDto(
      id: 'menu-$i',
      stallId: 'stall-1',
      categoryId: i.isEven ? 'cat-1' : 'cat-2',
      categoryName: i.isEven ? 'Makanan Berat' : 'Minuman',
      name: i == 0
          ? 'Ayam Geprek Sambal Matah Spesial'
          : i == 1
          ? 'Nasi Goreng Kampung Telur Mata Sapi'
          : 'Menu Operasional Kantin ${i + 1}',
      price: 12000 + (i * 2000),
      isAvailable: i != 2,
      isArchived: false,
    ),
];

List<OwnerCategoryDto> _sampleCategories() => const [
  OwnerCategoryDto(
    id: 'cat-1',
    stallId: 'stall-1',
    name: 'Makanan Berat',
    activeMenuCount: 4,
    archivedMenuCount: 1,
    totalMenuCount: 5,
    canDelete: false,
  ),
  OwnerCategoryDto(
    id: 'cat-2',
    stallId: 'stall-1',
    name: 'Minuman',
    activeMenuCount: 3,
    archivedMenuCount: 0,
    totalMenuCount: 3,
    canDelete: false,
  ),
];

OwnerOrderSummaryDto _sampleOrder({
  String id = 'ord-1',
  String orderNumber = 'KC-20261209-0042',
  String customerName = 'Muhammad Fadillah Rahman',
  String itemSummary = '2x Nasi Goreng Ayam Spesial, 1x Es Teh Manis Jumbo',
  int totalAmount = 42000,
  KcOrderStatus status = KcOrderStatus.menungguKonfirmasi,
}) => OwnerOrderSummaryDto(
  id: id,
  orderNumber: orderNumber,
  stallId: 'stall-1',
  customerName: customerName,
  status: status,
  paymentStatus: status == KcOrderStatus.selesai
      ? KcPaymentStatus.lunas
      : KcPaymentStatus.belumLunas,
  statusReason: status == KcOrderStatus.gagalDiambil
      ? 'Kemasan tumpah saat disiapkan.'
      : null,
  generalNote: 'Tolong sambalnya dipisah dan pakai sendok plastik.',
  itemCount: 3,
  itemSummary: itemSummary,
  totalAmount: totalAmount,
  prepEstimateMinutes: 15,
  createdAt: DateTime.utc(2026, 12, 9, 5, 18),
);

OwnerOrderDetailDto _sampleDetail({
  KcOrderStatus status = KcOrderStatus.siapDiambil,
}) => OwnerOrderDetailDto(
  summary: _sampleOrder(status: status),
  items: const [
    OrderItemSnapshotDto(
      menuItemId: 'menu-0',
      menuName: 'Nasi Goreng Ayam Spesial',
      quantity: 2,
      unitPrice: 17000,
      lineTotal: 34000,
      itemNote: 'Pedas sedang, tanpa acar',
    ),
    OrderItemSnapshotDto(
      menuItemId: 'menu-1',
      menuName: 'Es Teh Manis Jumbo',
      quantity: 1,
      unitPrice: 8000,
      lineTotal: 8000,
    ),
  ],
  events: [
    OrderStatusEventDto(
      id: 'evt-1',
      toStatus: status,
      actorRole: 'owner',
      reason: status == KcOrderStatus.gagalDiambil
          ? 'Kemasan tumpah saat disiapkan.'
          : null,
      createdAt: DateTime.utc(2026, 12, 9, 5, 25),
    ),
  ],
);

const AuthAccountDto _sampleOwnerAccount = AuthAccountDto(
  id: 'owner-1',
  email: 'pemilik.kantin@example.com',
  displayName: 'Bu Sari Pemilik Kantin',
  role: KcAccountRole.owner,
  hasPhoto: false,
  canManageCredentials: true,
  profileComplete: true,
);

Future<List<FlutterErrorDetails>> _pumpWithMetrics(
  WidgetTester tester,
  Widget child, {
  Size size = const Size(360, 800),
  double textScale = 1.0,
  ThemeData? theme,
}) async {
  tester.view.physicalSize = size;
  tester.view.devicePixelRatio = 1.0;
  addTearDown(() {
    tester.view.resetPhysicalSize();
    tester.view.resetDevicePixelRatio();
  });

  final errors = <FlutterErrorDetails>[];
  final prevHandler = FlutterError.onError;
  FlutterError.onError = errors.add;
  try {
    await tester.pumpWidget(
      MaterialApp(
        theme: theme ?? KcTheme.light,
        builder: (context, inner) => MediaQuery(
          data: MediaQuery.of(
            context,
          ).copyWith(textScaler: TextScaler.linear(textScale)),
          child: inner!,
        ),
        home: child,
      ),
    );
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 300));
  } finally {
    FlutterError.onError = prevHandler;
  }
  return errors;
}

void main() {
  setUpAll(() async {
    TestWidgetsFlutterBinding.ensureInitialized();
    await _loadPlusJakartaSans();
  });

  group('UI-001, UI-002, UI-006 & UI-007 — OwnerHomePage', () {
    testWidgets(
      'UI-001: attention order row separates fields, avoids total truncation, and preserves callbacks across viewports and scales',
      (tester) async {
        final openedOrders = <String>[];
        final openedFilters = <KcOrderStatus?>[];

        Widget buildHome() => OwnerRootScaffold(
          currentTab: OwnerRootTab.home,
          onSelectTab: (_) {},
          body: OwnerHomePage(
            dashboardState: OwnerDashboardState(
              dashboard: OwnerDashboardDto(
                stall: _sampleStall(isOpen: true),
                activeCounts: const OwnerActiveOrderCountsDto(
                  menungguKonfirmasi: 4,
                  diproses: 2,
                  siapDiambil: 1,
                ),
                attentionOrders: [_sampleOrder()],
              ),
            ),
            onOpenAccount: () {},
            onOpenStallSetup: () {},
            onToggleStallOpen: (_) {},
            onOpenOrdersWithFilter: openedFilters.add,
            onOpenOrderDetail: (order) => openedOrders.add(order.id),
            onRetry: () async {},
          ),
        );

        for (final size in const [
          Size(320, 760),
          Size(360, 800),
          Size(412, 915),
        ]) {
          for (final scale in const [1.0, 1.3, 1.5, 2.0]) {
            final errors = await _pumpWithMetrics(
              tester,
              buildHome(),
              size: size,
              textScale: scale,
            );
            expect(
              errors,
              isEmpty,
              reason: 'Unexpected FlutterError at $size scale=$scale: $errors',
            );

            // Scroll to make order row visible even at 2.0x text scale.
            final totalFinder = find.text('Rp42.000');
            await tester.scrollUntilVisible(
              totalFinder,
              150,
              scrollable: find.byType(Scrollable).first,
            );
            expect(totalFinder, findsOneWidget);
            expect(find.text('Muhammad Fadillah Rahman'), findsOneWidget);
            expect(find.text('#KC-20261209-0042'), findsOneWidget);
            expect(find.text('Menunggu Konfirmasi'), findsOneWidget);

            final totalRender = tester.renderObject<RenderParagraph>(
              totalFinder,
            );
            expect(totalRender.didExceedMaxLines, isFalse);
          }
        }

        // Verify callbacks at standard viewport.
        await _pumpWithMetrics(tester, buildHome());
        await tester.tap(find.text('Diproses'));
        await tester.pump();
        expect(openedFilters, [KcOrderStatus.diproses]);

        await tester.tap(find.text('Lihat Semua'));
        await tester.pump();
        expect(openedFilters, [KcOrderStatus.diproses, null]);

        await tester.tap(find.text('Muhammad Fadillah Rahman'));
        await tester.pump();
        expect(openedOrders, ['ord-1']);
      },
    );

    testWidgets(
      'UI-002: open stall uses neutral OutlinedButton with confirmation, closed stall uses filled KcPrimaryButton',
      (tester) async {
        final toggled = <bool>[];

        for (final theme in [KcTheme.light, KcTheme.dark]) {
          toggled.clear();
          await _pumpWithMetrics(
            tester,
            Scaffold(
              body: OwnerHomePage(
                dashboardState: OwnerDashboardState(
                  dashboard: OwnerDashboardDto(
                    stall: _sampleStall(isOpen: true),
                  ),
                ),
                onOpenAccount: () {},
                onOpenStallSetup: () {},
                onToggleStallOpen: toggled.add,
                onOpenOrdersWithFilter: (_) {},
                onOpenOrderDetail: (_) {},
                onRetry: () async {},
              ),
            ),
            theme: theme,
          );

          final closeButtonFinder = find.widgetWithText(
            OutlinedButton,
            'Tutup Kantin',
          );
          expect(closeButtonFinder, findsOneWidget);
          expect(
            find.widgetWithText(KcPrimaryButton, 'Tutup Kantin'),
            findsNothing,
          );

          final outlined = tester.widget<OutlinedButton>(closeButtonFinder);
          expect(
            outlined.style?.foregroundColor?.resolve({}),
            theme.colorScheme.onSurface,
          );
          expect(
            outlined.style?.side?.resolve({})?.color,
            theme.colorScheme.outline,
          );

          await tester.tap(closeButtonFinder);
          await tester.pumpAndSettle();
          expect(find.text('Tutup kantin sementara?'), findsOneWidget);
          expect(toggled, isEmpty);

          await tester.tap(find.text('Tutup Kantin').last);
          await tester.pumpAndSettle();
          expect(toggled, [false]);
        }

        // Closed stall retains filled KcPrimaryButton with existing confirmation.
        toggled.clear();
        await _pumpWithMetrics(
          tester,
          Scaffold(
            body: OwnerHomePage(
              dashboardState: OwnerDashboardState(
                dashboard: OwnerDashboardDto(
                  stall: _sampleStall(isOpen: false),
                ),
              ),
              onOpenAccount: () {},
              onOpenStallSetup: () {},
              onToggleStallOpen: toggled.add,
              onOpenOrdersWithFilter: (_) {},
              onOpenOrderDetail: (_) {},
              onRetry: () async {},
            ),
          ),
        );

        final openButtonFinder = find.widgetWithText(
          KcPrimaryButton,
          'Buka Kantin',
        );
        expect(openButtonFinder, findsOneWidget);
        await tester.tap(openButtonFinder);
        await tester.pumpAndSettle();
        expect(find.text('Buka kantin sekarang?'), findsOneWidget);
        expect(toggled, isEmpty);

        await tester.tap(find.text('Buka Kantin').last);
        await tester.pumpAndSettle();
        expect(toggled, [true]);

        // Mutating state disables duplicate toggle taps.
        toggled.clear();
        await _pumpWithMetrics(
          tester,
          Scaffold(
            body: OwnerHomePage(
              dashboardState: OwnerDashboardState(
                dashboard: OwnerDashboardDto(stall: _sampleStall(isOpen: true)),
                isMutating: true,
              ),
              onOpenAccount: () {},
              onOpenStallSetup: () {},
              onToggleStallOpen: toggled.add,
              onOpenOrdersWithFilter: (_) {},
              onOpenOrderDetail: (_) {},
              onRetry: () async {},
            ),
          ),
        );
        final disabledOutlined = tester.widget<OutlinedButton>(
          find.byType(OutlinedButton),
        );
        expect(disabledOutlined.onPressed, isNull);
        expect(toggled, isEmpty);
      },
    );

    testWidgets(
      'UI-006: inline error banner renders when cached dashboard data exists without discarding counts or orders',
      (tester) async {
        const message = 'Gagal memperbarui status kantin. Periksa koneksi.';
        final errors = await _pumpWithMetrics(
          tester,
          Scaffold(
            body: OwnerHomePage(
              dashboardState: OwnerDashboardState(
                dashboard: OwnerDashboardDto(
                  stall: _sampleStall(isOpen: true),
                  activeCounts: const OwnerActiveOrderCountsDto(
                    menungguKonfirmasi: 4,
                    diproses: 2,
                    siapDiambil: 1,
                  ),
                  attentionOrders: [_sampleOrder()],
                ),
                errorMessage: message,
              ),
              onOpenAccount: () {},
              onOpenStallSetup: () {},
              onToggleStallOpen: (_) {},
              onOpenOrdersWithFilter: (_) {},
              onOpenOrderDetail: (_) {},
              onRetry: () async {},
            ),
          ),
        );

        expect(errors, isEmpty);
        expect(find.text(message), findsOneWidget);
        expect(find.text('Kantin Bu Sari Nusantara'), findsOneWidget);
        expect(find.text('Muhammad Fadillah Rahman'), findsOneWidget);
      },
    );
  });

  group('UI-003, UI-004 & UI-008 — OwnerMenuListPage', () {
    testWidgets(
      'UI-003 & UI-004: menu titles have wide horizontal space, FAB is circular on Active tab only, and FAB never intercepts Switch taps across viewports and scroll positions',
      (tester) async {
        final toggledIds = <(String, bool)>[];
        var addMenuCount = 0;
        final menus = _sampleMenus(7);

        for (final size in const [
          Size(320, 640),
          Size(360, 640),
          Size(360, 800),
          Size(412, 915),
        ]) {
          toggledIds.clear();
          addMenuCount = 0;

          final errors = await _pumpWithMetrics(
            tester,
            OwnerRootScaffold(
              key: ValueKey(size),
              currentTab: OwnerRootTab.menu,
              onSelectTab: (_) {},
              floatingActionButton: FloatingActionButton(
                onPressed: () => addMenuCount++,
                tooltip: 'Tambah Menu',
                shape: const CircleBorder(),
                child: const Icon(
                  Icons.add_rounded,
                  semanticLabel: 'Tambah Menu',
                ),
              ),
              body: OwnerMenuListPage(
                menusState: OwnerMenusState(
                  activeMenus: menus,
                  archivedMenus: const [],
                ),
                showStandaloneFab: false,
                onOpenCategories: () {},
                onOpenAddMenu: () => addMenuCount++,
                onOpenMenuDetail: (_) {},
                onToggleAvailability: (menuId, next) =>
                    toggledIds.add((menuId, next)),
                onRetry: () async {},
              ),
            ),
            size: size,
          );

          expect(errors, isEmpty);

          // UI-003: Menu title gets generous width (>= 135dp even on 320dp).
          final titleBox = tester.renderObject<RenderBox>(
            find.text('Ayam Geprek Sambal Matah Spesial'),
          );
          expect(titleBox.size.width, greaterThanOrEqualTo(135));

          // UI-004: Circular FAB exists on Active tab.
          final fabFinder = find.byType(FloatingActionButton);
          expect(fabFinder, findsOneWidget);
          final fabWidget = tester.widget<FloatingActionButton>(fabFinder);
          expect(fabWidget.shape, isA<CircleBorder>());

          final fabRect = tester.getRect(fabFinder);

          // Verify zero overlap between FAB and every visible Switch across
          // top, mid, and bottom scroll positions.
          final listScrollable = find.byType(Scrollable).first;
          for (final dragDy in const [0.0, -240.0, -600.0]) {
            if (dragDy != 0) {
              await tester.drag(listScrollable, Offset(0, dragDy));
              await tester.pumpAndSettle();
            }

            final switches = find.byType(Switch).evaluate().toList();
            for (var i = 0; i < switches.length; i++) {
              final swRect = tester.getRect(find.byType(Switch).at(i));
              expect(
                fabRect.overlaps(swRect),
                isFalse,
                reason:
                    'FAB $fabRect overlaps Switch[$i] $swRect at $size drag=$dragDy',
              );
            }
          }

          // Tap a visible bottom Switch and confirm it toggles availability
          // rather than being intercepted by the FAB.
          // Keep the same target when scrolling builds more lazy rows.
          final lastSwitch = find.byWidget(
            tester.widget<Switch>(find.byType(Switch).last),
          );
          await tester.ensureVisible(lastSwitch);
          await tester.pumpAndSettle();
          expect(lastSwitch.hitTestable(), findsOneWidget);
          final beforeToggles = toggledIds.length;
          await tester.tap(lastSwitch);
          await tester.pump();
          expect(toggledIds.length, beforeToggles + 1);
          expect(addMenuCount, 0);

          // Tap the FAB itself and verify add callback fires.
          await tester.tap(fabFinder);
          await tester.pump();
          expect(addMenuCount, 1);
        }

        // Verify standalone FAB visibility toggles off on Archive tab.
        await _pumpWithMetrics(
          tester,
          OwnerMenuListPage(
            menusState: OwnerMenusState(
              activeMenus: menus,
              archivedMenus: const [],
            ),
            showStandaloneFab: true,
            onOpenCategories: () {},
            onOpenAddMenu: () {},
            onOpenMenuDetail: (_) {},
            onToggleAvailability: (_, _) {},
            onRetry: () async {},
          ),
        );
        expect(find.byType(FloatingActionButton), findsOneWidget);
        await tester.tap(find.text('Arsip'));
        await tester.pumpAndSettle();
        expect(find.byType(FloatingActionButton), findsNothing);
      },
    );

    testWidgets(
      'UI-008: menu availability switches provide menu-specific labels and satisfy Flutter tap/label guidelines in Light and Dark themes',
      (tester) async {
        for (final theme in [KcTheme.light, KcTheme.dark]) {
          final handle = tester.ensureSemantics();
          try {
            await _pumpWithMetrics(
              tester,
              OwnerRootScaffold(
                currentTab: OwnerRootTab.menu,
                onSelectTab: (_) {},
                floatingActionButton: FloatingActionButton(
                  onPressed: () {},
                  tooltip: 'Tambah Menu',
                  shape: const CircleBorder(),
                  child: const Icon(
                    Icons.add_rounded,
                    semanticLabel: 'Tambah Menu',
                  ),
                ),
                body: OwnerMenuListPage(
                  menusState: OwnerMenusState(
                    activeMenus: _sampleMenus(3),
                    archivedMenus: const [],
                  ),
                  showStandaloneFab: false,
                  onOpenCategories: () {},
                  onOpenAddMenu: () {},
                  onOpenMenuDetail: (_) {},
                  onToggleAvailability: (_, _) {},
                  onRetry: () async {},
                ),
              ),
              theme: theme,
            );

            expect(
              find.bySemanticsLabel(
                RegExp('Ketersediaan Ayam Geprek Sambal Matah Spesial'),
              ),
              findsOneWidget,
            );
            await expectLater(
              tester,
              meetsGuideline(androidTapTargetGuideline),
            );
            await expectLater(
              tester,
              meetsGuideline(labeledTapTargetGuideline),
            );
          } finally {
            handle.dispose();
          }
        }
      },
    );
  });

  group('UI-005 & UI-009 — Scoped Helper Text & Stall Profile Equivalence', () {
    testWidgets(
      'UI-005 & UI-009: Stall Profile shows full multi-line helper text without truncation and preserves direct onToggleOpen callback without adding confirmation',
      (tester) async {
        final toggled = <bool>[];
        final errors = await _pumpWithMetrics(
          tester,
          OwnerRootScaffold(
            currentTab: OwnerRootTab.stall,
            onSelectTab: (_) {},
            body: OwnerStallProfilePage(
              stall: _sampleStall(isOpen: true, isListed: true),
              schedules: _sampleSchedules(),
              publishEligibility: const OwnerPublishEligibilityDto(
                canPublish: true,
                missingProfileFields: [],
                availableMenuCount: 4,
              ),
              onSaveStall:
                  ({
                    required name,
                    required campus,
                    required block,
                    required description,
                    required waitMinutes,
                    required isNew,
                  }) async => true,
              onSaveSchedules: (_) {},
              onPublishStall: () {},
              onToggleOpen: toggled.add,
            ),
          ),
          size: const Size(320, 800),
          textScale: 1.3,
        );

        expect(errors, isEmpty);

        const helperText =
            'Bersifat informatif untuk pesanan baru, bukan timer otomatis.';
        final helperFinder = find.text(helperText);
        final pageScrollable = find
            .descendant(
              of: find.byType(SingleChildScrollView).first,
              matching: find.byType(Scrollable),
            )
            .first;

        await tester.scrollUntilVisible(
          helperFinder,
          200,
          scrollable: pageScrollable,
        );
        expect(helperFinder, findsOneWidget);
        final helperRender = tester.renderObject<RenderParagraph>(helperFinder);
        expect(helperRender.didExceedMaxLines, isFalse);

        // UI-009: Direct toggle behavior preserved (no extra confirmation sheet).
        final closeFinder = find.widgetWithText(OutlinedButton, 'Tutup Kantin');
        await tester.scrollUntilVisible(
          closeFinder,
          200,
          scrollable: pageScrollable,
        );
        await tester.tap(closeFinder);
        await tester.pump();
        expect(toggled, [false]);
      },
    );

    testWidgets(
      'UI-005: Order Scan displays complete manual lookup helper text without truncation at 320dp',
      (tester) async {
        final errors = await _pumpWithMetrics(
          tester,
          OwnerOrderScanPage(
            lookupResult: _sampleDetail(),
            onLookupCode: (_) {},
            onOpenOrderDetail: (_) {},
            onTriggerCameraScan: () async => null,
            onClearLookup: () {},
          ),
          size: const Size(320, 640),
          textScale: 1.3,
        );

        expect(errors, isEmpty);
        const helperText =
            'Masukkan nomor pesanan persis seperti yang ditampilkan Customer.';
        final helperFinder = find.text(helperText);
        expect(helperFinder, findsOneWidget);
        final helperRender = tester.renderObject<RenderParagraph>(helperFinder);
        expect(helperRender.didExceedMaxLines, isFalse);
      },
    );
  });

  group('UI-006 & UI-007 — Orders, Order Detail, Forms, Categories & Account', () {
    testWidgets(
      'OwnerOrdersPage renders inline error banner with cached orders and zero overflow on narrow screens',
      (tester) async {
        const errText = 'Gagal memuat pesanan terbaru.';
        final errors = await _pumpWithMetrics(
          tester,
          OwnerRootScaffold(
            currentTab: OwnerRootTab.orders,
            onSelectTab: (_) {},
            body: OwnerOrdersPage(
              ordersState: OwnerOrdersState(
                activeOrders: [
                  _sampleOrder(),
                  _sampleOrder(
                    id: 'ord-2',
                    orderNumber: '00040',
                    customerName: 'Budi Santoso',
                    status: KcOrderStatus.siapDiambil,
                  ),
                ],
                errorMessage: errText,
              ),
              onSelectStatusFilter: (_) {},
              onOpenOrderDetail: (_) {},
              onOpenScan: () {},
              onRefresh: () async {},
            ),
          ),
          size: const Size(320, 640),
          textScale: 1.5,
        );

        expect(errors, isEmpty);
        expect(find.text(errText), findsOneWidget);
        expect(find.text('Muhammad Fadillah Rahman'), findsOneWidget);
      },
    );

    testWidgets(
      'OwnerOrderDetailPage renders zero overflow across active and terminal statuses at 320dp 1.5x in Light and Dark themes',
      (tester) async {
        for (final status in const [
          KcOrderStatus.menungguKonfirmasi,
          KcOrderStatus.diproses,
          KcOrderStatus.siapDiambil,
          KcOrderStatus.selesai,
          KcOrderStatus.gagalDiambil,
        ]) {
          for (final theme in [KcTheme.light, KcTheme.dark]) {
            final errors = await _pumpWithMetrics(
              tester,
              OwnerOrderDetailPage(
                detail: _sampleDetail(status: status),
                onAccept: () {},
                onReject: (_) {},
                onMarkReady: () {},
                onFailFulfillment: (_) {},
                onComplete: () {},
                onMarkNotPickedUp: () {},
                onFailPickup: (_) {},
              ),
              size: const Size(320, 640),
              textScale: 1.5,
              theme: theme,
            );
            expect(
              errors,
              isEmpty,
              reason: 'Overflow/error on OrderDetail status=$status',
            );
            if (status == KcOrderStatus.siapDiambil) {
              final completeFinder = find.text('Selesaikan (Tunai Diterima)');
              expect(completeFinder, findsOneWidget);
              final completeParagraph = tester.renderObject<RenderParagraph>(
                completeFinder,
              );
              expect(
                completeParagraph.didExceedMaxLines,
                isFalse,
                reason:
                    'Selesaikan (Tunai Diterima) must not truncate at 320dp 1.5x',
              );
            }
          }
        }
      },
    );

    testWidgets(
      'Core Owner pages satisfy androidTapTargetGuideline and labeledTapTargetGuideline in Light and Dark themes',
      (tester) async {
        final screens = <String, Widget>{
          'Home': OwnerRootScaffold(
            currentTab: OwnerRootTab.home,
            onSelectTab: (_) {},
            body: OwnerHomePage(
              dashboardState: OwnerDashboardState(
                dashboard: OwnerDashboardDto(
                  stall: _sampleStall(),
                  activeCounts: const OwnerActiveOrderCountsDto(
                    menungguKonfirmasi: 2,
                    diproses: 1,
                    siapDiambil: 1,
                  ),
                  attentionOrders: [_sampleOrder()],
                ),
              ),
              onOpenAccount: () {},
              onOpenStallSetup: () {},
              onToggleStallOpen: (_) {},
              onOpenOrdersWithFilter: (_) {},
              onOpenOrderDetail: (_) {},
              onRetry: () async {},
            ),
          ),
          'Orders': OwnerRootScaffold(
            currentTab: OwnerRootTab.orders,
            onSelectTab: (_) {},
            body: OwnerOrdersPage(
              ordersState: OwnerOrdersState(activeOrders: [_sampleOrder()]),
              onSelectStatusFilter: (_) {},
              onOpenOrderDetail: (_) {},
              onOpenScan: () {},
              onRefresh: () async {},
            ),
          ),
          'OrderDetail': OwnerOrderDetailPage(
            detail: _sampleDetail(status: KcOrderStatus.siapDiambil),
            onAccept: () {},
            onReject: (_) {},
            onMarkReady: () {},
            onFailFulfillment: (_) {},
            onComplete: () {},
            onMarkNotPickedUp: () {},
            onFailPickup: (_) {},
          ),
          'Categories': OwnerCategoriesPage(
            categoriesState: OwnerCategoriesState(items: _sampleCategories()),
            onCreateCategory: (_) async => true,
            onRenameCategory: (_, _) async => true,
            onDeleteCategory: (_) async => true,
            onRetry: () {},
          ),
          'MenuForm': OwnerMenuFormPage(
            categories: _sampleCategories(),
            onSave:
                ({
                  required name,
                  required categoryId,
                  required price,
                  required isAvailable,
                  required description,
                }) async => true,
          ),
          'StallProfile': OwnerRootScaffold(
            currentTab: OwnerRootTab.stall,
            onSelectTab: (_) {},
            body: OwnerStallProfilePage(
              stall: _sampleStall(),
              schedules: _sampleSchedules(),
              publishEligibility: const OwnerPublishEligibilityDto(
                canPublish: true,
                missingProfileFields: [],
                availableMenuCount: 4,
              ),
              onSaveStall:
                  ({
                    required name,
                    required campus,
                    required block,
                    required description,
                    required waitMinutes,
                    required isNew,
                  }) async => true,
              onSaveSchedules: (_) {},
              onPublishStall: () {},
              onToggleOpen: (_) {},
            ),
          ),
          'Account': OwnerAccountPage(
            account: _sampleOwnerAccount,
            onOpenAccountInfo: () {},
            onOpenSettings: () {},
            onSwitchToCustomer: () {},
            onLogout: () {},
          ),
          'OrderScan': OwnerOrderScanPage(
            lookupResult: _sampleDetail(),
            onLookupCode: (_) {},
            onOpenOrderDetail: (_) {},
            onTriggerCameraScan: () async => null,
            onClearLookup: () {},
          ),
        };

        for (final entry in screens.entries) {
          for (final theme in [KcTheme.light, KcTheme.dark]) {
            final handle = tester.ensureSemantics();
            try {
              final errors = await _pumpWithMetrics(
                tester,
                entry.value,
                theme: theme,
              );
              expect(errors, isEmpty, reason: 'Errors on ${entry.key}');
              await expectLater(
                tester,
                meetsGuideline(androidTapTargetGuideline),
                reason: 'Tap target failed on ${entry.key}',
              );
              await expectLater(
                tester,
                meetsGuideline(labeledTapTargetGuideline),
                reason: 'Label target failed on ${entry.key}',
              );
            } finally {
              handle.dispose();
            }
          }
        }
      },
    );
  });
}
