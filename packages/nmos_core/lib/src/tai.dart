import 'dart:math' as math;

/// TAI-like timestamp helpers for NMOS resource versions and IS-05 activation
/// times.
///
/// The project is not PTP-disciplined: like the V2 reference scripts, this
/// approximates TAI by adding 37 leap seconds to the system UTC clock. That is
/// documented as a demonstration approximation, not a compliant PTP clock.
class Tai {
  Tai._();

  static const int leapSeconds = 37;

  /// Returns the current approximated TAI timestamp as `<seconds>:<nanoseconds>`.
  static String now() {
    final micros = DateTime.now().toUtc().microsecondsSinceEpoch;
    final seconds = micros ~/ 1000000;
    var nanos = (micros % 1000000) * 1000;
    if (nanos < 0) {
      nanos += 1000000000;
      return format(seconds - 1 + leapSeconds, nanos);
    }
    return format(seconds + leapSeconds, nanos);
  }

  static String format(int seconds, int nanoseconds) {
    final whole = nanoseconds ~/ 1000000000;
    final frac = nanoseconds % 1000000000;
    return '${seconds + whole}:${frac.toString().padLeft(9, '0')}';
  }

  /// Parses `<seconds>:<nanoseconds>` and returns a comparable integer in
  /// nanoseconds, or `null` when malformed.
  static int? parseToNanos(String? value) {
    if (value == null) return null;
    final match = RegExp(r'^([0-9]+):([0-9]+)$').firstMatch(value);
    if (match == null) return null;
    try {
      final sec = BigInt.parse(match.group(1)!);
      final ns = BigInt.parse(match.group(2)!);
      return (sec * BigInt.from(1000000000) + ns).toInt();
    } on Object {
      return null;
    }
  }

  static bool isValid(String? value) => parseToNanos(value) != null;

  /// Compares two TAI timestamps. Returns negative, zero or positive.
  static int compare(String a, String b) {
    final an = parseToNanos(a);
    final bn = parseToNanos(b);
    if (an == null || bn == null) {
      return a.compareTo(b);
    }
    return an.compareTo(bn);
  }

  static bool isAfter(String candidate, String reference) =>
      compare(candidate, reference) > 0;
}

/// Produces strictly monotonic NMOS resource/version timestamps.
///
/// Even if two updates happen inside the same microsecond (or the wall clock
/// moves backwards), every returned version is greater than the previous one.
class TaiVersionClock {
  TaiVersionClock({String? initial}) : _lastNanos = Tai.parseToNanos(initial);

  int? _lastNanos;
  final math.Random _jitter = math.Random();

  String get last {
    final last = _lastNanos;
    return last == null ? Tai.now() : _formatNanos(last);
  }

  String next() {
    var candidate = Tai.parseToNanos(Tai.now())!;
    final last = _lastNanos;
    if (last != null && candidate <= last) {
      candidate = last + 1;
      // If the wall clock is far behind (e.g. clock adjusted), keep going from
      // the last value instead of jumping by a large amount.
      if (candidate - last > 1000000000) {
        candidate = last + 1 + _jitter.nextInt(1000);
      }
    }
    _lastNanos = candidate;
    return _formatNanos(candidate);
  }

  /// Ensures [timestamp] is not greater than the clock (used when adopting a
  /// remote timestamp into local state).
  void observe(String timestamp) {
    final nanos = Tai.parseToNanos(timestamp);
    if (nanos == null) return;
    if (_lastNanos == null || nanos > _lastNanos!) {
      _lastNanos = nanos;
    }
  }

  static String _formatNanos(int totalNanos) {
    final seconds = totalNanos ~/ 1000000000;
    final nanos = totalNanos % 1000000000;
    return '$seconds:${nanos.toString().padLeft(9, '0')}';
  }
}
