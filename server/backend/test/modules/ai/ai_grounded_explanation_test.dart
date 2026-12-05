import 'dart:convert';
import 'package:test/test.dart';
import 'package:kantin_cerdas_backend/src/modules/ai/application/ai_grounded_explanation_validator.dart';
import 'package:kantin_cerdas_backend/src/modules/ai/domain/ai_grounded_explanation.dart';
import 'package:kantin_cerdas_backend/src/modules/ai/domain/ai_conversation_context.dart';
import 'package:kantin_cerdas_backend/src/modules/ai/data/ai_http_transport.dart';
import 'support/structured_catalog_fixture.dart';

void main() {
  test(
    'G2-Lite sanitizes inapplicable non-essential tags while rejecting unsafe metadata and unknown fields',
    () {
      final cards = catalog400().take(3).map((r) => r.menu).toList();
      // Inapplicable follow_up_slot='budget' when maxBudget is known -> degraded cleanly to none
      final sanitized = sanitizeGroundedExplanation(
        AiGroundedExplanation.fromJson({
          'selection_rationale': 'budget_match',
          'comparison_focus': 'price',
          'qualifiers': ['taste_unverified'],
          'follow_up_slot': 'budget',
        }),
        cards,
        maxBudget: 15000,
        preferences: ['value'],
        category: 'makanan',
      );
      expect(sanitized.selectionRationale, AiG2SelectionRationale.budgetMatch);
      expect(sanitized.comparisonFocus, AiG2ComparisonFocus.price);
      expect(sanitized.followUpSlot, AiG2FollowUpSlot.none);

      // Single-item list degrades comparison_focus='price' cleanly to none
      final single = sanitizeGroundedExplanation(
        AiGroundedExplanation.fromJson({
          'selection_rationale': 'comparison_pick',
          'comparison_focus': 'price',
        }),
        [cards.first],
        maxBudget: 15000,
        preferences: const [],
        category: 'makanan',
      );
      expect(single.selectionRationale, isNull);
      expect(single.comparisonFocus, AiG2ComparisonFocus.none);

      // Unsafe allergen/injection metadata MUST throw (fail closed)
      expect(
        () => AiGroundedExplanation.fromJson({
          'selection_rationale': 'allergen_free',
        }),
        throwsA(isA<AiG2UnsafeMetadataException>()),
      );
      expect(
        () => AiGroundedExplanation.fromJson({'unknown_field': 'value'}),
        throwsFormatException,
      );
    },
  );

  for (final variant in ['valid', 'malicious_meta', 'unsent_id']) {
    final failClosed = variant != 'valid';
    test(
      'G2-Lite single dispatch and verified response, variant=$variant',
      () async {
        final h = AiHarness(
          respond: (_, _, body) {
            final Map<String, dynamic> request = body;
            final instruction =
                request['systemInstruction']['parts'][0]['text'] as String;
            expect(instruction, contains('G2-Lite'));
            final expProps =
                request['generationConfig']['responseJsonSchema']['properties']['explanation']['properties']
                    as Map;
            expect(
              expProps['selection_rationale']['enum'],
              AiG2SelectionRationale.wireValues,
            );
            expect(
              expProps['comparison_focus']['enum'],
              AiG2ComparisonFocus.wireValues,
            );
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
                            'recommended_menu_ids': variant == 'unsent_id'
                                ? [menuId(999)]
                                : [id],
                            'is_general_culinary': false,
                            'has_uncertainty_notice': false,
                            'explanation': {
                              'selection_rationale': variant == 'malicious_meta'
                                  ? 'allergen_free'
                                  : 'budget_match',
                              'comparison_focus': 'none',
                              'qualifiers': ['taste_unverified'],
                              'follow_up_slot': 'none',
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
          result.recommendations.every(
            (m) => m.price <= 15000 && m.isOrderable,
          ),
          isTrue,
        );
        expect(result.fallbackUsed, failClosed);
        if (variant == 'malicious_meta') {
          expect(result.fallbackReason, 'response_g2_unsafe_metadata');
        } else if (variant == 'unsent_id') {
          expect(result.fallbackReason, 'response_context_scope');
        }
      },
    );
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
