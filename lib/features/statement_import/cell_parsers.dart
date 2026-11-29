/// Cell and date parsing for bank statements. Pure Dart, no packages.

/// Text form of a cell, trimmed. Whole-number doubles print without ".0" so an
/// account number stored as a number still reads as "1310175114".
String cellText(Object? v) {
  if (v == null) return '';
  if (v is String) return v.trim();
  if (v is double && v.isFinite && v == v.truncateToDouble()) {
    return v.toInt().toString();
  }
  return v.toString().trim();
}

/// Lower-cased, trimmed, inner whitespace collapsed. Used to compare header
/// and label cells.
String normalizeLabel(Object? v) =>
    cellText(v).toLowerCase().replaceAll(RegExp(r'\s+'), ' ');

final RegExp _plainNumber = RegExp(r'^-?(\d+(\.\d*)?|\.\d+)$');

/// Reads a money cell. Returns:
///  - 0 for null, empty or blank text (banks leave the unused column empty)
///  - the number, rounded to 2 places, for ints, doubles and text such as
///    "-5,000.00", "1,258,021.70", "₦ 200", "(300.00)"
///  - null when the text is not a number at all, so the caller can report the
///    row instead of guessing
double? parseAmount(Object? v) {
  if (v == null) return 0;
  if (v is num) {
    if (!v.isFinite) return null;
    return _round2(v.toDouble());
  }
  if (v is! String) return null;

  var s = v.replaceAll('\u00A0', ' ').trim();
  if (s.isEmpty) return 0;

  var negative = false;
  if (s.startsWith('(') && s.endsWith(')')) {
    negative = true;
    s = s.substring(1, s.length - 1);
  }
  s = s
      .replaceAll(RegExp(r'ngn', caseSensitive: false), '')
      .replaceAll('₦', '')
      .replaceAll(',', '')
      .replaceAll(' ', '');
  if (s.startsWith('+')) s = s.substring(1);
  if (s.isEmpty) return 0;
  if (!_plainNumber.hasMatch(s)) return null;

  final n = double.tryParse(s);
  if (n == null) return null;
  return _round2(negative ? -n : n);
}

double _round2(double v) => (v * 100).roundToDouble() / 100;

/// Reads a date cell: a DateTime passes through; text is parsed with [format].
DateTime? parseDateCell(Object? v, String format) {
  if (v is DateTime) return v;
  if (v is String) return parseDateWithFormat(v, format);
  return null;
}

/// Parses [input] with a small pattern language (the subset statements use):
///   yyyy  MM  dd  hh (1-12, needs a)  HH (0-23)  mm  ss  a (AM/PM)
/// Any other character is a literal; a space in the pattern matches one or
/// more whitespace characters. The whole text must match. Returns null when it
/// does not, or when the date does not exist (31-02-2026).
DateTime? parseDateWithFormat(String input, String format) {
  final text = input.trim();
  if (text.isEmpty) return null;

  var year = 1970, month = 1, day = 1, minute = 0, second = 0;
  int? hour12, hour24;
  bool? pm;

  var pos = 0;
  var f = 0;

  int? readDigits(int minLen, int maxLen) {
    var end = pos;
    while (end < text.length &&
        end - pos < maxLen &&
        _isDigit(text.codeUnitAt(end))) {
      end++;
    }
    if (end - pos < minLen) return null;
    final n = int.parse(text.substring(pos, end));
    pos = end;
    return n;
  }

  while (f < format.length) {
    final ch = format[f];
    if (!'yMdhHmsa'.contains(ch)) {
      if (ch == ' ') {
        if (pos >= text.length || !_isSpace(text.codeUnitAt(pos))) return null;
        while (pos < text.length && _isSpace(text.codeUnitAt(pos))) {
          pos++;
        }
      } else {
        if (pos >= text.length || text[pos] != ch) return null;
        pos++;
      }
      f++;
      continue;
    }

    var runEnd = f;
    while (runEnd < format.length && format[runEnd] == ch) {
      runEnd++;
    }
    f = runEnd;

    switch (ch) {
      case 'y':
        final y = readDigits(4, 4);
        if (y == null) return null;
        year = y;
      case 'M':
        final m = readDigits(1, 2);
        if (m == null) return null;
        month = m;
      case 'd':
        final d = readDigits(1, 2);
        if (d == null) return null;
        day = d;
      case 'h':
        final h = readDigits(1, 2);
        if (h == null || h < 1 || h > 12) return null;
        hour12 = h;
      case 'H':
        final h = readDigits(1, 2);
        if (h == null || h > 23) return null;
        hour24 = h;
      case 'm':
        final m = readDigits(1, 2);
        if (m == null || m > 59) return null;
        minute = m;
      case 's':
        final s = readDigits(1, 2);
        if (s == null || s > 59) return null;
        second = s;
      case 'a':
        if (pos + 2 > text.length) return null;
        final marker = text.substring(pos, pos + 2).toUpperCase();
        if (marker == 'AM') {
          pm = false;
        } else if (marker == 'PM') {
          pm = true;
        } else {
          return null;
        }
        pos += 2;
    }
  }

  if (pos != text.length) return null;

  var hour = 0;
  if (hour24 != null) {
    hour = hour24;
  } else if (hour12 != null) {
    if (pm == null) return null;
    hour = hour12 % 12 + (pm ? 12 : 0);
  }

  if (month < 1 || month > 12 || day < 1 || day > 31) return null;
  final result = DateTime(year, month, day, hour, minute, second);
  if (result.year != year || result.month != month || result.day != day) {
    return null;
  }
  return result;
}

bool _isDigit(int c) => c >= 0x30 && c <= 0x39;
bool _isSpace(int c) => c == 0x20 || c == 0x09 || c == 0xA0;
