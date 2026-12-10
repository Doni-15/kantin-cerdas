import 'package:flutter/material.dart';
import 'package:flutter_markdown_plus/flutter_markdown_plus.dart';

import 'package:kantin_cerdas/features/ai/application/ai_state.dart';
import 'package:kantin_cerdas/shared/utils/kc_formatters.dart';
import 'package:kantin_cerdas/shared/widgets/kc_status_text.dart';
import 'package:kantin_cerdas/theme/kc_theme_exports.dart';

/// Batas lebar konten utama percakapan pada layar lebar agar teks dan kartu tetap seimbang.
const double kcBowWowMaxContentWidth = 720;

/// Batas lebar kolom respons asisten dan kartu rekomendasinya pada layar lebar.
const double kcBowWowAssistantColumnMaxWidth = 560;

/// Strip indikator kuota token harian Bow Wow terverifikasi dari backend.
class BowWowQuotaStrip extends StatelessWidget {
  const BowWowQuotaStrip({super.key, required this.quota});

  final AiQuotaSnapshotDto quota;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final textTheme = theme.textTheme;
    final colors = theme.colorScheme;
    final statusColors = KcStatusColors.of(context);
    return Align(
      alignment: Alignment.centerLeft,
      child: ConstrainedBox(
        constraints: const BoxConstraints(maxWidth: kcBowWowMaxContentWidth),
        child: Padding(
          padding: const EdgeInsets.symmetric(
            horizontal: KcSpacing.sm,
            vertical: KcSpacing.xs,
          ),
          child: Wrap(
            spacing: KcSpacing.xs,
            runSpacing: 4,
            alignment: WrapAlignment.start,
            crossAxisAlignment: WrapCrossAlignment.center,
            children: [
              Text('Sisa kuota:', style: textTheme.bodySmall),
              Tooltip(
                message: 'Reset ${quota.resetSchedule}',
                child: Text(
                  '${KcFormatters.number(quota.remainingTokens)} / ${KcFormatters.number(quota.dailyTokenLimit)} token',
                  style: textTheme.labelMedium?.copyWith(
                    color: quota.isExhausted
                        ? statusColors.warning
                        : colors.onSurface,
                  ),
                ),
              ),
              Text('· Reset 00:00 WIB', style: textTheme.bodySmall),
            ],
          ),
        ),
      ),
    );
  }
}

/// Banner saat Bow Wow tidak tersedia, kuota harian habis, atau perlu pembaruan aplikasi.
class BowWowUnavailableBanner extends StatelessWidget {
  const BowWowUnavailableBanner({
    super.key,
    required this.state,
    this.onOpenCatalogSearch,
  });

  final AiAssistantState state;
  final VoidCallback? onOpenCatalogSearch;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final colors = theme.colorScheme;
    final textTheme = theme.textTheme;
    final quota = state.verifiedQuota;

    final String message;
    if (state.isUpgradeRequired) {
      message = 'Perbarui aplikasi untuk memakai Bow Wow.';
    } else if (state.isQuotaExhausted) {
      message = quota != null
          ? 'Kuota harian Bow Wow telah tercapai.'
          : 'Kuota token harian Bow Wow telah habis. Reset pukul 00:00 WIB.';
    } else if (state.statusSnapshot != null &&
        state.statusSnapshot!.reasonMessage.trim().isNotEmpty) {
      message = state.statusSnapshot!.reasonMessage.trim();
    } else {
      message = 'Bow Wow sedang tidak tersedia.';
    }

    return Container(
      width: double.infinity,
      decoration: BoxDecoration(
        color: colors.surfaceContainer,
        border: Border(bottom: BorderSide(color: colors.outlineVariant)),
      ),
      child: Center(
        child: ConstrainedBox(
          constraints: const BoxConstraints(maxWidth: kcBowWowMaxContentWidth),
          child: Padding(
            padding: const EdgeInsets.symmetric(
              horizontal: KcSpacing.pageHorizontal,
              vertical: KcSpacing.xs,
            ),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  message,
                  style: textTheme.bodySmall?.copyWith(
                    color: colors.onSurfaceVariant,
                  ),
                ),
                if (onOpenCatalogSearch != null) ...[
                  const SizedBox(height: 4),
                  TextButton.icon(
                    onPressed: onOpenCatalogSearch,
                    icon: const Icon(Icons.search_rounded, size: 18),
                    label: const Text('Buka Pencarian Kantin'),
                    style: TextButton.styleFrom(
                      padding: const EdgeInsets.symmetric(
                        horizontal: KcSpacing.xs,
                        vertical: 4,
                      ),
                      minimumSize: const Size(0, KcSizes.minimumTouchTarget),
                    ),
                  ),
                ],
              ],
            ),
          ),
        ),
      ),
    );
  }
}

/// Indikator saat pesan yang tampil berasal dari cache lokal dan belum terverifikasi server.
class BowWowOfflineCacheBanner extends StatelessWidget {
  const BowWowOfflineCacheBanner({super.key, this.onRefresh});

  final VoidCallback? onRefresh;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final colors = theme.colorScheme;
    final textTheme = theme.textTheme;
    return Container(
      width: double.infinity,
      decoration: BoxDecoration(
        color: colors.surfaceContainerLow,
        border: Border(bottom: BorderSide(color: colors.outlineVariant)),
      ),
      child: Center(
        child: ConstrainedBox(
          constraints: const BoxConstraints(maxWidth: kcBowWowMaxContentWidth),
          child: Padding(
            padding: const EdgeInsets.symmetric(
              horizontal: KcSpacing.pageHorizontal,
              vertical: 6,
            ),
            child: Row(
              children: [
                Icon(
                  Icons.cloud_off_rounded,
                  size: 16,
                  color: colors.onSurfaceVariant,
                ),
                const SizedBox(width: KcSpacing.xs),
                Expanded(
                  child: Text(
                    'Menampilkan riwayat tersimpan lokal (belum tersinkronisasi dengan server).',
                    style: textTheme.bodySmall?.copyWith(
                      color: colors.onSurfaceVariant,
                    ),
                  ),
                ),
                if (onRefresh != null)
                  TextButton(
                    onPressed: onRefresh,
                    child: const Text('Sinkronkan'),
                  ),
              ],
            ),
          ),
        ),
      ),
    );
  }
}

/// Welcoming empty state saat memulai percakapan baru tanpa pesan.
class BowWowEmptyChatState extends StatelessWidget {
  const BowWowEmptyChatState({
    super.key,
    required this.suggestions,
    required this.canSend,
    required this.onSelectSuggestion,
  });

  final List<String> suggestions;
  final bool canSend;
  final ValueChanged<String> onSelectSuggestion;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final colors = theme.colorScheme;
    final textTheme = theme.textTheme;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Text('Mau cari menu apa?', style: textTheme.titleLarge),
        const SizedBox(height: KcSpacing.xs),
        Text(
          'Pesan percakapan diproses menggunakan layanan AI pihak ketiga. Hindari mengirim data pribadi sensitif.',
          style: textTheme.bodySmall?.copyWith(color: colors.onSurfaceVariant),
        ),
        if (canSend) ...[
          const SizedBox(height: KcSpacing.md),
          for (final suggestion in suggestions) ...[
            const Divider(height: 1),
            TextButton(
              style: TextButton.styleFrom(
                minimumSize: const Size(0, KcSizes.minimumTouchTarget),
                padding: const EdgeInsets.symmetric(vertical: KcSpacing.xs),
              ),
              onPressed: () => onSelectSuggestion(suggestion),
              child: Row(
                children: [
                  Expanded(child: Text(suggestion)),
                  const SizedBox(width: KcSpacing.xs),
                  const Icon(Icons.arrow_forward_rounded, size: 18),
                ],
              ),
            ),
          ],
        ],
      ],
    );
  }
}

/// Gelembung pesan percakapan Bow Wow + kartu rekomendasi menu read-only (`Lihat Detail`).
class BowWowChatBubble extends StatefulWidget {
  const BowWowChatBubble({
    super.key,
    required this.message,
    required this.onOpenMenuDetail,
    this.isHistoricalSnapshot = false,
  });

  final AiChatMessage message;
  final ValueChanged<AiMenuRecommendationDto> onOpenMenuDetail;
  final bool isHistoricalSnapshot;

  @override
  State<BowWowChatBubble> createState() => _BowWowChatBubbleState();
}

class _BowWowChatBubbleState extends State<BowWowChatBubble> {
  static const _pageSize = 5;
  int _visible = _pageSize;

  @override
  Widget build(BuildContext context) {
    final message = widget.message;
    final total = message.recommendations.length;
    final visible = _visible > total ? total : _visible;
    final theme = Theme.of(context);
    final colors = theme.colorScheme;
    final textTheme = theme.textTheme;
    final isUser = message.sender == AiMessageSender.user;

    return LayoutBuilder(
      builder: (context, constraints) {
        final available = constraints.maxWidth;
        final userMaxWidth = available >= 600 ? 480.0 : available * 0.84;
        final assistantColumnWidth =
            available >= kcBowWowAssistantColumnMaxWidth
            ? kcBowWowAssistantColumnMaxWidth
            : available;

        if (isUser) {
          return Align(
            alignment: Alignment.centerRight,
            child: ConstrainedBox(
              constraints: BoxConstraints(maxWidth: userMaxWidth),
              child: Container(
                padding: const EdgeInsets.all(KcSpacing.sm),
                decoration: BoxDecoration(
                  color: colors.primaryContainer,
                  borderRadius: BorderRadius.circular(KcRadius.card),
                ),
                child: Text(
                  message.text,
                  style: textTheme.bodyMedium?.copyWith(
                    color: colors.onPrimaryContainer,
                  ),
                ),
              ),
            ),
          );
        }

        // Jaga bubble teks asisten dan kartu rekomendasinya dalam satu lebar kolom
        // konsisten agar layar lebar tidak memasangkan bubble sempit dengan kartu terlalu lebar.
        return Align(
          alignment: Alignment.centerLeft,
          child: ConstrainedBox(
            constraints: BoxConstraints(maxWidth: assistantColumnWidth),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                _BowWowAssistantMarkdownBody(data: message.text),
                if (message.recommendations.isNotEmpty) ...[
                  const SizedBox(height: KcSpacing.sm),
                  for (final item in message.recommendations.take(visible)) ...[
                    BowWowRecommendationCard(
                      item: item,
                      isHistoricalSnapshot: widget.isHistoricalSnapshot,
                      onOpenMenuDetail: () => widget.onOpenMenuDetail(item),
                    ),
                    const SizedBox(height: KcSpacing.xs),
                  ],
                  if (total > _pageSize)
                    Row(
                      children: [
                        Expanded(
                          child: Text(
                            '$visible dari $total menu',
                            style: textTheme.bodySmall,
                          ),
                        ),
                        TextButton(
                          onPressed: () {
                            setState(() {
                              _visible = visible < total
                                  ? visible + _pageSize
                                  : _pageSize;
                            });
                          },
                          child: Text(
                            visible < total ? 'Lihat lainnya' : 'Ringkas',
                          ),
                        ),
                      ],
                    ),
                ],
              ],
            ),
          ),
        );
      },
    );
  }
}

/// Renderer Markdown non-scrollable khusus pesan Assistant pada [BowWowChatBubble].
///
/// Menjaga tipografi & token tema [KcTheme] (Light/Dark), memblokir pemuatan
/// semua sumber gambar Markdown (HTTP/HTTPS, file, resource, data URI, maupun
/// URI tidak valid), menonaktifkan pembukaan tautan tidak terkontrol, serta
/// mencegah overflow pada blok kode atau tabel yang lebar.
class _BowWowAssistantMarkdownBody extends StatelessWidget {
  const _BowWowAssistantMarkdownBody({required this.data});

  final String data;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final colors = theme.colorScheme;
    final textTheme = theme.textTheme;
    final baseBodyStyle = textTheme.bodyMedium?.copyWith(
      color: colors.onSurface,
    );
    final codeFontSize = (baseBodyStyle?.fontSize ?? 14) - 1;

    final styleSheet = MarkdownStyleSheet.fromTheme(theme).copyWith(
      p: baseBodyStyle,
      pPadding: EdgeInsets.zero,
      strong: const TextStyle(fontWeight: FontWeight.w700),
      em: const TextStyle(fontStyle: FontStyle.italic),
      del: const TextStyle(decoration: TextDecoration.lineThrough),
      h1: textTheme.titleLarge?.copyWith(color: colors.onSurface),
      h1Padding: const EdgeInsets.only(top: 4, bottom: 2),
      h2: textTheme.titleMedium?.copyWith(color: colors.onSurface),
      h2Padding: const EdgeInsets.only(top: 4, bottom: 2),
      h3: textTheme.titleSmall?.copyWith(color: colors.onSurface),
      h3Padding: const EdgeInsets.only(top: 2, bottom: 2),
      h4: textTheme.titleSmall?.copyWith(color: colors.onSurface),
      h4Padding: const EdgeInsets.only(top: 2, bottom: 2),
      h5: textTheme.titleSmall?.copyWith(color: colors.onSurface),
      h5Padding: const EdgeInsets.only(top: 2, bottom: 2),
      h6: textTheme.titleSmall?.copyWith(color: colors.onSurface),
      h6Padding: const EdgeInsets.only(top: 2, bottom: 2),
      listBullet: baseBodyStyle,
      listIndent: 24,
      listBulletPadding: const EdgeInsets.only(right: 6),
      blockSpacing: KcSpacing.xs,
      a: TextStyle(color: colors.onSurface, decoration: TextDecoration.none),
      code: TextStyle(
        fontFamily: 'monospace',
        fontSize: codeFontSize,
        height: baseBodyStyle?.height,
        color: colors.onSurface,
        backgroundColor: colors.surfaceContainerHigh,
      ),
      codeblockPadding: const EdgeInsets.all(KcSpacing.xs),
      codeblockDecoration: BoxDecoration(
        color: colors.surfaceContainerHigh,
        borderRadius: BorderRadius.circular(KcRadius.small),
        border: Border.all(color: colors.outlineVariant),
      ),
      blockquote: baseBodyStyle?.copyWith(color: colors.onSurfaceVariant),
      blockquotePadding: const EdgeInsets.symmetric(
        horizontal: KcSpacing.xs,
        vertical: 4,
      ),
      blockquoteDecoration: BoxDecoration(
        color: colors.surfaceContainer,
        border: Border(left: BorderSide(color: colors.outline, width: 3)),
        borderRadius: const BorderRadius.only(
          topRight: Radius.circular(KcRadius.small),
          bottomRight: Radius.circular(KcRadius.small),
        ),
      ),
      horizontalRuleDecoration: BoxDecoration(
        border: Border(top: BorderSide(color: colors.outlineVariant, width: 1)),
      ),
      tableHead: textTheme.labelLarge?.copyWith(color: colors.onSurface),
      tableBody: baseBodyStyle,
      tableHeadAlign: TextAlign.left,
      tableBorder: TableBorder.all(color: colors.outlineVariant),
      tableColumnWidth: const IntrinsicColumnWidth(),
      tablePadding: const EdgeInsets.only(bottom: 4),
      tableCellsPadding: const EdgeInsets.symmetric(
        horizontal: KcSpacing.xs,
        vertical: 6,
      ),
      tableHeadCellsPadding: const EdgeInsets.symmetric(
        horizontal: KcSpacing.xs,
        vertical: 6,
      ),
      tableHeadCellsDecoration: BoxDecoration(color: colors.surfaceContainer),
      tableCellsDecoration: const BoxDecoration(),
    );

    return MarkdownBody(
      data: data,
      shrinkWrap: true,
      fitContent: true,
      selectable: false,
      softLineBreak: true,
      styleSheet: styleSheet,
      // Tautan tidak dibuka secara otomatis demi keamanan.
      onTapLink: null,
      // Blokir seluruh sumber gambar (HTTP/HTTPS, file, resource, data URI)
      // dan tampilkan fallback teks alt/title yang aman.
      imageBuilder: (uri, title, alt) {
        final fallback = (alt?.trim().isNotEmpty ?? false)
            ? alt!.trim()
            : title?.trim();
        if (fallback == null || fallback.isEmpty) {
          return const SizedBox.shrink();
        }
        return Text(
          fallback,
          style: baseBodyStyle?.copyWith(color: colors.onSurfaceVariant),
        );
      },
    );
  }
}

class BowWowRecommendationCard extends StatelessWidget {
  const BowWowRecommendationCard({
    super.key,
    required this.item,
    required this.onOpenMenuDetail,
    this.isHistoricalSnapshot = false,
  });

  final AiMenuRecommendationDto item;
  final VoidCallback onOpenMenuDetail;
  final bool isHistoricalSnapshot;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final colors = theme.colorScheme;
    final textTheme = theme.textTheme;

    return Card(
      margin: EdgeInsets.zero,
      elevation: 0,
      color: colors.surfaceContainerLow,
      shape: RoundedRectangleBorder(
        borderRadius: BorderRadius.circular(KcRadius.control),
      ),
      child: Padding(
        padding: const EdgeInsets.fromLTRB(
          KcSpacing.sm,
          KcSpacing.sm,
          KcSpacing.sm,
          0,
        ),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Text(item.name, style: textTheme.titleSmall),
            const SizedBox(height: 2),
            Text(
              item.stall.name,
              style: textTheme.bodySmall?.copyWith(
                color: colors.onSurfaceVariant,
              ),
            ),
            const SizedBox(height: 2),
            Text(
              KcFormatters.idr(item.price),
              style: textTheme.titleSmall?.copyWith(color: colors.primary),
            ),
            if (isHistoricalSnapshot) ...[
              const SizedBox(height: 4),
              Row(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Padding(
                    padding: const EdgeInsets.only(top: 1),
                    child: Icon(
                      Icons.history_rounded,
                      size: 14,
                      color: colors.onSurfaceVariant,
                    ),
                  ),
                  const SizedBox(width: 4),
                  Expanded(
                    child: Text(
                      'Snapshot saat percakapan. Cek harga dan status di Lihat Detail.',
                      style: textTheme.bodySmall?.copyWith(
                        color: colors.onSurfaceVariant,
                      ),
                    ),
                  ),
                ],
              ),
            ],
            Wrap(
              alignment: WrapAlignment.spaceBetween,
              crossAxisAlignment: WrapCrossAlignment.center,
              spacing: KcSpacing.xs,
              runSpacing: 0,
              children: [
                KcStatusText(
                  label: item.availabilityLabel,
                  tone: isHistoricalSnapshot
                      ? KcStatusTone.neutral
                      : (item.isOrderable
                            ? KcStatusTone.success
                            : KcStatusTone.neutral),
                ),
                ConstrainedBox(
                  constraints: const BoxConstraints(
                    minHeight: KcSizes.minimumTouchTarget,
                  ),
                  child: TextButton(
                    onPressed: onOpenMenuDetail,
                    child: const Text('Lihat Detail'),
                  ),
                ),
              ],
            ),
          ],
        ),
      ),
    );
  }
}

class BowWowComposerBar extends StatelessWidget {
  const BowWowComposerBar({
    super.key,
    required this.controller,
    required this.canSend,
    required this.isSending,
    required this.hintText,
    required this.onSend,
  });

  final TextEditingController controller;
  final bool canSend;
  final bool isSending;
  final String hintText;
  final VoidCallback onSend;

  @override
  Widget build(BuildContext context) {
    final colors = Theme.of(context).colorScheme;

    return Container(
      decoration: BoxDecoration(
        color: colors.surface,
        border: Border(top: BorderSide(color: colors.outlineVariant)),
      ),
      child: Center(
        child: ConstrainedBox(
          constraints: const BoxConstraints(maxWidth: kcBowWowMaxContentWidth),
          child: Padding(
            padding: const EdgeInsets.symmetric(
              horizontal: KcSpacing.pageHorizontal,
              vertical: KcSpacing.xs,
            ),
            child: Row(
              crossAxisAlignment: CrossAxisAlignment.end,
              children: [
                Expanded(
                  child: Semantics(
                    label: 'Pesan untuk Bow Wow',
                    child: TextField(
                      controller: controller,
                      enabled: canSend || isSending,
                      readOnly: !(canSend || isSending),
                      keyboardType: TextInputType.multiline,
                      minLines: 1,
                      maxLines: 4,
                      textInputAction: TextInputAction.send,
                      onSubmitted: canSend ? (_) => onSend() : null,
                      decoration: InputDecoration(
                        hintText: hintText,
                        hintMaxLines: 1,
                        isDense: true,
                        filled: true,
                        fillColor: colors.surfaceContainerLow,
                        contentPadding: const EdgeInsets.symmetric(
                          horizontal: KcSpacing.md,
                          vertical: 12,
                        ),
                        constraints: const BoxConstraints(
                          minHeight: KcSizes.minimumTouchTarget,
                        ),
                      ),
                    ),
                  ),
                ),
                const SizedBox(width: KcSpacing.xs),
                IconButton.filled(
                  onPressed: canSend ? onSend : null,
                  tooltip: 'Kirim pertanyaan',
                  constraints: const BoxConstraints(
                    minWidth: KcSizes.minimumTouchTarget,
                    minHeight: KcSizes.minimumTouchTarget,
                  ),
                  icon: const Icon(
                    Icons.send_rounded,
                    semanticLabel: 'Kirim pertanyaan',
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
