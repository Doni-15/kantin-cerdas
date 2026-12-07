import 'package:kantin_cerdas/features/ai/data/models/ai_chat_message.dart';
import 'package:kantin_cerdas/features/ai/data/models/ai_models.dart';

/// State percobaan ulang per-slot percakapan/draft untuk menjaga `Idempotency-Key`
/// yang persis sama saat retry gagal jaringan/timeout (REV-001, MC-002).
class AiSlotPendingRetry {
  const AiSlotPendingRetry({
    required this.draftText,
    required this.idempotencyKey,
    required this.conversationId,
    required this.scope,
  });

  final String draftText;
  final String idempotencyKey;
  final String? conversationId;
  final Object scope;
}

/// State terisolasi untuk satu slot percakapan (baik draft baru sementara
/// `draft-N` maupun percakapan tersimpan dengan `conversationId` server).
class AiConversationSlot {
  AiConversationSlot({
    required this.slotKey,
    this.conversationId,
    this.title,
    List<AiChatMessage>? messages,
  }) : messages = messages ?? <AiChatMessage>[];

  String slotKey;
  String? conversationId;
  String? title;
  List<AiChatMessage> messages;

  bool isSending = false;
  bool isLoadingMessages = false;
  bool isLoadingOlderMessages = false;
  bool hasMoreOlderMessages = false;
  AiMessageCursorDto? olderMessagesCursor;

  bool isHydratedFromServer = false;
  bool isShowingOfflineCache = false;

  String? errorMessage;
  bool lastErrorRetryable = false;
  String? messagesErrorMessage;
  AiSlotPendingRetry? pendingRetry;

  int openSeq = 0;
  int olderSeq = 0;

  bool get isIdleEmptyDraft =>
      conversationId == null &&
      messages.isEmpty &&
      !isSending &&
      pendingRetry == null &&
      !isLoadingMessages;
}

/// Koordinator identitas slot percakapan & draft, paginasi pesan per-slot,
/// rebinding draft -> server UUID, serta tombstone percakapan terhapus (MC-001, MC-002, MC-004, MC-005).
class AiConversationSlotTracker {
  AiConversationSlotTracker() {
    reset();
  }

  final Map<String, AiConversationSlot> _slots = <String, AiConversationSlot>{};
  final Map<String, String> _slotAliases = <String, String>{};
  final Set<String> _deletedConversationIds = <String>{};
  int _draftSeq = 0;
  late String _activeSlotKey;

  String get activeSlotKey => _activeSlotKey;

  AiConversationSlot get activeSlot =>
      _slots[_activeSlotKey] ??= AiConversationSlot(slotKey: _activeSlotKey);

  Set<String> get deletedConversationIds =>
      Set<String>.unmodifiable(_deletedConversationIds);

  Set<String> get inFlightConversationIds => Set<String>.unmodifiable({
    for (final slot in _slots.values)
      if (slot.isSending &&
          slot.conversationId != null &&
          slot.conversationId!.isNotEmpty)
        slot.conversationId!,
  });

  bool get hasAnyInFlight => _slots.values.any((s) => s.isSending);

  bool isDeleted(String? conversationId) =>
      conversationId != null &&
      conversationId.isNotEmpty &&
      _deletedConversationIds.contains(conversationId);

  /// Mengikuti alias apabila slot `draft-N` sudah di-rebind ke server UUID.
  String resolveSlotKey(String rawKey) {
    var current = rawKey;
    final visited = <String>{};
    while (_slotAliases.containsKey(current) && visited.add(current)) {
      current = _slotAliases[current]!;
    }
    return current;
  }

  AiConversationSlot? maybeSlot(String rawKey) =>
      _slots[resolveSlotKey(rawKey)];

  AiConversationSlot ensureConversationSlot(
    String conversationId, {
    String? title,
  }) {
    final existing = _slots[conversationId];
    if (existing != null) {
      if (title != null && title.trim().isNotEmpty) {
        existing.title = title.trim();
      }
      return existing;
    }
    final created = AiConversationSlot(
      slotKey: conversationId,
      conversationId: conversationId,
      title: title?.trim().isEmpty == true ? null : title?.trim(),
    );
    _slots[conversationId] = created;
    return created;
  }

  /// Memulai New Chat dengan identitas draft sementara yang stabil (MC-002).
  /// Penekanan berulang saat sudah berada di draft kosong idle tidak membuat slot/row baru (CHAT-031).
  String startNewDraft() {
    final current = activeSlot;
    if (current.isIdleEmptyDraft) {
      current.errorMessage = null;
      current.lastErrorRetryable = false;
      current.messagesErrorMessage = null;
      return current.slotKey;
    }
    final key = 'draft-${++_draftSeq}';
    _slots[key] = AiConversationSlot(slotKey: key);
    _activeSlotKey = key;
    return key;
  }

  void selectSlot(String rawKey) {
    final resolved = resolveSlotKey(rawKey);
    _slots.putIfAbsent(resolved, () => AiConversationSlot(slotKey: resolved));
    _activeSlotKey = resolved;
  }

  /// Mengikat slot `draft-N` ke `serverConversationId` secara atomik setelah turn pertama sukses (MC-002).
  AiConversationSlot rebindDraftToConversation(
    String rawDraftKey,
    String serverConversationId, {
    String? title,
  }) {
    final resolvedDraftKey = resolveSlotKey(rawDraftKey);
    if (resolvedDraftKey == serverConversationId) {
      final slot = ensureConversationSlot(serverConversationId, title: title);
      slot.conversationId = serverConversationId;
      return slot;
    }
    final draftSlot = _slots.remove(resolvedDraftKey);
    final existingServerSlot = _slots[serverConversationId];
    final target =
        draftSlot ??
        existingServerSlot ??
        AiConversationSlot(
          slotKey: serverConversationId,
          conversationId: serverConversationId,
        );
    target.slotKey = serverConversationId;
    target.conversationId = serverConversationId;
    if (title != null && title.trim().isNotEmpty) {
      target.title = title.trim();
    }
    _slots[serverConversationId] = target;
    _slotAliases[resolvedDraftKey] = serverConversationId;
    if (_activeSlotKey == resolvedDraftKey) {
      _activeSlotKey = serverConversationId;
    }
    return target;
  }

  /// Menandai percakapan terhapus sehingga late response/list tidak pernah menghidupkannya kembali.
  void markDeleted(String conversationId) {
    _deletedConversationIds.add(conversationId);
    _slots.remove(conversationId);
    // Hapus juga alias yang menunjuk ke percakapan terhapus.
    _slotAliases.removeWhere((_, target) => target == conversationId);
    if (_activeSlotKey == conversationId) {
      final key = 'draft-${++_draftSeq}';
      _slots[key] = AiConversationSlot(slotKey: key);
      _activeSlotKey = key;
    }
  }

  /// Mengeluarkan percakapan yang kedaluwarsa/tidak ditemukan dari memori & beralih ke draft baru jika aktif.
  void evictUnavailable(String conversationId) {
    _slots.remove(conversationId);
    _slotAliases.removeWhere((_, target) => target == conversationId);
    if (_activeSlotKey == conversationId) {
      final key = 'draft-${++_draftSeq}';
      _slots[key] = AiConversationSlot(slotKey: key);
      _activeSlotKey = key;
    }
  }

  /// Menyisipkan halaman pesan lebih lama di awal daftar secara kronologis tanpa duplikasi (MC-001).
  void prependOlderMessages(
    String rawSlotKey,
    List<AiChatMessage> olderPage, {
    required bool hasMore,
    required AiMessageCursorDto? nextCursor,
    required DateTime nowUtc,
  }) {
    final slot = maybeSlot(rawSlotKey);
    if (slot == null) return;
    final seenIds = <String>{for (final m in slot.messages) m.id};
    final seenTurnRoles = <String>{
      for (final m in slot.messages)
        if (m.turnIndex != null) '${m.turnIndex}:${m.sender.name}',
    };
    final freshOlder = <AiChatMessage>[];
    for (final m in olderPage) {
      if (m.isExpiredAt(nowUtc)) continue;
      if (!seenIds.add(m.id)) continue;
      if (m.turnIndex != null &&
          !seenTurnRoles.add('${m.turnIndex}:${m.sender.name}')) {
        continue;
      }
      freshOlder.add(m);
    }
    slot.messages = [...freshOlder, ...slot.messages];
    slot.hasMoreOlderMessages = hasMore;
    slot.olderMessagesCursor = hasMore
        ? (nextCursor ?? _deriveFallbackCursor(slot.messages))
        : null;
  }

  /// Menetapkan halaman pesan otoritatif terbaru dari server (mempertahankan pesan temp jika masih mengirim).
  void replaceWithServerLatestPage(
    String conversationId, {
    required AiConversationSummaryDto conversation,
    required List<AiChatMessage> serverMessages,
    required bool hasMore,
    required AiMessageCursorDto? nextCursor,
    required DateTime nowUtc,
  }) {
    final slot = ensureConversationSlot(
      conversationId,
      title: conversation.title,
    );
    final retained = serverMessages.where((m) => !m.isExpiredAt(nowUtc)).toList();
    // Jika slot ini sedang memiliki pesan in-flight (optimistic user bubble),
    // pertahankan bubble sementara di bagian akhir agar tidak hilang saat reload.
    final pendingLocal = slot.isSending
        ? slot.messages.where((m) => m.turnIndex == null).toList()
        : const <AiChatMessage>[];
    slot.messages = [...retained, ...pendingLocal];
    slot.hasMoreOlderMessages = hasMore;
    slot.olderMessagesCursor = hasMore
        ? (nextCursor ?? _deriveFallbackCursor(retained))
        : null;
    slot.isHydratedFromServer = true;
    slot.isShowingOfflineCache = false;
    slot.messagesErrorMessage = null;
  }

  void clearAllPendingRetries() {
    for (final slot in _slots.values) {
      slot.pendingRetry = null;
    }
  }

  void reset() {
    _slots.clear();
    _slotAliases.clear();
    _deletedConversationIds.clear();
    _draftSeq = 1;
    _activeSlotKey = 'draft-1';
    _slots[_activeSlotKey] = AiConversationSlot(slotKey: _activeSlotKey);
  }

  static AiMessageCursorDto? _deriveFallbackCursor(
    List<AiChatMessage> chronologicalMessages,
  ) {
    for (final m in chronologicalMessages) {
      if (m.turnIndex != null && m.turnIndex! >= 1 && m.id.isNotEmpty) {
        return AiMessageCursorDto(
          beforeTurnIndex: m.turnIndex!,
          beforeRole: m.sender == AiMessageSender.user ? 'user' : 'assistant',
          beforeId: m.id,
        );
      }
    }
    return null;
  }
}
