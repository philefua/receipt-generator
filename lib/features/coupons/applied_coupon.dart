import 'coupon_service.dart';
import 'coupon_share.dart';

/// A coupon the cashier validated for the sale being built.
///
/// It is only ever made from a successful [CouponService] check, so the
/// percent and code it holds were allowed at that moment. Saving the receipt
/// re-checks the code (Phase 5), so this is a convenience for the screen and
/// the totals, never the final word.
class AppliedCoupon {
  /// The code exactly as validated (outer spaces trimmed, nothing else).
  final String code;

  /// The discount % the code gives.
  final double percent;

  final CouponSource source;

  /// The last day the code can be used, when known.
  final DateTime? lastValidDay;

  const AppliedCoupon({
    required this.code,
    required this.percent,
    required this.source,
    this.lastValidDay,
  });

  /// Throws [ArgumentError] unless [v] is a successful check with a percent.
  factory AppliedCoupon.fromValidation(CouponValidation v) {
    final percent = v.allowedPercent;
    if (!v.isValid || percent == null) {
      throw ArgumentError('Only a valid coupon can be applied.');
    }
    return AppliedCoupon(
      code: v.code,
      percent: percent,
      source: v.source ?? CouponSource.manager,
      lastValidDay: v.lastValidDay,
    );
  }

  String get sourceLabel =>
      source == CouponSource.manager ? 'manager code' : 'receipt code';

  /// The read-only line shown in place of the old discount box.
  String get discountLine =>
      'Coupon discount: ${CouponShare.formatPercent(percent)}% ($sourceLabel)';

  /// "Valid (manager code), valid until dd/mm/yyyy".
  String get validMessage {
    final until = lastValidDay == null
        ? ''
        : ', valid until ${CouponValidation.formatDate(lastValidDay!)}';
    return 'Valid ($sourceLabel)$until';
  }
}

/// The rule that stops a sale being saved with a coupon code the cashier typed
/// but never validated, or edited after validating.
class CouponEntryGate {
  CouponEntryGate._();

  static const String message =
      'Validate the coupon code, or clear it, before saving the receipt.';

  /// Returns a message for the cashier when the sale must not be saved yet,
  /// or null when it may go ahead.
  ///
  /// [typed] is what is in the coupon box. [applied] is the coupon the sale is
  /// currently using. They must agree: both empty, or the typed text (outer
  /// spaces trimmed) equals the applied code exactly.
  static String? blockMessage({
    required String typed,
    required AppliedCoupon? applied,
  }) {
    final text = typed.trim();
    if (text.isEmpty && applied == null) return null;
    if (applied != null && text == applied.code) return null;
    return message;
  }
}

/// Raised when saving a sale and the coupon it carries no longer passes the
/// check (used by another draft, expired, balance changed, voided). Nothing
/// was saved. [validation] holds the reason and the cashier message.
class CouponRejectedException implements Exception {
  final CouponValidation validation;
  const CouponRejectedException(this.validation);

  String get message => validation.message;

  @override
  String toString() => message;
}
