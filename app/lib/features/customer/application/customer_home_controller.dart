import 'package:flutter_riverpod/flutter_riverpod.dart';

import 'package:kantin_cerdas/core/network/kc_api_exception.dart';
import 'package:kantin_cerdas/core/session/kc_session_epoch.dart';
import 'package:kantin_cerdas/features/auth/application/auth_session_access.dart';
import 'package:kantin_cerdas/features/customer/application/customer_state.dart';
import 'package:kantin_cerdas/features/customer/data/repositories/customer_repository.dart';

class CustomerHomeController extends Notifier<CustomerHomeState> {
  DateTime? _lastLoadedAt;

  // Menyimpan request yang sedang berjalan agar tidak terjadi
  // request berulang untuk sesi dan akun yang sama.
  Future<void>? _loadStallsInFlight;
  String? _loadStallsToken;
  int? _loadStallsSessionEpoch;

  @override
  CustomerHomeState build() {
    _lastLoadedAt = null;
    _loadStallsInFlight = null;
    _loadStallsToken = null;
    _loadStallsSessionEpoch = null;

    return const CustomerHomeState();
  }

  CustomerRepository get _repo => ref.read(customerRepositoryProvider);

  void setFilter(CustomerStallFilter filter) {
    state = state.copyWith(filter: filter);
  }

  Future<void> ensureLoaded({
    Duration staleAfter = const Duration(seconds: 60),
    String? bearerToken,
  }) async {
    final loadedAt = _lastLoadedAt;

    if (loadedAt != null &&
        state.hasLoaded &&
        state.errorMessage == null &&
        DateTime.now().difference(loadedAt) < staleAfter) {
      return;
    }

    await loadStalls(bearerToken: bearerToken);
  }

  Future<void> loadStalls({String? bearerToken}) {
    final epoch = ref.read(kcSessionEpochProvider);

    if (epoch.isTerminating) {
      return Future<void>.value();
    }

    final token = bearerToken ?? readAuthBearer(ref);

    if (token == null || token.isEmpty) {
      return Future<void>.value();
    }

    final capturedEpoch = epoch.current;

    // Gunakan request yang sedang berjalan jika akun dan sesi sama.
    final existingRequest = _loadStallsInFlight;

    if (existingRequest != null &&
        _loadStallsToken == token &&
        _loadStallsSessionEpoch == capturedEpoch) {
      return existingRequest;
    }

    final request = _performLoadStalls(
      token: token,
      capturedEpoch: capturedEpoch,
    );

    _loadStallsInFlight = request;
    _loadStallsToken = token;
    _loadStallsSessionEpoch = capturedEpoch;

    return request.whenComplete(() {
      // Jangan menghapus request baru apabila sesi sudah berubah.
      if (identical(_loadStallsInFlight, request)) {
        _loadStallsInFlight = null;
        _loadStallsToken = null;
        _loadStallsSessionEpoch = null;
      }
    });
  }

  Future<void> _performLoadStalls({
    required String token,
    required int capturedEpoch,
  }) async {
    state = state.copyWith(
      isLoading: true,
      errorMessage: null,
    );

    try {
      final page = await _repo.listStalls(
        bearerToken: token,
        limit: 40,
      );

      if (!isAuthEpochActive(ref, capturedEpoch)) return;

      _lastLoadedAt = DateTime.now();

      state = state.copyWith(
        stalls: page.items,
        isLoading: false,
        hasLoaded: true,
        errorMessage: null,
      );
    } on KcApiException catch (error) {
      if (!isAuthEpochActive(ref, capturedEpoch)) return;

      state = state.copyWith(
        isLoading: false,
        errorMessage: error.safeUserMessage,
      );
    } catch (_) {
      if (!isAuthEpochActive(ref, capturedEpoch)) return;

      state = state.copyWith(
        isLoading: false,
        errorMessage: 'Gagal memuat daftar kantin. Coba lagi.',
      );
    }
  }
}

final customerHomeControllerProvider =
NotifierProvider<CustomerHomeController, CustomerHomeState>(
  CustomerHomeController.new,
);