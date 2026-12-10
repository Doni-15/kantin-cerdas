import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import 'package:kantin_cerdas/features/customer/application/customer_media.dart';

import 'package:kantin_cerdas/features/customer/application/customer_state.dart';
import 'package:kantin_cerdas/features/customer/presentation/widgets/compact_menu_card.dart';
import 'package:kantin_cerdas/features/customer/presentation/widgets/compact_stall_card.dart';
import 'package:kantin_cerdas/shared/widgets/kc_empty_state.dart';
import 'package:kantin_cerdas/shared/widgets/kc_loading_state.dart';
import 'package:kantin_cerdas/shared/widgets/kc_search_field.dart';
import 'package:kantin_cerdas/theme/kc_theme_exports.dart';

/// UI-CUSTOMER-008 — Pencarian Global.
///
/// Satu input mencari lintas kantin dan menu sekaligus dalam 2 kelompok hasil
/// terpisah (**Kantin** dan **Menu**) dalam satu scroll.
class GlobalSearchPage extends StatefulWidget {
  const GlobalSearchPage({
    super.key,
    required this.searchState,
    required this.onQueryChanged,
    required this.onCleared,
    required this.onOpenStall,
    required this.onOpenMenu,
    this.onSubmitted,
    this.initialQuery,
    this.catalogState = const CustomerHomeState(),
    this.onRetryCatalog,
  });

  final CustomerSearchState searchState;
  final ValueChanged<String> onQueryChanged;
  final ValueChanged<String>? onSubmitted;
  final VoidCallback onCleared;
  final ValueChanged<CatalogStallDto> onOpenStall;
  final ValueChanged<CatalogMenuItemDto> onOpenMenu;
  final String? initialQuery;
  final CustomerHomeState catalogState;
  final VoidCallback? onRetryCatalog;

  @override
  State<GlobalSearchPage> createState() => _GlobalSearchPageState();
}

class _GlobalSearchPageState extends State<GlobalSearchPage> {
  late final TextEditingController _controller;

  @override
  void initState() {
    super.initState();
    _controller = TextEditingController(
      text: widget.initialQuery ?? widget.searchState.query,
    );
  }

  @override
  void didUpdateWidget(GlobalSearchPage oldWidget) {
    super.didUpdateWidget(oldWidget);
    final query = widget.searchState.query;
    if (oldWidget.searchState.query != query &&
        _controller.text.trim() != query) {
      _controller.value = TextEditingValue(
        text: query,
        selection: TextSelection.collapsed(offset: query.length),
      );
    }
  }

  @override
  void dispose() {
    _controller.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final colors = theme.colorScheme;
    final textTheme = theme.textTheme;
    final state = widget.searchState;
    final catalog = widget.catalogState;
    final browse = _controller.text.trim().isEmpty && state.query.isEmpty;
    final openStalls = browse
        ? catalog.stalls.where((stall) => stall.isOpen).toList()
        : <CatalogStallDto>[];

    return SafeArea(
      child: CustomScrollView(
        slivers: [
          SliverPadding(
            padding: const EdgeInsets.fromLTRB(
              KcSpacing.pageHorizontal,
              KcSpacing.md,
              KcSpacing.pageHorizontal,
              KcSpacing.sm,
            ),
            sliver: SliverToBoxAdapter(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  Text(
                    'Cari',
                    style: textTheme.headlineLarge?.copyWith(
                      color: colors.onSurface,
                    ),
                  ),
                  const SizedBox(height: KcSpacing.md),
                  KcSearchField(
                    controller: _controller,
                    hintText: 'Cari kantin atau makanan...',
                    onChanged: widget.onQueryChanged,
                    onSubmitted: widget.onSubmitted ?? widget.onQueryChanged,
                    onCleared: widget.onCleared,
                  ),
                ],
              ),
            ),
          ),

          if (browse) ...[
            SliverPadding(
              padding: const EdgeInsets.symmetric(
                horizontal: KcSpacing.pageHorizontal,
                vertical: KcSpacing.xs,
              ),
              sliver: SliverToBoxAdapter(
                child: Semantics(
                  header: true,
                  child: Text('Kantin yang buka', style: textTheme.titleLarge),
                ),
              ),
            ),
            if (openStalls.isNotEmpty)
              SliverPadding(
                padding: const EdgeInsets.fromLTRB(
                  KcSpacing.pageHorizontal,
                  KcSpacing.xs,
                  KcSpacing.pageHorizontal,
                  KcSpacing.lg * 2,
                ),
                sliver: SliverList.separated(
                  itemCount: openStalls.length,
                  separatorBuilder: (_, _) =>
                      const SizedBox(height: KcSpacing.xs),
                  itemBuilder: (_, index) {
                    final stall = openStalls[index];
                    Widget row(ImageProvider<Object>? photo) =>
                        CompactStallCard(
                          stall: stall,
                          onTap: () => widget.onOpenStall(stall),
                          photoProvider: photo,
                        );
                    if (!stall.hasPhoto) return row(null);
                    return Consumer(
                      builder: (_, ref, _) => row(
                        ref
                            .watch(
                              customerPhotoProvider((
                                id: stall.id,
                                stall: true,
                              )),
                            )
                            .asData
                            ?.value,
                      ),
                    );
                  },
                ),
              )
            else if (catalog.errorMessage case final message?)
              SliverFillRemaining(
                hasScrollBody: false,
                child: KcEmptyState(
                  icon: Icons.cloud_off_outlined,
                  title: 'Katalog belum tersedia',
                  description: message,
                  actionLabel: widget.onRetryCatalog == null
                      ? null
                      : 'Coba Lagi',
                  onAction: widget.onRetryCatalog,
                ),
              )
            else if (catalog.isLoading || !catalog.hasLoaded)
              const SliverFillRemaining(
                hasScrollBody: false,
                child: KcLoadingState(message: 'Memuat daftar kantin...'),
              )
            else
              const SliverToBoxAdapter(
                child: Padding(
                  padding: EdgeInsets.all(KcSpacing.pageHorizontal),
                  child: Text('Belum ada kantin yang buka.'),
                ),
              ),
          ] else if (state.isLoading)
            const SliverFillRemaining(
              hasScrollBody: false,
              child: KcLoadingState(message: 'Mencari katalog...'),
            )
          else if (state.errorMessage != null)
            SliverFillRemaining(
              hasScrollBody: false,
              child: KcEmptyState(
                icon: Icons.cloud_off_outlined,
                title: 'Pencarian gagal',
                description: state.errorMessage,
                actionLabel: 'Coba Lagi',
                onAction: () => (widget.onSubmitted ?? widget.onQueryChanged)(
                  _controller.text,
                ),
              ),
            )
          else if (state.isEmptyResults)
            const SliverFillRemaining(
              hasScrollBody: false,
              child: KcEmptyState(
                icon: Icons.search_off_rounded,
                title: 'Tidak ada hasil',
                description:
                    'Tidak ditemukan kantin atau menu yang cocok dengan kata kunci tersebut.',
              ),
            )
          else
            SliverPadding(
              padding: const EdgeInsets.fromLTRB(
                KcSpacing.pageHorizontal,
                KcSpacing.sm,
                KcSpacing.pageHorizontal,
                KcSpacing.lg * 2,
              ),
              sliver: SliverList(
                delegate: SliverChildListDelegate([
                  if (state.stalls.isNotEmpty) ...[
                    Text(
                      'Kantin',
                      style: textTheme.titleLarge?.copyWith(
                        color: colors.onSurface,
                      ),
                    ),
                    const SizedBox(height: KcSpacing.xs),
                    for (var i = 0; i < state.stalls.length; i++) ...[
                      if (i > 0) const SizedBox(height: KcSpacing.xs),
                      CompactStallCard(
                        stall: state.stalls[i],
                        onTap: () => widget.onOpenStall(state.stalls[i]),
                      ),
                    ],
                    const SizedBox(height: KcSpacing.lg),
                  ],
                  if (state.menus.isNotEmpty) ...[
                    Text(
                      'Menu',
                      style: textTheme.titleLarge?.copyWith(
                        color: colors.onSurface,
                      ),
                    ),
                    const SizedBox(height: KcSpacing.xs),
                    for (var i = 0; i < state.menus.length; i++) ...[
                      if (i > 0) const SizedBox(height: KcSpacing.xs),
                      CompactMenuCard(
                        menu: state.menus[i],
                        showStallName: true,
                        onTap: () => widget.onOpenMenu(state.menus[i]),
                      ),
                    ],
                  ],
                ]),
              ),
            ),
        ],
      ),
    );
  }
}
