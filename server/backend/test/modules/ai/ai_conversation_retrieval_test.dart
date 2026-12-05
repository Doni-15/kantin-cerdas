import 'package:test/test.dart';
import 'package:kantin_cerdas_backend/src/modules/ai/application/ai_catalog_rpc_budget.dart';
import 'package:kantin_cerdas_backend/src/modules/ai/application/ai_catalog_retrieval.dart';
import 'package:kantin_cerdas_backend/src/modules/ai/domain/ai_catalog_query.dart';
import 'support/structured_catalog_fixture.dart';

void main() {
  test(
    'attempt accounting includes failure, rejects sixth invocation',
    () async {
      final budget = AiCatalogRpcBudget();
      for (var n = 0; n < 4; n++) {
        await budget.run(() async => [1], (r) => r.length);
      }
      await expectLater(
        budget.run<List<int>>(
          () async => throw StateError('fixture'),
          (r) => r.length,
        ),
        throwsStateError,
      );
      var called = false;
      await expectLater(
        budget.run(() async {
          called = true;
          return [1];
        }, (r) => r.length),
        throwsStateError,
      );
      expect(called, isFalse);
      expect(budget.attempts, 5);
      expect(budget.retrievalRows, 4);
    },
  );
  test('synthetic pool and fresh verification are bounded', () async {
    final store = FixtureStore(), budget = AiCatalogRpcBudget();
    final result = await retrieveRecommendationPool(
      store,
      const AiCatalogQuery(keyword: '', maxPrice: 20000, limit: 50),
      ['value', 'convenience'],
      budget: budget,
    );
    expect(result.items.length, lessThanOrEqualTo(50));
    final ids = result.items.take(16).map((r) => r.id).toList();
    await verifyCatalogReferences(store, ids, budget: budget);
    expect(budget.attempts, lessThanOrEqualTo(5));
    expect(budget.retrievalRows, lessThanOrEqualTo(66));
    expect(budget.verificationRows, lessThanOrEqualTo(16));
    expect(
      result.items.every((r) => r.isOrderable && r.price <= 20000),
      isTrue,
    );
  });
}
