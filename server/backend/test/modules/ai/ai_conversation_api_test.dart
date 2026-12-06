import 'package:test/test.dart';
import 'package:kantin_cerdas_backend/src/modules/ai/domain/ai_conversation_context.dart';
import 'package:kantin_cerdas_backend/src/modules/ai/presentation/ai_request_parser.dart';
import 'support/structured_catalog_fixture.dart';

void main() {
  test(
    'absent context preserves legacy field set; explicit empty opts in',
    () async {
      final h = AiHarness(enabled: false);
      final legacy = await h.chat('Makanan termurah');
      final modern = await h.service.chat(
        customer,
        message: 'Makanan termurah',
        conversationContext: const AiConversationContext(null),
      );
      expect(legacy.toJson().containsKey('conversation_context'), isFalse);
      final json = modern.toJson();
      expect(json.remove('conversation_context'), isNotNull);
      expect(json, legacy.toJson());
      expect(
        readAiConversationContext({'message': 'Makanan termurah'}),
        isNull,
      );
      expect(
        readAiConversationContext({
          'conversation_context': {'v': 1, 'state': null},
        })!.state,
        isNull,
      );
      expect(
        () => readAiConversationContext({
          'conversation_context': {'v': 4, 'state': null},
        }),
        throwsA(isA<Exception>()),
      );
    },
  );
}
