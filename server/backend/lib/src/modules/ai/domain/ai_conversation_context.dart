import 'dart:convert';

import 'package:kantin_cerdas_backend/src/modules/ai/domain/ai_catalog_query.dart';

const aiContextMaxBytes = 4096;
const aiContextMaxReferences = 50;
const aiContextMaxExcludeTerms = 6;
const aiContextMaxPreferenceTraits = 6;
const aiContextIdle = Duration(minutes: 30);
const aiContextSupportedVersions = [1, 2, 3];
const aiContextPreferredVersion = 3;

enum AiContextMode { list, recommendation, reference }

enum AiContextPending { none, reference, scope }

const aiContextCategories = {
  'makanan',
  'makanan utama',
  'makanan berat',
  'makanan ringan',
  'makanan penutup',
  'camilan',
  'minuman',
};
const aiContextPreferences = {
  'meal_context',
  'value',
  'convenience',
  'satiety',
  'taste',
  'subjective',
};

/// Closed canonical vocabulary for optional soft preference continuity in
/// negotiated schema v3. Strictly excludes allergens, mandatory dietary rules,
/// medical restrictions, prices, and free-form user transcripts.
const aiContextPreferenceTraits = {
  'berkuah',
  'kering',
  'hangat',
  'dingin',
  'segar',
  'pedas',
  'tidak_pedas',
  'manis',
  'gurih',
  'renyah',
  'ringan',
  'goreng',
  'bakar',
  'rebus',
  'kukus',
  'mengenyangkan',
  'porsi_besar',
  'cepat_saji',
  'praktis',
  'dibawa_pulang',
  'sarapan',
  'makan_siang',
  'makan_sore',
  'makan_malam',
  'bekal',
  'hemat',
};
final _uuid = RegExp(
  r'^[0-9a-f]{8}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{12}$',
);

/// Client-carried advisory state, not evidence of authorization or delivery.
/// Supports strict schema v1 (legacy), strict schema v2, and negotiated v3.
final class AiConversationContext {
  const AiConversationContext(this.state, {this.version = 1})
    : assert(version == 1 || version == 2 || version == 3);

  final AiSemanticState? state;
  final int version;

  Map<String, Object?> toJson() => {
    'v': version,
    'state': state?.toJson(version: version),
  };

  factory AiConversationContext.fromJson(Object? value) {
    final envelope = _object(value, {'v', 'state'});
    final version = envelope['v'];
    if (version is! int ||
        (version != 1 && version != 2 && version != 3) ||
        utf8.encode(jsonEncode(envelope)).length > aiContextMaxBytes) {
      throw const FormatException('Invalid context envelope');
    }
    final raw = envelope['state'];
    if (raw == null) return AiConversationContext(null, version: version);
    if (raw is! Map<String, Object?>) {
      throw const FormatException('Invalid state');
    }
    final common = {'topic', 'last_active_at_ms', 'safety_scope', 'pending'};
    final time = _integer(raw['last_active_at_ms'], 0, 9999999999999);
    final safety = _boolean(raw['safety_scope']);
    final pending = _enum(raw['pending'], AiContextPending.values);
    if (raw['topic'] == 'culinary') {
      final data = _object(raw, {...common, 'topic_hint'});
      return AiConversationContext(
        AiCulinaryContext(
          lastActiveAtMs: time,
          safetyScope: safety,
          pending: pending,
          topicHint: _text(data['topic_hint'], 200, 1200, nonempty: true),
        ),
        version: version,
      );
    }
    if (raw['topic'] != 'catalog') throw const FormatException('Invalid topic');
    final expectedCatalogKeys = {
      ...common,
      'mode',
      'filters',
      'preferences',
      if (version == 3) 'preference_traits',
      'refs',
      'presented',
      'focus',
    };
    final data = _object(raw, expectedCatalogKeys);
    final refs = _strings(data['refs'], aiContextMaxReferences, _uuid.hasMatch);
    final presented = _integer(data['presented'], 0, refs.length);
    final focus = data['focus'] == null
        ? null
        : _integer(data['focus'], 1, presented);
    final preferenceTraits = version == 3
        ? _strings(
            data['preference_traits'],
            aiContextMaxPreferenceTraits,
            aiContextPreferenceTraits.contains,
          )
        : const <String>[];
    return AiConversationContext(
      AiCatalogContext(
        lastActiveAtMs: time,
        safetyScope: safety,
        pending: pending,
        mode: _enum(data['mode'], AiContextMode.values),
        filters: AiContextFilters.fromJson(data['filters'], version: version),
        preferences: _strings(
          data['preferences'],
          aiContextPreferences.length,
          aiContextPreferences.contains,
        ),
        preferenceTraits: preferenceTraits,
        refs: refs,
        presented: presented,
        focus: focus,
      ),
      version: version,
    );
  }
}

sealed class AiSemanticState {
  const AiSemanticState({
    required this.lastActiveAtMs,
    required this.safetyScope,
    required this.pending,
  });
  final int lastActiveAtMs;
  final bool safetyScope;
  final AiContextPending pending;
  Map<String, Object?> toJson({int version = 1});
  bool isActiveAt(DateTime now) {
    final age = now.millisecondsSinceEpoch - lastActiveAtMs;
    return age >= 0 && age < aiContextIdle.inMilliseconds;
  }
}

final class AiCulinaryContext extends AiSemanticState {
  const AiCulinaryContext({
    required super.lastActiveAtMs,
    required super.safetyScope,
    required super.pending,
    required this.topicHint,
  });
  final String topicHint;
  @override
  Map<String, Object?> toJson({int version = 1}) => {
    'topic': 'culinary',
    'last_active_at_ms': lastActiveAtMs,
    'safety_scope': safetyScope,
    'pending': pending.name,
    'topic_hint': topicHint,
  };
}

final class AiCatalogContext extends AiSemanticState {
  const AiCatalogContext({
    required super.lastActiveAtMs,
    required super.safetyScope,
    required super.pending,
    required this.mode,
    required this.filters,
    required this.preferences,
    this.preferenceTraits = const [],
    required this.refs,
    required this.presented,
    this.focus,
  });
  final AiContextMode mode;
  final AiContextFilters filters;
  final List<String> preferences, preferenceTraits, refs;
  final int presented;
  final int? focus;
  @override
  Map<String, Object?> toJson({int version = 1}) => {
    'topic': 'catalog',
    'last_active_at_ms': lastActiveAtMs,
    'safety_scope': safetyScope,
    'pending': pending.name,
    'mode': mode.name,
    'filters': filters.toJson(version: version),
    'preferences': preferences,
    if (version == 3) 'preference_traits': preferenceTraits,
    'refs': refs,
    'presented': presented,
    'focus': focus,
  };
}

final class AiContextFilters {
  const AiContextFilters({
    required this.keyword,
    this.category,
    this.stallName,
    this.exactName,
    this.minPrice,
    this.maxPrice,
    this.excludeTerms = const [],
    this.descending = false,
    this.extreme = false,
    bool includeUnavailable = false,
    AiAvailabilityMode? availabilityMode,
    this.requestedCount,
  }) : availabilityMode =
           availabilityMode ??
           (includeUnavailable
               ? AiAvailabilityMode.includeUnavailable
               : AiAvailabilityMode.orderableOnly);

  final String keyword;
  final String? category, stallName, exactName;
  final int? minPrice, maxPrice, requestedCount;
  final List<String> excludeTerms;
  final bool descending, extreme;
  final AiAvailabilityMode availabilityMode;

  bool get includeUnavailable =>
      availabilityMode != AiAvailabilityMode.orderableOnly;

  /// Hard constraints that cannot be faithfully represented in strict v1.
  /// If a v1 client produces these constraints, backend MUST fail closed to
  /// `state: null` rather than silently stripping them.
  bool get hasV2OnlyConstraints =>
      minPrice != null ||
      excludeTerms.isNotEmpty ||
      availabilityMode == AiAvailabilityMode.unavailableOnly;

  Map<String, Object?> toJson({int version = 1}) {
    if (version >= 2) {
      return {
        'keyword': keyword,
        'category': category,
        'stall_name': stallName,
        'exact_name': exactName,
        'min_price': minPrice,
        'max_price': maxPrice,
        'exclude_terms': excludeTerms,
        'sort': descending ? 'price_desc' : 'price_asc',
        'extreme': extreme,
        'availability_mode': availabilityMode.wireValue,
        'requested_count': requestedCount,
      };
    }
    return {
      'keyword': keyword,
      'category': category,
      'stall_name': stallName,
      'exact_name': exactName,
      'max_price': maxPrice,
      'sort': descending ? 'price_desc' : 'price_asc',
      'extreme': extreme,
      'include_unavailable': includeUnavailable,
      'requested_count': requestedCount,
    };
  }

  factory AiContextFilters.fromJson(Object? value, {int version = 1}) {
    final expectedKeys = version >= 2
        ? const {
            'keyword',
            'category',
            'stall_name',
            'exact_name',
            'min_price',
            'max_price',
            'exclude_terms',
            'sort',
            'extreme',
            'availability_mode',
            'requested_count',
          }
        : const {
            'keyword',
            'category',
            'stall_name',
            'exact_name',
            'max_price',
            'sort',
            'extreme',
            'include_unavailable',
            'requested_count',
          };
    final m = _object(value, expectedKeys);
    final category = m['category'];
    if (category != null &&
        (category is! String || !aiContextCategories.contains(category))) {
      throw const FormatException('Invalid category');
    }
    final sort = m['sort'];
    if (sort != 'price_asc' && sort != 'price_desc') {
      throw const FormatException('Invalid sort');
    }
    final maxPrice = m['max_price'] == null
        ? null
        : _integer(m['max_price'], 0, 100000000);
    int? minPrice;
    List<String> excludeTerms = const [];
    AiAvailabilityMode availabilityMode;
    if (version >= 2) {
      minPrice = m['min_price'] == null
          ? null
          : _integer(m['min_price'], 0, 100000000);
      if (minPrice != null && maxPrice != null && minPrice > maxPrice) {
        throw const FormatException('Invalid price range');
      }
      excludeTerms = _strings(
        m['exclude_terms'],
        aiContextMaxExcludeTerms,
        _isValidExcludeTerm,
      );
      final parsedMode = AiAvailabilityMode.tryFromWire(m['availability_mode']);
      if (parsedMode == null) {
        throw const FormatException('Invalid availability_mode');
      }
      availabilityMode = parsedMode;
    } else {
      availabilityMode = _boolean(m['include_unavailable'])
          ? AiAvailabilityMode.includeUnavailable
          : AiAvailabilityMode.orderableOnly;
    }
    return AiContextFilters(
      keyword: _text(m['keyword'], 500, 500),
      category: category as String?,
      stallName: m['stall_name'] == null
          ? null
          : _text(m['stall_name'], 120, 500, nonempty: true),
      exactName: m['exact_name'] == null
          ? null
          : _text(m['exact_name'], 120, 500, nonempty: true),
      minPrice: minPrice,
      maxPrice: maxPrice,
      excludeTerms: excludeTerms,
      descending: sort == 'price_desc',
      extreme: _boolean(m['extreme']),
      availabilityMode: availabilityMode,
      requestedCount: m['requested_count'] == null
          ? null
          : _integer(m['requested_count'], 1, 50),
    );
  }
}

bool _isValidExcludeTerm(String term) {
  final trimmed = term.trim();
  if (trimmed.length < 2 || trimmed.length > 60 || trimmed != term) {
    return false;
  }
  if (term != term.toLowerCase()) return false;
  if (!RegExp(r'^[a-z0-9](?:[a-z0-9\s-]*[a-z0-9])?$').hasMatch(term)) {
    return false;
  }
  return utf8.encode(jsonEncode(term)).length - 2 <= 120;
}

Map<String, Object?> _object(Object? value, Set<String> keys) {
  if (value is! Map<String, Object?> ||
      value.keys.length != keys.length ||
      !value.keys.every(keys.contains)) {
    throw const FormatException('Invalid context fields');
  }
  return value;
}

int _integer(Object? value, int min, int max) {
  if (value is! int || value < min || value > max) {
    throw const FormatException('Invalid integer');
  }
  return value;
}

bool _boolean(Object? value) {
  if (value is! bool) throw const FormatException('Invalid boolean');
  return value;
}

T _enum<T extends Enum>(Object? value, List<T> allowed) {
  for (final item in allowed) {
    if (item.name == value) return item;
  }
  throw const FormatException('Invalid enum');
}

String _text(
  Object? value,
  int maxUnits,
  int maxBytes, {
  bool nonempty = false,
}) {
  if (value is! String ||
      value.length > maxUnits ||
      (nonempty && value.trim().isEmpty) ||
      utf8.encode(jsonEncode(value)).length - 2 > maxBytes ||
      RegExp(
        r'[\x00-\x1f\x7f\u200b-\u200f\u202a-\u202e\u2060-\u206f]',
      ).hasMatch(value)) {
    throw const FormatException('Invalid context text');
  }
  return value;
}

List<String> _strings(Object? value, int limit, bool Function(String) accept) {
  if (value is! List || value.length > limit) {
    throw const FormatException('Invalid list');
  }
  final seen = <String>{};
  for (final s in value) {
    if (s is! String || !accept(s) || !seen.add(s)) {
      throw const FormatException('Invalid list member');
    }
  }
  return List.unmodifiable(seen);
}
