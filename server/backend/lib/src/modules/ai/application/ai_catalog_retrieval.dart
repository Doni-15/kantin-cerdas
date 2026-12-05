import 'package:kantin_cerdas_backend/src/modules/ai/application/ai_catalog_rpc_budget.dart';
import 'package:kantin_cerdas_backend/src/modules/ai/application/ai_text_normalizer.dart';
import 'package:kantin_cerdas_backend/src/modules/ai/domain/ai_catalog_query.dart';
import 'package:kantin_cerdas_backend/src/modules/ai/domain/ai_models.dart';
import 'package:kantin_cerdas_backend/src/modules/ai/domain/ai_store.dart';

/// Shared candidate retrieval: hard filters are enforced by the structured SQL
/// RPC, not by the model or by broadening a failed named-menu search.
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
  if (query.alternativeKeywords.isNotEmpty) {
    return _retrieveAlternativeKeywords(store, query, budget: budget);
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
  // Legacy stores cannot promise exact category/stall/rank/v2 semantics. Fail closed.
  if (query.category != null ||
      query.stallName != null ||
      query.extreme ||
      query.minPrice != null ||
      query.excludeTerms.isNotEmpty ||
      query.availabilityMode == AiAvailabilityMode.unavailableOnly) {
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

Future<AiCatalogSelection> _retrieveAlternativeKeywords(
  AiStore store,
  AiCatalogQuery query, {
  AiCatalogRpcBudget? budget,
}) async {
  final branches = <List<AiMenuRecommendation>>[];
  for (final alt in query.alternativeKeywords.take(2)) {
    if (budget != null && budget.attempts >= 4) break;
    final subQuery = AiCatalogQuery(
      keyword: alt,
      category: query.category,
      stallName: query.stallName,
      minPrice: query.minPrice,
      maxPrice: query.maxPrice,
      excludeTerms: query.excludeTerms,
      sort: query.sort,
      limit: 25,
      extreme: false,
      availabilityMode: query.availabilityMode,
      diversityMode: AiDiversityMode.none,
    );
    final res = await retrieveCatalog(store, subQuery, budget: budget);
    if (res.clarification != null) return res;
    branches.add(res.items);
  }
  final merged = <String, AiMenuRecommendation>{};
  final maxLen = branches.fold<int>(
    0,
    (prev, list) => list.length > prev ? list.length : prev,
  );
  for (var i = 0; i < maxLen; i++) {
    for (final list in branches) {
      if (i < list.length) {
        final item = list[i];
        merged.putIfAbsent(item.id, () => item);
      }
    }
  }
  final items = merged.values.take(query.limit).toList(growable: false);
  return AiCatalogSelection(
    items: items,
    matchingCount: merged.length,
    totalKnown: false,
  );
}

/// Recheck ALL structured hard predicates after retrieval or fresh DB
/// revalidation. The SQL RPC is the authority for listed/archived rows and
/// joins; these checks ensure identical hard-constraint enforcement across
/// SQL retrieval and fresh verification.
bool matchesCatalogConstraints(
  AiMenuRecommendation item,
  AiCatalogQuery query, {
  bool allowTokenTolerance = false,
}) {
  if (query.minPrice != null && item.price < query.minPrice!) return false;
  if (query.maxPrice != null && item.price > query.maxPrice!) return false;

  final isFullyOrderable =
      item.isOrderable &&
      item.isAvailable &&
      item.stall.isOpen &&
      item.stall.ownerIsActive;
  switch (query.availabilityMode) {
    case AiAvailabilityMode.orderableOnly:
      if (!isFullyOrderable) return false;
    case AiAvailabilityMode.unavailableOnly:
      if (isFullyOrderable) return false;
    case AiAvailabilityMode.includeUnavailable:
      break;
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
          (const {
                'makanan utama',
                'makanan berat',
                'makanan ringan',
                'camilan',
                'makanan penutup',
              }.contains(category) ||
              category.startsWith('makanan '))) &&
      !(query.category == 'minuman' && category.startsWith('minuman '))) {
    return false;
  }

  final fields =
      '${item.name} ${item.category} ${item.description} ${item.stall.name}'
          .toLowerCase();

  for (final term in query.excludeTerms) {
    final normalizedTerm = term.trim().toLowerCase();
    if (normalizedTerm.length < 2) continue;
    final matched = normalizedTerm.length <= 3
        ? RegExp('\\b${RegExp.escape(normalizedTerm)}\\b').hasMatch(fields)
        : fields.contains(normalizedTerm);
    if (matched) return false;
  }

  if (query.alternativeKeywords.isNotEmpty) {
    return query.alternativeKeywords.any((alt) {
      final lowerAlt = alt.trim().toLowerCase();
      if (allowTokenTolerance) {
        return matchCatalogWithTokenTolerance([item], lowerAlt).isNotEmpty;
      }
      return lowerAlt
          .split(RegExp(r'\s+'))
          .where((t) => t.length >= 2)
          .every(fields.contains);
    });
  }

  final lowerKeyword = query.keyword.trim().toLowerCase();
  if (allowTokenTolerance && lowerKeyword.isNotEmpty) {
    return matchCatalogWithTokenTolerance([item], lowerKeyword).isNotEmpty;
  }
  return lowerKeyword
      .split(RegExp(r'\s+'))
      .where((t) => t.length >= 2)
      .every(fields.contains);
}

/// Bounded two-tier fallback when strict conjunctive keyword matching returns
/// 0 rows for a non-exact, non-safety query. Fetches candidates under the EXACT
/// SAME hard constraints (minPrice, maxPrice, excludeTerms, category, stall,
/// availabilityMode) and matches residual tokens with Levenshtein-1 tolerance.
Future<AiCatalogSelection?> retrieveCatalogTokenFallback(
  AiStore store,
  AiCatalogQuery query, {
  AiCatalogRpcBudget? budget,
}) async {
  if (query.exactName != null || query.extreme) return null;
  final tokens = query.keyword
      .trim()
      .toLowerCase()
      .split(RegExp(r'\s+'))
      .where((t) => t.length >= 2)
      .toList(growable: false);
  if (tokens.isEmpty) return null;
  if (budget != null && budget.attempts >= 4) return null;

  final seeds = <String>[];
  if (tokens.length >= 2) {
    for (final tok in tokens) {
      if (tok.length >= 3 && !seeds.contains(tok)) {
        seeds.add(tok);
        if (seeds.length == 2) break;
      }
    }
  } else if (tokens.single.length >= 4) {
    seeds.add(tokens.single.substring(0, 3));
  }
  if (seeds.isEmpty) seeds.add('');

  final collected = <String, AiMenuRecommendation>{};
  for (final seed in seeds) {
    if (budget != null && budget.attempts >= 4) break;
    final seedQuery = AiCatalogQuery(
      keyword: seed,
      category: query.category,
      stallName: query.stallName,
      minPrice: query.minPrice,
      maxPrice: query.maxPrice,
      excludeTerms: query.excludeTerms,
      sort: query.sort,
      limit: 50,
      extreme: false,
      availabilityMode: query.availabilityMode,
      diversityMode: AiDiversityMode.none,
    );
    final res = await retrieveCatalog(store, seedQuery, budget: budget);
    if (res.clarification != null) continue;
    for (final item in res.items) {
      collected[item.id] = item;
    }
  }
  if (collected.isEmpty) return null;
  final matched = matchCatalogWithTokenTolerance(
    collected.values.toList(growable: false),
    query.keyword,
    descending: query.sort == AiCatalogSort.priceDesc,
  );
  if (matched.isEmpty) return null;
  return AiCatalogSelection(
    items: matched.take(query.limit).toList(growable: false),
    matchingCount: matched.length,
    totalKnown: false,
  );
}

/// Retrieves the recommendation candidate pool.
/// With `kc_ai_select_catalog_v2`, intent-driven adaptive stratification runs
/// natively inside a single SQL RPC call using `query.diversityMode`.
Future<AiCatalogSelection> retrieveRecommendationPool(
  AiStore store,
  AiCatalogQuery query,
  List<String> preferences, {
  AiCatalogRpcBudget? budget,
}) async {
  return retrieveCatalog(store, query, budget: budget);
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
