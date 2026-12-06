import 'dart:async';

import 'package:flutter_riverpod/flutter_riverpod.dart';

import 'package:kantin_cerdas/core/config/app_config.dart';
import 'package:kantin_cerdas/core/network/kc_api_exception.dart';
import 'package:kantin_cerdas/core/session/kc_session_epoch.dart';
import 'package:kantin_cerdas/core/router/kc_role_router.dart';
import 'package:kantin_cerdas/features/ai/application/ai_conversation_session.dart';
import 'package:kantin_cerdas/features/ai/application/ai_state.dart';
import 'package:kantin_cerdas/features/ai/data/repositories/ai_repository.dart';
import 'package:kantin_cerdas/features/ai/data/storage/kc_ai_chat_storage.dart';
import 'package:kantin_cerdas/features/auth/application/auth_controller.dart';

String? _readBearer(Ref ref) =>
    ref.read(authControllerProvider).session?.accessToken;

String? _readAccountId(Ref ref) => ref.read(authControllerProvider).account?.id;

/// Controller AI Food Assistant (`UI-AI-001`, `AI-001`..`AI-006B`).
/// Sepenuhnya read-only terhadap katalog: tidak memiliki aksi tambah keranjang
/// atau checkout otomatis (`AI-005`).
class AiAssistantController extends Notifier<AiAssistantState> {
  static const _unrepresentableDowngradeNotice =
      'Filter lanjutan sebelumnya tidak dapat dipertahankan pada versi layanan saat ini. Silakan sebutkan kembali filter yang diinginkan.';

  final _conversation = AiConversationSession();
  int _seq = 0;
  int _statusReqSeq = 0;
  int _quotaSeq = 0;
  int _historyGen = 0;
  bool _isClearing = false;
  DateTime? _statusLoadedAt;
  Future<void>? _statusFlight;
  int? _statusFlightEpoch;
  int? _statusLoadedEpoch;
  int? _pending400CheckVersion;
  AiConversationScope? _pending400CheckScope;
  int? _pending400CheckGeneration;
  int? _pending400MinStatusReqSeq;
  DateTime _now() => ref.read(aiStatusClockProvider)();
  String _jakartaDay(DateTime now) => now
      .toUtc()
      .add(const Duration(hours: 7))
      .toIso8601String()
      .substring(0, 10);
  String? _hydratedAccountId;
  String? _hydratingAccountId;

  void _clearPending400Check() {
    _pending400CheckVersion = null;
    _pending400CheckScope = null;
    _pending400CheckGeneration = null;
    _pending400MinStatusReqSeq = null;
  }

  @override
  AiAssistantState build() {
    _clearPending400Check();
    _conversation.resetCapabilityAndClear();
    ref.listen(
      authControllerProvider.select((s) => (s.account?.id, s.verifiedRole)),
      (_, _) {
        _clearPending400Check();
        _conversation.resetCapabilityAndClear();
      },
    );
    ref.listen(kcAppConfigProvider.select((s) => s.apiBaseUrl), (_, _) {
      _clearPending400Check();
      _conversation.resetCapabilityAndClear();
    });
    ref.listen(kcOwnerInCustomerModeProvider, (_, _) {
      _clearPending400Check();
      _conversation.resetCapabilityAndClear();
    });
    _statusReqSeq = 0;
    _quotaSeq = 0;
    _historyGen = 0;
    _isClearing = false;
    _statusLoadedAt = null;
    _statusLoadedEpoch = null;
    _statusFlight = null;
    _statusFlightEpoch = null;
    _hydratedAccountId = null;
    _hydratingAccountId = null;
    return const AiAssistantState();
  }

  AiRepository get _repo => ref.read(aiRepositoryProvider);
  KcSessionEpoch get _epoch => ref.read(kcSessionEpochProvider);
  KcAiChatStorage get _storage => ref.read(kcAiChatStorageProvider);
  String get _envOrigin => ref.read(kcAppConfigProvider).apiBaseUrl;

  AiConversationScope get _conversationScope => (
    account: _readAccountId(ref),
    environment: _envOrigin,
    role: ref.read(authControllerProvider).verifiedRole?.name,
    ownerViewingCustomer: ref.read(kcOwnerInCustomerModeProvider),
    epoch: _epoch.current,
  );
  void discloseCards(String messageId, int count) =>
      _conversation.disclose(_conversationScope, messageId, count);

  bool _isEpochActive(int capturedEpoch, {String? expectedAccountId}) =>
      ref.mounted &&
      _epoch.isValid(capturedEpoch, expectedAccountId: expectedAccountId);

  String _nextId(String prefix) => '$prefix-${++_seq}';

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
      final stored = await _storage.readMessages(
        envOrigin: _envOrigin,
        accountId: cleanId,
      );
      if (!_isEpochActive(capturedEpoch) || capturedGen != _historyGen) return;
      final currentAccountId = _readAccountId(ref);
      if (currentAccountId != null && currentAccountId != cleanId) return;
      _hydratedAccountId = cleanId;
      if (state.messages.isEmpty && stored.isNotEmpty) {
        if (stored.length > _seq) _seq = stored.length;
        state = state.copyWith(messages: stored);
      }
    } finally {
      if (_hydratingAccountId == cleanId) {
        _hydratingAccountId = null;
      }
    }
  }

  /// Memuat status AI hanya jika belum ada atau melewati [staleAfter].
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

  /// Memuat status & kuota AI terverifikasi dari `GET /v1/ai/status`.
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
    final capturedScope = _conversationScope;
    final reqId = ++_statusReqSeq;
    final capturedQuotaSeq = _quotaSeq;
    state = state.copyWith(
      isLoadingStatus: true,
      errorMessage: preserveError ? state.errorMessage : null,
    );
    try {
      final status = await _repo.getStatus(bearerToken: token);
      if (!_isEpochActive(capturedEpoch) || reqId != _statusReqSeq) return;
      String? downgradeNotice;
      if (capturedScope == _conversationScope) {
        final negotiated = status.negotiatedContextVersion;
        // H3: Only consume _pending400Check* if this status response started
        // AFTER the 400 occurred (reqId >= _pending400MinStatusReqSeq). A stale
        // pre-400 in-flight status call MUST NOT steal the rollback check!
        final isPost400Refresh =
            _pending400CheckScope == capturedScope &&
            _pending400CheckVersion != null &&
            reqId >= (_pending400MinStatusReqSeq ?? 0);
        if (isPost400Refresh) {
          final pendingVer = _pending400CheckVersion!;
          final pendingGen = _pending400CheckGeneration;
          _clearPending400Check();
          if (negotiated < pendingVer) {
            // Confirmed protocol rollback (e.g. v3 -> v2 or v3/v2 -> v1):
            // preserve representable hard constraints; fail closed with user
            // notice only if unrepresentable v2-only constraints exist.
            final failedClosed = _conversation.updateCapability(
              capturedScope,
              preferredVersion: negotiated,
            );
            if (failedClosed) {
              downgradeNotice = _unrepresentableDowngradeNotice;
            }
          } else {
            // Ordinary HTTP 400 (NOT a protocol rollback): keep highest
            // negotiated capability and fail-closed clear rejected context.
            _conversation.updateCapability(
              capturedScope,
              preferredVersion: negotiated,
            );
            if (pendingGen == null ||
                _conversation.accepts(capturedScope, pendingGen)) {
              _conversation.clear();
            }
          }
        } else if (_pending400CheckVersion == null) {
          final failedClosed = _conversation.updateCapability(
            capturedScope,
            preferredVersion: negotiated,
          );
          if (failedClosed) {
            downgradeNotice = _unrepresentableDowngradeNotice;
          }
        }
      }
      _statusLoadedAt = _now();
      _statusLoadedEpoch = capturedEpoch;
      state = state.copyWith(
        statusSnapshot: status,
        verifiedQuota: _quotaSeq == capturedQuotaSeq
            ? _newerQuota(status.quota)
            : state.verifiedQuota,
        isLoadingStatus: false,
        errorMessage: downgradeNotice ?? state.errorMessage,
      );
    } on KcApiException catch (error) {
      if (!_isEpochActive(capturedEpoch) || reqId != _statusReqSeq) return;
      if (error.statusCode == 401 && capturedScope == _conversationScope) {
        _clearPending400Check();
        _conversation.resetCapabilityAndClear();
      } else if (_pending400CheckScope == capturedScope &&
          _pending400CheckVersion != null &&
          reqId >= (_pending400MinStatusReqSeq ?? 0)) {
        final pendingGen = _pending400CheckGeneration;
        _clearPending400Check();
        // Status verification failed after a 400 INVALID_INPUT: fail closed so
        // an unverified high-version context cannot loop.
        if (pendingGen == null ||
            _conversation.accepts(capturedScope, pendingGen)) {
          _conversation.clear();
        }
      }
      // Jangan pernah mengarang kuota ketika fetch gagal.
      state = state.copyWith(
        isLoadingStatus: false,
        errorMessage: preserveError
            ? state.errorMessage
            : error.safeUserMessage,
      );
    } catch (_) {
      if (!_isEpochActive(capturedEpoch) || reqId != _statusReqSeq) return;
      if (_pending400CheckScope == capturedScope &&
          _pending400CheckVersion != null &&
          reqId >= (_pending400MinStatusReqSeq ?? 0)) {
        final pendingGen = _pending400CheckGeneration;
        _clearPending400Check();
        if (pendingGen == null ||
            _conversation.accepts(capturedScope, pendingGen)) {
          _conversation.clear();
        }
      }
      state = state.copyWith(
        isLoadingStatus: false,
        errorMessage: preserveError
            ? state.errorMessage
            : 'Gagal memuat status Food Assistant.',
      );
    }
  }

  AiQuotaSnapshotDto? _newerQuota(AiQuotaSnapshotDto? incoming) {
    final current = state.verifiedQuota;
    if (incoming == null) return current;
    if (current != null &&
        incoming.jakartaDate.compareTo(current.jakartaDate) < 0) {
      return current;
    }
    return incoming;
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

  /// Menghapus seluruh riwayat percakapan lokal untuk akun aktif.
  Future<void> clearHistory({String? accountId}) async {
    if (_isClearing || state.isSending || _epoch.isTerminating) return;
    _isClearing = true;
    _historyGen++;
    _clearPending400Check();
    _conversation.clear();
    final targetId = (accountId ?? _readAccountId(ref) ?? _hydratedAccountId)
        ?.trim();
    state = state.copyWith(messages: const [], errorMessage: null);
    try {
      if (targetId != null && targetId.isNotEmpty) {
        await _storage.clearAccount(envOrigin: _envOrigin, accountId: targetId);
      }
    } finally {
      _isClearing = false;
    }
  }

  Future<void> _persistHistory(int capturedEpoch, String? accountId) async {
    final cleanId = accountId?.trim();
    if (cleanId == null || cleanId.isEmpty) return;
    if (!_isEpochActive(capturedEpoch)) return;
    final currentAccountId = _readAccountId(ref);
    if (currentAccountId != null && currentAccountId != cleanId) return;
    final snapshot = List<AiChatMessage>.of(state.messages);
    await _storage.writeMessages(
      envOrigin: _envOrigin,
      accountId: cleanId,
      messages: snapshot,
    );
  }

  /// Mengirim pertanyaan ke `POST /v1/ai/chat`.
  /// Mengembalikan `true` jika berhasil dikirim agar UI dapat mengosongkan input;
  /// mengembalikan `false` jika gagal/offline agar teks ketikan user tidak hilang.
  Future<bool> sendMessage(
    String rawText, {
    int? maxBudget,
    String? bearerToken,
    void Function()? onAccepted,
  }) async {
    if (_epoch.isTerminating) return false;
    final text = rawText.trim();
    if (text.isEmpty || state.isSending) return false;
    final token = bearerToken ?? _readBearer(ref);
    if (token == null || token.isEmpty) {
      state = state.copyWith(
        errorMessage:
            'Silakan masuk terlebih dahulu untuk memakai Food Assistant.',
      );
      return false;
    }

    final capturedEpoch = _epoch.current;
    final accountId = _readAccountId(ref);
    final scope = _conversationScope;
    final context = _conversation.capture(scope);
    final generation = _conversation.generation;
    final userMessage = AiChatMessage(
      id: _nextId('user'),
      sender: AiMessageSender.user,
      text: text,
      createdAt: DateTime.now().toUtc(),
    );

    state = state.copyWith(
      isSending: true,
      errorMessage: null,
      messages: [...state.messages, userMessage],
    );
    onAccepted?.call();

    try {
      final repo = _repo;
      final result = repo is AiConversationalRepository
          ? await (repo as AiConversationalRepository).chatWithContext(
              bearerToken: token,
              message: text,
              maxBudget: maxBudget,
              context: context,
            )
          : await repo.chat(
              bearerToken: token,
              message: text,
              maxBudget: maxBudget,
            );
      if (!_isEpochActive(capturedEpoch)) return false;
      if (scope != _conversationScope ||
          !_conversation.accepts(scope, generation)) {
        state = state.copyWith(
          isSending: false,
          messages: state.messages
              .where((m) => m.id != userMessage.id)
              .toList(),
        );
        return false;
      }
      final assistantMessage = AiChatMessage(
        id: _nextId('ai'),
        sender: AiMessageSender.assistant,
        text: result.reply,
        createdAt: DateTime.now().toUtc(),
        status: result.status,
        recommendations: result.recommendations,
        isGeneralCulinary: result.isGeneralCulinary,
        fallbackUsed: result.fallbackUsed,
        fallbackReason: result.fallbackReason,
        hasUncertaintyNotice: result.hasUncertaintyNotice,
      );
      _conversation.commit(
        scope: scope,
        generation: generation,
        captured: context,
        next: result.conversationContext,
        messageId: assistantMessage.id,
        deliveredIds: result.recommendations.map((r) => r.id).toList(),
      );
      final nextMessages = [...state.messages, assistantMessage];
      final boundedMessages =
          nextMessages.length > SecureKcAiChatStorage.maxMessages
          ? nextMessages.sublist(
              nextMessages.length - SecureKcAiChatStorage.maxMessages,
            )
          : nextMessages;
      if (result.quota != null) _quotaSeq++;
      state = state.copyWith(
        isSending: false,
        verifiedQuota: _newerQuota(result.quota),
        messages: boundedMessages,
      );
      unawaited(_persistHistory(capturedEpoch, accountId));
      return true;
    } on KcApiException catch (error) {
      if (!_isEpochActive(capturedEpoch)) return false;
      // Allowlist eksplisit error transport transien yang mempertahankan
      // state percakapan terkonfirmasi terakhir. Seluruh 4xx non-transien
      // (400, 401, 403, 413, 422, dst.) gagal tertutup dengan menghapus konteks.
      final isTransientError =
          error.isNetworkError ||
          error.isTimeout ||
          error.statusCode >= 500 ||
          error.statusCode == 429 ||
          error.statusCode == 408 ||
          (error.statusCode == 409 && error.code == 'AUTH_RETRY_REQUIRED');
      final isPotentialProtocolMismatch =
          error.statusCode == 400 &&
          error.code == 'INVALID_INPUT' &&
          context.version > 1;
      final sameScope = scope == _conversationScope;
      final shouldVerifyProtocolMismatch =
          isPotentialProtocolMismatch &&
          sameScope &&
          _conversation.accepts(scope, generation);
      if (shouldVerifyProtocolMismatch) {
        // Ordinary HTTP 400 is NOT proof of protocol rollback. Trigger and
        // await a zero-quota GET /v1/ai/status refresh while keeping isSending
        // locked so concurrent rapid taps cannot fire unfiltered POSTs or drop
        // an unrepresentable-downgrade notice. NEVER auto-retry POST.
        _pending400CheckVersion = context.version;
        _pending400CheckScope = scope;
        _pending400CheckGeneration = generation;
        _pending400MinStatusReqSeq = _statusReqSeq + 1;
        state = state.copyWith(
          messages: state.messages
              .where((m) => m.id != userMessage.id)
              .toList(),
          errorMessage: error.safeUserMessage,
        );
        try {
          await _refreshAfterUncertain(capturedEpoch, accountId, token);
        } finally {
          if (_isEpochActive(capturedEpoch)) {
            if (_pending400CheckVersion != null &&
                _pending400CheckScope == _conversationScope) {
              _clearPending400Check();
              _conversation.clear();
            }
            state = state.copyWith(isSending: false);
          }
        }
        return false;
      }
      if (error.statusCode == 401 && sameScope) {
        _clearPending400Check();
        _conversation.resetCapabilityAndClear();
      } else if (!isTransientError &&
          sameScope &&
          _conversation.accepts(scope, generation)) {
        _clearPending400Check();
        _conversation.clear();
      }
      // Hapus bubble user yang belum terkirim agar user bisa kirim ulang tanpa kehilangan teks.
      state = state.copyWith(
        isSending: false,
        messages: state.messages.where((m) => m.id != userMessage.id).toList(),
        errorMessage: error.safeUserMessage,
      );
      if (error.isNetworkError || error.isTimeout) {
        unawaited(_refreshAfterUncertain(capturedEpoch, accountId, token));
      }
      return false;
    } catch (_) {
      if (!_isEpochActive(capturedEpoch)) return false;
      // Seluruh error jaringan/timeout/HTTP sudah melempar KcApiException.
      // Exception klien tak terduga (mis. FormatException/TypeError) gagal
      // tertutup dengan membersihkan konteks agar state tidak desync.
      if (_conversation.accepts(scope, generation)) _conversation.clear();
      state = state.copyWith(
        isSending: false,
        messages: state.messages.where((m) => m.id != userMessage.id).toList(),
        errorMessage: 'Gagal memproses pesan Food Assistant. Coba lagi.',
      );
      unawaited(_refreshAfterUncertain(capturedEpoch, accountId, token));
      return false;
    }
  }

  /// Mode **Catalog Fallback** langsung melalui `GET /v1/ai/recommendations`
  /// (tidak mengonsumsi kuota AI harian).
  Future<bool> searchCatalogFallback(
    String rawQuery, {
    int? maxBudget,
    String? bearerToken,
    void Function()? onAccepted,
  }) async {
    if (_epoch.isTerminating) return false;
    final query = rawQuery.trim();
    if (state.isSending) return false;
    final token = bearerToken ?? _readBearer(ref);
    if (token == null || token.isEmpty) return false;

    _conversation.clear();
    final capturedEpoch = _epoch.current;
    final capturedScope = _conversationScope;
    final accountId = _readAccountId(ref);
    final userMessage = AiChatMessage(
      id: _nextId('user'),
      sender: AiMessageSender.user,
      text: query.isEmpty ? 'Cari rekomendasi katalog' : query,
      createdAt: DateTime.now().toUtc(),
    );

    state = state.copyWith(
      isSending: true,
      errorMessage: null,
      messages: [...state.messages, userMessage],
    );
    onAccepted?.call();

    try {
      final rec = await _repo.recommendCatalog(
        bearerToken: token,
        query: query,
        maxBudget: maxBudget,
      );
      if (!_isEpochActive(capturedEpoch)) return false;
      final reply = rec.items.isEmpty
          ? 'Belum ada pilihan katalog yang dapat ditampilkan. Coba nama menu atau filter yang lebih jelas.'
          : 'Ada ${rec.items.length} pilihan yang dapat ditampilkan.';
      final assistantMessage = AiChatMessage(
        id: _nextId('fallback'),
        sender: AiMessageSender.assistant,
        text: reply,
        createdAt: DateTime.now().toUtc(),
        status: AiResponseStatus.catalogFallback,
        recommendations: rec.items,
        fallbackUsed: true,
        fallbackReason: 'catalog_fallback',
      );
      final nextMessages = [...state.messages, assistantMessage];
      final boundedMessages =
          nextMessages.length > SecureKcAiChatStorage.maxMessages
          ? nextMessages.sublist(
              nextMessages.length - SecureKcAiChatStorage.maxMessages,
            )
          : nextMessages;
      if (rec.quota != null) _quotaSeq++;
      state = state.copyWith(
        isSending: false,
        verifiedQuota: _newerQuota(rec.quota),
        messages: boundedMessages,
      );
      unawaited(_persistHistory(capturedEpoch, accountId));
      return true;
    } on KcApiException catch (error) {
      if (!_isEpochActive(capturedEpoch)) return false;
      if (error.statusCode == 401 && capturedScope == _conversationScope) {
        _conversation.resetCapabilityAndClear();
      }
      state = state.copyWith(
        isSending: false,
        messages: state.messages.where((m) => m.id != userMessage.id).toList(),
        errorMessage: error.safeUserMessage,
      );
      return false;
    } catch (_) {
      if (!_isEpochActive(capturedEpoch)) return false;
      state = state.copyWith(
        isSending: false,
        messages: state.messages.where((m) => m.id != userMessage.id).toList(),
        errorMessage: 'Gagal mencari rekomendasi katalog. Coba lagi.',
      );
      return false;
    }
  }
}

/// Injectable clock for AI status freshness and Jakarta day-boundary tests.
final aiStatusClockProvider = Provider<DateTime Function()>(
  (ref) => DateTime.now,
);

final aiAssistantControllerProvider =
    NotifierProvider<AiAssistantController, AiAssistantState>(
      AiAssistantController.new,
    );
