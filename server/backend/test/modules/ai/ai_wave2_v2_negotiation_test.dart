import 'dart:convert';

import 'package:kantin_cerdas_backend/src/modules/ai/domain/ai_conversation_context.dart';
import 'package:kantin_cerdas_backend/src/modules/ai/domain/ai_models.dart';
import 'package:kantin_cerdas_backend/src/modules/ai/presentation/ai_request_parser.dart';
import 'package:test/test.dart';

import 'support/realistic_staging_fixture.dart';
import 'support/structured_catalog_fixture.dart';

void main() {
  group(
    'Wave 2 — Section 3 Option 2-B: Context v1/v2 Negotiation & Hard-Constraint Integrity',
    () {
      test(
        'GET /v1/ai/status advertises conversation_context_capabilities with 0 Gemini quota',
        () async {
          final h = realisticStagingHarness();
          final status = await h.service.getStatus(customer);
          final json = status.toJson();
          final caps = json['conversation_context_capabilities'] as Map?;
          expect(caps, isNotNull);
          expect(caps!['supported_versions'], [1, 2, 3]);
          expect(caps['preferred_version'], 3);
          expect(h.store.reserveCalls, 0);
          expect(h.transport.recordedRequests, isEmpty);
        },
      );

      test(
        'strict v2 persists min_price, exclude_terms, availability_mode across turns within 4 KiB',
        () async {
          final h = realisticStagingHarness();
          final t1 = await h.service.chat(
            customer,
            message: 'Rekomendasi makanan antara 10rb sampai 15rb',
            conversationContext: const AiConversationContext(null, version: 2),
          );
          final wire1 = t1.conversationContext!.toJson();
          expect(wire1['v'], 2);
          expect(
            utf8.encode(jsonEncode(wire1)).length,
            lessThanOrEqualTo(4096),
          );
          final filters1 = (wire1['state'] as Map)['filters'] as Map;
          expect(filters1['min_price'], 10000);
          expect(filters1['max_price'], 15000);
          expect(filters1['availability_mode'], 'orderable_only');
          expect(filters1.containsKey('include_unavailable'), isFalse);

          // Round-trip through strict v2 parser.
          final parsed1 = readAiConversationContext({
            'conversation_context': wire1,
          })!;
          expect(parsed1.version, 2);

          // Turn 2: subject refinement inherits BOTH min_price=10000 AND max_price=15000!
          final t2 = await h.service.chat(
            customer,
            message: 'Yang nasi aja',
            conversationContext: parsed1,
          );
          expect(t2.recommendations, isNotEmpty);
          expect(
            t2.recommendations.every(
              (m) =>
                  m.name.toLowerCase().contains('nasi') &&
                  m.price >= 10000 &&
                  m.price <= 15000,
            ),
            isTrue,
          );
          final wire2 = t2.conversationContext!.toJson();
          expect(wire2['v'], 2);
          expect(
            ((wire2['state'] as Map)['filters'] as Map)['min_price'],
            10000,
          );
        },
      );

      test(
        'v1 client NEVER silently loses unrepresentable v2 hard constraints (fails closed to state: null)',
        () async {
          final h = realisticStagingHarness();
          final v1Range = await h.service.chat(
            customer,
            message: 'Rekomendasi makanan antara 10rb sampai 15rb',
            conversationContext: const AiConversationContext(null, version: 1),
          );
          // Current turn still returns accurate range-filtered results:
          expect(v1Range.recommendations, isNotEmpty);
          expect(
            v1Range.recommendations.every(
              (m) => m.price >= 10000 && m.price <= 15000,
            ),
            isTrue,
          );
          // MUST emit valid v1 envelope with state: null rather than silently dropping min_price!
          final wire = v1Range.conversationContext!.toJson();
          expect(wire['v'], 1);
          expect(wire['state'], isNull);

          // Ordinary v1-representable turn STILL persists normally in strict v1!
          final v1Ordinary = await h.service.chat(
            customer,
            message: 'Makanan maksimal Rp15.000',
            conversationContext: const AiConversationContext(null, version: 1),
          );
          expect(v1Ordinary.conversationContext!.version, 1);
          expect(
            v1Ordinary.conversationContext!.state,
            isA<AiCatalogContext>(),
          );
          final v1Wire = v1Ordinary.conversationContext!.toJson();
          expect(
            ((v1Wire['state'] as Map)['filters'] as Map).keys.toSet(),
            const {
              'keyword',
              'category',
              'stall_name',
              'exact_name',
              'max_price',
              'sort',
              'extreme',
              'include_unavailable',
              'requested_count',
            },
          );

          // v1 client with exclude_terms or unavailable_only ALSO fails closed to state: null!
          final v1Excl = await h.service.chat(
            customer,
            message: 'Selain siomay ada camilan apa lagi?',
            conversationContext: const AiConversationContext(null, version: 1),
          );
          expect(v1Excl.recommendations, isNotEmpty);
          expect(v1Excl.conversationContext!.toJson(), {'v': 1, 'state': null});

          final v1Unavail = await h.service.chat(
            customer,
            message: 'Ada yang lagi habis di Dapur Nusantara?',
            conversationContext: const AiConversationContext(null, version: 1),
          );
          expect(v1Unavail.recommendations, isNotEmpty);
          expect(v1Unavail.conversationContext!.toJson(), {
            'v': 1,
            'state': null,
          });
        },
      );

      test(
        'v2 persists exclude_terms and unavailable_only across turns and rejects cross-version field mixing',
        () async {
          final h = realisticStagingHarness();
          final exclT1 = await h.service.chat(
            customer,
            message: 'Selain siomay ada camilan apa lagi?',
            conversationContext: const AiConversationContext(null, version: 2),
          );
          final exclWire = exclT1.conversationContext!.toJson();
          expect(exclWire['v'], 2);
          expect(
            ((exclWire['state'] as Map)['filters'] as Map)['exclude_terms'],
            ['siomay'],
          );

          // Turn 2: budget narrowing keeps exclude_terms=['siomay']!
          final exclT2 = await h.service.chat(
            customer,
            message: 'Maksimal 6rb',
            conversationContext: readAiConversationContext({
              'conversation_context': exclWire,
            }),
          );
          expect(exclT2.recommendations, isNotEmpty);
          expect(
            exclT2.recommendations.every(
              (m) =>
                  !m.name.toLowerCase().contains('siomay') && m.price <= 6000,
            ),
            isTrue,
          );

          // unavailable_only persists in v2:
          final unavailT1 = await h.service.chat(
            customer,
            message: 'Ada yang lagi habis di Dapur Nusantara?',
            conversationContext: const AiConversationContext(null, version: 2),
          );
          final unavailWire = unavailT1.conversationContext!.toJson();
          expect(
            ((unavailWire['state'] as Map)['filters']
                as Map)['availability_mode'],
            'unavailable_only',
          );

          // Cross-version field mixing MUST be rejected strictly!
          expect(
            () => AiConversationContext.fromJson({
              'v': 1,
              'state': {
                'topic': 'catalog',
                'last_active_at_ms': 1760000000000,
                'safety_scope': false,
                'pending': 'none',
                'mode': 'list',
                'filters': {
                  'keyword': '',
                  'category': 'makanan',
                  'stall_name': null,
                  'exact_name': null,
                  'min_price': 10000,
                  'max_price': 15000,
                  'sort': 'price_asc',
                  'extreme': false,
                  'include_unavailable': false,
                  'requested_count': null,
                },
                'preferences': <String>[],
                'refs': [menuId(1)],
                'presented': 1,
                'focus': null,
              },
            }),
            throwsFormatException,
            reason: 'v1 MUST reject v2 field min_price',
          );
          expect(
            () => AiConversationContext.fromJson({
              'v': 2,
              'state': {
                'topic': 'catalog',
                'last_active_at_ms': 1760000000000,
                'safety_scope': false,
                'pending': 'none',
                'mode': 'list',
                'filters': {
                  'keyword': '',
                  'category': 'makanan',
                  'stall_name': null,
                  'exact_name': null,
                  'min_price': null,
                  'max_price': 15000,
                  'exclude_terms': <String>[],
                  'sort': 'price_asc',
                  'extreme': false,
                  'include_unavailable': false,
                  'requested_count': null,
                },
                'preferences': <String>[],
                'refs': [menuId(1)],
                'presented': 1,
                'focus': null,
              },
            }),
            throwsFormatException,
            reason: 'v2 MUST reject legacy include_unavailable key',
          );
        },
      );

      test(
        'strict schema validation rejects unknown keys and contradictory min_price > max_price in v2',
        () {
          expect(
            () => AiConversationContext.fromJson({
              'v': 2,
              'state': {
                'topic': 'catalog',
                'last_active_at_ms': 1760000000000,
                'safety_scope': false,
                'pending': 'none',
                'mode': 'list',
                'filters': {
                  'keyword': '',
                  'category': 'makanan',
                  'stall_name': null,
                  'exact_name': null,
                  'min_price': 20000,
                  'max_price': 10000,
                  'exclude_terms': <String>[],
                  'sort': 'price_asc',
                  'extreme': false,
                  'availability_mode': 'orderable_only',
                  'requested_count': null,
                },
                'preferences': <String>[],
                'refs': [menuId(1)],
                'presented': 1,
                'focus': null,
              },
            }),
            throwsFormatException,
          );
          expect(
            () => AiConversationContext.fromJson({'v': 4, 'state': null}),
            throwsFormatException,
          );
        },
      );

      test(
        'Audit HIGH-03: multi-turn min_price above prior max_price supersedes old cap instead of emitting min > max',
        () async {
          final h = realisticStagingHarness();
          final t1 = await h.service.chat(
            customer,
            message: 'Rekomendasi makanan maksimal 10rb',
            conversationContext: const AiConversationContext(null, version: 2),
          );
          expect(t1.status, AiResponseStatus.aiResponse);
          expect(t1.recommendations, isNotEmpty);

          // Turn 2 sets minimal 15rb (> prior max 10rb) -> supersedes prior cap cleanly!
          final t2 = await h.service.chat(
            customer,
            message: 'Minimal 15rb',
            conversationContext: t1.conversationContext,
          );
          expect(t2.status, AiResponseStatus.aiResponse);
          expect(t2.recommendations, isNotEmpty);
          expect(t2.recommendations.every((m) => m.price >= 15000), isTrue);
          final filters2 =
              ((t2.conversationContext!.toJson()['state'] as Map)['filters']
                  as Map);
          expect(filters2['min_price'], 15000);
          expect(filters2['max_price'], isNull);
        },
      );
    },
  );
}
