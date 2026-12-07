import 'package:kantin_cerdas_backend/src/core/http/api_response.dart';
import 'package:kantin_cerdas_backend/src/core/http/http_helpers.dart';
import 'package:kantin_cerdas_backend/src/core/middleware/request_id_middleware.dart';
import 'package:kantin_cerdas_backend/src/modules/ai/presentation/ai_request_parser.dart';
import 'package:kantin_cerdas_backend/src/modules/ai/presentation/routes/ai_route_context.dart';
import 'package:shelf/shelf.dart';
import 'package:shelf_router/shelf_router.dart';

void registerAiChatRoutes(Router router, {required AiRouteContext context}) {
  // Endpoint percakapan LLM-first Bow Wow:
  // AuthN/AuthZ -> validasi & header wajib Idempotency-Key -> orkestrasi layanan.
  router.post('/chat', (Request request) async {
    final actor = await context.requireCustomerActor(request);
    final body = await readAiJsonBody(request);
    final idempotencyKey = readAiIdempotencyKey(request, body);
    rejectLegacyOrTamperedChatFields(body);
    final message = readAiMessageText(body);
    final conversationId = readAiOptionalConversationId(body);
    final requestId = requestIdFromContext(request);
    final result = await context.service.chat(
      actor.id,
      message: message,
      idempotencyKey: idempotencyKey,
      conversationId: conversationId,
      requestId: requestId,
    );
    return ApiResponse.success(data: result.toJson(), headers: noStoreHeaders);
  });
}
