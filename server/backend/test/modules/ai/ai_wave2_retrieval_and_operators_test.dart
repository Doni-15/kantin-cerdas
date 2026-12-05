import 'package:kantin_cerdas_backend/src/modules/ai/application/ai_input_guard.dart';
import 'package:kantin_cerdas_backend/src/modules/ai/application/ai_intent_parser.dart';
import 'package:kantin_cerdas_backend/src/modules/ai/domain/ai_conversation_context.dart';
import 'package:kantin_cerdas_backend/src/modules/ai/domain/ai_models.dart';
import 'package:test/test.dart';

import 'support/realistic_staging_fixture.dart';
import 'support/structured_catalog_fixture.dart';

void main() {
  group('Wave 2 — F-01 Intent-Driven Stratified Retrieval (Diversity vs Exact)', () {
    test(
      'generic food recommendation includes Makanan Utama alongside Camilan/Penutup in provider window 16',
      () async {
        final h = realisticStagingHarness();
        final res = await h.service.chat(
          customer,
          message: 'Rekomendasikan makanan maksimal Rp15.000',
          conversationContext: const AiConversationContext(null),
        );
        expect(res.status, AiResponseStatus.aiResponse);
        final candidates =
            (userContext(
                      h.transport.recordedRequests.single.body,
                    )['catalog_candidates']
                    as List)
                .cast<Map>();
        final mainMeals = candidates
            .where((c) => c['category'] == 'Makanan Utama')
            .toList();
        final snacks = candidates
            .where((c) => c['category'] == 'Camilan')
            .toList();
        expect(
          mainMeals.length,
          greaterThanOrEqualTo(4),
          reason:
              'Provider window 16 must include Makanan Utama for generic food recommendation',
        );
        expect(snacks, isNotEmpty);
        expect(
          candidates.every((c) => (c['price_idr'] as int) <= 15000),
          isTrue,
        );
      },
    );

    test(
      'explicit Camilan or Minuman recommendation NEVER forces Makanan Utama; drink recommendation spreads across stalls & price tiers',
      () async {
        final h = realisticStagingHarness();
        final snackRes = await h.service.chat(
          customer,
          message: 'Rekomendasikan camilan hemat maksimal Rp10.000',
          conversationContext: const AiConversationContext(null),
        );
        expect(snackRes.status, AiResponseStatus.aiResponse);
        final snackCands =
            (userContext(
                      h.transport.recordedRequests.last.body,
                    )['catalog_candidates']
                    as List)
                .cast<Map>();
        expect(
          snackCands.every((c) => c['category'] == 'Camilan'),
          isTrue,
          reason:
              'Never force Makanan Utama when user explicitly asks for Camilan',
        );

        final drinkRes = await h.service.chat(
          customer,
          message: 'Rekomendasikan minuman segar maksimal Rp10.000',
          conversationContext: const AiConversationContext(null),
        );
        expect(drinkRes.status, AiResponseStatus.aiResponse);
        final drinkCands =
            (userContext(
                      h.transport.recordedRequests.last.body,
                    )['catalog_candidates']
                    as List)
                .cast<Map>();
        expect(drinkCands.every((c) => c['category'] == 'Minuman'), isTrue);
        final distinctStalls = drinkCands.map((c) => c['stall']).toSet();
        final maxDrinkPrice = drinkCands
            .map((c) => c['price_idr'] as int)
            .reduce((a, b) => a > b ? a : b);
        expect(distinctStalls.length, greaterThanOrEqualTo(4));
        expect(
          maxDrinkPrice,
          greaterThanOrEqualTo(7000),
          reason:
              'Drink recommendation should spread beyond Rp3k-4k water/coffee',
        );
      },
    );

    test(
      'deterministic listing and termurah/termahal strictly preserve exact price-sorted ranking',
      () async {
        final h = realisticStagingHarness(enabled: false);
        final list = await h.service.chat(
          customer,
          message: 'Daftar minuman maksimal 10000',
          conversationContext: const AiConversationContext(null),
        );
        expect(list.fallbackReason, 'deterministic_catalog');
        for (var i = 1; i < list.recommendations.length; i++) {
          expect(
            list.recommendations[i].price,
            greaterThanOrEqualTo(list.recommendations[i - 1].price),
          );
        }

        final cheapest = await h.service.chat(
          customer,
          message: 'Makanan termurah',
          conversationContext: const AiConversationContext(null),
        );
        expect(cheapest.recommendations.single.price, 4000);
      },
    );
  });

  group(
    'Wave 2 — F-09 Natural Operators (minPrice, excludeTerms, atau, multi-category)',
    () {
      test(
        'price range antara 10rb sampai 15rb enforces BOTH minPrice and maxPrice',
        () async {
          final h = realisticStagingHarness();
          final res = await h.service.chat(
            customer,
            message: 'Rekomendasi makanan antara 10rb sampai 15rb',
            conversationContext: const AiConversationContext(null),
          );
          expect(res.status, AiResponseStatus.aiResponse);
          expect(res.recommendations, isNotEmpty);
          expect(
            res.recommendations.every(
              (m) => m.price >= 10000 && m.price <= 15000,
            ),
            isTrue,
          );
          final cands =
              (userContext(
                        h.transport.recordedRequests.single.body,
                      )['catalog_candidates']
                      as List)
                  .cast<Map>();
          expect(
            cands.every((c) {
              final p = c['price_idr'] as int;
              return p >= 10000 && p <= 15000;
            }),
            isTrue,
          );
        },
      );

      test(
        'excludeTerms: selain siomay and bukan camilan enforce strict exclusion while tanpa ayam stays clarify',
        () async {
          final h = realisticStagingHarness();
          final ex1 = await h.service.chat(
            customer,
            message: 'Selain siomay ada camilan apa lagi?',
            conversationContext: const AiConversationContext(null),
          );
          expect(ex1.recommendations, isNotEmpty);
          expect(
            ex1.recommendations.every(
              (m) => !m.name.toLowerCase().contains('siomay'),
            ),
            isTrue,
          );

          final ex2 = await h.service.chat(
            customer,
            message: 'Makanan bukan camilan maksimal 15000',
            conversationContext: const AiConversationContext(null),
          );
          expect(ex2.recommendations, isNotEmpty);
          expect(
            ex2.recommendations.every(
              (m) => m.category.toLowerCase() != 'camilan' && m.price <= 15000,
            ),
            isTrue,
          );

          // Ingredient-absence safety boundary MUST remain clarify!
          final ingredientUnsafe = await h.service.chat(
            customer,
            message: 'makanan tanpa ayam maksimal 15000',
            conversationContext: const AiConversationContext(null),
          );
          expect(ingredientUnsafe.fallbackReason, 'clarification_required');
        },
      );

      test(
        'alternative options (nasi goreng atau mie ayam, pedas atau gurih) and multi-category recommendation work cleanly',
        () async {
          final h = realisticStagingHarness();
          final altDish = await h.service.chat(
            customer,
            message: 'Enaknya nasi goreng atau mie ayam ya?',
            conversationContext: const AiConversationContext(null),
          );
          expect(altDish.status, AiResponseStatus.aiResponse);
          expect(altDish.recommendations, isNotEmpty);
          final altCands =
              (userContext(
                        h.transport.recordedRequests.last.body,
                      )['catalog_candidates']
                      as List)
                  .cast<Map>();
          expect(
            altCands.any(
              (c) =>
                  (c['name'] as String).toLowerCase().contains('nasi goreng'),
            ),
            isTrue,
          );
          expect(
            altCands.any(
              (c) => (c['name'] as String).toLowerCase().contains('mie ayam'),
            ),
            isTrue,
          );

          final altPref = await h.service.chat(
            customer,
            message: 'Rekomendasi makanan pedas atau gurih maksimal 15rb',
            conversationContext: const AiConversationContext(null),
          );
          expect(altPref.status, AiResponseStatus.aiResponse);
          expect(altPref.recommendations, isNotEmpty);

          final multiCat = await h.service.chat(
            customer,
            message: 'Rekomendasi makanan dan minuman maksimal 20rb',
            conversationContext: const AiConversationContext(null),
          );
          expect(multiCat.status, AiResponseStatus.aiResponse);
          expect(multiCat.recommendations, isNotEmpty);

          // Extreme rank across 2 categories MUST still require clarification.
          final multiExtreme = await h.service.chat(
            customer,
            message: 'makanan dan minuman termahal',
            conversationContext: const AiConversationContext(null),
          );
          expect(multiExtreme.fallbackReason, 'clarification_required');
        },
      );

      test(
        'Audit CRITICAL-01, HIGH-01, HIGH-02, LOW-01: negated max budget, implicit/hyphen ranges, conjoined exclusions, non-budget antara',
        () async {
          // CRITICAL-01: "tidak lebih dari 15000" & "gak lebih dari 10rb" MUST be maxBudget, NEVER minPrice!
          final neg1 = AiInputGuard.analyze('makanan tidak lebih dari 15000');
          expect(neg1.invalidBudget, isFalse);
          expect(neg1.minPrice, isNull);
          expect(neg1.maxBudget, 15000);

          final neg2 = AiInputGuard.analyze('minuman gak lebih dari 10rb');
          expect(neg2.invalidBudget, isFalse);
          expect(neg2.minPrice, isNull);
          expect(neg2.maxBudget, 10000);

          // HIGH-01: implicit and hyphenated ranges parse cleanly while negative bounds still fail
          for (final expr in [
            'makanan 10rb-15rb',
            'makanan 10rb sampai 15rb',
            'makanan antara 10-15rb',
            'makanan antara 10rb - 15rb',
          ]) {
            final parsed = AiInputGuard.analyze(expr);
            expect(parsed.invalidBudget, isFalse, reason: expr);
            expect(parsed.minPrice, 10000, reason: expr);
            expect(parsed.maxBudget, 15000, reason: expr);
          }
          expect(
            AiInputGuard.analyze('makanan budget -15rb').invalidBudget,
            isTrue,
          );

          // LOW-01: non-budget "antara" and double-spaced "di  bawah"
          final nonBudgetAntara = AiInputGuard.analyze(
            'pilihkan antara nasi goreng atau mie ayam',
          );
          expect(nonBudgetAntara.invalidBudget, isFalse);
          final dblSpace = AiInputGuard.analyze('makanan di  bawah 15rb');
          expect(dblSpace.maxBudget, 14999);
          expect(dblSpace.strictMaxBudget, isTrue);

          // HIGH-02: conjoined exclusions NEVER invert 2nd excluded term into positive keyword
          final h = realisticStagingHarness();
          final conj = classifyAiIntent(
            AiInputGuard.analyze(
              'makanan selain siomay dan bakso maksimal 15000',
            ),
          );
          expect(conj.query?.keyword, isEmpty);
          expect(conj.query?.excludeTerms, ['siomay', 'bakso']);
          final conjRes = await h.service.chat(
            customer,
            message: 'makanan selain siomay dan bakso maksimal 15000',
            conversationContext: const AiConversationContext(null, version: 2),
          );
          expect(conjRes.recommendations, isNotEmpty);
          expect(
            conjRes.recommendations.every(
              (m) =>
                  !m.name.toLowerCase().contains('siomay') &&
                  !m.name.toLowerCase().contains('bakso') &&
                  m.price <= 15000,
            ),
            isTrue,
          );

          final conjDrink = classifyAiIntent(
            AiInputGuard.analyze('minuman kecuali kopi dan teh'),
          );
          expect(conjDrink.query?.keyword, isEmpty);
          expect(conjDrink.query?.excludeTerms, ['kopi', 'teh']);
        },
      );
    },
  );

  group('Wave 2 — F-13 Unavailable-Only Mode & Honest Custom Category Boundary', () {
    test(
      'H07-T3 Ada yang lagi habis di Dapur Nusantara? returns ONLY unavailable items',
      () async {
        final h = realisticStagingHarness(enabled: false);
        final res = await h.service.chat(
          customer,
          message: 'Ada yang lagi habis di Dapur Nusantara?',
          conversationContext: const AiConversationContext(null),
        );
        expect(res.recommendations, isNotEmpty);
        expect(
          res.recommendations.every(
            (m) => !m.isOrderable && m.stall.name == 'Dapur Nusantara',
          ),
          isTrue,
        );
      },
    );

    test(
      'custom Owner category is retrievable on unscoped queries without being fabricated as makanan',
      () async {
        final h = realisticStagingHarness(enabled: false);
        final sample = h.store.rows.first.menu;
        h.store.rows.add(
          FixtureRow(
            AiMenuRecommendation.fromJson({
              ...sample.toJson(),
              'id': menuId(950),
              'name': 'Paket Hemat Mahasiswa',
              'category': 'Promo Spesial',
              'price': 10000,
            }),
          ),
        );

        // Unscoped query finds custom category item cleanly.
        final unscoped = await h.service.chat(
          customer,
          message: 'Cari Paket Hemat Mahasiswa',
          conversationContext: const AiConversationContext(null),
        );
        expect(
          unscoped.recommendations.any((m) => m.id == menuId(950)),
          isTrue,
        );

        // Explicit category='makanan' MUST NOT fabricate taxonomy for arbitrary 'Promo Spesial'.
        final foodOnly = classifyAiIntent(
          AiInputGuard.analyze('Daftar makanan maksimal 10000'),
        );
        expect(foodOnly.query?.category, 'makanan');
        final foodRes = await h.service.chat(
          customer,
          message: 'Daftar makanan maksimal 10000',
          conversationContext: const AiConversationContext(null),
        );
        expect(
          foodRes.recommendations.any((m) => m.id == menuId(950)),
          isFalse,
          reason:
              'Arbitrary custom category Promo Spesial must not be fabricated as makanan',
        );
      },
    );
  });
}
