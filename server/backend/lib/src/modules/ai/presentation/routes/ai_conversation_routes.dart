import 'package:kantin_cerdas_backend/src/core/http/api_response.dart';
import 'package:kantin_cerdas_backend/src/core/http/http_helpers.dart';
import 'package:kantin_cerdas_backend/src/modules/ai/presentation/ai_request_parser.dart';
import 'package:kantin_cerdas_backend/src/modules/ai/presentation/routes/ai_route_context.dart';
import 'package:shelf/shelf.dart';
import 'package:shelf_router/shelf_router.dart';

void registerAiConversationRoutes(
  Router router, {
  required AiRouteContext context,
}) {
  router.get('/conversations', (Request request) async {
    final actor = await context.requireCustomerActor(request);
    final limit = readAiQueryInt(
      request,
      'limit',
      defaultValue: 20,
      min: 1,
      max: 50,
    );
    final search = readAiOptionalSearchQuery(request);
    final cursor = readAiOptionalConversationCursor(request);
    final page = await context.service.listConversations(
      actor.id,
      search: search,
      limit: limit,
      beforeUpdatedAt: cursor.beforeUpdatedAt,
      beforeId: cursor.beforeId,
    );
    return ApiResponse.success(data: page.toJson(), headers: noStoreHeaders);
  });

  router.get('/conversations/<id>/messages', (
    Request request,
    String id,
  ) async {
    final actor = await context.requireCustomerActor(request);
    final conversationId = readAiUuidPathParam(id);
    final limit = readAiQueryInt(
      request,
      'limit',
      defaultValue: 40,
      min: 1,
      max: 100,
    );
    final cursor = readAiOptionalMessageCursor(request);
    final page = await context.service.getConversationMessages(
      actor.id,
      conversationId,
      limit: limit,
      beforeTurnIndex: cursor.beforeTurnIndex,
      beforeRole: cursor.beforeRole,
      beforeId: cursor.beforeId,
    );
    return ApiResponse.success(data: page.toJson(), headers: noStoreHeaders);
  });

  router.patch('/conversations/<id>', (Request request, String id) async {
    final actor = await context.requireCustomerActor(request);
    final conversationId = readAiUuidPathParam(id);
    final body = await readAiJsonBody(request, maxBytes: 4 * 1024);
    final title = readAiConversationTitle(body);
    final updated = await context.service.renameConversation(
      actor.id,
      conversationId,
      title: title,
    );
    return ApiResponse.success(
      data: {'conversation': updated.toJson()},
      headers: noStoreHeaders,
    );
  });

  router.delete('/conversations/<id>', (Request request, String id) async {
    final actor = await context.requireCustomerActor(request);
    final conversationId = readAiUuidPathParam(id);
    final result = await context.service.deleteConversationHistory(
      actor.id,
      conversationId,
    );
    return ApiResponse.success(
      data: {
        'deleted': result.deleted,
        'conversation_id': result.conversationId,
        'deleted_messages': result.deletedMessages,
        'scrubbed_snapshots': result.scrubbedSnapshots,
      },
      headers: noStoreHeaders,
    );
  });
}
