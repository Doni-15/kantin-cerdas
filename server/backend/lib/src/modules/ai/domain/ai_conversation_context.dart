import 'dart:convert';

const aiContextMaxBytes = 4096;
const aiContextMaxReferences = 50;
const aiContextIdle = Duration(minutes: 30);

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
final _uuid = RegExp(
  r'^[0-9a-f]{8}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{12}$',
);

/// Client-carried advisory state, not evidence of authorization or delivery.
final class AiConversationContext {
  const AiConversationContext(this.state);
  final AiSemanticState? state;
  Map<String, Object?> toJson() => {'v': 1, 'state': state?.toJson()};
  factory AiConversationContext.fromJson(Object? value) {
    final envelope = _object(value, {'v', 'state'});
    if (envelope['v'] is! int ||
        envelope['v'] != 1 ||
        utf8.encode(jsonEncode(envelope)).length > aiContextMaxBytes) {
      throw const FormatException('Invalid context envelope');
    }
    final raw = envelope['state'];
    if (raw == null) return const AiConversationContext(null);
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
      );
    }
    if (raw['topic'] != 'catalog') throw const FormatException('Invalid topic');
    final data = _object(raw, {
      ...common,
      'mode',
      'filters',
      'preferences',
      'refs',
      'presented',
      'focus',
    });
    final refs = _strings(data['refs'], aiContextMaxReferences, _uuid.hasMatch);
    final presented = _integer(data['presented'], 0, refs.length);
    final focus = data['focus'] == null
        ? null
        : _integer(data['focus'], 1, presented);
    return AiConversationContext(
      AiCatalogContext(
        lastActiveAtMs: time,
        safetyScope: safety,
        pending: pending,
        mode: _enum(data['mode'], AiContextMode.values),
        filters: AiContextFilters.fromJson(data['filters']),
        preferences: _strings(
          data['preferences'],
          aiContextPreferences.length,
          aiContextPreferences.contains,
        ),
        refs: refs,
        presented: presented,
        focus: focus,
      ),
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
  Map<String, Object?> toJson();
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
  Map<String, Object?> toJson() => {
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
    required this.refs,
    required this.presented,
    this.focus,
  });
  final AiContextMode mode;
  final AiContextFilters filters;
  final List<String> preferences, refs;
  final int presented;
  final int? focus;
  @override
  Map<String, Object?> toJson() => {
    'topic': 'catalog',
    'last_active_at_ms': lastActiveAtMs,
    'safety_scope': safetyScope,
    'pending': pending.name,
    'mode': mode.name,
    'filters': filters.toJson(),
    'preferences': preferences,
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
    this.maxPrice,
    this.descending = false,
    this.extreme = false,
    this.includeUnavailable = false,
    this.requestedCount,
  });
  final String keyword;
  final String? category, stallName, exactName;
  final int? maxPrice, requestedCount;
  final bool descending, extreme, includeUnavailable;
  Map<String, Object?> toJson() => {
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
  factory AiContextFilters.fromJson(Object? value) {
    final m = _object(value, {
      'keyword',
      'category',
      'stall_name',
      'exact_name',
      'max_price',
      'sort',
      'extreme',
      'include_unavailable',
      'requested_count',
    });
    final category = m['category'];
    if (category != null &&
        (category is! String || !aiContextCategories.contains(category))) {
      throw const FormatException('Invalid category');
    }
    final sort = m['sort'];
    if (sort != 'price_asc' && sort != 'price_desc') {
      throw const FormatException('Invalid sort');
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
      maxPrice: m['max_price'] == null
          ? null
          : _integer(m['max_price'], 0, 100000000),
      descending: sort == 'price_desc',
      extreme: _boolean(m['extreme']),
      includeUnavailable: _boolean(m['include_unavailable']),
      requestedCount: m['requested_count'] == null
          ? null
          : _integer(m['requested_count'], 1, 50),
    );
  }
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
