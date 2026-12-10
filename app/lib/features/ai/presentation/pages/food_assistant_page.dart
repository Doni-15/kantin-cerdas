import 'dart:async';

import 'package:flutter/material.dart';

import 'package:kantin_cerdas/features/ai/application/ai_state.dart';
import 'package:kantin_cerdas/features/ai/presentation/widgets/bow_wow_chat_widgets.dart';
import 'package:kantin_cerdas/features/ai/presentation/widgets/conversation_history_panel.dart';
import 'package:kantin_cerdas/shared/widgets/kc_confirm_sheet.dart';
import 'package:kantin_cerdas/shared/widgets/kc_loading_state.dart';
import 'package:kantin_cerdas/theme/kc_theme_exports.dart';

/// Breakpoint responsif untuk transisi mobile left Drawer ke persistent Sidebar.
const double kcBowWowWideLayoutBreakpoint = 840;

/// Lebar default persistent left Sidebar pada layar lebar `>= 840dp`.
const double kcBowWowSidebarWidth = 288;

/// Halaman `UI-AI-001` — Asisten AI Bow Wow dengan manajemen multi-percakapan dan rekomendasi menu.
///
/// Tata letak responsif:
/// - Mobile (`< 840dp`): AppBar (Kembali + identitas Bow Wow dan judul aktif + tombol
///   Riwayat + Percakapan Baru) serta left `Drawer` tanpa edge swipe.
/// - Layar lebar (`>= 840dp`): persistent left Sidebar (`288dp`) berdampingan dengan area chat
///   (tombol Riwayat mobile disembunyikan; Kembali dan Percakapan Baru tetap tersedia).
/// - Mendukung paginasi pesan historis dengan preservasi posisi scroll.
class FoodAssistantPage extends StatefulWidget {
  const FoodAssistantPage({
    super.key,
    required this.aiState,
    required this.onSendMessage,
    required this.onOpenMenuDetail,
    this.onOpenCatalogSearch,
    this.onClearHistory,
    this.onSendWithAdmission,
    this.onNewChat,
    this.onSelectConversation,
    this.onRenameConversation,
    this.onDeleteConversation,
    this.onSearchConversations,
    this.onLoadMoreConversations,
    this.onRefreshConversations,
    this.onLoadOlderMessages,
    this.onRetryOpenConversation,
    this.clock,
  });

  final AiAssistantState aiState;
  final Future<bool> Function(String text) onSendMessage;
  final ValueChanged<AiMenuRecommendationDto> onOpenMenuDetail;
  final VoidCallback? onOpenCatalogSearch;
  final VoidCallback? onClearHistory;
  final Future<bool> Function(String, VoidCallback)? onSendWithAdmission;

  // Callback manajemen multi-percakapan (dihubungkan dari `ai_routes.dart`).
  final VoidCallback? onNewChat;
  final ValueChanged<String>? onSelectConversation;
  final Future<String?> Function(String conversationId, String newTitle)?
  onRenameConversation;
  final Future<bool> Function(String conversationId)? onDeleteConversation;
  final ValueChanged<String>? onSearchConversations;
  final VoidCallback? onLoadMoreConversations;
  final VoidCallback? onRefreshConversations;
  final Future<bool> Function()? onLoadOlderMessages;
  final VoidCallback? onRetryOpenConversation;
  final DateTime Function()? clock;

  static const List<String> quickSuggestions = <String>[
    'Rekomendasi makan siang di bawah Rp15.000',
    'Minuman segar yang tersedia sekarang',
    'Kantin mana saja yang sedang buka?',
    'Bantu hitung paket makan dan minum budget Rp20.000',
  ];

  bool get hasMultiConversationHistory =>
      onNewChat != null &&
      onSelectConversation != null &&
      onRenameConversation != null &&
      onDeleteConversation != null &&
      onSearchConversations != null &&
      onLoadMoreConversations != null &&
      onRefreshConversations != null;

  @override
  State<FoodAssistantPage> createState() => _FoodAssistantPageState();
}

class _FoodAssistantPageState extends State<FoodAssistantPage> {
  final _scaffoldKey = GlobalKey<ScaffoldState>();
  final _inputController = TextEditingController();
  final _scrollController = ScrollController();

  final Map<String, String> _failedDraftBySlot = <String, String>{};
  final Set<String> _submittingSlots = <String>{};
  bool _isConfirmingClear = false;
  bool _loadingOlderLocal = false;

  @override
  void initState() {
    super.initState();
    _scrollController.addListener(_handleScrollForOlderMessages);
  }

  @override
  void dispose() {
    _scrollController.removeListener(_handleScrollForOlderMessages);
    _inputController.dispose();
    _scrollController.dispose();
    super.dispose();
  }

  bool get _isActiveSlotSubmitting =>
      _submittingSlots.contains(widget.aiState.activeSlotKey);

  String? get _activeFailedDraft =>
      _failedDraftBySlot[widget.aiState.activeSlotKey];

  void _handleScrollForOlderMessages() {
    if (!_scrollController.hasClients) return;
    if (_scrollController.position.pixels <= 80 &&
        widget.aiState.hasMoreOlderMessages &&
        !widget.aiState.isLoadingOlderMessages &&
        !_loadingOlderLocal &&
        widget.onLoadOlderMessages != null) {
      unawaited(_triggerLoadOlderMessages());
    }
  }

  /// Memuat pesan lebih lama sambil menjaga posisi scroll pengguna tetap stabil.
  Future<void> _triggerLoadOlderMessages() async {
    final loadOlder = widget.onLoadOlderMessages;
    if (loadOlder == null ||
        _loadingOlderLocal ||
        widget.aiState.isLoadingOlderMessages ||
        !widget.aiState.hasMoreOlderMessages) {
      return;
    }

    final hasClients = _scrollController.hasClients;
    final beforeMaxExtent = hasClients
        ? _scrollController.position.maxScrollExtent
        : 0.0;
    final beforePixels = hasClients ? _scrollController.position.pixels : 0.0;

    setState(() => _loadingOlderLocal = true);
    var loaded = false;
    try {
      loaded = await loadOlder();
    } finally {
      if (mounted) {
        setState(() => _loadingOlderLocal = false);
      }
    }

    if (loaded && mounted) {
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (!mounted || !_scrollController.hasClients) return;
        final afterMaxExtent = _scrollController.position.maxScrollExtent;
        final delta = afterMaxExtent - beforeMaxExtent;
        if (delta > 0) {
          final target = (beforePixels + delta).clamp(
            0.0,
            _scrollController.position.maxScrollExtent,
          );
          _scrollController.jumpTo(target);
        }
      });
    }
  }

  Future<void> _submit([String? presetText]) async {
    final slotKey = widget.aiState.activeSlotKey;
    if (_submittingSlots.contains(slotKey) || !widget.aiState.canSendMessage) {
      return;
    }
    final text = (presetText ?? _inputController.text).trim();
    if (text.isEmpty) return;

    final original = _inputController.text;
    var accepted = false;
    setState(() => _submittingSlots.add(slotKey));

    void admit() {
      if (!mounted || accepted) return;
      accepted = true;
      if (presetText == null &&
          widget.aiState.activeSlotKey == slotKey &&
          _inputController.text == original) {
        _inputController.clear();
      }
      if (widget.aiState.activeSlotKey == slotKey) {
        _scrollToBottom();
      }
    }

    var sent = false;
    try {
      sent = widget.onSendWithAdmission != null
          ? await widget.onSendWithAdmission!(text, admit)
          : await widget.onSendMessage(text);
    } catch (_) {
      sent = false;
    }
    if (!mounted) return;
    if (sent && !accepted) admit();
    if (!sent &&
        accepted &&
        presetText == null &&
        widget.aiState.activeSlotKey == slotKey &&
        _inputController.text.isEmpty) {
      _inputController.text = original;
    }
    setState(() {
      _submittingSlots.remove(slotKey);
      if (sent) {
        _failedDraftBySlot.remove(slotKey);
      } else {
        _failedDraftBySlot[slotKey] = text;
      }
    });
    if (widget.aiState.activeSlotKey == slotKey) {
      _scrollToBottom();
    }
  }

  Future<void> _retryFailed() async {
    final text = _activeFailedDraft;
    if (text == null ||
        _isActiveSlotSubmitting ||
        !widget.aiState.canSendMessage) {
      return;
    }
    await _submit(_inputController.text.trim() == text ? null : text);
  }

  void _handleNewChat({bool closeDrawer = false}) {
    if (closeDrawer && (_scaffoldKey.currentState?.isDrawerOpen ?? false)) {
      Navigator.of(context).pop();
    }
    _inputController.clear();
    widget.onNewChat?.call();
  }

  void _handleSelectConversation(String id, {bool closeDrawer = false}) {
    if (closeDrawer && (_scaffoldKey.currentState?.isDrawerOpen ?? false)) {
      Navigator.of(context).pop();
    }
    widget.onSelectConversation?.call(id);
  }

  Future<void> _confirmLegacyClearHistory() async {
    final clear = widget.onClearHistory;
    if (clear == null ||
        _isActiveSlotSubmitting ||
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
            'Percakapan Bow Wow akan dihapus dari server dan perangkat ini. Kuota token yang telah terpakai hari ini tidak berubah.',
        confirmLabel: 'Hapus',
        cancelLabel: 'Batal',
        isDestructive: true,
      );
      if (confirmed == true && mounted && !widget.aiState.isSending) {
        setState(() => _failedDraftBySlot.remove(widget.aiState.activeSlotKey));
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
    return LayoutBuilder(
      builder: (context, constraints) {
        final hasHistory = widget.hasMultiConversationHistory;
        final isWide =
            hasHistory && constraints.maxWidth >= kcBowWowWideLayoutBreakpoint;

        final mainChatPane = _buildMainChatPane(
          context: context,
          showMobileHistoryButton: hasHistory && !isWide,
        );

        if (isWide) {
          return Scaffold(
            key: _scaffoldKey,
            backgroundColor: Theme.of(context).colorScheme.surface,
            resizeToAvoidBottomInset: true,
            body: Row(
              children: [
                SizedBox(
                  width: kcBowWowSidebarWidth,
                  child: ConversationHistoryPanel(
                    aiState: widget.aiState,
                    onNewChat: () => _handleNewChat(closeDrawer: false),
                    onSelectConversation: (id) =>
                        _handleSelectConversation(id, closeDrawer: false),
                    onRenameConversation: widget.onRenameConversation!,
                    onDeleteConversation: widget.onDeleteConversation!,
                    onSearchConversations: widget.onSearchConversations!,
                    onLoadMoreConversations: widget.onLoadMoreConversations!,
                    onRefreshConversations: widget.onRefreshConversations!,
                    clock: widget.clock,
                  ),
                ),
                const VerticalDivider(width: 1, thickness: 1),
                Expanded(child: mainChatPane),
              ],
            ),
          );
        }

        return Scaffold(
          key: _scaffoldKey,
          backgroundColor: Theme.of(context).colorScheme.surface,
          resizeToAvoidBottomInset: true,
          drawerEnableOpenDragGesture: false,
          drawer: hasHistory
              ? Drawer(
                  child: ConversationHistoryPanel(
                    aiState: widget.aiState,
                    onNewChat: () => _handleNewChat(closeDrawer: true),
                    onSelectConversation: (id) =>
                        _handleSelectConversation(id, closeDrawer: true),
                    onRenameConversation: widget.onRenameConversation!,
                    onDeleteConversation: widget.onDeleteConversation!,
                    onSearchConversations: widget.onSearchConversations!,
                    onLoadMoreConversations: widget.onLoadMoreConversations!,
                    onRefreshConversations: widget.onRefreshConversations!,
                    onClose: () => Navigator.of(context).pop(),
                    clock: widget.clock,
                  ),
                )
              : null,
          appBar: _buildAppBar(
            context: context,
            showMobileHistoryButton: hasHistory,
          ),
          body: _buildChatBody(context),
        );
      },
    );
  }

  Widget _buildMainChatPane({
    required BuildContext context,
    required bool showMobileHistoryButton,
  }) {
    return Column(
      children: [
        _buildAppBar(
          context: context,
          showMobileHistoryButton: showMobileHistoryButton,
        ),
        Expanded(child: _buildChatBody(context)),
      ],
    );
  }

  PreferredSizeWidget _buildAppBar({
    required BuildContext context,
    required bool showMobileHistoryButton,
  }) {
    final theme = Theme.of(context);
    final textTheme = theme.textTheme;
    final state = widget.aiState;
    final canPop = Navigator.of(context).canPop();
    final activeTitle = state.activeConversationTitle?.trim();
    final subtitleText = (activeTitle != null && activeTitle.isNotEmpty)
        ? activeTitle
        : 'Asisten Kantin Cerdas';

    return AppBar(
      automaticallyImplyLeading: false,
      leading: canPop ? const BackButton() : null,
      titleSpacing: canPop ? 0 : KcSpacing.md,
      toolbarHeight: MediaQuery.textScalerOf(context).scale(16) > 21 ? 88 : 56,
      title: LayoutBuilder(
        builder: (context, constraints) {
          final showSubtitle = constraints.maxWidth >= 150;
          return Row(
            children: [
              Icon(
                Icons.smart_toy_rounded,
                size: 22,
                color: theme.colorScheme.primary,
              ),
              const SizedBox(width: KcSpacing.xs),
              Expanded(
                child: Column(
                  mainAxisSize: MainAxisSize.min,
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      'Bow Wow',
                      style: textTheme.titleLarge,
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                    ),
                    if (showSubtitle)
                      Tooltip(
                        message: subtitleText,
                        child: Text(
                          subtitleText,
                          style: textTheme.bodySmall?.copyWith(
                            color: theme.colorScheme.onSurfaceVariant,
                          ),
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                        ),
                      ),
                  ],
                ),
              ),
            ],
          );
        },
      ),
      actions: [
        if (showMobileHistoryButton)
          IconButton(
            onPressed: () {
              widget.onRefreshConversations?.call();
              _scaffoldKey.currentState?.openDrawer();
            },
            tooltip: 'Riwayat percakapan',
            constraints: const BoxConstraints(
              minWidth: KcSizes.minimumTouchTarget,
              minHeight: KcSizes.minimumTouchTarget,
            ),
            icon: const Icon(
              Icons.history_rounded,
              semanticLabel: 'Riwayat percakapan',
            ),
          ),
        if (widget.onNewChat != null)
          IconButton(
            onPressed: () => _handleNewChat(closeDrawer: false),
            tooltip: 'Percakapan baru',
            constraints: const BoxConstraints(
              minWidth: KcSizes.minimumTouchTarget,
              minHeight: KcSizes.minimumTouchTarget,
            ),
            icon: const Icon(
              Icons.add_comment_outlined,
              semanticLabel: 'Percakapan baru',
            ),
          ),
        if (!widget.hasMultiConversationHistory &&
            widget.onClearHistory != null &&
            state.messages.isNotEmpty)
          IconButton(
            onPressed: state.isSending || _isActiveSlotSubmitting
                ? null
                : _confirmLegacyClearHistory,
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
    );
  }

  Widget _buildChatBody(BuildContext context) {
    final theme = Theme.of(context);
    final colors = theme.colorScheme;
    final textTheme = theme.textTheme;
    final state = widget.aiState;
    final quota = state.verifiedQuota;
    final isSendingHere = state.isSending || _isActiveSlotSubmitting;
    final canSend = state.canSendMessage && !_isActiveSlotSubmitting;

    final nowUtc = (widget.clock ?? DateTime.now)().toUtc();

    return SafeArea(
      top: false,
      child: LayoutBuilder(
        builder: (context, constraints) {
          // Pada viewport sempit (mis. layar kecil dengan keyboard terbuka atau landscape),
          // tempatkan banner di dalam area scroll agar tidak terjadi overflow vertikal.
          final pinTopBanners = constraints.maxHeight >= 360;
          final extraHorizontal = constraints.maxWidth > kcBowWowMaxContentWidth
              ? (constraints.maxWidth - kcBowWowMaxContentWidth) / 2
              : 0.0;
          final horizontalPadding = KcSpacing.pageHorizontal + extraHorizontal;
          return Column(
            children: [
              if (pinTopBanners && quota != null)
                BowWowQuotaStrip(quota: quota),
              if (pinTopBanners && state.showUnavailableBanner)
                BowWowUnavailableBanner(
                  state: state,
                  onOpenCatalogSearch: widget.onOpenCatalogSearch,
                ),
              if (pinTopBanners &&
                  state.isShowingOfflineCache &&
                  state.messages.isNotEmpty)
                BowWowOfflineCacheBanner(
                  onRefresh: widget.onRetryOpenConversation,
                ),
              Expanded(
                child: state.isLoadingMessages && state.messages.isEmpty
                    ? const KcLoadingState(message: 'Memuat percakapan...')
                    : ListView(
                        controller: _scrollController,
                        padding: EdgeInsets.fromLTRB(
                          horizontalPadding,
                          KcSpacing.pageHorizontal,
                          horizontalPadding,
                          KcSpacing.pageHorizontal,
                        ),
                        children: [
                          if (!pinTopBanners && quota != null) ...[
                            BowWowQuotaStrip(quota: quota),
                            const SizedBox(height: KcSpacing.xs),
                          ],
                          if (!pinTopBanners &&
                              state.showUnavailableBanner) ...[
                            BowWowUnavailableBanner(
                              state: state,
                              onOpenCatalogSearch: widget.onOpenCatalogSearch,
                            ),
                            const SizedBox(height: KcSpacing.xs),
                          ],
                          if (!pinTopBanners &&
                              state.isShowingOfflineCache &&
                              state.messages.isNotEmpty) ...[
                            BowWowOfflineCacheBanner(
                              onRefresh: widget.onRetryOpenConversation,
                            ),
                            const SizedBox(height: KcSpacing.xs),
                          ],
                          if (state.hasMoreOlderMessages &&
                              widget.onLoadOlderMessages != null)
                            Center(
                              child: Padding(
                                padding: const EdgeInsets.only(
                                  bottom: KcSpacing.sm,
                                ),
                                child:
                                    state.isLoadingOlderMessages ||
                                        _loadingOlderLocal
                                    ? const Row(
                                        mainAxisSize: MainAxisSize.min,
                                        children: [
                                          SizedBox(
                                            width: 16,
                                            height: 16,
                                            child: CircularProgressIndicator(
                                              strokeWidth: 2,
                                            ),
                                          ),
                                          SizedBox(width: KcSpacing.xs),
                                          Flexible(
                                            child: Text(
                                              'Memuat pesan sebelumnya...',
                                            ),
                                          ),
                                        ],
                                      )
                                    : TextButton.icon(
                                        onPressed: _triggerLoadOlderMessages,
                                        icon: const Icon(
                                          Icons.expand_less_rounded,
                                          size: 18,
                                        ),
                                        label: const Text(
                                          'Muat pesan sebelumnya',
                                        ),
                                      ),
                              ),
                            ),
                          if (state.messagesErrorMessage != null &&
                              state.messages.isEmpty) ...[
                            Container(
                              padding: const EdgeInsets.all(KcSpacing.sm),
                              decoration: BoxDecoration(
                                color: colors.errorContainer,
                                borderRadius: BorderRadius.circular(
                                  KcRadius.control,
                                ),
                              ),
                              child: Column(
                                crossAxisAlignment: CrossAxisAlignment.start,
                                children: [
                                  Text(
                                    state.messagesErrorMessage!,
                                    style: textTheme.bodyMedium?.copyWith(
                                      color: colors.onErrorContainer,
                                    ),
                                  ),
                                  if (widget.onRetryOpenConversation !=
                                      null) ...[
                                    const SizedBox(height: KcSpacing.xs),
                                    TextButton(
                                      onPressed: widget.onRetryOpenConversation,
                                      child: const Text('Coba lagi'),
                                    ),
                                  ],
                                ],
                              ),
                            ),
                          ] else if (state.messages.isEmpty)
                            BowWowEmptyChatState(
                              suggestions: FoodAssistantPage.quickSuggestions,
                              canSend: canSend,
                              onSelectSuggestion: _submit,
                            )
                          else
                            for (final message in state.messages) ...[
                              BowWowChatBubble(
                                key: ValueKey(message.id),
                                message: message,
                                isHistoricalSnapshot:
                                    message.isHistoricalSnapshot ||
                                    nowUtc
                                            .difference(
                                              message.createdAt.toUtc(),
                                            )
                                            .abs() >=
                                        const Duration(minutes: 5),
                                onOpenMenuDetail: widget.onOpenMenuDetail,
                              ),
                              const SizedBox(height: KcSpacing.md),
                            ],
                          if (isSendingHere)
                            const Align(
                              alignment: Alignment.centerLeft,
                              child: Padding(
                                padding: EdgeInsets.symmetric(
                                  vertical: KcSpacing.xs,
                                ),
                                child: Row(
                                  mainAxisSize: MainAxisSize.min,
                                  children: [
                                    SizedBox(
                                      width: 16,
                                      height: 16,
                                      child: CircularProgressIndicator(
                                        strokeWidth: 2,
                                      ),
                                    ),
                                    SizedBox(width: 8),
                                    Flexible(
                                      child: Text(
                                        'Bow Wow sedang menyiapkan jawaban...',
                                      ),
                                    ),
                                  ],
                                ),
                              ),
                            ),
                          if (_activeFailedDraft != null &&
                              state.lastErrorRetryable &&
                              canSend)
                            Align(
                              alignment: Alignment.centerLeft,
                              child: TextButton(
                                onPressed: _retryFailed,
                                child: const Text('Coba lagi'),
                              ),
                            ),
                          if (state.errorMessage != null &&
                              state.errorMessage!.trim().isNotEmpty) ...[
                            const SizedBox(height: KcSpacing.xs),
                            Container(
                              padding: const EdgeInsets.all(KcSpacing.sm),
                              decoration: BoxDecoration(
                                color: colors.errorContainer,
                                borderRadius: BorderRadius.circular(
                                  KcRadius.control,
                                ),
                              ),
                              child: Column(
                                crossAxisAlignment: CrossAxisAlignment.start,
                                children: [
                                  Text(
                                    state.errorMessage!.trim(),
                                    style: textTheme.bodyMedium?.copyWith(
                                      color: colors.onErrorContainer,
                                    ),
                                  ),
                                  if (widget.onOpenCatalogSearch != null &&
                                      !state.showUnavailableBanner) ...[
                                    const SizedBox(height: KcSpacing.xs),
                                    TextButton(
                                      onPressed: widget.onOpenCatalogSearch,
                                      child: const Text(
                                        'Buka Pencarian Kantin',
                                      ),
                                    ),
                                  ],
                                ],
                              ),
                            ),
                          ],
                        ],
                      ),
              ),
              BowWowComposerBar(
                controller: _inputController,
                canSend: canSend,
                isSending: isSendingHere,
                hintText: state.isQuotaExhausted
                    ? 'Kuota harian habis'
                    : state.isUpgradeRequired
                    ? 'Perbarui aplikasi'
                    : state.isProviderUnavailable
                    ? 'Bow Wow tidak tersedia'
                    : 'Tanya Bow Wow...',
                onSend: _submit,
              ),
            ],
          );
        },
      ),
    );
  }
}
