import 'package:kantin_cerdas_backend/src/modules/ai/domain/ai_errors.dart';
import 'package:kantin_cerdas_backend/src/modules/ai/domain/ai_models.dart';
import 'package:kantin_cerdas_backend/src/modules/ai/domain/ai_provider.dart';
import 'package:kantin_cerdas_backend/src/modules/ai/domain/ai_provider_config.dart';
import 'package:kantin_cerdas_backend/src/modules/ai/domain/ai_store.dart';
import 'package:kantin_cerdas_backend/src/modules/ai/domain/ai_tool_contracts.dart';

class FakeStallData {
  const FakeStallData({
    required this.id,
    required this.name,
    required this.campus,
    required this.block,
    required this.waitMinutes,
    required this.isOpen,
    required this.ownerIsActive,
    this.isAcceptingOrders = true,
    this.schedules = const [],
  });

  final String id;
  final String name;
  final String campus;
  final String block;
  final int waitMinutes;
  final bool isOpen;
  final bool ownerIsActive;
  final bool isAcceptingOrders;
  final List<Map<String, Object?>> schedules;

  AiStallSummary toSummary() => AiStallSummary(
    id: id,
    name: name,
    campus: campus,
    block: block,
    waitMinutes: waitMinutes,
    isOpen: isOpen,
    ownerIsActive: ownerIsActive,
  );
}

class FakeBowWowRetrievalStore implements AiRetrievalStore {
  FakeBowWowRetrievalStore({
    List<FakeStallData>? stalls,
    List<AiMenuRecommendation>? items,
  }) : stalls = stalls ?? defaultStalls,
       items = items ?? defaultItems;

  static const stallBuAniId = '44444444-4444-4444-4444-444444444401';
  static const stallKopiTutupId = '44444444-4444-4444-4444-444444444402';
  static const stallNonaktifId = '44444444-4444-4444-4444-444444444403';

  static const menuNasiGorengId = '77777777-7777-7777-7777-777777777701';
  static const menuAyamGeprekId = '77777777-7777-7777-7777-777777777702';
  static const menuEsTehId = '77777777-7777-7777-7777-777777777703';
  static const menuBaksoHabisId = '77777777-7777-7777-7777-777777777704';
  static const menuKopiTutupId = '77777777-7777-7777-7777-777777777705';
  static const menuNonaktifId = '77777777-7777-7777-7777-777777777706';

  static final List<FakeStallData> defaultStalls = [
    const FakeStallData(
      id: stallBuAniId,
      name: 'Kantin Bu Ani',
      campus: 'Kampus Utama',
      block: 'Blok A',
      waitMinutes: 8,
      isOpen: true,
      ownerIsActive: true,
      isAcceptingOrders: true,
      schedules: [
        {
          'day_of_week': 1,
          'is_open': true,
          'open_time': '08:00',
          'close_time': '17:00',
        },
      ],
    ),
    const FakeStallData(
      id: stallKopiTutupId,
      name: 'Kedai Kopi Senja',
      campus: 'Kampus Utama',
      block: 'Blok B',
      waitMinutes: 5,
      isOpen: false,
      ownerIsActive: true,
      isAcceptingOrders: false,
      schedules: [
        {
          'day_of_week': 1,
          'is_open': true,
          'open_time': '10:00',
          'close_time': '18:00',
        },
      ],
    ),
    const FakeStallData(
      id: stallNonaktifId,
      name: 'Kantin Lama Nonaktif',
      campus: 'Kampus Utama',
      block: 'Blok C',
      waitMinutes: 15,
      isOpen: true,
      ownerIsActive: false,
      isAcceptingOrders: false,
    ),
  ];

  static final List<AiMenuRecommendation> defaultItems = [
    AiMenuRecommendation(
      id: menuNasiGorengId,
      name: 'Nasi Goreng Kampung',
      description: 'Nasi goreng gurih dengan telur mata sapi',
      category: 'Makanan Berat',
      price: 15000,
      hasPhoto: true,
      isAvailable: true,
      isOrderable: true,
      stall: defaultStalls[0].toSummary(),
    ),
    AiMenuRecommendation(
      id: menuAyamGeprekId,
      name: 'Ayam Geprek Sambal Bawang',
      description: 'Ayam crispy dengan sambal bawang pedas dan nasi hangat',
      category: 'Makanan Berat',
      price: 18000,
      hasPhoto: true,
      isAvailable: true,
      isOrderable: true,
      stall: defaultStalls[0].toSummary(),
    ),
    AiMenuRecommendation(
      id: menuEsTehId,
      name: 'Es Teh Manis',
      description: 'Teh segar dingin pelepas dahaga',
      category: 'Minuman',
      price: 5000,
      hasPhoto: false,
      isAvailable: true,
      isOrderable: true,
      stall: defaultStalls[0].toSummary(),
    ),
    AiMenuRecommendation(
      id: menuBaksoHabisId,
      name: 'Bakso Urat Komplit',
      description: 'Kuah kaldu sapi hangat',
      category: 'Makanan Berat',
      price: 16000,
      hasPhoto: false,
      isAvailable: false,
      isOrderable: false,
      unavailableReason: 'menu_unavailable',
      stall: defaultStalls[0].toSummary(),
    ),
    AiMenuRecommendation(
      id: menuKopiTutupId,
      name: 'Es Kopi Susu Gula Aren',
      description: 'Kopi susu manis khas kampus',
      category: 'Minuman',
      price: 12000,
      hasPhoto: true,
      isAvailable: true,
      isOrderable: false,
      unavailableReason: 'stall_closed',
      stall: defaultStalls[1].toSummary(),
    ),
    AiMenuRecommendation(
      id: menuNonaktifId,
      name: 'Menu Nonaktif',
      description: 'Harus selalu tersaring karena owner tidak aktif',
      category: 'Makanan Berat',
      price: 10000,
      hasPhoto: false,
      isAvailable: true,
      isOrderable: false,
      unavailableReason: 'owner_inactive',
      stall: defaultStalls[2].toSummary(),
    ),
  ];

  final List<FakeStallData> stalls;
  final List<AiMenuRecommendation> items;
  final List<AiMenuQueryInput> menuQueries = [];
  final List<AiStallQueryInput> stallQueries = [];
  final List<List<String>> byIdLookups = [];
  final List<AiAggregateCatalogInput> aggregateQueries = [];

  Object? nextError;

  @override
  Future<Map<String, Object?>> queryMenuItems(AiMenuQueryInput input) async {
    if (nextError != null) {
      final err = nextError!;
      nextError = null;
      throw err;
    }
    menuQueries.add(input);
    var list = items.where((m) => m.stall.ownerIsActive).toList();
    if (input.availability == 'orderable_only') {
      list = list.where((m) => m.isOrderable).toList();
    } else if (input.availability == 'unavailable_only') {
      list = list.where((m) => !m.isOrderable).toList();
    }
    if (input.stallId != null) {
      list = list.where((m) => m.stall.id == input.stallId).toList();
    }
    if (input.stallName != null) {
      final q = input.stallName!.toLowerCase();
      list = list
          .where((m) => m.stall.name.toLowerCase().contains(q))
          .toList();
    }
    if (input.excludeStallIds.isNotEmpty) {
      list = list
          .where((m) => !input.excludeStallIds.contains(m.stall.id))
          .toList();
    }
    if (input.excludeStallNames.isNotEmpty) {
      list = list
          .where(
            (m) => !input.excludeStallNames.any(
              (ex) => m.stall.name.toLowerCase().contains(ex.toLowerCase()),
            ),
          )
          .toList();
    }
    if (input.category != null) {
      final q = input.category!.toLowerCase();
      list = list.where((m) => m.category.toLowerCase().contains(q)).toList();
    }
    if (input.excludeCategories.isNotEmpty) {
      list = list
          .where(
            (m) => !input.excludeCategories.any(
              (ex) => m.category.toLowerCase().contains(ex.toLowerCase()),
            ),
          )
          .toList();
    }
    if (input.campus != null) {
      final q = input.campus!.toLowerCase();
      list = list
          .where((m) => m.stall.campus.toLowerCase().contains(q))
          .toList();
    }
    if (input.block != null) {
      final q = input.block!.toLowerCase();
      list = list
          .where((m) => m.stall.block.toLowerCase().contains(q))
          .toList();
    }
    if (input.minPrice != null) {
      list = list.where((m) => m.price >= input.minPrice!).toList();
    }
    if (input.maxPrice != null) {
      list = list.where((m) => m.price <= input.maxPrice!).toList();
    }
    if (input.maxWaitMinutes != null) {
      list = list
          .where((m) => m.stall.waitMinutes <= input.maxWaitMinutes!)
          .toList();
    }
    if (input.searchText != null && input.searchText!.trim().isNotEmpty) {
      final tokens = input.searchText!
          .toLowerCase()
          .split(RegExp(r'\s+'))
          .where((t) => t.isNotEmpty)
          .toList();
      list = list.where((m) {
        final hay =
            '${m.name} ${m.description} ${m.category} ${m.stall.name}'
                .toLowerCase();
        if (input.searchMode == 'any_term') {
          return tokens.any(hay.contains);
        }
        return tokens.every(hay.contains);
      }).toList();
    }
    if (input.excludeTerms.isNotEmpty) {
      list = list.where((m) {
        final hay =
            '${m.name} ${m.description} ${m.category} ${m.stall.name}'
                .toLowerCase();
        return !input.excludeTerms.any((t) => hay.contains(t.toLowerCase()));
      }).toList();
    }

    switch (input.sortBy) {
      case 'price_asc':
        list.sort((a, b) => a.price.compareTo(b.price));
      case 'price_desc':
        list.sort((a, b) => b.price.compareTo(a.price));
      case 'wait_asc':
        list.sort((a, b) => a.stall.waitMinutes.compareTo(b.stall.waitMinutes));
      case 'name_asc':
        list.sort((a, b) => a.name.compareTo(b.name));
      default:
        list.sort((a, b) {
          if (a.isOrderable != b.isOrderable) return a.isOrderable ? -1 : 1;
          return a.price.compareTo(b.price);
        });
    }

    final total = list.length;
    final paged = list.skip(input.offset).take(input.limit).toList();
    return {
      'total_count': total,
      'returned_count': paged.length,
      'has_more': input.offset + paged.length < total,
      'items': [for (final item in paged) item.toJson()],
    };
  }

  @override
  Future<Map<String, Object?>> queryStalls(AiStallQueryInput input) async {
    if (nextError != null) {
      final err = nextError!;
      nextError = null;
      throw err;
    }
    stallQueries.add(input);
    var list = stalls.where((s) => s.ownerIsActive).toList();
    if (input.searchText != null && input.searchText!.trim().isNotEmpty) {
      final q = input.searchText!.toLowerCase();
      list = list
          .where(
            (s) =>
                s.name.toLowerCase().contains(q) ||
                s.campus.toLowerCase().contains(q) ||
                s.block.toLowerCase().contains(q),
          )
          .toList();
    }
    if (input.campus != null) {
      final q = input.campus!.toLowerCase();
      list = list.where((s) => s.campus.toLowerCase().contains(q)).toList();
    }
    if (input.block != null) {
      final q = input.block!.toLowerCase();
      list = list.where((s) => s.block.toLowerCase().contains(q)).toList();
    }
    if (input.isOpen != null) {
      list = list.where((s) => s.isOpen == input.isOpen).toList();
    }
    if (input.acceptingOrdersOnly == true) {
      list = list.where((s) => s.isOpen && s.isAcceptingOrders).toList();
    }
    final total = list.length;
    final paged = list.skip(input.offset).take(input.limit).toList();
    return {
      'total_count': total,
      'returned_count': paged.length,
      'has_more': input.offset + paged.length < total,
      'stalls': [
        for (final s in paged)
          {
            'id': s.id,
            'name': s.name,
            'campus': s.campus,
            'block': s.block,
            'wait_minutes': s.waitMinutes,
            'is_open': s.isOpen,
            'is_accepting_orders': s.isAcceptingOrders,
            'orderable_menu_count': items
                .where((m) => m.stall.id == s.id && m.isOrderable)
                .length,
            if (input.includeCategories)
              'categories': items
                  .where((m) => m.stall.id == s.id)
                  .map((m) => m.category)
                  .toSet()
                  .toList(),
            if (input.includeSchedules) 'schedules': s.schedules,
          },
      ],
    };
  }

  @override
  Future<Map<String, Object?>> getMenuItemsByIds(List<String> menuIds) async {
    if (nextError != null) {
      final err = nextError!;
      nextError = null;
      throw err;
    }
    byIdLookups.add(List.of(menuIds));
    final found = <AiMenuRecommendation>[];
    final missing = <String>[];
    for (final id in menuIds) {
      final match = items.where((m) => m.id == id && m.stall.ownerIsActive);
      if (match.isNotEmpty) {
        found.add(match.first);
      } else {
        missing.add(id);
      }
    }
    return {
      'items': [for (final item in found) item.toJson()],
      'missing_ids': missing,
    };
  }

  @override
  Future<Map<String, Object?>> aggregateCatalog(
    AiAggregateCatalogInput input,
  ) async {
    if (nextError != null) {
      final err = nextError!;
      nextError = null;
      throw err;
    }
    aggregateQueries.add(input);
    final activeItems = items.where((m) => m.stall.ownerIsActive).toList();
    final filtered = activeItems.where((m) {
      if (input.availability == 'orderable_only' && !m.isOrderable) {
        return false;
      }
      if (input.availability == 'unavailable_only' && m.isOrderable) {
        return false;
      }
      if (input.maxPrice != null && m.price > input.maxPrice!) return false;
      if (input.minPrice != null && m.price < input.minPrice!) return false;
      return true;
    }).toList();
    final prices = filtered.map((m) => m.price).toList()..sort();
    return {
      'entity': input.entity,
      'group_by': input.groupBy,
      'total_count': filtered.length,
      'min_price': prices.isEmpty ? null : prices.first,
      'max_price': prices.isEmpty ? null : prices.last,
      'avg_price': prices.isEmpty
          ? null
          : (prices.reduce((a, b) => a + b) / prices.length).round(),
      'groups': const <Map<String, Object?>>[],
    };
  }
}

class _ConvState {
  _ConvState({
    required this.id,
    required this.customerId,
    required DateTime createdAt,
  }) : createdAt = createdAt.toUtc(),
       updatedAt = createdAt.toUtc();

  final String id;
  final String customerId;
  final DateTime createdAt;
  DateTime updatedAt;
  String? title;
  int turnCount = 0;
  bool deleted = false;
  final List<AiConversationMessageRecord> messages = [];
}

class _IdemRow {
  _IdemRow({
    required this.customerId,
    required this.key,
    required this.requestHash,
    required this.status,
    required this.claimToken,
    this.conversationId,
  });

  final String customerId;
  final String key;
  final String requestHash;
  String status; // claimed | settled | failed
  String? claimToken;
  String? conversationId;
  Map<String, Object?>? responseSnapshot;
  bool snapshotScrubbed = false;
}

class _ReservationRow {
  _ReservationRow({
    required this.id,
    required this.customerId,
    required this.idempotencyKey,
    required this.claimToken,
    required this.jakartaDate,
    required this.reservedUserTokens,
    required this.userInputTokens,
  });

  final String id;
  final String customerId;
  final String idempotencyKey;
  final String claimToken;
  final String jakartaDate;
  final int reservedUserTokens;
  final int userInputTokens;
  String status = 'active';
  int reservedProviderTokens = 0;
  int actualProviderTokens = 0;
}

class FakeInvocationRecord {
  FakeInvocationRecord({
    required this.id,
    required this.reservationId,
    required this.iterationIndex,
    required this.conservativeTokens,
  });

  final String id;
  final String reservationId;
  final int iterationIndex;
  final int conservativeTokens;
  String executionState = 'potentially_dispatched';
  int settledProviderTokens = 0;
  int? measuredPrompt;
  int? measuredCandidates;
  int? measuredThoughts;
  int? measuredTotal;
  String? modelVersion;
}

/// Implementasi [AiStore] in-memory yang mencerminkan seluruh RPC PostgreSQL Bow Wow
/// untuk akuntansi token, idempotency, reservasi, pemanggilan provider, dan percakapan.
class FakeBowWowStore implements AiStore {
  FakeBowWowStore({
    this.defaultPolicyUserTokenLimit = 4000,
    this.policyConfigured = true,
  });

  int defaultPolicyUserTokenLimit;
  bool policyConfigured;

  int _seq = 0;
  final Map<String, ({int used, int reserved})> _userDaily = {};
  final Map<String, ({int used, int reserved, int unmeasured})> _projectDaily =
      {};
  final Map<String, _ConvState> _conversations = {};
  final Map<String, _IdemRow> _idempotency = {};
  final Map<String, _ReservationRow> _reservations = {};
  final Map<String, FakeInvocationRecord> invocations = {};
  final Set<String> _lockedConversations = {};

  String? forceSettleError;

  String _jakartaDate(DateTime? now) {
    final dt = (now ?? DateTime.now()).toUtc().add(const Duration(hours: 7));
    final y = dt.year.toString().padLeft(4, '0');
    final m = dt.month.toString().padLeft(2, '0');
    final d = dt.day.toString().padLeft(2, '0');
    return '$y-$m-$d';
  }

  String _userKey(String customerId, String date) => '$customerId|$date';
  String _idemKey(String customerId, String key) => '$customerId|$key';

  int _effectiveLimit(int? override) =>
      override ?? (policyConfigured ? defaultPolicyUserTokenLimit : 0);

  ({int used, int reserved}) userUsageFor(String customerId, {DateTime? now}) {
    final d = _jakartaDate(now);
    return _userDaily[_userKey(customerId, d)] ?? (used: 0, reserved: 0);
  }

  ({int used, int reserved, int unmeasured}) projectUsageFor({DateTime? now}) {
    final d = _jakartaDate(now);
    return _projectDaily[d] ?? (used: 0, reserved: 0, unmeasured: 0);
  }

  void seedUserUsage(
    String customerId, {
    required int used,
    int reserved = 0,
    DateTime? now,
  }) {
    final d = _jakartaDate(now);
    _userDaily[_userKey(customerId, d)] = (used: used, reserved: reserved);
  }

  void seedProjectUsage({
    required int used,
    int reserved = 0,
    int unmeasured = 0,
    DateTime? now,
  }) {
    final d = _jakartaDate(now);
    _projectDaily[d] = (used: used, reserved: reserved, unmeasured: unmeasured);
  }

  void markConversationBusy(String conversationId, bool busy) {
    if (busy) {
      _lockedConversations.add(conversationId);
    } else {
      _lockedConversations.remove(conversationId);
    }
  }

  void scrubSnapshotFor(String customerId, String idempotencyKey) {
    final row = _idempotency[_idemKey(customerId, idempotencyKey)];
    if (row != null) {
      row.responseSnapshot = null;
      row.snapshotScrubbed = true;
    }
  }

  AiTokenQuotaSnapshot _snapshot(
    String customerId,
    String date, {
    int? dailyUserTokenLimitOverride,
    int? projectDailyTokenCapOverride,
  }) {
    final limit = _effectiveLimit(dailyUserTokenLimitOverride);
    final u = _userDaily[_userKey(customerId, date)] ?? (used: 0, reserved: 0);
    final p = _projectDaily[date] ?? (used: 0, reserved: 0, unmeasured: 0);
    final cap = projectDailyTokenCapOverride ?? 0;
    final rem = (limit - u.used - u.reserved).clamp(0, limit);
    final pRem = cap > 0
        ? (cap - p.used - p.reserved - p.unmeasured).clamp(0, cap)
        : null;
    return AiTokenQuotaSnapshot(
      jakartaDate: date,
      dailyTokenLimit: limit,
      usedTokens: u.used,
      reservedTokens: u.reserved,
      remainingTokens: rem,
      resetSchedule: '00:00 WIB (Asia/Jakarta)',
      nextResetAt: '${date}T17:00:00Z',
      projectCapConfigured: cap > 0,
      projectQuotaKnown: cap > 0,
      projectDailyTokenCap: cap > 0 ? cap : null,
      projectRemainingTokens: pRem,
    );
  }

  @override
  Future<AiTokenQuotaSnapshot> getTokenQuotaStatus(
    String customerId, {
    int? dailyUserTokenLimitOverride,
    int? projectDailyTokenCapOverride,
    DateTime? now,
  }) async {
    return _snapshot(
      customerId,
      _jakartaDate(now),
      dailyUserTokenLimitOverride: dailyUserTokenLimitOverride,
      projectDailyTokenCapOverride: projectDailyTokenCapOverride,
    );
  }

  @override
  Future<AiClaimOutcome> lookupOrClaimChatTurn({
    required String customerId,
    required String idempotencyKey,
    required String requestHash,
    String? conversationId,
    required bool providerReady,
    int? dailyUserTokenLimitOverride,
    int? projectDailyTokenCapOverride,
    int? maxOutputTokensOverride,
    int? reservationTtlSecondsOverride,
    int historyLimit = 20,
    DateTime? now,
  }) async {
    final date = _jakartaDate(now);
    final quota = _snapshot(
      customerId,
      date,
      dailyUserTokenLimitOverride: dailyUserTokenLimitOverride,
      projectDailyTokenCapOverride: projectDailyTokenCapOverride,
    );

    final existing = _idempotency[_idemKey(customerId, idempotencyKey)];
    if (existing != null) {
      if (existing.requestHash != requestHash) {
        return AiClaimOutcome(
          outcome: 'idempotency_conflict',
          reason: 'idempotency_conflict',
          quota: quota,
        );
      }
      if (existing.status == 'settled') {
        if (existing.responseSnapshot != null && !existing.snapshotScrubbed) {
          return AiClaimOutcome(
            outcome: 'idempotent_replay',
            conversationId: existing.conversationId,
            jakartaDate: date,
            responseSnapshot: existing.responseSnapshot,
            quota: quota,
          );
        }
        return AiClaimOutcome(
          outcome: 'settled_snapshot_unavailable',
          reason: 'settled_snapshot_unavailable',
          conversationId: existing.conversationId,
          jakartaDate: date,
          quota: quota,
        );
      }
      if (existing.status == 'claimed') {
        return AiClaimOutcome(
          outcome: 'in_progress',
          reason: 'request_in_progress',
          quota: quota,
        );
      }
    }

    if (!providerReady) {
      return AiClaimOutcome(
        outcome: 'provider_unavailable',
        reason: 'provider_unavailable',
        quota: quota,
      );
    }

    if (!policyConfigured && dailyUserTokenLimitOverride == null) {
      return AiClaimOutcome(
        outcome: 'policy_unconfigured',
        reason: 'quota_policy_unconfigured',
        quota: quota,
      );
    }

    if (quota.remainingTokens <= 0) {
      return AiClaimOutcome(
        outcome: 'user_quota_exhausted',
        reason: 'user_quota_exhausted',
        quota: quota,
      );
    }

    final cap = projectDailyTokenCapOverride ?? 0;
    if (cap <= 0 || (quota.projectRemainingTokens ?? 0) <= 0) {
      return AiClaimOutcome(
        outcome: 'project_quota_exhausted',
        reason: 'project_quota_exhausted',
        quota: quota,
      );
    }

    List<AiConversationMessageRecord> history = const [];
    if (conversationId != null) {
      final conv = _conversations[conversationId];
      if (conv == null || conv.customerId != customerId) {
        return AiClaimOutcome(
          outcome: 'conversation_not_found',
          reason: 'conversation_not_found',
          quota: quota,
        );
      }
      if (conv.deleted) {
        return AiClaimOutcome(
          outcome: 'conversation_deleted',
          reason: 'conversation_deleted',
          quota: quota,
        );
      }
      if (_lockedConversations.contains(conversationId)) {
        return AiClaimOutcome(
          outcome: 'conversation_busy',
          reason: 'conversation_busy',
          quota: quota,
        );
      }
      final nowUtc = (now ?? DateTime.now()).toUtc();
      final retained = conv.messages.where((m) {
        final exp = m.expiresAt == null ? null : DateTime.tryParse(m.expiresAt!);
        return exp == null || exp.isAfter(nowUtc);
      }).toList();
      history = retained.length <= historyLimit
          ? retained
          : retained.sublist(retained.length - historyLimit);
    }

    final claimToken = 'claim-${++_seq}';
    _idempotency[_idemKey(customerId, idempotencyKey)] = _IdemRow(
      customerId: customerId,
      key: idempotencyKey,
      requestHash: requestHash,
      status: 'claimed',
      claimToken: claimToken,
      conversationId: conversationId,
    );

    return AiClaimOutcome(
      outcome: 'claimed',
      claimToken: claimToken,
      claimExpiresAt: (now ?? DateTime.now())
          .toUtc()
          .add(Duration(seconds: reservationTtlSecondsOverride ?? 90))
          .toIso8601String(),
      conversationId: conversationId,
      jakartaDate: date,
      history: history,
      quota: quota,
    );
  }

  @override
  Future<AiTokenReservationResult> reserveTurnBudget({
    required String customerId,
    required String idempotencyKey,
    required String claimToken,
    required String configuredModel,
    required int userInputTokens,
    int? dailyUserTokenLimitOverride,
    int? projectDailyTokenCapOverride,
    int? maxOutputTokensOverride,
    int? reservationTtlSecondsOverride,
    DateTime? now,
  }) async {
    final date = _jakartaDate(now);
    final idem = _idempotency[_idemKey(customerId, idempotencyKey)];
    if (idem == null ||
        idem.status != 'claimed' ||
        idem.claimToken != claimToken) {
      return AiTokenReservationResult(
        reserved: false,
        reason: 'stale_claim_fenced',
        quota: _snapshot(
          customerId,
          date,
          dailyUserTokenLimitOverride: dailyUserTokenLimitOverride,
          projectDailyTokenCapOverride: projectDailyTokenCapOverride,
        ),
      );
    }

    if (idem.conversationId != null &&
        _conversations[idem.conversationId!]?.deleted == true) {
      return AiTokenReservationResult(
        reserved: false,
        reason: 'conversation_deleted',
        quota: _snapshot(
          customerId,
          date,
          dailyUserTokenLimitOverride: dailyUserTokenLimitOverride,
          projectDailyTokenCapOverride: projectDailyTokenCapOverride,
        ),
      );
    }

    final limit = _effectiveLimit(dailyUserTokenLimitOverride);
    final u = _userDaily[_userKey(customerId, date)] ?? (used: 0, reserved: 0);
    final available = limit - u.used - u.reserved;
    if (available < userInputTokens + 1) {
      idem.status = 'failed';
      return AiTokenReservationResult(
        reserved: false,
        reason: 'user_quota_exhausted',
        quota: _snapshot(
          customerId,
          date,
          dailyUserTokenLimitOverride: dailyUserTokenLimitOverride,
          projectDailyTokenCapOverride: projectDailyTokenCapOverride,
        ),
      );
    }

    final maxOut = maxOutputTokensOverride ?? 1024;
    final effectiveMaxOut = (available - userInputTokens).clamp(1, maxOut);
    final reservedUser = userInputTokens + effectiveMaxOut;
    _userDaily[_userKey(customerId, date)] = (
      used: u.used,
      reserved: u.reserved + reservedUser,
    );

    final resId = 'res-${++_seq}';
    _reservations[resId] = _ReservationRow(
      id: resId,
      customerId: customerId,
      idempotencyKey: idempotencyKey,
      claimToken: claimToken,
      jakartaDate: date,
      reservedUserTokens: reservedUser,
      userInputTokens: userInputTokens,
    );

    return AiTokenReservationResult(
      reserved: true,
      reason: 'ok',
      reservationId: resId,
      jakartaDate: date,
      reservedUserTokens: reservedUser,
      effectiveMaxOutputTokens: effectiveMaxOut,
      quota: _snapshot(
        customerId,
        date,
        dailyUserTokenLimitOverride: dailyUserTokenLimitOverride,
        projectDailyTokenCapOverride: projectDailyTokenCapOverride,
      ),
    );
  }

  @override
  Future<AiProviderInvocationAuth> beginProviderInvocation({
    required String customerId,
    required String reservationId,
    required String claimToken,
    required int iterationIndex,
    required String invocationKind,
    required String configuredModel,
    required int conservativeTokens,
    int? projectDailyTokenCapOverride,
    DateTime? now,
  }) async {
    final res = _reservations[reservationId];
    if (res == null ||
        res.customerId != customerId ||
        res.status != 'active' ||
        res.claimToken != claimToken) {
      return const AiProviderInvocationAuth(
        authorized: false,
        reason: 'stale_claim_fenced',
      );
    }
    final cap = projectDailyTokenCapOverride ?? 0;
    final p =
        _projectDaily[res.jakartaDate] ?? (used: 0, reserved: 0, unmeasured: 0);
    final available = cap - p.used - p.reserved - p.unmeasured;
    if (cap <= 0 || available < conservativeTokens) {
      return const AiProviderInvocationAuth(
        authorized: false,
        reason: 'project_quota_exhausted',
      );
    }
    _projectDaily[res.jakartaDate] = (
      used: p.used,
      reserved: p.reserved + conservativeTokens,
      unmeasured: p.unmeasured,
    );
    res.reservedProviderTokens += conservativeTokens;
    final invId = 'inv-${++_seq}';
    invocations[invId] = FakeInvocationRecord(
      id: invId,
      reservationId: reservationId,
      iterationIndex: iterationIndex,
      conservativeTokens: conservativeTokens,
    );
    return AiProviderInvocationAuth(
      authorized: true,
      reason: 'ok',
      invocationId: invId,
      conservativeReserveTokens: conservativeTokens,
    );
  }

  @override
  Future<void> completeProviderInvocation({
    required String customerId,
    required String invocationId,
    required String executionState,
    String? actualModelVersion,
    int? measuredPromptTokens,
    int? measuredCachedTokens,
    int? measuredCandidatesTokens,
    int? measuredThoughtsTokens,
    int? measuredToolUsePromptTokens,
    int? measuredTotalTokens,
    int? latencyMs,
    String? errorCode,
    DateTime? now,
  }) async {
    final inv = invocations[invocationId];
    if (inv == null) return;
    final res = _reservations[inv.reservationId]!;
    final p =
        _projectDaily[res.jakartaDate] ?? (used: 0, reserved: 0, unmeasured: 0);
    final nextReserved = (p.reserved - inv.conservativeTokens).clamp(
      0,
      1 << 30,
    );
    inv.executionState = executionState;
    inv.measuredPrompt = measuredPromptTokens;
    inv.measuredCandidates = measuredCandidatesTokens;
    inv.measuredThoughts = measuredThoughtsTokens;
    inv.measuredTotal = measuredTotalTokens;
    inv.modelVersion = actualModelVersion;

    if (executionState == 'not_dispatched') {
      inv.settledProviderTokens = 0;
      _projectDaily[res.jakartaDate] = (
        used: p.used,
        reserved: nextReserved,
        unmeasured: p.unmeasured,
      );
    } else if (executionState == 'completed_measured' &&
        measuredTotalTokens != null) {
      inv.settledProviderTokens = measuredTotalTokens;
      res.actualProviderTokens += measuredTotalTokens;
      _projectDaily[res.jakartaDate] = (
        used: p.used + measuredTotalTokens,
        reserved: nextReserved,
        unmeasured: p.unmeasured,
      );
    } else {
      final liability = (measuredTotalTokens ?? 0) > inv.conservativeTokens
          ? measuredTotalTokens!
          : inv.conservativeTokens;
      inv.settledProviderTokens = liability;
      res.actualProviderTokens += liability;
      _projectDaily[res.jakartaDate] = (
        used: p.used,
        reserved: nextReserved,
        unmeasured: p.unmeasured + liability,
      );
    }
  }

  @override
  Future<AiSettlementResult> settleChatTurn({
    required String customerId,
    required String reservationId,
    required String claimToken,
    required String userMessage,
    required String assistantReply,
    required List<AiMenuRecommendation> recommendations,
    required int userOutputTokens,
    required int toolInvocationCount,
    required int orchestrationIterations,
    int? dailyUserTokenLimitOverride,
    int? projectDailyTokenCapOverride,
    DateTime? now,
  }) async {
    if (forceSettleError != null) {
      final err = forceSettleError!;
      forceSettleError = null;
      throw AiFailure(AiFailureCode.unavailable, err);
    }
    final res = _reservations[reservationId];
    final idem = res == null
        ? null
        : _idempotency[_idemKey(customerId, res.idempotencyKey)];
    if (res == null ||
        idem == null ||
        res.status != 'active' ||
        res.claimToken != claimToken) {
      return AiSettlementResult(
        settled: false,
        alreadySettled: false,
        reason: 'stale_claim_fenced',
        quota: _snapshot(
          customerId,
          _jakartaDate(now),
          dailyUserTokenLimitOverride: dailyUserTokenLimitOverride,
          projectDailyTokenCapOverride: projectDailyTokenCapOverride,
        ),
      );
    }

    if (idem.conversationId != null &&
        _conversations[idem.conversationId!]?.deleted == true) {
      await releaseChatTurn(
        customerId: customerId,
        idempotencyKey: res.idempotencyKey,
        claimToken: claimToken,
        reservationId: reservationId,
        failureReason: 'conversation_deleted',
        dailyUserTokenLimitOverride: dailyUserTokenLimitOverride,
        projectDailyTokenCapOverride: projectDailyTokenCapOverride,
        now: now,
      );
      return AiSettlementResult(
        settled: false,
        alreadySettled: false,
        reason: 'conversation_deleted',
        quota: _snapshot(
          customerId,
          res.jakartaDate,
          dailyUserTokenLimitOverride: dailyUserTokenLimitOverride,
          projectDailyTokenCapOverride: projectDailyTokenCapOverride,
        ),
      );
    }

    final u =
        _userDaily[_userKey(customerId, res.jakartaDate)] ??
        (used: 0, reserved: 0);
    final nextReserved = (u.reserved - res.reservedUserTokens).clamp(
      0,
      1 << 30,
    );
    final rawTotal = res.userInputTokens + userOutputTokens;
    final billed = rawTotal > res.reservedUserTokens
        ? res.reservedUserTokens
        : rawTotal;
    final limit = _effectiveLimit(dailyUserTokenLimitOverride);
    final clampedBilled = billed.clamp(0, limit - u.used);
    _userDaily[_userKey(customerId, res.jakartaDate)] = (
      used: u.used + clampedBilled,
      reserved: nextReserved,
    );
    res.status = 'settled';

    final convId =
        idem.conversationId ??
        '88888888-8888-4888-8888-${(++_seq).toString().padLeft(12, '0')}';
    final settleNow = (now ?? DateTime.now()).toUtc();
    final conv = _conversations.putIfAbsent(
      convId,
      () => _ConvState(
        id: convId,
        customerId: customerId,
        createdAt: settleNow,
      ),
    );
    conv.turnCount += 1;
    conv.updatedAt = settleNow;
    if (conv.title == null) {
      final normalizedTitle = userMessage
          .replaceAll(RegExp(r'[\x00-\x1F\x7F\s]+'), ' ')
          .trim();
      final runes = normalizedTitle.runes.toList();
      conv.title = runes.length > 80
          ? String.fromCharCodes(runes.take(80))
          : (runes.isEmpty ? null : normalizedTitle);
    }
    final isoNow = settleNow.toIso8601String();
    final isoExpires = settleNow.add(const Duration(days: 30)).toIso8601String();
    conv.messages.add(
      AiConversationMessageRecord(
        id: '99999999-9999-4999-8999-${(++_seq).toString().padLeft(12, '0')}',
        turnIndex: conv.turnCount,
        role: 'user',
        content: userMessage,
        recommendations: const [],
        createdAt: isoNow,
        expiresAt: isoExpires,
      ),
    );
    conv.messages.add(
      AiConversationMessageRecord(
        id: '99999999-9999-4999-8999-${(++_seq).toString().padLeft(12, '0')}',
        turnIndex: conv.turnCount,
        role: 'assistant',
        content: assistantReply,
        recommendations: recommendations,
        createdAt: isoNow,
        expiresAt: isoExpires,
      ),
    );

    final turnUsage = AiTurnTokenUsage(
      userInputTokens: res.userInputTokens,
      userOutputTokens: userOutputTokens,
      userTotalTokens: rawTotal,
      billedUserTokens: clampedBilled,
    );

    final snapshot = <String, Object?>{
      'conversation_id': convId,
      'turn_index': conv.turnCount,
      'reply': assistantReply,
      'recommendations': [for (final r in recommendations) r.toJson()],
      'turn_usage': turnUsage.toJson(),
    };
    idem.status = 'settled';
    idem.conversationId = convId;
    idem.responseSnapshot = snapshot;

    return AiSettlementResult(
      settled: true,
      alreadySettled: false,
      reason: 'ok',
      responseSnapshot: snapshot,
      quota: _snapshot(
        customerId,
        res.jakartaDate,
        dailyUserTokenLimitOverride: dailyUserTokenLimitOverride,
        projectDailyTokenCapOverride: projectDailyTokenCapOverride,
      ),
    );
  }

  @override
  Future<AiTokenQuotaSnapshot> releaseChatTurn({
    required String customerId,
    required String idempotencyKey,
    required String claimToken,
    String? reservationId,
    required String failureReason,
    int? dailyUserTokenLimitOverride,
    int? projectDailyTokenCapOverride,
    DateTime? now,
  }) async {
    final idem = _idempotency[_idemKey(customerId, idempotencyKey)];
    if (idem != null &&
        idem.status == 'claimed' &&
        idem.claimToken == claimToken) {
      idem.status = 'failed';
    }
    String date = _jakartaDate(now);
    if (reservationId != null) {
      final res = _reservations[reservationId];
      if (res != null &&
          res.status == 'active' &&
          res.claimToken == claimToken) {
        date = res.jakartaDate;
        final u =
            _userDaily[_userKey(customerId, date)] ?? (used: 0, reserved: 0);
        _userDaily[_userKey(customerId, date)] = (
          used: u.used,
          reserved: (u.reserved - res.reservedUserTokens).clamp(0, 1 << 30),
        );
        res.status = 'released';
      }
    }
    return _snapshot(
      customerId,
      date,
      dailyUserTokenLimitOverride: dailyUserTokenLimitOverride,
      projectDailyTokenCapOverride: projectDailyTokenCapOverride,
    );
  }

  List<AiConversationMessageRecord> _retainedMessages(
    _ConvState conv,
    DateTime nowUtc,
  ) {
    return conv.messages.where((m) {
      final exp = m.expiresAt == null ? null : DateTime.tryParse(m.expiresAt!);
      return exp == null || exp.isAfter(nowUtc);
    }).toList();
  }

  @override
  Future<AiConversationListPage> listConversations(
    String customerId, {
    String? search,
    int limit = 20,
    String? beforeUpdatedAt,
    String? beforeId,
    DateTime? now,
  }) async {
    final nowUtc = (now ?? DateTime.now()).toUtc();
    final q = search?.trim().toLowerCase();
    final matched = _conversations.values.where((c) {
      if (c.customerId != customerId || c.deleted || c.turnCount <= 0) {
        return false;
      }
      if (_retainedMessages(c, nowUtc).isEmpty) return false;
      if (q != null && q.isNotEmpty) {
        return (c.title ?? '').toLowerCase().contains(q);
      }
      return true;
    }).toList()
      ..sort((a, b) {
        final cmp = b.updatedAt.compareTo(a.updatedAt);
        return cmp != 0 ? cmp : b.id.compareTo(a.id);
      });

    final totalCount = matched.length;
    final cursorTs = beforeUpdatedAt == null
        ? null
        : DateTime.tryParse(beforeUpdatedAt)?.toUtc();
    final filtered = (cursorTs != null && beforeId != null)
        ? matched.where((c) {
            final cmp = c.updatedAt.compareTo(cursorTs);
            if (cmp < 0) return true;
            if (cmp > 0) return false;
            return c.id.compareTo(beforeId) < 0;
          }).toList()
        : matched;

    final hasMore = filtered.length > limit;
    final page = filtered.take(limit).toList();
    final last = page.isEmpty ? null : page.last;
    return AiConversationListPage(
      conversations: [
        for (final c in page)
          AiConversationSummary(
            id: c.id,
            title: c.title,
            turnCount: c.turnCount,
            createdAt: c.createdAt.toIso8601String(),
            updatedAt: c.updatedAt.toIso8601String(),
          ),
      ],
      hasMore: hasMore,
      totalCount: totalCount,
      nextCursor: hasMore && last != null
          ? AiConversationCursor(
              updatedAt: last.updatedAt.toIso8601String(),
              id: last.id,
            )
          : null,
    );
  }

  @override
  Future<AiConversationMessagesPage> getConversationMessages(
    String customerId,
    String conversationId, {
    int limit = 40,
    int? beforeTurnIndex,
    String? beforeRole,
    String? beforeId,
    DateTime? now,
  }) async {
    final nowUtc = (now ?? DateTime.now()).toUtc();
    final conv = _conversations[conversationId];
    if (conv == null || conv.customerId != customerId) {
      throw const AiFailure(AiFailureCode.conversationNotFound);
    }
    if (conv.deleted) {
      throw const AiFailure(AiFailureCode.conversationDeleted);
    }
    final retained = _retainedMessages(conv, nowUtc);
    if (conv.turnCount <= 0 || retained.isEmpty) {
      throw const AiFailure(AiFailureCode.conversationNotFound);
    }

    int roleRank(String role) => role == 'user' ? 0 : 1;
    var msgs = List<AiConversationMessageRecord>.of(retained)
      ..sort((a, b) {
        final tCmp = a.turnIndex.compareTo(b.turnIndex);
        if (tCmp != 0) return tCmp;
        final rCmp = roleRank(a.role).compareTo(roleRank(b.role));
        if (rCmp != 0) return rCmp;
        return a.id.compareTo(b.id);
      });

    if (beforeTurnIndex != null) {
      if (beforeRole != null && beforeId != null) {
        final cRank = roleRank(beforeRole);
        msgs = msgs.where((m) {
          if (m.turnIndex < beforeTurnIndex) return true;
          if (m.turnIndex > beforeTurnIndex) return false;
          final rCmp = roleRank(m.role).compareTo(cRank);
          if (rCmp < 0) return true;
          if (rCmp > 0) return false;
          return m.id.compareTo(beforeId) < 0;
        }).toList();
      } else {
        msgs = msgs.where((m) => m.turnIndex < beforeTurnIndex).toList();
      }
    }

    final hasMore = msgs.length > limit;
    final sliced = hasMore ? msgs.sublist(msgs.length - limit) : msgs;
    final oldest = sliced.isEmpty ? null : sliced.first;
    return AiConversationMessagesPage(
      conversation: AiConversationSummary(
        id: conv.id,
        title: conv.title,
        turnCount: conv.turnCount,
        createdAt: conv.createdAt.toIso8601String(),
        updatedAt: conv.updatedAt.toIso8601String(),
      ),
      messages: sliced,
      hasMore: hasMore,
      nextCursor: hasMore && oldest != null
          ? AiMessageCursor(
              beforeTurnIndex: oldest.turnIndex,
              beforeRole: oldest.role,
              beforeId: oldest.id,
            )
          : null,
    );
  }

  @override
  Future<AiConversationSummary> renameConversation(
    String customerId,
    String conversationId, {
    required String title,
    DateTime? now,
  }) async {
    final nowUtc = (now ?? DateTime.now()).toUtc();
    final normalized = title.trim().replaceAll(RegExp(r'\s+'), ' ');
    if (normalized.isEmpty ||
        normalized.runes.length > 80 ||
        RegExp(r'[\x00-\x1F\x7F]').hasMatch(title)) {
      throw const AiFailure(AiFailureCode.invalidInput);
    }
    final conv = _conversations[conversationId];
    if (conv == null || conv.customerId != customerId) {
      throw const AiFailure(AiFailureCode.conversationNotFound);
    }
    if (conv.deleted) {
      throw const AiFailure(AiFailureCode.conversationDeleted);
    }
    if (conv.turnCount <= 0 || _retainedMessages(conv, nowUtc).isEmpty) {
      throw const AiFailure(AiFailureCode.conversationNotFound);
    }
    conv.title = normalized;
    return AiConversationSummary(
      id: conv.id,
      title: conv.title,
      turnCount: conv.turnCount,
      createdAt: conv.createdAt.toIso8601String(),
      updatedAt: conv.updatedAt.toIso8601String(),
    );
  }

  @override
  Future<AiDeleteHistoryResult> deleteConversationHistory(
    String customerId,
    String conversationId, {
    DateTime? now,
  }) async {
    final conv = _conversations[conversationId];
    if (conv == null || conv.customerId != customerId) {
      throw const AiFailure(AiFailureCode.conversationNotFound);
    }
    final deletedCount = conv.messages.length;
    conv.messages.clear();
    conv.title = null;
    conv.deleted = true;
    var scrubbed = 0;
    for (final row in _idempotency.values) {
      if (row.customerId == customerId &&
          row.conversationId == conversationId) {
        if (row.responseSnapshot != null) {
          row.responseSnapshot = null;
          row.snapshotScrubbed = true;
          scrubbed++;
        }
      }
    }
    return AiDeleteHistoryResult(
      deleted: true,
      conversationId: conversationId,
      deletedMessages: deletedCount,
      scrubbedSnapshots: scrubbed,
    );
  }
}

class ScriptedBowWowProvider implements AiProvider {
  ScriptedBowWowProvider({
    String modelName = AiProviderConfig.defaultModel,
    AiActivationCheck activation = const AiActivationCheck(
      isValid: true,
      reasonCode: 'ready',
      message: 'Bow Wow siap digunakan.',
    ),
    Future<int> Function(List<AiLlmContent> contents)? onCountTokens,
    Future<AiLlmTurnResponse> Function(AiLlmTurnRequest request)?
    onGenerateTurn,
  }) : this._(modelName, activation, onCountTokens, onGenerateTurn);

  ScriptedBowWowProvider._(
    this.modelName,
    this.activation,
    this._onCountTokens,
    this._onGenerateTurn,
  );

  @override
  final String modelName;

  @override
  String get providerId => 'gemini';

  final AiActivationCheck activation;
  final Future<int> Function(List<AiLlmContent> contents)? _onCountTokens;
  final Future<AiLlmTurnResponse> Function(AiLlmTurnRequest request)?
  _onGenerateTurn;

  final List<List<AiLlmContent>> countRequests = [];
  final List<AiLlmTurnRequest> turnRequests = [];

  @override
  bool get isReady => activation.isValid;

  @override
  AiActivationCheck checkActivation() => activation;

  @override
  Future<int> countTokens({
    required List<AiLlmContent> contents,
    String? systemInstruction,
    List<AiToolDeclaration>? tools,
    Duration? timeoutOverride,
  }) async {
    countRequests.add(contents);
    if (_onCountTokens != null) return _onCountTokens(contents);
    final text = contents
        .expand((c) => c.parts)
        .map((p) => (p['text'] as String?) ?? '')
        .join(' ')
        .trim();
    return text.isEmpty ? 1 : ((text.runes.length / 4).ceil()).clamp(1, 5000);
  }

  @override
  Future<AiLlmTurnResponse> generateTurn(AiLlmTurnRequest request) async {
    turnRequests.add(request);
    if (_onGenerateTurn != null) return _onGenerateTurn(request);
    const reply = 'Halo! Aku Bow Wow. Ada yang bisa kubantu hari ini?';
    return AiLlmTurnResponse(
      rawModelContent: AiLlmContent.modelText(reply),
      visibleText: reply,
      toolCalls: const [],
      usageMetadata: const AiProviderUsageMetadata(
        promptTokenCount: 200,
        candidatesTokenCount: 25,
        totalTokenCount: 225,
        modelVersion: 'gemini-3.5-flash-lite-001',
      ),
      finishReason: 'STOP',
      actualModelVersion: 'gemini-3.5-flash-lite-001',
    );
  }
}
