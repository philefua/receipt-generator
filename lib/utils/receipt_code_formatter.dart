import 'discount_code_util.dart';

/// Builds every **sale** receipt code: the date prefix exactly as before
/// (year, month and day letters from [DiscountCodeUtil]) followed by a
/// 3-digit daily serial, for example `ZKj007`.
///
/// Balance-payment receipts (`-B`) do not use this class. They keep their own
/// 2-digit serial through [DiscountCodeUtil.generateReceiptCode].
///
/// The next serial is worked out from the receipt codes already saved, not
/// from a stored counter: it is the highest 3-digit serial used today plus
/// one, or 001 when there is none. Old 2-digit codes (`ZKj07`) are never
/// counted, so the first receipt after the update starts at 001, and a
/// 3-digit code can never equal a 2-digit one. Because nothing is stored, a
/// restored backup gives the right next serial too. Pure Dart, no Hive.
class ReceiptCodeFormatter {
  ReceiptCodeFormatter._();

  /// Digits in the sale serial. The serial never grows past this.
  static const int serialDigits = 3;

  /// Hard limit of sale receipts in one day.
  static const int maxPerDay = 999;

  /// The cashier is warned once this many receipts (or fewer) are left,
  /// which is from receipt 990 onward.
  static const int warnWhenLeft = 10;

  static const String limitMessage =
      'The limit of 999 receipts for today has been reached. '
      'No receipt was created. New receipts can be made tomorrow.';

  static final RegExp _threeDigits = RegExp(r'^\d{3}$');

  /// The date part of the code, unchanged from the original format.
  static String prefixFor(DateTime date) =>
      DiscountCodeUtil.generateYearCode(date.year) +
      DiscountCodeUtil.generateMonthCode(date.month) +
      DiscountCodeUtil.generateDayCode(date.day);

  /// The serial, zero-padded to 3 digits. Throws outside 1 to 999.
  static String formatSerial(int serial) {
    if (serial < 1 || serial > maxPerDay) {
      throw ArgumentError(
        'Daily receipt serial must be between 1 and $maxPerDay, got $serial.',
      );
    }
    return serial.toString().padLeft(serialDigits, '0');
  }

  /// A full sale receipt code, for example `ZKj007`.
  static String build({required DateTime date, required int serial}) =>
      prefixFor(date) + formatSerial(serial);

  /// The highest 3-digit serial already used on [date]'s prefix, or 0.
  /// Matching is exact and case-sensitive (`ZKa` and `ZKA` are different
  /// days). Balance codes (`-B`) and old 2-digit codes are ignored.
  static int highestSerialFor(DateTime date, Iterable<String> savedCodes) {
    final prefix = prefixFor(date);
    final length = prefix.length + serialDigits;
    var highest = 0;
    for (final code in savedCodes) {
      if (code.length != length || !code.startsWith(prefix)) continue;
      final tail = code.substring(prefix.length);
      if (!_threeDigits.hasMatch(tail)) continue;
      final n = int.parse(tail);
      if (n > highest) highest = n;
    }
    return highest;
  }

  /// The serial the next sale on [date] would get. Above [maxPerDay] means
  /// the day is full and no code may be created.
  static int nextSerialFor(DateTime date, Iterable<String> savedCodes) =>
      highestSerialFor(date, savedCodes) + 1;

  /// Sale receipts still allowed on [date], never below 0.
  static int remainingFor(DateTime date, Iterable<String> savedCodes) {
    final left = maxPerDay - highestSerialFor(date, savedCodes);
    return left < 0 ? 0 : left;
  }
}

/// A receipt could not be saved. [message] is shown to the cashier as is.
class ReceiptSaveException implements Exception {
  final String message;
  const ReceiptSaveException(this.message);

  @override
  String toString() => message;
}
