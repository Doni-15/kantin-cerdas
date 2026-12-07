import 'package:kantin_cerdas_backend/src/modules/ai/domain/ai_models.dart';
import 'package:kantin_cerdas_backend/src/modules/ai/domain/ai_store.dart';

final _uuidRe = RegExp(
  r'^[0-9a-fA-F]{8}-[0-9a-fA-F]{4}-[0-9a-fA-F]{4}-[0-9a-fA-F]{4}-[0-9a-fA-F]{12}$',
);

/// Deterministic arithmetic & catalog-verified budget calculator (Section 17, REV-007).
/// Never accepts caller-supplied prices as authoritative catalog facts:
/// - When `menu_id` is supplied, live authoritative prices are fetched via [AiRetrievalStore].
/// - When raw `unit_price` without `menu_id` is supplied, results are explicitly labeled
///   `price_source: 'caller_supplied_unverified'`.
/// - `find_combinations` explicitly sets `is_globally_optimal: false` on candidate subsets.
class BowWowBudgetCalculator {
  const BowWowBudgetCalculator(this._retrieval);

  final AiRetrievalStore _retrieval;

  Future<Map<String, Object?>> execute(Map<String, Object?> args) async {
    final op = (args['operation'] as String?)?.trim();
    return switch (op) {
      'sum_and_budget' => _sumAndBudget(args),
      'compare_prices' => _comparePrices(args),
      'find_combinations' => _findCombinations(args),
      _ => throw const FormatException('Operasi calculate_budget tidak valid.'),
    };
  }

  Future<Map<String, Object?>> _sumAndBudget(Map<String, Object?> args) async {
    final rawItems = args['items'];
    if (rawItems is! List || rawItems.isEmpty || rawItems.length > 25) {
      throw const FormatException('items harus berupa array berisi 1..25 item.');
    }
    final budget = _optNonNegInt(args['budget']);
    final resolved = await _resolveLineItems(rawItems);

    var grandTotal = 0;
    final lineOutputs = <Map<String, Object?>>[];
    for (final item in resolved.items) {
      final lineTotal = item.unitPrice * item.quantity;
      grandTotal += lineTotal;
      lineOutputs.add({
        if (item.menuId != null) 'menu_id': item.menuId,
        'label': item.label,
        if (item.stallName != null) 'stall_name': item.stallName,
        'unit_price': item.unitPrice,
        'quantity': item.quantity,
        'line_total': lineTotal,
        'price_source': item.priceSource,
        if (item.isOrderable != null) 'is_orderable': item.isOrderable,
      });
    }

    return {
      'operation': 'sum_and_budget',
      'price_source_summary': resolved.priceSourceSummary,
      'items': lineOutputs,
      'unverified_menu_ids': resolved.missingMenuIds,
      'item_count': lineOutputs.length,
      'grand_total': grandTotal,
      'budget': ?budget,
      if (budget != null) 'remaining_budget': budget - grandTotal,
      if (budget != null) 'is_within_budget': grandTotal <= budget,
      if (budget != null && grandTotal > budget)
        'over_budget_by': grandTotal - budget,
    };
  }

  Future<Map<String, Object?>> _comparePrices(Map<String, Object?> args) async {
    final rawItems = args['items'];
    if (rawItems is! List || rawItems.length < 2 || rawItems.length > 25) {
      throw const FormatException(
        'compare_prices membutuhkan 2..25 item untuk dibandingkan.',
      );
    }
    final resolved = await _resolveLineItems(rawItems);
    if (resolved.items.isEmpty) {
      return {
        'operation': 'compare_prices',
        'price_source_summary': resolved.priceSourceSummary,
        'items': const <Object?>[],
        'unverified_menu_ids': resolved.missingMenuIds,
      };
    }

    final sorted = List<_ResolvedLineItem>.of(resolved.items)
      ..sort((a, b) {
        final cmp = a.unitPrice.compareTo(b.unitPrice);
        if (cmp != 0) return cmp;
        return a.label.toLowerCase().compareTo(b.label.toLowerCase());
      });
    final minItem = sorted.first;
    final maxItem = sorted.last;
    var sum = 0;
    for (final item in sorted) {
      sum += item.unitPrice;
    }
    final avg = (sum / sorted.length).round();

    return {
      'operation': 'compare_prices',
      'price_source_summary': resolved.priceSourceSummary,
      'unverified_menu_ids': resolved.missingMenuIds,
      'cheapest': {
        if (minItem.menuId != null) 'menu_id': minItem.menuId,
        'label': minItem.label,
        if (minItem.stallName != null) 'stall_name': minItem.stallName,
        'unit_price': minItem.unitPrice,
      },
      'most_expensive': {
        if (maxItem.menuId != null) 'menu_id': maxItem.menuId,
        'label': maxItem.label,
        if (maxItem.stallName != null) 'stall_name': maxItem.stallName,
        'unit_price': maxItem.unitPrice,
      },
      'difference_min_max': maxItem.unitPrice - minItem.unitPrice,
      'average_price': avg,
      'ranked_by_price_asc': [
        for (final item in sorted)
          {
            if (item.menuId != null) 'menu_id': item.menuId,
            'label': item.label,
            if (item.stallName != null) 'stall_name': item.stallName,
            'unit_price': item.unitPrice,
            'price_source': item.priceSource,
            if (item.isOrderable != null) 'is_orderable': item.isOrderable,
          },
      ],
    };
  }

  Future<Map<String, Object?>> _findCombinations(
    Map<String, Object?> args,
  ) async {
    final budget = _optNonNegInt(args['budget']);
    if (budget == null) {
      throw const FormatException('budget wajib diisi untuk find_combinations.');
    }
    final rawGroups = args['groups'];
    if (rawGroups is! List || rawGroups.length < 2 || rawGroups.length > 3) {
      throw const FormatException(
        'groups harus berisi 2 sampai 3 kelompok kandidat.',
      );
    }
    final sortBy = (args['sort_by'] as String?)?.trim() ?? 'total_asc';
    if (sortBy != 'total_asc' && sortBy != 'total_desc') {
      throw const FormatException('sort_by harus total_asc atau total_desc.');
    }
    final limit = (_optNonNegInt(args['limit']) ?? 5).clamp(1, 10);

    // Collect all candidate menu_ids across groups for a single authoritative lookup.
    final allIds = <String>{};
    final parsedGroups = <({String name, List<Map<String, Object?>> raw})>[];
    for (var i = 0; i < rawGroups.length; i++) {
      final entry = rawGroups[i];
      if (entry is! Map) {
        throw const FormatException('Format group tidak valid.');
      }
      final map = Map<String, Object?>.from(entry);
      final name = (map['group_name'] as String?)?.trim();
      final rawCands = map['candidates'];
      if (rawCands is! List || rawCands.isEmpty || rawCands.length > 20) {
        throw const FormatException(
          'Setiap group harus memiliki 1..20 kandidat.',
        );
      }
      final cands = <Map<String, Object?>>[];
      for (final c in rawCands) {
        if (c is! Map) throw const FormatException('Format kandidat tidak valid.');
        final cm = Map<String, Object?>.from(c);
        final mid = (cm['menu_id'] as String?)?.trim();
        if (mid != null && mid.isNotEmpty) {
          if (!_uuidRe.hasMatch(mid)) {
            throw const FormatException('menu_id harus berupa UUID valid.');
          }
          allIds.add(mid.toLowerCase());
        }
        cands.add(cm);
      }
      parsedGroups.add((
        name: (name != null && name.isNotEmpty) ? name : 'group_${i + 1}',
        raw: cands,
      ));
    }

    final verifiedById = allIds.isEmpty
        ? const <String, AiMenuRecommendation>{}
        : await _fetchAuthoritativeMenus(allIds.take(25).toList());

    final missingIds = <String>{};
    var hasCatalogVerified = false;
    var hasCallerSupplied = false;
    final resolvedGroups = <({String name, List<_ResolvedLineItem> items})>[];

    for (final g in parsedGroups) {
      final items = <_ResolvedLineItem>[];
      for (final cm in g.raw) {
        final mid = (cm['menu_id'] as String?)?.trim().toLowerCase();
        if (mid != null && mid.isNotEmpty) {
          final dbItem = verifiedById[mid];
          if (dbItem == null) {
            missingIds.add(mid);
            continue;
          }
          hasCatalogVerified = true;
          items.add(
            _ResolvedLineItem(
              menuId: dbItem.id,
              label: dbItem.name,
              stallName: dbItem.stall.name,
              stallId: dbItem.stall.id,
              unitPrice: dbItem.price,
              quantity: 1,
              priceSource: 'catalog_db_verified',
              isOrderable: dbItem.isOrderable,
            ),
          );
        } else {
          final price = _optNonNegInt(cm['unit_price']);
          final label = (cm['label'] as String?)?.trim() ?? '';
          if (price == null || label.isEmpty) {
            throw const FormatException(
              'Kandidat tanpa menu_id wajib menyertakan label dan unit_price.',
            );
          }
          hasCallerSupplied = true;
          items.add(
            _ResolvedLineItem(
              label: label,
              unitPrice: price,
              quantity: 1,
              priceSource: 'caller_supplied_unverified',
            ),
          );
        }
      }
      resolvedGroups.add((name: g.name, items: items));
    }

    // Bounded Cartesian evaluation (max 20^3 = 8,000 combinations, fast deterministic loop).
    final combos = <({List<_ResolvedLineItem> picked, int total, bool sameStall})>[];
    var evaluatedCount = 0;

    void dfs(int depth, List<_ResolvedLineItem> acc, int runningTotal) {
      if (depth == resolvedGroups.length) {
        evaluatedCount++;
        if (runningTotal <= budget) {
          final stallIds = acc
              .map((e) => e.stallId)
              .whereType<String>()
              .toSet();
          combos.add((
            picked: List<_ResolvedLineItem>.of(acc),
            total: runningTotal,
            sameStall: stallIds.length == 1 && acc.every((e) => e.stallId != null),
          ));
        }
        return;
      }
      for (final item in resolvedGroups[depth].items) {
        if (runningTotal + item.unitPrice > budget) {
          evaluatedCount++;
          continue;
        }
        acc.add(item);
        dfs(depth + 1, acc, runningTotal + item.unitPrice);
        acc.removeLast();
      }
    }

    if (resolvedGroups.every((g) => g.items.isNotEmpty)) {
      dfs(0, <_ResolvedLineItem>[], 0);
    }

    combos.sort((a, b) {
      final cmp = sortBy == 'total_asc'
          ? a.total.compareTo(b.total)
          : b.total.compareTo(a.total);
      if (cmp != 0) return cmp;
      if (a.sameStall != b.sameStall) return a.sameStall ? -1 : 1;
      return a.picked.first.label.compareTo(b.picked.first.label);
    });

    final sourceSummary = hasCatalogVerified && hasCallerSupplied
        ? 'mixed'
        : hasCatalogVerified
        ? 'catalog_db_verified'
        : 'caller_supplied_unverified';

    return {
      'operation': 'find_combinations',
      'budget': budget,
      'price_source_summary': sourceSummary,
      'candidate_scope': 'caller_supplied_subset',
      'is_globally_optimal': false,
      'scope_note':
          'Evaluated only over the provided candidate items; not guaranteed globally optimal across the entire catalog.',
      'evaluated_combinations_count': evaluatedCount,
      'matching_combinations_count': combos.length,
      'unverified_menu_ids': missingIds.toList(),
      'combinations': [
        for (final c in combos.take(limit))
          {
            'total_price': c.total,
            'remaining_budget': budget - c.total,
            'same_stall': c.sameStall,
            'items': [
              for (var i = 0; i < c.picked.length; i++)
                {
                  'group': resolvedGroups[i].name,
                  if (c.picked[i].menuId != null) 'menu_id': c.picked[i].menuId,
                  'label': c.picked[i].label,
                  if (c.picked[i].stallName != null)
                    'stall_name': c.picked[i].stallName,
                  'unit_price': c.picked[i].unitPrice,
                  'price_source': c.picked[i].priceSource,
                },
            ],
          },
      ],
    };
  }

  Future<
    ({
      List<_ResolvedLineItem> items,
      List<String> missingMenuIds,
      String priceSourceSummary,
    })
  >
  _resolveLineItems(List<Object?> rawItems) async {
    final menuIds = <String>{};
    final parsed = <Map<String, Object?>>[];
    for (final entry in rawItems) {
      if (entry is! Map) {
        throw const FormatException('Setiap elemen items harus berupa objek.');
      }
      final m = Map<String, Object?>.from(entry);
      final mid = (m['menu_id'] as String?)?.trim();
      if (mid != null && mid.isNotEmpty) {
        if (!_uuidRe.hasMatch(mid)) {
          throw const FormatException('menu_id harus berupa UUID valid.');
        }
        menuIds.add(mid.toLowerCase());
      }
      parsed.add(m);
    }

    final verifiedById = menuIds.isEmpty
        ? const <String, AiMenuRecommendation>{}
        : await _fetchAuthoritativeMenus(menuIds.toList());

    final items = <_ResolvedLineItem>[];
    final missing = <String>[];
    var hasVerified = false;
    var hasUnverified = false;

    for (final m in parsed) {
      final qty = (_optNonNegInt(m['quantity']) ?? 1).clamp(1, 100);
      final mid = (m['menu_id'] as String?)?.trim().toLowerCase();
      if (mid != null && mid.isNotEmpty) {
        final dbItem = verifiedById[mid];
        if (dbItem == null) {
          missing.add(mid);
          continue;
        }
        hasVerified = true;
        items.add(
          _ResolvedLineItem(
            menuId: dbItem.id,
            label: dbItem.name,
            stallName: dbItem.stall.name,
            stallId: dbItem.stall.id,
            unitPrice: dbItem.price,
            quantity: qty,
            priceSource: 'catalog_db_verified',
            isOrderable: dbItem.isOrderable,
          ),
        );
      } else {
        final price = _optNonNegInt(m['unit_price']);
        final label = (m['label'] as String?)?.trim() ?? '';
        if (price == null || label.isEmpty) {
          throw const FormatException(
            'Item tanpa menu_id wajib menyertakan label dan unit_price.',
          );
        }
        hasUnverified = true;
        items.add(
          _ResolvedLineItem(
            label: label,
            unitPrice: price,
            quantity: qty,
            priceSource: 'caller_supplied_unverified',
          ),
        );
      }
    }

    final summary = hasVerified && hasUnverified
        ? 'mixed'
        : hasVerified
        ? 'catalog_db_verified'
        : 'caller_supplied_unverified';

    return (
      items: items,
      missingMenuIds: missing,
      priceSourceSummary: summary,
    );
  }

  Future<Map<String, AiMenuRecommendation>> _fetchAuthoritativeMenus(
    List<String> ids,
  ) async {
    final result = await _retrieval.getMenuItemsByIds(ids);
    final rawItems = result['items'];
    final map = <String, AiMenuRecommendation>{};
    if (rawItems is List) {
      for (final raw in rawItems) {
        if (raw is Map) {
          final item = AiMenuRecommendation.fromJson(
            Map<String, Object?>.from(raw),
          );
          map[item.id.toLowerCase()] = item;
        }
      }
    }
    return map;
  }

  int? _optNonNegInt(Object? raw) {
    if (raw == null) return null;
    if (raw is int) return raw >= 0 && raw <= 1000000000 ? raw : throw const FormatException('Angka di luar rentang valid.');
    if (raw is num && raw == raw.roundToDouble()) {
      final v = raw.toInt();
      if (v >= 0 && v <= 1000000000) return v;
      throw const FormatException('Angka di luar rentang valid.');
    }
    throw const FormatException('Nilai harus berupa bilangan bulat non-negatif.');
  }
}

class _ResolvedLineItem {
  const _ResolvedLineItem({
    this.menuId,
    required this.label,
    this.stallName,
    this.stallId,
    required this.unitPrice,
    required this.quantity,
    required this.priceSource,
    this.isOrderable,
  });

  final String? menuId;
  final String label;
  final String? stallName;
  final String? stallId;
  final int unitPrice;
  final int quantity;
  final String priceSource;
  final bool? isOrderable;
}
