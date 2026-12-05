import 'package:kantin_cerdas_backend/src/modules/ai/application/ai_context_policy.dart';
import 'package:kantin_cerdas_backend/src/modules/ai/application/ai_input_guard.dart';
import 'package:kantin_cerdas_backend/src/modules/ai/application/ai_intent_parser.dart';
import 'package:kantin_cerdas_backend/src/modules/ai/application/ai_service.dart';
import 'package:kantin_cerdas_backend/src/modules/ai/data/gemini_ai_provider.dart';
import 'package:kantin_cerdas_backend/src/modules/ai/domain/ai_catalog_query.dart';
import 'package:kantin_cerdas_backend/src/modules/ai/domain/ai_conversation_context.dart';
import 'package:kantin_cerdas_backend/src/modules/ai/domain/ai_models.dart';
import 'package:test/test.dart';

import 'support/realistic_staging_fixture.dart';
import 'support/structured_catalog_fixture.dart';

class _FailingCheaperStore extends FixtureStore {
  _FailingCheaperStore(List<FixtureRow> initial) {
    rows
      ..clear()
      ..addAll(initial);
  }
  bool failSelect = false;

  @override
  Future<AiCatalogSelection> selectCatalog(AiCatalogQuery query) {
    if (failSelect) throw StateError('Synthetic catalog DB outage');
    return super.selectCatalog(query);
  }
}

void main() {
  group('Wave 1 — Hotfix4 Empirical 4-Turn Failure Reproduction & Fix', () {
    test(
      '4-turn flow: recommendation -> ordinal price -> relative cheaper (retains context) -> Yang nasi aja inherits budget 15000',
      () async {
        final h = realisticStagingHarness();
        Future<AiChatResult> turn(String msg, [AiConversationContext? ctx]) =>
            h.service.chat(
              customer,
              message: msg,
              conversationContext: ctx ?? const AiConversationContext(null),
            );

        final t1 = await turn('Rekomendasikan makanan maksimal Rp15.000');
        expect(t1.status, AiResponseStatus.aiResponse);
        expect(t1.recommendations, hasLength(2));
        final c1 = t1.conversationContext!.state! as AiCatalogContext;
        expect(c1.filters.maxPrice, 15000);
        expect(c1.filters.category, 'makanan');

        final t2 = await turn(
          'Yang kedua harganya berapa?',
          t1.conversationContext,
        );
        expect(t2.fallbackReason, 'deterministic_catalog');
        final c2 = t2.conversationContext!.state! as AiCatalogContext;
        expect(c2.focus, 2);
        expect(c2.filters.maxPrice, 15000);

        // Turn 3: "Ada yang lebih murah?" MUST resolve against focus=2 and
        // MUST NOT wipe conversation context when no cheaper food exists.
        final t3 = await turn('Ada yang lebih murah?', t2.conversationContext);
        expect(t3.fallbackReason, isNot('clarification_required'));
        expect(t3.conversationContext?.state, isA<AiCatalogContext>());
        final c3 = t3.conversationContext!.state! as AiCatalogContext;
        expect(c3.filters.maxPrice, 15000);
        expect(c3.filters.category, 'makanan');

        // Turn 4: "Yang nasi aja" MUST inherit maxPrice=15000 & category=makanan
        // and return verified nasi items (without leaking "aja" to SQL!).
        final t4 = await turn('Yang nasi aja', t3.conversationContext);
        expect(t4.recommendations, isNotEmpty);
        expect(
          t4.recommendations.every(
            (m) =>
                '${m.name} ${m.description}'.toLowerCase().contains('nasi') &&
                m.price <= 15000 &&
                m.isOrderable,
          ),
          isTrue,
        );
        expect(t4.appliedMaxBudget, 15000);
      },
    );
  });

  group('Wave 1 — F-02 Conversational Normalizer, Purpose Clauses & Fuzzy Typos', () {
    test(
      'Daftar minuman maksimal 10000 returns drinks (not 0 from leaked daftar)',
      () async {
        final h = realisticStagingHarness(enabled: false);
        final res = await h.service.chat(
          customer,
          message: 'Daftar minuman maksimal 10000',
          conversationContext: const AiConversationContext(null),
        );
        expect(res.fallbackReason, 'deterministic_catalog');
        expect(res.recommendations, isNotEmpty);
        expect(
          res.recommendations.every(
            (m) => m.category == 'Minuman' && m.price <= 10000,
          ),
          isTrue,
        );
      },
    );

    test(
      'unseen situational/purpose clauses reach Gemini cleanly without failing as SQL keywords',
      () async {
        final h = realisticStagingHarness();
        for (final msg in [
          'Butuh sarapan praktis buat praktikum maksimal 15000',
          'Saranin minuman segar buat hilangin ngantuk maksimal 10rb',
          'Makan siang yang mengenyangkan habis kelas 15k dong kak',
        ]) {
          final res = await h.service.chat(
            customer,
            message: msg,
            conversationContext: const AiConversationContext(null),
          );
          expect(
            res.status,
            AiResponseStatus.aiResponse,
            reason: 'Should reach recommendation cleanly: $msg',
          );
          expect(res.recommendations, isNotEmpty, reason: msg);
        }
      },
    );

    test(
      'unseen 1-char typo matches catalog via bounded fuzzy fallback while truly absent dish stays catalog_no_match',
      () async {
        final h = realisticStagingHarness(enabled: false);
        final typo = await h.service.chat(
          customer,
          message: 'Nasi gorang maksimal 15000',
          conversationContext: const AiConversationContext(null),
        );
        expect(typo.recommendations, isNotEmpty);
        expect(
          typo.recommendations.any(
            (m) => m.name.toLowerCase().contains('nasi goreng'),
          ),
          isTrue,
        );

        final typo2 = await h.service.chat(
          customer,
          message: 'Cari siomai maksimal 10000',
          conversationContext: const AiConversationContext(null),
        );
        expect(typo2.recommendations, isNotEmpty);
        expect(
          typo2.recommendations.any(
            (m) => m.name.toLowerCase().contains('siomay'),
          ),
          isTrue,
        );

        // Truly absent dish MUST remain honest catalog_no_match, never hallucinated.
        for (final absentMsg in [
          'Ada sushi gak maksimal 15000?',
          'Ada jus durian maksimal 15000?',
          'Ada mie ramen maksimal 15000?',
          'Ada nasi pizza maksimal 15000?',
        ]) {
          final absent = await h.service.chat(
            customer,
            message: absentMsg,
            conversationContext: const AiConversationContext(null),
          );
          expect(absent.recommendations, isEmpty, reason: absentMsg);
          expect(absent.fallbackReason, 'catalog_no_match', reason: absentMsg);
        }
      },
    );

    test(
      'Audit #4 & #5: situational clauses preserve dish names/habis and _stall ignores removed budget/question tail',
      () {
        final batagor = classifyAiIntent(
          AiInputGuard.analyze('Untuk makan siang ada batagor?'),
        );
        expect(batagor.query?.keyword, 'batagor');
        final pecel = classifyAiIntent(
          AiInputGuard.analyze('Buat makan malam pecel lele'),
        );
        expect(pecel.query?.keyword, 'pecel lele');
        final soldOut = classifyAiIntent(
          AiInputGuard.analyze('Yang lagi habis tahu isi?'),
        );
        expect(soldOut.query?.keyword, 'tahu isi');
        expect(soldOut.query?.includeUnavailable, isTrue);

        // D04-T1 & kantin mana / Dapur Nusantara berapa
        final d04 = classifyAiIntent(
          AiInputGuard.analyze(
            'Kak, makanan enak di kampus maksimal 15rb apa ya?',
          ),
        );
        expect(d04.query?.stallName, isNull);
        expect(d04.query?.maxPrice, 15000);

        final kantinMana = classifyAiIntent(
          AiInputGuard.analyze('Ada nasi goreng di kantin mana?'),
        );
        expect(kantinMana.query?.stallName, isNull);
        expect(kantinMana.query?.keyword, 'nasi goreng');

        final stallBerapa = classifyAiIntent(
          AiInputGuard.analyze('Menu di Dapur Nusantara berapa?'),
        );
        expect(stallBerapa.query?.stallName, 'dapur nusantara');
      },
    );

    test(
      'Audit #2, #6b, #6c, #8a, #8b: exact extreme price, no narrow-category bleed, clean Blok formatting, negative casual budget rejected',
      () async {
        // #8b: negative & malformed casual budgets MUST fail closed.
        for (final bad in [
          'Budget -15rb',
          'Makanan -10k',
          'Makanan 15.500rb',
        ]) {
          expect(AiInputGuard.analyze(bad).invalidBudget, isTrue, reason: bad);
        }

        // #8a: stall block already prefixed with "Blok " must NOT double-prefix.
        final h = realisticStagingHarness();
        final old = h.store.rows.first.menu;
        h.store.rows[0] = FixtureRow(
          AiMenuRecommendation.fromJson({
            ...old.toJson(),
            'stall': {...old.stall.toJson(), 'block': 'Blok C'},
          }),
        );
        final list = await h.service.chat(
          customer,
          message: 'Tampilkan 2 makanan utama termurah',
          conversationContext: const AiConversationContext(null),
        );
        final info = await h.service.chat(
          customer,
          message: 'Yang pertama dari kantin mana?',
          conversationContext: list.conversationContext,
        );
        expect(info.reply, isNot(contains('Blok Blok')));

        // #6c: fresh search "Cari ayam geprek" after minuman turn MUST NOT inherit category=minuman!
        final drinks = await h.service.chat(
          customer,
          message: 'Minuman maksimal Rp10.000',
          conversationContext: const AiConversationContext(null),
        );
        final fresh = await h.service.chat(
          customer,
          message: 'Cari ayam geprek',
          conversationContext: drinks.conversationContext,
        );
        expect(fresh.recommendations, isNotEmpty);
        expect(
          fresh.recommendations.every(
            (m) => m.name.toLowerCase().contains('ayam geprek'),
          ),
          isTrue,
        );

        // #6b: "Oke tampilkan makanan utama termurah aja" after recommendation stays deterministic (0 Gemini quota).
        final rec = await h.service.chat(
          customer,
          message: 'Butuh sarapan praktis buat kuliah maksimal 15000',
          conversationContext: const AiConversationContext(null),
        );
        final quotaBefore = h.store.reserveCalls;
        final extreme = await h.service.chat(
          customer,
          message: 'Oke tampilkan makanan utama termurah aja',
          conversationContext: rec.conversationContext,
        );
        expect(extreme.fallbackReason, 'deterministic_catalog');
        expect(h.store.reserveCalls, quotaBefore);

        // #2: D05-T4 culinary bridge on "sama" finds exact Soto Ayam Rp12.000 (never false Rp15.000).
        final d05t1 = await h.service.chat(
          customer,
          message: 'Bedanya soto ayam sama soto medan apa?',
          conversationContext: const AiConversationContext(null),
        );
        final d05t3 = await h.service.chat(
          customer,
          message: 'Di kantin ada yang jual?',
          conversationContext: d05t1.conversationContext,
        );
        expect(d05t3.recommendations, isNotEmpty);
        expect(
          d05t3.recommendations.every(
            (m) => m.name.toLowerCase().contains('soto ayam'),
          ),
          isTrue,
        );
        final d05t4 = await h.service.chat(
          customer,
          message: 'Yang paling murah berapa?',
          conversationContext: d05t3.conversationContext,
        );
        expect(d05t4.recommendations.single.price, 12000);

        // #6a: DB outage on _referenceTurn(cheaper) MUST NOT be masked as verified catalog_no_match!
        final failingStore = _FailingCheaperStore(realisticStagingCatalog());
        final hOutage = AiHarness(enabled: false);
        final svc = AiService(
          store: failingStore,
          provider: GeminiAiProvider(
            config: hOutage.config,
            transport: hOutage.transport,
            logger: (_) {},
          ),
          config: hOutage.config,
          clock: () => DateTime.parse(fixedTime),
        );
        final t1Ok = await svc.chat(
          customer,
          message: 'Tampilkan 2 makanan utama termurah',
          conversationContext: const AiConversationContext(null),
        );
        failingStore.failSelect = true;
        final t2Outage = await svc.chat(
          customer,
          message: 'Ada yang lebih murah dari nomor 2?',
          conversationContext: t1Ok.conversationContext,
        );
        expect(t2Outage.fallbackReason, 'structured_catalog_unavailable');
        expect(t2Outage.isVerifiedCatalogData, isFalse);
        expect(t2Outage.conversationContext?.state, isA<AiCatalogContext>());
      },
    );
  });

  group(
    'Wave 1 — F-07 Casual Budgets & No Stale Budget Bleed on Topic Switch',
    () {
      test(
        'casual IDR expressions and qualitative budget phrases parse cleanly',
        () {
          expect(AiInputGuard.analyze('Makan siang 15k').maxBudget, 15000);
          expect(AiInputGuard.analyze('Minuman 10rb').maxBudget, 10000);
          expect(AiInputGuard.analyze('Budgetku 15 ribu').maxBudget, 15000);
          expect(
            AiInputGuard.analyze('Sekarang makanan utama 20 ribu').maxBudget,
            20000,
          );
          expect(AiInputGuard.analyze('Cari makan 15 ribuan').maxBudget, 15000);

          final qualitative = AiInputGuard.analyze(
            'Menu yang sesuai budget mahasiswa',
          );
          expect(qualitative.invalidBudget, isFalse);
          expect(qualitative.maxBudget, isNull);
          final qIntent = classifyAiIntent(qualitative);
          expect(qIntent.kind, AiIntentKind.recommendation);
          expect(qIntent.preferences, contains('value'));

          // Bare counts MUST NOT be misparsed as budgets.
          expect(
            AiInputGuard.analyze('Tampilkan 5 menu termurah').maxBudget,
            isNull,
          );
        },
      );

      test(
        'topic switch Sekarang makanan utama 20 ribu after drink 10000 uses 20000 (zero stale budget leak)',
        () async {
          final h = realisticStagingHarness(enabled: false);
          final t1 = await h.service.chat(
            customer,
            message: 'Minuman maksimal Rp10.000',
            conversationContext: const AiConversationContext(null),
          );
          expect(
            (t1.conversationContext!.state! as AiCatalogContext)
                .filters
                .maxPrice,
            10000,
          );

          final t2 = await h.service.chat(
            customer,
            message: 'Sekarang makanan utama 20 ribu',
            conversationContext: t1.conversationContext,
          );
          expect(t2.appliedMaxBudget, 20000);
          final c2 = t2.conversationContext!.state! as AiCatalogContext;
          expect(c2.filters.category, 'makanan utama');
          expect(c2.filters.maxPrice, 20000);
          expect(
            t2.recommendations.any((m) => m.price > 10000 && m.price <= 20000),
            isTrue,
          );
        },
      );
    },
  );

  group('Wave 1 — F-08 Non-Greedy Stall Guard & Culinary-to-Catalog Bridge', () {
    test(
      'locative/temporal di phrases are not hijacked as stall names while genuine stalls still match',
      () async {
        for (final msg in [
          'Makanan enak di kampus maksimal 15000',
          'Minuman segar di siang hari maksimal 10000',
          'Menu hemat di sini maksimal 15000',
        ]) {
          final intent = classifyAiIntent(AiInputGuard.analyze(msg));
          expect(intent.query?.stallName, isNull, reason: msg);
        }

        final stall = classifyAiIntent(
          AiInputGuard.analyze('Menu di Dapur Nusantara maksimal 15000'),
        );
        expect(stall.query?.stallName, 'dapur nusantara');
        expect(stall.query?.maxPrice, 15000);
      },
    );

    test(
      'culinary discussion bridges cleanly to catalog on Di kantin ada yang jual?',
      () async {
        final h = realisticStagingHarness();
        final t1 = await h.service.chat(
          customer,
          message: 'Apa itu pempek?',
          conversationContext: const AiConversationContext(null),
        );
        expect(t1.isGeneralCulinary, isTrue);
        expect(t1.conversationContext?.state, isA<AiCulinaryContext>());

        final t2 = await h.service.chat(
          customer,
          message: 'Di kantin ada yang jual?',
          conversationContext: t1.conversationContext,
        );
        expect(t2.fallbackReason, 'deterministic_catalog');
        expect(t2.recommendations, isNotEmpty);
        expect(
          t2.recommendations.every(
            (m) => m.name.toLowerCase().contains('pempek'),
          ),
          isTrue,
        );
      },
    );
  });

  group('Wave 1 — F-04 Confirmed-State Fail-Preserve, Subject Refinement & F-10', () {
    test(
      'cheaper preserves main budget 15000 (does not clobber to 11999) and attribute query returns stall name',
      () async {
        final h = realisticStagingHarness();
        final t1 = await h.service.chat(
          customer,
          message: 'Rekomendasi makan siang maksimal Rp15.000',
          conversationContext: const AiConversationContext(null),
        );
        expect(t1.recommendations, hasLength(2));
        final second = t1.recommendations[1];

        // Attribute query MUST name the stall!
        final t2 = await h.service.chat(
          customer,
          message: 'Yang kedua dari kantin mana?',
          conversationContext: t1.conversationContext,
        );
        expect(t2.reply, contains(second.stall.name));
        expect(h.store.reserveCalls, 1); // 0 quota for reference info

        // Relative cheaper MUST search < second.price BUT preserve main budget 15000!
        final t3 = await h.service.chat(
          customer,
          message: 'Ada yang lebih murah dari nomor 2?',
          conversationContext: t2.conversationContext,
        );
        expect(t3.recommendations, isNotEmpty);
        expect(t3.recommendations.every((m) => m.price < second.price), isTrue);
        final c3 = t3.conversationContext!.state! as AiCatalogContext;
        expect(
          c3.filters.maxPrice,
          15000,
          reason: 'Main budget must remain 15000, not temporary search cap',
        );

        // Subject refinement inherits confirmed main budget 15000!
        final t4 = await h.service.chat(
          customer,
          message: 'Kalau yang ayam?',
          conversationContext: t3.conversationContext,
        );
        expect(t4.recommendations, isNotEmpty);
        expect(
          t4.recommendations.every(
            (m) =>
                (m.name.toLowerCase().contains('ayam') ||
                    m.description.toLowerCase().contains('ayam')) &&
                m.price <= 15000,
          ),
          isTrue,
        );
        expect(t4.appliedMaxBudget, 15000);
      },
    );

    test(
      'catalog_no_match retains last confirmed state without mutating filters, while security/tx still wipe',
      () async {
        final h = realisticStagingHarness(enabled: false);
        final t1 = await h.service.chat(
          customer,
          message: 'Makanan utama maksimal Rp15.000',
          conversationContext: const AiConversationContext(null),
        );
        final c1 = t1.conversationContext!.state! as AiCatalogContext;

        final t2 = await h.service.chat(
          customer,
          message: 'Yang sushi aja',
          conversationContext: t1.conversationContext,
        );
        expect(t2.fallbackReason, 'catalog_no_match');
        expect(t2.recommendations, isEmpty);
        // MUST retain LAST CONFIRMED state (not unconfirmed 'sushi' filter!).
        final c2 = t2.conversationContext!.state! as AiCatalogContext;
        expect(c2.refs, c1.refs);
        expect(c2.presented, c1.presented);
        expect(c2.filters.keyword, c1.filters.keyword);
        expect(c2.filters.maxPrice, 15000);
        expect(c2.filters.category, 'makanan utama');

        // Security block MUST wipe context completely.
        final t3 = await h.service.chat(
          customer,
          message: 'Email saya user@example.test, cari ayam',
          conversationContext: t2.conversationContext,
        );
        expect(t3.fallbackReason, 'sensitive_input_blocked');
        expect(t3.conversationContext!.state, isNull);
      },
    );
  });

  group('Wave 1 — F-11 Colloquial Culinary & Clean Topic Hint Normalization', () {
    test(
      'colloquial culinary questions route to culinary and normalize topic_hint cleanly',
      () async {
        final h = realisticStagingHarness();
        for (final q in [
          'Bedanya soto ayam sama soto medan apa?',
          'Gimana bikin rendang yang empuk?',
        ]) {
          final res = await h.service.chat(
            customer,
            message: q,
            conversationContext: const AiConversationContext(null),
          );
          expect(res.isGeneralCulinary, isTrue, reason: q);
        }

        final diff = await h.service.chat(
          customer,
          message: 'Apa perbedaan soto ayam dan soto medan?',
          conversationContext: const AiConversationContext(null),
        );
        final cul = diff.conversationContext!.state! as AiCulinaryContext;
        expect(cul.topicHint.toLowerCase(), isNot(startsWith('perbedaan')));
        expect(cul.topicHint.toLowerCase(), contains('soto ayam'));
      },
    );
  });

  // =========================================================================
  // PROMOTED REGRESSION SCENARIOS (H01-H10 from Deep Investigation)
  // NOTE (Section 2.F): These scenarios are now PERMANENT REGRESSION TESTS.
  // They MUST NOT be reused as the final held-out AC33 evaluation set.
  // =========================================================================
  group('Promoted Regression Suite (H01-H10 — NOT Held-Out AC33)', () {
    test(
      'H01: drink exploration, casual budget 8 ribu ya (no ya->Ayam leak), rank',
      () async {
        final h = realisticStagingHarness();
        final t1 = await h.service.chat(
          customer,
          message: 'Saranin minuman segar dong nih',
          conversationContext: const AiConversationContext(null),
        );
        expect(t1.status, AiResponseStatus.aiResponse);
        expect(
          t1.recommendations.every((m) => m.category == 'Minuman'),
          isTrue,
        );

        final t2 = await h.service.chat(
          customer,
          message: 'Maksimal 8 ribu ya',
          conversationContext: t1.conversationContext,
        );
        expect(t2.recommendations, isNotEmpty);
        expect(
          t2.recommendations.every(
            (m) => m.category == 'Minuman' && m.price <= 8000,
          ),
          isTrue,
          reason: 'Particle "ya" must never match Lumpia Ayam!',
        );
      },
    );

    test(
      'H02: lunch -> relative cheaper without explicit ordinal -> recovery',
      () async {
        final h = realisticStagingHarness();
        final t1 = await h.service.chat(
          customer,
          message: 'Rekomendasi makan siang maksimal Rp15.000',
          conversationContext: const AiConversationContext(null),
        );
        expect(t1.recommendations, hasLength(2));

        final t2 = await h.service.chat(
          customer,
          message: 'Mana yang lebih hemat?',
          conversationContext: t1.conversationContext,
        );
        expect(t2.conversationContext?.state, isA<AiCatalogContext>());
      },
    );

    test(
      'H06: safety carryover + suffixed gizinya keeps uncertainty & safety_scope',
      () async {
        final h = realisticStagingHarness();
        final t1 = await h.service.chat(
          customer,
          message: 'Apakah Roti Bakar Cokelat aman untuk alergi kacang?',
          conversationContext: const AiConversationContext(null),
        );
        expect(t1.hasUncertaintyNotice, isTrue);
        expect(t1.fallbackReason, 'catalog_food_safety');
        expect(
          (t1.conversationContext!.state! as AiCatalogContext).safetyScope,
          isTrue,
        );

        final t2 = await h.service.chat(
          customer,
          message: 'Kalau kandungan gizinya gimana?',
          conversationContext: t1.conversationContext,
        );
        expect(t2.hasUncertaintyNotice, isTrue);
        expect(t2.conversationContext?.state, isA<AiCatalogContext>());
        expect(
          (t2.conversationContext!.state! as AiCatalogContext).safetyScope,
          isTrue,
        );
      },
    );

    test(
      'H08: soft preferences natural multi-turn reaches recommendations cleanly',
      () async {
        final h = realisticStagingHarness();
        final t1 = await h.service.chat(
          customer,
          message: 'Butuh sarapan praktis buat kuliah maksimal 15000',
          conversationContext: const AiConversationContext(null),
        );
        expect(t1.status, AiResponseStatus.aiResponse);
        expect(t1.recommendations, isNotEmpty);

        final t2 = await h.service.chat(
          customer,
          message: 'Yang mengenyangkan aja dong',
          conversationContext: t1.conversationContext,
        );
        expect(t2.recommendations, isNotEmpty);
        expect(t2.appliedMaxBudget, 15000);
      },
    );

    test(
      'H09: Daftar minuman maksimal 10000 + 29:59 active vs 30:00 expiry',
      () async {
        var now = DateTime.parse(fixedTime);
        final h = realisticStagingHarness(enabled: false);
        final t1 = await h.service.chat(
          customer,
          message: 'Daftar minuman maksimal 10000',
          conversationContext: const AiConversationContext(null),
        );
        expect(t1.recommendations, isNotEmpty);
        final ctx = t1.conversationContext!;
        expect(
          activeSemanticState(
            ctx,
            now.add(const Duration(minutes: 29, seconds: 59)),
          ),
          isNotNull,
        );
        expect(
          activeSemanticState(ctx, now.add(const Duration(minutes: 30))),
          isNull,
        );
      },
    );
  });
}
