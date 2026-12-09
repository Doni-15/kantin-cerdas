import 'dart:async';
import 'package:flutter/material.dart';
import 'package:kantin_cerdas/core/network/kc_api_exception.dart';
import 'package:kantin_cerdas/features/customer/application/customer_stall_detail_cache.dart';
import 'package:kantin_cerdas/features/customer/data/models/customer_models.dart';
import 'package:kantin_cerdas/shared/widgets/kc_empty_state.dart';

class StallDetailLoader extends StatefulWidget {
  const StallDetailLoader({
    super.key,
    required this.peek,
    required this.load,
    required this.isCurrent,
    required this.builder,
  });

  final StallSnapshot? Function() peek;
  final Future<StallSnapshot> Function(bool force) load;
  final bool Function() isCurrent;

  final Widget Function(
      BuildContext,
      CustomerStallDetailDto,
      Future<void> Function(),
      bool,
      String?,
      ) builder;

  @override
  State<StallDetailLoader> createState() => _StallDetailLoaderState();
}

class _StallDetailLoaderState extends State<StallDetailLoader>
    with WidgetsBindingObserver {
  StallSnapshot? _snapshot;
  bool _loading = true;
  String? _error;
  Timer? _expiry;
  int _sequence = 0;

  @override
  void initState() {
    super.initState();

    WidgetsBinding.instance.addObserver(this);

    _snapshot = widget.peek();
    unawaited(_fetch(false));
  }

  @override
  void dispose() {
    _expiry?.cancel();
    WidgetsBinding.instance.removeObserver(this);

    super.dispose();
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    if (state == AppLifecycleState.resumed &&
        mounted &&
        (ModalRoute.of(context)?.isCurrent ?? false)) {
      unawaited(_fetch(false));
    }
  }

  void _scheduleExpiry() {
    _expiry?.cancel();

    final snapshot = _snapshot;
    if (snapshot == null) return;

    final remaining =
        CustomerStallDetailCache.maxAge -
            DateTime.now().difference(snapshot.loadedAt);

    _expiry = Timer(
      remaining.isNegative ? Duration.zero : remaining,
          () {
        if (!mounted) return;

        setState(() {
          _snapshot = null;
        });

        // Muat ulang hanya route yang sedang terlihat.
        // Route tertutup tidak menampilkan data kedaluwarsa.
        if (ModalRoute.of(context)?.isCurrent ?? false) {
          unawaited(_fetch(false));
        }
      },
    );
  }

  Future<void> _fetch(bool force) async {
    if (!mounted || !widget.isCurrent()) return;

    final seq = ++_sequence;

    setState(() {
      _loading = true;
      _error = null;
      _snapshot = widget.peek() ?? _snapshot;
    });

    _scheduleExpiry();

    try {
      final result = await widget.load(force);

      if (!mounted || seq != _sequence || !widget.isCurrent()) {
        return;
      }

      setState(() {
        _snapshot = result;
        _loading = false;
      });
    } catch (error) {
      if (!mounted || seq != _sequence || !widget.isCurrent()) {
        return;
      }

      setState(() {
        _snapshot = widget.peek();
        _loading = false;
        _error = error is KcApiException
            ? error.safeUserMessage
            : 'Gagal memperbarui detail kantin.';
      });
    }

    _scheduleExpiry();
  }

  @override
  Widget build(BuildContext context) {
    if (!widget.isCurrent()) {
      return const Scaffold(
        body: Center(
          child: Text('Sesi telah berubah.'),
        ),
      );
    }

    if (!_loading &&
        _snapshot == null &&
        _error == null &&
        (ModalRoute.of(context)?.isCurrent ?? false)) {
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (mounted &&
            !_loading &&
            _snapshot == null &&
            _error == null &&
            (ModalRoute.of(context)?.isCurrent ?? false)) {
          unawaited(_fetch(false));
        }
      });
    }

    final current = _snapshot;

    if (current != null &&
        DateTime.now().difference(current.loadedAt) <
            CustomerStallDetailCache.maxAge) {
      return widget.builder(
        context,
        current.detail,
            () => _fetch(true),
        _loading,
        _error,
      );
    }

    return Scaffold(
      appBar: AppBar(
        title: const Text('Detail Kantin'),
      ),
      body: _loading
          ? ListView(
        padding: const EdgeInsets.all(16),
        children: [
          const LinearProgressIndicator(),
          for (var i = 0; i < 4; i++)
            Padding(
              padding: const EdgeInsets.only(top: 12),
              child: Container(
                height: 80,
                decoration: BoxDecoration(
                  color: Theme.of(context).colorScheme.surfaceContainer,
                  borderRadius: BorderRadius.circular(12),
                ),
              ),
            ),
        ],
      )
          : KcEmptyState(
        icon: Icons.cloud_off_outlined,
        title: 'Gagal memuat detail kantin',
        description: _error ?? 'Data perlu diperbarui.',
        actionLabel: 'Coba Lagi',
        onAction: () => unawaited(_fetch(true)),
      ),
    );
  }
}