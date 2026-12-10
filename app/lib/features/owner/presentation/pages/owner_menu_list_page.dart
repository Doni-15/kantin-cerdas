import 'dart:async';
import 'package:flutter/material.dart';
import 'package:kantin_cerdas/features/owner/application/owner_state.dart';
import 'package:kantin_cerdas/features/owner/presentation/widgets/owner_presentation_helpers.dart';
import 'package:kantin_cerdas/shared/utils/kc_formatters.dart';
import 'package:kantin_cerdas/shared/utils/kc_status_tone.dart';
import 'package:kantin_cerdas/shared/widgets/kc_empty_state.dart';
import 'package:kantin_cerdas/shared/widgets/kc_loading_state.dart';
import 'package:kantin_cerdas/shared/widgets/kc_refresh_indicator.dart';
import 'package:kantin_cerdas/shared/widgets/kc_search_field.dart';
import 'package:kantin_cerdas/theme/kc_theme_exports.dart';

/// UI-OWNER-004 — Daftar Menu Aktif & Arsip.
///
/// Katalog operasional datar (surface-first): tautan `Kategori Menu` terintegrasi
/// rapi di baris judul (tanpa tombol Tambah di header), daftar penuh ber-divider
/// tipis tanpa kartu luar, baris ringkas yang menjaga jarak aman `Switch` dari
/// FAB bulat `+` kanan bawah pada tab `Menu Aktif`.
class OwnerMenuListPage extends StatefulWidget {
  const OwnerMenuListPage({
    super.key,
    required this.menusState,
    required this.onOpenCategories,
    required this.onOpenAddMenu,
    required this.onOpenMenuDetail,
    required this.onToggleAvailability,
    this.onRetry,
    this.onTabChanged,
    this.menuPhotoFor,
    this.showStandaloneFab = true,
  });

  final OwnerMenusState menusState;
  final VoidCallback onOpenCategories;
  final VoidCallback onOpenAddMenu;
  final ValueChanged<OwnerMenuDto> onOpenMenuDetail;
  final void Function(String menuId, bool nextAvailable) onToggleAvailability;
  final Future<void> Function()? onRetry;
  final ValueChanged<bool>? onTabChanged;
  final bool showStandaloneFab;
  final Widget Function(OwnerMenuDto)? menuPhotoFor;

  @override
  State<OwnerMenuListPage> createState() => _OwnerMenuListPageState();
}

class _OwnerMenuListPageState extends State<OwnerMenuListPage>
    with SingleTickerProviderStateMixin {
  late final TabController _tabController;
  String _query = '';

  bool get _isOnActiveTab => _tabController.index == 0;

  @override
  void initState() {
    super.initState();

    _tabController = TabController(length: 2, vsync: this)
      ..addListener(() {
        if (!_tabController.indexIsChanging) {
          setState(() {});
          widget.onTabChanged?.call(_isOnActiveTab);
        }
      });
  }

  @override
  void dispose() {
    _tabController.dispose();
    super.dispose();
  }

  List<OwnerMenuDto> _filter(List<OwnerMenuDto> source) {
    final q = _query.trim().toLowerCase();
    if (q.isEmpty) return source;
    return source
        .where(
          (m) =>
              m.name.toLowerCase().contains(q) ||
              m.categoryName.toLowerCase().contains(q),
        )
        .toList();
  }

  Widget _withRefresh(Widget child) {
    final scrollView = CustomScrollView(
      physics: const AlwaysScrollableScrollPhysics(),
      slivers: [SliverFillRemaining(hasScrollBody: false, child: child)],
    );
    if (widget.onRetry == null) return scrollView;
    return KcRefreshIndicator(onRefresh: widget.onRetry!, child: scrollView);
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final colors = theme.colorScheme;
    final textTheme = theme.textTheme;

    final active = _filter(widget.menusState.activeMenus);
    final archived = _filter(widget.menusState.archivedMenus);

    final content = SafeArea(
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Padding(
            padding: const EdgeInsets.fromLTRB(
              KcSpacing.pageHorizontal,
              KcSpacing.sm,
              KcSpacing.xs,
              KcSpacing.xs,
            ),
            child: OwnerAdaptiveHeaderPair(
              wrapBelowWidth: 270,
              wrapAboveTextScale: 1.5,
              crossAxisAlignment: CrossAxisAlignment.center,
              leading: Text(
                'Menu',
                style: textTheme.headlineLarge?.copyWith(
                  color: colors.onSurface,
                ),
              ),
              trailing: TextButton.icon(
                onPressed: widget.onOpenCategories,
                style: TextButton.styleFrom(
                  minimumSize: const Size(
                    KcSizes.minimumTouchTarget,
                    KcSizes.minimumTouchTarget,
                  ),
                  foregroundColor: colors.primary,
                  padding: const EdgeInsets.symmetric(horizontal: KcSpacing.sm),
                ),
                icon: const Icon(Icons.category_outlined, size: 18),
                label: const Text('Kategori Menu'),
              ),
            ),
          ),
          Padding(
            padding: const EdgeInsets.fromLTRB(
              KcSpacing.pageHorizontal,
              0,
              KcSpacing.pageHorizontal,
              KcSpacing.xs,
            ),
            child: KcSearchField(
              hintText: 'Cari menu kantin...',
              onChanged: (v) => setState(() => _query = v),
              onCleared: () => setState(() => _query = ''),
            ),
          ),
          TabBar(
            controller: _tabController,
            labelColor: colors.primary,
            unselectedLabelColor: colors.onSurfaceVariant,
            indicatorColor: colors.primary,
            dividerColor: colors.outlineVariant.withValues(alpha: 0.72),
            tabs: const [
              Tab(text: 'Menu Aktif'),
              Tab(text: 'Arsip'),
            ],
          ),
          if (widget.menusState.errorMessage != null &&
              widget.menusState.errorMessage!.trim().isNotEmpty &&
              (widget.menusState.activeMenus.isNotEmpty ||
                  widget.menusState.archivedMenus.isNotEmpty))
            Padding(
              padding: const EdgeInsets.fromLTRB(
                KcSpacing.pageHorizontal,
                KcSpacing.xs,
                KcSpacing.pageHorizontal,
                0,
              ),
              child: OwnerInlineErrorBanner(
                message: widget.menusState.errorMessage!,
              ),
            ),
          Expanded(
            child:
                widget.menusState.isLoading &&
                    widget.menusState.activeMenus.isEmpty &&
                    widget.menusState.archivedMenus.isEmpty
                ? _withRefresh(const KcLoadingState(message: 'Memuat menu...'))
                : widget.menusState.errorMessage != null &&
                      widget.menusState.errorMessage!.trim().isNotEmpty &&
                      widget.menusState.activeMenus.isEmpty &&
                      widget.menusState.archivedMenus.isEmpty
                ? _withRefresh(
                    KcEmptyState(
                      icon: Icons.cloud_off_outlined,
                      title: 'Gagal memuat menu',
                      description: widget.menusState.errorMessage!.trim(),
                      actionLabel: widget.onRetry != null ? 'Coba Lagi' : null,
                      onAction: widget.onRetry == null
                          ? null
                          : () => unawaited(widget.onRetry!()),
                    ),
                  )
                : TabBarView(
                    controller: _tabController,
                    children: [
                      _MenuListSection(
                        items: active,
                        isArchiveTab: false,
                        isMutating: widget.menusState.isMutating,
                        onOpenMenu: widget.onOpenMenuDetail,
                        menuPhotoFor: widget.menuPhotoFor,
                        onToggleAvailability: widget.onToggleAvailability,
                        onRefresh: widget.onRetry,
                      ),
                      _MenuListSection(
                        items: archived,
                        isArchiveTab: true,
                        isMutating: widget.menusState.isMutating,
                        onOpenMenu: widget.onOpenMenuDetail,
                        menuPhotoFor: widget.menuPhotoFor,
                        onToggleAvailability: widget.onToggleAvailability,
                        onRefresh: widget.onRetry,
                      ),
                    ],
                  ),
          ),
        ],
      ),
    );

    if (!widget.showStandaloneFab) return content;

    return Scaffold(
      backgroundColor: colors.surface,
      body: content,
      floatingActionButton: _isOnActiveTab
          ? FloatingActionButton(
              onPressed: widget.onOpenAddMenu,
              tooltip: 'Tambah Menu',
              shape: const CircleBorder(),
              child: const Icon(
                Icons.add_rounded,
                semanticLabel: 'Tambah Menu',
              ),
            )
          : null,
    );
  }
}

class _MenuListSection extends StatelessWidget {
  const _MenuListSection({
    required this.items,
    required this.isArchiveTab,
    required this.isMutating,
    required this.onOpenMenu,
    required this.onToggleAvailability,
    required this.menuPhotoFor,
    this.onRefresh,
  });

  final List<OwnerMenuDto> items;
  final bool isArchiveTab;
  final bool isMutating;
  final ValueChanged<OwnerMenuDto> onOpenMenu;
  final void Function(String menuId, bool nextAvailable) onToggleAvailability;
  final Widget Function(OwnerMenuDto)? menuPhotoFor;
  final Future<void> Function()? onRefresh;

  @override
  Widget build(BuildContext context) {
    late final Widget scrollView;

    if (items.isEmpty) {
      scrollView = CustomScrollView(
        physics: const AlwaysScrollableScrollPhysics(),
        slivers: [
          SliverFillRemaining(
            hasScrollBody: false,
            child: KcEmptyState(
              icon: Icons.restaurant_menu_outlined,
              title: isArchiveTab
                  ? 'Belum ada menu arsip'
                  : 'Belum ada menu aktif',
              description: isArchiveTab
                  ? 'Menu yang diarsipkan akan tampil di sini dan dapat dipulihkan kembali.'
                  : 'Tekan tombol + untuk menambahkan menu pertama kantinmu.',
            ),
          ),
        ],
      );
    } else {
      final groups = <({String id, String? name}), List<OwnerMenuDto>>{};
      for (final item in items) {
        final key = (
          id: item.categoryId,
          name: item.categoryId.isEmpty ? item.categoryName : null,
        );
        groups.putIfAbsent(key, () => []).add(item);
      }
      final rows = [
        for (final group in groups.values)
          for (var i = 0; i < group.length; i++)
            (
              item: group[i],
              heading: i == 0
                  ? group
                            .map((item) => item.categoryName)
                            .where((name) => name.trim().isNotEmpty)
                            .firstOrNull ??
                        'Kategori tidak tercantum'
                  : null,
            ),
      ];
      scrollView = ListView.builder(
        physics: const AlwaysScrollableScrollPhysics(),
        padding: EdgeInsets.only(
          top: 4,
          // Ruang napas nyaman agar item terakhir bebas penuh di atas FAB `+`.
          bottom: isArchiveTab ? KcSpacing.lg : KcSpacing.lg * 4,
        ),
        itemCount: rows.length,
        itemBuilder: (context, index) {
          final (:item, :heading) = rows[index];
          return Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              if (heading != null)
                Padding(
                  padding: EdgeInsets.fromLTRB(
                    KcSpacing.pageHorizontal,
                    index == 0 ? KcSpacing.xs : KcSpacing.md,
                    KcSpacing.pageHorizontal,
                    KcSpacing.xs / 2,
                  ),
                  child: Semantics(
                    header: true,
                    child: Text(
                      heading,
                      style: Theme.of(context).textTheme.titleMedium,
                    ),
                  ),
                )
              else
                const OwnerHairlineDivider(indent: KcSpacing.pageHorizontal),
              _OwnerMenuRow(
                item: item,
                isArchiveTab: isArchiveTab,
                isMutating: isMutating,
                menuPhotoFor: menuPhotoFor,
                onOpenMenu: () => onOpenMenu(item),
                onToggleAvailability: (next) =>
                    onToggleAvailability(item.id, next),
              ),
            ],
          );
        },
      );
    }

    if (onRefresh == null) return scrollView;
    return KcRefreshIndicator(onRefresh: onRefresh!, child: scrollView);
  }
}

/// Baris menu operasional datar & kompak (UI-003, UI-004, UI-008):
/// - Lebar penuh di permukaan halaman (+32dp ekstra ruang nama menu).
/// - Harga tetap tampil langsung di bawah nama menu.
/// - `Switch` ketersediaan & `OwnerStatusDotText` rata kiri di bawah detail
///   sehingga selalu berjarak >=104dp dari zona FAB kanan bawah di semua scroll.
class _OwnerMenuRow extends StatelessWidget {
  const _OwnerMenuRow({
    required this.item,
    required this.isArchiveTab,
    required this.isMutating,
    required this.menuPhotoFor,
    required this.onOpenMenu,
    required this.onToggleAvailability,
  });

  final OwnerMenuDto item;
  final bool isArchiveTab;
  final bool isMutating;
  final Widget Function(OwnerMenuDto)? menuPhotoFor;
  final VoidCallback onOpenMenu;
  final ValueChanged<bool> onToggleAvailability;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final colors = theme.colorScheme;
    final textTheme = theme.textTheme;
    final hasPhotoSlot = menuPhotoFor != null;

    return InkWell(
      onTap: onOpenMenu,
      child: Padding(
        padding: EdgeInsets.fromLTRB(
          KcSpacing.pageHorizontal,
          10,
          KcSpacing.pageHorizontal,
          isArchiveTab ? 10 : 4,
        ),
        child: Row(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            if (hasPhotoSlot) ...[
              Padding(
                padding: const EdgeInsets.only(top: 2),
                child: ClipRRect(
                  borderRadius: BorderRadius.circular(KcRadius.small),
                  child: Container(
                    width: 56,
                    height: 56,
                    color: colors.surfaceContainer,
                    child: menuPhotoFor!(item),
                  ),
                ),
              ),
              const SizedBox(width: KcSpacing.sm),
            ],
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                mainAxisSize: MainAxisSize.min,
                children: [
                  Row(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Expanded(
                        child: Text(
                          item.name,
                          maxLines: 2,
                          overflow: TextOverflow.ellipsis,
                          style: textTheme.titleSmall?.copyWith(
                            color: colors.onSurface,
                            fontWeight: FontWeight.w600,
                          ),
                        ),
                      ),
                      const SizedBox(width: 4),
                      Padding(
                        padding: const EdgeInsets.only(top: 2),
                        child: ExcludeSemantics(
                          child: Icon(
                            Icons.chevron_right_rounded,
                            size: 18,
                            color: colors.onSurfaceVariant,
                          ),
                        ),
                      ),
                    ],
                  ),
                  const SizedBox(height: 2),
                  Text(
                    KcFormatters.idr(item.price),
                    style: textTheme.titleSmall?.copyWith(
                      color: colors.onSurface,
                      fontWeight: FontWeight.w600,
                      fontFeatures: const [FontFeature.tabularFigures()],
                    ),
                  ),
                  if (isArchiveTab) ...[
                    const SizedBox(height: 6),
                    const OwnerStatusDotText(
                      label: 'Diarsipkan',
                      tone: KcStatusTone.neutral,
                    ),
                  ] else
                    Padding(
                      padding: const EdgeInsets.only(top: 2),
                      child: Row(
                        mainAxisSize: MainAxisSize.min,
                        crossAxisAlignment: CrossAxisAlignment.center,
                        children: [
                          MergeSemantics(
                            child: Semantics(
                              label: 'Ketersediaan ${item.name}',
                              child: Switch(
                                value: item.isAvailable,
                                materialTapTargetSize:
                                    MaterialTapTargetSize.padded,
                                onChanged: isMutating
                                    ? null
                                    : onToggleAvailability,
                              ),
                            ),
                          ),
                          const SizedBox(width: 4),
                          Flexible(
                            child: ExcludeSemantics(
                              child: OwnerStatusDotText(
                                label: item.isAvailable ? 'Tersedia' : 'Habis',
                                tone: item.isAvailable
                                    ? KcStatusTone.success
                                    : KcStatusTone.error,
                              ),
                            ),
                          ),
                        ],
                      ),
                    ),
                ],
              ),
            ),
          ],
        ),
      ),
    );
  }
}
