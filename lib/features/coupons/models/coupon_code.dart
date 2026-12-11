import 'package:hive/hive.dart';

part 'coupon_code.g.dart';

/// One manager-generated coupon code. Stored in `coupons_box`, keyed by the
/// code exactly as issued (capital letters and digits, case-sensitive).
///
/// Whether a code has been used is never stored here: a code is "used" when
/// a receipt saved after the coupon update carries it in its coupon reference.
/// The only thing the manager can change on a code is its [status] (void an
/// unused code).
@HiveType(typeId: 15)
class CouponCode extends HiveObject {
  /// The code exactly as issued, for example `CPN-7KQ2-M9XA`.
  @HiveField(0)
  final String code;

  /// The batch this code was generated in.
  @HiveField(1)
  final String batchId;

  /// Discount this code gives, 0.5 to 50 in steps of 0.1.
  @HiveField(2)
  final double discountPercent;

  @HiveField(3)
  final DateTime createdAt;

  /// The last valid day (a whole local day). Fixed when the code is generated
  /// and never recomputed from any setting.
  @HiveField(4)
  final DateTime expiresOn;

  /// [statusActive] or [statusVoided].
  @HiveField(5, defaultValue: 'active')
  String status;

  CouponCode({
    required this.code,
    required this.batchId,
    required this.discountPercent,
    required this.createdAt,
    required this.expiresOn,
    this.status = statusActive,
  });

  static const String statusActive = 'active';
  static const String statusVoided = 'voided';

  bool get isVoided => status == statusVoided;
}
