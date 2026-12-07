import 'package:kantin_cerdas_backend/src/core/auth/auth_guard.dart';
import 'package:kantin_cerdas_backend/src/core/errors/api_exception.dart';
import 'package:kantin_cerdas_backend/src/core/http/api_response.dart';
import 'package:kantin_cerdas_backend/src/core/http/http_helpers.dart';
import 'package:kantin_cerdas_backend/src/modules/ai/application/ai_service.dart';
import 'package:kantin_cerdas_backend/src/modules/ai/domain/ai_errors.dart';
import 'package:kantin_cerdas_backend/src/modules/ai/presentation/ai_failure_mapper.dart';
import 'package:kantin_cerdas_backend/src/modules/ai/presentation/routes/ai_chat_routes.dart';
import 'package:kantin_cerdas_backend/src/modules/ai/presentation/routes/ai_conversation_routes.dart';
import 'package:kantin_cerdas_backend/src/modules/ai/presentation/routes/ai_route_context.dart';
import 'package:kantin_cerdas_backend/src/modules/ai/presentation/routes/ai_status_routes.dart';
import 'package:kantin_cerdas_backend/src/modules/auth/domain/auth_gateway.dart';
import 'package:kantin_cerdas_backend/src/modules/auth/domain/avatar_store.dart';
import 'package:shelf/shelf.dart';
import 'package:shelf_router/shelf_router.dart';

Handler buildAiHandler(
  AuthGateway auth, {
  required AvatarStore avatars,
  required AiService service,
}) {
  final router = Router(notFoundHandler: notFoundNoStoreResponse);
  final context = AiRouteContext(
    auth: auth,
    avatars: avatars,
    service: service,
  );

  registerAiStatusRoutes(router, context: context);
  registerAiChatRoutes(router, context: context);
  registerAiConversationRoutes(router, context: context);

  // Respons eksplisit 410 Gone untuk endpoint rekomendasi AI lama yang telah dihapus.
  Future<Response> removedRecommendationsHandler(Request request) async {
    await context.requireCustomerActor(request);
    throw const AiFailure(
      AiFailureCode.endpointRemoved,
      'Endpoint rekomendasi AI lama telah dihapus. Gunakan fitur Pencarian Kantin (/v1/catalog/search) atau Bow Wow (/v1/ai/chat).',
      'endpoint_removed',
      {
        'replacement_feature': 'catalog_search',
        'replacement_route': '/customer/search',
      },
    );
  }

  router.get('/recommendations', removedRecommendationsHandler);
  router.post('/recommendations', removedRecommendationsHandler);

  return (Request request) async {
    try {
      return await router.call(request);
    } on AiFailure catch (failure) {
      final error = aiFailureException(failure);
      return ApiResponse.error(
        statusCode: error.statusCode,
        code: error.code,
        message: error.message,
        reason: error.reason,
        details: error.details,
        headers: {...noStoreHeaders, ...error.headers},
      );
    } on ApiException catch (error) {
      return ApiResponse.error(
        statusCode: error.statusCode,
        code: error.code,
        message: error.message,
        reason: error.reason,
        details: error.details,
        headers: {...noStoreHeaders, ...error.headers},
      );
    } on AuthFailure catch (failure) {
      final error = authFailureException(failure);
      return ApiResponse.error(
        statusCode: error.statusCode,
        code: error.code,
        message: error.message,
        reason: error.reason,
        details: error.details,
        headers: {...noStoreHeaders, ...error.headers},
      );
    }
  };
}
