import 'package:flutter_test/flutter_test.dart';
import 'package:kantin_cerdas/features/ai/data/models/ai_conversation_context_dto.dart';
import 'package:kantin_cerdas/features/ai/data/models/ai_models.dart';

String testId(int i) =>
    '10000000-0000-0000-0000-${i.toString().padLeft(12, '0')}';
Map<String, Object?> catalogEnvelope(
  List<String> refs, {
  int presented = 1,
  int? focus,
}) => {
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
      'max_price': 15000,
      'sort': 'price_asc',
      'extreme': false,
      'include_unavailable': false,
      'requested_count': null,
    },
    'preferences': [],
    'refs': refs,
    'presented': presented,
    'focus': focus,
  },
};

void main() {
  test('optional context: absent, empty, malformed and bounded', () {
    expect(AiChatResultDto.fromJson({}).conversationContext, isNull);
    expect(
      AiConversationContextDto.tryFromJson({'v': 1, 'state': null})!.topic,
      isNull,
    );
    expect(
      AiConversationContextDto.tryFromJson({'v': 2, 'state': null})!.version,
      2,
    );
    expect(
      AiConversationContextDto.tryFromJson({'v': 4, 'state': null}),
      isNull,
    );
    expect(
      AiConversationContextDto.tryFromJson(
        catalogEnvelope([testId(1), testId(1)]),
      ),
      isNull,
    );
    expect(
      AiConversationContextDto.tryFromJson(
        catalogEnvelope([testId(1)], focus: 2),
      ),
      isNull,
    );
    expect(
      AiConversationContextDto.tryFromJson(
        catalogEnvelope(List.generate(51, testId)),
      ),
      isNull,
    );
  });
  test('copy, order and monotonic disclosure', () {
    final ids = List.generate(10, testId);
    final d = AiConversationContextDto.tryFromJson(
      catalogEnvelope(ids, presented: 5),
    )!;
    ids.clear();
    expect(d.refs, hasLength(10));
    expect(d.disclose(10).disclose(2).presented, 10);
    expect(d.disclose(11).presented, 5);
    (d.toJson()['state'] as Map)['presented'] = 0;
    expect(d.presented, 5);
  });
}
