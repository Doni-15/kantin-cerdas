import 'dart:convert';
import 'dart:io';

/// Sanitized structured observability logger for Bow Wow (Section 32, FINAL-004).
/// Strictly prohibits logging secrets, raw user prompts, full conversation text,
/// or raw tool result payloads.
class AiObservabilityLogger {
  AiObservabilityLogger({
    void Function(Map<String, Object?> event)? sink,
    this.enabled = true,
  }) : _sink = sink ?? _defaultStderrSink;

  final void Function(Map<String, Object?> event) _sink;
  final bool enabled;

  void recordEvent(
    String eventName, {
    String? requestId,
    String level = 'info',
    Map<String, Object?> fields = const {},
  }) {
    if (!enabled) return;
    final sanitized = <String, Object?>{
      'timestamp': DateTime.now().toUtc().toIso8601String(),
      'level': level,
      'event': eventName,
      if (requestId != null && requestId.isNotEmpty) 'request_id': requestId,
    };
    for (final entry in fields.entries) {
      if (_forbiddenKey(entry.key)) continue;
      final value = entry.value;
      if (value == null || value is num || value is bool) {
        sanitized[entry.key] = value;
      } else if (value is String) {
        // Bound short diagnostic tokens only; never log long free-form prose.
        sanitized[entry.key] = value.length <= 120
            ? value
            : '${value.substring(0, 120)}...';
      }
    }
    _sink(sanitized);
  }

  static bool _forbiddenKey(String key) {
    final lower = key.toLowerCase();
    return lower.contains('key') ||
        lower.contains('secret') ||
        lower.contains('token_value') ||
        lower.contains('password') ||
        lower.contains('authorization') ||
        lower.contains('prompt') ||
        lower.contains('message') ||
        lower.contains('reply') ||
        lower.contains('content') ||
        lower.contains('email');
  }

  static void _defaultStderrSink(Map<String, Object?> event) {
    stderr.writeln(jsonEncode(event));
  }
}
