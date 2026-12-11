import 'package:hive/hive.dart';

part 'coupon_settings.g.dart';

/// The manager's coupon settings (one record in `coupon_settings_box`).
///
/// Each value applies only to codes and receipts created after it changes:
/// every code and receipt keeps what it was created with.
@HiveType(typeId: 17)
class CouponSettings extends HiveObject {
  /// The discount % a new receipt's own code is worth to a future customer.
  /// Decimals allowed.
  @HiveField(0, defaultValue: 5.0)
  double receiptCouponPercent;

  /// Start of every manager code, for example `CPN` gives `CPN-XXXX-XXXX`.
  @HiveField(1, defaultValue: 'CPN')
  String couponPrefix;

  /// Whole days a code stays valid, 1 to 365.
  @HiveField(2, defaultValue: 21)
  int couponValidityDays;

  CouponSettings({
    this.receiptCouponPercent = defaultReceiptPercent,
    this.couponPrefix = defaultPrefix,
    this.couponValidityDays = defaultValidityDays,
  });

  static const double defaultReceiptPercent = 5;
  static const String defaultPrefix = 'CPN';
  static const int defaultValidityDays = 21;

  /// A receipt saved before the coupon update has no stored percent or
  /// validity. It redeems at this percent for this many days. Defined once,
  /// here; it is not a setting.
  static const double legacyReceiptPercent = 2.5;
  static const int legacyValidityDays = 21;
}
