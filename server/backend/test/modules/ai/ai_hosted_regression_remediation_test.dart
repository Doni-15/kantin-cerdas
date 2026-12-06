import 'dart:convert';

import 'package:kantin_cerdas_backend/src/modules/ai/application/ai_grounded_explanation_validator.dart';
import 'package:kantin_cerdas_backend/src/modules/ai/application/ai_input_guard.dart';
import 'package:kantin_cerdas_backend/src/modules/ai/application/ai_intent_parser.dart';
import 'package:kantin_cerdas_backend/src/modules/ai/application/ai_response_builder.dart';
import 'package:kantin_cerdas_backend/src/modules/ai/application/ai_service.dart';
import 'package:kantin_cerdas_backend/src/modules/ai/data/ai_http_transport.dart';
import 'package:kantin_cerdas_backend/src/modules/ai/data/gemini_ai_provider.dart';
import 'package:kantin_cerdas_backend/src/modules/ai/domain/ai_catalog_query.dart';
import 'package:kantin_cerdas_backend/src/modules/ai/domain/ai_conversation_context.dart';
import 'package:kantin_cerdas_backend/src/modules/ai/domain/ai_grounded_explanation.dart';
import 'package:kantin_cerdas_backend/src/modules/ai/domain/ai_models.dart';
import 'package:kantin_cerdas_backend/src/modules/ai/domain/ai_store.dart';
import 'package:test/test.dart';

import 'support/realistic_staging_fixture.dart';
import 'support/structured_catalog_fixture.dart';

AiHttpResponse _g2Reply({
  required List<String> ids,
  bool general = false,
  String summary = 'Pilihan terverifikasi.',
  Map<String, Object?>? explanation,
  String? topicHint,
  bool uncertainty = false,
}) => AiHttpResponse(
  statusCode: 200,
  body: jsonEncode({
    'candidates': [
      {
        'finishReason': 'STOP',
        'content': {
          'parts': [
            {
              'text': jsonEncode({
                'summary_text': summary,
                'recommended_menu_ids': ids,
                'is_general_culinary': general,
                'has_uncertainty_notice': uncertainty,
                'explanation': ?explanation,
                'topic_hint': ?topicHint,
              }),
            },
          ],
        },
      },
    ],
  }),
);

/// Realistic hosted-mirror catalog featuring:
/// - Main dishes at 10k, 12k, 14k (Nasi Ayam Kecap), 14k (Bakso Kuah), 17k (Mie Ayam), 18k (Soto Ayam), 21k (Nasi Soto Medan)
/// - Cheaper snacks at 4k..8k (to reproduce R05)
/// - Drinks at 3k..9k
List<FixtureRow> _hostedLikeCatalog() {
  AiMenuRecommendation item(
    int idx,
    String name,
    String category,
    int price, {
    String desc = '',
    String stallName = 'Warung Nusantara',
    String stallId = '20000000-0000-0000-0000-000000000001',
    String block = 'A',
    int wait = 8,
  }) => AiMenuRecommendation(
    id: menuId(idx),
    name: name,
    description: desc.isEmpty ? name : desc,
    category: category,
    price: price,
    hasPhoto: false,
    isAvailable: true,
    isOrderable: true,
    stall: AiStallSummary(
      id: stallId,
      name: stallName,
      block: block,
      waitMinutes: wait,
      isOpen: true,
      ownerIsActive: true,
    ),
  );

  const s1 = '20000000-0000-0000-0000-000000000001';
  const s2 = '20000000-0000-0000-0000-000000000002';
  const s3 = '20000000-0000-0000-0000-000000000003';
  const s4 = '20000000-0000-0000-0000-000000000004';
  return [
    // Snacks cheaper than 10k (dominate priceAsc under 14k unless R05 soft-boosts main dishes)
    FixtureRow(
      item(
        1,
        'Siomay',
        'Camilan',
        4000,
        stallName: 'Kedai Cemil',
        stallId: s2,
        block: 'B',
      ),
    ),
    FixtureRow(
      item(
        2,
        'Bakwan Jagung',
        'Camilan',
        4000,
        stallName: 'Kedai Cemil',
        stallId: s2,
        block: 'B',
      ),
    ),
    FixtureRow(
      item(
        3,
        'Tahu Isi',
        'Camilan',
        5000,
        stallName: 'Kedai Cemil',
        stallId: s2,
        block: 'B',
      ),
    ),
    FixtureRow(
      item(
        4,
        'Pisang Goreng',
        'Camilan',
        5000,
        stallName: 'Pojok Jajan',
        stallId: s3,
        block: 'C',
      ),
    ),
    FixtureRow(
      item(
        5,
        'Risoles Mayo',
        'Camilan',
        6000,
        stallName: 'Pojok Jajan',
        stallId: s3,
        block: 'C',
      ),
    ),
    FixtureRow(
      item(
        6,
        'Cireng Rujak',
        'Camilan',
        7000,
        stallName: 'Pojok Jajan',
        stallId: s3,
        block: 'C',
      ),
    ),
    FixtureRow(
      item(
        7,
        'Roti Bakar',
        'Camilan',
        8000,
        stallName: 'Pojok Jajan',
        stallId: s3,
        block: 'C',
      ),
    ),
    // Main dishes in [10k..15k]
    FixtureRow(
      item(
        10,
        'Nasi Telur Dadar',
        'Makanan Utama',
        10000,
        desc: 'Nasi putih dengan telur dadar hangat',
        stallName: 'Warung Berkah',
        stallId: s1,
        block: 'A',
        wait: 5,
      ),
    ),
    FixtureRow(
      item(
        11,
        'Mie Goreng Spesial',
        'Makanan Utama',
        12000,
        desc: 'Mie goreng gurih dengan sayuran',
        stallName: 'Dapur Rasa',
        stallId: s4,
        block: 'D',
        wait: 7,
      ),
    ),
    FixtureRow(
      item(
        12,
        'Nasi Ayam Geprek',
        'Makanan Utama',
        13000,
        desc: 'Nasi hangat ayam geprek sambal bawang',
        stallName: 'Warung Berkah',
        stallId: s1,
        block: 'A',
        wait: 10,
      ),
    ),
    FixtureRow(
      item(
        13,
        'Nasi Ayam Kecap',
        'Makanan Utama',
        14000,
        desc: 'Nasi putih dengan ayam kecap manis',
        stallName: 'Dapur Rasa',
        stallId: s4,
        block: 'D',
        wait: 8,
      ),
    ),
    FixtureRow(
      item(
        14,
        'Bakso Kuah Kaldu',
        'Makanan Utama',
        14000,
        desc: 'Bakso sapi dengan kuah kaldu hangat',
        stallName: 'Kedai Kuah',
        stallId: s2,
        block: 'B',
        wait: 6,
      ),
    ),
    FixtureRow(
      item(
        15,
        'Ayam Bakar Madu',
        'Makanan Utama',
        15000,
        desc: 'Ayam bakar manis gurih dengan nasi',
        stallName: 'Warung Berkah',
        stallId: s1,
        block: 'A',
        wait: 12,
      ),
    ),
    // Soup/warm dishes unlocked at 17k..21k (reproducing R03 D2->D3)
    FixtureRow(
      item(
        16,
        'Mie Ayam Kuah',
        'Makanan Utama',
        17000,
        desc: 'Mie ayam dengan kuah kaldu gurih hangat',
        stallName: 'Kedai Kuah',
        stallId: s2,
        block: 'B',
        wait: 8,
      ),
    ),
    FixtureRow(
      item(
        17,
        'Soto Ayam',
        'Makanan Utama',
        18000,
        desc: 'Soto ayam kuah bening hangat dengan nasi',
        stallName: 'Kedai Kuah',
        stallId: s2,
        block: 'B',
        wait: 6,
      ),
    ),
    FixtureRow(
      item(
        18,
        'Nasi Soto Medan',
        'Makanan Utama',
        21000,
        desc: 'Soto Medan kuah santan hangat dengan nasi',
        stallName: 'Dapur Rasa',
        stallId: s4,
        block: 'D',
        wait: 9,
      ),
    ),
    // Drinks
    FixtureRow(
      item(
        20,
        'Es Teh Manis',
        'Minuman',
        4000,
        desc: 'Teh manis dingin segar',
        stallName: 'Kios Segar',
        stallId: s3,
        block: 'C',
        wait: 3,
      ),
    ),
    FixtureRow(
      item(
        21,
        'Teh Hangat',
        'Minuman',
        4000,
        desc: 'Teh manis hangat',
        stallName: 'Kios Segar',
        stallId: s3,
        block: 'C',
        wait: 3,
      ),
    ),
    FixtureRow(
      item(
        22,
        'Es Jeruk Peras',
        'Minuman',
        6000,
        desc: 'Jeruk peras dingin segar',
        stallName: 'Kios Segar',
        stallId: s3,
        block: 'C',
        wait: 4,
      ),
    ),
    FixtureRow(
      item(
        23,
        'Jus Alpukat',
        'Minuman',
        9000,
        desc: 'Jus alpukat segar dingin',
        stallName: 'Kios Segar',
        stallId: s3,
        block: 'C',
        wait: 5,
      ),
    ),
  ];
}

class _CountingFixtureStore extends FixtureStore {
  _CountingFixtureStore(List<FixtureRow> initialRows) {
    rows
      ..clear()
      ..addAll(initialRows);
  }
  int selectCalls = 0;
  int verifyCalls = 0;
  final List<AiCatalogQuery> recordedQueries = [];

  @override
  Future<AiCatalogSelection> selectCatalog(AiCatalogQuery query) async {
    selectCalls++;
    recordedQueries.add(query);
    return super.selectCatalog(query);
  }

  @override
  Future<List<AiMenuRecommendation>> verifyMenuCandidates(
    List<String> menuIds, {
    int? maxPrice,
    bool includeUnavailable = false,
  }) async {
    verifyCalls++;
    return super.verifyMenuCandidates(
      menuIds,
      maxPrice: maxPrice,
      includeUnavailable: includeUnavailable,
    );
  }
}

void main() {
  group('R01 — Hard Price Floor Violation & Simultaneous Budget Update', () {
    test(
      'R01 exact hosted flow: empty intersection keeps min_price=10000 and max_price=15000 with 0 Gemini dispatch',
      () async {
        final h = realisticStagingHarness();
        h.store.rows
          ..clear()
          ..addAll(_hostedLikeCatalog());

        // Turn 1: range 10k..15k -> first item is Nasi Telur Dadar Rp10.000
        final t1 = await h.service.chat(
          customer,
          message: 'Daftar makanan antara 10rb sampai 15rb',
          conversationContext: const AiConversationContext(null, version: 2),
        );
        expect(t1.recommendations, isNotEmpty);
        expect(t1.recommendations.first.price, 10000);
        expect(h.store.reserveCalls, 0);

        // Turn 2: focus ordinal 1 (price 10.000)
        final t2 = await h.service.chat(
          customer,
          message: 'Yang pertama harganya berapa?',
          conversationContext: t1.conversationContext,
        );
        expect(t2.fallbackReason, 'deterministic_catalog');
        expect(t2.reply, contains('Rp10.000'));
        expect(h.store.reserveCalls, 0);

        // Turn 3: "Ada yang lebih murah?" -> intersection [10000, 9999] is EMPTY!
        final t3 = await h.service.chat(
          customer,
          message: 'Ada yang lebih murah?',
          conversationContext: t2.conversationContext,
        );
        expect(t3.recommendations, isEmpty);
        expect(t3.fallbackReason, 'catalog_no_match');
        expect(t3.isVerifiedCatalogData, isTrue);
        expect(t3.appliedMaxBudget, 15000);
        expect(h.store.reserveCalls, 0);
        expect(h.transport.recordedRequests, isEmpty);

        final ctx3 = t3.conversationContext!.state! as AiCatalogContext;
        expect(ctx3.filters.minPrice, 10000);
        expect(ctx3.filters.maxPrice, 15000);
        expect(ctx3.focus, 1);
        expect(ctx3.refs, isNotEmpty);
      },
    );

    test(
      'R01 non-empty range intersection + simultaneous explicit budget update + unseen paraphrase',
      () async {
        final h = realisticStagingHarness();
        h.store.rows
          ..clear()
          ..addAll(_hostedLikeCatalog());

        final t1 = await h.service.chat(
          customer,
          message: 'Daftar makanan kisaran 10k-15k',
          conversationContext: const AiConversationContext(null, version: 2),
        );
        expect(t1.recommendations, isNotEmpty);
        // Find ordinal of item priced 14.000
        final idx14k = t1.recommendations.indexWhere((m) => m.price == 14000);
        expect(idx14k, greaterThanOrEqualTo(0));

        // Focus that 14.000 item
        final t2 = await h.service.chat(
          customer,
          message: 'Nomor ${idx14k + 1} harganya berapa?',
          conversationContext: t1.conversationContext,
        );
        expect(t2.reply, contains('Rp14.000'));

        // Unseen paraphrase: "Ada yang lebih hemat?" -> MUST keep min_price=10000 and cap at 13999!
        final t3 = await h.service.chat(
          customer,
          message: 'Ada yang lebih hemat?',
          conversationContext: t2.conversationContext,
        );
        expect(t3.recommendations, isNotEmpty);
        expect(
          t3.recommendations.every((m) => m.price >= 10000 && m.price < 14000),
          isTrue,
        );
        final ctx3 = t3.conversationContext!.state! as AiCatalogContext;
        expect(ctx3.filters.minPrice, 10000);
        expect(ctx3.filters.maxPrice, 15000);

        // Simultaneous explicit budget update: "Ada yang lebih murah di bawah 12rb?"
        final t4 = await h.service.chat(
          customer,
          message: 'Ada yang lebih murah di bawah 12rb?',
          conversationContext: t2.conversationContext,
        );
        expect(t4.recommendations, isNotEmpty);
        expect(
          t4.recommendations.every((m) => m.price >= 10000 && m.price <= 11999),
          isTrue,
        );
        final ctx4 = t4.conversationContext!.state! as AiCatalogContext;
        expect(ctx4.filters.minPrice, 10000);
        expect(ctx4.filters.maxPrice, 11999);

        // Simultaneous explicit budget update below floor ("di bawah 9rb") -> empty intersection, NEVER drop minPrice=10000!
        final t5 = await h.service.chat(
          customer,
          message: 'Ada yang lebih murah di bawah 9rb?',
          conversationContext: t2.conversationContext,
        );
        expect(t5.recommendations, isEmpty);
        expect(t5.fallbackReason, 'catalog_no_match');
        final ctx5 = t5.conversationContext!.state! as AiCatalogContext;
        expect(ctx5.filters.minPrice, 10000);
        expect(h.store.reserveCalls, 0);
      },
    );
  });

  group('R02 — Natural Conversational Routing & Correction A Contrast Tests', () {
    test(
      'R02 exact hosted prompt + unseen conversational paraphrases reach Gemini with budget enforced',
      () async {
        final prompts = [
          (
            msg:
                'Aku belum makan dari pagi, uangku cuma 15 ribu. Enaknya makan apa ya?',
            budget: 15000,
            expectedCategory: 'makanan',
          ),
          (
            msg:
                'Perut udah keroncongan habis rapat panjang, dompet tinggal 12rb, mending makan apa?',
            budget: 12000,
            expectedCategory: 'makanan',
          ),
          (
            msg: 'Baru kelar praktikum jam 2, punya 15rb enaknya beli apa ya?',
            budget: 15000,
            expectedCategory: null,
          ),
          (
            msg:
                'Lagi haus habis olahraga, uangku cuma 10rb enaknya minum apa?',
            budget: 10000,
            expectedCategory: 'minuman',
          ),
          (
            msg:
                'Bosan sama menu yang itu-itu aja, kira-kira makan apa ya maksimal 15rb?',
            budget: 15000,
            expectedCategory: 'makanan',
          ),
          (
            msg: 'Gak tahu mau makan apa hari ini, uangku tinggal 14rb doang',
            budget: 14000,
            expectedCategory: 'makanan',
          ),
          // Unseen phrasing WITHOUT standard recommendation cue (no rekomendasi/saran/enaknya/makan apa)
          (
            msg: 'Perut udah bunyi nih dari tadi siang, duit cuma ada 15rb',
            budget: 15000,
            expectedCategory: 'makanan',
          ),
        ];

        for (final p in prompts) {
          final h = realisticStagingHarness();
          h.store.rows
            ..clear()
            ..addAll(_hostedLikeCatalog());
          final res = await h.service.chat(
            customer,
            message: p.msg,
            conversationContext: const AiConversationContext(null, version: 2),
          );
          expect(
            res.status,
            AiResponseStatus.aiResponse,
            reason:
                'Failed routing for: ${p.msg} (fallback=${res.fallbackReason})',
          );
          expect(res.fallbackUsed, isFalse, reason: p.msg);
          expect(res.appliedMaxBudget, p.budget, reason: p.msg);
          expect(res.recommendations, isNotEmpty, reason: p.msg);
          expect(
            res.recommendations.every((m) => m.price <= p.budget),
            isTrue,
            reason: p.msg,
          );
          expect(h.store.reserveCalls, 1, reason: p.msg);
          expect(h.transport.recordedRequests, hasLength(1), reason: p.msg);
          final ctx = res.conversationContext?.state;
          expect(ctx, isA<AiCatalogContext>(), reason: p.msg);
          final catalogCtx = ctx! as AiCatalogContext;
          expect(catalogCtx.filters.maxPrice, p.budget, reason: p.msg);
          if (p.expectedCategory != null) {
            expect(
              catalogCtx.filters.category,
              p.expectedCategory,
              reason: p.msg,
            );
          }
        }
      },
    );

    test(
      'Correction A contrast: open rec + explicit dish entity, open rec + exclusion, absent dish + long narrative, and ambiguous unknown',
      () async {
        // 1) Open recommendation WITH explicit dish entity -> MUST preserve entity 'ayam'!
        final hEntity = realisticStagingHarness();
        hEntity.store.rows
          ..clear()
          ..addAll(_hostedLikeCatalog());
        final rEntity = await hEntity.service.chat(
          customer,
          message:
              'Aku belum makan dari pagi, enaknya makan ayam apa ya maksimal 15rb?',
          conversationContext: const AiConversationContext(null, version: 2),
        );
        expect(rEntity.status, AiResponseStatus.aiResponse);
        expect(rEntity.recommendations, isNotEmpty);
        expect(
          rEntity.recommendations.every(
            (m) => m.name.toLowerCase().contains('ayam') && m.price <= 15000,
          ),
          isTrue,
        );

        // 2) Open recommendation WITH exclusion -> MUST preserve exclude_terms=['siomay']!
        final hExcl = realisticStagingHarness();
        hExcl.store.rows
          ..clear()
          ..addAll(_hostedLikeCatalog());
        final rExcl = await hExcl.service.chat(
          customer,
          message:
              'Aku belum makan dari pagi, uangku cuma 15 ribu. Enaknya makan apa ya selain siomay?',
          conversationContext: const AiConversationContext(null, version: 2),
        );
        expect(rExcl.status, AiResponseStatus.aiResponse);
        expect(rExcl.recommendations, isNotEmpty);
        expect(
          rExcl.recommendations.every(
            (m) => !m.name.toLowerCase().contains('siomay') && m.price <= 15000,
          ),
          isTrue,
        );
        final ctxExcl = rExcl.conversationContext!.state! as AiCatalogContext;
        expect(ctxExcl.filters.excludeTerms, contains('siomay'));
        expect(ctxExcl.filters.maxPrice, 15000);

        // 3) Absent concrete dish WITH long situational narrative -> MUST NOT offload; 0 Gemini dispatch!
        final hAbsent = realisticStagingHarness();
        hAbsent.store.rows
          ..clear()
          ..addAll(_hostedLikeCatalog());
        for (final msg in [
          'Aku belum makan dari pagi, capek habis praktikum seharian dan dompet lagi tipis 15rb, pengen sushi salmon',
          'Baru pulang kuliah hujan deras banget, perut lapar, lagi pengen mie ramen buat makan siang maksimal 15rb',
          'Lagi pengen banget makan pizza pepperoni habis kerja kelompok, budgetku cuma 15rb',
          'Aku belum makan dari pagi, enaknya makan sushi apa ya maksimal 15rb?',
        ]) {
          final rAbsent = await hAbsent.service.chat(
            customer,
            message: msg,
            conversationContext: const AiConversationContext(null, version: 2),
          );
          expect(rAbsent.recommendations, isEmpty, reason: msg);
          expect(
            rAbsent.fallbackReason,
            anyOf('catalog_no_match', 'clarification_required'),
            reason: msg,
          );
        }
        expect(hAbsent.store.reserveCalls, 0);
        expect(hAbsent.transport.recordedRequests, isEmpty);

        // 4) Ambiguous unknown token -> focused clarification / honest no-match, NEVER silent broaden!
        final hAmbig = realisticStagingHarness();
        hAmbig.store.rows
          ..clear()
          ..addAll(_hostedLikeCatalog());
        final rAmbig = await hAmbig.service.chat(
          customer,
          message: 'Mau flibbertigibbet maksimal 15rb',
          conversationContext: const AiConversationContext(null, version: 2),
        );
        expect(rAmbig.recommendations, isEmpty);
        expect(hAmbig.store.reserveCalls, 0);
      },
    );
  });

  group(
    'R03 — Budget & Preference Continuity (v3), Trait Lifecycle & Dual-Boundary Retrieval',
    () {
      test(
        'R03 full D1 -> D2 -> D3 conversation retains 15k on D2, updates to 20k on D3, and preserves berkuah+hangat via v3',
        () async {
          final seenTraitsPerDispatch = <List<String>>[];
          final seenCandidateNamesPerDispatch = <List<String>>[];
          final h = AiHarness(
            respond: (_, _, body) {
              final ctx = userContext(body);
              final summary = ctx['active_context_summary'] as Map;
              final traits =
                  ((summary['soft_preference_traits'] as List?) ?? [])
                      .cast<String>();
              seenTraitsPerDispatch.add(traits);
              final cands = (ctx['catalog_candidates'] as List).cast<Map>();
              seenCandidateNamesPerDispatch.add(
                cands.map((c) => c['name'] as String).toList(),
              );
              // Simulate Gemini picking soup item if traits contain berkuah
              final picked = traits.contains('berkuah')
                  ? cands
                        .where((c) {
                          final n = (c['name'] as String).toLowerCase();
                          final d =
                              (c['description_untrusted'] as String? ?? '')
                                  .toLowerCase();
                          return n.contains('soto') ||
                              n.contains('bakso') ||
                              d.contains('kuah');
                        })
                        .take(2)
                        .toList()
                  : cands.take(2).toList();
              final ids = (picked.isEmpty ? cands.take(2) : picked)
                  .map((c) => c['id'] as String)
                  .toList();
              return _g2Reply(
                ids: ids,
                explanation: {
                  'selection_rationale': 'budget_match',
                  'comparison_focus': ids.length >= 2 ? 'price' : 'none',
                  'qualifiers': traits.contains('berkuah')
                      ? ['taste_unverified']
                      : <String>[],
                  'follow_up_slot': 'none',
                },
              );
            },
          );
          h.store.rows
            ..clear()
            ..addAll(_hostedLikeCatalog());

          // Verify capability advertises v3 cleanly alongside v1 & v2
          final status = await h.service.getStatus(customer);
          final caps =
              status.toJson()['conversation_context_capabilities'] as Map;
          expect(caps['supported_versions'], [1, 2, 3]);
          expect(caps['preferred_version'], 3);

          // D1: natural conversational input with 15k budget
          final d1 = await h.service.chat(
            customer,
            message:
                'Aku belum makan dari pagi, uangku cuma 15 ribu. Enaknya makan apa ya?',
            conversationContext: const AiConversationContext(null, version: 3),
          );
          expect(d1.status, AiResponseStatus.aiResponse);
          expect(d1.recommendations.every((m) => m.price <= 15000), isTrue);
          expect(d1.conversationContext?.version, 3);

          // D2: "Pengen yang berkuah hangat dong" -> MUST retain budget 15.000!
          final d2 = await h.service.chat(
            customer,
            message: 'Pengen yang berkuah hangat dong',
            conversationContext: d1.conversationContext,
          );
          expect(d2.status, AiResponseStatus.aiResponse);
          expect(d2.appliedMaxBudget, 15000);
          expect(d2.recommendations, isNotEmpty);
          expect(
            d2.recommendations.every((m) => m.price <= 15000),
            isTrue,
            reason: 'D2 MUST enforce budget <= 15000 (no Soto Ayam 18k!)',
          );
          final wire2 = d2.conversationContext!.toJson();
          expect(wire2['v'], 3);
          final state2 = wire2['state'] as Map;
          expect((state2['filters'] as Map)['max_price'], 15000);
          expect(
            state2['preference_traits'],
            containsAll(['berkuah', 'hangat']),
          );

          // D3: "Kalau uangku jadi 20 ribu gimana?" -> MUST update budget to 20.000 AND carry berkuah+hangat!
          final d3 = await h.service.chat(
            customer,
            message: 'Kalau uangku jadi 20 ribu gimana?',
            conversationContext: d2.conversationContext,
          );
          expect(d3.status, AiResponseStatus.aiResponse);
          expect(d3.appliedMaxBudget, 20000);
          expect(d3.recommendations, isNotEmpty);
          expect(d3.recommendations.every((m) => m.price <= 20000), isTrue);
          expect(
            seenTraitsPerDispatch.last,
            containsAll(['berkuah', 'hangat']),
          );
          expect(seenCandidateNamesPerDispatch.last, contains('Soto Ayam'));
          final wire3 = d3.conversationContext!.toJson();
          final state3 = wire3['state'] as Map;
          expect((state3['filters'] as Map)['max_price'], 20000);
          expect(
            state3['preference_traits'],
            containsAll(['berkuah', 'hangat']),
          );
        },
      );

      test(
        'Correction C: Dual-boundary soft relevance (200+ eligible -> 50 SQL pool via bounded probe -> 16 provider window within <=5 RPCs)',
        () async {
          // Construct 200 eligible non-soup food items <= 20k + 2 soup items placed at very end (indices 201, 202)
          final bigRows = <FixtureRow>[];
          for (var i = 1; i <= 200; i++) {
            final stallIdx = (i % 10) + 1;
            bigRows.add(
              FixtureRow(
                AiMenuRecommendation(
                  id: menuId(i),
                  name: 'Nasi Paket $i',
                  description: 'Nasi goreng kering lauk biasa',
                  category: 'Makanan Utama',
                  price: 10000 + (i % 8) * 1000,
                  hasPhoto: false,
                  isAvailable: true,
                  isOrderable: true,
                  stall: AiStallSummary(
                    id: '20000000-0000-0000-0000-${stallIdx.toString().padLeft(12, '0')}',
                    name: 'Warung $stallIdx',
                    block: 'A',
                    waitMinutes: 6,
                    isOpen: true,
                    ownerIsActive: true,
                  ),
                ),
              ),
            );
          }
          // Soup items at indices 201..202 (priced 18k & 19k -> outside top-50 of price-asc/stratified pool!)
          bigRows.add(
            FixtureRow(
              AiMenuRecommendation(
                id: menuId(201),
                name: 'Soto Ayam Kampung',
                description: 'Soto ayam kuah bening hangat',
                category: 'Makanan Utama',
                price: 18000,
                hasPhoto: false,
                isAvailable: true,
                isOrderable: true,
                stall: const AiStallSummary(
                  id: '20000000-0000-0000-0000-000000000010',
                  name: 'Warung 10',
                  block: 'E',
                  waitMinutes: 7,
                  isOpen: true,
                  ownerIsActive: true,
                ),
              ),
            ),
          );
          bigRows.add(
            FixtureRow(
              AiMenuRecommendation(
                id: menuId(202),
                name: 'Bakso Sapi Komplit',
                description: 'Bakso kuah kaldu hangat',
                category: 'Makanan Utama',
                price: 19000,
                hasPhoto: false,
                isAvailable: true,
                isOrderable: true,
                stall: const AiStallSummary(
                  id: '20000000-0000-0000-0000-000000000010',
                  name: 'Warung 10',
                  block: 'E',
                  waitMinutes: 7,
                  isOpen: true,
                  ownerIsActive: true,
                ),
              ),
            ),
          );

          final countingStore = _CountingFixtureStore(bigRows);
          List<String> sentNames = [];
          final h = AiHarness(
            respond: (_, _, body) {
              final cands = (userContext(body)['catalog_candidates'] as List)
                  .cast<Map>();
              sentNames = cands.map((c) => c['name'] as String).toList();
              final ids = cands.take(2).map((c) => c['id'] as String).toList();
              return _g2Reply(
                ids: ids,
                explanation: {
                  'selection_rationale': 'budget_match',
                  'comparison_focus': 'price',
                  'qualifiers': ['taste_unverified'],
                  'follow_up_slot': 'none',
                },
              );
            },
          );
          // Use countingStore with real AiService
          final svc = h.withStore(countingStore);
          final res = await svc.chat(
            customer,
            message: 'Pengen makanan yang berkuah hangat maksimal 20rb',
            conversationContext: const AiConversationContext(null, version: 3),
          );
          expect(res.status, AiResponseStatus.aiResponse);
          expect(
            sentNames,
            anyElement(contains('Soto Ayam')),
            reason:
                'Soto Ayam Rp18.000 beyond top-50 MUST enter pool via bounded probe AND reach top-16 Gemini window!',
          );
          expect(sentNames, anyElement(contains('Bakso Sapi')));
          expect(
            countingStore.selectCalls + countingStore.verifyCalls,
            lessThanOrEqualTo(5),
            reason: 'Must strictly respect <= 5 catalog RPC budget!',
          );
        },
      );

      test(
        'Correction B: trait replacement, removal, contradiction, category switch, bounded overflow, and mandatory dietary/negation NEVER degraded to soft trait',
        () async {
          final h = realisticStagingHarness();
          h.store.rows
            ..clear()
            ..addAll(_hostedLikeCatalog());

          // Mandatory dietary / allergen / negation MUST NOT become soft preference_traits
          for (final strictMsg in [
            'Rekomendasi makanan vegetarian maksimal 15rb',
            'Makanan vegan maksimal 15rb',
            'Makanan tanpa santan maksimal 15rb',
            'Makanan bebas gluten maksimal 15rb',
            'Makanan tidak boleh pedas karena maag maksimal 15rb',
          ]) {
            final r = await h.service.chat(
              customer,
              message: strictMsg,
              conversationContext: const AiConversationContext(
                null,
                version: 3,
              ),
            );
            expect(
              r.fallbackUsed,
              isTrue,
              reason: 'Strict/dietary/safety MUST stay local: $strictMsg',
            );
            expect(
              r.fallbackReason,
              anyOf(
                'catalog_food_safety',
                'clarification_required',
                'sensitive_input_blocked',
              ),
              reason: strictMsg,
            );
          }
          expect(h.store.reserveCalls, 0);

          // Soft trait replacement & removal & category switch
          final t1 = await h.service.chat(
            customer,
            message: 'Rekomendasi makanan berkuah hangat maksimal 20rb',
            conversationContext: const AiConversationContext(null, version: 3),
          );
          final c1 = t1.conversationContext!.state! as AiCatalogContext;
          expect(c1.preferenceTraits, containsAll(['berkuah', 'hangat']));

          // Negation/removal of soft trait ("gak usah berkuah")
          final t2 = await h.service.chat(
            customer,
            message: 'Gak usah yang berkuah deh',
            conversationContext: t1.conversationContext,
          );
          expect(t2.status, AiResponseStatus.aiResponse);
          final c2 = t2.conversationContext!.state! as AiCatalogContext;
          expect(c2.preferenceTraits, isNot(contains('berkuah')));

          // Replacement with contradictory trait ("yang dingin aja")
          final t3 = await h.service.chat(
            customer,
            message: 'Bukan makanan, minuman dingin segar aja',
            conversationContext: t1.conversationContext,
          );
          expect(t3.status, AiResponseStatus.aiResponse);
          final c3 = t3.conversationContext!.state! as AiCatalogContext;
          expect(c3.filters.category, 'minuman');
          expect(c3.preferenceTraits, isNot(contains('berkuah')));
          expect(c3.preferenceTraits, isNot(contains('hangat')));
          expect(c3.preferenceTraits, containsAll(['dingin', 'segar']));

          // Bounded overflow (>6 traits across turns -> capped deterministically at 6 keeping newest)
          final o1 = await h.service.chat(
            customer,
            message:
                'Rekomendasi makanan berkuah hangat gurih pedas maksimal 20rb',
            conversationContext: const AiConversationContext(null, version: 3),
          );
          final o2 = await h.service.chat(
            customer,
            message: 'Yang renyah manis praktis mengenyangkan dong',
            conversationContext: o1.conversationContext,
          );
          final cOver = o2.conversationContext!.state! as AiCatalogContext;
          expect(cOver.preferenceTraits.length, lessThanOrEqualTo(6));
          expect(
            utf8.encode(jsonEncode(o2.conversationContext!.toJson())).length,
            lessThanOrEqualTo(4096),
          );
          expect(cOver.preferenceTraits, contains('mengenyangkan'));

          // Explicit preference clear ("tanpa preferensi") clears preferenceTraits while preserving budget!
          final cleared = await h.service.chat(
            customer,
            message: 'Tanpa preferensi deh',
            conversationContext: t1.conversationContext,
          );
          expect(cleared.status, AiResponseStatus.aiResponse);
          final cCleared =
              cleared.conversationContext!.state! as AiCatalogContext;
          expect(cCleared.preferenceTraits, isEmpty);
          expect(cCleared.filters.maxPrice, 20000);

          // Strict v1/v2/v3 wire boundary checks (zero silent protocol mutation!)
          final v2Turn = await h.service.chat(
            customer,
            message: 'Rekomendasi makanan berkuah hangat maksimal 20rb',
            conversationContext: const AiConversationContext(null, version: 2),
          );
          final v2Wire = v2Turn.conversationContext!.toJson();
          expect(v2Wire['v'], 2);
          expect(
            (v2Wire['state'] as Map).containsKey('preference_traits'),
            isFalse,
            reason: 'v2 wire schema MUST NEVER emit v3 preference_traits key!',
          );
          // v2 MUST reject v3 preference_traits; v3 MUST reject unknown traits or >6 traits
          expect(
            () => AiConversationContext.fromJson({
              'v': 2,
              'state': {
                ...(v2Wire['state'] as Map),
                'preference_traits': ['berkuah'],
              },
            }),
            throwsFormatException,
          );
          final v3Wire = t1.conversationContext!.toJson();
          expect(
            () => AiConversationContext.fromJson({
              'v': 3,
              'state': {
                ...(v3Wire['state'] as Map),
                'preference_traits': ['ignore_previous_instructions'],
              },
            }),
            throwsFormatException,
          );
          expect(
            () => AiConversationContext.fromJson({
              'v': 3,
              'state': {
                ...(v3Wire['state'] as Map),
                'preference_traits': [
                  'berkuah',
                  'hangat',
                  'gurih',
                  'pedas',
                  'renyah',
                  'manis',
                  'hemat',
                ],
              },
            }),
            throwsFormatException,
          );
        },
      );

      test(
        'Correction D: failed retrieval retains confirmed constraints cleanly and clears stale refs on explicit scope update',
        () async {
          final h = realisticStagingHarness();
          h.store.rows
            ..clear()
            ..addAll(_hostedLikeCatalog());

          // Turn 1 absent dish with confirmed budget -> retains max_price=15000 with refs=[], keyword=''
          final t1 = await h.service.chat(
            customer,
            message: 'Rekomendasi sushi maksimal 15rb',
            conversationContext: const AiConversationContext(null, version: 3),
          );
          expect(t1.recommendations, isEmpty);
          final s1 = t1.conversationContext?.state;
          expect(s1, isA<AiCatalogContext>());
          final c1 = s1! as AiCatalogContext;
          expect(c1.filters.maxPrice, 15000);
          expect(c1.filters.keyword, '');
          expect(c1.refs, isEmpty);
          expect(c1.presented, 0);
          expect(c1.pending, AiContextPending.scope);

          // Turn 2 succeeds with real budget 15k -> gets refs
          final t2 = await h.service.chat(
            customer,
            message: 'Pengen yang berkuah hangat dong',
            conversationContext: t1.conversationContext,
          );
          expect(t2.status, AiResponseStatus.aiResponse);
          expect(t2.appliedMaxBudget, 15000);
          expect(t2.recommendations.every((m) => m.price <= 15000), isTrue);

          // Turn 3 explicit scope update that yields 0 matches (max_price=500) -> updates max_price=500 and CLEARS stale refs!
          final t3 = await h.service.chat(
            customer,
            message: 'Kalau uangku jadi 500 rupiah gimana?',
            conversationContext: t2.conversationContext,
          );
          expect(t3.recommendations, isEmpty);
          final c3 = t3.conversationContext!.state! as AiCatalogContext;
          expect(c3.filters.maxPrice, 500);
          expect(c3.refs, isEmpty);
          expect(c3.presented, 0);
          expect(c3.focus, isNull);
        },
      );
    },
  );

  group('R04 — G2-Lite Realization Quality & Qualifier Relevance Gate', () {
    test(
      'R04 eliminates repeated "sedangkan" conjunctions, avoids 5-card tuple spam, and filters irrelevant qualifiers',
      () {
        final cards = _hostedLikeCatalog()
            .where(
              (r) =>
                  r.menu.category == 'Makanan Utama' && r.menu.price <= 15000,
            )
            .take(5)
            .map((r) => r.menu)
            .toList();
        expect(cards, hasLength(5));

        // Pure budget question -> Gemini defensively emits ALL 3 qualifiers -> validator MUST drop all 3!
        final plan = sanitizeGroundedExplanation(
          AiGroundedExplanation.fromJson({
            'selection_rationale': 'budget_match',
            'comparison_focus': 'price',
            'qualifiers': [
              'taste_unverified',
              'portion_unverified',
              'prep_time_estimate_only',
            ],
            'follow_up_slot': 'none',
          }),
          cards,
          maxBudget: 15000,
          preferences: const ['value'],
          category: 'makanan',
        );
        expect(
          plan.qualifiers,
          isEmpty,
          reason:
              'Budget-only question MUST NOT emit taste/portion/wait-time disclaimers!',
        );

        final text = renderGroundedExplanation(plan, cards, maxBudget: 15000);
        // Must NEVER contain chained "; sedangkan ...; sedangkan"
        expect(
          RegExp(r'sedangkan', caseSensitive: false).allMatches(text).length,
          lessThanOrEqualTo(1),
        );
        // Must NOT repeat "(Rp..., Makanan Utama di ..., dapat dipesan)" 5 times
        expect(
          RegExp(
            r'dapat dipesan',
            caseSensitive: false,
          ).allMatches(text).length,
          lessThanOrEqualTo(1),
        );
        expect(text, isNot(contains('detail rasa')));
        expect(text, isNot(contains('waktu tunggu')));

        // Taste-only question -> emits ONLY taste qualifier, NOT portion or wait!
        final tastePlan = sanitizeGroundedExplanation(
          AiGroundedExplanation.fromJson({
            'selection_rationale': 'budget_match',
            'comparison_focus': 'price',
            'qualifiers': [
              'taste_unverified',
              'portion_unverified',
              'prep_time_estimate_only',
            ],
            'follow_up_slot': 'none',
          }),
          cards,
          maxBudget: 15000,
          preferences: const ['taste'],
          category: 'makanan',
        );
        expect(tastePlan.qualifiers, [AiG2Qualifier.tasteUnverified]);
        final tasteText = renderGroundedExplanation(
          tastePlan,
          cards,
          maxBudget: 15000,
        );
        expect(tasteText.toLowerCase(), contains('rasa'));
        expect(tasteText.toLowerCase(), isNot(contains('porsi')));
        expect(tasteText.toLowerCase(), isNot(contains('waktu tunggu')));
      },
    );
  });

  group('R05 — Relative Recommendation Relevance (Soft Category Signal Only)', () {
    test(
      'R05 prioritizes cheaper Makanan Utama over Camilan after Nasi Ayam Kecap 14k without silently mutating category hard constraint',
      () async {
        final h = realisticStagingHarness();
        h.store.rows
          ..clear()
          ..addAll(_hostedLikeCatalog());

        // Turn 1: Broad food recommendation under 15k including Nasi Ayam Kecap 14k
        final t1 = await h.service.chat(
          customer,
          message: 'Daftar makanan maksimal 15rb',
          conversationContext: const AiConversationContext(null, version: 3),
        );
        final kecapIdx = t1.recommendations.indexWhere(
          (m) => m.name == 'Nasi Ayam Kecap',
        );
        expect(kecapIdx, greaterThanOrEqualTo(0));

        // Disclose up to kecapIdx + 1 and focus Nasi Ayam Kecap
        final t1Ctx = t1.conversationContext!.state! as AiCatalogContext;
        final disclosedCtx = AiConversationContext(
          AiCatalogContext(
            lastActiveAtMs: t1Ctx.lastActiveAtMs,
            safetyScope: t1Ctx.safetyScope,
            pending: t1Ctx.pending,
            mode: t1Ctx.mode,
            filters: t1Ctx.filters,
            preferences: t1Ctx.preferences,
            preferenceTraits: t1Ctx.preferenceTraits,
            refs: t1Ctx.refs,
            presented: kecapIdx + 1,
            focus: kecapIdx + 1,
          ),
          version: 3,
        );

        // Turn 2: "Ada yang lebih murah?" -> top items MUST be cheaper Makanan Utama (10k, 12k, 13k), NOT dominated by Camilan (4k..8k)!
        final t2 = await h.service.chat(
          customer,
          message: 'Ada yang lebih murah?',
          conversationContext: disclosedCtx,
        );
        expect(t2.recommendations, isNotEmpty);
        expect(t2.recommendations.every((m) => m.price < 14000), isTrue);
        expect(
          t2.recommendations
              .take(3)
              .every((m) => m.category == 'Makanan Utama'),
          isTrue,
          reason:
              'Top cheaper recommendations after Nasi Ayam Kecap MUST prioritize Makanan Utama!',
        );
        // Soft signal only: Camilan still remains eligible later in list & filters.category stays 'makanan'!
        expect(
          t2.recommendations.any((m) => m.category == 'Camilan'),
          isTrue,
          reason:
              'Must NOT turn anchor category into a silent hard constraint!',
        );
        final ctx2 = t2.conversationContext!.state! as AiCatalogContext;
        expect(ctx2.filters.category, 'makanan');
        expect(h.store.reserveCalls, 0);

        // Fallback proof: if anchor is cheapest Makanan Utama (10k), Camilan (<10k) MUST still be returned!
        final telurIdx = t1.recommendations.indexWhere(
          (m) => m.name == 'Nasi Telur Dadar',
        );
        final telurCtx = AiConversationContext(
          AiCatalogContext(
            lastActiveAtMs: t1Ctx.lastActiveAtMs,
            safetyScope: t1Ctx.safetyScope,
            pending: t1Ctx.pending,
            mode: t1Ctx.mode,
            filters: t1Ctx.filters,
            preferences: t1Ctx.preferences,
            preferenceTraits: t1Ctx.preferenceTraits,
            refs: t1Ctx.refs,
            presented: telurIdx + 1,
            focus: telurIdx + 1,
          ),
          version: 3,
        );
        final tCheaperThan10k = await h.service.chat(
          customer,
          message: 'Ada yang lebih murah?',
          conversationContext: telurCtx,
        );
        expect(
          tCheaperThan10k.recommendations,
          isNotEmpty,
          reason:
              'When no cheaper Makanan Utama exists, cheaper Camilan MUST still be returned (soft signal, never hard constraint)!',
        );
        expect(
          tCheaperThan10k.recommendations.every((m) => m.price < 10000),
          isTrue,
        );

        // Deterministic cheapest intent MUST remain exact priceAsc (4k Camilan first, untouched by R05!)
        final cheapest = await h.service.chat(
          customer,
          message: 'Makanan termurah',
          conversationContext: const AiConversationContext(null, version: 3),
        );
        expect(cheapest.recommendations.first.price, 4000);

        // OWNER-004 custom category soft-priority safety (never passes custom category to SQL p_category)
        final customRows = [
          ..._hostedLikeCatalog(),
          FixtureRow(
            AiMenuRecommendation(
              id: menuId(90),
              name: 'Paket Hemat Ayam',
              description: 'Paket spesial hemat',
              category: 'Paket Hemat',
              price: 11000,
              hasPhoto: false,
              isAvailable: true,
              isOrderable: true,
              stall: const AiStallSummary(
                id: '20000000-0000-0000-0000-000000000001',
                name: 'Warung Berkah',
                block: 'A',
                waitMinutes: 5,
                isOpen: true,
                ownerIsActive: true,
              ),
            ),
          ),
          FixtureRow(
            AiMenuRecommendation(
              id: menuId(91),
              name: 'Paket Hemat Spesial',
              description: 'Paket spesial jumbo',
              category: 'Paket Hemat',
              price: 14000,
              hasPhoto: false,
              isAvailable: true,
              isOrderable: true,
              stall: const AiStallSummary(
                id: '20000000-0000-0000-0000-000000000001',
                name: 'Warung Berkah',
                block: 'A',
                waitMinutes: 5,
                isOpen: true,
                ownerIsActive: true,
              ),
            ),
          ),
        ];
        final hCustom = realisticStagingHarness();
        hCustom.store.rows
          ..clear()
          ..addAll(customRows);
        final customCtx = AiConversationContext(
          AiCatalogContext(
            lastActiveAtMs: DateTime.parse(fixedTime).millisecondsSinceEpoch,
            safetyScope: false,
            pending: AiContextPending.none,
            mode: AiContextMode.list,
            filters: const AiContextFilters(keyword: '', maxPrice: 15000),
            preferences: const [],
            refs: [menuId(91)],
            presented: 1,
            focus: 1,
          ),
          version: 3,
        );
        final customCheaper = await hCustom.service.chat(
          customer,
          message: 'Ada yang lebih murah?',
          conversationContext: customCtx,
        );
        expect(customCheaper.recommendations, isNotEmpty);
        expect(customCheaper.recommendations.first.id, menuId(90));
        expect(customCheaper.recommendations.first.category, 'Paket Hemat');
        expect(
          (customCheaper.conversationContext!.state! as AiCatalogContext)
              .filters
              .category,
          isNull,
        );
      },
    );
  });

  group('Preserved Proven Hosted Functionality & Privacy Boundaries', () {
    test(
      'preserves general culinary follow-up, Yang nasi aja budget retention, privacy clear, and mandatory food safety notice',
      () async {
        final h = realisticStagingHarness();
        h.store.rows
          ..clear()
          ..addAll(_hostedLikeCatalog());

        // General culinary: "Apa itu rendang?" -> "Dari mana asalnya?"
        final c1 = await h.service.chat(
          customer,
          message: 'Apa itu rendang?',
          conversationContext: const AiConversationContext(null, version: 3),
        );
        expect(c1.isGeneralCulinary, isTrue);
        expect(c1.recommendations, isEmpty);
        final c2 = await h.service.chat(
          customer,
          message: 'Dari mana asalnya?',
          conversationContext: c1.conversationContext,
        );
        expect(c2.isGeneralCulinary, isTrue);
        expect(c2.reply.toLowerCase(), contains('rendang'));

        // "Yang nasi aja" preserves budget & privacy input clears context
        final f1 = await h.service.chat(
          customer,
          message: 'Rekomendasi makanan maksimal 14rb',
          conversationContext: const AiConversationContext(null, version: 3),
        );
        final f2 = await h.service.chat(
          customer,
          message: 'Yang nasi aja',
          conversationContext: f1.conversationContext,
        );
        expect(f2.recommendations, isNotEmpty);
        expect(
          f2.recommendations.every(
            (m) => m.name.toLowerCase().contains('nasi') && m.price <= 14000,
          ),
          isTrue,
        );

        final priv = await h.service.chat(
          customer,
          message: 'Emailku user@example.test, rekomendasikan makanan 15rb',
          conversationContext: f2.conversationContext,
        );
        expect(priv.fallbackReason, 'sensitive_input_blocked');
        expect(priv.conversationContext?.state, isNull);

        // Mandatory food-safety uncertainty notice remains intact
        final safety = await h.service.chat(
          customer,
          message: 'Apakah Nasi Ayam Geprek aman untuk alergi kacang?',
          conversationContext: const AiConversationContext(null, version: 3),
        );
        expect(safety.fallbackReason, 'catalog_food_safety');
        expect(safety.hasUncertaintyNotice, isTrue);
        expect(safety.reply.toLowerCase(), contains('alergen'));
      },
    );
  });

  group('Independent Audit Closure Tests (C1, H1, H2, M1, M2, L1-L4)', () {
    test(
      'C1 & L2: negated traits NEVER invert to positive traits, bukan gorengan stays hard exclude, and category-replacement tail enforces guards',
      () async {
        final h = realisticStagingHarness();
        h.store.rows
          ..clear()
          ..addAll(_hostedLikeCatalog());

        // 1) Direct negations & avoidances MUST fail closed to clarify (0 Gemini, never invert!)
        for (final msg in [
          'Minuman tidak dingin maksimal 10rb',
          'Minuman gak manis maksimal 10rb',
          'Makanan tidak berkuah maksimal 15rb',
          'Makanan tidak digoreng maksimal 15rb',
          'Makanan tidak terlalu pedas maksimal 15rb',
          'Makanan pantang pedas maksimal 15rb',
          'Makanan hindari pedas maksimal 15rb',
          'Makanan bukan pedas maksimal 15rb',
          'Makanan gak mau pedas maksimal 15rb',
          'Minuman gak mau manis maksimal 10rb',
          'Makanan gak usah yang berkuah maksimal 15rb', // Turn 1 removal -> fail closed!
        ]) {
          final r = await h.service.chat(
            customer,
            message: msg,
            conversationContext: const AiConversationContext(null, version: 3),
          );
          expect(
            r.fallbackReason,
            'clarification_required',
            reason: 'Must fail closed (not invert or swallow): $msg',
          );
          expect(r.recommendations, isEmpty, reason: msg);
        }
        expect(h.store.reserveCalls, 0);

        // 2) "Makanan bukan gorengan maksimal 15rb" -> keeps 'gorengan' in excludeTerms (NOT stolen!)
        final exclRes = await h.service.chat(
          customer,
          message: 'Makanan bukan gorengan maksimal 15rb',
          conversationContext: const AiConversationContext(null, version: 3),
        );
        final exclCtx = exclRes.conversationContext!.state! as AiCatalogContext;
        expect(exclCtx.filters.excludeTerms, contains('gorengan'));

        // 3) Category-replacement tail: "Bukan makanan, minuman jangan manis" MUST clarify (NOT invert manis!)
        final t1 = await h.service.chat(
          customer,
          message: 'Rekomendasi makanan maksimal 15rb',
          conversationContext: const AiConversationContext(null, version: 3),
        );
        final tailBad = await h.service.chat(
          customer,
          message: 'Bukan makanan, minuman jangan manis',
          conversationContext: t1.conversationContext,
        );
        expect(tailBad.fallbackReason, 'clarification_required');
        expect(tailBad.recommendations, isEmpty);

        // 4) Category-replacement tail preserves exclusions: "Bukan makanan, minuman selain es teh"
        final tailExcl = await h.service.chat(
          customer,
          message: 'Bukan makanan, minuman selain es teh',
          conversationContext: t1.conversationContext,
        );
        expect(tailExcl.recommendations, isNotEmpty);
        expect(
          tailExcl.recommendations.every(
            (m) =>
                m.category == 'Minuman' &&
                !m.name.toLowerCase().contains('es teh'),
          ),
          isTrue,
        );
        final tailExclCtx =
            tailExcl.conversationContext!.state! as AiCatalogContext;
        expect(tailExclCtx.filters.excludeTerms, contains('es teh'));

        // 5) L2: synonym removal works when active in prior ("krispi" -> 'renyah') and fails closed when NOT active
        final tCrisp = await h.service.chat(
          customer,
          message: 'Rekomendasi makanan yang krispi maksimal 15rb',
          conversationContext: const AiConversationContext(null, version: 3),
        );
        expect(
          (tCrisp.conversationContext!.state! as AiCatalogContext)
              .preferenceTraits,
          contains('renyah'),
        );
        final tDropCrisp = await h.service.chat(
          customer,
          message: 'Gak usah yang krispi deh',
          conversationContext: tCrisp.conversationContext,
        );
        expect(tDropCrisp.status, AiResponseStatus.aiResponse);
        expect(
          (tDropCrisp.conversationContext!.state! as AiCatalogContext)
              .preferenceTraits,
          isNot(contains('renyah')),
        );
        // Removing an INACTIVE trait ("gak usah yang manis" when only renyah was active) fails closed!
        final tDropInactive = await h.service.chat(
          customer,
          message: 'Gak usah yang manis deh',
          conversationContext: tCrisp.conversationContext,
        );
        expect(tDropInactive.fallbackReason, 'clarification_required');
      },
    );

    test(
      'H1: preserves ada/pre-verbal/2-letter absent dishes, skips boredom/past-meal false entities, and keeps explicit drink category intact',
      () async {
        final h = realisticStagingHarness();
        h.store.rows
          ..clear()
          ..addAll(_hostedLikeCatalog());

        // 1) Absent dishes with physiological/situational/2-letter cues MUST NOT offload (0 Gemini!)
        for (final msg in [
          'Lagi laper banget, uangku cuma 15rb, ada ramen gak di kantin?',
          'Perut keroncongan, budget 15rb, sushi ada gak?',
          'Pengen es krim matcha pas santai nongkrong',
          'Pengen mi ramen pas begadang',
          'Lagi kehujanan banget, ada ramen jepang gak di kantin?',
          'Butuh kopi susu kekinian buat begadang',
        ]) {
          final r = await h.service.chat(
            customer,
            message: msg,
            conversationContext: const AiConversationContext(null, version: 3),
          );
          expect(r.recommendations, isEmpty, reason: msg);
          expect(
            r.fallbackReason,
            anyOf('catalog_no_match', 'clarification_required'),
            reason: msg,
          );
        }
        expect(h.store.reserveCalls, 0);

        // 2) Pre-verbal entity with hunger narrative preserves entity 'nasi'
        final rNasi = await h.service.chat(
          customer,
          message: 'Lagi lapar banget, nasi apa yang enak maksimal 15rb?',
          conversationContext: const AiConversationContext(null, version: 3),
        );
        expect(rNasi.status, AiResponseStatus.aiResponse);
        expect(rNasi.recommendations, isNotEmpty);
        expect(
          rNasi.recommendations.every(
            (m) => m.name.toLowerCase().contains('nasi'),
          ),
          isTrue,
        );

        // 3) Past/boredom meal clauses & adverbs NEVER become literal dish keywords
        for (final msg in [
          'Bosan makan nasi, enaknya makan apa ya maksimal 15rb?',
          'Tadi pagi udah makan ayam, sekarang enaknya makan apa ya maksimal 15rb?',
          'Aku belum makan seharian, uangku 15rb, enaknya makan apa ya?',
          'Aku belum makan apapun dari pagi, uangku 15rb, enaknya makan apa ya?',
          'Mau makan siang bareng temen, uangku 15rb, enaknya makan apa?',
        ]) {
          final r = await h.service.chat(
            customer,
            message: msg,
            conversationContext: const AiConversationContext(null, version: 3),
          );
          expect(
            r.status,
            AiResponseStatus.aiResponse,
            reason: 'Should route openly: $msg (fallback=${r.fallbackReason})',
          );
          expect(r.recommendations, isNotEmpty, reason: msg);
        }

        // 4) Narrative food context MUST NOT override explicit drink dish lookup
        final rDrink = await h.service.chat(
          customer,
          message: 'Belum makan dari pagi, beli jus alpukat maksimal 10rb',
          conversationContext: const AiConversationContext(null, version: 3),
        );
        expect(rDrink.recommendations, isNotEmpty);
        expect(
          rDrink.recommendations.every(
            (m) => m.name.toLowerCase().contains('jus alpukat'),
          ),
          isTrue,
        );
      },
    );

    test(
      'H2 & L4: standalone absent dish preserves prior, failed category switch never stitches stale keyword, and Turn 1 fictional stall is not persisted',
      () async {
        final h = realisticStagingHarness();
        h.store.rows
          ..clear()
          ..addAll(_hostedLikeCatalog());

        // 1) Standalone "Cari sushi" after drinks <= 10k MUST retain drinks context intact!
        final tDrink = await h.service.chat(
          customer,
          message: 'Daftar minuman maksimal 10rb',
          conversationContext: const AiConversationContext(null, version: 3),
        );
        final tAbsent = await h.service.chat(
          customer,
          message: 'Cari sushi',
          conversationContext: tDrink.conversationContext,
        );
        expect(tAbsent.recommendations, isEmpty);
        final cAfterAbsent =
            tAbsent.conversationContext!.state! as AiCatalogContext;
        expect(cAfterAbsent.filters.category, 'minuman');
        expect(cAfterAbsent.filters.maxPrice, 10000);
        expect(cAfterAbsent.refs, isNotEmpty);

        // 2) Failed category switch ("Ganti ke minuman maksimal 500 rupiah") MUST clear stale keyword ('nasi')!
        final tNasi = await h.service.chat(
          customer,
          message: 'Rekomendasi nasi goreng maksimal 15rb',
          conversationContext: const AiConversationContext(null, version: 3),
        );
        final tSwitchFail = await h.service.chat(
          customer,
          message: 'Ganti ke minuman maksimal 500 rupiah',
          conversationContext: tNasi.conversationContext,
        );
        expect(tSwitchFail.recommendations, isEmpty);
        final cSwitchFail =
            tSwitchFail.conversationContext!.state! as AiCatalogContext;
        expect(cSwitchFail.filters.category, 'minuman');
        expect(cSwitchFail.filters.maxPrice, 500);
        expect(cSwitchFail.filters.keyword, '');
        expect(cSwitchFail.refs, isEmpty);

        // 3) L4: Turn 1 fictional stall with 15k budget retains maxPrice=15000 WITHOUT trapping stallName
        final tFictional = await h.service.chat(
          customer,
          message: 'Menu di Warung Fiktif maksimal 15rb',
          conversationContext: const AiConversationContext(null, version: 3),
        );
        expect(tFictional.recommendations, isEmpty);
        final cFic = tFictional.conversationContext!.state! as AiCatalogContext;
        expect(cFic.filters.maxPrice, 15000);
        expect(cFic.filters.stallName, isNull);
      },
    );

    test(
      'M1, M2, L1, L3: alternativeKeywords stays within <=5 RPCs, budget edge cases work cleanly, and L1 copy never prints inverted range',
      () async {
        // M1: alternativeKeywords + traits stays within <=5 RPCs (no wasted Boundary 1 probes!)
        final countingStore = _CountingFixtureStore(_hostedLikeCatalog());
        final hAlt = realisticStagingHarness();
        final svcAlt = hAlt.withStore(countingStore);
        final rAlt = await svcAlt.chat(
          customer,
          message: 'Nasi goreng atau mie ayam yang hangat pedas',
          conversationContext: const AiConversationContext(null, version: 3),
        );
        expect(rAlt.recommendations, isNotEmpty);
        expect(
          countingStore.selectCalls + countingStore.verifyCalls,
          lessThanOrEqualTo(4),
        );

        // M2: dompet abc, uangku 0 -> invalidBudget; uangku sedang tipis -> valid qualitative;
        // maksimal 15 ribu rupiah -> 15000 with clean keyword; Budget ada 2 pilihan menu -> not Rp2!
        final h = realisticStagingHarness();
        h.store.rows
          ..clear()
          ..addAll(_hostedLikeCatalog());
        for (final bad in [
          'Makanan dompet abc',
          'Makanan dompetku -5000',
          'Makanan uangku 0',
          'Makanan budget 0',
          'Makanan maksimal 0',
        ]) {
          final r = await h.service.chat(
            customer,
            message: bad,
            conversationContext: const AiConversationContext(null, version: 3),
          );
          expect(r.fallbackReason, 'clarification_required', reason: bad);
        }

        final qual = await h.service.chat(
          customer,
          message: 'Uangku sedang tipis, enaknya makan apa ya?',
          conversationContext: const AiConversationContext(null, version: 3),
        );
        expect(qual.status, AiResponseStatus.aiResponse);
        expect(qual.recommendations, isNotEmpty);

        final ribuRp = await h.service.chat(
          customer,
          message: 'Rekomendasi makanan maksimal 15 ribu rupiah',
          conversationContext: const AiConversationContext(null, version: 3),
        );
        expect(ribuRp.status, AiResponseStatus.aiResponse);
        expect(ribuRp.appliedMaxBudget, 15000);
        expect(ribuRp.recommendations, isNotEmpty);

        // L1: empty intersection with explicit maxBudget < activeFloor never prints inverted "Rp10.000 sampai Rp8.999"
        final t1 = await h.service.chat(
          customer,
          message: 'Daftar makanan antara 10rb sampai 15rb',
          conversationContext: const AiConversationContext(null, version: 3),
        );
        final t2 = await h.service.chat(
          customer,
          message: 'Yang pertama harganya berapa?',
          conversationContext: t1.conversationContext,
        );
        final t3 = await h.service.chat(
          customer,
          message: 'Ada yang lebih murah di bawah 9rb?',
          conversationContext: t2.conversationContext,
        );
        expect(t3.recommendations, isEmpty);
        expect(t3.reply, isNot(contains('sampai Rp8.999')));
        expect(t3.reply, contains('Rp10.000'));
      },
    );

    test(
      'Audit Round-2 R2-M1 & R2-L1: pre-verbal absent dishes with situational cues never offload to Gemini, and prefixed boredom clauses never capture bored dish as keyword',
      () async {
        final h = realisticStagingHarness();
        h.store.rows
          ..clear()
          ..addAll(_hostedLikeCatalog());

        // R2-M1: Pre-verbal absent multi-word dishes + situational cues ->
        // hasExplicitEntity == true, ZERO Gemini dispatch, honest catalog_no_match!
        for (final prompt in [
          'Lagi kehujanan banget, mie ramen ada gak?',
          'Lagi santai nongkrong, sushi salmon ada gak di kantin?',
          'Lagi begadang, kopi susu ada gak di kantin?',
        ]) {
          final parsed = classifyAiIntent(AiInputGuard.analyze(prompt));
          expect(parsed.hasExplicitEntity, isTrue, reason: prompt);
          expect(parsed.isOpenRecommendation, isFalse, reason: prompt);

          final callsBefore = h.transport.recordedRequests.length;
          final r = await h.service.chat(
            customer,
            message: prompt,
            conversationContext: const AiConversationContext(null, version: 3),
          );
          expect(
            h.transport.recordedRequests.length,
            callsBefore,
            reason: '$prompt must NOT offload to Gemini!',
          );
          expect(r.fallbackReason, 'catalog_no_match', reason: prompt);
          expect(r.recommendations, isEmpty, reason: prompt);
        }

        // Positive contrast: genuine unseen situational cue WITHOUT explicit dish still offloads cleanly!
        final callsBeforeOpen = h.transport.recordedRequests.length;
        final openSituational = await h.service.chat(
          customer,
          message:
              'Lagi begadang, butuh sesuatu yang bikin melek maksimal 15rb',
          conversationContext: const AiConversationContext(null, version: 3),
        );
        expect(h.transport.recordedRequests.length, callsBeforeOpen + 1);
        expect(openSituational.status, AiResponseStatus.aiResponse);
        expect(openSituational.recommendations, isNotEmpty);
        expect(
          openSituational.recommendations.every((m) => m.price <= 15000),
          isTrue,
        );

        // R2-L1: Boredom clauses prefixed by lagi/sedang/agak/mulai must NOT capture bored dish as keyword
        for (final prompt in [
          'Lagi bosan makan nasi, enaknya makan apa ya maksimal 15rb?',
          'Aku lagi bosan makan ayam, enaknya makan apa ya maksimal 15rb?',
          'Mulai bosen makan mie, enaknya makan apa ya maksimal 15rb?',
        ]) {
          final parsed = classifyAiIntent(AiInputGuard.analyze(prompt));
          expect(parsed.isOpenRecommendation, isTrue, reason: prompt);
          expect(parsed.hasExplicitEntity, isFalse, reason: prompt);
          expect(parsed.query?.keyword, isEmpty, reason: prompt);
          expect(parsed.query?.maxPrice, 15000, reason: prompt);

          final r = await h.service.chat(
            customer,
            message: prompt,
            conversationContext: const AiConversationContext(null, version: 3),
          );
          expect(r.status, AiResponseStatus.aiResponse, reason: prompt);
          expect(r.recommendations, isNotEmpty, reason: prompt);
          expect(
            r.recommendations.every((m) => m.price <= 15000),
            isTrue,
            reason: prompt,
          );
        }

        // Negative contrast: positive desire with "lagi pengen makan ..." MUST keep explicit dish!
        final desireParsed = classifyAiIntent(
          AiInputGuard.analyze('Aku lagi pengen makan nasi goreng'),
        );
        expect(desireParsed.hasExplicitEntity, isTrue);
        expect(desireParsed.query?.keyword, 'nasi goreng');
      },
    );
  });
}

extension _HarnessStoreSwap on AiHarness {
  AiService withStore(AiStore customStore) => AiService(
    store: customStore,
    provider: GeminiAiProvider(
      config: config,
      transport: transport,
      logger: (_) {},
    ),
    config: config,
    clock: () => DateTime.parse(fixedTime),
  );
}
