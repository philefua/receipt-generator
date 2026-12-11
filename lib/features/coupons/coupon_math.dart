/// The one place that rounds a discount, plus the input limits for generating
/// coupon batches. Pure Dart, no Hive and no Flutter.
class CouponMath {
  CouponMath._();

  /// Generated batches: 0.5% to 50%, in steps of 0.1.
  static const double minBatchPercent = 0.5;
  static const double maxBatchPercent = 50;

  /// Generated batches: 1 to 200 codes.
  static const int minBatchQuantity = 1;
  static const int maxBatchQuantity = 200;

  /// Rounds money to 2 decimals, the way the app has always done it.
  static double roundMoney(double value) =>
      double.parse(value.toStringAsFixed(2));

  /// The discount amount for a subtotal and a percent. This is exactly the
  /// sum the cashier screen has always used, now in one shared place.
  static double discountAmount(double subtotal, double percent) =>
      roundMoney(subtotal * (percent / 100));

  /// What the customer pays: the subtotal less the discount amount.
  static double totalPayable(double subtotal, double discountAmount) =>
      roundMoney(subtotal - discountAmount);

  /// True when [percent] has at most one decimal place (12.5 yes, 12.55 no).
  static bool hasAtMostOneDecimal(double percent) {
    final tenths = percent * 10;
    return (tenths - tenths.roundToDouble()).abs() < 1e-9;
  }

  /// Rounds a percent to one decimal place.
  static double roundPercent(double percent) =>
      (percent * 10).roundToDouble() / 10;

  /// Manager setting "Receipt-code discount %": 0 (receipt codes give no
  /// discount), or the same range as a batch.
  static const double minReceiptPercent = minBatchPercent;
  static const double maxReceiptPercent = maxBatchPercent;

  /// Manager setting "Coupon validity (days)": whole days.
  static const int minValidityDays = 1;
  static const int maxValidityDays = 365;

  /// Checks the two Manager coupon settings. Returns a message for the
  /// manager, or null when both are fine.
  static String? validateSettingsInput({
    required double? receiptPercent,
    required int? validityDays,
  }) {
    if (receiptPercent == null ||
        receiptPercent.isNaN ||
        receiptPercent.isInfinite) {
      return 'Enter the receipt-code discount %: 0 for no discount, or '
          'from 0.5 to 50.';
    }
    if (receiptPercent != 0 &&
        (receiptPercent < minReceiptPercent ||
            receiptPercent > maxReceiptPercent)) {
      return 'The receipt-code discount must be 0 (no discount) or from '
          '0.5% to 50%.';
    }
    if (!hasAtMostOneDecimal(receiptPercent)) {
      return 'The receipt-code discount can have at most one decimal place, '
          'for example 2.5.';
    }
    if (validityDays == null) {
      return 'Enter how many days a coupon stays valid, from '
          '$minValidityDays to $maxValidityDays.';
    }
    if (validityDays < minValidityDays || validityDays > maxValidityDays) {
      return 'Coupon validity must be from $minValidityDays to '
          '$maxValidityDays days.';
    }
    return null;
  }

  /// Checks the two inputs of "generate a batch". Returns a message for the
  /// manager, or null when both are fine.
  static String? validateBatchInput({
    required int? quantity,
    required double? percent,
  }) {
    if (quantity == null) {
      return 'Enter how many codes to generate, from $minBatchQuantity to '
          '$maxBatchQuantity.';
    }
    if (quantity < minBatchQuantity || quantity > maxBatchQuantity) {
      return 'The number of codes must be from $minBatchQuantity to '
          '$maxBatchQuantity.';
    }
    if (percent == null || percent.isNaN || percent.isInfinite) {
      return 'Enter the discount percent, from 0.5 to 50.';
    }
    if (percent < minBatchPercent || percent > maxBatchPercent) {
      return 'The discount must be from 0.5% to 50%.';
    }
    if (!hasAtMostOneDecimal(percent)) {
      return 'The discount can have at most one decimal place, for example '
          '2.5.';
    }
    return null;
  }
}
