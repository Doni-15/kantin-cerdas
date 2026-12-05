import 'dart:convert';
import 'package:test/test.dart';
import 'package:kantin_cerdas_backend/src/modules/ai/application/ai_grounded_explanation_validator.dart';
import 'package:kantin_cerdas_backend/src/modules/ai/domain/ai_grounded_explanation.dart';
import 'package:kantin_cerdas_backend/src/modules/ai/domain/ai_conversation_context.dart';
import 'package:kantin_cerdas_backend/src/modules/ai/data/ai_http_transport.dart';
import 'support/structured_catalog_fixture.dart';

void main() {
  test(
    'relations must be true, refer to eligible evidence and reject unsupported claims',
    () {
      final cards = catalog400().take(3).map((r) => r.menu).toList();
      bool valid(String relation, List<String> ids) =>
          validateGroundedExplanation(
            AiGroundedExplanation.fromJson({
              'clauses': [
                {'act': 'compare', 'relation': relation, 'refs': ids},
              ],
            }),
            cards,
            maxBudget: 15000,
            preferences: ['value'],
            category: 'makanan',
          );
      expect(valid('cheaper_than', [menuId(1), menuId(3)]), isTrue);
      expect(valid('cheaper_than', [menuId(3), menuId(1)]), isFalse);
      expect(valid('equal_price', [menuId(1), menuId(2)]), isTrue);
      expect(valid('price_difference', [menuId(1), menuId(400)]), isFalse);
      expect(
        () => AiGroundedExplanation.fromJson({
          'clauses': [
            {
              'act': 'explain',
              'relation': 'allergen_free',
              'refs': [menuId(1)],
            },
          ],
        }),
        throwsFormatException,
      );
    },
  );
  for (final variant in ['valid', 'malicious', 'wrong_basis']) {
    final malicious = variant != 'valid';
    test('G2 single dispatch and verified response, variant=$variant', () async {
      final h = AiHarness(
        respond: (_, _, body) {
          final Map<String, dynamic> request = body;
          final instruction =
              request['systemInstruction']['parts'][0]['text'] as String;
          expect(instruction, contains('KONTRAK EXPLANATION KATALOG'));
          expect(instruction, contains('jangan gunakan untuk harga seri'));
          final fields =
              request['generationConfig']['responseJsonSchema']['properties']['explanation']['properties']['clauses']['items']['properties']
                  as Map;
          expect(fields['basis']['enum'], ['value']);
          final candidates = userContext(body)['catalog_candidates'] as List;
          final id = (candidates.first as Map)['id'];
          return AiHttpResponse(
            statusCode: 200,
            body: jsonEncode({
              'candidates': [
                {
                  'finishReason': 'STOP',
                  'content': {
                    'parts': [
                      {
                        'text': jsonEncode({
                          'summary_text':
                              'Harga Rp99999999, password synthetic',
                          'recommended_menu_ids': [id],
                          'is_general_culinary': false,
                          'has_uncertainty_notice': false,
                          'explanation': {
                            'clauses': [
                              {
                                'act': variant == 'wrong_basis'
                                    ? 'recommend_if'
                                    : 'explain',
                                'relation': variant == 'malicious'
                                    ? 'allergen_free'
                                    : 'within_budget',
                                if (variant == 'wrong_basis')
                                  'basis': 'meal_context',
                                'refs': [id],
                              },
                            ],
                          },
                        }),
                      },
                    ],
                  },
                },
              ],
            }),
          );
        },
      );
      final result = await h.service.chat(
        customer,
        message: 'Rekomendasi makanan untuk makan siang maksimal 15000',
        conversationContext: const AiConversationContext(null),
      );
      expect(h.transport.recordedRequests, hasLength(1));
      expect(h.store.reserveCalls, 1);
      expect(result.reply, isNot(contains('99999999')));
      expect(result.reply, isNot(contains('password')));
      expect(
        result.recommendations.every((m) => m.price <= 15000 && m.isOrderable),
        isTrue,
      );
      expect(result.fallbackUsed, malicious);
      if (variant == 'wrong_basis') {
        expect(result.fallbackReason, 'response_g2_conditional_basis');
      }
    });
  }
  test('Owner injection never enters provider payload', () async {
    final h = AiHarness(malicious: true);
    await h.service.chat(
      customer,
      message: 'Rekomendasi makanan untuk makan siang maksimal 15000',
      conversationContext: const AiConversationContext(null),
    );
    expect(h.transport.recordedRequests, hasLength(1));
    final wire = jsonEncode(h.transport.recordedRequests.single.body);
    expect(wire, isNot(contains(syntheticEmail)));
    expect(wire, isNot(contains(syntheticInstruction)));
  });
}
