import 'dart:convert';

import 'package:kantin_cerdas_backend/src/modules/ai/application/ai_service.dart';
import 'package:kantin_cerdas_backend/src/modules/ai/domain/ai_models.dart';
import 'package:kantin_cerdas_backend/src/modules/ai/domain/ai_provider.dart';
import 'package:kantin_cerdas_backend/src/modules/ai/domain/ai_provider_config.dart';
import 'package:kantin_cerdas_backend/src/modules/ai/presentation/ai_router.dart';
import 'package:kantin_cerdas_backend/src/modules/auth/domain/auth_gateway.dart';
import 'package:kantin_cerdas_backend/src/modules/auth/domain/avatar_store.dart';
import 'package:shelf/shelf.dart';
import 'package:test/test.dart';

import 'support/fake_bow_wow_stores.dart';

const _custId = '11111111-1111-4111-8111-111111111111';

class _ApiAuthGateway implements AuthGateway {
  @override
  Future<AuthAccount> account(String accessToken) async {
    if (accessToken == 'tok-customer') {
      return const AuthAccount(
        id: _custId,
        email: 'cust@campus.test',
        displayName: 'Mahasiswa Uji',
        role: AccountRole.customer,
      );
    }
    throw AuthFailure.invalidSession;
  }

  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}

class _ApiAvatarStore implements AvatarStore {
  @override
  Future<bool> exists(String accountId) async => true;

  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}

void main() {
  const enabledCfg = AiProviderConfig(
    enabled: true,
    apiKey: 'synthetic-api-key',
    baseUrl: 'https://generativelanguage.googleapis.com/v1beta',
    model: 'gemini-3.5-flash-lite',
    freeTierVerified: true,
    audiencePrivacyVerified: true,
    projectDailyTokenCap: 200000,
  );

  group('Bow Wow HTTP API Contract (/v1/ai/*)', () {
    test('GET /status returns Bow Wow v2 contract, token quota, and cache-control: no-store', () async {
      final handler = buildAiHandler(
        _ApiAuthGateway(),
        avatars: _ApiAvatarStore(),
        service: AiService(
          store: FakeBowWowStore(),
          retrievalStore: FakeBowWowRetrievalStore(),
          provider: ScriptedBowWowProvider(),
          config: enabledCfg,
        ),
      );

      final res = await handler(
        Request(
          'GET',
          Uri.parse('https://api.test/status'),
          headers: {'authorization': 'Bearer tok-customer'},
        ),
      );
      expect(res.statusCode, 200);
      expect(res.headers['cache-control'], 'no-store');
      final body = jsonDecode(await res.readAsString()) as Map;
      expect(body['success'], isTrue);
      final data = body['data'] as Map;
      expect(data['api_contract_version'], 2);
      expect(data['assistant_name'], 'Bow Wow');
      expect(data['provider_enabled'], isTrue);
      expect(data['provider_ready'], isTrue);
      expect(data['quota']['unit'], 'tokens');
      expect(data['quota']['daily_token_limit'], 4000);
      expect(data['quota']['remaining_tokens'], 4000);
    });

    test('POST /chat -> GET /conversations -> GET /conversations/:id/messages -> DELETE /conversations/:id end-to-end lifecycle', () async {
      final store = FakeBowWowStore();
      final retrieval = FakeBowWowRetrievalStore();
      final provider = ScriptedBowWowProvider(
        onCountTokens: (_) async => 25,
        onGenerateTurn: (_) async {
          const text =
              'Rekomendasi enak di Kantin Bu Ani: Nasi Goreng Kampung Rp15.000.\n'
              '<menu_cards>["${FakeBowWowRetrievalStore.menuNasiGorengId}"]</menu_cards>';
          return AiLlmTurnResponse(
            rawModelContent: AiLlmContent.modelText(text),
            visibleText: text,
            toolCalls: const [],
            usageMetadata: const AiProviderUsageMetadata(
              promptTokenCount: 400,
              candidatesTokenCount: 40,
              totalTokenCount: 440,
            ),
          );
        },
      );
      final handler = buildAiHandler(
        _ApiAuthGateway(),
        avatars: _ApiAvatarStore(),
        service: AiService(
          store: store,
          retrievalStore: retrieval,
          provider: provider,
          config: enabledCfg,
        ),
      );

      // 1. First chat turn creates conversation
      final chat1 = await handler(
        Request(
          'POST',
          Uri.parse('https://api.test/chat'),
          headers: {
            'authorization': 'Bearer tok-customer',
            'idempotency-key': 'e2e-turn-001',
            'content-type': 'application/json',
          },
          body: jsonEncode({'message': 'Cari makan siang enak'}),
        ),
      );
      expect(chat1.statusCode, 200);
      expect(chat1.headers['cache-control'], 'no-store');
      final chat1Data = (jsonDecode(await chat1.readAsString()) as Map)['data'] as Map;
      final convId = chat1Data['conversation_id'] as String;
      expect(chat1Data['assistant_name'], 'Bow Wow');
      expect(chat1Data['status'], 'ai_response');
      expect(chat1Data['turn_index'], 1);
      expect(chat1Data['idempotent_replay'], isFalse);
      expect(chat1Data['recommendations'], hasLength(1));
      expect(chat1Data['recommendations'][0]['name'], 'Nasi Goreng Kampung');
      expect(chat1Data['transaction_capabilities']['can_modify_cart'], isFalse);
      expect(chat1Data['transaction_capabilities']['can_checkout'], isFalse);
      expect(chat1Data['turn_usage']['billed_user_tokens'], 50);
      expect(chat1Data['quota']['remaining_tokens'], 3950);

      // 2. List conversations
      final listRes = await handler(
        Request(
          'GET',
          Uri.parse('https://api.test/conversations'),
          headers: {'authorization': 'Bearer tok-customer'},
        ),
      );
      expect(listRes.statusCode, 200);
      final convs = ((jsonDecode(await listRes.readAsString()) as Map)['data'] as Map)['conversations'] as List;
      expect(convs, hasLength(1));
      expect(convs.single['id'], convId);

      // 3. Get conversation messages
      final msgRes = await handler(
        Request(
          'GET',
          Uri.parse('https://api.test/conversations/$convId/messages'),
          headers: {'authorization': 'Bearer tok-customer'},
        ),
      );
      expect(msgRes.statusCode, 200);
      final msgs = ((jsonDecode(await msgRes.readAsString()) as Map)['data'] as Map)['messages'] as List;
      expect(msgs, hasLength(2));
      expect(msgs[0]['role'], 'user');
      expect(msgs[1]['role'], 'assistant');

      // 4. Delete conversation history (FINAL-004)
      final delRes = await handler(
        Request(
          'DELETE',
          Uri.parse('https://api.test/conversations/$convId'),
          headers: {'authorization': 'Bearer tok-customer'},
        ),
      );
      expect(delRes.statusCode, 200);
      final delData = (jsonDecode(await delRes.readAsString()) as Map)['data'] as Map;
      expect(delData['deleted'], isTrue);
      expect(delData['deleted_messages'], 2);
      expect(delData['scrubbed_snapshots'], 1);

      // 5. Replaying deleted conversation's settled key returns explicit 409 SETTLED_SNAPSHOT_UNAVAILABLE
      final replayAfterDel = await handler(
        Request(
          'POST',
          Uri.parse('https://api.test/chat'),
          headers: {
            'authorization': 'Bearer tok-customer',
            'idempotency-key': 'e2e-turn-001',
            'content-type': 'application/json',
          },
          body: jsonEncode({'message': 'Cari makan siang enak'}),
        ),
      );
      expect(replayAfterDel.statusCode, 409);
      expect(
        (jsonDecode(await replayAfterDel.readAsString()) as Map)['error']['code'],
        'SETTLED_SNAPSHOT_UNAVAILABLE',
      );
    });

    test('POST /chat returns 429 AI_QUOTA_EXHAUSTED with verified quota details when daily tokens are exhausted', () async {
      final store = FakeBowWowStore()..seedUserUsage(_custId, used: 4000);
      final handler = buildAiHandler(
        _ApiAuthGateway(),
        avatars: _ApiAvatarStore(),
        service: AiService(
          store: store,
          retrievalStore: FakeBowWowRetrievalStore(),
          provider: ScriptedBowWowProvider(),
          config: enabledCfg,
        ),
      );

      final res = await handler(
        Request(
          'POST',
          Uri.parse('https://api.test/chat'),
          headers: {
            'authorization': 'Bearer tok-customer',
            'idempotency-key': 'e2e-exhausted-001',
            'content-type': 'application/json',
          },
          body: jsonEncode({'message': 'Masih bisa tanya?'}),
        ),
      );
      expect(res.statusCode, 429);
      final err = (jsonDecode(await res.readAsString()) as Map)['error'] as Map;
      expect(err['code'], 'AI_QUOTA_EXHAUSTED');
      expect(err['details']['status'], 'quota_exhausted');
      expect(err['details']['quota']['remaining_tokens'], 0);
    });
  });
}
