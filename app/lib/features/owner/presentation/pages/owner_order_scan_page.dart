import 'package:flutter/material.dart';

import 'package:kantin_cerdas/features/owner/application/owner_state.dart';
import 'package:kantin_cerdas/features/owner/presentation/widgets/owner_presentation_helpers.dart';
import 'package:kantin_cerdas/shared/utils/kc_formatters.dart';
import 'package:kantin_cerdas/shared/widgets/kc_form_field.dart';
import 'package:kantin_cerdas/shared/widgets/kc_primary_button.dart';
import 'package:kantin_cerdas/theme/kc_theme_exports.dart';

/// UI-OWNER-007 — Pencarian & Pemindaian Nomor Pesanan / Code 128.
///
/// Alur pencarian ringkas langsung di permukaan halaman (tanpa kartu instruksi
/// jumbo): pemindaian Code 128 maupun input manual bersifat lookup-only dan
/// mempertahankan leading zero sebagai `String`.
class OwnerOrderScanPage extends StatefulWidget {
  const OwnerOrderScanPage({
    super.key,
    required this.onLookupCode,
    required this.onOpenOrderDetail,
    this.lookupResult,
    this.isLookingUp = false,
    this.lookupError,
    this.cameraPermissionDenied = false,
    this.onTriggerCameraScan,
    this.onClearLookup,
  });

  final ValueChanged<String> onLookupCode;
  final ValueChanged<OwnerOrderDetailDto> onOpenOrderDetail;
  final OwnerOrderDetailDto? lookupResult;
  final bool isLookingUp;
  final String? lookupError;
  final bool cameraPermissionDenied;
  final Future<String?> Function()? onTriggerCameraScan;
  final VoidCallback? onClearLookup;

  @override
  State<OwnerOrderScanPage> createState() => _OwnerOrderScanPageState();
}

class _OwnerOrderScanPageState extends State<OwnerOrderScanPage> {
  final _codeController = TextEditingController();
  String? _inlineError;
  String? _cameraError;
  bool _cameraRouteOpen = false;

  @override
  void dispose() {
    _codeController.dispose();
    super.dispose();
  }

  void _submitLookup([String? overrideCode]) {
    if (widget.isLookingUp) return;
    // Pertahankan nomor pesanan apa adanya sebagai String (termasuk leading zero).
    final raw = overrideCode ?? _codeController.text.trim();
    if (raw.trim().isEmpty) {
      setState(() => _inlineError = 'Masukkan nomor pesanan terlebih dahulu.');
      return;
    }
    setState(() => _inlineError = null);
    widget.onLookupCode(raw);
  }

  Future<void> _handleCameraScan() async {
    final trigger = widget.onTriggerCameraScan;
    if (trigger == null || widget.isLookingUp || _cameraRouteOpen) return;
    FocusScope.of(context).unfocus();
    setState(() {
      _cameraRouteOpen = true;
      _cameraError = null;
    });
    try {
      final scanned = await trigger();
      if (!mounted ||
          ModalRoute.of(context)?.isCurrent != true ||
          scanned == null ||
          scanned.trim().isEmpty) {
        return;
      }
      _codeController.text = scanned;
      _submitLookup(scanned);
    } catch (_) {
      if (mounted) {
        setState(
          () => _cameraError =
              'Pemindai belum dapat dibuka. Gunakan input manual nomor pesanan.',
        );
      }
    } finally {
      if (mounted) setState(() => _cameraRouteOpen = false);
    }
  }

  void _handleReset() {
    _codeController.clear();
    setState(() => _inlineError = null);
    widget.onClearLookup?.call();
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final colors = theme.colorScheme;
    final textTheme = theme.textTheme;
    final result = widget.lookupResult;

    return Scaffold(
      backgroundColor: colors.surface,
      appBar: AppBar(title: const Text('Cari & Pindai Pesanan')),
      body: SafeArea(
        top: false,
        child: SingleChildScrollView(
          padding: const EdgeInsets.fromLTRB(
            KcSpacing.pageHorizontal,
            KcSpacing.xs,
            KcSpacing.pageHorizontal,
            KcSpacing.lg,
          ),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              // 1. Aksi pindai Code 128 langsung di permukaan halaman.
              if (widget.cameraPermissionDenied)
                ClipRRect(
                  borderRadius: BorderRadius.circular(KcRadius.small),
                  child: DecoratedBox(
                    decoration: BoxDecoration(
                      color: colors.surfaceContainerLow,
                      border: Border(
                        left: BorderSide(color: colors.outline, width: 3),
                      ),
                    ),
                    child: Padding(
                      padding: const EdgeInsets.symmetric(
                        horizontal: KcSpacing.sm,
                        vertical: 10,
                      ),
                      child: Text(
                        'Izin kamera tidak tersedia. Gunakan input manual nomor pesanan di bawah.',
                        style: textTheme.bodySmall?.copyWith(
                          color: colors.onSurfaceVariant,
                        ),
                      ),
                    ),
                  ),
                )
              else
                ConstrainedBox(
                  constraints: const BoxConstraints(
                    minHeight: KcSizes.minimumTouchTarget,
                  ),
                  child: OutlinedButton.icon(
                    onPressed:
                        widget.isLookingUp ||
                            _cameraRouteOpen ||
                            widget.onTriggerCameraScan == null
                        ? null
                        : _handleCameraScan,
                    style: OutlinedButton.styleFrom(
                      foregroundColor: colors.onSurface,
                      side: BorderSide(color: colors.outline),
                    ),
                    icon: Icon(
                      Icons.qr_code_scanner_rounded,
                      size: 20,
                      color: colors.primary,
                    ),
                    label: const Text('Buka Pemindai Code 128'),
                  ),
                ),
              const SizedBox(height: 6),
              Text(
                'Hanya mencocokkan nomor pesanan kantinmu, tidak menyelesaikan pesanan otomatis.',
                style: textTheme.bodySmall?.copyWith(
                  color: colors.onSurfaceVariant,
                ),
              ),
              if (_cameraError case final error?) ...[
                const SizedBox(height: KcSpacing.xs),
                OwnerInlineErrorBanner(message: error),
              ],

              const SizedBox(height: KcSpacing.md),
              const OwnerHairlineDivider(),
              const SizedBox(height: KcSpacing.md),

              // 2. Pencarian manual nomor pesanan (pertahankan leading zero).
              KcFormField(
                label: 'Nomor Pesanan',
                controller: _codeController,
                hintText: 'Contoh: 00042 atau KC-20261127-0001',
                errorText: _inlineError,
                enabled: !widget.isLookingUp,
                textInputAction: TextInputAction.search,
                onFieldSubmitted: (_) => _submitLookup(),
              ),
              const OwnerScopedHelperText(
                text:
                    'Masukkan nomor pesanan persis seperti yang ditampilkan Customer.',
              ),
              const SizedBox(height: KcSpacing.sm),
              KcPrimaryButton(
                label: 'Cari Pesanan',
                loadingLabel: 'Mencari pesanan...',
                isLoading: widget.isLookingUp,
                onPressed: _submitLookup,
              ),

              if (widget.lookupError != null &&
                  widget.lookupError!.trim().isNotEmpty) ...[
                const SizedBox(height: KcSpacing.md),
                OwnerInlineErrorBanner(message: widget.lookupError!),
              ],

              // 3. Hasil pencarian (blok lembut datar tanpa border kartu ganda).
              if (result != null) ...[
                const SizedBox(height: KcSpacing.md),
                const OwnerHairlineDivider(),
                const SizedBox(height: KcSpacing.md),
                Text(
                  'Hasil Pencarian',
                  style: textTheme.labelLarge?.copyWith(
                    color: colors.onSurfaceVariant,
                  ),
                ),
                const SizedBox(height: KcSpacing.xs),
                DecoratedBox(
                  decoration: BoxDecoration(
                    color: colors.surfaceContainerLow,
                    borderRadius: BorderRadius.circular(KcRadius.control),
                  ),
                  child: Padding(
                    padding: const EdgeInsets.all(KcSpacing.md),
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.stretch,
                      children: [
                        OwnerAdaptiveHeaderPair(
                          wrapBelowWidth: 220,
                          wrapAboveTextScale: 1.4,
                          crossAxisAlignment: CrossAxisAlignment.center,
                          leading: OwnerStatusDotText(
                            label: result.summary.status.label,
                            tone: result.summary.status.statusTone,
                            textStyle: textTheme.labelLarge,
                          ),
                          trailing: Text(
                            KcFormatters.idr(result.summary.totalAmount),
                            style: textTheme.titleSmall?.copyWith(
                              color: colors.onSurface,
                              fontWeight: FontWeight.w600,
                              fontFeatures: const [
                                FontFeature.tabularFigures(),
                              ],
                            ),
                          ),
                        ),
                        const SizedBox(height: 6),
                        Text(
                          '#${result.summary.orderNumber}',
                          style: textTheme.titleLarge?.copyWith(
                            color: colors.onSurface,
                            fontFeatures: const [FontFeature.tabularFigures()],
                          ),
                        ),
                        const SizedBox(height: 2),
                        Text(
                          result.summary.customerName,
                          maxLines: 2,
                          overflow: TextOverflow.ellipsis,
                          style: textTheme.titleSmall?.copyWith(
                            color: colors.onSurface,
                          ),
                        ),
                        const SizedBox(height: 2),
                        Text(
                          result.summary.itemSummary.isNotEmpty
                              ? result.summary.itemSummary
                              : '${result.summary.itemCount} item',
                          maxLines: 2,
                          overflow: TextOverflow.ellipsis,
                          style: textTheme.bodyMedium?.copyWith(
                            color: colors.onSurfaceVariant,
                          ),
                        ),
                        const SizedBox(height: KcSpacing.xs),
                        Text(
                          'Status belum berubah. Buka detail untuk menindaklanjuti.',
                          style: textTheme.bodySmall?.copyWith(
                            color: colors.onSurfaceVariant,
                          ),
                        ),
                        const SizedBox(height: KcSpacing.sm),
                        KcPrimaryButton(
                          label: 'Lihat Detail Pesanan',
                          onPressed: () => widget.onOpenOrderDetail(result),
                        ),
                        const SizedBox(height: 2),
                        ConstrainedBox(
                          constraints: const BoxConstraints(
                            minHeight: KcSizes.minimumTouchTarget,
                          ),
                          child: TextButton(
                            onPressed: _handleReset,
                            child: const Text('Cari Ulang'),
                          ),
                        ),
                      ],
                    ),
                  ),
                ),
              ],
            ],
          ),
        ),
      ),
    );
  }
}
