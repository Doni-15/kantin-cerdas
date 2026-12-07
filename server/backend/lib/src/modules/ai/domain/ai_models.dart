enum AiResponseStatus {
  aiResponse('ai_response'),
  aiUnavailable('ai_unavailable'),
  quotaExhausted('quota_exhausted');

  const AiResponseStatus(this.wireValue);
  final String wireValue;
}

/// Snapshot otoritatif kuota token harian dari sisi server (`unit: 'tokens'`).
class AiTokenQuotaSnapshot {
  const AiTokenQuotaSnapshot({
    required this.jakartaDate,
    required this.dailyTokenLimit,
    required this.usedTokens,
    required this.reservedTokens,
    required this.remainingTokens,
    required this.resetSchedule,
    required this.nextResetAt,
    required this.projectCapConfigured,
    required this.projectQuotaKnown,
    this.projectDailyTokenCap,
    this.projectRemainingTokens,
  });

  final String jakartaDate;
  final int dailyTokenLimit;
  final int usedTokens;
  final int reservedTokens;
  final int remainingTokens;
  final String resetSchedule;
  final String nextResetAt;
  final bool projectCapConfigured;
  final bool projectQuotaKnown;
  final int? projectDailyTokenCap;
  final int? projectRemainingTokens;

  bool get isExhausted => remainingTokens <= 0;

  factory AiTokenQuotaSnapshot.fromJson(Map<String, Object?> json) =>
      AiTokenQuotaSnapshot(
        jakartaDate: json['jakarta_date'] as String? ?? '',
        dailyTokenLimit: (json['daily_token_limit'] as num?)?.toInt() ?? 0,
        usedTokens: (json['used_tokens'] as num?)?.toInt() ?? 0,
        reservedTokens: (json['reserved_tokens'] as num?)?.toInt() ?? 0,
        remainingTokens: (json['remaining_tokens'] as num?)?.toInt() ?? 0,
        resetSchedule:
            json['reset_schedule'] as String? ?? '00:00 WIB (Asia/Jakarta)',
        nextResetAt: json['next_reset_at'] as String? ?? '',
        projectCapConfigured: json['project_cap_configured'] as bool? ?? false,
        projectQuotaKnown: json['project_quota_known'] as bool? ?? false,
        projectDailyTokenCap: (json['project_daily_token_cap'] as num?)
            ?.toInt(),
        projectRemainingTokens: (json['project_remaining_tokens'] as num?)
            ?.toInt(),
      );

  Map<String, Object?> toJson() => {
    'jakarta_date': jakartaDate,
    'unit': 'tokens',
    'daily_token_limit': dailyTokenLimit,
    'used_tokens': usedTokens,
    'reserved_tokens': reservedTokens,
    'remaining_tokens': remainingTokens,
    'reset_schedule': resetSchedule,
    'next_reset_at': nextResetAt,
    'project_cap_configured': projectCapConfigured,
    'project_quota_known': projectQuotaKnown,
    if (projectQuotaKnown && projectRemainingTokens != null)
      'project_remaining_tokens': projectRemainingTokens,
  };
}

/// Rincian akuntansi user-visible tokens untuk satu turn yang selesai.
class AiTurnTokenUsage {
  const AiTurnTokenUsage({
    required this.userInputTokens,
    required this.userOutputTokens,
    required this.userTotalTokens,
    required this.billedUserTokens,
  });

  final int userInputTokens;
  final int userOutputTokens;
  final int userTotalTokens;
  final int billedUserTokens;

  factory AiTurnTokenUsage.fromJson(Map<String, Object?> json) =>
      AiTurnTokenUsage(
        userInputTokens: (json['user_input_tokens'] as num?)?.toInt() ?? 0,
        userOutputTokens: (json['user_output_tokens'] as num?)?.toInt() ?? 0,
        userTotalTokens: (json['user_total_tokens'] as num?)?.toInt() ?? 0,
        billedUserTokens: (json['billed_user_tokens'] as num?)?.toInt() ?? 0,
      );

  Map<String, Object?> toJson() => {
    'unit': 'tokens',
    'user_input_tokens': userInputTokens,
    'user_output_tokens': userOutputTokens,
    'user_total_tokens': userTotalTokens,
    'billed_user_tokens': billedUserTokens,
  };
}

/// Metadata penggunaan (`usageMetadata`) dari provider untuk satu pemanggilan Gemini (terpisah dari kuota pengguna).
class AiProviderUsageMetadata {
  const AiProviderUsageMetadata({
    this.promptTokenCount,
    this.cachedContentTokenCount,
    this.candidatesTokenCount,
    this.thoughtsTokenCount,
    this.toolUsePromptTokenCount,
    this.totalTokenCount,
    this.modelVersion,
    this.missing = false,
  });

  const AiProviderUsageMetadata.missing({this.modelVersion})
    : promptTokenCount = null,
      cachedContentTokenCount = null,
      candidatesTokenCount = null,
      thoughtsTokenCount = null,
      toolUsePromptTokenCount = null,
      totalTokenCount = null,
      missing = true;

  final int? promptTokenCount;

  /// Subset dari [promptTokenCount]; tidak pernah dijumlahkan ulang ke total.
  final int? cachedContentTokenCount;
  final int? candidatesTokenCount;
  final int? thoughtsTokenCount;
  final int? toolUsePromptTokenCount;
  final int? totalTokenCount;
  final String? modelVersion;
  final bool missing;

  bool get isComplete =>
      !missing &&
      promptTokenCount != null &&
      (totalTokenCount != null || candidatesTokenCount != null);

  bool get isPartial =>
      !missing &&
      !isComplete &&
      (promptTokenCount != null ||
          candidatesTokenCount != null ||
          thoughtsTokenCount != null ||
          toolUsePromptTokenCount != null ||
          totalTokenCount != null);

  /// Total jumlah token tanpa perhitungan ganda.
  int? get effectiveTotalTokens {
    if (missing) return null;
    if (totalTokenCount != null) return totalTokenCount;
    if (promptTokenCount == null &&
        candidatesTokenCount == null &&
        thoughtsTokenCount == null &&
        toolUsePromptTokenCount == null) {
      return null;
    }
    return (promptTokenCount ?? 0) +
        (candidatesTokenCount ?? 0) +
        (thoughtsTokenCount ?? 0) +
        (toolUsePromptTokenCount ?? 0);
  }
}

class AiStallSummary {
  const AiStallSummary({
    required this.id,
    required this.name,
    required this.campus,
    required this.block,
    required this.waitMinutes,
    required this.isOpen,
    required this.ownerIsActive,
  });

  final String id;
  final String name;
  final String campus;
  final String block;
  final int waitMinutes;
  final bool isOpen;
  final bool ownerIsActive;

  factory AiStallSummary.fromJson(Map<String, Object?> json) => AiStallSummary(
    id: json['id'] as String? ?? '',
    name: json['name'] as String? ?? '',
    campus: json['campus'] as String? ?? '',
    block: json['block'] as String? ?? '',
    waitMinutes: (json['wait_minutes'] as num?)?.toInt() ?? 0,
    isOpen: json['is_open'] as bool? ?? false,
    ownerIsActive: json['owner_is_active'] as bool? ?? false,
  );

  Map<String, Object?> toJson() => {
    'id': id,
    'name': name,
    'campus': campus,
    'block': block,
    'wait_minutes': waitMinutes,
    'is_open': isOpen,
    'owner_is_active': ownerIsActive,
  };
}

class AiMenuRecommendation {
  const AiMenuRecommendation({
    required this.id,
    required this.name,
    required this.description,
    required this.category,
    required this.price,
    required this.hasPhoto,
    required this.isAvailable,
    required this.isOrderable,
    required this.stall,
    this.categoryId,
    this.unavailableReason,
  });

  final String id;
  final String name;
  final String description;
  final String category;
  final String? categoryId;
  final int price;
  final bool hasPhoto;
  final bool isAvailable;
  final bool isOrderable;
  final String? unavailableReason;
  final AiStallSummary stall;

  factory AiMenuRecommendation.fromJson(Map<String, Object?> json) {
    final rawStall = json['stall'];
    final stallMap = rawStall is Map<String, Object?>
        ? rawStall
        : Map<String, Object?>.from(rawStall as Map);
    return AiMenuRecommendation(
      id: json['id'] as String? ?? '',
      name: json['name'] as String? ?? '',
      description: json['description'] as String? ?? '',
      category: json['category'] as String? ?? '',
      categoryId: json['category_id'] as String?,
      price: (json['price'] as num?)?.toInt() ?? 0,
      hasPhoto: json['has_photo'] as bool? ?? false,
      isAvailable: json['is_available'] as bool? ?? false,
      isOrderable: json['is_orderable'] as bool? ?? false,
      unavailableReason: json['unavailable_reason'] as String?,
      stall: AiStallSummary.fromJson(stallMap),
    );
  }

  String get availabilityLabel {
    if (isOrderable) return 'Tersedia · Kantin Buka';
    return switch (unavailableReason) {
      'owner_inactive' => 'Kantin Nonaktif (Tidak Dapat Dipesan)',
      'stall_closed' => 'Kantin Tutup (Informasi)',
      'menu_unavailable' => 'Menu Habis (Informasi)',
      _ => 'Tidak Dapat Dipesan',
    };
  }

  Map<String, Object?> toJson() => {
    'id': id,
    'name': name,
    'description': description,
    'category': category,
    if (categoryId != null) 'category_id': categoryId,
    'price': price,
    'has_photo': hasPhoto,
    'is_available': isAvailable,
    'is_orderable': isOrderable,
    'unavailable_reason': unavailableReason,
    'availability_label': availabilityLabel,
    'stall': stall.toJson(),
  };
}

class AiConversationSummary {
  const AiConversationSummary({
    required this.id,
    required this.turnCount,
    required this.createdAt,
    required this.updatedAt,
    this.title,
  });

  final String id;
  final String? title;
  final int turnCount;
  final String createdAt;
  final String updatedAt;

  factory AiConversationSummary.fromJson(Map<String, Object?> json) =>
      AiConversationSummary(
        id: json['id'] as String? ?? '',
        title: json['title'] as String?,
        turnCount: (json['turn_count'] as num?)?.toInt() ?? 0,
        createdAt: json['created_at']?.toString() ?? '',
        updatedAt: json['updated_at']?.toString() ?? '',
      );

  Map<String, Object?> toJson() => {
    'id': id,
    'title': title,
    'turn_count': turnCount,
    'created_at': createdAt,
    'updated_at': updatedAt,
  };
}

class AiConversationCursor {
  const AiConversationCursor({required this.updatedAt, required this.id});

  final String updatedAt;
  final String id;

  static AiConversationCursor? tryFromJson(Object? raw) {
    if (raw is! Map) return null;
    final map = Map<String, Object?>.from(raw);
    final updatedAt = map['updated_at']?.toString().trim() ?? '';
    final id = map['id']?.toString().trim() ?? '';
    if (updatedAt.isEmpty || id.isEmpty) return null;
    return AiConversationCursor(updatedAt: updatedAt, id: id);
  }

  Map<String, Object?> toJson() => {'updated_at': updatedAt, 'id': id};
}

class AiConversationListPage {
  const AiConversationListPage({
    required this.conversations,
    required this.hasMore,
    required this.totalCount,
    this.nextCursor,
  });

  final List<AiConversationSummary> conversations;
  final bool hasMore;
  final int totalCount;
  final AiConversationCursor? nextCursor;

  Map<String, Object?> toJson() => {
    'conversations': [for (final c in conversations) c.toJson()],
    'has_more': hasMore,
    'total_count': totalCount,
    'next_cursor': nextCursor?.toJson(),
  };
}

class AiMessageCursor {
  const AiMessageCursor({
    required this.beforeTurnIndex,
    required this.beforeRole,
    required this.beforeId,
  });

  final int beforeTurnIndex;
  final String beforeRole;
  final String beforeId;

  static AiMessageCursor? tryFromJson(Object? raw) {
    if (raw is! Map) return null;
    final map = Map<String, Object?>.from(raw);
    final turn = (map['before_turn_index'] as num?)?.toInt();
    final role = map['before_role']?.toString().trim() ?? '';
    final id = map['before_id']?.toString().trim() ?? '';
    if (turn == null || turn < 1 || role.isEmpty || id.isEmpty) return null;
    return AiMessageCursor(
      beforeTurnIndex: turn,
      beforeRole: role,
      beforeId: id,
    );
  }

  Map<String, Object?> toJson() => {
    'before_turn_index': beforeTurnIndex,
    'before_role': beforeRole,
    'before_id': beforeId,
  };
}

class AiConversationMessageRecord {
  const AiConversationMessageRecord({
    required this.id,
    required this.turnIndex,
    required this.role,
    required this.content,
    required this.recommendations,
    required this.createdAt,
    this.expiresAt,
  });

  final String id;
  final int turnIndex;
  final String role; // 'user' | 'assistant'
  final String content;
  final List<AiMenuRecommendation> recommendations;
  final String createdAt;
  final String? expiresAt;

  factory AiConversationMessageRecord.fromJson(Map<String, Object?> json) {
    final rawRecs = json['recommendations'];
    final recs = rawRecs is List
        ? [
            for (final item in rawRecs)
              if (item is Map)
                AiMenuRecommendation.fromJson(Map<String, Object?>.from(item)),
          ]
        : const <AiMenuRecommendation>[];
    final rawExpires = json['expires_at']?.toString().trim();
    return AiConversationMessageRecord(
      id: json['id'] as String? ?? '',
      turnIndex: (json['turn_index'] as num?)?.toInt() ?? 0,
      role: json['role'] as String? ?? 'user',
      content: json['content'] as String? ?? '',
      recommendations: recs,
      createdAt: json['created_at']?.toString() ?? '',
      expiresAt: (rawExpires == null || rawExpires.isEmpty) ? null : rawExpires,
    );
  }

  Map<String, Object?> toJson() => {
    'id': id,
    'turn_index': turnIndex,
    'role': role,
    'content': content,
    'recommendations': [for (final item in recommendations) item.toJson()],
    'created_at': createdAt,
    if (expiresAt != null) 'expires_at': expiresAt,
  };
}

class AiConversationMessagesPage {
  const AiConversationMessagesPage({
    required this.conversation,
    required this.messages,
    required this.hasMore,
    this.nextCursor,
  });

  final AiConversationSummary conversation;
  final List<AiConversationMessageRecord> messages;
  final bool hasMore;
  final AiMessageCursor? nextCursor;

  Map<String, Object?> toJson() => {
    'conversation': conversation.toJson(),
    'messages': [for (final m in messages) m.toJson()],
    'has_more': hasMore,
    'next_cursor': nextCursor?.toJson(),
  };
}

class AiChatResult {
  const AiChatResult({
    required this.status,
    required this.conversationId,
    required this.turnIndex,
    required this.reply,
    required this.recommendations,
    required this.quota,
    this.turnUsage,
    this.idempotentReplay = false,
  });

  static const String productName = 'Bow Wow';

  final AiResponseStatus status;
  final String conversationId;
  final int turnIndex;
  final String reply;
  final List<AiMenuRecommendation> recommendations;
  final AiTokenQuotaSnapshot quota;
  final AiTurnTokenUsage? turnUsage;
  final bool idempotentReplay;

  factory AiChatResult.fromSnapshot(
    Map<String, Object?> snapshot, {
    required AiTokenQuotaSnapshot quota,
    bool idempotentReplay = false,
  }) {
    final rawRecs = snapshot['recommendations'];
    final recs = rawRecs is List
        ? [
            for (final item in rawRecs)
              if (item is Map)
                AiMenuRecommendation.fromJson(Map<String, Object?>.from(item)),
          ]
        : const <AiMenuRecommendation>[];
    final rawUsage = snapshot['turn_usage'];
    final usage = rawUsage is Map
        ? AiTurnTokenUsage.fromJson(Map<String, Object?>.from(rawUsage))
        : null;
    return AiChatResult(
      status: AiResponseStatus.aiResponse,
      conversationId: snapshot['conversation_id'] as String? ?? '',
      turnIndex: (snapshot['turn_index'] as num?)?.toInt() ?? 0,
      reply: snapshot['reply'] as String? ?? '',
      recommendations: recs,
      quota: quota,
      turnUsage: usage,
      idempotentReplay: idempotentReplay,
    );
  }

  Map<String, Object?> toJson() => {
    'status': status.wireValue,
    'assistant_name': productName,
    'conversation_id': conversationId,
    'turn_index': turnIndex,
    'reply': reply,
    'recommendations': [for (final item in recommendations) item.toJson()],
    'quota': quota.toJson(),
    if (turnUsage != null) 'turn_usage': turnUsage!.toJson(),
    'idempotent_replay': idempotentReplay,
    'transaction_capabilities': const {
      'can_modify_cart': false,
      'can_checkout': false,
      'action': 'view_detail_only',
    },
  };
}

class AiStatusSnapshot {
  const AiStatusSnapshot({
    required this.providerEnabled,
    required this.providerReady,
    required this.reasonCode,
    required this.reasonMessage,
    required this.quota,
  });

  static const int apiContractVersion = 2;
  static const String productName = 'Bow Wow';

  final bool providerEnabled;
  final bool providerReady;
  final String reasonCode;
  final String reasonMessage;
  final AiTokenQuotaSnapshot quota;

  Map<String, Object?> toJson() => {
    'api_contract_version': apiContractVersion,
    'assistant_name': productName,
    'provider_enabled': providerEnabled,
    'provider_ready': providerReady,
    'reason_code': reasonCode,
    'reason_message': reasonMessage,
    'quota': quota.toJson(),
  };
}
