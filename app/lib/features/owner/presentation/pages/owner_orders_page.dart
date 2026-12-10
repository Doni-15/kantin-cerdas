import 'dart:async';
import 'package:flutter/material.dart';
import 'package:kantin_cerdas/features/owner/application/owner_state.dart';
import 'package:kantin_cerdas/features/owner/presentation/widgets/owner_presentation_helpers.dart';
import 'package:kantin_cerdas/shared/widgets/kc_empty_state.dart';
import 'package:kantin_cerdas/shared/widgets/kc_loading_state.dart';
import 'package:kantin_cerdas/shared/widgets/kc_refresh_indicator.dart';
import 'package:kantin_cerdas/theme/kc_theme_exports.dart';

/// UI-OWNER-005 — Daftar Pesanan Owner.
///
/// Daftar transaksi datar (surface-first) untuk pemindaian cepat berulang:
/// tab `Aktif` & `Riwayat`, pintasan `Cari / Pindai`, filter status ringkas,
/// dan baris pesanan ber-divider tipis tanpa kotak pembungkus luar.
class OwnerOrdersPage extends StatefulWidget {
  const OwnerOrdersPage({
    super.key,
    required this.ordersState,
    required this.onSelectStatusFilter,
    required this.onOpenOrderDetail,
    required this.onOpenScan,
    this.onRefresh,
  });

  final OwnerOrdersState ordersState;
  final ValueChanged<KcOrderStatus?> onSelectStatusFilter;
  final ValueChanged<OwnerOrderSummaryDto> onOpenOrderDetail;
  final VoidCallback onOpenScan;
  final Future<void> Function()? onRefresh;

  @override
  State<OwnerOrdersPage> createState() => _OwnerOrdersPageState();
}

class _OwnerOrdersPageState extends State<OwnerOrdersPage>
    with SingleTickerProviderStateMixin {
  late final TabController _tabController;

  @override
  void initState() {
    super.initState();
    _tabController = TabController(length: 2, vsync: this);
  }

  @override
  void dispose() {
    _tabController.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final colors = theme.colorScheme;
    final textTheme = theme.textTheme;
    final ordersState = widget.ordersState;

    return SafeArea(
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Padding(
            padding: const EdgeInsets.fromLTRB(
              KcSpacing.pageHorizontal,
              KcSpacing.sm,
              KcSpacing.xs,
              4,
            ),
            child: OwnerAdaptiveHeaderPair(
              wrapBelowWidth: 270,
              wrapAboveTextScale: 1.5,
              crossAxisAlignment: CrossAxisAlignment.center,
              leading: Text(
                'Pesanan',
                style: textTheme.headlineLarge?.copyWith(
                  color: colors.onSurface,
                ),
              ),
              trailing: TextButton.icon(
                onPressed: widget.onOpenScan,
                style: TextButton.styleFrom(
                  minimumSize: const Size(
                    KcSizes.minimumTouchTarget,
                    KcSizes.minimumTouchTarget,
                  ),
                  foregroundColor: colors.primary,
                  padding: const EdgeInsets.symmetric(horizontal: KcSpacing.sm),
                ),
                icon: const Icon(Icons.qr_code_scanner_rounded, size: 18),
                label: const Text('Cari / Pindai'),
              ),
            ),
          ),
          TabBar(
            controller: _tabController,
            labelColor: colors.primary,
            unselectedLabelColor: colors.onSurfaceVariant,
            indicatorColor: colors.primary,
            dividerColor: colors.outlineVariant.withValues(alpha: 0.72),
            tabs: const [
              Tab(text: 'Aktif'),
              Tab(text: 'Riwayat'),
            ],
          ),
          Expanded(
            child: TabBarView(
              controller: _tabController,
              children: [
                _ActiveOrdersTab(
                  ordersState: ordersState,
                  onSelectFilter: widget.onSelectStatusFilter,
                  onOpenOrderDetail: widget.onOpenOrderDetail,
                  onRefresh: widget.onRefresh,
                ),
                _HistoryOrdersTab(
                  ordersState: ordersState,
                  onOpenOrderDetail: widget.onOpenOrderDetail,
                  onRefresh: widget.onRefresh,
                ),
              ],
            ),
          ),
        ],
      ),
    );
  }
}

class _ActiveOrdersTab extends StatelessWidget {
  const _ActiveOrdersTab({
    required this.ordersState,
    required this.onSelectFilter,
    required this.onOpenOrderDetail,
    this.onRefresh,
  });

  final OwnerOrdersState ordersState;
  final ValueChanged<KcOrderStatus?> onSelectFilter;
  final ValueChanged<OwnerOrderSummaryDto> onOpenOrderDetail;
  final Future<void> Function()? onRefresh;

  static const List<KcOrderStatus?> _filters = <KcOrderStatus?>[
    null,
    KcOrderStatus.menungguKonfirmasi,
    KcOrderStatus.diproses,
    KcOrderStatus.siapDiambil,
  ];

  @override
  Widget build(BuildContext context) {
    final colors = Theme.of(context).colorScheme;
    final items = ordersState.filteredActiveOrders;
    final hasCached = ordersState.activeOrders.isNotEmpty;

    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        SingleChildScrollView(
          scrollDirection: Axis.horizontal,
          padding: const EdgeInsets.fromLTRB(
            KcSpacing.pageHorizontal,
            10,
            KcSpacing.pageHorizontal,
            10,
          ),
          child: Row(
            children: [
              for (var i = 0; i < _filters.length; i++) ...[
                if (i > 0) const SizedBox(width: KcSpacing.xs),
                ChoiceChip(
                  label: Text(_filters[i]?.label ?? 'Semua'),
                  selected: ordersState.statusFilter == _filters[i],
                  showCheckmark: false,
                  materialTapTargetSize: MaterialTapTargetSize.padded,
                  shape: RoundedRectangleBorder(
                    borderRadius: BorderRadius.circular(KcRadius.small),
                  ),
                  side: BorderSide(
                    color: ordersState.statusFilter == _filters[i]
                        ? colors.primary.withValues(alpha: 0.4)
                        : colors.outlineVariant.withValues(alpha: 0.8),
                  ),
                  onSelected: (_) => onSelectFilter(_filters[i]),
                ),
              ],
            ],
          ),
        ),
        const OwnerHairlineDivider(),
        Expanded(
          child: _OrderListBody(
            items: items,
            isLoading: ordersState.isLoadingActive && !hasCached,
            emptyErrorMessage: !hasCached ? ordersState.errorMessage : null,
            inlineErrorMessage: hasCached ? ordersState.errorMessage : null,
            emptyTitle: ordersState.statusFilter == null
                ? 'Belum ada pesanan aktif'
                : 'Tidak ada pesanan ${ordersState.statusFilter!.label}',
            emptyDescription:
                'Pesanan masuk yang perlu ditangani akan tampil di sini.',
            onOpenOrderDetail: onOpenOrderDetail,
            onRetry: onRefresh,
          ),
        ),
      ],
    );
  }
}

class _HistoryOrdersTab extends StatelessWidget {
  const _HistoryOrdersTab({
    required this.ordersState,
    required this.onOpenOrderDetail,
    this.onRefresh,
  });

  final OwnerOrdersState ordersState;
  final ValueChanged<OwnerOrderSummaryDto> onOpenOrderDetail;
  final Future<void> Function()? onRefresh;

  @override
  Widget build(BuildContext context) {
    final hasCached = ordersState.historyOrders.isNotEmpty;

    return _OrderListBody(
      items: ordersState.historyOrders,
      isLoading: ordersState.isLoadingHistory && !hasCached,
      emptyErrorMessage: !hasCached ? ordersState.errorMessage : null,
      inlineErrorMessage: hasCached ? ordersState.errorMessage : null,
      emptyTitle: 'Belum ada riwayat pesanan',
      emptyDescription:
          'Pesanan yang selesai atau berakhir akan tercatat di sini.',
      onOpenOrderDetail: onOpenOrderDetail,
      onRetry: onRefresh,
    );
  }
}

class _OrderListBody extends StatelessWidget {
  const _OrderListBody({
    required this.items,
    required this.isLoading,
    required this.emptyTitle,
    required this.emptyDescription,
    required this.onOpenOrderDetail,
    this.emptyErrorMessage,
    this.inlineErrorMessage,
    this.onRetry,
  });

  final List<OwnerOrderSummaryDto> items;
  final bool isLoading;
  final String? emptyErrorMessage;
  final String? inlineErrorMessage;
  final String emptyTitle;
  final String emptyDescription;
  final ValueChanged<OwnerOrderSummaryDto> onOpenOrderDetail;
  final Future<void> Function()? onRetry;

  @override
  Widget build(BuildContext context) {
    if (isLoading) {
      return _withRefreshContent(
        const KcLoadingState(message: 'Memuat daftar pesanan...'),
      );
    }

    if (emptyErrorMessage != null && emptyErrorMessage!.trim().isNotEmpty) {
      return _withRefreshContent(
        KcEmptyState(
          icon: Icons.cloud_off_outlined,
          title: 'Gagal memuat pesanan',
          description: emptyErrorMessage,
          actionLabel: onRetry != null ? 'Coba Lagi' : null,
          onAction: onRetry == null ? null : () => unawaited(onRetry!()),
        ),
      );
    }

    final hasInlineError =
        inlineErrorMessage != null && inlineErrorMessage!.trim().isNotEmpty;

    if (items.isEmpty) {
      return _withRefreshContent(
        Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            if (hasInlineError)
              Padding(
                padding: const EdgeInsets.fromLTRB(
                  KcSpacing.pageHorizontal,
                  KcSpacing.sm,
                  KcSpacing.pageHorizontal,
                  0,
                ),
                child: OwnerInlineErrorBanner(message: inlineErrorMessage!),
              ),
            KcEmptyState(
              icon: Icons.receipt_long_outlined,
              title: emptyTitle,
              description: emptyDescription,
            ),
          ],
        ),
      );
    }

    final listView = ListView.builder(
      physics: const AlwaysScrollableScrollPhysics(),
      padding: const EdgeInsets.only(bottom: KcSpacing.lg),
      itemCount: items.length + (hasInlineError ? 1 : 0),
      itemBuilder: (context, index) {
        if (hasInlineError && index == 0) {
          return Padding(
            padding: const EdgeInsets.fromLTRB(
              KcSpacing.pageHorizontal,
              KcSpacing.sm,
              KcSpacing.pageHorizontal,
              KcSpacing.xs,
            ),
            child: OwnerInlineErrorBanner(message: inlineErrorMessage!),
          );
        }

        final orderIndex = hasInlineError ? index - 1 : index;
        final order = items[orderIndex];
        return Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            if (orderIndex > 0)
              const OwnerHairlineDivider(indent: KcSpacing.pageHorizontal),
            OwnerOrderSummaryRow(
              order: order,
              showTimestamp: true,
              showItemCountFallback: true,
              onTap: () => onOpenOrderDetail(order),
            ),
          ],
        );
      },
    );

    if (onRetry == null) return listView;
    return KcRefreshIndicator(onRefresh: onRetry!, child: listView);
  }

  Widget _withRefreshContent(Widget child) {
    final scrollView = CustomScrollView(
      physics: const AlwaysScrollableScrollPhysics(),
      slivers: [SliverFillRemaining(hasScrollBody: false, child: child)],
    );
    if (onRetry == null) return scrollView;
    return KcRefreshIndicator(onRefresh: onRetry!, child: scrollView);
  }
}
