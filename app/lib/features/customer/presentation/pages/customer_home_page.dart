import 'package:flutter/material.dart';
import 'package:kantin_cerdas/features/customer/application/customer_state.dart';
import 'package:kantin_cerdas/features/customer/presentation/widgets/compact_stall_card.dart';
import 'package:kantin_cerdas/shared/utils/kc_formatters.dart';
import 'package:kantin_cerdas/shared/widgets/kc_empty_state.dart';
import 'package:kantin_cerdas/shared/widgets/kc_status_text.dart';
import 'package:kantin_cerdas/shared/widgets/kc_loading_state.dart';
import 'package:kantin_cerdas/shared/widgets/kc_refresh_indicator.dart';
import 'package:kantin_cerdas/shared/widgets/kc_search_field.dart';
import 'package:kantin_cerdas/theme/kc_theme_exports.dart';

/// UI-CUSTOMER-001 — Beranda Customer.
class CustomerHomePage extends StatelessWidget {
  const CustomerHomePage({
    super.key,
    required this.stalls,
    required this.selectedFilter,
    required this.onSelectFilter,
    required this.onOpenStall,
    required this.onOpenCart,
    required this.onOpenSearch,
    required this.onRefresh,
    this.activeOrders = const [],
    this.onOpenOrder,
    this.onViewActiveOrders,
    this.cartItemCount = 0,
    this.isLoading = false,
    this.errorMessage,
    this.onRetry,
  });

  final List<CatalogStallDto> stalls;
  final CustomerStallFilter selectedFilter;
  final ValueChanged<CustomerStallFilter> onSelectFilter;
  final ValueChanged<CatalogStallDto> onOpenStall;
  final VoidCallback onOpenCart;
  final ValueChanged<String> onOpenSearch;
  final Future<void> Function() onRefresh;

  final List<CustomerOrderSummaryDto> activeOrders;
  final ValueChanged<CustomerOrderSummaryDto>? onOpenOrder;
  final VoidCallback? onViewActiveOrders;
  final int cartItemCount;
  final bool isLoading;
  final String? errorMessage;
  final VoidCallback? onRetry;

  List<CatalogStallDto> get _visibleStalls => switch (selectedFilter) {
    CustomerStallFilter.all => stalls,
    CustomerStallFilter.open => stalls.where((s) => s.isOpen).toList(),
    CustomerStallFilter.closed => stalls.where((s) => !s.isOpen).toList(),
  };

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final colors = theme.colorScheme;
    final textTheme = theme.textTheme;
    final visible = _visibleStalls;
    final order = activeOrders.firstOrNull;

    return SafeArea(
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Padding(
            padding: const EdgeInsets.fromLTRB(
              KcSpacing.pageHorizontal,
              KcSpacing.xs,
              KcSpacing.pageHorizontal,
              KcSpacing.xs,
            ),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                Row(
                  children: [
                    Expanded(
                      child: Text(
                        'Mau makan apa hari ini?',
                        style: textTheme.titleLarge,
                      ),
                    ),
                    const SizedBox(width: KcSpacing.xs),
                    _CartIconButton(
                      count: cartItemCount,
                      onPressed: onOpenCart,
                    ),
                  ],
                ),
                const SizedBox(height: KcSpacing.xs),
                KcSearchField(
                  hintText: 'Cari makanan atau kantin...',
                  onSubmitted: onOpenSearch,
                ),
              ],
            ),
          ),
          Expanded(
            child: KcRefreshIndicator(
              onRefresh: onRefresh,
              child: CustomScrollView(
                physics: const AlwaysScrollableScrollPhysics(),
                slivers: [
                  if (order != null)
                    SliverToBoxAdapter(
                      child: Padding(
                        padding: const EdgeInsets.fromLTRB(
                          KcSpacing.pageHorizontal,
                          KcSpacing.sm,
                          KcSpacing.pageHorizontal,
                          0,
                        ),
                        child: _ActiveOrderSummary(
                          order: order,
                          onOpen: onOpenOrder == null
                              ? null
                              : () => onOpenOrder!(order),
                          onViewAll: activeOrders.length > 1
                              ? onViewActiveOrders
                              : null,
                        ),
                      ),
                    ),
                  SliverPadding(
                    padding: const EdgeInsets.fromLTRB(
                      KcSpacing.pageHorizontal,
                      KcSpacing.md,
                      KcSpacing.pageHorizontal,
                      KcSpacing.xs,
                    ),
                    sliver: SliverToBoxAdapter(
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Text(
                            'Jelajahi Kantin',
                            style: textTheme.titleLarge?.copyWith(
                              color: colors.onSurface,
                            ),
                          ),
                          const SizedBox(height: KcSpacing.xs),

                          Wrap(
                            spacing: KcSpacing.xs,
                            runSpacing: KcSpacing.xs,
                            children: [
                              for (final filter in CustomerStallFilter.values)
                                ChoiceChip(
                                  label: Text(filter.label),
                                  selected: selectedFilter == filter,
                                  onSelected: (_) => onSelectFilter(filter),
                                ),
                            ],
                          ),
                        ],
                      ),
                    ),
                  ),

                  if (isLoading && stalls.isEmpty)
                    const SliverFillRemaining(
                      hasScrollBody: false,
                      child: KcLoadingState(message: 'Memuat daftar kantin...'),
                    )
                  else if (errorMessage != null && stalls.isEmpty)
                    SliverFillRemaining(
                      hasScrollBody: false,
                      child: KcEmptyState(
                        icon: Icons.cloud_off_outlined,
                        title: 'Katalog belum tersedia',
                        description: errorMessage,
                        actionLabel: onRetry != null ? 'Coba Lagi' : null,
                        onAction: onRetry,
                      ),
                    )
                  else if (visible.isEmpty)
                    const SliverFillRemaining(
                      hasScrollBody: false,
                      child: KcEmptyState(
                        icon: Icons.storefront_outlined,
                        title: 'Tidak ada kantin ditemukan',
                        description:
                            'Coba pilih filter lain untuk melihat kantin.',
                      ),
                    )
                  else
                    SliverPadding(
                      padding: const EdgeInsets.fromLTRB(
                        KcSpacing.pageHorizontal,
                        KcSpacing.xs,
                        KcSpacing.pageHorizontal,
                        KcSpacing.lg * 2,
                      ),
                      sliver: SliverList.separated(
                        itemCount: visible.length,
                        separatorBuilder: (_, _) =>
                            const SizedBox(height: KcSpacing.xs),
                        itemBuilder: (context, index) {
                          final stall = visible[index];

                          return CompactStallCard(
                            stall: stall,
                            onTap: () => onOpenStall(stall),
                          );
                        },
                      ),
                    ),
                ],
              ),
            ),
          ),
        ],
      ),
    );
  }
}

class _ActiveOrderSummary extends StatelessWidget {
  const _ActiveOrderSummary({required this.order, this.onOpen, this.onViewAll});

  final CustomerOrderSummaryDto order;
  final VoidCallback? onOpen;
  final VoidCallback? onViewAll;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Row(
          children: [
            Expanded(
              child: Semantics(
                header: true,
                child: Text(
                  'Pesanan Aktif',
                  style: theme.textTheme.titleMedium,
                ),
              ),
            ),
            if (onViewAll != null)
              TextButton(
                onPressed: onViewAll,
                child: const Text('Lihat semua'),
              ),
          ],
        ),
        const SizedBox(height: KcSpacing.xs),
        Card(
          color: theme.colorScheme.surfaceContainer,
          shape: RoundedRectangleBorder(
            borderRadius: BorderRadius.circular(KcRadius.control),
          ),
          clipBehavior: Clip.antiAlias,
          child: ListTile(
            onTap: onOpen,
            title: Text(order.stallName, style: theme.textTheme.titleSmall),
            subtitle: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  '#${order.orderNumber} · ${KcFormatters.idr(order.totalAmount)}',
                ),
                const SizedBox(height: KcSpacing.xs / 2),
                KcStatusText(
                  label: order.status.label,
                  tone: order.status.statusTone,
                ),
              ],
            ),
            trailing: const Icon(Icons.chevron_right_rounded),
          ),
        ),
      ],
    );
  }
}

class _CartIconButton extends StatelessWidget {
  const _CartIconButton({required this.count, required this.onPressed});

  final int count;
  final VoidCallback onPressed;

  @override
  Widget build(BuildContext context) {
    final icon = const Icon(
      Icons.shopping_cart_outlined,
      semanticLabel: 'Keranjang',
    );

    return IconButton(
      onPressed: onPressed,
      tooltip: 'Keranjang',
      constraints: const BoxConstraints(
        minWidth: KcSizes.minimumTouchTarget,
        minHeight: KcSizes.minimumTouchTarget,
      ),
      icon: count > 0 ? Badge.count(count: count, child: icon) : icon,
    );
  }
}
