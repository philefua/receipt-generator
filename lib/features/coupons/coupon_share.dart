import 'package:url_launcher/url_launcher.dart';

import 'coupon_service.dart';

/// Builds and sends the plain-text messages that carry manager codes.
class CouponShare {
  CouponShare._();

  /// About this many codes go in one message, so each stays under the
  /// wa.me link length limit.
  static const int codesPerMessage = 20;

  /// 10 -> "10", 2.5 -> "2.5".
  static String formatPercent(double percent) =>
      percent == percent.roundToDouble()
      ? percent.toStringAsFixed(0)
      : percent.toStringAsFixed(1);

  /// One message per group of [perMessage] codes. Each message names the
  /// quantity, the percent and the last valid day, and says "Part i of n"
  /// when there is more than one.
  static List<String> messages({
    required List<String> codes,
    required double percent,
    required DateTime validUntil,
    String businessName = '',
    int perMessage = codesPerMessage,
  }) {
    if (codes.isEmpty) return <String>[];
    final size = perMessage < 1 ? 1 : perMessage;
    final parts = <List<String>>[
      for (var i = 0; i < codes.length; i += size)
        codes.sublist(i, i + size > codes.length ? codes.length : i + size),
    ];
    final name = businessName.trim();
    final title = name.isEmpty ? 'Coupon codes' : '$name coupon codes';
    final until = CouponValidation.formatDate(validUntil);

    return [
      for (var i = 0; i < parts.length; i++)
        [
          title,
          '${codes.length} codes, ${formatPercent(percent)}% off each',
          'Valid until $until',
          if (parts.length > 1) 'Part ${i + 1} of ${parts.length}',
          '',
          ...parts[i],
        ].join('\n'),
    ];
  }

  /// Opens WhatsApp with [message] ready to send to a contact the manager
  /// picks. Returns false when WhatsApp could not be opened.
  static Future<bool> open(String message) async {
    try {
      final uri = Uri.parse(
        'https://wa.me/?text=${Uri.encodeComponent(message)}',
      );
      return await launchUrl(uri, mode: LaunchMode.externalApplication);
    } catch (_) {
      return false;
    }
  }
}
