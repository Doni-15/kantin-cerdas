import 'dart:async';
import 'dart:math';

import 'package:flutter_riverpod/flutter_riverpod.dart';

import 'package:kantin_cerdas/core/config/app_config.dart';
import 'package:kantin_cerdas/core/network/kc_api_exception.dart';
import 'package:kantin_cerdas/core/router/kc_role_router.dart';
import 'package:kantin_cerdas/core/session/kc_session_epoch.dart';
import 'package:kantin_cerdas/features/ai/application/ai_conversation_grouping.dart';
import 'package:kantin_cerdas/features/ai/application/ai_conversation_slot_tracker.dart';
import 'package:kantin_cerdas/features/ai/application/ai_quota_reconciler.dart';
import 'package:kantin_cerdas/features/ai/application/ai_state.dart';
import 'package:kantin_cerdas/features/ai/data/repositories/ai_repository.dart';
import 'package:kantin_cerdas/features/ai/data/storage/kc_ai_chat_storage.dart';
import 'package:kantin_cerdas/features/auth/application/auth_controller.dart';

String? _readBearer(Ref ref) =>
    ref.read(authControllerProvider).session?.accessToken;

String? _readAccountId(Ref ref) => ref.read(authControllerProvider).account?.id;

typedef _BowWowScope = ({
  String? account,
  String environment,
  String? role,
  bool ownerViewingCustomer,
  int epoch,
});

/// Controller Bow Wow AI Assistant (`UI-AI-001`, v2 Multi-Conversation).
///
/// Tanggung jawab terpisah (MC-005):
/// - Identitas slot draft/percakapan & paginasi pesan -> [AiConversationSlotTracker]
/// - Rekonsiliasi kuota global antar-percakapan -> [reconcileGlobalQuota]
/// - Validasi judul Unicode & grup tanggal WIB -> `ai_conversation_grouping.dart`
/// - Controller ini mengoordinasikan siklus hidup sesi, API, dan sinkronisasi state.
class AiAssistantController extends Notifier<AiAssistantState> {
  static final Random _random = Random.secure();
  static const int _conversationPageSize = 20;
  static const int _messagePageSize = 40;
  static const Duration _serverMessageRetention = Duration(days: 30);

  final AiConversationSlotTracker _tracker = AiConversationSlotTracker();

  int _seq = 0;
  int _statusReqSeq = 0;
  int _quotaSeq = 0;
  int _historyGen = 0;
  int _listReqSeq = 0;
  DateTime? _statusLoadedAt;
  Future<void>? _statusFlight;
  int? _statusFlightEpoch;
  int? _statusLoadedEpoch;
  DateTime? _conversationsLoadedAt;
  int? _conversationsLoadedEpoch;
  AiConversationCursorDto? _nextConversationsCursor;
  String? _hydratedAccountId;
  String? _hydratingAccountId;

  DateTime _now() => ref.read(aiStatusClockProvider)();

  String _jakartaDay(DateTime now) => now
      .toUtc()
      .add(const Duration(hours: 7))
      .toIso8601String()
      .substring(0, 10);

  @override
  AiAssistantState build() {
    ref.listen(
      authControllerProvider.select((s) => (s.account?.id, s.verifiedRole)),
      (prev, next) {
        if (prev != next) _resetForAccountOrEnvChange();
      },
    );
    ref.listen(kcAppConfigProvider.select((s) => s.apiBaseUrl), (prev, next) {
      if (prev != next) _resetForAccountOrEnvChange();
    });
    ref.listen(kcOwnerInCustomerModeProvider, (prev, next) {
      if (prev != next) {
        _tracker.clearAllPendingRetries();
        if (!next && ref.mounted) {
          _tracker.activeSlot.errorMessage = null;
          _tracker.activeSlot.lastErrorRetryable = false;
          _syncActiveSlotState();
        }
      }
    });
    _resetInternalCounters();
    return const AiAssistantState();
  }

  void _resetInternalCounters() {
    _statusReqSeq = 0;
    _quotaSeq = 0;
    _historyGen = 0;
    _listReqSeq = 0;
    _statusLoadedAt = null;
    _statusLoadedEpoch = null;
    _statusFlight = null;
    _statusFlightEpoch = null;
    _conversationsLoadedAt = null;
    _conversationsLoadedEpoch = null;
    _nextConversationsCursor = null;
    _hydratedAccountId = null;
    _hydratingAccountId = null;
    _tracker.reset();
  }

  void _resetForAccountOrEnvChange() {
    _resetInternalCounters();
    if (ref.mounted) {
      state = const AiAssistantState();
    }
  }

  /// Exposed for deterministic verification of idempotency key retention on retries.
  String? get pendingIdempotencyKey =>
      _tracker.activeSlot.pendingRetry?.idempotencyKey;

  /// Exposed for deterministic verification of stable draft/conversation slot identity (MC-002).
  String get activeSlotKey => _tracker.activeSlotKey;

  AiRepository get _repo => ref.read(aiRepositoryProvider);
  KcSessionEpoch get _epoch => ref.read(kcSessionEpochProvider);
  KcAiChatStorage get _storage => ref.read(kcAiChatStorageProvider);
  String get _envOrigin => ref.read(kcAppConfigProvider).apiBaseUrl;

  _BowWowScope get _scope => (
    account: _readAccountId(ref),
    environment: _envOrigin,
    role: ref.read(authControllerProvider).verifiedRole?.name,
    ownerViewingCustomer: ref.read(kcOwnerInCustomerModeProvider),
    epoch: _epoch.current,
  );

  bool _isEpochActive(int capturedEpoch, {String? expectedAccountId}) =>
      ref.mounted &&
      _epoch.isValid(capturedEpoch, expectedAccountId: expectedAccountId);

  String _nextId(String prefix) => '$prefix-${++_seq}';

  String _generateIdempotencyKey() {
    final tsHex = _now().toUtc().microsecondsSinceEpoch.toRadixString(16);
    final r1 = _random.nextInt(0x100000000).toRadixString(16).padLeft(8, '0');
    final r2 = _random.nextInt(0x100000000).toRadixString(16).padLeft(8, '0');
    return 'bw-$tsHex-$r1$r2';
  }

  void _syncActiveSlotState({
    AiQuotaSnapshotDto? verifiedQuota,
    bool updateQuota = false,
    AiStatusSnapshotDto? statusSnapshot,
    bool updateStatusSnapshot = false,
    bool? isUpgradeRequired,
    List<AiConversationSummaryDto>? conversations,
    bool? isLoadingConversations,
    bool? isLoadingMoreConversations,
    bool? hasMoreConversations,
    int? totalConversationsCount,
    String? searchQuery,
    Object? conversationsErrorMessage = _keepValue,
    Set<String>? mutatingConversationIds,
  }) {
    if (!ref.mounted) return;
    final active = _tracker.activeSlot;
    state = state.copyWith(
      activeSlotKey: active.slotKey,
      conversationId: active.conversationId,
      activeConversationTitle: active.title,
      messages: List<AiChatMessage>.unmodifiable(active.messages),
      isSending: active.isSending,
      isLoadingMessages: active.isLoadingMessages,
      isLoadingOlderMessages: active.isLoadingOlderMessages,
      hasMoreOlderMessages: active.hasMoreOlderMessages,
      isShowingOfflineCache: active.isShowingOfflineCache,
      errorMessage: active.errorMessage,
      lastErrorRetryable: active.lastErrorRetryable,
      messagesErrorMessage: active.messagesErrorMessage,
      verifiedQuota: updateQuota ? verifiedQuota : state.verifiedQuota,
      statusSnapshot: updateStatusSnapshot
          ? statusSnapshot
          : state.statusSnapshot,
      isUpgradeRequired: isUpgradeRequired ?? state.isUpgradeRequired,
      conversations: conversations ?? state.conversations,
      isLoadingConversations:
          isLoadingConversations ?? state.isLoadingConversations,
      isLoadingMoreConversations:
          isLoadingMoreConversations ?? state.isLoadingMoreConversations,
      hasMoreConversations: hasMoreConversations ?? state.hasMoreConversations,
      totalConversationsCount:
          totalConversationsCount ?? state.totalConversationsCount,
      searchQuery: searchQuery ?? state.searchQuery,
      conversationsErrorMessage: identical(
        conversationsErrorMessage,
        _keepValue,
      )
          ? state.conversationsErrorMessage
          : conversationsErrorMessage as String?,
      inFlightConversationIds: _tracker.inFlightConversationIds,
      mutatingConversationIds:
          mutatingConversationIds ?? state.mutatingConversationIds,
    );
  }

  // ===========================================================================
  // Local Cache Hydration & Server Reconciliation (MC-004, CHAT-017, CHAT-030)
  // ===========================================================================

  /// Memulihkan riwayat percakapan lokal untuk [accountId] tanpa mengirim ulang
  /// pesan ke backend dan tanpa memalsukan `verifiedQuota`.
  Future<void> restoreHistoryForAccount(String accountId) async {
    final cleanId = accountId.trim();
    if (cleanId.isEmpty ||
        _epoch.isTerminating ||
        _hydratedAccountId == cleanId ||
        _hydratingAccountId == cleanId) {
      return;
    }
    final capturedEpoch = _epoch.current;
    final capturedGen = _historyGen;
    _hydratingAccountId = cleanId;
    try {
      final stored = await _storage.readHistory(
        envOrigin: _envOrigin,
        accountId: cleanId,
      );
      if (!_isEpochActive(capturedEpoch) || capturedGen != _historyGen) return;
      final currentAccountId = _readAccountId(ref);
      if (currentAccountId != null && currentAccountId != cleanId) return;
      _hydratedAccountId = cleanId;
      final active = _tracker.activeSlot;
      if (active.messages.isEmpty &&
          !active.isSending &&
          stored.messages.isNotEmpty) {
        final nowUtc = _now().toUtc();
        final valid = stored.messages
            .where((m) => !m.isExpiredAt(nowUtc))
            .toList();
        if (valid.isEmpty) {
          await _storage.clearAccount(envOrigin: _envOrigin, accountId: cleanId);
          return;
        }
        if (valid.length > _seq) _seq = valid.length;
        final storedConvId = stored.conversationId?.trim();
        if (storedConvId != null &&
            storedConvId.isNotEmpty &&
            !_tracker.isDeleted(storedConvId)) {
          final slot = _tracker.ensureConversationSlot(
            storedConvId,
            title: stored.conversationTitle,
          );
          slot.messages = valid;
          slot.isHydratedFromServer = false;
          slot.isShowingOfflineCache = true;
          _tracker.selectSlot(storedConvId);
        } else {
          active.messages = valid;
          active.isHydratedFromServer = false;
          active.isShowingOfflineCache = true;
        }
        _syncActiveSlotState();
      }
    } finally {
      if (_hydratingAccountId == cleanId) {
        _hydratingAccountId = null;
      }
    }
  }

  Future<void> _persistActiveSlot(
    int capturedEpoch,
    String? accountId,
    AiConversationSlot slot,
  ) async {
    final cleanId = (accountId ?? _readAccountId(ref) ?? _hydratedAccountId)
        ?.trim();
    if (cleanId == null || cleanId.isEmpty) return;
    if (!_isEpochActive(capturedEpoch)) return;
    final currentAccountId = _readAccountId(ref);
    if (currentAccountId != null && currentAccountId != cleanId) return;
    if (slot.conversationId != null && _tracker.isDeleted(slot.conversationId)) {
      return;
    }
    final snapshot = List<AiChatMessage>.of(slot.messages);
    await _storage.writeHistory(
      envOrigin: _envOrigin,
      accountId: cleanId,
      conversationId: slot.conversationId,
      conversationTitle: slot.title,
      messages: snapshot,
    );
  }

  // ===========================================================================
  // Authoritative Status & Global Quota Reconciliation (MC-003)
  // ===========================================================================

  Future<void> ensureStatusLoaded({
    Duration staleAfter = const Duration(seconds: 60),
    String? bearerToken,
  }) async {
    if (_statusFlight != null && _statusFlightEpoch == _epoch.current) {
      await _statusFlight;
      return;
    }
    final loadedAt = _statusLoadedAt;
    final now = _now();
    if (loadedAt != null &&
        _statusLoadedEpoch == _epoch.current &&
        !now.isBefore(loadedAt) &&
        state.statusSnapshot != null &&
        state.errorMessage == null &&
        state.verifiedQuota?.jakartaDate == _jakartaDay(now) &&
        now.difference(loadedAt) < staleAfter) {
      return;
    }
    await loadStatus(bearerToken: bearerToken);
  }

  Future<void> loadStatus({String? bearerToken, bool preserveError = false}) {
    if (_statusFlight != null && _statusFlightEpoch == _epoch.current) {
      return _statusFlight!;
    }
    final captured = _epoch.current;
    late final Future<void> flight;
    flight =
        _loadStatusOnce(
          bearerToken: bearerToken,
          preserveError: preserveError,
        ).whenComplete(() {
          if (identical(_statusFlight, flight)) {
            _statusFlight = null;
            _statusFlightEpoch = null;
          }
        });
    _statusFlight = flight;
    _statusFlightEpoch = captured;
    return flight;
  }

  Future<void> _loadStatusOnce({
    String? bearerToken,
    required bool preserveError,
  }) async {
    if (_epoch.isTerminating) return;
    final token = bearerToken ?? _readBearer(ref);
    if (token == null || token.isEmpty) return;
    final capturedEpoch = _epoch.current;
    final reqId = ++_statusReqSeq;
    final capturedQuotaSeq = _quotaSeq;
    if (!preserveError) {
      _tracker.activeSlot.errorMessage = null;
    }
    state = state.copyWith(
      isLoadingStatus: true,
      errorMessage: preserveError ? state.errorMessage : null,
    );
    try {
      final status = await _repo.getStatus(bearerToken: token);
      if (!_isEpochActive(capturedEpoch) || reqId != _statusReqSeq) return;
      _statusLoadedAt = _now();
      _statusLoadedEpoch = capturedEpoch;
      final nextQuota = _quotaSeq == capturedQuotaSeq
          ? reconcileGlobalQuota(
              current: state.verifiedQuota,
              incoming: status.quota,
              fromAuthoritativeStatus: true,
            ).quota
          : state.verifiedQuota;
      state = state.copyWith(
        statusSnapshot: status,
        verifiedQuota: nextQuota,
        isLoadingStatus: false,
      );
    } on KcApiException catch (error) {
      if (!_isEpochActive(capturedEpoch) || reqId != _statusReqSeq) return;
      if (!preserveError) {
        _tracker.activeSlot.errorMessage = error.safeUserMessage;
      }
      state = state.copyWith(
        isLoadingStatus: false,
        errorMessage: preserveError
            ? state.errorMessage
            : error.safeUserMessage,
      );
    } catch (_) {
      if (!_isEpochActive(capturedEpoch) || reqId != _statusReqSeq) return;
      if (!preserveError) {
        _tracker.activeSlot.errorMessage = 'Gagal memuat status Bow Wow.';
      }
      state = state.copyWith(
        isLoadingStatus: false,
        errorMessage: preserveError
            ? state.errorMessage
            : 'Gagal memuat status Bow Wow.',
      );
    }
  }

  Future<void> _refreshAfterUncertain(
    int epoch,
    String? account,
    String token,
  ) async {
    _statusLoadedAt = null;
    _quotaSeq++;
    final pending = _statusFlight;
    if (pending != null) await pending;
    if (!_isEpochActive(epoch, expectedAccountId: account)) return;
    await loadStatus(bearerToken: token, preserveError: true);
  }

  // ===========================================================================
  // Conversation History List, Search & Pagination (CHAT-014, 015, 032, MC-004)
  // ===========================================================================

  Future<void> ensureConversationsLoaded({
    Duration staleAfter = const Duration(seconds: 30),
    String? bearerToken,
  }) async {
    final loadedAt = _conversationsLoadedAt;
    final now = _now();
    if (loadedAt != null &&
        _conversationsLoadedEpoch == _epoch.current &&
        !now.isBefore(loadedAt) &&
        state.conversationsErrorMessage == null &&
        state.searchQuery.isEmpty &&
        now.difference(loadedAt) < staleAfter) {
      return;
    }
    await loadConversations(
      query: state.searchQuery,
      reset: true,
      bearerToken: bearerToken,
    );
  }

  Future<void> searchConversations(String query, {String? bearerToken}) =>
      loadConversations(query: query, reset: true, bearerToken: bearerToken);

  Future<void> loadConversations({
    String? query,
    bool reset = true,
    String? bearerToken,
  }) async {
    if (_epoch.isTerminating) return;
    final token = bearerToken ?? _readBearer(ref);
    if (token == null || token.isEmpty) return;

    final effectiveQuery = (query ?? state.searchQuery).trim();
    if (!reset &&
        (state.isLoadingMoreConversations ||
            !state.hasMoreConversations ||
            _nextConversationsCursor == null)) {
      return;
    }

    final capturedEpoch = _epoch.current;
    final accountId = _readAccountId(ref);
    final reqSeq = ++_listReqSeq;

    if (reset) {
      _nextConversationsCursor = null;
      state = state.copyWith(
        searchQuery: effectiveQuery,
        isLoadingConversations: true,
        isLoadingMoreConversations: false,
        conversationsErrorMessage: null,
      );
    } else {
      state = state.copyWith(
        isLoadingMoreConversations: true,
        conversationsErrorMessage: null,
      );
    }

    try {
      final cursor = reset ? null : _nextConversationsCursor;
      final page = await _repo.listConversations(
        bearerToken: token,
        query: effectiveQuery.isEmpty ? null : effectiveQuery,
        limit: _conversationPageSize,
        beforeUpdatedAt: cursor?.updatedAt,
        beforeId: cursor?.id,
      );
      if (!_isEpochActive(capturedEpoch) || reqSeq != _listReqSeq) return;

      // Filter out any conversations deleted locally while request was in flight (MC-004).
      final freshItems = page.conversations
          .where((c) => !_tracker.isDeleted(c.id))
          .toList();

      if (!page.isAuthoritative) {
        // Non-authoritative stub response (no `conversations` key): finish quietly without wiping active state.
        state = state.copyWith(
          isLoadingConversations: false,
          isLoadingMoreConversations: false,
        );
        return;
      }

      final List<AiConversationSummaryDto> merged;
      if (reset) {
        merged = freshItems;
      } else {
        final seenIds = <String>{for (final c in state.conversations) c.id};
        merged = [
          ...state.conversations,
          for (final c in freshItems)
            if (seenIds.add(c.id)) c,
        ];
      }

      _nextConversationsCursor = page.hasMore ? page.nextCursor : null;
      if (reset && effectiveQuery.isEmpty) {
        _conversationsLoadedAt = _now();
        _conversationsLoadedEpoch = capturedEpoch;
      }

      // Sync active title if active conversation appears in the server list.
      final active = _tracker.activeSlot;
      if (active.conversationId != null) {
        for (final item in merged) {
          if (item.id == active.conversationId &&
              item.title != null &&
              item.title!.trim().isNotEmpty) {
            active.title = item.title!.trim();
            break;
          }
        }
      }

      _syncActiveSlotState(
        conversations: List<AiConversationSummaryDto>.unmodifiable(merged),
        isLoadingConversations: false,
        isLoadingMoreConversations: false,
        hasMoreConversations: page.hasMore && _nextConversationsCursor != null,
        totalConversationsCount: page.totalCount,
        searchQuery: effectiveQuery,
        conversationsErrorMessage: null,
      );

      // Server-authoritative reconciliation for offline-cached active conversation (CHAT-030, MC-004).
      if (reset &&
          effectiveQuery.isEmpty &&
          active.conversationId != null &&
          active.isShowingOfflineCache &&
          !active.isHydratedFromServer &&
          !active.isSending) {
        final cachedId = active.conversationId!;
        final foundInFirstPage = merged.any((c) => c.id == cachedId);
        if (!foundInFirstPage && !page.hasMore) {
          await _evictUnavailableConversation(
            cachedId,
            capturedEpoch: capturedEpoch,
            accountId: accountId,
          );
        } else {
          unawaited(
            _reconcileCachedActiveConversation(
              cachedId,
              capturedEpoch: capturedEpoch,
              accountId: accountId,
              bearerToken: token,
            ),
          );
        }
      }
    } on KcApiException catch (error) {
      if (!_isEpochActive(capturedEpoch) || reqSeq != _listReqSeq) return;
      state = state.copyWith(
        isLoadingConversations: false,
        isLoadingMoreConversations: false,
        conversationsErrorMessage: error.safeUserMessage,
      );
    } catch (_) {
      if (!_isEpochActive(capturedEpoch) || reqSeq != _listReqSeq) return;
      state = state.copyWith(
        isLoadingConversations: false,
        isLoadingMoreConversations: false,
        conversationsErrorMessage: 'Gagal memuat riwayat percakapan.',
      );
    }
  }

  Future<void> loadMoreConversations({String? bearerToken}) =>
      loadConversations(reset: false, bearerToken: bearerToken);

  Future<void> _reconcileCachedActiveConversation(
    String conversationId, {
    required int capturedEpoch,
    required String? accountId,
    required String bearerToken,
  }) async {
    try {
      final page = await _repo.getConversationMessagesPage(
        bearerToken: bearerToken,
        conversationId: conversationId,
        limit: _messagePageSize,
      );
      if (!_isEpochActive(capturedEpoch) ||
          _tracker.isDeleted(conversationId)) {
        return;
      }
      final nowUtc = _now().toUtc();
      final retained = page.messages
          .where((m) => !m.isExpiredAt(nowUtc))
          .toList();
      if (retained.isEmpty) {
        await _evictUnavailableConversation(
          conversationId,
          capturedEpoch: capturedEpoch,
          accountId: accountId,
        );
        return;
      }
      _tracker.replaceWithServerLatestPage(
        conversationId,
        conversation: page.conversation,
        serverMessages: retained,
        hasMore: page.hasMore,
        nextCursor: page.nextCursor,
        nowUtc: nowUtc,
      );
      _syncActiveSlotState();
      final slot = _tracker.maybeSlot(conversationId);
      if (slot != null && _tracker.activeSlotKey == conversationId) {
        unawaited(_persistActiveSlot(capturedEpoch, accountId, slot));
      }
    } on KcApiException catch (error) {
      if (!_isEpochActive(capturedEpoch)) return;
      if (_isGoneConversationError(error)) {
        await _evictUnavailableConversation(
          conversationId,
          capturedEpoch: capturedEpoch,
          accountId: accountId,
        );
      }
      // Network/5xx errors keep offline cache intact without claiming server verification.
    } catch (_) {
      // Keep offline cache marked as offline when server cannot be reached.
    }
  }

  Future<void> _evictUnavailableConversation(
    String conversationId, {
    required int capturedEpoch,
    required String? accountId,
  }) async {
    if (!_isEpochActive(capturedEpoch)) return;
    _tracker.evictUnavailable(conversationId);
    final filtered = state.conversations
        .where((c) => c.id != conversationId)
        .toList();
    _syncActiveSlotState(
      conversations: List<AiConversationSummaryDto>.unmodifiable(filtered),
      totalConversationsCount: filtered.length < state.totalConversationsCount
          ? filtered.length
          : state.totalConversationsCount,
    );
    final cleanAccount = (accountId ?? _readAccountId(ref) ?? _hydratedAccountId)
        ?.trim();
    if (cleanAccount != null && cleanAccount.isNotEmpty) {
      await _storage.clearConversationIfMatches(
        envOrigin: _envOrigin,
        accountId: cleanAccount,
        conversationId: conversationId,
      );
    }
  }

  // ===========================================================================
  // New Chat, Open Conversation & Complete Message Pagination (MC-001, MC-002)
  // ===========================================================================

  /// Memulai percakapan kosong baru tanpa menghapus riwayat lama dan tanpa
  /// membuat record database kosong (CHAT-003, CHAT-031, MC-002).
  void startNewChat() {
    if (_epoch.isTerminating) return;
    _tracker.startNewDraft();
    _syncActiveSlotState();
  }

  /// Membuka percakapan tersimpan dari server tanpa memanggil Gemini dan tanpa
  /// mengurangi kuota token (CHAT-005, MC-001).
  Future<bool> openConversation(
    String conversationId, {
    String? bearerToken,
  }) async {
    final cleanId = conversationId.trim();
    if (cleanId.isEmpty || _epoch.isTerminating || _tracker.isDeleted(cleanId)) {
      return false;
    }

    String? knownTitle;
    for (final c in state.conversations) {
      if (c.id == cleanId) {
        knownTitle = c.title;
        break;
      }
    }

    final slot = _tracker.ensureConversationSlot(cleanId, title: knownTitle);
    _tracker.selectSlot(cleanId);
    final capturedEpoch = _epoch.current;
    final accountId = _readAccountId(ref);
    final capturedOpenSeq = ++slot.openSeq;

    final token = bearerToken ?? _readBearer(ref);
    if (token == null || token.isEmpty) {
      slot.isLoadingMessages = false;
      _syncActiveSlotState();
      return false;
    }

    slot.isLoadingMessages = true;
    slot.messagesErrorMessage = null;
    slot.errorMessage = null;
    _syncActiveSlotState();

    try {
      final page = await _repo.getConversationMessagesPage(
        bearerToken: token,
        conversationId: cleanId,
        limit: _messagePageSize,
      );
      if (!_isEpochActive(capturedEpoch) ||
          _tracker.isDeleted(cleanId) ||
          slot.openSeq != capturedOpenSeq) {
        return false;
      }

      final nowUtc = _now().toUtc();
      final retained = page.messages
          .where((m) => !m.isExpiredAt(nowUtc))
          .toList();
      if (retained.isEmpty) {
        await _evictUnavailableConversation(
          cleanId,
          capturedEpoch: capturedEpoch,
          accountId: accountId,
        );
        return false;
      }

      slot.isLoadingMessages = false;
      _tracker.replaceWithServerLatestPage(
        cleanId,
        conversation: page.conversation,
        serverMessages: retained,
        hasMore: page.hasMore,
        nextCursor: page.nextCursor,
        nowUtc: nowUtc,
      );

      final updatedList = _replaceConversationMetadataInPlace(
        state.conversations,
        page.conversation,
      );
      _syncActiveSlotState(conversations: updatedList);
      if (_tracker.activeSlotKey == cleanId) {
        unawaited(_persistActiveSlot(capturedEpoch, accountId, slot));
      }
      return true;
    } on KcApiException catch (error) {
      if (!_isEpochActive(capturedEpoch) || slot.openSeq != capturedOpenSeq) {
        return false;
      }
      slot.isLoadingMessages = false;
      if (_isGoneConversationError(error)) {
        await _evictUnavailableConversation(
          cleanId,
          capturedEpoch: capturedEpoch,
          accountId: accountId,
        );
        _tracker.activeSlot.errorMessage =
            'Percakapan ini sudah tidak tersedia atau telah kedaluwarsa.';
        _syncActiveSlotState();
        return false;
      }
      if (slot.messages.isNotEmpty) {
        slot.isShowingOfflineCache = true;
      }
      slot.messagesErrorMessage = error.safeUserMessage;
      _syncActiveSlotState();
      return false;
    } catch (_) {
      if (!_isEpochActive(capturedEpoch) || slot.openSeq != capturedOpenSeq) {
        return false;
      }
      slot.isLoadingMessages = false;
      if (slot.messages.isNotEmpty) {
        slot.isShowingOfflineCache = true;
      }
      slot.messagesErrorMessage = 'Gagal memuat pesan percakapan.';
      _syncActiveSlotState();
      return false;
    }
  }

  /// Memuat halaman pesan lebih lama untuk percakapan aktif (MC-001).
  /// Tidak memanggil Gemini dan tidak mengurangi kuota token.
  Future<bool> loadOlderMessages({String? bearerToken}) async {
    if (_epoch.isTerminating) return false;
    final slot = _tracker.activeSlot;
    final convId = slot.conversationId;
    final cursor = slot.olderMessagesCursor;
    if (convId == null ||
        convId.isEmpty ||
        !slot.hasMoreOlderMessages ||
        slot.isLoadingOlderMessages ||
        slot.isLoadingMessages ||
        cursor == null) {
      return false;
    }

    final token = bearerToken ?? _readBearer(ref);
    if (token == null || token.isEmpty) return false;

    final capturedEpoch = _epoch.current;
    final capturedOlderSeq = ++slot.olderSeq;
    slot.isLoadingOlderMessages = true;
    _syncActiveSlotState();

    try {
      final page = await _repo.getConversationMessagesPage(
        bearerToken: token,
        conversationId: convId,
        limit: _messagePageSize,
        beforeTurnIndex: cursor.beforeTurnIndex,
        beforeRole: cursor.beforeRole,
        beforeId: cursor.beforeId,
      );
      if (!_isEpochActive(capturedEpoch) ||
          _tracker.isDeleted(convId) ||
          slot.olderSeq != capturedOlderSeq) {
        return false;
      }

      slot.isLoadingOlderMessages = false;
      _tracker.prependOlderMessages(
        convId,
        page.messages,
        hasMore: page.hasMore,
        nextCursor: page.nextCursor,
        nowUtc: _now().toUtc(),
      );
      _syncActiveSlotState();
      return page.messages.isNotEmpty;
    } on KcApiException catch (error) {
      if (!_isEpochActive(capturedEpoch) || slot.olderSeq != capturedOlderSeq) {
        return false;
      }
      slot.isLoadingOlderMessages = false;
      if (_isGoneConversationError(error)) {
        await _evictUnavailableConversation(
          convId,
          capturedEpoch: capturedEpoch,
          accountId: _readAccountId(ref),
        );
        return false;
      }
      slot.errorMessage = error.safeUserMessage;
      _syncActiveSlotState();
      return false;
    } catch (_) {
      if (!_isEpochActive(capturedEpoch) || slot.olderSeq != capturedOlderSeq) {
        return false;
      }
      slot.isLoadingOlderMessages = false;
      slot.errorMessage = 'Gagal memuat pesan sebelumnya.';
      _syncActiveSlotState();
      return false;
    }
  }

  // ===========================================================================
  // Rename & Delete Conversations (CHAT-009..013, CHAT-024, Decision 1 & 3)
  // ===========================================================================

  /// Mengganti judul percakapan di server (tanpa mengubah `updated_at` dan tanpa kuota).
  /// Mengembalikan `null` jika berhasil, atau pesan error aman untuk ditampilkan di dialog.
  Future<String?> renameConversation(
    String conversationId,
    String rawTitle, {
    String? bearerToken,
  }) async {
    if (_epoch.isTerminating) return 'Sesi sedang berakhir.';
    final cleanId = conversationId.trim();
    if (cleanId.isEmpty || _tracker.isDeleted(cleanId)) {
      return 'Percakapan tidak ditemukan.';
    }
    final validationError = validateConversationTitle(rawTitle);
    if (validationError != null) return validationError;

    final token = bearerToken ?? _readBearer(ref);
    if (token == null || token.isEmpty) {
      return 'Silakan masuk terlebih dahulu.';
    }
    if (state.mutatingConversationIds.contains(cleanId)) {
      return 'Sedang memproses perubahan percakapan ini.';
    }

    final capturedEpoch = _epoch.current;
    final accountId = _readAccountId(ref);
    final normalizedTitle = normalizeConversationTitle(rawTitle);
    _setMutating(cleanId, true);
    try {
      final updated = await _repo.renameConversation(
        bearerToken: token,
        conversationId: cleanId,
        title: normalizedTitle,
      );
      if (!_isEpochActive(capturedEpoch) || _tracker.isDeleted(cleanId)) {
        return null;
      }

      // Decision 1: Update title in place without reordering updated_at.
      final updatedList = _replaceConversationMetadataInPlace(
        state.conversations,
        updated,
      );
      final slot = _tracker.maybeSlot(cleanId);
      if (slot != null) {
        slot.title = updated.title ?? normalizedTitle;
      }
      _syncActiveSlotState(conversations: updatedList);
      if (slot != null && _tracker.activeSlotKey == cleanId) {
        unawaited(_persistActiveSlot(capturedEpoch, accountId, slot));
      }
      return null;
    } on KcApiException catch (error) {
      if (!_isEpochActive(capturedEpoch)) return error.safeUserMessage;
      if (_isGoneConversationError(error)) {
        await _evictUnavailableConversation(
          cleanId,
          capturedEpoch: capturedEpoch,
          accountId: accountId,
        );
      }
      return error.safeUserMessage;
    } catch (_) {
      return 'Gagal mengganti judul percakapan. Silakan coba lagi.';
    } finally {
      if (ref.mounted) _setMutating(cleanId, false);
    }
  }

  /// Menghapus satu percakapan di server (hard delete) & cache lokal (`FINAL-004`, `CHAT-011`, `CHAT-013`, `CHAT-024`).
  /// Diizinkan meskipun percakapan tersebut sedang memiliki request in-flight: server memagari settlement
  /// dan klien mencegah late response menghidupkannya kembali.
  Future<bool> deleteConversation(
    String conversationId, {
    String? accountId,
    String? bearerToken,
  }) async {
    final cleanId = conversationId.trim();
    if (cleanId.isEmpty || _epoch.isTerminating) return false;
    if (state.mutatingConversationIds.contains(cleanId)) return false;

    final capturedEpoch = _epoch.current;
    final targetAccount =
        (accountId ?? _readAccountId(ref) ?? _hydratedAccountId)?.trim();
    final token = bearerToken ?? _readBearer(ref);

    _setMutating(cleanId, true);
    try {
      if (token != null && token.isNotEmpty) {
        try {
          await _repo.deleteConversationHistory(
            bearerToken: token,
            conversationId: cleanId,
          );
        } on KcApiException catch (error) {
          if (!_isGoneConversationError(error)) {
            if (_isEpochActive(capturedEpoch)) {
              _tracker.activeSlot.errorMessage =
                  'Gagal menghapus riwayat percakapan di server. Periksa koneksi dan coba lagi.';
              _tracker.activeSlot.lastErrorRetryable = false;
              _syncActiveSlotState();
            }
            return false;
          }
        } catch (_) {
          if (_isEpochActive(capturedEpoch)) {
            _tracker.activeSlot.errorMessage =
                'Gagal menghapus riwayat percakapan di server. Periksa koneksi dan coba lagi.';
            _tracker.activeSlot.lastErrorRetryable = false;
            _syncActiveSlotState();
          }
          return false;
        }
      }

      if (!_isEpochActive(capturedEpoch)) return false;
      _historyGen++;
      _tracker.markDeleted(cleanId);
      final remaining = state.conversations
          .where((c) => c.id != cleanId)
          .toList();
      final nextTotal = state.totalConversationsCount > 0
          ? state.totalConversationsCount - 1
          : 0;
      _syncActiveSlotState(
        conversations: List<AiConversationSummaryDto>.unmodifiable(remaining),
        totalConversationsCount: nextTotal,
      );
      if (targetAccount != null && targetAccount.isNotEmpty) {
        await _storage.clearConversationIfMatches(
          envOrigin: _envOrigin,
          accountId: targetAccount,
          conversationId: cleanId,
        );
      }
      return true;
    } finally {
      if (ref.mounted) _setMutating(cleanId, false);
    }
  }

  /// Wrapper kompatibel untuk menghapus percakapan yang sedang aktif (`FINAL-004`).
  Future<bool> clearHistory({String? accountId, String? bearerToken}) async {
    if (_epoch.isTerminating) return false;
    final activeConvId = _tracker.activeSlot.conversationId?.trim();
    if (activeConvId != null && activeConvId.isNotEmpty) {
      return deleteConversation(
        activeConvId,
        accountId: accountId,
        bearerToken: bearerToken,
      );
    }
    if (_tracker.activeSlot.isSending) return false;
    _historyGen++;
    _tracker.startNewDraft();
    _syncActiveSlotState();
    final targetAccount =
        (accountId ?? _readAccountId(ref) ?? _hydratedAccountId)?.trim();
    if (targetAccount != null && targetAccount.isNotEmpty) {
      await _storage.clearAccount(
        envOrigin: _envOrigin,
        accountId: targetAccount,
      );
    }
    return true;
  }

  void _setMutating(String conversationId, bool mutating) {
    final next = Set<String>.of(state.mutatingConversationIds);
    if (mutating) {
      next.add(conversationId);
    } else {
      next.remove(conversationId);
    }
    state = state.copyWith(
      mutatingConversationIds: Set<String>.unmodifiable(next),
    );
  }

  // ===========================================================================
  // Send Chat Turn (Per-Slot Isolated + Concurrent Draft Safe: MC-002, MC-003)
  // ===========================================================================

  /// Mengirim pertanyaan ke `POST /v1/ai/chat` (Bow Wow v2) terikat pada slot
  /// percakapan/draft asal sehingga berpindah percakapan saat respons diproses
  /// tidak pernah membocorkan balasan ke percakapan lain (`CHAT-022..024`, `MC-002`).
  Future<bool> sendMessage(
    String rawText, {
    String? bearerToken,
    void Function()? onAccepted,
  }) async {
    if (_epoch.isTerminating) return false;
    final text = rawText.trim();
    final activeSlot = _tracker.activeSlot;
    if (text.isEmpty || activeSlot.isSending || activeSlot.isLoadingMessages) {
      return false;
    }
    if (!state.canSendMessage) return false;

    final token = bearerToken ?? _readBearer(ref);
    if (token == null || token.isEmpty) {
      activeSlot.errorMessage =
          'Silakan masuk terlebih dahulu untuk memakai Bow Wow.';
      activeSlot.lastErrorRetryable = false;
      _syncActiveSlotState();
      return false;
    }

    final capturedEpoch = _epoch.current;
    final accountId = _readAccountId(ref);
    final scope = _scope;
    final originatingSlotKey = activeSlot.slotKey;
    final originatingConvId = activeSlot.conversationId;

    // Reuse exact Idempotency-Key when retrying the same failed draft in the same
    // slot, scope, and conversation (REV-001, MC-002).
    final prevRetry = activeSlot.pendingRetry;
    final reuseKey =
        prevRetry != null &&
        prevRetry.draftText == text &&
        prevRetry.scope == scope &&
        prevRetry.conversationId == originatingConvId;
    final idempotencyKey = reuseKey
        ? prevRetry.idempotencyKey
        : _generateIdempotencyKey();
    activeSlot.pendingRetry = AiSlotPendingRetry(
      draftText: text,
      idempotencyKey: idempotencyKey,
      conversationId: originatingConvId,
      scope: scope,
    );

    final localNow = DateTime.now().toUtc();
    final sentAt = _now().toUtc();
    final userMessage = AiChatMessage(
      id: _nextId('user'),
      sender: AiMessageSender.user,
      text: text,
      createdAt: localNow,
      expiresAt: localNow.add(_serverMessageRetention),
    );

    activeSlot.isSending = true;
    activeSlot.errorMessage = null;
    activeSlot.lastErrorRetryable = false;
    activeSlot.messagesErrorMessage = null;
    activeSlot.messages = [...activeSlot.messages, userMessage];
    _syncActiveSlotState();
    onAccepted?.call();

    try {
      final result = await _repo.chat(
        bearerToken: token,
        message: text,
        idempotencyKey: idempotencyKey,
        conversationId: originatingConvId,
      );
      if (!_isEpochActive(capturedEpoch)) return false;

      if (scope != _scope) {
        final maybe = _tracker.maybeSlot(originatingSlotKey);
        if (maybe != null) {
          maybe.isSending = false;
          maybe.messages = maybe.messages
              .where((m) => m.id != userMessage.id)
              .toList();
          _syncActiveSlotState();
        }
        return false;
      }

      // Global quota reconciliation runs FIRST (MC-003), even if conversation was deleted mid-flight!
      final quotaReconciled = reconcileGlobalQuota(
        current: state.verifiedQuota,
        incoming: result.quota,
      );
      if (result.quota != null) _quotaSeq++;
      if (quotaReconciled.needsStatusReconciliation) {
        unawaited(_refreshAfterUncertain(capturedEpoch, accountId, token));
      }

      final authoritativeConvId = result.conversationId.trim().isNotEmpty
          ? result.conversationId.trim()
          : (originatingConvId ?? '');

      // Deleted mid-flight guard (CHAT-024): NEVER resurrect deleted conversation!
      if (_tracker.isDeleted(originatingConvId) ||
          _tracker.isDeleted(authoritativeConvId)) {
        _syncActiveSlotState(
          verifiedQuota: quotaReconciled.quota,
          updateQuota: true,
        );
        return false;
      }

      final derivedTitle = _deriveDeterministicTitle(text);
      final targetSlot = authoritativeConvId.isNotEmpty
          ? _tracker.rebindDraftToConversation(
              originatingSlotKey,
              authoritativeConvId,
              title: _tracker.maybeSlot(originatingSlotKey)?.title ?? derivedTitle,
            )
          : (_tracker.maybeSlot(originatingSlotKey) ?? _tracker.activeSlot);

      final replyAt = _now().toUtc();
      final localReplyNow = DateTime.now().toUtc();
      final replyExpiresAt = localReplyNow.add(_serverMessageRetention);
      targetSlot.pendingRetry = null;
      targetSlot.isSending = false;
      targetSlot.isHydratedFromServer = true;
      targetSlot.isShowingOfflineCache = false;
      targetSlot.errorMessage = null;
      targetSlot.lastErrorRetryable = false;

      final turnIdx = result.turnIndex > 0 ? result.turnIndex : null;
      final updatedMessages = <AiChatMessage>[
        for (final m in targetSlot.messages)
          if (m.id == userMessage.id)
            AiChatMessage(
              id: m.id,
              sender: m.sender,
              text: m.text,
              createdAt: m.createdAt,
              expiresAt: replyExpiresAt,
              turnIndex: turnIdx,
            )
          else
            m,
        AiChatMessage(
          id: _nextId('ai'),
          sender: AiMessageSender.assistant,
          text: result.reply,
          createdAt: localReplyNow,
          expiresAt: replyExpiresAt,
          turnIndex: turnIdx,
          status: result.status,
          recommendations: result.recommendations,
        ),
      ];
      targetSlot.messages = updatedMessages;

      var nextConversations = state.conversations;
      var nextTotalCount = state.totalConversationsCount;
      if (authoritativeConvId.isNotEmpty) {
        final alreadyInList = state.conversations.any(
          (c) => c.id == authoritativeConvId,
        );
        final existing = alreadyInList
            ? state.conversations.firstWhere((c) => c.id == authoritativeConvId)
            : null;
        final summary = AiConversationSummaryDto(
          id: authoritativeConvId,
          title: existing?.title ?? targetSlot.title ?? derivedTitle,
          turnCount: result.turnIndex > 0
              ? result.turnIndex
              : (existing?.turnCount ?? 0) + 1,
          createdAt: existing?.createdAt ?? sentAt.toIso8601String(),
          updatedAt: replyAt.toIso8601String(),
        );
        targetSlot.title = summary.title;
        final matchesActiveSearch =
            state.searchQuery.isEmpty ||
            summary.displayTitle.toLowerCase().contains(
              state.searchQuery.toLowerCase(),
            );
        if (matchesActiveSearch) {
          nextConversations = [
            summary,
            for (final c in state.conversations)
              if (c.id != authoritativeConvId) c,
          ];
          if (!alreadyInList) nextTotalCount += 1;
        }
      }

      _syncActiveSlotState(
        verifiedQuota: quotaReconciled.quota,
        updateQuota: true,
        conversations: List<AiConversationSummaryDto>.unmodifiable(
          nextConversations,
        ),
        totalConversationsCount: nextTotalCount,
      );

      // Persist active slot display cache only if user is still on this slot.
      if (_tracker.activeSlotKey == targetSlot.slotKey) {
        unawaited(_persistActiveSlot(capturedEpoch, accountId, targetSlot));
      }
      return true;
    } on KcApiException catch (error) {
      if (!_isEpochActive(capturedEpoch)) return false;

      final errorQuota = AiQuotaSnapshotDto.tryFromJson(
        error.details?['quota'],
      );
      AiQuotaSnapshotDto? nextQuota = state.verifiedQuota;
      if (errorQuota != null) {
        _quotaSeq++;
        final rec = reconcileGlobalQuota(
          current: state.verifiedQuota,
          incoming: errorQuota,
        );
        nextQuota = rec.quota;
      }

      // If conversation was deleted mid-flight (CHAT-024), update quota only and exit silently!
      if (_tracker.isDeleted(originatingConvId)) {
        _syncActiveSlotState(
          verifiedQuota: nextQuota,
          updateQuota: errorQuota != null,
        );
        return false;
      }

      final retryableDetail = error.details?['retryable'];
      final isRetryable =
          error.isNetworkError ||
          error.isTimeout ||
          error.statusCode == 504 ||
          error.code == 'AI_TIMEOUT' ||
          error.code == 'AI_TEMPORARY_FAILURE' ||
          error.code == 'AI_PROVIDER_RATE_LIMITED' ||
          error.code == 'REQUEST_IN_PROGRESS' ||
          error.code == 'CONVERSATION_BUSY' ||
          (error.statusCode == 409 && error.code == 'AUTH_RETRY_REQUIRED') ||
          retryableDetail == true;

      final clearConversation = _isGoneConversationError(error);
      final upgradeRequired =
          error.statusCode == 426 || error.code == 'CLIENT_UPGRADE_REQUIRED';

      AiStatusSnapshotDto? nextStatus = state.statusSnapshot;
      if (error.code == 'AI_UNAVAILABLE' && !isRetryable) {
        nextStatus = AiStatusSnapshotDto(
          providerEnabled: false,
          providerReady: false,
          reasonCode: error.safeReason ?? 'ai_unavailable',
          reasonMessage: error.safeUserMessage,
          quota: nextQuota,
        );
      }

      final slot = _tracker.maybeSlot(originatingSlotKey);
      var nextConvs = state.conversations;
      if (slot != null) {
        slot.isSending = false;
        if (!isRetryable) slot.pendingRetry = null;
        slot.messages = slot.messages
            .where((m) => m.id != userMessage.id)
            .toList();
        if (clearConversation) {
          final goneId = slot.conversationId;
          slot.conversationId = null;
          slot.title = null;
          slot.pendingRetry = null;
          if (goneId != null && goneId.isNotEmpty) {
            nextConvs = state.conversations
                .where((c) => c.id != goneId)
                .toList();
          }
        }
        slot.errorMessage = error.safeUserMessage;
        slot.lastErrorRetryable = isRetryable;
      }

      _syncActiveSlotState(
        verifiedQuota: nextQuota,
        updateQuota: errorQuota != null,
        statusSnapshot: nextStatus,
        updateStatusSnapshot: nextStatus != state.statusSnapshot,
        isUpgradeRequired: upgradeRequired ? true : state.isUpgradeRequired,
        conversations: List<AiConversationSummaryDto>.unmodifiable(nextConvs),
      );

      final isUncertainOutcome =
          error.isNetworkError ||
          error.isTimeout ||
          error.statusCode == 504 ||
          error.code == 'AI_TIMEOUT' ||
          error.code == 'AI_QUOTA_EXHAUSTED' ||
          error.code == 'AI_UNAVAILABLE';
      if (isUncertainOutcome) {
        unawaited(_refreshAfterUncertain(capturedEpoch, accountId, token));
      }
      return false;
    } catch (_) {
      if (!_isEpochActive(capturedEpoch)) return false;
      if (_tracker.isDeleted(originatingConvId)) return false;
      final slot = _tracker.maybeSlot(originatingSlotKey);
      if (slot != null) {
        slot.isSending = false;
        slot.lastErrorRetryable = true;
        slot.messages = slot.messages
            .where((m) => m.id != userMessage.id)
            .toList();
        slot.errorMessage = 'Gagal memproses pesan Bow Wow. Silakan coba lagi.';
      }
      _syncActiveSlotState();
      unawaited(_refreshAfterUncertain(capturedEpoch, accountId, token));
      return false;
    }
  }

  static bool _isGoneConversationError(KcApiException error) =>
      error.statusCode == 404 ||
      error.code == 'CONVERSATION_NOT_FOUND' ||
      error.code == 'CONVERSATION_DELETED';

  static String? _deriveDeterministicTitle(String rawMessage) {
    final normalized = normalizeConversationTitle(
      rawMessage.replaceAll(RegExp(r'[\x00-\x1F\x7F]+'), ' '),
    );
    if (normalized.isEmpty) return null;
    final runes = normalized.runes.toList();
    if (runes.length <= kcAiMaxConversationTitleLength) return normalized;
    return String.fromCharCodes(runes.take(kcAiMaxConversationTitleLength));
  }

  static List<AiConversationSummaryDto> _replaceConversationMetadataInPlace(
    List<AiConversationSummaryDto> list,
    AiConversationSummaryDto updated,
  ) {
    var changed = false;
    final out = <AiConversationSummaryDto>[
      for (final c in list)
        if (c.id == updated.id)
          () {
            changed = true;
            return c.copyWith(
              title: updated.title ?? c.title,
              turnCount: updated.turnCount > 0 ? updated.turnCount : c.turnCount,
            );
          }()
        else
          c,
    ];
    return changed ? List<AiConversationSummaryDto>.unmodifiable(out) : list;
  }
}

const Object _keepValue = Object();

/// Injectable clock for AI status freshness, retention pruning, and Jakarta date grouping.
final aiStatusClockProvider = Provider<DateTime Function()>(
  (ref) => DateTime.now,
);

final aiAssistantControllerProvider =
    NotifierProvider<AiAssistantController, AiAssistantState>(
      AiAssistantController.new,
    );
