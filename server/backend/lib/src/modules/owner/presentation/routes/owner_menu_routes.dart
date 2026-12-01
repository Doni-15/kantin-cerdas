import 'package:kantin_cerdas_backend/src/core/errors/owner_errors.dart';
import 'package:kantin_cerdas_backend/src/core/http/api_response.dart';
import 'package:kantin_cerdas_backend/src/core/http/http_helpers.dart';
import 'package:kantin_cerdas_backend/src/modules/owner/presentation/owner_request_parser.dart';
import 'package:kantin_cerdas_backend/src/modules/owner/presentation/routes/owner_route_context.dart';
import 'package:shelf/shelf.dart';
import 'package:shelf_router/shelf_router.dart';

void registerOwnerMenuRoutes(
    Router router, {
      required OwnerRouteContext context,
    }) {
  // GET /menus
  // Mengambil daftar menu dengan filter arsip dan pencarian.
  router.get('/menus', (Request request) async {
    final owner = await context.requireOwner(request);
    final params = request.url.queryParameters;

    final archivedValue = params['archived'];
    final bool? archived;

    if (archivedValue == null) {
      archived = null;
    } else if (archivedValue.toLowerCase() == 'true') {
      archived = true;
    } else if (archivedValue.toLowerCase() == 'false') {
      archived = false;
    } else {
      throw const OwnerFailure(OwnerFailureCode.invalidInput);
    }

    final query = _readQueryText(
      params['q'] ?? '',
      maxLength: 120,
    );

    final items = await context.service.listMenus(
      owner.id,
      archived: archived,
      query: query,
    );

    return ApiResponse.success(
      data: {'items': items},
      headers: noStoreHeaders,
    );
  });

  // POST /menus
  // Membuat menu baru.
  router.post('/menus', (Request request) async {
    final owner = await context.requireOwner(request);
    final body = await readOwnerJsonBody(request);

    return ApiResponse.success(
      statusCode: 201,
      data: await context.service.createMenu(
        owner.id,
        name: readRequiredText(
          body,
          'name',
          maxLength: 120,
        ),
        categoryId: requireOwnerUuid(
          readRequiredText(
            body,
            'category_id',
            maxLength: 36,
          ),
        ),
        price: readIntField(
          body,
          'price',
          min: 1,
          max: 100000000,
        ),
        isAvailable: readBoolField(
          body,
          'is_available',
          defaultValue: true,
        ),
        description: readOptionalText(
          body,
          'description',
          maxLength: 2000,
        ),
      ),
      headers: noStoreHeaders,
    );
  });

  // PUT /menus/<id>
  // Memperbarui informasi menu.
  router.put('/menus/<id>', (Request request, String id) async {
    final owner = await context.requireOwner(request);
    final menuId = requireOwnerUuid(id);
    final body = await readOwnerJsonBody(request);

    return ApiResponse.success(
      data: await context.service.updateMenu(
        owner.id,
        menuId: menuId,
        name: readRequiredText(
          body,
          'name',
          maxLength: 120,
        ),
        categoryId: requireOwnerUuid(
          readRequiredText(
            body,
            'category_id',
            maxLength: 36,
          ),
        ),
        price: readIntField(
          body,
          'price',
          min: 1,
          max: 100000000,
        ),
        isAvailable: readBoolField(
          body,
          'is_available',
          defaultValue: true,
        ),
        description: readOptionalText(
          body,
          'description',
          maxLength: 2000,
        ),
      ),
      headers: noStoreHeaders,
    );
  });

  // PUT /menus/<id>/availability
  // Mengubah status ketersediaan menu.
  router.put(
    '/menus/<id>/availability',
        (Request request, String id) async {
      final owner = await context.requireOwner(request);
      final menuId = requireOwnerUuid(id);
      final body = await readOwnerJsonBody(request);

      return ApiResponse.success(
        data: await context.service.setMenuAvailability(
          owner.id,
          menuId: menuId,
          isAvailable: readBoolField(
            body,
            'is_available',
          ),
        ),
        headers: noStoreHeaders,
      );
    },
  );

  // POST /menus/<id>/archive
  // Mengarsipkan menu tanpa menghapus permanen.
  router.post('/menus/<id>/archive', (Request request, String id) async {
    final owner = await context.requireOwner(request);

    return ApiResponse.success(
      data: await context.service.archiveMenu(
        owner.id,
        menuId: requireOwnerUuid(id),
      ),
      headers: noStoreHeaders,
    );
  });

  // POST /menus/<id>/restore
  // Memulihkan menu yang sebelumnya diarsipkan.
  router.post('/menus/<id>/restore', (Request request, String id) async {
    final owner = await context.requireOwner(request);

    return ApiResponse.success(
      data: await context.service.restoreMenu(
        owner.id,
        menuId: requireOwnerUuid(id),
      ),
      headers: noStoreHeaders,
    );
  });
}

/// Memvalidasi parameter pencarian menu.
String _readQueryText(
    String value, {
      required int maxLength,
    }) {
  final trimmed = value.trim();

  if (trimmed.runes.length > maxLength ||
      hasStrictControlChars(trimmed)) {
    throw const OwnerFailure(OwnerFailureCode.invalidInput);
  }

  return trimmed;
}
