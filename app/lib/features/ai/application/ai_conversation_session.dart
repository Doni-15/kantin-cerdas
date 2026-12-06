import 'package:kantin_cerdas/features/ai/data/models/ai_conversation_context_dto.dart';

typedef AiConversationScope = ({
  String? account,
  String environment,
  String? role,
  bool ownerViewingCustomer,
  int epoch,
});

/// Active topic and negotiated protocol capability are memory-only, bound to
/// `(account, environment, role, ownerViewingCustomer, epoch)`, and default to
/// strict v1 until backend v2 capability is explicitly confirmed.
final class AiConversationSession {
  AiConversationSession({Duration Function()? clock})
    : _clock =
          clock ??
          (() {
            final watch = Stopwatch()..start();
            return () => watch.elapsed;
          })();
  final Duration Function() _clock;
  AiConversationContextDto _context = AiConversationContextDto.empty();
  AiConversationScope? _scope;
  AiConversationScope? _capabilityScope;
  int _negotiatedVersion = 1;
  Duration? _lastActivity;
  String? _anchor;
  int _generation = 0;

  int get generation => _generation;

  int negotiatedVersionFor(AiConversationScope scope) =>
      _capabilityScope == scope ? _negotiatedVersion : 1;

  /// Updates negotiated protocol capability to the highest mutually supported
  /// version (`1`, `2`, or `3`) and reconciles any active context.
  /// Returns `true` if downgrading had to fail closed because v2-only hard
  /// constraints could not be represented in v1 (so the UI can notify the user).
  bool updateCapability(
    AiConversationScope scope, {
    required int preferredVersion,
  }) {
    final target = preferredVersion == 3
        ? 3
        : preferredVersion == 2
        ? 2
        : 1;
    _capabilityScope = scope;
    _negotiatedVersion = target;
    if (_scope == scope) {
      if (target > _context.version) {
        _context =
            _context.upgradeToVersion(target) ??
            AiConversationContextDto.empty(version: target);
      } else if (target < _context.version) {
        final downgraded = _context.downgradeToVersion(target);
        if (downgraded == null) {
          clear();
          return true;
        }
        _context = downgraded;
      }
    }
    return false;
  }

  /// Called on confirmed backend rollback to v1-only when capability cannot be
  /// upgraded. Immediately pins active scope to v1 and clears context without retry.
  void downgradeOnRollback(AiConversationScope scope) {
    _capabilityScope = scope;
    _negotiatedVersion = 1;
    clear();
  }

  /// Invalidates negotiated protocol capability and active conversation state.
  /// Must be called on account, role, environment, owner-mode, or epoch switch.
  void resetCapabilityAndClear() {
    _capabilityScope = null;
    _negotiatedVersion = 1;
    clear();
  }

  AiConversationContextDto capture(AiConversationScope scope) {
    final now = _clock();
    final last = _lastActivity;
    if (_capabilityScope != null && _capabilityScope != scope) {
      _capabilityScope = null;
      _negotiatedVersion = 1;
    }
    final targetVersion = negotiatedVersionFor(scope);
    if (_scope != scope ||
        (last != null &&
            (now < last || now - last >= const Duration(minutes: 30)))) {
      clear();
      _scope = scope;
      _context = AiConversationContextDto.empty(version: targetVersion);
    } else if (_context.version != targetVersion) {
      _context = _reconcileVersion(_context, targetVersion);
    }
    return _context;
  }

  AiConversationContextDto _reconcileVersion(
    AiConversationContextDto ctx,
    int targetVersion,
  ) {
    if (ctx.version == targetVersion) return ctx;
    if (targetVersion > ctx.version) {
      return ctx.upgradeToVersion(targetVersion) ??
          AiConversationContextDto.empty(version: targetVersion);
    }
    final downgraded = ctx.downgradeToVersion(targetVersion);
    if (downgraded != null) return downgraded;
    // Fail closed when v2-only hard constraints cannot be represented in v1.
    _anchor = null;
    _lastActivity = null;
    _generation++;
    return AiConversationContextDto.empty(version: 1);
  }

  bool accepts(AiConversationScope scope, int generation) =>
      _scope == scope && _generation == generation;

  void commit({
    required AiConversationScope scope,
    required int generation,
    required AiConversationContextDto captured,
    required AiConversationContextDto? next,
    required String messageId,
    required List<String> deliveredIds,
  }) {
    if (!accepts(scope, generation)) return;
    if (next == null || next.topic == null) {
      clear();
      return;
    }
    if (next.topic == AiConversationTopic.catalog && next.refs.isNotEmpty) {
      if (deliveredIds.isNotEmpty) {
        if (!_same(next.refs, deliveredIds) ||
            next.presented !=
                (deliveredIds.length < 5 ? deliveredIds.length : 5)) {
          clear();
          return;
        }
        _anchor = messageId;
      } else {
        if (_anchor == null ||
            !_same(next.refs, captured.refs) ||
            next.presented != captured.presented) {
          clear();
          return;
        }
        next = next.disclose(_context.presented);
      }
    } else {
      if (deliveredIds.isNotEmpty) {
        clear();
        return;
      }
      _anchor = null;
    }
    final targetVersion = negotiatedVersionFor(scope);
    if (next.version != targetVersion) {
      if (targetVersion < next.version) {
        final downgraded = next.downgradeToVersion(targetVersion);
        if (downgraded == null) {
          clear();
          return;
        }
        next = downgraded;
      } else {
        final upgraded = next.upgradeToVersion(targetVersion);
        if (upgraded == null) {
          clear();
          return;
        }
        next = upgraded;
      }
    }
    _context = next;
    _lastActivity = _clock();
  }

  void disclose(AiConversationScope scope, String messageId, int count) {
    capture(scope);
    if (_anchor == messageId) _context = _context.disclose(count);
  }

  void clear() {
    final currentVersion = _scope != null ? negotiatedVersionFor(_scope!) : 1;
    _scope = null;
    _context = AiConversationContextDto.empty(version: currentVersion);
    _lastActivity = null;
    _anchor = null;
    _generation++;
  }

  static bool _same(List<String> a, List<String> b) =>
      a.length == b.length &&
      Iterable<int>.generate(a.length).every((i) => a[i] == b[i]);
}
