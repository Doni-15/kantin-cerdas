import 'package:flutter/material.dart';

import 'package:kantin_cerdas/features/owner/application/owner_state.dart';
import 'package:kantin_cerdas/shared/utils/kc_formatters.dart';
import 'package:kantin_cerdas/shared/utils/kc_status_tone.dart';
import 'package:kantin_cerdas/shared/widgets/kc_primary_button.dart';
import 'package:kantin_cerdas/theme/kc_theme_exports.dart';

/// Hairline divider datar untuk memisahkan baris dan bagian konten langsung di
/// permukaan halaman tanpa pembungkus kartu dekoratif.
class OwnerHairlineDivider extends StatelessWidget {
  const OwnerHairlineDivider({
    super.key,
    this.indent = 0,
    this.endIndent = 0,
    this.thickness = 1,
  });

  final double indent;
  final double endIndent;
  final double thickness;

  @override
  Widget build(BuildContext context) {
    final color = Theme.of(
      context,
    ).colorScheme.outlineVariant.withValues(alpha: 0.72);
    return Divider(
      height: thickness,
      thickness: thickness,
      indent: indent,
      endIndent: endIndent,
      color: color,
    );
  }
}

/// Indikator status operasional ringkas: titik semantik + label teks eksplisit
/// tanpa kotak pill dekoratif. Warna foreground `KcStatusColors` memenuhi
/// WCAG AA langsung di atas `colorScheme.surface` pada Light maupun Dark mode.
class OwnerStatusDotText extends StatelessWidget {
  const OwnerStatusDotText({
    super.key,
    required this.label,
    required this.tone,
    this.textStyle,
  });

  final String label;
  final KcStatusTone tone;
  final TextStyle? textStyle;

  Color _foregroundFor(ColorScheme colors, KcStatusColors status) =>
      switch (tone) {
        KcStatusTone.neutral => colors.onSurfaceVariant,
        KcStatusTone.waiting => status.waiting,
        KcStatusTone.processing => status.processing,
        KcStatusTone.ready => status.ready,
        KcStatusTone.completed => status.completed,
        KcStatusTone.success => status.success,
        KcStatusTone.warning => status.warning,
        KcStatusTone.info => status.info,
        KcStatusTone.error => colors.error,
      };

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final colors = theme.colorScheme;
    final statusColors = KcStatusColors.of(context);
    final foreground = _foregroundFor(colors, statusColors);
    final resolvedStyle = (textStyle ?? theme.textTheme.labelMedium)?.copyWith(
      color: foreground,
      fontWeight: FontWeight.w600,
    );

    return Semantics(
      label: 'Status: $label',
      child: Row(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.center,
        children: [
          ExcludeSemantics(
            child: Container(
              width: 7,
              height: 7,
              decoration: BoxDecoration(
                color: foreground,
                shape: BoxShape.circle,
              ),
            ),
          ),
          const SizedBox(width: 6),
          Flexible(child: Text(label, style: resolvedStyle)),
        ],
      ),
    );
  }
}

/// Header bagian konten yang adaptif agar judul dan aksi kanan tidak
/// menyebabkan `RenderFlex` overflow pada viewport sempit atau skala teks besar.
class OwnerSectionHeader extends StatelessWidget {
  const OwnerSectionHeader({
    super.key,
    required this.title,
    this.subtitle,
    this.trailing,
  });

  final String title;
  final String? subtitle;
  final Widget? trailing;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final colors = theme.colorScheme;
    final textTheme = theme.textTheme;

    if (trailing == null) {
      return Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        mainAxisSize: MainAxisSize.min,
        children: [
          Text(
            title,
            style: textTheme.titleMedium?.copyWith(color: colors.onSurface),
          ),
          if (subtitle != null && subtitle!.trim().isNotEmpty) ...[
            const SizedBox(height: 2),
            Text(
              subtitle!.trim(),
              style: textTheme.bodySmall?.copyWith(
                color: colors.onSurfaceVariant,
              ),
            ),
          ],
        ],
      );
    }

    return OwnerAdaptiveHeaderPair(
      wrapBelowWidth: 250,
      wrapAboveTextScale: 1.65,
      runSpacing: 2,
      crossAxisAlignment: CrossAxisAlignment.center,
      leading: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        mainAxisSize: MainAxisSize.min,
        children: [
          Text(
            title,
            style: textTheme.titleMedium?.copyWith(color: colors.onSurface),
          ),
          if (subtitle != null && subtitle!.trim().isNotEmpty) ...[
            const SizedBox(height: 2),
            Text(
              subtitle!.trim(),
              style: textTheme.bodySmall?.copyWith(
                color: colors.onSurfaceVariant,
              ),
            ),
          ],
        ],
      ),
      trailing: trailing!,
    );
  }
}

/// Pasangan judul/identitas dan nilai/aksi kanan yang duduk sejajar saat ruang
/// cukup, dan turun rapi ke baris berikutnya pada layar sempit / skala teks besar.
class OwnerAdaptiveHeaderPair extends StatelessWidget {
  const OwnerAdaptiveHeaderPair({
    super.key,
    required this.leading,
    required this.trailing,
    this.spacing = KcSpacing.xs,
    this.runSpacing = KcSpacing.xs,
    this.wrapBelowWidth = 240,
    this.wrapAboveTextScale = 1.35,
    this.crossAxisAlignment = CrossAxisAlignment.start,
  });

  final Widget leading;
  final Widget trailing;
  final double spacing;
  final double runSpacing;
  final double wrapBelowWidth;
  final double wrapAboveTextScale;
  final CrossAxisAlignment crossAxisAlignment;

  @override
  Widget build(BuildContext context) {
    final textScale = MediaQuery.textScalerOf(context).scale(14) / 14;

    return LayoutBuilder(
      builder: (context, constraints) {
        final shouldStack =
            constraints.maxWidth < wrapBelowWidth ||
            textScale > wrapAboveTextScale;

        if (shouldStack) {
          return Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            mainAxisSize: MainAxisSize.min,
            children: [
              leading,
              SizedBox(height: runSpacing),
              trailing,
            ],
          );
        }

        return Row(
          crossAxisAlignment: crossAxisAlignment,
          children: [
            Expanded(child: leading),
            SizedBox(width: spacing),
            Flexible(flex: 0, child: trailing),
          ],
        );
      },
    );
  }
}

/// Callout error inline datar beraksen kiri untuk feedback kegagalan saat data
/// cache masih tersedia (tidak menghapus data valid maupun memakai kartu berat).
class OwnerInlineErrorBanner extends StatelessWidget {
  const OwnerInlineErrorBanner({super.key, required this.message});

  final String message;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final colors = theme.colorScheme;
    final textTheme = theme.textTheme;
    final trimmed = message.trim();
    if (trimmed.isEmpty) return const SizedBox.shrink();

    return Semantics(
      liveRegion: true,
      child: ClipRRect(
        borderRadius: BorderRadius.circular(KcRadius.small),
        child: DecoratedBox(
          decoration: BoxDecoration(
            color: colors.errorContainer,
            border: Border(left: BorderSide(color: colors.error, width: 3)),
          ),
          child: Padding(
            padding: const EdgeInsets.symmetric(
              horizontal: KcSpacing.sm,
              vertical: 10,
            ),
            child: Row(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Padding(
                  padding: const EdgeInsets.only(top: 1),
                  child: ExcludeSemantics(
                    child: Icon(
                      Icons.error_outline_rounded,
                      size: 18,
                      color: colors.onErrorContainer,
                    ),
                  ),
                ),
                const SizedBox(width: KcSpacing.xs),
                Expanded(
                  child: Text(
                    trimmed,
                    style: textTheme.bodySmall?.copyWith(
                      color: colors.onErrorContainer,
                    ),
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

/// Helper text multi-baris lokal di bawah `KcFormField` (UI-005 Opsi A) agar
/// teks keterangan tidak terpotong 1 baris tanpa mengubah global `KcFormField`
/// maupun `KcTheme`.
class OwnerScopedHelperText extends StatelessWidget {
  const OwnerScopedHelperText({super.key, required this.text});

  final String text;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    return Padding(
      padding: const EdgeInsets.fromLTRB(2, 6, 2, 0),
      child: Text(
        text,
        style: theme.textTheme.bodySmall?.copyWith(
          color: theme.colorScheme.onSurfaceVariant,
        ),
      ),
    );
  }
}

/// Tombol primer lokal Owner yang mengizinkan label membungkus 2 baris secara
/// adaptif pada layar sempit / skala teks besar (mengatasi pemotongan label
/// panjang seperti `Selesaikan (Tunai Diterima)` di 320dp@1.5x tanpa
/// memodifikasi global `KcPrimaryButton`).
class OwnerAdaptivePrimaryButton extends StatelessWidget {
  const OwnerAdaptivePrimaryButton({
    super.key,
    required this.label,
    required this.onPressed,
    this.isLoading = false,
    this.loadingLabel = 'Memproses...',
  });

  final String label;
  final VoidCallback? onPressed;
  final bool isLoading;
  final String loadingLabel;

  @override
  Widget build(BuildContext context) {
    final colors = Theme.of(context).colorScheme;
    final effectiveOnPressed = isLoading ? null : onPressed;

    final Widget child = isLoading
        ? Semantics(
            liveRegion: true,
            label: loadingLabel,
            child: Row(
              mainAxisSize: MainAxisSize.min,
              mainAxisAlignment: MainAxisAlignment.center,
              children: [
                SizedBox(
                  width: KcSpacing.md,
                  height: KcSpacing.md,
                  child: CircularProgressIndicator(
                    strokeWidth: 2,
                    color: colors.onPrimary,
                  ),
                ),
                const SizedBox(width: KcSpacing.xs),
                Flexible(
                  child: Text(
                    loadingLabel,
                    maxLines: 2,
                    textAlign: TextAlign.center,
                  ),
                ),
              ],
            ),
          )
        : Text(label, maxLines: 2, textAlign: TextAlign.center);

    return SizedBox(
      width: double.infinity,
      child: ConstrainedBox(
        constraints: const BoxConstraints(
          minHeight: KcSizes.minimumTouchTarget,
        ),
        child: FilledButton(
          onPressed: effectiveOnPressed,
          style: FilledButton.styleFrom(
            padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 12),
          ),
          child: child,
        ),
      ),
    );
  }
}

/// Tombol Buka/Tutup kantin sesuai keputusan UI-002:
/// - Kantin `Buka` -> `Tutup Kantin` memakai `OutlinedButton` netral
///   (`onSurface` + border `outline`). Mendukung mode `compact` agar sejajar
///   baris status tanpa mendominasi lebar penuh pada Beranda.
/// - Kantin `Tutup` -> `Buka Kantin` mempertahankan `KcPrimaryButton` terisi.
class OwnerStallToggleButton extends StatelessWidget {
  const OwnerStallToggleButton({
    super.key,
    required this.isOpen,
    required this.isLoading,
    required this.onPressed,
    this.compact = false,
    this.loadingLabel = 'Memproses...',
  });

  final bool isOpen;
  final bool isLoading;
  final VoidCallback? onPressed;
  final bool compact;
  final String loadingLabel;

  @override
  Widget build(BuildContext context) {
    if (!isOpen) {
      return KcPrimaryButton(
        label: 'Buka Kantin',
        loadingLabel: loadingLabel,
        isLoading: isLoading,
        onPressed: onPressed,
      );
    }

    final theme = Theme.of(context);
    final colors = theme.colorScheme;
    final effectiveOnPressed = isLoading ? null : onPressed;

    final Widget child = isLoading
        ? Semantics(
            liveRegion: true,
            label: loadingLabel,
            child: Row(
              mainAxisSize: MainAxisSize.min,
              mainAxisAlignment: MainAxisAlignment.center,
              children: [
                SizedBox(
                  width: KcSpacing.md,
                  height: KcSpacing.md,
                  child: CircularProgressIndicator(
                    strokeWidth: 2,
                    color: colors.onSurfaceVariant,
                  ),
                ),
                const SizedBox(width: KcSpacing.xs),
                Flexible(
                  child: Text(
                    loadingLabel,
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                  ),
                ),
              ],
            ),
          )
        : const Text('Tutup Kantin');

    final button = ConstrainedBox(
      constraints: const BoxConstraints(minHeight: KcSizes.minimumTouchTarget),
      child: OutlinedButton(
        onPressed: effectiveOnPressed,
        style: OutlinedButton.styleFrom(
          foregroundColor: colors.onSurface,
          padding: EdgeInsets.symmetric(
            horizontal: compact ? 14 : 16,
            vertical: compact ? 10 : 12,
          ),
          side: BorderSide(
            color: effectiveOnPressed == null
                ? colors.outlineVariant
                : colors.outline,
          ),
        ),
        child: child,
      ),
    );

    if (compact) return button;
    return SizedBox(width: double.infinity, child: button);
  }
}

/// Baris pesanan operasional datar langsung di permukaan halaman (tanpa kartu
/// luar) untuk `OwnerHomePage` dan `OwnerOrdersPage`:
/// 1. Nama pelanggan (kiri) + total harga tabular (kanan)
/// 2. Nomor pesanan (+ timestamp opsional) + `OwnerStatusDotText`
/// 3. Ringkasan item penuh (hingga 2 baris)
class OwnerOrderSummaryRow extends StatelessWidget {
  const OwnerOrderSummaryRow({
    super.key,
    required this.order,
    required this.onTap,
    this.showTimestamp = false,
    this.showItemCountFallback = false,
  });

  final OwnerOrderSummaryDto order;
  final VoidCallback onTap;
  final bool showTimestamp;
  final bool showItemCountFallback;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final colors = theme.colorScheme;
    final textTheme = theme.textTheme;
    final summaryText = order.itemSummary.isNotEmpty
        ? order.itemSummary
        : (showItemCountFallback ? '${order.itemCount} item' : '');
    final totalText = KcFormatters.idr(order.totalAmount);

    return InkWell(
      onTap: onTap,
      child: ConstrainedBox(
        constraints: const BoxConstraints(
          minHeight: KcSizes.minimumTouchTarget,
        ),
        child: Padding(
          padding: const EdgeInsets.symmetric(
            horizontal: KcSpacing.pageHorizontal,
            vertical: 12,
          ),
          child: Row(
            crossAxisAlignment: CrossAxisAlignment.center,
            children: [
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    // 1. Nama pelanggan + Total harga rata kanan (adaptif saat skala besar)
                    OwnerAdaptiveHeaderPair(
                      wrapBelowWidth: 230,
                      wrapAboveTextScale: 1.45,
                      runSpacing: 2,
                      leading: Text(
                        order.customerName,
                        maxLines: 2,
                        overflow: TextOverflow.ellipsis,
                        style: textTheme.titleSmall?.copyWith(
                          color: colors.onSurface,
                          fontWeight: FontWeight.w600,
                        ),
                      ),
                      trailing: Text(
                        totalText,
                        style: textTheme.titleSmall?.copyWith(
                          color: colors.onSurface,
                          fontWeight: FontWeight.w600,
                          fontFeatures: const [FontFeature.tabularFigures()],
                        ),
                      ),
                    ),
                    const SizedBox(height: 3),
                    // 2. Status titik + teks rata kiri konsisten · nomor pesanan (+ waktu)
                    Wrap(
                      spacing: 8,
                      runSpacing: 3,
                      crossAxisAlignment: WrapCrossAlignment.center,
                      children: [
                        OwnerStatusDotText(
                          label: order.status.label,
                          tone: order.status.statusTone,
                        ),
                        Text(
                          '#${order.orderNumber}',
                          style: textTheme.bodySmall?.copyWith(
                            color: colors.onSurfaceVariant,
                            fontFeatures: const [FontFeature.tabularFigures()],
                          ),
                        ),
                        if (showTimestamp)
                          Text(
                            KcFormatters.wibDateTime(order.createdAt),
                            style: textTheme.bodySmall?.copyWith(
                              color: colors.onSurfaceVariant,
                            ),
                          ),
                      ],
                    ),
                    // 3. Ringkasan item operasional
                    if (summaryText.isNotEmpty) ...[
                      const SizedBox(height: 5),
                      Text(
                        summaryText,
                        maxLines: 2,
                        overflow: TextOverflow.ellipsis,
                        style: textTheme.bodyMedium?.copyWith(
                          color: colors.onSurfaceVariant,
                        ),
                      ),
                    ],
                  ],
                ),
              ),
              const SizedBox(width: KcSpacing.xs),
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
    );
  }
}
