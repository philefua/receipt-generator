import 'package:hive/hive.dart';

part 'coupon_batch.g.dart';

/// One generation run of manager coupon codes. Stored in `coupon_batches_box`,
/// keyed by [batchId]. Never edited after it is written.
@HiveType(typeId: 16)
class CouponBatch extends HiveObject {
  @HiveField(0)
  final String batchId;

  @HiveField(1)
  final int quantity;

  /// The one discount % every code in the batch gives.
  @HiveField(2)
  final double discountPercent;

  @HiveField(3)
  final DateTime createdAt;

  /// How many days the codes in this batch were given when generated. Kept
  /// so a later change of the validity setting never changes this batch.
  @HiveField(4)
  final int validityDays;

  CouponBatch({
    required this.batchId,
    required this.quantity,
    required this.discountPercent,
    required this.createdAt,
    required this.validityDays,
  });
}
