import 'package:kantin_cerdas_backend/src/modules/ai/application/ai_input_guard.dart';
import 'package:kantin_cerdas_backend/src/modules/ai/application/ai_intent_parser.dart';
import 'package:kantin_cerdas_backend/src/modules/ai/domain/ai_catalog_query.dart';
import 'package:test/test.dart';

void main() {
  test('strict price and explicit max are conjunctive', () {
    expect(AiInputGuard.analyze('makanan di bawah Rp20.000').maxBudget,19999);
    expect(AiInputGuard.analyze('makanan maksimal Rp20.000').maxBudget,20000);
    expect(AiInputGuard.analyze('makanan di bawah 20000',explicitMaxBudget:18000).maxBudget,18000);
  });
  test('structured max/min uses category and exact stall, bounded N', () {
    final max = parseCatalogIntent(AiInputGuard.analyze('makanan paling mahal di Kedai Rasa'))!;
    expect(max.sort,AiCatalogSort.priceDesc);
    expect(max.category,'makanan');
    expect(max.stallName,'kedai rasa');
    expect(max.keyword,isEmpty);
    expect(max.limit,1);
    final min = parseCatalogIntent(AiInputGuard.analyze('100 makanan termurah'))!;
    expect(min.sort,AiCatalogSort.priceAsc);
    expect(min.limit,50);
  });
  test('general, transaction, sensitive and safety queries keep guards', () {
    for (final q in ['resep makanan termahal','checkout makanan murah',
      'makanan paling mahal untuk alergi kacang','email user@example.test makanan termahal']) {
      expect(parseCatalogIntent(AiInputGuard.analyze(q)),isNull);
    }
  });
}
