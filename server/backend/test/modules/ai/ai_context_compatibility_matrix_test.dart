import 'dart:convert';

import 'package:kantin_cerdas_backend/src/modules/ai/domain/ai_conversation_context.dart';
import 'package:kantin_cerdas_backend/src/modules/ai/presentation/ai_request_parser.dart';
import 'package:test/test.dart';

import 'support/realistic_staging_fixture.dart';
import 'support/structured_catalog_fixture.dart';

/// Simulates the exact strict v1 validator shipped in Old Flutter (`c44d9d9`)
/// `AiConversationContextDto.tryFromJson` to prove 4-cell wire compatibility.
bool oldFlutterStrictV1Accepts(Map<String, Object?> raw) {
  bool exactKeys(Map m, Set<String> keys) =>
      m.length == keys.length && m.keys.every(keys.contains);

  if (!exactKeys(raw, {'v', 'state'}) ||
      raw['v'] != 1 ||
      utf8.encode(jsonEncode(raw)).length > 4096) {
    return false;
  }
  final state = raw['state'];
  if (state == null) return true;
  if (state is! Map ||
      state['last_active_at_ms'] is! int ||
      state['safety_scope'] is! bool ||
      !const {'none', 'reference', 'scope'}.contains(state['pending'])) {
    return false;
  }
  const common = {'topic', 'last_active_at_ms', 'safety_scope', 'pending'};
  if (state['topic'] == 'culinary') {
    return exactKeys(state, {...common, 'topic_hint'}) &&
        state['topic_hint'] is String &&
        (state['topic_hint'] as String).trim().isNotEmpty &&
        (state['topic_hint'] as String).length <= 200;
  }
  if (state['topic'] != 'catalog') return false;
  if (!exactKeys(state, {
    ...common,
    'mode',
    'filters',
    'preferences',
    'refs',
    'presented',
    'focus',
  })) {
    return false;
  }
  final filters = state['filters'];
  if (filters is! Map ||
      !exactKeys(filters, {
        'keyword',
        'category',
        'stall_name',
        'exact_name',
        'max_price',
        'sort',
        'extreme',
        'include_unavailable',
        'requested_count',
      })) {
    return false;
  }
  return true;
}

void main() {
  group('Section 2.B — 4-Cell Context Wire Compatibility Matrix (v1 strict)', () {
    test(
      'Cell 1 & 2: Old Flutter <-> New Backend across all Wave 0-1 turns',
      () async {
        final h = realisticStagingHarness();
        final messages = [
          'Rekomendasikan makanan maksimal Rp15.000',
          'Yang kedua dari kantin mana?',
          'Ada yang lebih murah?',
          'Yang sushi aja', // fail-preserve retained context
          'Yang nasi aja', // refinement inheriting confirmed state
          'tanpa batas budget',
          'Apa perbedaan soto ayam dan soto medan?',
          'Dari mana asalnya?',
        ];
        var ctx = const AiConversationContext(null);
        for (final msg in messages) {
          final wireIn =
              jsonDecode(jsonEncode(ctx.toJson())) as Map<String, Object?>;
          // New Backend accepts strict v1 sent by Old Flutter.
          final parsedIn = readAiConversationContext({
            'conversation_context': wireIn,
          })!;
          final res = await h.service.chat(
            customer,
            message: msg,
            conversationContext: parsedIn,
          );
          final wireOut =
              jsonDecode(jsonEncode(res.conversationContext!.toJson()))
                  as Map<String, Object?>;
          // Old Flutter strict v1 parser MUST accept EVERY response emitted by New Backend!
          expect(
            oldFlutterStrictV1Accepts(wireOut),
            isTrue,
            reason:
                'Old Flutter strict v1 rejected backend output on "$msg": $wireOut',
          );
          ctx = AiConversationContext.fromJson(wireOut);
        }
      },
    );

    test(
      'Cell 3: New Flutter v1 envelope is 100% accepted by Old Backend strict schema',
      () {
        // Envelope generated with strict v1 keys only; any extra key or v:2 MUST fail closed.
        final validV1 = {
          'v': 1,
          'state': {
            'topic': 'catalog',
            'last_active_at_ms': DateTime.parse(
              fixedTime,
            ).millisecondsSinceEpoch,
            'safety_scope': false,
            'pending': 'scope',
            'mode': 'recommendation',
            'filters': {
              'keyword': '',
              'category': 'makanan',
              'stall_name': null,
              'exact_name': null,
              'max_price': 15000,
              'sort': 'price_asc',
              'extreme': false,
              'include_unavailable': false,
              'requested_count': null,
            },
            'preferences': ['meal_context'],
            'refs': [menuId(1), menuId(2)],
            'presented': 2,
            'focus': 2,
          },
        };
        expect(oldFlutterStrictV1Accepts(validV1), isTrue);
        expect(AiConversationContext.fromJson(validV1).toJson(), validV1);

        // Strict negative control: extra key in filters MUST still be rejected!
        final badExtraKey =
            jsonDecode(jsonEncode(validV1)) as Map<String, Object?>;
        ((badExtraKey['state'] as Map)['filters'] as Map)['working_max_price'] =
            11999;
        expect(oldFlutterStrictV1Accepts(badExtraKey), isFalse);
        expect(
          () => AiConversationContext.fromJson(badExtraKey),
          throwsFormatException,
        );
      },
    );
  });
}
