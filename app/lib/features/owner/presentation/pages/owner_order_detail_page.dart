import 'package:flutter/material.dart';

import 'package:kantin_cerdas/features/owner/application/owner_state.dart';
import 'package:kantin_cerdas/features/owner/presentation/widgets/owner_presentation_helpers.dart';
import 'package:kantin_cerdas/shared/utils/kc_formatters.dart';
import 'package:kantin_cerdas/shared/widgets/kc_confirm_sheet.dart';
import 'package:kantin_cerdas/shared/widgets/kc_reason_sheet.dart';
import 'package:kantin_cerdas/shared/widgets/kc_status_text.dart';
import 'package:kantin_cerdas/theme/kc_theme_exports.dart';

/// UI-OWNER-006 — Detail & Transisi Status Pesanan Owner.
///
/// Disusun seperti struk / tiket transaksi digital datar di permukaan halaman
/// (bukan tumpukan 5 kartu dashboard) dengan hierarki: identitas & status,
/// rincian item, total & pembayaran, riwayat timeline vertikal, serta bilah
/// aksi tetap di bawah.
class OwnerOrderDetailPage extends StatelessWidget {
  const OwnerOrderDetailPage({
    super.key,
    required this.detail,
    required this.onAccept,
    required this.onReject,
    required this.onMarkReady,
    required this.onFailFulfillment,
    required this.onComplete,
    required this.onMarkNotPickedUp,
    required this.onFailPickup,
    this.isTransitioning = false,
    this.errorMessage,
  });

  final OwnerOrderDetailDto detail;
  final VoidCallback onAccept;
  final ValueChanged<String> onReject;
  final VoidCallback onMarkReady;
  final ValueChanged<String> onFailFulfillment;
  final VoidCallback onComplete;
  final VoidCallback onMarkNotPickedUp;
  final ValueChanged<String> onFailPickup;
  final bool isTransitioning;
  final String? errorMessage;

  Future<void> _confirmAccept(BuildContext context) async {
    if (isTransitioning) return;
    final confirmed = await KcConfirmSheet.show(
      context,
      title: 'Terima pesanan ini?',
      description:
          'Status pesanan akan berubah menjadi Diproses dan Customer menerima pemberitahuan.',
      confirmLabel: 'Terima Pesanan',
      cancelLabel: 'Batal',
    );
    if (confirmed == true && context.mounted && !isTransitioning) {
      onAccept();
    }
  }

  Future<void> _confirmReject(BuildContext context) async {
    if (isTransitioning) return;
    final reason = await KcReasonSheet.show(
      context,
      title: 'Tolak pesanan?',
      description:
          'Pesanan akan berakhir sebagai Ditolak dengan status pembayaran Belum Lunas.',
      fieldLabel: 'Alasan penolakan',
      hintText: 'Contoh: Bahan menu sedang habis',
      confirmLabel: 'Tolak Pesanan',
    );
    if (reason != null &&
        reason.trim().isNotEmpty &&
        context.mounted &&
        !isTransitioning) {
      onReject(reason.trim());
    }
  }

  Future<void> _confirmMarkReady(BuildContext context) async {
    if (isTransitioning) return;
    final confirmed = await KcConfirmSheet.show(
      context,
      title: 'Tandai pesanan siap diambil?',
      description:
          'Customer akan melihat status Siap Diambil beserta barcode Code 128 untuk pengambilan di kantin.',
      confirmLabel: 'Siap Diambil',
      cancelLabel: 'Batal',
    );
    if (confirmed == true && context.mounted && !isTransitioning) {
      onMarkReady();
    }
  }

  Future<void> _confirmFailFulfillment(BuildContext context) async {
    if (isTransitioning) return;
    final reason = await KcReasonSheet.show(
      context,
      title: 'Tandai gagal dipenuhi?',
      description:
          'Status akan berakhir menjadi Gagal Dipenuhi (terminal) dan pembayaran tetap Belum Lunas.',
      fieldLabel: 'Alasan gagal dipenuhi',
      hintText: 'Contoh: Kompor rusak / bahan tidak mencukupi',
      confirmLabel: 'Tandai Gagal Dipenuhi',
    );
    if (reason != null &&
        reason.trim().isNotEmpty &&
        context.mounted &&
        !isTransitioning) {
      onFailFulfillment(reason.trim());
    }
  }

  Future<void> _confirmComplete(BuildContext context) async {
    if (isTransitioning) return;
    final confirmed = await KcConfirmSheet.show(
      context,
      title: 'Selesaikan pesanan & konfirmasi tunai?',
      description:
          'Pastikan dua hal sudah terjadi: (1) uang tunai sebesar '
          '${KcFormatters.idr(detail.summary.totalAmount)} sudah diterima, dan '
          '(2) seluruh makanan sudah diserahkan ke Customer. Status akan menjadi Selesai & Lunas.',
      confirmLabel: 'Selesaikan & Lunas',
      cancelLabel: 'Batal',
    );
    if (confirmed == true && context.mounted && !isTransitioning) {
      onComplete();
    }
  }

  Future<void> _confirmNotPickedUp(BuildContext context) async {
    if (isTransitioning) return;
    final confirmed = await KcConfirmSheet.show(
      context,
      title: 'Tandai pesanan tidak diambil?',
      description:
          'Gunakan bila Customer tidak datang mengambil pesanan. Status berakhir sebagai Tidak Diambil dan pembayaran tetap Belum Lunas.',
      confirmLabel: 'Tandai Tidak Diambil',
      cancelLabel: 'Batal',
      isDestructive: true,
    );
    if (confirmed == true && context.mounted && !isTransitioning) {
      onMarkNotPickedUp();
    }
  }

  Future<void> _confirmFailPickup(BuildContext context) async {
    if (isTransitioning) return;
    final reason = await KcReasonSheet.show(
      context,
      title: 'Tandai gagal diambil?',
      description:
          'Tuliskan alasan kendala saat pengambilan di tempat (misalnya Customer membatalkan saat ambil atau tidak membawa uang tunai).',
      fieldLabel: 'Alasan gagal diambil',
      hintText: 'Contoh: Customer tidak jadi mengambil saat di lokasi',
      confirmLabel: 'Lanjutkan',
    );
    if (reason == null || reason.trim().isEmpty || !context.mounted) return;

    final confirmed = await KcConfirmSheet.show(
      context,
      title: 'Konfirmasi Gagal Diambil',
      description:
          'Pesanan akan berakhir permanen sebagai Gagal Diambil dengan status pembayaran tetap Belum Lunas.\n\nAlasan: ${reason.trim()}',
      confirmLabel: 'Tandai Gagal Diambil',
      cancelLabel: 'Batal',
      isDestructive: true,
    );
    if (confirmed == true && context.mounted && !isTransitioning) {
      onFailPickup(reason.trim());
    }
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final colors = theme.colorScheme;
    final textTheme = theme.textTheme;
    final statusColors = KcStatusColors.of(context);
    final summary = detail.summary;
    final paymentStatus = summary.effectivePaymentStatus;

    return Scaffold(
      backgroundColor: colors.surface,
      appBar: AppBar(title: const Text('Detail Pesanan')),
      body: SafeArea(
        top: false,
        child: Column(
          children: [
            Expanded(
              child: SingleChildScrollView(
                padding: const EdgeInsets.only(bottom: KcSpacing.lg),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  children: [
                    if (errorMessage != null && errorMessage!.trim().isNotEmpty)
                      Padding(
                        padding: const EdgeInsets.fromLTRB(
                          KcSpacing.pageHorizontal,
                          KcSpacing.xs,
                          KcSpacing.pageHorizontal,
                          KcSpacing.xs,
                        ),
                        child: OwnerInlineErrorBanner(message: errorMessage!),
                      ),

                    // 1. Header tiket transaksi langsung di permukaan halaman.
                    Padding(
                      padding: const EdgeInsets.fromLTRB(
                        KcSpacing.pageHorizontal,
                        KcSpacing.xs,
                        KcSpacing.pageHorizontal,
                        KcSpacing.md,
                      ),
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          OwnerAdaptiveHeaderPair(
                            wrapBelowWidth: 250,
                            wrapAboveTextScale: 1.35,
                            crossAxisAlignment: CrossAxisAlignment.center,
                            leading: Align(
                              alignment: Alignment.centerLeft,
                              child: KcStatusText(
                                label: summary.status.label,
                                tone: summary.status.statusTone,
                              ),
                            ),
                            trailing: Text(
                              KcFormatters.wibDateTime(summary.createdAt),
                              style: textTheme.bodySmall?.copyWith(
                                color: colors.onSurfaceVariant,
                                fontFeatures: const [
                                  FontFeature.tabularFigures(),
                                ],
                              ),
                            ),
                          ),
                          const SizedBox(height: KcSpacing.xs),
                          Text(
                            '#${summary.orderNumber}',
                            style: textTheme.headlineLarge?.copyWith(
                              color: colors.onSurface,
                              fontFeatures: const [
                                FontFeature.tabularFigures(),
                              ],
                            ),
                          ),
                          const SizedBox(height: 2),
                          Text(
                            summary.customerName,
                            style: textTheme.titleMedium?.copyWith(
                              color: colors.onSurface,
                            ),
                          ),
                          if (summary.prepEstimateMinutes != null &&
                              summary.prepEstimateMinutes! > 0) ...[
                            const SizedBox(height: 2),
                            Text(
                              'Estimasi persiapan: ±${summary.prepEstimateMinutes} menit',
                              style: textTheme.bodySmall?.copyWith(
                                color: colors.onSurfaceVariant,
                              ),
                            ),
                          ],
                        ],
                      ),
                    ),

                    // Petunjuk pencocokan barcode hanya saat Siap Diambil.
                    if (summary.status == KcOrderStatus.siapDiambil)
                      Padding(
                        padding: const EdgeInsets.fromLTRB(
                          KcSpacing.pageHorizontal,
                          0,
                          KcSpacing.pageHorizontal,
                          KcSpacing.md,
                        ),
                        child: ClipRRect(
                          borderRadius: BorderRadius.circular(KcRadius.small),
                          child: DecoratedBox(
                            decoration: BoxDecoration(
                              color: colors.surfaceContainerLow,
                              border: Border(
                                left: BorderSide(
                                  color: colors.primary,
                                  width: 3,
                                ),
                              ),
                            ),
                            child: Padding(
                              padding: const EdgeInsets.symmetric(
                                horizontal: KcSpacing.sm,
                                vertical: 10,
                              ),
                              child: Row(
                                crossAxisAlignment: CrossAxisAlignment.start,
                                children: [
                                  ExcludeSemantics(
                                    child: Icon(
                                      Icons.qr_code_scanner_rounded,
                                      size: 18,
                                      color: colors.primary,
                                    ),
                                  ),
                                  const SizedBox(width: KcSpacing.xs),
                                  Expanded(
                                    child: Text(
                                      'Cocokkan #${summary.orderNumber} atau pindai barcode Code 128 sebelum menyerahkan pesanan.',
                                      style: textTheme.bodySmall?.copyWith(
                                        color: colors.onSurface,
                                      ),
                                    ),
                                  ),
                                ],
                              ),
                            ),
                          ),
                        ),
                      ),

                    // Alasan status terminal bila ada.
                    if (summary.statusReason != null &&
                        summary.statusReason!.trim().isNotEmpty)
                      Padding(
                        padding: const EdgeInsets.fromLTRB(
                          KcSpacing.pageHorizontal,
                          0,
                          KcSpacing.pageHorizontal,
                          KcSpacing.md,
                        ),
                        child: ClipRRect(
                          borderRadius: BorderRadius.circular(KcRadius.small),
                          child: DecoratedBox(
                            decoration: BoxDecoration(
                              color: colors.errorContainer,
                              border: Border(
                                left: BorderSide(color: colors.error, width: 3),
                              ),
                            ),
                            child: Padding(
                              padding: const EdgeInsets.symmetric(
                                horizontal: KcSpacing.sm,
                                vertical: 10,
                              ),
                              child: Column(
                                crossAxisAlignment: CrossAxisAlignment.start,
                                children: [
                                  Text(
                                    'Alasan Status',
                                    style: textTheme.labelMedium?.copyWith(
                                      color: colors.onErrorContainer,
                                      fontWeight: FontWeight.w600,
                                    ),
                                  ),
                                  const SizedBox(height: 2),
                                  Text(
                                    summary.statusReason!.trim(),
                                    style: textTheme.bodyMedium?.copyWith(
                                      color: colors.onErrorContainer,
                                    ),
                                  ),
                                ],
                              ),
                            ),
                          ),
                        ),
                      ),

                    const OwnerHairlineDivider(),

                    // 2. Rincian item pesanan (gaya struk datar).
                    Padding(
                      padding: const EdgeInsets.fromLTRB(
                        KcSpacing.pageHorizontal,
                        KcSpacing.md,
                        KcSpacing.pageHorizontal,
                        KcSpacing.xs,
                      ),
                      child: Text(
                        'Daftar Item',
                        style: textTheme.labelLarge?.copyWith(
                          color: colors.onSurfaceVariant,
                        ),
                      ),
                    ),
                    for (var i = 0; i < detail.items.length; i++) ...[
                      if (i > 0)
                        const OwnerHairlineDivider(
                          indent: KcSpacing.pageHorizontal,
                        ),
                      _ReceiptItemRow(item: detail.items[i]),
                    ],
                    if (summary.generalNote != null &&
                        summary.generalNote!.trim().isNotEmpty) ...[
                      const OwnerHairlineDivider(
                        indent: KcSpacing.pageHorizontal,
                      ),
                      Padding(
                        padding: const EdgeInsets.symmetric(
                          horizontal: KcSpacing.pageHorizontal,
                          vertical: 10,
                        ),
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            Text(
                              'Catatan Umum',
                              style: textTheme.labelMedium?.copyWith(
                                color: colors.onSurfaceVariant,
                              ),
                            ),
                            const SizedBox(height: 2),
                            Text(
                              summary.generalNote!.trim(),
                              style: textTheme.bodyMedium?.copyWith(
                                color: colors.onSurface,
                              ),
                            ),
                          ],
                        ),
                      ),
                    ],

                    const OwnerHairlineDivider(thickness: 1.5),

                    // 3. Total & Pembayaran tunai (gaya struk langsung di permukaan).
                    Padding(
                      padding: const EdgeInsets.fromLTRB(
                        KcSpacing.pageHorizontal,
                        KcSpacing.md,
                        KcSpacing.pageHorizontal,
                        KcSpacing.md,
                      ),
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.stretch,
                        children: [
                          OwnerAdaptiveHeaderPair(
                            wrapBelowWidth: 220,
                            wrapAboveTextScale: 1.45,
                            crossAxisAlignment: CrossAxisAlignment.center,
                            leading: Text(
                              'Total Pembayaran',
                              style: textTheme.titleMedium?.copyWith(
                                color: colors.onSurface,
                              ),
                            ),
                            trailing: Text(
                              KcFormatters.idr(summary.totalAmount),
                              style: textTheme.titleLarge?.copyWith(
                                color: colors.onSurface,
                                fontFeatures: const [
                                  FontFeature.tabularFigures(),
                                ],
                              ),
                            ),
                          ),
                          const SizedBox(height: KcSpacing.sm),
                          OwnerAdaptiveHeaderPair(
                            wrapBelowWidth: 220,
                            wrapAboveTextScale: 1.45,
                            leading: Text(
                              'Metode Pembayaran',
                              style: textTheme.bodyMedium?.copyWith(
                                color: colors.onSurfaceVariant,
                              ),
                            ),
                            trailing: Text(
                              'Tunai',
                              style: textTheme.bodyMedium?.copyWith(
                                color: colors.onSurface,
                              ),
                            ),
                          ),
                          const SizedBox(height: 6),
                          OwnerAdaptiveHeaderPair(
                            wrapBelowWidth: 220,
                            wrapAboveTextScale: 1.45,
                            leading: Text(
                              'Status Pembayaran',
                              style: textTheme.bodyMedium?.copyWith(
                                color: colors.onSurfaceVariant,
                              ),
                            ),
                            trailing: OwnerStatusDotText(
                              label: paymentStatus.label,
                              tone: paymentStatus == KcPaymentStatus.lunas
                                  ? KcStatusTone.success
                                  : KcStatusTone.neutral,
                              textStyle: textTheme.bodyMedium,
                            ),
                          ),
                        ],
                      ),
                    ),

                    // 4. Riwayat status (timeline vertikal tipis tanpa kartu).
                    if (detail.events.isNotEmpty) ...[
                      const OwnerHairlineDivider(),
                      Padding(
                        padding: const EdgeInsets.fromLTRB(
                          KcSpacing.pageHorizontal,
                          KcSpacing.md,
                          KcSpacing.pageHorizontal,
                          KcSpacing.xs,
                        ),
                        child: Text(
                          'Riwayat Status',
                          style: textTheme.labelLarge?.copyWith(
                            color: colors.onSurfaceVariant,
                          ),
                        ),
                      ),
                      Padding(
                        padding: const EdgeInsets.symmetric(
                          horizontal: KcSpacing.pageHorizontal,
                        ),
                        child: Column(
                          children: [
                            for (var i = 0; i < detail.events.length; i++)
                              _TimelineEventRow(
                                event: detail.events[i],
                                dotColor: _toneDotColor(
                                  detail.events[i].toStatus.statusTone,
                                  colors,
                                  statusColors,
                                ),
                                isLast: i == detail.events.length - 1,
                              ),
                          ],
                        ),
                      ),
                    ],
                  ],
                ),
              ),
            ),
            if (summary.status.isActive)
              _buildActionBar(context, summary.status, colors),
          ],
        ),
      ),
    );
  }

  Color _toneDotColor(
    KcStatusTone tone,
    ColorScheme colors,
    KcStatusColors statusColors,
  ) => switch (tone) {
    KcStatusTone.waiting || KcStatusTone.warning => statusColors.warning,
    KcStatusTone.processing || KcStatusTone.info => statusColors.info,
    KcStatusTone.ready ||
    KcStatusTone.completed ||
    KcStatusTone.success => statusColors.success,
    KcStatusTone.error => colors.error,
    KcStatusTone.neutral => colors.onSurfaceVariant,
  };

  Widget _buildActionBar(
    BuildContext context,
    KcOrderStatus status,
    ColorScheme colors,
  ) {
    final secondaryOutlinedStyle = OutlinedButton.styleFrom(
      foregroundColor: colors.onSurface,
      side: BorderSide(color: colors.outline),
      padding: const EdgeInsets.symmetric(
        horizontal: KcSpacing.sm,
        vertical: 10,
      ),
    );

    final List<Widget> actions = switch (status) {
      KcOrderStatus.menungguKonfirmasi => [
        OwnerAdaptivePrimaryButton(
          label: 'Terima Pesanan',
          loadingLabel: 'Memproses...',
          isLoading: isTransitioning,
          onPressed: () => _confirmAccept(context),
        ),
        const SizedBox(height: 4),
        ConstrainedBox(
          constraints: const BoxConstraints(
            minHeight: KcSizes.minimumTouchTarget,
          ),
          child: TextButton(
            style: TextButton.styleFrom(foregroundColor: colors.error),
            onPressed: isTransitioning ? null : () => _confirmReject(context),
            child: const Text('Tolak Pesanan'),
          ),
        ),
      ],
      KcOrderStatus.diproses => [
        OwnerAdaptivePrimaryButton(
          label: 'Tandai Siap Diambil',
          loadingLabel: 'Memproses...',
          isLoading: isTransitioning,
          onPressed: () => _confirmMarkReady(context),
        ),
        const SizedBox(height: 4),
        ConstrainedBox(
          constraints: const BoxConstraints(
            minHeight: KcSizes.minimumTouchTarget,
          ),
          child: TextButton(
            style: TextButton.styleFrom(foregroundColor: colors.error),
            onPressed: isTransitioning
                ? null
                : () => _confirmFailFulfillment(context),
            child: const Text('Gagal Dipenuhi'),
          ),
        ),
      ],
      KcOrderStatus.siapDiambil => [
        OwnerAdaptivePrimaryButton(
          label: 'Selesaikan (Tunai Diterima)',
          loadingLabel: 'Menyelesaikan...',
          isLoading: isTransitioning,
          onPressed: () => _confirmComplete(context),
        ),
        const SizedBox(height: KcSpacing.xs),
        LayoutBuilder(
          builder: (context, constraints) {
            final textScale = MediaQuery.textScalerOf(context).scale(14) / 14;
            final stackSecondary =
                constraints.maxWidth < 280 || textScale > 1.35;

            final notPickedBtn = ConstrainedBox(
              constraints: const BoxConstraints(
                minHeight: KcSizes.minimumTouchTarget,
              ),
              child: OutlinedButton(
                style: secondaryOutlinedStyle,
                onPressed: isTransitioning
                    ? null
                    : () => _confirmNotPickedUp(context),
                child: const Text('Tidak Diambil', textAlign: TextAlign.center),
              ),
            );
            final failPickupBtn = ConstrainedBox(
              constraints: const BoxConstraints(
                minHeight: KcSizes.minimumTouchTarget,
              ),
              child: OutlinedButton(
                style: secondaryOutlinedStyle,
                onPressed: isTransitioning
                    ? null
                    : () => _confirmFailPickup(context),
                child: const Text('Gagal Diambil', textAlign: TextAlign.center),
              ),
            );

            if (stackSecondary) {
              return Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                mainAxisSize: MainAxisSize.min,
                children: [
                  notPickedBtn,
                  const SizedBox(height: KcSpacing.xs),
                  failPickupBtn,
                ],
              );
            }

            return Row(
              children: [
                Expanded(child: notPickedBtn),
                const SizedBox(width: KcSpacing.xs),
                Expanded(child: failPickupBtn),
              ],
            );
          },
        ),
      ],
      _ => const <Widget>[],
    };

    if (actions.isEmpty) return const SizedBox.shrink();

    return Container(
      decoration: BoxDecoration(
        color: colors.surface,
        border: Border(
          top: BorderSide(color: colors.outlineVariant.withValues(alpha: 0.72)),
        ),
      ),
      padding: const EdgeInsets.fromLTRB(
        KcSpacing.pageHorizontal,
        KcSpacing.sm,
        KcSpacing.pageHorizontal,
        KcSpacing.sm,
      ),
      child: Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: actions,
      ),
    );
  }
}

class _ReceiptItemRow extends StatelessWidget {
  const _ReceiptItemRow({required this.item});

  final OrderItemSnapshotDto item;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final colors = theme.colorScheme;
    final textTheme = theme.textTheme;

    return Padding(
      padding: const EdgeInsets.symmetric(
        horizontal: KcSpacing.pageHorizontal,
        vertical: 10,
      ),
      child: OwnerAdaptiveHeaderPair(
        wrapBelowWidth: 220,
        wrapAboveTextScale: 1.5,
        leading: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Text(
              '${item.quantity}x ${item.menuName}',
              style: textTheme.titleSmall?.copyWith(
                color: colors.onSurface,
                fontWeight: FontWeight.w600,
              ),
            ),
            const SizedBox(height: 2),
            Text(
              '${KcFormatters.idr(item.unitPrice)} / porsi',
              style: textTheme.bodySmall?.copyWith(
                color: colors.onSurfaceVariant,
                fontFeatures: const [FontFeature.tabularFigures()],
              ),
            ),
            if (item.itemNote != null && item.itemNote!.trim().isNotEmpty) ...[
              const SizedBox(height: 4),
              Text(
                'Catatan: ${item.itemNote!.trim()}',
                style: textTheme.bodySmall?.copyWith(
                  color: colors.onSurfaceVariant,
                ),
              ),
            ],
          ],
        ),
        trailing: Text(
          KcFormatters.idr(item.lineTotal),
          style: textTheme.titleSmall?.copyWith(
            color: colors.onSurface,
            fontWeight: FontWeight.w600,
            fontFeatures: const [FontFeature.tabularFigures()],
          ),
        ),
      ),
    );
  }
}

class _TimelineEventRow extends StatelessWidget {
  const _TimelineEventRow({
    required this.event,
    required this.dotColor,
    required this.isLast,
  });

  final OrderStatusEventDto event;
  final Color dotColor;
  final bool isLast;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final colors = theme.colorScheme;
    final textTheme = theme.textTheme;

    return IntrinsicHeight(
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          SizedBox(
            width: 18,
            child: Column(
              children: [
                const SizedBox(height: 6),
                ExcludeSemantics(
                  child: Container(
                    width: 8,
                    height: 8,
                    decoration: BoxDecoration(
                      color: dotColor,
                      shape: BoxShape.circle,
                    ),
                  ),
                ),
                if (!isLast)
                  Expanded(
                    child: Container(
                      width: 1.5,
                      margin: const EdgeInsets.symmetric(vertical: 4),
                      color: colors.outlineVariant.withValues(alpha: 0.72),
                    ),
                  ),
              ],
            ),
          ),
          const SizedBox(width: KcSpacing.xs),
          Expanded(
            child: Padding(
              padding: EdgeInsets.only(bottom: isLast ? 4 : 12),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(
                    event.toStatus.label,
                    style: textTheme.titleSmall?.copyWith(
                      color: colors.onSurface,
                      fontWeight: FontWeight.w600,
                    ),
                  ),
                  const SizedBox(height: 1),
                  Text(
                    KcFormatters.wibDateTime(event.createdAt),
                    style: textTheme.bodySmall?.copyWith(
                      color: colors.onSurfaceVariant,
                      fontFeatures: const [FontFeature.tabularFigures()],
                    ),
                  ),
                  if (event.reason != null &&
                      event.reason!.trim().isNotEmpty) ...[
                    const SizedBox(height: 3),
                    Text(
                      'Alasan: ${event.reason!.trim()}',
                      style: textTheme.bodySmall?.copyWith(
                        color: colors.onSurface,
                      ),
                    ),
                  ],
                ],
              ),
            ),
          ),
        ],
      ),
    );
  }
}
