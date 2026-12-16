import 'dart:async';

/// Severity used by the shared diagnostic log bus.
enum LogLevel { debug, info, warning, error }

/// Structured log entry kept in memory and shown in the UI.
class LogEntry {
  LogEntry({
    required this.time,
    required this.level,
    required this.category,
    required this.message,
  });

  final DateTime time;
  final LogLevel level;
  final String category;
  final String message;

  String formatLine() {
    final ts = '${time.hour.toString().padLeft(2, '0')}:'
        '${time.minute.toString().padLeft(2, '0')}:'
        '${time.second.toString().padLeft(2, '0')}.'
        '${time.millisecond.toString().padLeft(3, '0')}';
    return '[$ts] [${level.name.toUpperCase()}] [$category] $message';
  }

  Map<String, dynamic> toJson() => {
        'time': time.toIso8601String(),
        'level': level.name,
        'category': category,
        'message': message,
      };
}

/// Minimal logging sink interface so protocol/media code stays independent of
/// Flutter and easy to test.
abstract class LogSink {
  void add(LogLevel level, String category, String message);

  void debug(String category, String message) =>
      add(LogLevel.debug, category, message);
  void info(String category, String message) =>
      add(LogLevel.info, category, message);
  void warning(String category, String message) =>
      add(LogLevel.warning, category, message);
  void error(String category, String message) =>
      add(LogLevel.error, category, message);
}

/// Discards all logs (useful in unit tests).
class NullLogSink extends LogSink {
  NullLogSink();

  @override
  void add(LogLevel level, String category, String message) {}
}

/// In-memory ring-buffer log store with a broadcast stream for live UIs.
class MemoryLogStore extends LogSink {
  MemoryLogStore({this.maxEntries = 2000});

  final int maxEntries;
  final List<LogEntry> _entries = [];
  final StreamController<LogEntry> _controller =
      StreamController<LogEntry>.broadcast(sync: true);

  List<LogEntry> get entries => List.unmodifiable(_entries);
  Stream<LogEntry> get stream => _controller.stream;
  int get length => _entries.length;

  @override
  void add(LogLevel level, String category, String message) {
    if (_controller.isClosed) return;
    final entry = LogEntry(
      time: DateTime.now(),
      level: level,
      category: category,
      message: message,
    );
    _entries.add(entry);
    if (_entries.length > maxEntries) {
      _entries.removeRange(0, _entries.length - maxEntries);
    }
    _controller.add(entry);
  }

  void clear() {
    _entries.clear();
  }

  String exportText() => _entries.map((e) => e.formatLine()).join('\n');

  Future<void> dispose() async {
    await _controller.close();
  }
}

/// Log sink that forwards to multiple sinks.
class TeeLogSink extends LogSink {
  TeeLogSink(this.sinks);

  final List<LogSink> sinks;

  @override
  void add(LogLevel level, String category, String message) {
    for (final sink in sinks) {
      sink.add(level, category, message);
    }
  }
}
