import 'package:flutter_test/flutter_test.dart';
import 'package:kantin_cerdas/features/ai/application/ai_conversation_session.dart';
import 'package:kantin_cerdas/features/ai/data/models/ai_conversation_context_dto.dart';

import 'ai_conversation_context_test.dart';

const _scopeA = (
  account: 'acct-a',
  environment: 'https://staging.example.invalid',
  role: 'customer',
  ownerViewingCustomer: false,
  epoch: 1,
);

void main() {
  group('Section 2.B — Flutter 4-Cell Compatibility & Confirmed-State Retention', () {
    test(
      'accepts backend fail-preserve retained context (0 deliveredIds, same refs/presented) and keeps scope isolation',
      () {
        final session = AiConversationSession();
        final ids = [testId(1), testId(2)];

        // Turn 1: backend delivers 2 verified cards.
        final c0 = session.capture(_scopeA);
        final g0 = session.generation;
        final t1Ctx = AiConversationContextDto.tryFromJson(
          catalogEnvelope(ids, presented: 2),
        )!;
        session.commit(
          scope: _scopeA,
          generation: g0,
          captured: c0,
          next: t1Ctx,
          messageId: 'ai-1',
          deliveredIds: ids,
        );
        expect(session.capture(_scopeA).refs, ids);

        // Turn 2: catalog_no_match returns 0 cards + retained confirmed context (strict v1).
        final c1 = session.capture(_scopeA);
        final g1 = session.generation;
        final retainedWire = catalogEnvelope(ids, presented: 2, focus: 2);
        (retainedWire['state'] as Map)['pending'] = 'scope';
        final retained = AiConversationContextDto.tryFromJson(retainedWire);
        expect(retained, isNotNull);

        session.commit(
          scope: _scopeA,
          generation: g1,
          captured: c1,
          next: retained,
          messageId: 'ai-2',
          deliveredIds: const [],
        );
        expect(session.capture(_scopeA).topic, AiConversationTopic.catalog);
        expect(session.capture(_scopeA).refs, ids);
        expect(session.capture(_scopeA).presented, 2);

        // No stale bleed across account, role, environment, or ownerViewingCustomer!
        for (final other in [
          (
            account: 'acct-b',
            environment: _scopeA.environment,
            role: _scopeA.role,
            ownerViewingCustomer: false,
            epoch: 1,
          ),
          (
            account: _scopeA.account,
            environment: 'https://prod.example.invalid',
            role: _scopeA.role,
            ownerViewingCustomer: false,
            epoch: 1,
          ),
          (
            account: _scopeA.account,
            environment: _scopeA.environment,
            role: 'owner',
            ownerViewingCustomer: false,
            epoch: 1,
          ),
          (
            account: _scopeA.account,
            environment: _scopeA.environment,
            role: _scopeA.role,
            ownerViewingCustomer: true,
            epoch: 1,
          ),
        ]) {
          final isolated = AiConversationSession();
          final s0 = isolated.capture(_scopeA);
          isolated.commit(
            scope: _scopeA,
            generation: isolated.generation,
            captured: s0,
            next: t1Ctx,
            messageId: 'ai-1',
            deliveredIds: ids,
          );
          expect(isolated.capture(other).topic, isNull);
        }
      },
    );

    test(
      'strict v1 client rejects unknown keys (proving v1 schema discipline)',
      () {
        final bad = catalogEnvelope([testId(1)], presented: 1);
        ((bad['state'] as Map)['filters'] as Map)['extra_field'] = true;
        expect(AiConversationContextDto.tryFromJson(bad), isNull);
      },
    );
  });
}
