import 'package:kantin_cerdas_backend/src/modules/ai/domain/ai_models.dart';

enum AiCatalogSort { priceAsc, priceDesc }

/// Single non-contradictory availability scope enforced identically by SQL
/// retrieval and fresh DB verification.
enum AiAvailabilityMode {
  orderableOnly('orderable_only'),
  includeUnavailable('include_unavailable'),
  unavailableOnly('unavailable_only');

  const AiAvailabilityMode(this.wireValue);
  final String wireValue;

  static AiAvailabilityMode? tryFromWire(Object? raw) {
    for (final value in values) {
      if (value.wireValue == raw) return value;
    }
    return null;
  }
}

/// Intent-driven adaptive diversity strategy for structured catalog retrieval.
/// Deterministic listings, extreme rankings, and exact-name searches MUST use [none].
enum AiDiversityMode {
  none('none'),
  foodBroad('food_broad'),
  categorySpread('category_spread'),
  catalogBroad('catalog_broad');

  const AiDiversityMode(this.wireValue);
  final String wireValue;
}

/// Internal contract; never accepts model-generated SQL or arbitrary operators.
class AiCatalogQuery {
  const AiCatalogQuery({
    required this.keyword,
    this.category,
    this.stallName,
    this.minPrice,
    this.maxPrice,
    this.excludeTerms = const [],
    this.alternativeKeywords = const [],
    this.sort = AiCatalogSort.priceAsc,
    this.limit = 24,
    this.exactName,
    this.extreme = false,
    bool includeUnavailable = false,
    AiAvailabilityMode? availabilityMode,
    this.diversityMode = AiDiversityMode.none,
    this.clarification,
  }) : availabilityMode =
           availabilityMode ??
           (includeUnavailable
               ? AiAvailabilityMode.includeUnavailable
               : AiAvailabilityMode.orderableOnly);

  final String keyword;
  final String? category;
  final String? stallName;
  final String? exactName;
  final int? minPrice;
  final int? maxPrice;
  final List<String> excludeTerms;
  final List<String> alternativeKeywords;
  final AiCatalogSort sort;
  final int limit;
  final bool extreme;
  final AiAvailabilityMode availabilityMode;
  final AiDiversityMode diversityMode;
  final String? clarification;

  /// Legacy convenience accessor: true whenever non-orderable items may appear
  /// in DB verification (`includeUnavailable` or `unavailableOnly`).
  bool get includeUnavailable =>
      availabilityMode != AiAvailabilityMode.orderableOnly;
}

class AiCatalogSelection {
  const AiCatalogSelection({
    required this.items,
    required this.matchingCount,
    this.tieCount = 0,
    this.clarification,
    this.totalKnown = true,
  });
  final List<AiMenuRecommendation> items;
  final int matchingCount;
  final int tieCount;
  final bool totalKnown;
  final String? clarification;
}

/// Separate capability leaves the existing keyword RPC and its callers intact.
abstract interface class AiStructuredCatalogStore {
  Future<AiCatalogSelection> selectCatalog(AiCatalogQuery query);
}
