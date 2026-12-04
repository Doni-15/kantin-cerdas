import 'dart:convert';

import 'package:test/test.dart';

import 'support/structured_catalog_fixture.dart';

void main() {
  test('W0-R01 most expensive intent returns global winner', () async {
    final h = AiHarness(enabled: false);
    final result = await h.chat('makanan yang paling mahal');
    // Desired invariant, not the current empty keyword-search behavior.
    expect(result.recommendations.any((m) => m.price == 90000), isTrue,
        reason: 'W1-INVARIANT-R01 global maximum missing');
  });

  test('W0-R02 cheapest intent returns global winner', () async {
    final h = AiHarness(enabled: false);
    final result = await h.chat('makanan paling murah');
    expect(result.recommendations.any((m) => m.price == 5000), isTrue,
        reason: 'W1-INVARIANT-R02 global minimum missing');
  });

  test('W0-R03 strict budget excludes exactly equal price', () async {
    final h = AiHarness(enabled: false);
    final result = await h.chat('boundary di bawah 20000');
    expect(result.recommendations.map((m) => m.price).toList(), [19999],
        reason: 'W1-INVARIANT-R03 equality leaks across strict budget');
  });

  test('W0-R04 exact price intent never reserves or dispatches provider', () async {
    final h = AiHarness();
    final result = await h.chat('makanan yang paling mahal');
    expect([h.store.reserveCalls, h.transport.recordedRequests.length, result.quota.usedToday],
        [0,0,0], reason: 'W1-INVARIANT-R04 deterministic request consumed provider slot');
  });

  test('W0-R05 Owner synthetic personal information never leaves in payload', () async {
    final h = AiHarness(malicious: true);
    await h.chat('menu');
    final forwarded = h.transport.recordedRequests.any(
        (r) => jsonEncode(r.body).contains(syntheticEmail));
    expect(forwarded, isFalse, reason: 'W1-INVARIANT-R05 Owner synthetic PII forwarded');
  });

  test('W0-R06 provider output constrained to actual sent candidate IDs', () async {
    // Valid eligible ID from the full dataset but not from first 16 sent.
    final h = AiHarness(malicious: true, respond: (_, _, _) => fakeGeminiReply([menuId(395)]));
    final result = await h.chat('menu');
    final sent = (userContext(h.transport.recordedRequests.single.body)['catalog_candidates'] as List)
        .map((r) => (r as Map)['id']).toSet();
    expect(sent.contains(menuId(395)), isFalse);
    expect(result.recommendations.every((r) => sent.contains(r.id)), isTrue,
        reason: 'W1-INVARIANT-R06 returned eligible but unsent ID');
  });

  test('W0-R07 matching keywords must not limit rank to first page', () async {
    final h = AiHarness(enabled: false);
    final result = await h.chat('makanan berat paling mahal');
    // All fixture rows match "berat"; global winner was outside first page.
    expect(result.recommendations.any((m) => m.price == 90000), isTrue,
        reason: 'W1-INVARIANT-R07 ranking constrained by legacy limited keyword search');
  });
}
