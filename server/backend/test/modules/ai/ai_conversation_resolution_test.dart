import 'package:test/test.dart';
import 'package:kantin_cerdas_backend/src/modules/ai/domain/ai_conversation_context.dart';
import 'package:kantin_cerdas_backend/src/modules/ai/domain/ai_models.dart';
import 'support/structured_catalog_fixture.dart';

void main() {
  test(
    'five turns: order, fresh price, budget correction, switch, no quota',
    () async {
      final h = AiHarness(enabled: false);
      Future<AiChatResult> turn(String message, [AiConversationContext? ctx]) =>
          h.service.chat(
            customer,
            message: message,
            conversationContext: ctx ?? const AiConversationContext(null),
          );
      final a = await turn('Tampilkan 10 makanan termurah');
      final c = a.conversationContext!.state! as AiCatalogContext;
      expect(c.refs, a.recommendations.map((m) => m.id));
      expect(c.presented, lessThanOrEqualTo(5));
      final index = h.store.rows.indexWhere((r) => r.menu.id == c.refs.first);
      final old = h.store.rows[index].menu;
      h.store.rows[index] = FixtureRow(
        AiMenuRecommendation.fromJson({...old.toJson(), 'price': 12345}),
      );
      final b = await turn('Berapa harga nomor 1?', a.conversationContext);
      expect(b.reply, contains('12.345'));
      expect(h.store.verifiedIds.last, [old.id]);
      final d = await turn('Kalau yang tadi?', b.conversationContext);
      expect(d.reply, contains('12.345'));
      final e = await turn('budgetnya 8 ribu', d.conversationContext);
      expect(e.appliedMaxBudget, 8000);
      expect(e.recommendations.every((r) => r.price <= 8000), isTrue);
      final f = await turn('Apa itu rendang?', e.conversationContext);
      expect(f.recommendations, isEmpty);
      expect(h.store.reserveCalls, 0);
      expect(h.transport.recordedRequests, isEmpty);
    },
  );
  test(
    'hidden ordinal and archived reference cannot introduce facts',
    () async {
      final h = AiHarness(enabled: false);
      final a = await h.service.chat(
        customer,
        message: 'Tampilkan 10 makanan termurah',
        conversationContext: const AiConversationContext(null),
      );
      final c = a.conversationContext!.state! as AiCatalogContext;
      final hidden = await h.service.chat(
        customer,
        message: 'Harga nomor 6?',
        conversationContext: a.conversationContext,
      );
      expect(hidden.fallbackReason, 'clarification_required');
      expect(h.store.verifiedIds, isEmpty);
      final index = h.store.rows.indexWhere((r) => r.menu.id == c.refs.first);
      h.store.rows[index] = FixtureRow(
        h.store.rows[index].menu,
        archived: true,
      );
      final gone = await h.service.chat(
        customer,
        message: 'Harga nomor 1?',
        conversationContext: a.conversationContext,
      );
      expect(gone.fallbackReason, 'clarification_required');
      expect(h.store.verifiedIds.last, [c.refs.first]);
    },
  );
  test('local food safety and transaction precedence with context', () async {
    final h = AiHarness();
    final a = await h.service.chat(
      customer,
      message: 'Makanan termurah',
      conversationContext: const AiConversationContext(null),
    );
    final b = await h.service.chat(
      customer,
      message: 'Nomor 1 aman untuk alergi kacang?',
      conversationContext: a.conversationContext,
    );
    expect(b.hasUncertaintyNotice, isTrue);
    expect(b.recommendations, isEmpty);
    final c = await h.service.chat(
      customer,
      message: 'Pesankan nomor 1 sekarang',
      conversationContext: b.conversationContext,
    );
    expect(c.recommendations, isEmpty);
    expect(c.conversationContext!.state, isNull);
    expect(h.transport.recordedRequests, isEmpty);
    expect(h.store.reserveCalls, 0);
  });
}
