import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:go_router/go_router.dart';

import 'package:kantin_cerdas/core/session/kc_session_epoch.dart';
import 'package:kantin_cerdas/features/auth/application/auth_state.dart';
import 'package:kantin_cerdas/features/customer/application/customer_controllers.dart';
import 'package:kantin_cerdas/features/customer/application/customer_state.dart';
import 'package:kantin_cerdas/features/customer/presentation/pages/customer_home_page.dart';
import 'package:kantin_cerdas/features/customer/presentation/pages/customer_shell_page.dart';
import 'package:kantin_cerdas/features/customer/presentation/pages/global_search_page.dart';
import 'package:kantin_cerdas/features/customer/presentation/pages/stall_detail_page.dart';
import 'package:kantin_cerdas/features/owner/application/owner_state.dart';
import 'package:kantin_cerdas/features/owner/presentation/pages/owner_menu_list_page.dart';
import 'package:kantin_cerdas/theme/kc_theme_exports.dart';

const _stall = CatalogStallDto(
  id: 'open',
  name: 'Kantin Utara',
  block: 'Lantai dasar',
  isOpen: true,
);
const _closed = CatalogStallDto(
  id: 'closed',
  name: 'Kantin Selatan',
  block: 'Lantai dua',
  isOpen: false,
);

CustomerOrderSummaryDto _order(String id) => CustomerOrderSummaryDto(
  id: id,
  orderNumber: id,
  stallId: _stall.id,
  stallName: _stall.name,
  stallBlock: _stall.block,
  customerName: 'Fixture',
  status: KcOrderStatus.siapDiambil,
  paymentStatus: KcPaymentStatus.belumLunas,
  itemCount: 1,
  itemSummary: 'Nasi goreng',
  totalAmount: 12000,
  createdAt: DateTime.utc(2026),
);

class _Orders extends CustomerOrdersController {
  int ensures = 0;

  @override
  CustomerOrdersState build() => CustomerOrdersState(
    hasLoadedActive: true,
    activeOrders: [_order('001'), _order('002')],
  );

  @override
  Future<void> ensureActiveLoaded({
    Duration staleAfter = const Duration(seconds: 20),
    String? bearerToken,
  }) async => ensures++;
}

void main() {
  testWidgets(
    'Home keeps the header fixed and opens only the first active order',
    (tester) async {
      final orders = [_order('001'), _order('002')];
      CustomerOrderSummaryDto? opened;
      var allOpened = 0;
      Future<void> pumpHome(List<CustomerOrderSummaryDto> active) =>
          tester.pumpWidget(
            MaterialApp(
              theme: KcTheme.light,
              home: Scaffold(
                body: CustomerHomePage(
                  activeOrders: active,
                  onOpenOrder: (order) => opened = order,
                  onViewActiveOrders: () => allOpened++,
                  stalls: [
                    for (var i = 0; i < 15; i++)
                      CatalogStallDto(
                        id: 'stall-$i',
                        name: 'Warung $i',
                        block: 'Blok $i',
                        isOpen: true,
                      ),
                  ],
                  selectedFilter: CustomerStallFilter.all,
                  onSelectFilter: (_) {},
                  onOpenStall: (_) {},
                  onOpenCart: () {},
                  onOpenSearch: (_) {},
                  onRefresh: () async {},
                ),
              ),
            ),
          );
      await pumpHome([]);
      expect(find.text('Pesanan Aktif'), findsNothing);
      await pumpHome(orders.take(1).toList());
      expect(find.text('Pesanan Aktif'), findsOneWidget);
      expect(find.text('Lihat semua'), findsNothing);
      await pumpHome(orders);
      expect(find.textContaining('#002'), findsNothing);
      await tester.tap(find.textContaining('#001'));
      expect(opened, same(orders.first));
      await tester.tap(find.text('Lihat semua'));
      expect(allOpened, 1);
      final header = find.text('Mau makan apa hari ini?');
      final search = find.byType(TextField);
      final before = tester.getTopLeft(header);
      final searchBefore = tester.getTopLeft(search);
      await tester.drag(find.byType(CustomScrollView), const Offset(0, -480));
      await tester.pumpAndSettle();
      expect(tester.getTopLeft(header), before);
      expect(tester.getTopLeft(search), searchBefore);
      expect(find.text('Pesanan Aktif').hitTestable(), findsNothing);
      expect(tester.takeException(), isNull);
    },
  );

  testWidgets('Home summary is scoped to the authenticated account', (
    tester,
  ) async {
    final epoch = KcSessionEpoch()..beginSession('current');
    final orders = _Orders();
    Widget shell(String id) => MaterialApp(
      theme: KcTheme.light,
      home: CustomerShellPage(
        key: ValueKey(id),
        account: AuthAccountDto(
          id: id,
          email: 'fixture@example.test',
          role: KcAccountRole.customer,
          hasPhoto: false,
          canManageCredentials: true,
          profileComplete: true,
        ),
        tabIndex: 0,
        onLogout: () {},
        onOpenAssistant: () {},
        onOpenCart: () {},
        onOpenStall: (_) {},
        onOpenMenu: (_) {},
        onOpenOrder: (_) {},
        onOpenEditProfile: () {},
        onOpenSettings: () {},
        onOpenOwnerApplication: () {},
      ),
    );
    final container = ProviderContainer.test(
      overrides: [
        customerOrdersControllerProvider.overrideWith(() => orders),
        kcSessionEpochProvider.overrideWithValue(epoch),
      ],
    );
    Future<void> pumpShell(String id) => tester.pumpWidget(
      UncontrolledProviderScope(container: container, child: shell(id)),
    );
    await pumpShell('current');
    expect(find.text('Pesanan Aktif'), findsOneWidget);
    expect(orders.ensures, 1);
    await pumpShell('current');
    expect(orders.ensures, 1);
    await pumpShell('different');
    expect(find.text('Pesanan Aktif'), findsNothing);
    expect(find.text('Jelajahi Kantin'), findsOneWidget);
    expect(orders.ensures, 1);
    expect(tester.takeException(), isNull);
  });

  testWidgets(
    'Search uses open catalog stalls only before search or after clear',
    (tester) async {
      var query = const CustomerSearchState();
      CatalogStallDto? opened;
      await tester.pumpWidget(
        MaterialApp(
          theme: KcTheme.dark,
          home: Scaffold(
            body: StatefulBuilder(
              builder: (context, update) {
                void search(String text) => update(() {
                  query = text.isEmpty
                      ? const CustomerSearchState()
                      : CustomerSearchState(
                          query: text,
                          hasSearched: true,
                          stalls: text == 'selatan' ? [_closed] : [],
                        );
                });
                return GlobalSearchPage(
                  searchState: query,
                  catalogState: const CustomerHomeState(
                    hasLoaded: true,
                    stalls: [_stall, _closed],
                  ),
                  onQueryChanged: search,
                  onCleared: () => search(''),
                  onOpenStall: (stall) => opened = stall,
                  onOpenMenu: (_) {},
                );
              },
            ),
          ),
        ),
      );
      expect(find.text('Kantin yang buka'), findsOneWidget);
      expect(find.text(_closed.name), findsNothing);
      await tester.tap(find.text(_stall.name));
      expect(opened, same(_stall));
      await tester.enterText(find.byType(TextField), 'selatan');
      await tester.pump();
      expect(find.text('Kantin yang buka'), findsNothing);
      expect(find.text(_closed.name), findsOneWidget);
      await tester.enterText(find.byType(TextField), 'xxxx');
      await tester.pump();
      expect(find.text('Tidak ada hasil'), findsOneWidget);
      await tester.tap(find.byTooltip('Hapus pencarian'));
      await tester.pump();
      expect(find.text('Kantin yang buka'), findsOneWidget);
      expect(find.text(_stall.name), findsOneWidget);
      expect(tester.takeException(), isNull);
    },
  );

  testWidgets(
    'stall grouping keeps configured order and unclassified menu actions',
    (tester) async {
      tester.view.devicePixelRatio = 1;
      tester.view.physicalSize = const Size(360, 900);
      addTearDown(tester.view.resetDevicePixelRatio);
      addTearDown(tester.view.resetPhysicalSize);
      const food = CatalogMenuItemDto(
        id: 'rice',
        stallId: 'open',
        name: 'Nasi Goreng',
        categoryId: 'food',
        categoryName: 'Makanan',
        price: 12000,
        isAvailable: true,
      );
      const unknown = CatalogMenuItemDto(
        id: 'unknown',
        stallId: 'open',
        name: 'Es Buah',
        categoryName: '',
        price: 7000,
        isAvailable: true,
      );
      const drink = CatalogMenuItemDto(
        id: 'tea',
        stallId: 'open',
        name: 'Teh Hangat',
        categoryId: 'drink',
        categoryName: 'Minuman',
        price: 5000,
        isAvailable: true,
      );
      CatalogMenuItemDto? added;
      await tester.pumpWidget(
        MaterialApp(
          theme: KcTheme.light,
          home: StallDetailPage(
            detail: const CustomerStallDetailDto(
              stall: _stall,
              schedules: [],
              categories: [
                StallCategoryDto(id: 'drink', name: 'Minuman'),
                StallCategoryDto(id: 'food', name: 'Makanan'),
              ],
              menus: [food, unknown, drink],
            ),
            onOpenCart: () {},
            onOpenMenu: (_) {},
            onAddMenu: (item) => added = item,
          ),
        ),
      );
      expect(
        tester.getTopLeft(find.text(drink.name)).dy,
        lessThan(tester.getTopLeft(find.text(food.name)).dy),
      );
      expect(find.text(unknown.name), findsOneWidget);
      expect(find.text('Kategori tidak tercantum'), findsOneWidget);
      await tester.tap(find.text('Tambah').last);
      expect(added, same(unknown));
      final foodFilter = find.widgetWithText(ChoiceChip, 'Makanan');
      await tester.ensureVisible(foodFilter);
      await tester.pumpAndSettle();
      await tester.tap(foodFilter);
      await tester.pumpAndSettle();
      expect(find.text(food.name), findsOneWidget);
      expect(find.text(drink.name), findsNothing);
      expect(find.text(unknown.name), findsNothing);
    },
  );

  testWidgets(
    'Owner category rows leave switches and FAB independently usable',
    (tester) async {
      tester.view.devicePixelRatio = 1;
      tester.view.physicalSize = const Size(320, 640);
      addTearDown(tester.view.resetDevicePixelRatio);
      addTearDown(tester.view.resetPhysicalSize);
      OwnerMenuDto item(int n, {bool archived = false}) => OwnerMenuDto(
        id: '$n',
        stallId: 'fixture',
        categoryId: 'category-${n % 2}',
        categoryName: n.isEven ? 'Makanan' : 'Minuman',
        name: 'Menu $n',
        price: 5000,
        isAvailable: !archived,
        isArchived: archived,
      );
      var added = 0;
      String? opened;
      String? toggled;
      await tester.pumpWidget(
        MaterialApp(
          theme: KcTheme.dark,
          home: OwnerMenuListPage(
            menusState: OwnerMenusState(
              activeMenus: [for (var i = 0; i < 10; i++) item(i)],
              archivedMenus: [
                item(10, archived: true),
                item(11, archived: true),
              ],
            ),
            onOpenCategories: () {},
            onOpenAddMenu: () => added++,
            onOpenMenuDetail: (item) => opened = item.id,
            onToggleAvailability: (id, _) => toggled = id,
          ),
        ),
      );
      expect(find.text('Makanan'), findsOneWidget);
      for (final offset in [0.0, -250.0, -250.0]) {
        if (offset != 0) {
          await tester.drag(find.byType(ListView), Offset(0, offset));
          await tester.pumpAndSettle();
        }
        final fab = find.byType(FloatingActionButton);
        final visibleSwitches = find.byType(Switch).hitTestable();
        expect(visibleSwitches, findsWidgets);
        for (final toggle in visibleSwitches.evaluate()) {
          final finder = find.byWidget(toggle.widget);
          expect(tester.getRect(finder).overlaps(tester.getRect(fab)), isFalse);
        }
        toggled = null;
        await tester.tap(visibleSwitches.first);
        expect(toggled, isNotNull);
        expect(opened, isNull);
        await tester.tap(fab);
      }
      expect(added, 3);
      await tester.tap(find.text('Arsip'));
      await tester.pumpAndSettle();
      expect(find.text('Makanan'), findsOneWidget);
      expect(find.text('Minuman'), findsOneWidget);
      expect(find.byType(Switch), findsNothing);
      expect(find.byType(FloatingActionButton), findsNothing);
      await tester.tap(find.text('Menu 11'));
      expect(opened, '11');
      expect(tester.takeException(), isNull);
    },
  );

  testWidgets('Lihat semua opens Aktif after visiting Riwayat', (tester) async {
    final epoch = KcSessionEpoch()..beginSession('current');
    final key = GlobalKey();
    final opened = <String>[];
    final router = GoRouter(
      initialLocation: '/customer',
      routes: [
        StatefulShellRoute.indexedStack(
          builder: (_, _, shell) => shell,
          branches: [
            for (final (index, path) in [
              (0, '/customer'),
              (1, '/customer/search'),
              (2, '/customer/orders'),
              (3, '/customer/profile'),
            ])
              StatefulShellBranch(
                routes: [
                  GoRoute(
                    path: path,
                    builder: (_, _) => CustomerShellPage(
                      account: const AuthAccountDto(
                        id: 'current',
                        email: 'fixture@example.test',
                        role: KcAccountRole.customer,
                        hasPhoto: false,
                        canManageCredentials: true,
                        profileComplete: true,
                      ),
                      tabIndex: index,
                      ordersTabContentKey: key,
                      onLogout: () {},
                      onOpenAssistant: () {},
                      onOpenCart: () {},
                      onOpenStall: (_) {},
                      onOpenMenu: (_) {},
                      onOpenOrder: (order) => opened.add(order.id),
                      onOpenEditProfile: () {},
                      onOpenSettings: () {},
                      onOpenOwnerApplication: () {},
                    ),
                  ),
                ],
              ),
          ],
        ),
      ],
    );
    addTearDown(router.dispose);
    await tester.pumpWidget(
      ProviderScope(
        overrides: [
          customerOrdersControllerProvider.overrideWith(_Orders.new),
          kcSessionEpochProvider.overrideWithValue(epoch),
        ],
        child: MaterialApp.router(theme: KcTheme.light, routerConfig: router),
      ),
    );
    await tester.pumpAndSettle();
    await tester.tap(find.text('Pesanan').hitTestable());
    await tester.pumpAndSettle();
    await tester.tap(find.text('Riwayat'));
    await tester.pumpAndSettle();
    expect(find.text('Belum ada riwayat pesanan'), findsOneWidget);
    await tester.tap(find.text('Beranda').hitTestable());
    await tester.pumpAndSettle();
    await tester.tap(find.textContaining('#001'));
    expect(opened, ['001']);
    await tester.tap(find.text('Lihat semua'));
    await tester.pumpAndSettle();
    expect(find.text('Belum ada riwayat pesanan'), findsNothing);
    expect(find.textContaining('#002'), findsOneWidget);
    expect(tester.takeException(), isNull);
  });
}
