import 'package:kantin_cerdas_backend/src/modules/ai/domain/ai_models.dart';

enum AiCatalogSort { priceAsc, priceDesc }

/// Internal contract; never accepts model-generated SQL or arbitrary operators.
class AiCatalogQuery {
  const AiCatalogQuery({
    required this.keyword,
    this.category,
    this.stallName,
    this.maxPrice,
    this.sort = AiCatalogSort.priceAsc,
    this.limit = 24,
    this.exactName,
    this.extreme = false,
    this.includeUnavailable = false,
    this.clarification,
  });

  final String keyword;
  final String? category;
  final String? stallName;
  final String? exactName;
  final int? maxPrice;
  final AiCatalogSort sort;
  final int limit;
  final bool extreme;
  final bool includeUnavailable;
  final String? clarification;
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
