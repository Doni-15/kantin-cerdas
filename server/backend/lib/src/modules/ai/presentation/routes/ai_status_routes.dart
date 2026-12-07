import 'package:kantin_cerdas_backend/src/core/http/api_response.dart';
import 'package:kantin_cerdas_backend/src/core/http/http_helpers.dart';
import 'package:kantin_cerdas_backend/src/modules/ai/presentation/routes/ai_route_context.dart';
import 'package:shelf/shelf.dart';
import 'package:shelf_router/shelf_router.dart';

void registerAiStatusRoutes(Router router, {required AiRouteContext context}) {
  // Status kesiapan Bow Wow read-only dan kuota token harian Asia/Jakarta tanpa mengekspos secret.
  router.get('/status', (Request request) async {
    final actor = await context.requireCustomerActor(request);
    final status = await context.service.getStatus(actor.id);
    return ApiResponse.success(data: status.toJson(), headers: noStoreHeaders);
  });
}
