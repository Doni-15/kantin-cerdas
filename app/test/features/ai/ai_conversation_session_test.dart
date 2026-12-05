import 'package:flutter_test/flutter_test.dart';
import 'package:kantin_cerdas/features/ai/application/ai_conversation_session.dart';
import 'package:kantin_cerdas/features/ai/data/models/ai_conversation_context_dto.dart';
import 'ai_conversation_context_test.dart';

const scope = (
  account: 'a',
  environment: 'https://test.invalid',
  role: 'owner',
  ownerViewingCustomer: true,
  epoch: 1,
);

void main() {
  test('active topic expires, cold restart, scope and generation fences', () {
    var now = Duration.zero;
    final session = AiConversationSession(clock: () => now);
    final first = session.capture(scope), g = session.generation;
    final ids = [testId(1)];
    final next = AiConversationContextDto.tryFromJson(catalogEnvelope(ids))!;
    session.commit(
      scope: scope,
      generation: g,
      captured: first,
      next: next,
      messageId: 'a1',
      deliveredIds: ids,
    );
    expect(session.capture(scope).refs, ids);
    expect(AiConversationSession().capture(scope).topic, isNull);
    final switched = (
      account: 'b',
      environment: scope.environment,
      role: scope.role,
      ownerViewingCustomer: true,
      epoch: 1,
    );
    expect(session.capture(switched).topic, isNull);
    expect(session.accepts(scope, g), isFalse);
    session.commit(
      scope: scope,
      generation: g,
      captured: first,
      next: next,
      messageId: 'late',
      deliveredIds: ids,
    );
    expect(session.capture(switched).topic, isNull);
    final empty = session.capture(scope);
    session.commit(
      scope: scope,
      generation: session.generation,
      captured: empty,
      next: next,
      messageId: 'a2',
      deliveredIds: ids,
    );
    now = const Duration(minutes: 29);
    expect(session.capture(scope).refs, ids);
    now = const Duration(minutes: 30);
    expect(session.capture(scope).topic, isNull);
  });
  test(
    'same anchor may merge reveal during fact-only request; old cards cannot mutate next topic',
    () {
      final session = AiConversationSession();
      final ids = List.generate(10, testId);
      final first = session.capture(scope);
      final g = session.generation;
      final list = AiConversationContextDto.tryFromJson(
        catalogEnvelope(ids, presented: 5),
      )!;
      session.commit(
        scope: scope,
        generation: g,
        captured: first,
        next: list,
        messageId: 'anchor',
        deliveredIds: ids,
      );
      final captured = session.capture(scope);
      session.disclose(scope, 'other', 10);
      expect(session.capture(scope).presented, 5);
      session.disclose(scope, 'anchor', 10);
      session.commit(
        scope: scope,
        generation: g,
        captured: captured,
        next: list,
        messageId: 'fact',
        deliveredIds: [],
      );
      expect(session.capture(scope).presented, 10);
      final newIds = [testId(30)];
      final fresh = AiConversationContextDto.tryFromJson(
        catalogEnvelope(newIds),
      )!;
      session.commit(
        scope: scope,
        generation: g,
        captured: session.capture(scope),
        next: fresh,
        messageId: 'new',
        deliveredIds: newIds,
      );
      session.disclose(scope, 'anchor', 10);
      expect(session.capture(scope).refs, newIds);
      session.clear();
      expect(session.capture(scope).topic, isNull);
    },
  );
  test('mismatched response order is rejected', () {
    final session = AiConversationSession(), ids = [testId(1), testId(2)];
    final first = session.capture(scope);
    session.commit(
      scope: scope,
      generation: session.generation,
      captured: first,
      next: AiConversationContextDto.tryFromJson(
        catalogEnvelope(ids, presented: 2),
      ),
      messageId: 'a',
      deliveredIds: ids.reversed.toList(),
    );
    expect(session.capture(scope).topic, isNull);
  });
}
