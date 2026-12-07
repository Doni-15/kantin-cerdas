/// Status respons dari endpoint Bow Wow `POST /v1/ai/chat` (v2 contract).
enum AiResponseStatus {
  aiResponse('ai_response'),
  aiUnavailable('ai_unavailable'),
  quotaExhausted('quota_exhausted');

  const AiResponseStatus(this.wireValue);

  final String wireValue;

  bool get isUnavailableOrExhausted => this != AiResponseStatus.aiResponse;

  static AiResponseStatus fromWireValue(String raw) {
    final normalized = raw.trim().toLowerCase();
    for (final value in AiResponseStatus.values) {
      if (value.wireValue == normalized) return value;
    }
    return AiResponseStatus.aiUnavailable;
  }
}

/// Snapshot kuota token harian Bow Wow terverifikasi dari backend
/// (`unit: 'tokens'`, reset 00:00 WIB / Asia/Jakarta, tanpa rollover).
class AiQuotaSnapshotDto {
  const AiQuotaSnapshotDto({
    required this.jakartaDate,
    this.unit = 'tokens',
    required this.dailyTokenLimit,
    required this.usedTokens,
    required this.reservedTokens,
    required this.remainingTokens,
    required this.resetSchedule,
    this.nextResetAt = '',
    required this.projectCapConfigured,
    required this.projectQuotaKnown,
    this.projectRemainingTokens,
  });

  factory AiQuotaSnapshotDto.fromJson(Map<String, Object?> json) {
    final limit = _optInt(json, 'daily_token_limit') ?? 0;
    final used = _optInt(json, 'used_tokens') ?? 0;
    final reserved = _optInt(json, 'reserved_tokens') ?? 0;
    final remaining = _optInt(json, 'remaining_tokens') ?? 0;
    return AiQuotaSnapshotDto(
      jakartaDate: _optStr(json, 'jakarta_date') ?? '',
      unit: _optStr(json, 'unit') ?? 'tokens',
      dailyTokenLimit: limit,
      usedTokens: used,
      reservedTokens: reserved,
      remainingTokens: remaining,
      resetSchedule:
          _optStr(json, 'reset_schedule') ?? '00:00 WIB (Asia/Jakarta)',
      nextResetAt: _optStr(json, 'next_reset_at') ?? '',
      projectCapConfigured: json['project_cap_configured'] == true,
      projectQuotaKnown: json['project_quota_known'] == true,
      projectRemainingTokens: _optInt(json, 'project_remaining_tokens'),
    );
  }

  /// Mengembalikan `null` jika payload kuota token tidak lengkap agar UI tidak
  /// pernah memalsukan angka kuota lokal sebelum backend memverifikasi.
  static AiQuotaSnapshotDto? tryFromJson(Object? raw) {
    if (raw is! Map) return null;
    final json = Map<String, Object?>.from(raw);
    final dailyTokenLimit = _optInt(json, 'daily_token_limit');
    final remainingTokens = _optInt(json, 'remaining_tokens');
    if (dailyTokenLimit == null ||
        dailyTokenLimit <= 0 ||
        remainingTokens == null) {
      return null;
    }
    return AiQuotaSnapshotDto.fromJson(json);
  }

  final String jakartaDate;
  final String unit;
  final int dailyTokenLimit;
  final int usedTokens;
  final int reservedTokens;
  final int remainingTokens;
  final String resetSchedule;
  final String nextResetAt;
  final bool projectCapConfigured;
  final bool projectQuotaKnown;
  final int? projectRemainingTokens;

  bool get isExhausted => remainingTokens <= 0;
}

/// Ringkasan pemakaian token user-visible untuk satu turn percakapan Bow Wow.
class AiTurnTokenUsageDto {
  const AiTurnTokenUsageDto({
    required this.userInputTokens,
    required this.userOutputTokens,
    required this.userTotalTokens,
    required this.billedUserTokens,
  });

  static AiTurnTokenUsageDto? tryFromJson(Object? raw) {
    if (raw is! Map) return null;
    final json = Map<String, Object?>.from(raw);
    final input = _optInt(json, 'user_input_tokens');
    final output = _optInt(json, 'user_output_tokens');
    final total = _optInt(json, 'user_total_tokens');
    final billed = _optInt(json, 'billed_user_tokens');
    if (input == null || output == null || total == null || billed == null) {
      return null;
    }
    return AiTurnTokenUsageDto(
      userInputTokens: input,
      userOutputTokens: output,
      userTotalTokens: total,
      billedUserTokens: billed,
    );
  }

  final int userInputTokens;
  final int userOutputTokens;
  final int userTotalTokens;
  final int billedUserTokens;
}

/// Ringkasan kantin pada kartu rekomendasi katalog nyata.
class AiStallSummaryDto {
  const AiStallSummaryDto({
    required this.id,
    required this.name,
    this.campus = '',
    required this.block,
    required this.waitMinutes,
    required this.isOpen,
    required this.ownerIsActive,
  });

  factory AiStallSummaryDto.fromJson(Map<String, Object?> json) {
    return AiStallSummaryDto(
      id: _optStr(json, 'id') ?? '',
      name: _optStr(json, 'name') ?? 'Kantin',
      campus: _optStr(json, 'campus') ?? '',
      block: _optStr(json, 'block') ?? '',
      waitMinutes: _optInt(json, 'wait_minutes') ?? 0,
      isOpen: json['is_open'] == true,
      ownerIsActive: json['owner_is_active'] != false,
    );
  }

  final String id;
  final String name;
  final String campus;
  final String block;
  final int waitMinutes;
  final bool isOpen;
  final bool ownerIsActive;

  Map<String, Object?> toJson() => <String, Object?>{
    'id': id,
    'name': name,
    'campus': campus,
    'block': block,
    'wait_minutes': waitMinutes,
    'is_open': isOpen,
    'owner_is_active': ownerIsActive,
  };
}

/// Kartu rekomendasi menu dari katalog nyata backend (`AI-003`, `AI-005`).
/// Aksi tunggal yang diizinkan: `Lihat Detail` (read-only).
class AiMenuRecommendationDto {
  const AiMenuRecommendationDto({
    required this.id,
    required this.name,
    required this.description,
    required this.category,
    required this.price,
    required this.hasPhoto,
    required this.isAvailable,
    required this.isOrderable,
    required this.availabilityLabel,
    required this.stall,
    this.unavailableReason,
  });

  factory AiMenuRecommendationDto.fromJson(Map<String, Object?> json) {
    final rawStall = json['stall'];
    final stall = rawStall is Map
        ? AiStallSummaryDto.fromJson(Map<String, Object?>.from(rawStall))
        : const AiStallSummaryDto(
            id: '',
            name: 'Kantin',
            block: '',
            waitMinutes: 0,
            isOpen: false,
            ownerIsActive: false,
          );
    final isOrderable = json['is_orderable'] == true;
    final unavailableReason = _optStr(json, 'unavailable_reason');
    final fallbackLabel = isOrderable
        ? 'Tersedia · Kantin Buka'
        : switch (unavailableReason) {
            'owner_inactive' => 'Kantin Nonaktif (Tidak Dapat Dipesan)',
            'stall_closed' => 'Kantin Tutup (Informasi)',
            'menu_unavailable' => 'Menu Habis (Informasi)',
            _ => 'Tidak Dapat Dipesan',
          };

    return AiMenuRecommendationDto(
      id: _optStr(json, 'id') ?? '',
      name: _optStr(json, 'name') ?? 'Menu',
      description: _optStr(json, 'description') ?? '',
      category: _optStr(json, 'category') ?? '',
      price: _optInt(json, 'price') ?? 0,
      hasPhoto: json['has_photo'] == true,
      isAvailable: json['is_available'] == true,
      isOrderable: isOrderable,
      unavailableReason: unavailableReason,
      availabilityLabel: _optStr(json, 'availability_label') ?? fallbackLabel,
      stall: stall,
    );
  }

  final String id;
  final String name;
  final String description;
  final String category;
  final int price;
  final bool hasPhoto;
  final bool isAvailable;
  final bool isOrderable;
  final String? unavailableReason;
  final String availabilityLabel;
  final AiStallSummaryDto stall;

  Map<String, Object?> toJson() => <String, Object?>{
    'id': id,
    'name': name,
    'description': description,
    'category': category,
    'price': price,
    'has_photo': hasPhoto,
    'is_available': isAvailable,
    'is_orderable': isOrderable,
    'unavailable_reason': ?unavailableReason,
    'availability_label': availabilityLabel,
    'stall': stall.toJson(),
  };
}

/// Respons endpoint `POST /v1/ai/chat` (Bow Wow v2).
class AiChatResultDto {
  const AiChatResultDto({
    required this.status,
    this.assistantName = 'Bow Wow',
    required this.conversationId,
    required this.turnIndex,
    required this.reply,
    required this.recommendations,
    required this.quota,
    this.turnUsage,
    this.idempotentReplay = false,
  });

  factory AiChatResultDto.fromJson(Map<String, Object?> json) {
    return AiChatResultDto(
      status: AiResponseStatus.fromWireValue(
        _optStr(json, 'status') ?? 'ai_unavailable',
      ),
      assistantName: _optStr(json, 'assistant_name') ?? 'Bow Wow',
      conversationId: _optStr(json, 'conversation_id') ?? '',
      turnIndex: _optInt(json, 'turn_index') ?? 0,
      reply: _optStr(json, 'reply') ?? '',
      recommendations: _optList(json, 'recommendations')
          .map(
            (e) =>
                AiMenuRecommendationDto.fromJson(Map<String, Object?>.from(e)),
          )
          .toList(),
      quota: AiQuotaSnapshotDto.tryFromJson(json['quota']),
      turnUsage: AiTurnTokenUsageDto.tryFromJson(json['turn_usage']),
      idempotentReplay: json['idempotent_replay'] == true,
    );
  }

  final AiResponseStatus status;
  final String assistantName;
  final String conversationId;
  final int turnIndex;
  final String reply;
  final List<AiMenuRecommendationDto> recommendations;
  final AiQuotaSnapshotDto? quota;
  final AiTurnTokenUsageDto? turnUsage;
  final bool idempotentReplay;
}

/// Respons endpoint `GET /v1/ai/status` (Bow Wow v2).
class AiStatusSnapshotDto {
  const AiStatusSnapshotDto({
    this.apiContractVersion = 2,
    this.assistantName = 'Bow Wow',
    required this.providerEnabled,
    required this.providerReady,
    required this.reasonCode,
    required this.reasonMessage,
    this.quota,
  });

  factory AiStatusSnapshotDto.fromJson(Map<String, Object?> json) {
    return AiStatusSnapshotDto(
      apiContractVersion: _optInt(json, 'api_contract_version') ?? 2,
      assistantName: _optStr(json, 'assistant_name') ?? 'Bow Wow',
      providerEnabled: json['provider_enabled'] == true,
      providerReady: json['provider_ready'] == true,
      reasonCode: _optStr(json, 'reason_code') ?? '',
      reasonMessage: _optStr(json, 'reason_message') ?? '',
      quota: AiQuotaSnapshotDto.tryFromJson(json['quota']),
    );
  }

  final int apiContractVersion;
  final String assistantName;
  final bool providerEnabled;
  final bool providerReady;
  final String reasonCode;
  final String reasonMessage;
  final AiQuotaSnapshotDto? quota;
}

/// Ringkasan percakapan dari server (`GET /v1/ai/conversations`).
class AiConversationSummaryDto {
  const AiConversationSummaryDto({
    required this.id,
    required this.turnCount,
    required this.createdAt,
    required this.updatedAt,
    this.title,
  });

  factory AiConversationSummaryDto.fromJson(Map<String, Object?> json) {
    return AiConversationSummaryDto(
      id: _optStr(json, 'id') ?? '',
      title: _optStr(json, 'title'),
      turnCount: _optInt(json, 'turn_count') ?? 0,
      createdAt: _optStr(json, 'created_at') ?? '',
      updatedAt: _optStr(json, 'updated_at') ?? '',
    );
  }

  final String id;
  final String? title;
  final int turnCount;
  final String createdAt;
  final String updatedAt;

  String get displayTitle =>
      (title == null || title!.trim().isEmpty) ? 'Percakapan tanpa judul' : title!.trim();

  AiConversationSummaryDto copyWith({
    String? title,
    int? turnCount,
    String? updatedAt,
  }) => AiConversationSummaryDto(
    id: id,
    title: title ?? this.title,
    turnCount: turnCount ?? this.turnCount,
    createdAt: createdAt,
    updatedAt: updatedAt ?? this.updatedAt,
  );
}

/// Cursor paginasi daftar percakapan (`GET /v1/ai/conversations`).
class AiConversationCursorDto {
  const AiConversationCursorDto({required this.updatedAt, required this.id});

  static AiConversationCursorDto? tryFromJson(Object? raw) {
    if (raw is! Map) return null;
    final json = Map<String, Object?>.from(raw);
    final updatedAt = _optStr(json, 'updated_at');
    final id = _optStr(json, 'id');
    if (updatedAt == null || id == null) return null;
    return AiConversationCursorDto(updatedAt: updatedAt, id: id);
  }

  final String updatedAt;
  final String id;
}

/// Halaman daftar percakapan dari `GET /v1/ai/conversations`.
class AiConversationListPageDto {
  const AiConversationListPageDto({
    required this.conversations,
    this.hasMore = false,
    this.totalCount = 0,
    this.nextCursor,
    this.isAuthoritative = true,
  });

  factory AiConversationListPageDto.fromJson(Map<String, Object?> json) {
    final hasConversationsKey = json.containsKey('conversations');
    final list = _optList(json, 'conversations')
        .map((e) => AiConversationSummaryDto.fromJson(Map<String, Object?>.from(e)))
        .where((c) => c.id.isNotEmpty)
        .toList();
    return AiConversationListPageDto(
      conversations: list,
      hasMore: json['has_more'] == true,
      totalCount: _optInt(json, 'total_count') ?? list.length,
      nextCursor: AiConversationCursorDto.tryFromJson(json['next_cursor']),
      isAuthoritative: hasConversationsKey,
    );
  }

  final List<AiConversationSummaryDto> conversations;
  final bool hasMore;
  final int totalCount;
  final AiConversationCursorDto? nextCursor;

  /// Bernilai `false` jika payload respons tidak memuat key `conversations`
  /// (mis. stub respons kosong) agar rekonsiliasi tidak keliru menghapus sesi aktif.
  final bool isAuthoritative;
}

/// Cursor paginasi pesan historis (`GET /v1/ai/conversations/:id/messages`, MC-001).
class AiMessageCursorDto {
  const AiMessageCursorDto({
    required this.beforeTurnIndex,
    required this.beforeRole,
    required this.beforeId,
  });

  static AiMessageCursorDto? tryFromJson(Object? raw) {
    if (raw is! Map) return null;
    final json = Map<String, Object?>.from(raw);
    final turn = _optInt(json, 'before_turn_index');
    final role = _optStr(json, 'before_role');
    final id = _optStr(json, 'before_id');
    if (turn == null || turn < 1 || role == null || id == null) return null;
    return AiMessageCursorDto(
      beforeTurnIndex: turn,
      beforeRole: role,
      beforeId: id,
    );
  }

  final int beforeTurnIndex;
  final String beforeRole;
  final String beforeId;
}

/// Hasil penghapusan riwayat percakapan di server (`DELETE /v1/ai/conversations/:id`).
class AiDeleteHistoryResultDto {
  const AiDeleteHistoryResultDto({
    required this.deleted,
    required this.conversationId,
    required this.deletedMessages,
    required this.scrubbedSnapshots,
  });

  factory AiDeleteHistoryResultDto.fromJson(Map<String, Object?> json) {
    return AiDeleteHistoryResultDto(
      deleted: json['deleted'] == true,
      conversationId: _optStr(json, 'conversation_id') ?? '',
      deletedMessages: _optInt(json, 'deleted_messages') ?? 0,
      scrubbedSnapshots: _optInt(json, 'scrubbed_snapshots') ?? 0,
    );
  }

  final bool deleted;
  final String conversationId;
  final int deletedMessages;
  final int scrubbedSnapshots;
}

String? _optStr(Map<String, Object?> json, String key) {
  final raw = json[key];
  if (raw is! String) return null;
  final trimmed = raw.trim();
  return trimmed.isEmpty ? null : trimmed;
}

int? _optInt(Map<String, Object?> json, String key) {
  final raw = json[key];
  if (raw is int) return raw;
  if (raw is num) return raw.toInt();
  if (raw is String) return int.tryParse(raw);
  return null;
}

List<Map<dynamic, dynamic>> _optList(Map<String, Object?> json, String key) {
  final raw = json[key];
  if (raw is! List) return const [];
  return raw.whereType<Map<dynamic, dynamic>>().toList();
}
