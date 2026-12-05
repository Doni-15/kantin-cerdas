import 'package:kantin_cerdas_backend/src/modules/ai/application/ai_catalog_rpc_budget.dart';
import 'package:kantin_cerdas_backend/src/modules/ai/domain/ai_catalog_query.dart';
import 'package:kantin_cerdas_backend/src/modules/ai/domain/ai_models.dart';
import 'package:kantin_cerdas_backend/src/modules/ai/domain/ai_store.dart';

/// Shared candidate retrieval: hard filters are enforced by the existing RPC,
/// not by the model or by broadening a failed named-menu search.
Future<AiCatalogSelection> retrieveCatalog(
  AiStore store,
  AiCatalogQuery query, {
  AiCatalogRpcBudget? budget,
}) async {
  if (query.clarification != null) {
    return AiCatalogSelection(
      items: const [],
      matchingCount: 0,
      clarification: query.clarification,
    );
  }
  if (store is AiStructuredCatalogStore) {
    final structured = store as AiStructuredCatalogStore;
    return budget == null
        ? structured.selectCatalog(query)
        : budget.run(
            () => structured.selectCatalog(query),
            (result) => result.items.length,
          );
  }
  // Legacy stores cannot promise exact category/stall/rank semantics. Fail closed.
  if (query.category != null || query.stallName != null || query.extreme) {
    throw StateError('Structured catalog capability required');
  }
  Future<List<AiMenuRecommendation>> search() => store.searchCatalog(
    query: query.keyword,
    maxPrice: query.maxPrice,
    includeUnavailable: query.includeUnavailable,
    limit: query.limit,
  );
  final items = await (budget == null
      ? search()
      : budget.run(search, (rows) => rows.length));
  return AiCatalogSelection(
    items: items,
    matchingCount: items.length,
    totalKnown: items.length < query.limit,
  );
}

/// Recheck all structured predicates after DB revalidation. The SQL RPC is the
/// authority for listed/archived rows and joins; these checks stop stale DTOs,
/// changed category/stall and untrusted adapter output from escaping the scope.
bool matchesCatalogConstraints(
  AiMenuRecommendation item,
  AiCatalogQuery query,
) {
  if (query.maxPrice != null && item.price > query.maxPrice!) return false;
  if (!query.includeUnavailable &&
      (!item.isOrderable ||
          !item.isAvailable ||
          !item.stall.isOpen ||
          !item.stall.ownerIsActive)) {
    return false;
  }
  if (query.stallName != null &&
      item.stall.name.trim().toLowerCase() != query.stallName) {
    return false;
  }
  if (query.exactName != null &&
      item.name.trim().toLowerCase() != query.exactName) {
    return false;
  }
  final category = item.category.trim().toLowerCase();
  if (query.category != null &&
      category != query.category &&
      !(query.category == 'makanan' &&
          const {
            'makanan utama',
            'makanan berat',
            'makanan ringan',
            'camilan',
            'makanan penutup',
          }.contains(category)) &&
      !(query.category == 'minuman' && category.startsWith('minuman '))) {
    return false;
  }
  final fields =
      '${item.name} ${item.category} ${item.description} ${item.stall.name}'
          .toLowerCase();
  return query.keyword
      .split(RegExp(r'\s+'))
      .where((t) => t.length >= 2)
      .every(fields.contains);
}

/// Rank cheap eligible choices first, with a bounded supplementary main-meal
/// search for an eating occasion. No preparation-time/portion-size assumptions.
/// Both existing RPCs use the same budget, keyword, stall and eligibility.
Future<AiCatalogSelection> retrieveRecommendationPool(
  AiStore store,
  AiCatalogQuery query,
  List<String> preferences, {
  AiCatalogRpcBudget? budget,
}) async {
  final primary = await retrieveCatalog(store, query, budget: budget);
  if (primary.clarification != null ||
      primary.items.isEmpty ||
      query.category != 'makanan' ||
      query.exactName != null ||
      !(preferences.contains('meal_context') ||
          preferences.contains('satiety') ||
          preferences.contains('convenience')) ||
      store is! AiStructuredCatalogStore) {
    return primary;
  }
  final List<AiCatalogSelection> extra;
  try {
    extra = await Future.wait([
      for (final label in ['makanan utama', 'makanan berat'])
        retrieveCatalog(
          store,
          AiCatalogQuery(
            keyword: query.keyword,
            category: label,
            stallName: query.stallName,
            maxPrice: query.maxPrice,
            includeUnavailable: query.includeUnavailable,
            limit: 16,
            sort: query.sort,
          ),
          budget: budget,
        ),
    ]);
  } catch (_) {
    return primary;
  }
  final main =
      <String, AiMenuRecommendation>{
        for (final result in extra)
          if (result.clarification == null)
            for (final item in result.items)
              if (matchesCatalogConstraints(item, query)) item.id: item,
      }.values.toList()..sort((a, b) {
        final price = a.price.compareTo(b.price);
        return price == 0 ? a.id.compareTo(b.id) : price;
      });
  final merged = <String, AiMenuRecommendation>{
    for (final item in [...main.take(12), ...primary.items]) item.id: item,
  };
  return AiCatalogSelection(
    items: merged.values.take(query.limit).toList(),
    matchingCount: primary.matchingCount,
    totalKnown: primary.totalKnown,
    tieCount: primary.tieCount,
  );
}

Future<List<AiMenuRecommendation>> verifyCatalogReferences(
  AiStore store,
  List<String> ids, {
  required AiCatalogRpcBudget budget,
  int? maxPrice,
  bool includeUnavailable = false,
}) => budget.run(
  () => store.verifyMenuCandidates(
    ids,
    maxPrice: maxPrice,
    includeUnavailable: includeUnavailable,
  ),
  (rows) => rows.length,
  verification: true,
);
