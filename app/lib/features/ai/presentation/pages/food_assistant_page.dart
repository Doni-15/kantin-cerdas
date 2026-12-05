import 'package:flutter/material.dart';

import 'package:kantin_cerdas/features/ai/application/ai_state.dart';
import 'package:kantin_cerdas/shared/utils/kc_formatters.dart';
import 'package:kantin_cerdas/shared/widgets/kc_confirm_sheet.dart';
import 'package:kantin_cerdas/shared/widgets/kc_status_text.dart';
import 'package:kantin_cerdas/theme/kc_theme_exports.dart';

/// UI-AI-001 — Food Assistant Chat dan Rekomendasi (STATUS: DRAFT).
///
/// Subhalaman tanpa bottom nav:
/// - AppBar kembali + `Icons.smart_toy_rounded` + judul "Food Assistant";
///   indikator kuota HANYA ditampilkan jika backend mengirim nilai terverifikasi.
/// - Chat bubble sederhana tanpa avatar robot berulang + quick suggestion chips.
/// - Kartu rekomendasi katalog nyata dengan aksi tunggal **Lihat Detail**
///   (menuju `UI-CUSTOMER-003`; DILARANG add-to-cart/checkout otomatis `AI-005`).
/// - Balasan kuliner umum diberi label eksplisit bukan item katalog.
/// - Mendukung penuh mode Catalog Fallback tanpa mengganggu alur pemesanan.
class FoodAssistantPage extends StatefulWidget {
  const FoodAssistantPage({
    super.key,
    required this.aiState,
    required this.onSendMessage,
    required this.onOpenMenuDetail,
    this.onSearchCatalogFallback,
    this.onClearHistory,
    this.onCardsDisclosed,
    this.onSendWithAdmission,
    this.onFallbackWithAdmission,
  });

  final AiAssistantState aiState;
  final Future<bool> Function(String text) onSendMessage;
  final ValueChanged<AiMenuRecommendationDto> onOpenMenuDetail;
  final Future<bool> Function(String query)? onSearchCatalogFallback;
  final VoidCallback? onClearHistory;
  final void Function(String, int)? onCardsDisclosed;
  final Future<bool> Function(String, VoidCallback)? onSendWithAdmission;
  final Future<bool> Function(String, VoidCallback)? onFallbackWithAdmission;

  static const List<String> quickSuggestions = <String>[
    'Rekomendasi makan siang di bawah Rp15.000',
    'Minuman segar yang tersedia sekarang',
    'Menu hemat cepat saji',
    'Ide resep sarapan sederhana',
  ];

  @override
  State<FoodAssistantPage> createState() => _FoodAssistantPageState();
}

class _FoodAssistantPageState extends State<FoodAssistantPage> {
  final _inputController = TextEditingController();
  final _scrollController = ScrollController();
  bool _isConfirmingClear = false;
  bool _submitting = false;
  String? _failedDraft;
  bool _failedCatalog = false;

  @override
  void dispose() {
    _inputController.dispose();
    _scrollController.dispose();
    super.dispose();
  }

  Future<void> _submit([String? presetText]) =>
      _dispatch(presetText: presetText);
  Future<void> _submitCatalogFallback() => _dispatch(catalog: true);

  Future<void> _dispatch({String? presetText, bool catalog = false}) async {
    if (_submitting || widget.aiState.isSending) return;
    final text = (presetText ?? _inputController.text).trim();
    if (!catalog && text.isEmpty) return;
    final legacy = catalog
        ? widget.onSearchCatalogFallback
        : widget.onSendMessage;
    final withAdmission = catalog
        ? widget.onFallbackWithAdmission
        : widget.onSendWithAdmission;
    if (legacy == null && withAdmission == null) return;
    final original = _inputController.text;
    var accepted = false;
    setState(() => _submitting = true);
    void admit() {
      if (!mounted || accepted) return;
      accepted = true;
      if (presetText == null && _inputController.text == original) {
        _inputController.clear();
      }
      _scrollToBottom();
    }

    var sent = false;
    try {
      sent = withAdmission != null
          ? await withAdmission(text, admit)
          : await legacy!(text);
    } catch (_) {
      sent = false;
    }
    if (!mounted) return;
    if (sent && !accepted) admit();
    if (!sent &&
        accepted &&
        presetText == null &&
        _inputController.text.isEmpty) {
      _inputController.text = original;
    }
    setState(() {
      _submitting = false;
      _failedDraft = sent ? null : text;
      _failedCatalog = catalog;
    });
    _scrollToBottom();
  }

  Future<void> _retryFailed() async {
    final text = _failedDraft;
    if (text == null || _submitting || widget.aiState.isSending) return;
    if (!_failedCatalog) {
      final confirmed = await KcConfirmSheet.show(
        context,
        title: 'Kirim ulang pertanyaan?',
        description:
            'Permintaan sebelumnya mungkin sudah diproses. Mengirim ulang dapat memakai kuota AI lagi.',
        confirmLabel: 'Kirim ulang',
        cancelLabel: 'Batal',
      );
      if (confirmed != true || !mounted) return;
    }
    await _dispatch(
      presetText: _inputController.text.trim() == text ? null : text,
      catalog: _failedCatalog,
    );
  }

  Future<void> _confirmClearHistory() async {
    final clear = widget.onClearHistory;
    if (clear == null ||
        _submitting ||
        widget.aiState.isSending ||
        _isConfirmingClear) {
      return;
    }
    _isConfirmingClear = true;
    try {
      final confirmed = await KcConfirmSheet.show(
        context,
        title: 'Hapus riwayat percakapan?',
        description:
            'Percakapan Food Assistant di perangkat ini akan dihapus dari sesi akunmu.',
        confirmLabel: 'Hapus',
        cancelLabel: 'Batal',
        isDestructive: true,
      );
      if (confirmed == true && mounted && !widget.aiState.isSending) {
        setState(() => _failedDraft = null);
        clear();
      }
    } finally {
      _isConfirmingClear = false;
    }
  }

  void _scrollToBottom() {
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted || !_scrollController.hasClients) return;
      _scrollController.animateTo(
        _scrollController.position.maxScrollExtent,
        duration: const Duration(milliseconds: 220),
        curve: Curves.easeOut,
      );
    });
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final colors = theme.colorScheme;
    final textTheme = theme.textTheme;
    final state = widget.aiState;
    final quota = state.verifiedQuota;

    return Scaffold(
      backgroundColor: colors.surface,
      resizeToAvoidBottomInset: true,
      appBar: AppBar(
        titleSpacing: 0,
        toolbarHeight: MediaQuery.textScalerOf(context).scale(16) > 21
            ? 88
            : 56,
        title: LayoutBuilder(
          builder: (context, constraints) {
            final showSubtitle =
                constraints.maxWidth >= 210 &&
                MediaQuery.textScalerOf(context).scale(16) <= 19;
            return Row(
              children: [
                Icon(Icons.smart_toy_rounded, color: colors.primary, size: 24),
                const SizedBox(width: KcSpacing.xs),
                Expanded(
                  child: Column(
                    mainAxisSize: MainAxisSize.min,
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(
                        'Food Assistant',
                        style: textTheme.titleMedium,
                        maxLines: 2,
                        overflow: TextOverflow.ellipsis,
                      ),
                      if (showSubtitle)
                        Text(
                          'Katalog & AI',
                          style: textTheme.bodySmall,
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                        ),
                    ],
                  ),
                ),
              ],
            );
          },
        ),
        actions: [
          if (widget.onClearHistory != null && state.messages.isNotEmpty)
            IconButton(
              onPressed: state.isSending || _submitting
                  ? null
                  : _confirmClearHistory,
              tooltip: 'Hapus riwayat chat',
              constraints: const BoxConstraints(
                minWidth: KcSizes.minimumTouchTarget,
                minHeight: KcSizes.minimumTouchTarget,
              ),
              icon: const Icon(
                Icons.delete_outline_rounded,
                semanticLabel: 'Hapus riwayat chat',
              ),
            ),
        ],
      ),
      body: SafeArea(
        top: false,
        child: Column(
          children: [
            if (quota != null)
              Padding(
                padding: const EdgeInsets.symmetric(
                  horizontal: KcSpacing.sm,
                  vertical: KcSpacing.xs,
                ),
                child: Wrap(
                  spacing: KcSpacing.xs,
                  runSpacing: 4,
                  crossAxisAlignment: WrapCrossAlignment.center,
                  children: [
                    Text('Sisa kuota AI', style: textTheme.bodySmall),
                    Tooltip(
                      message: 'Reset ${quota.resetSchedule}',
                      child: KcStatusText(
                        label:
                            '${quota.remainingToday}/${quota.dailyLimit} · WIB',
                        tone: quota.isExhausted
                            ? KcStatusTone.warning
                            : KcStatusTone.info,
                      ),
                    ),
                    Text(
                      'Reset ${quota.resetSchedule}',
                      style: textTheme.bodySmall,
                    ),
                  ],
                ),
              ),
            if (state.isFallbackModeActive)
              _FallbackBanner(
                quota: quota,
                reasonMessage: state.statusSnapshot?.reasonMessage,
                isSending: state.isSending || _submitting,
                onSearchCatalog: widget.onSearchCatalogFallback != null
                    ? _submitCatalogFallback
                    : null,
              ),
            Expanded(
              child: ListView(
                controller: _scrollController,
                padding: const EdgeInsets.all(KcSpacing.pageHorizontal),
                children: [
                  if (state.messages.isEmpty) ...[
                    Text(
                      'Tanyakan rekomendasi menu sesuai selera atau budget, atau coba pertanyaan cepat di bawah:',
                      style: textTheme.bodyMedium?.copyWith(
                        color: colors.onSurfaceVariant,
                      ),
                    ),
                    const SizedBox(height: KcSpacing.sm),
                    Wrap(
                      spacing: KcSpacing.xs,
                      runSpacing: KcSpacing.xs,
                      children: [
                        for (final suggestion
                            in FoodAssistantPage.quickSuggestions)
                          ActionChip(
                            label: Text(suggestion),
                            onPressed: state.isSending || _submitting
                                ? null
                                : () => _submit(suggestion),
                          ),
                      ],
                    ),
                  ] else
                    for (final message in state.messages) ...[
                      _ChatBubble(
                        key: ValueKey(message),
                        message: message,
                        onOpenMenuDetail: widget.onOpenMenuDetail,
                        onCardsDisclosed: widget.onCardsDisclosed,
                      ),
                      const SizedBox(height: KcSpacing.sm),
                    ],
                  if (state.isSending || _submitting)
                    const Align(
                      alignment: Alignment.centerLeft,
                      child: Padding(
                        padding: EdgeInsets.symmetric(vertical: KcSpacing.xs),
                        child: Row(
                          mainAxisSize: MainAxisSize.min,
                          children: [
                            SizedBox(
                              width: 16,
                              height: 16,
                              child: CircularProgressIndicator(strokeWidth: 2),
                            ),
                            SizedBox(width: 8),
                            Text('Menyiapkan jawaban...'),
                          ],
                        ),
                      ),
                    ),
                  if (_failedDraft != null && !_submitting && !state.isSending)
                    Align(
                      alignment: Alignment.centerLeft,
                      child: TextButton(
                        onPressed: _retryFailed,
                        child: Text(
                          _failedCatalog
                              ? 'Coba lagi pencarian'
                              : 'Coba lagi · mungkin memakai kuota',
                        ),
                      ),
                    ),
                  if (state.errorMessage != null &&
                      state.errorMessage!.trim().isNotEmpty) ...[
                    const SizedBox(height: KcSpacing.xs),
                    Container(
                      padding: const EdgeInsets.all(KcSpacing.sm),
                      decoration: BoxDecoration(
                        color: colors.errorContainer,
                        borderRadius: BorderRadius.circular(KcRadius.control),
                      ),
                      child: Text(
                        state.errorMessage!.trim(),
                        style: textTheme.bodyMedium?.copyWith(
                          color: colors.onErrorContainer,
                        ),
                      ),
                    ),
                  ],
                ],
              ),
            ),
            _ComposerBar(
              controller: _inputController,
              isSending: state.isSending || _submitting,
              onSend: _submit,
            ),
          ],
        ),
      ),
    );
  }
}

class _FallbackBanner extends StatelessWidget {
  const _FallbackBanner({
    required this.quota,
    required this.reasonMessage,
    this.isSending = false,
    this.onSearchCatalog,
  });

  final AiQuotaSnapshotDto? quota;
  final String? reasonMessage;
  final bool isSending;
  final VoidCallback? onSearchCatalog;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final colors = theme.colorScheme;
    final textTheme = theme.textTheme;
    final isExhausted = quota?.isExhausted == true;

    final message = isExhausted
        ? 'Kuota AI harian habis (reset ${quota!.resetSchedule}). Pencarian Catalog Fallback tetap aktif tanpa mengurangi kuota.'
        : (reasonMessage != null && reasonMessage!.trim().isNotEmpty)
        ? reasonMessage!.trim()
        : 'Mode Catalog Fallback aktif: rekomendasi diambil langsung dari katalog nyata tanpa mengurangi kuota AI.';

    return Container(
      width: double.infinity,
      padding: const EdgeInsets.symmetric(
        horizontal: KcSpacing.pageHorizontal,
        vertical: KcSpacing.xs,
      ),
      decoration: BoxDecoration(
        color: colors.surfaceContainer,
        border: Border(bottom: BorderSide(color: colors.outlineVariant)),
      ),
      child: Row(
        children: [
          Expanded(
            child: Text(
              message,
              style: textTheme.bodySmall?.copyWith(
                color: colors.onSurfaceVariant,
              ),
            ),
          ),
          if (onSearchCatalog != null) ...[
            const SizedBox(width: KcSpacing.xs),
            TextButton(
              onPressed: isSending ? null : onSearchCatalog,
              child: const Text('Cari Katalog'),
            ),
          ],
        ],
      ),
    );
  }
}

class _ChatBubble extends StatefulWidget {
  const _ChatBubble({
    super.key,
    required this.message,
    required this.onOpenMenuDetail,
    this.onCardsDisclosed,
  });

  final AiChatMessage message;
  final ValueChanged<AiMenuRecommendationDto> onOpenMenuDetail;
  final void Function(String, int)? onCardsDisclosed;

  @override
  State<_ChatBubble> createState() => _ChatBubbleState();
}

class _ChatBubbleState extends State<_ChatBubble> {
  static const _pageSize = 5;
  int _visible = _pageSize;

  @override
  Widget build(BuildContext context) {
    final message = widget.message;
    final total = message.recommendations.length;
    final visible = _visible > total ? total : _visible;
    // Old persisted messages may still contain the known v2.0.1 template.
    // Do not expose internal diagnostic codes in user-facing prose.
    var body = message.text;
    if (message.fallbackUsed) {
      final reason = message.fallbackReason;
      if (reason != null && RegExp(r'^[A-Za-z_]+$').hasMatch(reason)) {
        body = body.replaceAll(' ($reason)', '');
      }
      if (reason == 'deterministic_catalog') {
        body = body.replaceFirst('Katalog nyata · Tanpa kuota AI. ', '');
      } else if (reason == 'catalog_large_result') {
        body = body.replaceFirst(' tanpa menggunakan kuota AI.', '.');
      }
    }
    final theme = Theme.of(context);
    final colors = theme.colorScheme;
    final textTheme = theme.textTheme;
    final isUser = message.sender == AiMessageSender.user;

    return Column(
      crossAxisAlignment: isUser
          ? CrossAxisAlignment.end
          : CrossAxisAlignment.start,
      children: [
        ConstrainedBox(
          constraints: const BoxConstraints(maxWidth: 320),
          child: Container(
            padding: const EdgeInsets.all(KcSpacing.sm),
            decoration: BoxDecoration(
              color: isUser
                  ? colors.primaryContainer
                  : colors.surfaceContainerLow,
              borderRadius: BorderRadius.circular(KcRadius.card),
              border: isUser ? null : Border.all(color: colors.outlineVariant),
            ),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                if (!isUser && message.isGeneralCulinary) ...[
                  const KcStatusText(
                    label:
                        'Percakapan Kuliner Umum · Bukan item katalog yang dapat dibeli',
                    tone: KcStatusTone.info,
                  ),
                  const SizedBox(height: KcSpacing.xs),
                ] else if (!isUser &&
                    (message.recommendations.isNotEmpty ||
                        message.fallbackReason == 'deterministic_catalog')) ...[
                  KcStatusText(
                    label: !message.fallbackUsed
                        ? 'Rekomendasi AI'
                        : message.fallbackReason == 'deterministic_catalog' ||
                              message.fallbackReason ==
                                  'catalog_large_result' ||
                              message.fallbackReason == 'catalog_fallback'
                        ? 'Katalog nyata · Tanpa kuota AI'
                        : 'Pilihan katalog',
                    tone: message.fallbackUsed
                        ? KcStatusTone.neutral
                        : KcStatusTone.info,
                  ),
                  const SizedBox(height: KcSpacing.xs),
                ],
                Text(
                  body,
                  style: textTheme.bodyMedium?.copyWith(
                    color: isUser
                        ? colors.onPrimaryContainer
                        : colors.onSurface,
                  ),
                ),
              ],
            ),
          ),
        ),
        if (!isUser && message.recommendations.isNotEmpty) ...[
          const SizedBox(height: KcSpacing.xs),
          for (final item in message.recommendations.take(visible)) ...[
            _RecommendationCard(
              item: item,
              onOpenMenuDetail: () => widget.onOpenMenuDetail(item),
            ),
            const SizedBox(height: KcSpacing.xs),
          ],
          if (total > _pageSize)
            Row(
              children: [
                Expanded(
                  child: Text(
                    '$visible dari $total kartu',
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
                    if (visible < total) {
                      widget.onCardsDisclosed?.call(
                        message.id,
                        _visible > total ? total : _visible,
                      );
                    }
                  },
                  child: Text(visible < total ? 'Lihat lainnya' : 'Ringkas'),
                ),
              ],
            ),
        ],
      ],
    );
  }
}

class _RecommendationCard extends StatelessWidget {
  const _RecommendationCard({
    required this.item,
    required this.onOpenMenuDetail,
  });

  final AiMenuRecommendationDto item;
  final VoidCallback onOpenMenuDetail;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final colors = theme.colorScheme;
    final textTheme = theme.textTheme;

    return Card(
      margin: EdgeInsets.zero,
      child: Padding(
        padding: const EdgeInsets.symmetric(
          horizontal: KcSpacing.sm,
          vertical: KcSpacing.xs,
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
            // Wrap keeps the status and single action on one line when they
            // fit, and gives each a full usable row at large font scales.
            Wrap(
              alignment: WrapAlignment.spaceBetween,
              crossAxisAlignment: WrapCrossAlignment.center,
              spacing: KcSpacing.xs,
              runSpacing: 0,
              children: [
                KcStatusText(
                  label: item.availabilityLabel,
                  tone: item.isOrderable
                      ? KcStatusTone.success
                      : KcStatusTone.neutral,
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

class _ComposerBar extends StatelessWidget {
  const _ComposerBar({
    required this.controller,
    required this.isSending,
    required this.onSend,
  });

  final TextEditingController controller;
  final bool isSending;
  final VoidCallback onSend;

  @override
  Widget build(BuildContext context) {
    final colors = Theme.of(context).colorScheme;

    return Container(
      decoration: BoxDecoration(
        color: colors.surface,
        border: Border(top: BorderSide(color: colors.outlineVariant)),
      ),
      padding: const EdgeInsets.fromLTRB(
        KcSpacing.pageHorizontal,
        KcSpacing.xs,
        KcSpacing.xs,
        KcSpacing.xs,
      ),
      child: Row(
        children: [
          Expanded(
            child: TextField(
              controller: controller,
              enabled: true,
              minLines: 1,
              maxLines: 3,
              textInputAction: TextInputAction.send,
              onSubmitted: (_) => onSend(),
              decoration: const InputDecoration(
                hintText: 'Tanya rekomendasi menu atau budget...',
              ),
            ),
          ),
          const SizedBox(width: KcSpacing.xs),
          IconButton.filled(
            onPressed: isSending ? null : onSend,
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
    );
  }
}
