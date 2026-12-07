import 'dart:convert';

import 'package:kantin_cerdas_backend/src/modules/ai/application/bow_wow_tool_definitions.dart';
import 'package:kantin_cerdas_backend/src/modules/ai/application/bow_wow_tool_gateway.dart';
import 'package:kantin_cerdas_backend/src/modules/ai/domain/ai_models.dart';
import 'package:kantin_cerdas_backend/src/modules/ai/domain/ai_tool_contracts.dart';
import 'package:test/test.dart';

import 'support/fake_bow_wow_stores.dart';

void main() {
  group('BowWowToolGateway — allowlist, 6 tools, validation & safety', () {
    late FakeBowWowRetrievalStore retrieval;
    late BowWowToolGateway gateway;

    setUp(() {
      retrieval = FakeBowWowRetrievalStore();
      gateway = BowWowToolGateway(
        retrievalStore: retrieval,
        clock: () => DateTime.utc(2026, 12, 7, 5, 30), // 12:30 WIB (Monday)
      );
    });

    test('exposes exactly the 6 locked generic read-only tool declarations', () {
      final names = bowWowToolDeclarations.map((t) => t.name).toSet();
      expect(names, {
        BowWowToolNames.queryMenuItems,
        BowWowToolNames.queryStalls,
        BowWowToolNames.getMenuItemsByIds,
        BowWowToolNames.aggregateCatalog,
        BowWowToolNames.calculateBudget,
        BowWowToolNames.getAppInfo,
      });
      expect(names, equals(BowWowToolNames.allowlist));
    });

    test('rejects unauthorized or mutating tool names cleanly (SEC-015..018)', () async {
      for (final badTool in [
        'create_order',
        'add_to_cart',
        'checkout',
        'delete_menu',
        'exec_sql',
        'get_user_password',
        'read_env',
        '',
      ]) {
        final res = await gateway.execute(
          AiToolCall(name: badTool, args: const {}),
        );
        expect(res.isError, isTrue, reason: badTool);
        expect(res.errorCode, 'UNAUTHORIZED_TOOL', reason: badTool);
        expect(res.response['ok'], isFalse);
      }
      expect(retrieval.menuQueries, isEmpty);
      expect(retrieval.stallQueries, isEmpty);
    });

    test('executes query_menu_items with filtering, exclusions, sorting, and bounded parameters', () async {
      final res = await gateway.execute(
        const AiToolCall(
          name: BowWowToolNames.queryMenuItems,
          args: {
            'search_text': 'nasi',
            'max_price': 16000,
            'exclude_terms': ['pedas'],
            'availability': 'orderable_only',
            'sort_by': 'price_asc',
            'limit': 20,
          },
        ),
      );
      expect(res.isError, isFalse);
      expect(res.response['ok'], isTrue);
      final data = res.response['data']! as Map<String, Object?>;
      expect(data['total_count'], 1);
      final items = data['items']! as List;
      expect((items.single as Map)['name'], 'Nasi Goreng Kampung');
      expect(retrieval.menuQueries.single.limit, 20);
    });

    test('executes query_stalls with schedule and category inclusion', () async {
      final res = await gateway.execute(
        const AiToolCall(
          name: BowWowToolNames.queryStalls,
          args: {
            'is_open': true,
            'include_schedules': true,
            'include_categories': true,
          },
        ),
      );
      expect(res.isError, isFalse);
      final data = res.response['data']! as Map<String, Object?>;
      expect(data['total_count'], 1);
      final stalls = data['stalls']! as List;
      expect((stalls.single as Map)['name'], 'Kantin Bu Ani');
      expect((stalls.single as Map)['schedules'], isNotEmpty);
    });

    test('executes get_menu_items_by_ids and validates strict UUID list', () async {
      final okRes = await gateway.execute(
        const AiToolCall(
          name: BowWowToolNames.getMenuItemsByIds,
          args: {
            'menu_ids': [
              FakeBowWowRetrievalStore.menuNasiGorengId,
              FakeBowWowRetrievalStore.menuEsTehId,
            ],
          },
        ),
      );
      expect(okRes.isError, isFalse);
      final data = okRes.response['data']! as Map<String, Object?>;
      expect((data['items']! as List), hasLength(2));

      final badRes = await gateway.execute(
        const AiToolCall(
          name: BowWowToolNames.getMenuItemsByIds,
          args: {
            'menu_ids': ['not-a-uuid; DROP TABLE menu_items;--'],
          },
        ),
      );
      expect(badRes.isError, isTrue);
      expect(badRes.errorCode, 'INVALID_TOOL_ARGUMENTS');
    });

    test('executes aggregate_catalog safely', () async {
      final res = await gateway.execute(
        const AiToolCall(
          name: BowWowToolNames.aggregateCatalog,
          args: {
            'entity': 'menu_items',
            'availability': 'orderable_only',
          },
        ),
      );
      expect(res.isError, isFalse);
      final data = res.response['data']! as Map<String, Object?>;
      expect(data['total_count'], 3);
      expect(data['min_price'], 5000);
      expect(data['max_price'], 18000);
    });

    test('executes get_app_info topics (current_time WIB, overview, ordering_flow, assistant_capabilities)', () async {
      final res = await gateway.execute(
        const AiToolCall(
          name: BowWowToolNames.getAppInfo,
          args: {'topic': 'current_time'},
        ),
      );
      expect(res.isError, isFalse);
      final data = res.response['data']! as Map<String, Object?>;
      expect(data['timezone'], 'Asia/Jakarta');
      expect(data['jakarta_date'], '2026-12-07');
      expect(data['jakarta_time_wib'], '12:30 WIB');
      expect(data['day_name_id'], 'Senin');

      final capRes = await gateway.execute(
        const AiToolCall(
          name: BowWowToolNames.getAppInfo,
          args: {'topic': 'assistant_capabilities'},
        ),
      );
      expect(capRes.isError, isFalse);
      final capData = capRes.response['data']! as Map<String, Object?>;
      expect(capData['assistant_name'], 'Bow Wow');
      expect(capData['underlying_provider'], 'Google Gemini');
    });

    test('BowWowBudgetCalculator resolves authoritative DB prices, flags unverified prices, and labels find_combinations as non-globally-optimal (REV-007)', () async {
      // 1. Lookup otoritatif DB via menu_id (mengabaikan harga input pemanggil).
      final authRes = await gateway.execute(
        const AiToolCall(
          name: BowWowToolNames.calculateBudget,
          args: {
            'operation': 'sum_and_budget',
            'budget': 25000,
            'items': [
              {
                'menu_id': FakeBowWowRetrievalStore.menuNasiGorengId,
                'unit_price': 1000, // tampered caller price MUST be ignored!
                'quantity': 1,
              },
              {
                'menu_id': FakeBowWowRetrievalStore.menuEsTehId,
                'quantity': 1,
              },
            ],
          },
        ),
      );
      expect(authRes.isError, isFalse);
      final authData = authRes.response['data']! as Map<String, Object?>;
      expect(authData['price_source_summary'], 'catalog_db_verified');
      expect(authData['grand_total'], 20000); // 15000 + 5000 from DB, NOT 1000!
      expect(authData['remaining_budget'], 5000);
      expect(authData['is_within_budget'], isTrue);

      // 2. Estimasi pemanggil yang belum terverifikasi (tanpa menu_id) diberi label eksplisit.
      final estRes = await gateway.execute(
        const AiToolCall(
          name: BowWowToolNames.calculateBudget,
          args: {
            'operation': 'sum_and_budget',
            'budget': 20000,
            'items': [
              {'label': 'Kerupuk', 'unit_price': 3000, 'quantity': 2},
            ],
          },
        ),
      );
      expect(estRes.isError, isFalse);
      final estData = estRes.response['data']! as Map<String, Object?>;
      expect(estData['price_source_summary'], 'caller_supplied_unverified');
      expect(estData['grand_total'], 6000);

      // 3. Heuristik find_combinations melaporkan is_globally_optimal: false secara eksplisit.
      final comboRes = await gateway.execute(
        const AiToolCall(
          name: BowWowToolNames.calculateBudget,
          args: {
            'operation': 'find_combinations',
            'budget': 22000,
            'groups': [
              {
                'group_name': 'makanan',
                'candidates': [
                  {'menu_id': FakeBowWowRetrievalStore.menuNasiGorengId},
                  {'menu_id': FakeBowWowRetrievalStore.menuAyamGeprekId},
                ],
              },
              {
                'group_name': 'minuman',
                'candidates': [
                  {'menu_id': FakeBowWowRetrievalStore.menuEsTehId},
                ],
              },
            ],
          },
        ),
      );
      expect(comboRes.isError, isFalse);
      final comboData = comboRes.response['data']! as Map<String, Object?>;
      expect(comboData['is_globally_optimal'], isFalse);
      expect(comboData['scope_note'], isA<String>());
      final combos = comboData['combinations']! as List;
      expect(combos, hasLength(1)); // 15000+5000=20000 <= 22000; 18000+5000=23000 > 22000
      expect((combos.single as Map)['total_price'], 20000);

      // 4. Pemeringkatan min/max/avg eksak pada compare_prices.
      final cmpRes = await gateway.execute(
        const AiToolCall(
          name: BowWowToolNames.calculateBudget,
          args: {
            'operation': 'compare_prices',
            'items': [
              {'menu_id': FakeBowWowRetrievalStore.menuNasiGorengId},
              {'menu_id': FakeBowWowRetrievalStore.menuAyamGeprekId},
              {'menu_id': FakeBowWowRetrievalStore.menuEsTehId},
            ],
          },
        ),
      );
      expect(cmpRes.isError, isFalse);
      final cmpData = cmpRes.response['data']! as Map<String, Object?>;
      expect(cmpData['price_source_summary'], 'catalog_db_verified');
      expect((cmpData['cheapest']! as Map)['unit_price'], 5000);
      expect((cmpData['most_expensive']! as Map)['unit_price'], 18000);
      expect(cmpData['difference_min_max'], 13000);
    });

    test('blocks duplicate identical tool call within the same turn', () async {
      final seen = <String>{};
      const call = AiToolCall(
        name: BowWowToolNames.queryStalls,
        args: {'is_open': true},
      );
      final first = await gateway.execute(call, seenCallSignatures: seen);
      final second = await gateway.execute(call, seenCallSignatures: seen);
      expect(first.isError, isFalse);
      expect(second.isError, isTrue);
      expect(second.errorCode, 'DUPLICATE_TOOL_CALL');
      expect(retrieval.stallQueries, hasLength(1));
    });

    test('truncates oversized tool output descriptions and masks raw database errors', () async {
      final hugeDesc = 'A' * 2000;
      final bigStore = FakeBowWowRetrievalStore(
        items: [
          for (var i = 0; i < 20; i++)
            AiMenuRecommendation(
              id: '77777777-7777-7777-7777-7777777700${i.toString().padLeft(2, '0')}',
              name: 'Menu Panjang $i',
              description: hugeDesc,
              category: 'Makanan Berat',
              price: 10000 + i * 500,
              hasPhoto: false,
              isAvailable: true,
              isOrderable: true,
              stall: FakeBowWowRetrievalStore.defaultStalls[0].toSummary(),
            ),
        ],
      );
      final bigGateway = BowWowToolGateway(retrievalStore: bigStore);
      final res = await bigGateway.execute(
        const AiToolCall(
          name: BowWowToolNames.queryMenuItems,
          args: {'limit': 20},
        ),
      );
      expect(res.isError, isFalse);
      expect(utf8.encode(jsonEncode(res.response)).length, lessThanOrEqualTo(BowWowToolGateway.maxResultBytes));

      // Exception DB mentah tidak boleh membocorkan detail internal SQL.
      retrieval.nextError = Exception('FATAL: password authentication failed for role postgres');
      final errRes = await gateway.execute(
        const AiToolCall(name: BowWowToolNames.queryStalls, args: {}),
      );
      expect(errRes.isError, isTrue);
      expect(errRes.errorCode, 'RETRIEVAL_UNAVAILABLE');
      expect(jsonEncode(errRes.response), isNot(contains('postgres')));
      expect(jsonEncode(errRes.response), isNot(contains('password')));
    });
  });
}
