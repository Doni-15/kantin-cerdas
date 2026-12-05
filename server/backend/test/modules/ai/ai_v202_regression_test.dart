import 'dart:async';
import 'dart:convert';

import 'package:kantin_cerdas_backend/src/modules/ai/application/ai_input_guard.dart';
import 'package:kantin_cerdas_backend/src/modules/ai/application/ai_intent_parser.dart';
import 'package:kantin_cerdas_backend/src/modules/ai/application/ai_response_builder.dart';
import 'package:kantin_cerdas_backend/src/modules/ai/application/ai_service.dart';
import 'package:kantin_cerdas_backend/src/modules/ai/data/ai_http_transport.dart';
import 'package:kantin_cerdas_backend/src/modules/ai/data/gemini_response_parser.dart';
import 'package:kantin_cerdas_backend/src/modules/ai/data/gemini_ai_provider.dart';
import 'package:kantin_cerdas_backend/src/modules/ai/domain/ai_catalog_query.dart';
import 'package:kantin_cerdas_backend/src/modules/ai/domain/ai_models.dart';
import 'package:kantin_cerdas_backend/src/modules/ai/domain/ai_provider.dart';
import 'package:test/test.dart';

import 'support/structured_catalog_fixture.dart';

AiIntent classify(String text) => classifyAiIntent(AiInputGuard.analyze(text));

// Simulate structured RPC clarification or unavailability independently of
// provider transport. Keep quota/store contracts from the existing fixture.
class _SafetySelectionStore extends FixtureStore {
  _SafetySelectionStore({required this.unavailable});
  final bool unavailable;

  @override
  Future<AiCatalogSelection> selectCatalog(AiCatalogQuery query) async {
    if (unavailable) {
      throw StateError('Synthetic catalog retrieval failure');
    }
    return const AiCatalogSelection(
      items: [],
      matchingCount: 0,
      clarification: 'Perjelas kategori menu.',
    );
  }
}

void expectSafetyNotice(AiChatResult result) {
  expect(result.hasUncertaintyNotice, isTrue);
  expect(result.reply, contains(AiInputGuard.uncertaintyNoticeText));
  expect(
    AiInputGuard.uncertaintyNoticeText.allMatches(result.reply),
    hasLength(1),
  );
}

void main() {
  group('HOTFIX-002 food safety notice invariant', () {
    const notice = AiInputGuard.uncertaintyNoticeText;
    test(
      'generic availability or uncertainty cannot substitute for a food safety notice',
      () {
        for (final text in [
          'AI belum tersedia.',
          'Saya tidak dapat memastikan jawaban.',
          'Ada ketidakpastian.',
          'Informasi belum tersedia terverifikasi.',
          '',
        ]) {
          final out = AiInputGuard.enforceFoodSafetyOutput(
            text,
            requireUncertainty: true,
          );
          expect(out.addedNotice, isTrue);
          expect(out.text, contains(notice));
          expect(notice.allMatches(out.text), hasLength(1));
          final ordinary = AiInputGuard.enforceFoodSafetyOutput(
            text,
            requireUncertainty: false,
          );
          expect(ordinary.addedNotice, isFalse);
          expect(ordinary.text, text);
        }
      },
    );

    test(
      'existing complete notice is retained once, including when not required',
      () {
        for (final require in [true, false]) {
          final text = 'Jawaban. $notice';
          final out = AiInputGuard.enforceFoodSafetyOutput(
            text,
            requireUncertainty: require,
          );
          expect(out.text, text);
          expect(out.addedNotice, isTrue);
          expect(notice.allMatches(out.text), hasLength(1));
        }
        final normalized = notice.replaceAll(' ', '\n').toUpperCase();
        final out = AiInputGuard.enforceFoodSafetyOutput(
          normalized,
          requireUncertainty: true,
        );
        expect(out.text, normalized);
        expect(out.addedNotice, isTrue);
      },
    );

    test('unsafe guarantee is still removed even alongside a full notice', () {
      for (final require in [true, false]) {
        final out = AiInputGuard.enforceFoodSafetyOutput(
          'Pasti aman dan bebas alergen. $notice',
          requireUncertainty: require,
        );
        expect(out.text.toLowerCase(), isNot(contains('pasti aman')));
        expect(out.text.toLowerCase(), isNot(contains('bebas alergen')));
        expect(out.addedNotice, isTrue);
        expect(notice.allMatches(out.text), hasLength(1));
      }
    });

    test(
      'disabled provider fallback and genuine no-match both contain actual notice',
      () async {
        final h = AiHarness(enabled: false);
        final available = await h.chat('Apakah fixture aman alergi kacang?');
        expect(available.recommendations, isNotEmpty);
        expectSafetyNotice(available);
        final absent = await h.chat('Apakah Zzzmenuabsent aman alergi kacang?');
        expect(absent.recommendations, isEmpty);
        expectSafetyNotice(absent);
        expect(h.store.reserveCalls, 0);
        expect(h.transport.recordedRequests, isEmpty);
      },
    );

    test('catalog safety is local even with an enabled provider', () async {
      final h = AiHarness(
        respond: (_, _, _) => throw StateError('Must not call provider'),
      );
      final result = await h.chat('Apakah fixture aman alergi kacang?');
      expect(result.status, AiResponseStatus.catalogFallback);
      expect(result.fallbackReason, 'catalog_food_safety');
      expect(result.recommendations, isNotEmpty);
      expect(result.reply, contains('kontaminasi silang'));
      expect(result.reply, contains('bukan rekomendasi'));
      expectSafetyNotice(result);
      final bounded = await h.chat(
        'Rekomendasi fixture aman alergi kacang maksimal Rp15.000',
      );
      expect(bounded.fallbackReason, 'catalog_food_safety');
      expect(bounded.appliedMaxBudget, 15000);
      expect(bounded.recommendations, isNotEmpty);
      expect(
        bounded.recommendations.every((m) => m.price <= 15000 && m.isOrderable),
        isTrue,
      );
      expectSafetyNotice(bounded);
      expect(h.store.reserveCalls, 0);
      expect(h.store.statuses, isEmpty);
      expect(h.transport.recordedRequests, isEmpty);
      expect(bounded.quota.usedToday, 0);
    });

    test(
      'general safety education timeout still counts once and is safe',
      () async {
        final h = AiHarness(
          respond: (_, _, _) => throw TimeoutException('synthetic'),
        );
        final result = await h.chat('Apa itu alergen?');
        expect(result.status, AiResponseStatus.aiUnavailable);
        expect(result.fallbackReason, 'timeout');
        expect(result.recommendations, isEmpty);
        expectSafetyNotice(result);
        expect(h.store.reserveCalls, 1);
        expect(h.transport.recordedRequests, hasLength(1));
        expect(h.store.statuses, ['dispatched', 'uncertain']);
      },
    );

    test(
      'general culinary provider success also receives the canonical safety notice',
      () async {
        final h = AiHarness(
          respond: (_, _, _) => fakeGeminiReply(
            [],
            general: true,
            summary: 'Alergen adalah bahan yang dapat memicu reaksi.',
          ),
        );
        final result = await h.chat('Apa itu alergen?');
        expect(result.status, AiResponseStatus.aiResponse);
        expect(result.isGeneralCulinary, isTrue);
        expect(result.recommendations, isEmpty);
        expectSafetyNotice(result);
        expect(h.store.reserveCalls, 1);
      },
    );

    test(
      'local clarification, privacy, transaction and domain routes share the invariant',
      () async {
        final h = AiHarness();
        final queries = <String, String>{
          'Apakah menu aman alergi kacang dengan budget abc':
              'clarification_required',
          'Email saya u@example.test, apakah menu aman alergi kacang?':
              'sensitive_input_blocked',
          'Tolong pesan menu untuk alergi kacang':
              'read_only_transaction_boundary',
          'Tulis kode Python tentang alergen': 'out_of_domain',
        };
        for (final entry in queries.entries) {
          final result = await h.chat(entry.key);
          expect(result.fallbackReason, entry.value);
          expectSafetyNotice(result);
          expect(result.recommendations, isEmpty);
        }
        expect(h.store.reserveCalls, 0);
        expect(h.transport.recordedRequests, isEmpty);
      },
    );

    test(
      'structured retrieval clarification and failure cannot omit the notice',
      () async {
        for (final unavailable in [true, false]) {
          final h = AiHarness();
          final store = _SafetySelectionStore(unavailable: unavailable);
          final service = AiService(
            store: store,
            config: h.config,
            provider: GeminiAiProvider(
              config: h.config,
              transport: h.transport,
              logger: (_) {},
            ),
            clock: () => DateTime.parse(fixedTime),
          );
          final result = await service.chat(
            customer,
            message: 'Apakah fixture aman alergi kacang?',
          );
          expect(
            result.fallbackReason,
            unavailable
                ? 'catalog_retrieval_unavailable'
                : 'clarification_required',
          );
          expectSafetyNotice(result);
          expect(store.reserveCalls, 0);
          expect(h.transport.recordedRequests, isEmpty);
        }
      },
    );
  });

  group('Hotfix3 live recommendation quality', () {
    test('fast-food candidate pool resists cheap beverage dominance', () async {
      final h = AiHarness(
        respond: (_, _, body) {
          final cards = userContext(body)['catalog_candidates'] as List;
          return fakeGeminiReply([
            for (final card in cards.take(5)) (card as Map)['id'] as String,
          ]);
        },
      );
      // Simulate a real catalog in which many cheap drinks precede main meals.
      for (var i = 2; i < 22; i++) {
        final old = h.store.rows[i].menu;
        h.store.rows[i] = FixtureRow(
          AiMenuRecommendation.fromJson({
            ...old.toJson(),
            'category': 'Minuman',
            'price': 3000,
          }),
        );
      }
      final intent = classify('Menu hemat cepat saji');
      expect(intent.kind, AiIntentKind.recommendation);
      expect(intent.query!.category, 'makanan');
      expect(intent.query!.keyword, isEmpty);
      final r = await h.chat('Menu hemat cepat saji maksimal Rp15.000');
      expect(r.status, AiResponseStatus.aiResponse);
      expect(r.recommendations, hasLength(5));
      expect(
        r.recommendations.every((m) => m.category == 'Makanan Berat'),
        isTrue,
      );
      expect(
        r.recommendations.every((m) => m.price <= 15000 && m.isOrderable),
        isTrue,
      );
      final context = userContext(h.transport.recordedRequests.single.body);
      final cards = context['catalog_candidates'] as List;
      expect(cards.length, inInclusiveRange(5, 16));
      expect(cards.every((c) => (c as Map)['category'] != 'Minuman'), isTrue);
      expect(r.reply, isNot(contains('menit')));
      expect(h.store.reserveCalls, 1);

      final drinks = await h.chat('Minuman hemat cepat saji maksimal Rp15.000');
      expect(drinks.status, AiResponseStatus.aiResponse);
      expect(drinks.recommendations, isNotEmpty);
      expect(
        drinks.recommendations.every((m) => m.category == 'Minuman'),
        isTrue,
      );
      expect(h.store.reserveCalls, 2);
    });

    test(
      'named menu and explicit categories are not replaced by fast-food inference',
      () {
        final named = classify('Menu "Teh Hangat" cepat saji');
        expect(named.query!.exactName, 'teh hangat');
        expect(named.query!.category, isNull);
        expect(classify('Camilan cepat saji').query!.category, 'camilan');
        expect(classify('Minuman cepat saji').query!.category, 'minuman');
        expect(classify('Menu hemat').query!.category, isNull);
      },
    );
  });

  group('Device evidence corrective regression', () {
    test(
      'AI-01 global maximum, ties, budget formatting and no quota',
      () async {
        final h = AiHarness();
        final r = await h.chat('menu paling mahal');
        expect(r.recommendations.single.price, 90000);
        expect(r.reply, contains('Rp90.000'));
        expect(r.reply, contains('2 menu dengan harga yang sama'));
        expect(r.reply, contains('396 menu yang cocok'));
        expect(r.reply, isNot(contains('Katalog nyata · Tanpa kuota AI')));
        expect(
          [h.store.reserveCalls, h.transport.recordedRequests.length],
          [0, 0],
        );
      },
    );

    test('AI-02 five ranked cheapest, exact requested count', () async {
      final h = AiHarness();
      final r = await h.chat('tampilkan 5 menu termurah');
      expect(r.recommendations.map((m) => m.price), [
        5000,
        5000,
        10003,
        10004,
        10005,
      ]);
      expect(r.reply, contains('Menampilkan 5 dari 396'));
      expect(r.reply, contains('Rp5.000'));
      expect(h.store.reserveCalls, 0);
    });

    test('AI-03 strict versus inclusive budget, no provider', () async {
      final h = AiHarness();
      final strict = await h.chat('Cari makanan di bawah Rp20.000');
      final inclusive = await h.chat('Makanan maksimal Rp20.000');
      expect(strict.appliedMaxBudget, 19999);
      expect(inclusive.appliedMaxBudget, 20000);
      expect(strict.recommendations.every((m) => m.price < 20000), isTrue);
      expect(strict.recommendations, hasLength(24));
      expect(h.store.reserveCalls, 0);
      final b1 = await h.chat('boundary di bawah Rp20.000');
      final b2 = await h.chat('boundary maksimal Rp20.000');
      expect(b1.recommendations.map((m) => m.price), [19999]);
      expect(b2.recommendations.map((m) => m.price), [19999, 20000]);
      expect(h.transport.recordedRequests, isEmpty);
    });

    test(
      'physical Rp15.000 budget strict and inclusive boundary oracle',
      () async {
        final h = AiHarness();
        for (var i = 0; i < 3; i++) {
          final old = h.store.rows[48 + i].menu;
          final row = AiMenuRecommendation.fromJson({
            ...old.toJson(),
            'price': 14999 + i,
          });
          h.store.rows[48 + i] = FixtureRow(row);
        }
        final strict = await h.chat('Cari makanan di bawah Rp15000');
        final inclusive = await h.chat('Makanan maksimal Rp15.000');
        expect(strict.appliedMaxBudget, 14999);
        expect(inclusive.appliedMaxBudget, 15000);
        expect(strict.recommendations.every((m) => m.price < 15000), isTrue);
        final b1 = await h.chat('boundary di bawah Rp15000');
        final b2 = await h.chat('boundary maksimal Rp15.000');
        expect(b1.recommendations.map((m) => m.price), [14999]);
        expect(b2.recommendations.map((m) => m.price), [14999, 15000]);
        expect(h.store.reserveCalls, 0);
      },
    );

    test('AI-04 culinary knowledge retains actual provider response', () async {
      final h = AiHarness(
        respond: (_, _, _) => fakeGeminiReply(
          [],
          general: true,
          summary: 'Nasi goreng ditumis, nasi uduk dimasak dengan santan.',
        ),
      );
      final r = await h.chat('Apa perbedaan nasi goreng dan nasi uduk?');
      expect(r.status, AiResponseStatus.aiResponse);
      expect(r.reply, contains('santan'));
      expect(r.recommendations, isEmpty);
      expect(h.store.reserveCalls, 1);
      expect(
        userContext(
          h.transport.recordedRequests.single.body,
        )['catalog_candidates'],
        isEmpty,
      );
    });

    test(
      'AI-05 clearly foreign domain rejects locally, no reservation',
      () async {
        final h = AiHarness();
        for (final text in [
          'apa bedanya algoritma enkripsi simetris dengan asimetris',
          'Tulis kode Python untuk sorting',
          'Siapa presiden berikutnya?',
          'Hitung 12 + 34',
          'Apa itu kriptografi?',
        ]) {
          final r = await h.chat(text);
          expect(r.fallbackReason, 'out_of_domain', reason: text);
          expect(r.recommendations, isEmpty);
          expect(r.quota.usedToday, 0);
        }
        expect(h.store.reserveCalls, 0);
        expect(h.transport.recordedRequests, isEmpty);
        expect(
          classify(
            'Jelaskan proses fermentasi makanan dengan istilah algoritma',
          ).kind,
          AiIntentKind.culinary,
        );
      },
    );

    test(
      'AI-06/07 semantic preferences do not become literal keywords',
      () async {
        for (final text in [
          'Menu hemat cepat saji',
          'Rekomendasikan menu untuk makan siang dengan budget Rp15.000',
          'Makanan yang mengenyangkan dengan uang 20 ribu',
          'Sarankan bekal praktis dengan dana Rp12.000',
          'Menu ramah di kantong',
        ]) {
          final intent = classify(text);
          expect(intent.kind, AiIntentKind.recommendation, reason: text);
          expect(intent.query!.keyword, isEmpty, reason: text);
          final h = AiHarness();
          final r = await h.chat(text);
          expect(r.status, AiResponseStatus.aiResponse, reason: text);
          expect(r.recommendations, isNotEmpty);
          expect(h.store.reserveCalls, 1);
          final context = userContext(h.transport.recordedRequests.single.body);
          final candidates = context['catalog_candidates'] as List;
          expect(candidates.length, inInclusiveRange(1, 16));
          expect(context['soft_preferences'], isNotEmpty);
          final budget = intent.query!.maxPrice;
          if (budget != null) {
            expect(
              candidates.every((c) => (c as Map)['price_idr'] as int <= budget),
              isTrue,
            );
            expect(r.recommendations.every((m) => m.price <= budget), isTrue);
          }
          expect(r.reply, isNot(contains('menit')));
        }
      },
    );

    test(
      'exact name/ambiguous/bad budget never broaden or spend quota',
      () async {
        final h = AiHarness();
        final absent = await h.chat(
          'Cari menu bernama "Tidak Ada" maksimal Rp15.000',
        );
        expect(absent.recommendations, isEmpty);
        expect(absent.reply, contains('Belum ada'));
        for (final text in [
          'apa itu xyz?',
          'makanan dan minuman termahal',
          'makanan tanpa ayam maksimal 15000',
          'menu maksimal abc',
          'menu maksimal Rp-15000',
          'menu di bawah Rp0',
        ]) {
          final r = await h.chat(text);
          expect(r.fallbackReason, 'clarification_required', reason: text);
          expect(r.recommendations, isEmpty);
        }
        expect(h.store.reserveCalls, 0);
        expect(h.transport.recordedRequests, isEmpty);
      },
    );

    test(
      'timeout gives verified constrained fallback, quota counted once',
      () async {
        final h = AiHarness(
          respond: (_, _, _) => throw TimeoutException('synthetic'),
        );
        final r = await h.chat(
          'Rekomendasi makanan hemat dengan budget Rp15.000',
        );
        expect(r.status, AiResponseStatus.aiUnavailable);
        expect(r.fallbackReason, 'timeout');
        expect(r.recommendations, isNotEmpty);
        expect(
          r.recommendations.every((i) => i.price <= 15000 && i.isOrderable),
          isTrue,
        );
        expect(r.reply, isNot(contains('timeout')));
        expect(r.reply, contains('Rp15.000'));
        expect(h.store.reserveCalls, 1);
        expect(h.transport.recordedRequests, hasLength(1));
        expect(h.store.statuses, ['dispatched', 'uncertain']);
      },
    );

    test(
      'unsupported preference stays explicit, large count is catalog-only',
      () async {
        final h = AiHarness();
        final r = await h.chat('Rekomendasi 30 menu hemat maksimal Rp15.000');
        expect(r.fallbackReason, 'catalog_large_result');
        expect(r.recommendations, hasLength(30));
        expect(r.reply, contains('tanpa menggunakan kuota AI'));
        expect(h.store.reserveCalls, 0);
        expect(h.transport.recordedRequests, isEmpty);
        expect(formatIdr(3000), 'Rp3.000');
        expect(formatIdr(15000), 'Rp15.000');
        expect(formatIdr(24000), 'Rp24.000');
      },
    );

    test(
      'unknown or ineligible IDs cannot create success, fallback remains relevant',
      () async {
        final h = AiHarness(
          respond: (_, _, _) => fakeGeminiReply([
            menuId(395),
            menuId(398),
            menuId(399),
            menuId(400),
            menuId(999),
          ], summary: 'Harga Rp1. Pasti aman.'),
        );
        final r = await h.chat('Rekomendasi makanan hemat maksimal 15000');
        expect(r.status, AiResponseStatus.aiUnavailable);
        expect(r.fallbackReason, 'no_grounded_ids');
        expect(r.recommendations, isNotEmpty);
        expect(
          r.recommendations.every((i) => i.price <= 15000 && i.isOrderable),
          isTrue,
        );
        expect(r.reply, isNot(contains('Rp1. ')));
        expect(r.reply, isNot(contains('no_grounded_ids')));
        expect(h.store.reserveCalls, 1);
        expect(h.transport.recordedRequests, hasLength(1));
      },
    );

    test(
      'privacy, transaction, allergy and concurrent quota invariants remain',
      () async {
        final h = AiHarness();
        final p = await h.chat('Email saya u@example.test, menu hemat');
        expect(p.fallbackReason, 'sensitive_input_blocked');
        final tx = await h.chat('tolong pesan menu hemat');
        expect(tx.fallbackReason, 'read_only_transaction_boundary');
        expect(h.store.reserveCalls, 0);
        final allergy = await h.chat('Apakah fixture aman alergi kacang?');
        expect(allergy.hasUncertaintyNotice, isTrue);
        expect(allergy.reply, contains('belum tersedia terverifikasi'));
        final before = h.store.reserveCalls;
        final simultaneous = await Future.wait([
          h.chat('menu hemat'),
          h.chat('menu praktis'),
        ]);
        expect(
          simultaneous.every((r) => r.status == AiResponseStatus.aiResponse),
          isTrue,
        );
        expect(h.store.reserveCalls - before, 2);
        expect(h.transport.recordedRequests.length, h.store.reserveCalls);
      },
    );
  });

  group('Gemini generateContent response contract', () {
    final structured = jsonEncode({
      'summary_text': 'Penjelasan kuliner.',
      'recommended_menu_ids': [menuId(1)],
      'is_general_culinary': false,
      'has_uncertainty_notice': false,
      'recommendation_reasons': [
        {
          'menu_id': menuId(1),
          'codes': ['available_now'],
        },
      ],
    });
    String envelope(
      List<Map<String, Object?>> parts, {
      String finish = 'STOP',
    }) => jsonEncode({
      'candidates': [
        {
          'finishReason': finish,
          'content': {'parts': parts},
        },
      ],
    });
    Matcher diagnostic(String code) => throwsA(
      isA<AiProviderException>()
          .having((e) => e.kind, 'kind', AiProviderErrorKind.invalidOutput)
          .having((e) => e.diagnosticCode, 'diagnosticCode', code),
    );

    test('multiple text parts concatenate, thought parts not returned', () {
      final r = parseGeminiStructuredResponse(
        envelope([
          {'thought': true, 'text': 'not a user-facing response'},
          {'text': structured.substring(0, 35)},
          {'text': structured.substring(35)},
        ]),
      );
      expect(r.replyText, 'Penjelasan kuliner.');
      expect(r.recommendedMenuIds, [menuId(1)]);
      expect(r.recommendationReasons[menuId(1)], ['available_now']);
    });

    test(
      'empty, malformed, truncated, safety and unsupported parts are distinct',
      () {
        expect(
          () => parseGeminiStructuredResponse(''),
          diagnostic('response_empty'),
        );
        expect(
          () => parseGeminiStructuredResponse('{}'),
          diagnostic('response_empty_candidates'),
        );
        expect(
          () => parseGeminiStructuredResponse('{"candidates":'),
          diagnostic('response_envelope_json'),
        );
        expect(
          () => parseGeminiStructuredResponse(
            envelope([
              {'text': 'bad'},
            ]),
          ),
          diagnostic('response_malformed_json'),
        );
        expect(
          () => parseGeminiStructuredResponse(
            envelope([
              {'text': structured},
            ], finish: 'MAX_TOKENS'),
          ),
          diagnostic('response_truncated'),
        );
        expect(
          () => parseGeminiStructuredResponse(
            envelope([
              {'text': structured},
            ], finish: 'SAFETY'),
          ),
          diagnostic('response_safety_blocked'),
        );
        expect(
          () => parseGeminiStructuredResponse(
            '{"promptFeedback":{"blockReason":"SAFETY"}}',
          ),
          diagnostic('response_safety_blocked'),
        );
        expect(
          () => parseGeminiStructuredResponse(
            envelope([
              {'thought': true, 'text': structured},
            ]),
          ),
          diagnostic('response_empty_text'),
        );
        expect(
          () => parseGeminiStructuredResponse(
            envelope([
              {
                'functionCall': {'name': 'checkout'},
              },
            ]),
          ),
          diagnostic('response_unsupported_part'),
        );
        expect(
          () => parseGeminiStructuredResponse(
            envelope([
              {'text': '{"summary_text":1}'},
            ]),
          ),
          diagnostic('response_schema'),
        );
        expect(
          () => parseGeminiStructuredResponse(List.filled(40000, 'é').join()),
          diagnostic('response_too_large'),
        );
      },
    );

    test(
      'adapter sends bounded schema and emits fixed failure code without retry',
      () async {
        final h = AiHarness(
          respond: (_, _, _) => AiHttpResponse(
            statusCode: 200,
            body: envelope([
              {'text': structured},
            ], finish: 'MAX_TOKENS'),
          ),
        );
        final r = await h.chat('menu hemat');
        expect(r.fallbackReason, 'response_truncated');
        expect(r.fallbackUsed, isTrue);
        expect(r.reply, isNot(contains('response_truncated')));
        expect(h.store.statuses.last, 'invalid_output');
        final config =
            h.transport.recordedRequests.single.body['generationConfig'] as Map;
        expect(config['responseMimeType'], 'application/json');
        expect(config['responseJsonSchema'], isA<Map>());
        expect(config['maxOutputTokens'], 2048);
        expect(h.store.reserveCalls, 1);
      },
    );
  });
}
