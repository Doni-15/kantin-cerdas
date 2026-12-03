import 'package:kantin_cerdas_backend/src/core/http/api_response.dart';
import 'package:kantin_cerdas_backend/src/core/http/http_helpers.dart';
import 'package:kantin_cerdas_backend/src/modules/owner/presentation/owner_request_parser.dart';
import 'package:kantin_cerdas_backend/src/modules/owner/presentation/routes/owner_route_context.dart';
import 'package:shelf/shelf.dart';
import 'package:shelf_router/shelf_router.dart';

void registerOwnerCategoryRoutes(
    Router router, {
      required OwnerRouteContext context,
    }) {
  // GET /categories
  // Mengambil seluruh kategori milik kantin Owner.
  router.get('/categories', (Request request) async {
    final owner = await context.requireOwner(request);

    final categories = await context.service.listCategories(owner.id);

    return ApiResponse.success(
      data: {
        'items': categories,
      },
      headers: noStoreHeaders,
    );
  });

  // POST /categories
  // Membuat kategori baru.
  router.post('/categories', (Request request) async {
    final owner = await context.requireOwner(request);
    final body = await readOwnerJsonBody(request);

    final category = await context.service.createCategory(
      owner.id,
      name: readRequiredText(
        body,
        'name',
        maxLength: 60,
      ),
    );

    return ApiResponse.success(
      statusCode: 201,
      data: category,
      headers: noStoreHeaders,
    );
  });

  // PUT /categories/<id>
  // Mengubah nama kategori.
  router.put('/categories/<id>', (Request request, String id) async {
    final owner = await context.requireOwner(request);
    final categoryId = requireOwnerUuid(id);
    final body = await readOwnerJsonBody(request);

    final category = await context.service.renameCategory(
      owner.id,
      categoryId: categoryId,
      name: readRequiredText(
        body,
        'name',
        maxLength: 60,
      ),
    );

    return ApiResponse.success(
      data: category,
      headers: noStoreHeaders,
    );
  });

  // DELETE /categories/<id>
  // Menghapus kategori yang tidak memiliki menu aktif maupun arsip.
  router.delete('/categories/<id>', (Request request, String id) async {
    final owner = await context.requireOwner(request);
    final categoryId = requireOwnerUuid(id);

    await context.service.deleteCategory(
      owner.id,
      categoryId: categoryId,
    );

    return ApiResponse.success(
      data: null,
      headers: noStoreHeaders,
    );
  });
}
