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

const _custA = '11111111-1111-4111-8111-111111111111';
const _custB = '22222222-2222-4222-8222-222222222222';

class _MultiConvAuthGateway implements AuthGateway {
  @override
  Future<AuthAccount> account(String accessToken) async {
    return switch (accessToken) {
      'tok-a' => const AuthAccount(
        id: _custA,
        email: 'a@campus.test',
        displayName: 'Mahasiswa A',
        role: AccountRole.customer,
      ),
      'tok-b' => const AuthAccount(
        id: _custB,
        email: 'b@campus.test',
        displayName: 'Mahasiswa B',
        role: AccountRole.customer,
      ),
      _ => throw AuthFailure.invalidSession,
    };
  }

  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}

class _AvatarStub implements AvatarStore {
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

  const disabledCfg = AiProviderConfig(
    enabled: false,
    apiKey: '',
    baseUrl: 'https://generativelanguage.googleapis.com/v1beta',
    model: 'gemini-3.5-flash-lite',
    freeTierVerified: false,
    audiencePrivacyVerified: false,
    projectDailyTokenCap: 0,
  );

  Future<Map<String, Object?>> decode(Response res) async =>
      Map<String, Object?>.from(jsonDecode(await res.readAsString()) as Map);

  group('Bow Wow Multi-Conversation HTTP API & Authorization', () {
    test(
      'CHAT-004/007/009/010/014/015/032 + Decision 1/3: multi-conv pagination, complete title search, Unicode rename preserving updated_at, invalid title rejection',
      () async {
        var now = DateTime.utc(2026, 12, 7, 5, 0);
        final store = FakeBowWowStore();
        final provider = ScriptedBowWowProvider(
          onCountTokens: (_) async => 15,
          onGenerateTurn: (req) async {
            final lastText = req.contents.last.parts.first['text'] as String;
            final histLen = req.contents.length;
            return AiLlmTurnResponse(
              rawModelContent: AiLlmContent.modelText(
                'Balasan ($histLen): $lastText',
              ),
              visibleText: 'Balasan ($histLen): $lastText',
              toolCalls: const [],
              usageMetadata: const AiProviderUsageMetadata(
                promptTokenCount: 100,
                candidatesTokenCount: 20,
                totalTokenCount: 120,
              ),
            );
          },
        );
        final handler = buildAiHandler(
          _MultiConvAuthGateway(),
          avatars: _AvatarStub(),
          service: AiService(
            store: store,
            retrievalStore: FakeBowWowRetrievalStore(),
            provider: provider,
            config: enabledCfg,
            clock: () => now,
          ),
        );

        Future<String> sendChat(
          String token,
          String key,
          String msg, {
          String? convId,
        }) async {
          final res = await handler(
            Request(
              'POST',
              Uri.parse('https://api.test/chat'),
              headers: {
                'authorization': 'Bearer $token',
                'idempotency-key': key,
                'content-type': 'application/json',
              },
              body: jsonEncode({
                'message': msg,
                'conversation_id': ?convId,
              }),
            ),
          );
          expect(res.statusCode, 200);
          final body = await decode(res);
          return (body['data'] as Map)['conversation_id'] as String;
        }

        // Buat 3 percakapan independen dengan timestamp berurutan.
        final convA = await sendChat(
          'tok-a',
          'idem-conv-a-1',
          'Makan siang rendah kalori Rp20.000',
        );
        now = now.add(const Duration(minutes: 10));
        final convB = await sendChat(
          'tok-a',
          'idem-conv-b-1',
          'Minuman segar bawah Rp10.000',
        );
        now = now.add(const Duration(minutes: 10));
        final convC = await sendChat(
          'tok-a',
          'idem-conv-c-1',
          'Kantin blok A yang buka',
        );

        // Verifikasi isolasi konteks (CHAT-007): lanjutan pada Conv A hanya memuat riwayat Conv A.
        now = now.add(const Duration(minutes: 5));
        await sendChat(
          'tok-a',
          'idem-conv-a-2',
          'Yang tanpa gorengan ya',
          convId: convA,
        );
        expect(provider.turnRequests.last.contents, hasLength(3));
        expect(
          provider.turnRequests.last.contents.first.parts.first['text'],
          contains('rendah kalori'),
        );

        // Daftar limit=2 -> aktivitas terbaru adalah Conv A, diikuti Conv C (CHAT-015).
        final p1Res = await handler(
          Request(
            'GET',
            Uri.parse('https://api.test/conversations?limit=2'),
            headers: {'authorization': 'Bearer tok-a'},
          ),
        );
        expect(p1Res.statusCode, 200);
        final p1Data = (await decode(p1Res))['data'] as Map;
        expect(p1Data['has_more'], isTrue);
        expect(p1Data['total_count'], 3);
        final p1Convs = p1Data['conversations'] as List;
        expect(p1Convs.map((e) => (e as Map)['id']).toList(), [convA, convC]);

        // Ambil halaman 2 menggunakan keyset cursor -> Conv B (CHAT-032).
        final cursor = p1Data['next_cursor'] as Map;
        final p2Res = await handler(
          Request(
            'GET',
            Uri.parse(
              'https://api.test/conversations?limit=2'
              '&before_updated_at=${Uri.encodeQueryComponent(cursor['updated_at'] as String)}'
              '&before_id=${cursor['id']}',
            ),
            headers: {'authorization': 'Bearer tok-a'},
          ),
        );
        expect(p2Res.statusCode, 200);
        final p2Data = (await decode(p2Res))['data'] as Map;
        expect(p2Data['has_more'], isFalse);
        expect(
          (p2Data['conversations'] as List).map((e) => (e as Map)['id']),
          [convB],
        );

        // Pencarian judul lengkap lintas seluruh halaman menemukan Conv B dari halaman 2 (CHAT-014, CHAT-032).
        final searchRes = await handler(
          Request(
            'GET',
            Uri.parse('https://api.test/conversations?limit=1&q=minuman'),
            headers: {'authorization': 'Bearer tok-a'},
          ),
        );
        expect(searchRes.statusCode, 200);
        final searchData = (await decode(searchRes))['data'] as Map;
        expect(searchData['total_count'], 1);
        expect((searchData['conversations'] as List).single['id'], convB);
        final convBOriginalUpdatedAt =
            (searchData['conversations'] as List).single['updated_at'] as String;

        // Nol panggilan provider untuk list, pencarian, dan ubah judul.
        final turnsBeforeMetadataOps = provider.turnRequests.length;
        final usageBeforeMetadataOps = store.userUsageFor(_custA, now: now).used;

        // Ubah judul Conv B tepat 80 Unicode code points (emoji dihitung 1 code point) (CHAT-009).
        now = now.add(const Duration(hours: 2));
        final unicodeTitle80 = '🥤 ${'a' * 78}';
        expect(unicodeTitle80.runes.length, 80);
        final renameRes = await handler(
          Request(
            'PATCH',
            Uri.parse('https://api.test/conversations/$convB'),
            headers: {
              'authorization': 'Bearer tok-a',
              'content-type': 'application/json',
            },
            body: jsonEncode({'title': '  $unicodeTitle80  '}),
          ),
        );
        expect(renameRes.statusCode, 200);
        expect(renameRes.headers['cache-control'], 'no-store');
        final renameData = (await decode(renameRes))['data'] as Map;
        expect((renameData['conversation'] as Map)['title'], unicodeTitle80);
        expect(
          (renameData['conversation'] as Map)['updated_at'],
          convBOriginalUpdatedAt,
        );

        // Pastikan Conv B tetap di urutan bawah (ubah judul tidak menggeser urutan aktivitas).
        final afterRenameList = await handler(
          Request(
            'GET',
            Uri.parse('https://api.test/conversations?limit=10'),
            headers: {'authorization': 'Bearer tok-a'},
          ),
        );
        final afterIds =
            (((await decode(afterRenameList))['data'] as Map)['conversations']
                    as List)
                .map((e) => (e as Map)['id'])
                .toList();
        expect(afterIds, [convA, convC, convB]);

        // Tolak judul tidak valid (CHAT-010): kosong, spasi saja, >80 code points, baris baru.
        for (final badTitle in ['', '   ', '🍜' * 81, 'Baris\nBaru']) {
          final badRes = await handler(
            Request(
              'PATCH',
              Uri.parse('https://api.test/conversations/$convB'),
              headers: {
                'authorization': 'Bearer tok-a',
                'content-type': 'application/json',
              },
              body: jsonEncode({'title': badTitle}),
            ),
          );
          expect(badRes.statusCode, 400);
          expect(
            ((await decode(badRes))['error'] as Map)['code'],
            'INVALID_INPUT',
          );
        }

        // Nol turn provider dan nol pengurangan token untuk list, pencarian, dan ubah judul.
        expect(provider.turnRequests.length, turnsBeforeMetadataOps);
        expect(store.userUsageFor(_custA, now: now).used, usageBeforeMetadataOps);
      },
    );

    test(
      'MC-001: exact message pagination across odd page limits returns all messages chronologically with zero skips/duplicates and expires_at',
      () async {
        var now = DateTime.utc(2026, 12, 7, 5, 0);
        final store = FakeBowWowStore();
        final provider = ScriptedBowWowProvider(onCountTokens: (_) async => 10);
        final handler = buildAiHandler(
          _MultiConvAuthGateway(),
          avatars: _AvatarStub(),
          service: AiService(
            store: store,
            retrievalStore: FakeBowWowRetrievalStore(),
            provider: provider,
            config: enabledCfg,
            clock: () => now,
          ),
        );

        String? convId;
        for (var i = 1; i <= 3; i++) {
          now = now.add(const Duration(minutes: 1));
          final res = await handler(
            Request(
              'POST',
              Uri.parse('https://api.test/chat'),
              headers: {
                'authorization': 'Bearer tok-a',
                'idempotency-key': 'mc001-turn-$i',
                'content-type': 'application/json',
              },
              body: jsonEncode({
                'message': 'Pesan $i',
                'conversation_id': ?convId,
              }),
            ),
          );
          expect(res.statusCode, 200);
          convId = ((await decode(res))['data'] as Map)['conversation_id']
              as String;
        }

        // Ambil 3 pesan terbaru (limit ganjil dari total 6 pesan).
        final page1Res = await handler(
          Request(
            'GET',
            Uri.parse('https://api.test/conversations/$convId/messages?limit=3'),
            headers: {'authorization': 'Bearer tok-a'},
          ),
        );
        expect(page1Res.statusCode, 200);
        final p1 = (await decode(page1Res))['data'] as Map;
        expect(p1['has_more'], isTrue);
        final p1Msgs = (p1['messages'] as List).cast<Map>();
        expect(p1Msgs, hasLength(3));
        expect(p1Msgs.first['expires_at'], isNotNull);
        final next = p1['next_cursor'] as Map;

        // Ambil sisa 3 pesan lebih lama menggunakan tuple cursor.
        final page2Res = await handler(
          Request(
            'GET',
            Uri.parse(
              'https://api.test/conversations/$convId/messages?limit=3'
              '&before_turn_index=${next['before_turn_index']}'
              '&before_role=${next['before_role']}'
              '&before_id=${next['before_id']}',
            ),
            headers: {'authorization': 'Bearer tok-a'},
          ),
        );
        expect(page2Res.statusCode, 200);
        final p2 = (await decode(page2Res))['data'] as Map;
        expect(p2['has_more'], isFalse);
        final p2Msgs = (p2['messages'] as List).cast<Map>();
        expect(p2Msgs, hasLength(3));

        // Gabungan pesan lama + baru menghasilkan tepat 6 pesan unik [(1,u),(1,a),(2,u),(2,a),(3,u),(3,a)].
        final combined = [...p2Msgs, ...p1Msgs];
        expect(combined.map((m) => m['id']).toSet(), hasLength(6));
        expect(
          combined.map((m) => '${m['turn_index']}:${m['role']}').toList(),
          ['1:user', '1:assistant', '2:user', '2:assistant', '3:user', '3:assistant'],
        );
      },
    );

    test(
      'CHAT-019/020/021 + CHAT-028/029 + Section 5: cross-user isolation, unavailable/exhausted management access, and expired/deleted direct API rejection',
      () async {
        var now = DateTime.utc(2026, 12, 7, 5, 0);
        final store = FakeBowWowStore();
        final provider = ScriptedBowWowProvider(onCountTokens: (_) async => 15);
        final activeHandler = buildAiHandler(
          _MultiConvAuthGateway(),
          avatars: _AvatarStub(),
          service: AiService(
            store: store,
            retrievalStore: FakeBowWowRetrievalStore(),
            provider: provider,
            config: enabledCfg,
            clock: () => now,
          ),
        );

        final createRes = await activeHandler(
          Request(
            'POST',
            Uri.parse('https://api.test/chat'),
            headers: {
              'authorization': 'Bearer tok-a',
              'idempotency-key': 'sec-conv-001',
              'content-type': 'application/json',
            },
            body: jsonEncode({'message': 'Menu sarapan pagi'}),
          ),
        );
        final convId =
            ((await decode(createRes))['data'] as Map)['conversation_id']
                as String;

        // Akses baca, ubah judul, atau hapus lintas pengguna tanpa izin ditolak 404 (CHAT-019/020/021).
        final unauthMsgs = await activeHandler(
          Request(
            'GET',
            Uri.parse('https://api.test/conversations/$convId/messages'),
            headers: {'authorization': 'Bearer tok-b'},
          ),
        );
        expect(unauthMsgs.statusCode, 404);

        final unauthRename = await activeHandler(
          Request(
            'PATCH',
            Uri.parse('https://api.test/conversations/$convId'),
            headers: {
              'authorization': 'Bearer tok-b',
              'content-type': 'application/json',
            },
            body: jsonEncode({'title': 'Hack'}),
          ),
        );
        expect(unauthRename.statusCode, 404);

        final unauthDel = await activeHandler(
          Request(
            'DELETE',
            Uri.parse('https://api.test/conversations/$convId'),
            headers: {'authorization': 'Bearer tok-b'},
          ),
        );
        expect(unauthDel.statusCode, 404);

        // Provider nonaktif dan kuota habis -> list, baca, cari, dan ubah judul tetap berfungsi (CHAT-028, CHAT-029).
        store.seedUserUsage(_custA, used: 4000, now: now);
        final disabledHandler = buildAiHandler(
          _MultiConvAuthGateway(),
          avatars: _AvatarStub(),
          service: AiService(
            store: store,
            retrievalStore: FakeBowWowRetrievalStore(),
            provider: ScriptedBowWowProvider(
              activation: const AiActivationCheck(
                isValid: false,
                reasonCode: 'provider_disabled',
                message: 'Nonaktif',
              ),
            ),
            config: disabledCfg,
            clock: () => now,
          ),
        );

        expect(
          (await disabledHandler(
            Request(
              'GET',
              Uri.parse('https://api.test/conversations?q=sarapan'),
              headers: {'authorization': 'Bearer tok-a'},
            ),
          ))
              .statusCode,
          200,
        );
        expect(
          (await disabledHandler(
            Request(
              'GET',
              Uri.parse('https://api.test/conversations/$convId/messages'),
              headers: {'authorization': 'Bearer tok-a'},
            ),
          ))
              .statusCode,
          200,
        );
        expect(
          (await disabledHandler(
            Request(
              'PATCH',
              Uri.parse('https://api.test/conversations/$convId'),
              headers: {
                'authorization': 'Bearer tok-a',
                'content-type': 'application/json',
              },
              body: jsonEncode({'title': 'Sarapan Kampus'}),
            ),
          ))
              .statusCode,
          200,
        );

        // Setelah 31 hari -> percakapan kedaluwarsa tidak dapat didaftar, dibuka, diubah judul, atau dilanjutkan via POST /chat (CHAT-030).
        now = now.add(const Duration(days: 31));
        final expiredList = await activeHandler(
          Request(
            'GET',
            Uri.parse('https://api.test/conversations'),
            headers: {'authorization': 'Bearer tok-a'},
          ),
        );
        expect(
          (((await decode(expiredList))['data'] as Map)['conversations'] as List),
          isEmpty,
        );

        final expiredOpen = await activeHandler(
          Request(
            'GET',
            Uri.parse('https://api.test/conversations/$convId/messages'),
            headers: {'authorization': 'Bearer tok-a'},
          ),
        );
        expect(expiredOpen.statusCode, 404);

        final expiredRename = await activeHandler(
          Request(
            'PATCH',
            Uri.parse('https://api.test/conversations/$convId'),
            headers: {
              'authorization': 'Bearer tok-a',
              'content-type': 'application/json',
            },
            body: jsonEncode({'title': 'Coba hidupkan'}),
          ),
        );
        expect(expiredRename.statusCode, 404);

        final expiredContinue = await activeHandler(
          Request(
            'POST',
            Uri.parse('https://api.test/chat'),
            headers: {
              'authorization': 'Bearer tok-a',
              'idempotency-key': 'sec-expired-cont-1',
              'content-type': 'application/json',
            },
            body: jsonEncode({
              'message': 'Lanjut chat lama',
              'conversation_id': convId,
            }),
          ),
        );
        expect(expiredContinue.statusCode, 404);
        expect(
          ((await decode(expiredContinue))['error'] as Map)['reason'],
          'conversation_expired',
        );
      },
    );
  });
}
