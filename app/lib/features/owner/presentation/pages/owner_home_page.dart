import 'dart:async';
import 'package:flutter/material.dart';
import 'package:kantin_cerdas/features/owner/application/owner_state.dart';
import 'package:kantin_cerdas/features/owner/presentation/widgets/owner_presentation_helpers.dart';
import 'package:kantin_cerdas/shared/widgets/kc_confirm_sheet.dart';
import 'package:kantin_cerdas/shared/widgets/kc_empty_state.dart';
import 'package:kantin_cerdas/shared/widgets/kc_loading_state.dart';
import 'package:kantin_cerdas/shared/widgets/kc_primary_button.dart';
import 'package:kantin_cerdas/shared/widgets/kc_refresh_indicator.dart';
import 'package:kantin_cerdas/shared/widgets/kc_status_text.dart';
import 'package:kantin_cerdas/theme/kc_theme_exports.dart';

/// UI-OWNER-001 — Beranda Owner.
///
/// Ruang kerja operasional datar (surface-first): identitas kantin & status
/// buka/tutup ringkas di bagian atas, strip angka pesanan aktif tanpa kartu,
/// dan daftar penuh `Perlu Ditangani` sebagai fokus utama layar.
class OwnerHomePage extends StatelessWidget {
  const OwnerHomePage({
    super.key,
    required this.dashboardState,
    required this.onOpenAccount,
    required this.onOpenStallSetup,
    required this.onToggleStallOpen,
    required this.onOpenOrdersWithFilter,
    required this.onOpenOrderDetail,
    this.onRetry,
  });

  final OwnerDashboardState dashboardState;
  final VoidCallback onOpenAccount;
  final VoidCallback onOpenStallSetup;
  final ValueChanged<bool> onToggleStallOpen;
  final ValueChanged<KcOrderStatus?> onOpenOrdersWithFilter;
  final ValueChanged<OwnerOrderSummaryDto> onOpenOrderDetail;
  final Future<void> Function()? onRetry;

  Widget _withRefreshContent(Widget child) {
    final scrollView = CustomScrollView(
      physics: const AlwaysScrollableScrollPhysics(),
      slivers: [SliverFillRemaining(hasScrollBody: false, child: child)],
    );
    if (onRetry == null) return scrollView;
    return KcRefreshIndicator(onRefresh: onRetry!, child: scrollView);
  }

  Widget _withRefreshScroll(Widget child) {
    if (onRetry == null) return child;
    return KcRefreshIndicator(onRefresh: onRetry!, child: child);
  }

  Future<void> _confirmToggleOpen(
    BuildContext context,
    OwnerStallDto stall,
  ) async {
    if (dashboardState.isMutating) return;

    final nextOpen = !stall.isOpen;
    final confirmed = await KcConfirmSheet.show(
      context,
      title: nextOpen ? 'Buka kantin sekarang?' : 'Tutup kantin sementara?',
      description: nextOpen
          ? 'Kantin akan mulai menerima pesanan baru dari Customer.'
          : 'Kantin berhenti menerima pesanan baru. Pesanan aktif yang sudah masuk tetap dapat kamu tangani.',
      confirmLabel: nextOpen ? 'Buka Kantin' : 'Tutup Kantin',
      cancelLabel: 'Batal',
      isDestructive: !nextOpen,
    );

    if (confirmed == true && context.mounted && !dashboardState.isMutating) {
      onToggleStallOpen(nextOpen);
    }
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final colors = theme.colorScheme;
    final textTheme = theme.textTheme;
    final data = dashboardState.dashboard;
    final stall = data?.stall;
    final hasPublishedStall = stall != null && stall.isListed;

    return SafeArea(
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          if (!hasPublishedStall)
            Padding(
              padding: const EdgeInsets.fromLTRB(
                KcSpacing.pageHorizontal,
                KcSpacing.sm,
                KcSpacing.xs,
                KcSpacing.xs,
              ),
              child: Row(
                children: [
                  Expanded(
                    child: Text(
                      'Beranda',
                      style: textTheme.headlineLarge?.copyWith(
                        color: colors.onSurface,
                      ),
                    ),
                  ),
                  _AccountActionButton(onPressed: onOpenAccount),
                ],
              ),
            ),
          Expanded(
            child: _buildBody(
              context: context,
              data: data,
              colors: colors,
              textTheme: textTheme,
            ),
          ),
        ],
      ),
    );
  }

  Widget _buildBody({
    required BuildContext context,
    required OwnerDashboardDto? data,
    required ColorScheme colors,
    required TextTheme textTheme,
  }) {
    if (dashboardState.isLoading && data == null) {
      return const KcLoadingState(message: 'Memuat beranda kantin...');
    }

    if (dashboardState.errorMessage != null && data == null) {
      return _withRefreshContent(
        KcEmptyState(
          icon: Icons.cloud_off_outlined,
          title: 'Gagal memuat beranda',
          description: dashboardState.errorMessage,
          actionLabel: onRetry != null ? 'Coba Lagi' : null,
          onAction: onRetry == null ? null : () => unawaited(onRetry!()),
        ),
      );
    }

    final stall = data?.stall;
    final inlineError = dashboardState.errorMessage?.trim();

    // 1. Owner baru (belum punya kantin).
    if (stall == null) {
      return _withRefreshContent(
        KcEmptyState(
          icon: Icons.storefront_outlined,
          title: 'Siapkan kantinmu',
          description:
              'Lengkapi profil kantin dan tambahkan minimal 1 menu Tersedia sebelum menerbitkan kantin.',
          actionLabel: 'Mulai Buat Kantin',
          onAction: onOpenStallSetup,
        ),
      );
    }

    // 2. Kantin masih draft (belum diterbitkan) — datar di permukaan halaman.
    if (!stall.isListed) {
      return _withRefreshScroll(
        SingleChildScrollView(
          physics: const AlwaysScrollableScrollPhysics(),
          padding: const EdgeInsets.fromLTRB(
            KcSpacing.pageHorizontal,
            KcSpacing.xs,
            KcSpacing.pageHorizontal,
            KcSpacing.lg,
          ),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              if (inlineError != null && inlineError.isNotEmpty) ...[
                OwnerInlineErrorBanner(message: inlineError),
                const SizedBox(height: KcSpacing.md),
              ],
              const Align(
                alignment: Alignment.centerLeft,
                child: KcStatusText(
                  label: 'Belum Diterbitkan',
                  tone: KcStatusTone.warning,
                ),
              ),
              const SizedBox(height: KcSpacing.sm),
              Text(stall.name, style: textTheme.headlineLarge),
              const SizedBox(height: 4),
              _StallLocationText(campus: stall.campus, block: stall.block),
              const SizedBox(height: KcSpacing.md),
              const OwnerHairlineDivider(),
              const SizedBox(height: KcSpacing.md),
              Text(
                'Lengkapi profil dan minimal 1 menu Tersedia untuk menampilkan kantin di katalog Customer.',
                style: textTheme.bodyMedium?.copyWith(
                  color: colors.onSurfaceVariant,
                ),
              ),
              const SizedBox(height: KcSpacing.md),
              KcPrimaryButton(
                label: 'Lanjutkan Pengaturan',
                onPressed: onOpenStallSetup,
              ),
            ],
          ),
        ),
      );
    }

    // 3. Kantin sudah diterbitkan — ruang kerja operasional tanpa kotak kartu.
    final counts = data!.activeCounts;
    final attention = data.attentionOrders;
    final statusColors = KcStatusColors.of(context);
    final statusMetadata = Wrap(
      spacing: 8,
      runSpacing: 4,
      crossAxisAlignment: WrapCrossAlignment.center,
      children: [
        OwnerStatusDotText(
          label: stall.isOpen ? 'Buka' : 'Tutup',
          tone: stall.isOpen ? KcStatusTone.success : KcStatusTone.neutral,
          textStyle: textTheme.labelLarge,
        ),
        ExcludeSemantics(
          child: Text(
            '·',
            style: textTheme.bodySmall?.copyWith(
              color: colors.onSurfaceVariant,
            ),
          ),
        ),
        Text(
          'Diterbitkan',
          style: textTheme.bodySmall?.copyWith(color: colors.onSurfaceVariant),
        ),
      ],
    );

    return _withRefreshScroll(
      SingleChildScrollView(
        physics: const AlwaysScrollableScrollPhysics(),
        padding: const EdgeInsets.only(bottom: KcSpacing.lg),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            // Masthead kantin langsung di permukaan halaman (tanpa judul ganda
            // "Beranda" dan tanpa kartu pembungkus).
            Padding(
              padding: const EdgeInsets.fromLTRB(
                KcSpacing.pageHorizontal,
                KcSpacing.sm,
                KcSpacing.xs,
                KcSpacing.xs,
              ),
              child: Row(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Expanded(
                    child: Padding(
                      padding: const EdgeInsets.only(top: 4),
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Text(
                            stall.name,
                            maxLines: 2,
                            overflow: TextOverflow.ellipsis,
                            style: textTheme.titleLarge?.copyWith(
                              color: colors.onSurface,
                            ),
                          ),
                          const SizedBox(height: 2),
                          _StallLocationText(
                            campus: stall.campus,
                            block: stall.block,
                          ),
                        ],
                      ),
                    ),
                  ),
                  _AccountActionButton(onPressed: onOpenAccount),
                ],
              ),
            ),

            if (inlineError != null && inlineError.isNotEmpty)
              Padding(
                padding: const EdgeInsets.fromLTRB(
                  KcSpacing.pageHorizontal,
                  KcSpacing.xs,
                  KcSpacing.pageHorizontal,
                  KcSpacing.xs,
                ),
                child: OwnerInlineErrorBanner(message: inlineError),
              ),

            // Status & kontrol Buka/Tutup:
            // - Saat Buka: baris kompak sejajar agar tidak mendominasi layar.
            // - Saat Tutup: strip lembut agar aksi "Buka Kantin" langsung jelas.
            if (stall.isOpen)
              Padding(
                padding: const EdgeInsets.fromLTRB(
                  KcSpacing.pageHorizontal,
                  4,
                  KcSpacing.pageHorizontal,
                  KcSpacing.sm,
                ),
                child: OwnerAdaptiveHeaderPair(
                  wrapBelowWidth: 250,
                  wrapAboveTextScale: 1.45,
                  crossAxisAlignment: CrossAxisAlignment.center,
                  leading: statusMetadata,
                  trailing: OwnerStallToggleButton(
                    isOpen: true,
                    compact: true,
                    isLoading: dashboardState.isMutating,
                    onPressed: () => _confirmToggleOpen(context, stall),
                  ),
                ),
              )
            else
              Container(
                color: colors.surfaceContainerLow,
                padding: const EdgeInsets.fromLTRB(
                  KcSpacing.pageHorizontal,
                  KcSpacing.sm,
                  KcSpacing.pageHorizontal,
                  KcSpacing.sm,
                ),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  children: [
                    statusMetadata,
                    const SizedBox(height: KcSpacing.sm),
                    OwnerStallToggleButton(
                      isOpen: false,
                      isLoading: dashboardState.isMutating,
                      onPressed: () => _confirmToggleOpen(context, stall),
                    ),
                  ],
                ),
              ),

            const OwnerHairlineDivider(),

            // Deret angka aktif datar langsung di permukaan halaman.
            _ActiveOrderCountsStrip(
              menungguCount: counts.menungguKonfirmasi,
              diprosesCount: counts.diproses,
              siapCount: counts.siapDiambil,
              menungguColor: statusColors.warning,
              diprosesColor: statusColors.info,
              siapColor: statusColors.success,
              onSelectStatus: onOpenOrdersWithFilter,
            ),

            const OwnerHairlineDivider(),

            // Fokus operasional utama: Perlu Ditangani.
            Padding(
              padding: const EdgeInsets.fromLTRB(
                KcSpacing.pageHorizontal,
                KcSpacing.sm,
                KcSpacing.xs,
                4,
              ),
              child: OwnerSectionHeader(
                title: 'Perlu Ditangani',
                trailing: TextButton(
                  onPressed: () => onOpenOrdersWithFilter(null),
                  style: TextButton.styleFrom(
                    minimumSize: const Size(
                      KcSizes.minimumTouchTarget,
                      KcSizes.minimumTouchTarget,
                    ),
                    padding: const EdgeInsets.symmetric(
                      horizontal: KcSpacing.sm,
                    ),
                  ),
                  child: const Text('Lihat Semua'),
                ),
              ),
            ),

            if (attention.isEmpty)
              Padding(
                padding: const EdgeInsets.symmetric(
                  horizontal: KcSpacing.pageHorizontal,
                  vertical: KcSpacing.lg,
                ),
                child: Text(
                  'Belum ada pesanan aktif yang perlu ditangani.',
                  style: textTheme.bodyMedium?.copyWith(
                    color: colors.onSurfaceVariant,
                  ),
                ),
              )
            else
              Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  for (var i = 0; i < attention.length; i++) ...[
                    if (i > 0)
                      const OwnerHairlineDivider(
                        indent: KcSpacing.pageHorizontal,
                      ),
                    OwnerOrderSummaryRow(
                      order: attention[i],
                      onTap: () => onOpenOrderDetail(attention[i]),
                    ),
                  ],
                ],
              ),
          ],
        ),
      ),
    );
  }
}

class _AccountActionButton extends StatelessWidget {
  const _AccountActionButton({required this.onPressed});

  final VoidCallback onPressed;

  @override
  Widget build(BuildContext context) {
    return IconButton(
      onPressed: onPressed,
      tooltip: 'Akun Owner',
      constraints: const BoxConstraints(
        minWidth: KcSizes.minimumTouchTarget,
        minHeight: KcSizes.minimumTouchTarget,
      ),
      icon: const Icon(
        Icons.person_outline_rounded,
        semanticLabel: 'Akun Owner',
      ),
    );
  }
}

class _StallLocationText extends StatelessWidget {
  const _StallLocationText({required this.campus, required this.block});

  final String campus;
  final String block;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final location = [
      campus,
      block,
    ].where((part) => part.trim().isNotEmpty).join(' · ');
    if (location.isEmpty) return const SizedBox.shrink();

    return Text(
      location,
      maxLines: 2,
      overflow: TextOverflow.ellipsis,
      style: theme.textTheme.bodySmall?.copyWith(
        color: theme.colorScheme.onSurfaceVariant,
      ),
    );
  }
}

class _ActiveOrderCountsStrip extends StatelessWidget {
  const _ActiveOrderCountsStrip({
    required this.menungguCount,
    required this.diprosesCount,
    required this.siapCount,
    required this.menungguColor,
    required this.diprosesColor,
    required this.siapColor,
    required this.onSelectStatus,
  });

  final int menungguCount;
  final int diprosesCount;
  final int siapCount;
  final Color menungguColor;
  final Color diprosesColor;
  final Color siapColor;
  final ValueChanged<KcOrderStatus?> onSelectStatus;

  @override
  Widget build(BuildContext context) {
    final colors = Theme.of(context).colorScheme;
    final textScale = MediaQuery.textScalerOf(context).scale(14) / 14;

    return LayoutBuilder(
      builder: (context, constraints) {
        final useVerticalRows = (constraints.maxWidth / 3) < (96 * textScale);

        if (useVerticalRows) {
          return Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              _CountHorizontalRow(
                label: 'Menunggu',
                count: menungguCount,
                countColor: menungguColor,
                onTap: () => onSelectStatus(KcOrderStatus.menungguKonfirmasi),
              ),
              const OwnerHairlineDivider(indent: KcSpacing.pageHorizontal),
              _CountHorizontalRow(
                label: 'Diproses',
                count: diprosesCount,
                countColor: diprosesColor,
                onTap: () => onSelectStatus(KcOrderStatus.diproses),
              ),
              const OwnerHairlineDivider(indent: KcSpacing.pageHorizontal),
              _CountHorizontalRow(
                label: 'Siap Diambil',
                count: siapCount,
                countColor: siapColor,
                onTap: () => onSelectStatus(KcOrderStatus.siapDiambil),
              ),
            ],
          );
        }

        return Row(
          children: [
            Expanded(
              child: _CountCell(
                label: 'Menunggu',
                count: menungguCount,
                countColor: menungguColor,
                onTap: () => onSelectStatus(KcOrderStatus.menungguKonfirmasi),
              ),
            ),
            SizedBox(
              height: 28,
              child: VerticalDivider(
                width: 1,
                thickness: 1,
                color: colors.outlineVariant.withValues(alpha: 0.72),
              ),
            ),
            Expanded(
              child: _CountCell(
                label: 'Diproses',
                count: diprosesCount,
                countColor: diprosesColor,
                onTap: () => onSelectStatus(KcOrderStatus.diproses),
              ),
            ),
            SizedBox(
              height: 28,
              child: VerticalDivider(
                width: 1,
                thickness: 1,
                color: colors.outlineVariant.withValues(alpha: 0.72),
              ),
            ),
            Expanded(
              child: _CountCell(
                label: 'Siap Diambil',
                count: siapCount,
                countColor: siapColor,
                onTap: () => onSelectStatus(KcOrderStatus.siapDiambil),
              ),
            ),
          ],
        );
      },
    );
  }
}

class _CountCell extends StatelessWidget {
  const _CountCell({
    required this.label,
    required this.count,
    required this.countColor,
    required this.onTap,
  });

  final String label;
  final int count;
  final Color countColor;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final colors = theme.colorScheme;
    final textTheme = theme.textTheme;

    return Semantics(
      button: true,
      label: '$label: $count pesanan',
      child: InkWell(
        onTap: onTap,
        child: ConstrainedBox(
          constraints: const BoxConstraints(
            minHeight: KcSizes.minimumTouchTarget,
          ),
          child: Padding(
            padding: const EdgeInsets.symmetric(
              vertical: 10,
              horizontal: KcSpacing.xs,
            ),
            child: Column(
              mainAxisSize: MainAxisSize.min,
              children: [
                Text(
                  '$count',
                  style: textTheme.headlineLarge?.copyWith(
                    color: countColor,
                    fontFeatures: const [FontFeature.tabularFigures()],
                  ),
                ),
                const SizedBox(height: 1),
                Text(
                  label,
                  textAlign: TextAlign.center,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: textTheme.bodySmall?.copyWith(
                    color: colors.onSurfaceVariant,
                  ),
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }
}

class _CountHorizontalRow extends StatelessWidget {
  const _CountHorizontalRow({
    required this.label,
    required this.count,
    required this.countColor,
    required this.onTap,
  });

  final String label;
  final int count;
  final Color countColor;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final colors = theme.colorScheme;
    final textTheme = theme.textTheme;

    return Semantics(
      button: true,
      label: '$label: $count pesanan',
      child: InkWell(
        onTap: onTap,
        child: ConstrainedBox(
          constraints: const BoxConstraints(
            minHeight: KcSizes.minimumTouchTarget,
          ),
          child: Padding(
            padding: const EdgeInsets.symmetric(
              horizontal: KcSpacing.pageHorizontal,
              vertical: 10,
            ),
            child: Row(
              children: [
                Expanded(
                  child: Text(
                    label,
                    style: textTheme.bodyMedium?.copyWith(
                      color: colors.onSurface,
                    ),
                  ),
                ),
                const SizedBox(width: KcSpacing.xs),
                Text(
                  '$count',
                  style: textTheme.titleLarge?.copyWith(
                    color: countColor,
                    fontFeatures: const [FontFeature.tabularFigures()],
                  ),
                ),
                const SizedBox(width: 4),
                ExcludeSemantics(
                  child: Icon(
                    Icons.chevron_right_rounded,
                    size: 18,
                    color: colors.onSurfaceVariant,
                  ),
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }
}
