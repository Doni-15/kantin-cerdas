import 'package:kantin_cerdas/features/ai/data/models/ai_conversation_context_dto.dart';

typedef AiConversationScope = ({
  String? account,
  String environment,
  String? role,
  bool ownerViewingCustomer,
  int epoch,
});

/// Active topic is deliberately memory-only, independent of rendered history.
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
  Duration? _lastActivity;
  String? _anchor;
  int _generation = 0;
  int get generation => _generation;

  AiConversationContextDto capture(AiConversationScope scope) {
    final now = _clock();
    final last = _lastActivity;
    if (_scope != scope ||
        (last != null &&
            (now < last || now - last >= const Duration(minutes: 30)))) {
      clear();
      _scope = scope;
    }
    return _context;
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
    _context = next;
    _lastActivity = _clock();
  }

  void disclose(AiConversationScope scope, String messageId, int count) {
    capture(scope);
    if (_anchor == messageId) _context = _context.disclose(count);
  }

  void clear() {
    _scope = null;
    _context = AiConversationContextDto.empty();
    _lastActivity = null;
    _anchor = null;
    _generation++;
  }

  static bool _same(List<String> a, List<String> b) =>
      a.length == b.length &&
      Iterable<int>.generate(a.length).every((i) => a[i] == b[i]);
}
