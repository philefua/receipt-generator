import 'package:flutter/material.dart';
import 'package:provider/provider.dart';
import 'package:share_plus/share_plus.dart';

import '../../../state/app_state_controller.dart';
import '../coupon_share.dart';

/// One "Share" button per message of up to 20 codes. Each opens WhatsApp (or
/// the phone's share sheet if WhatsApp cannot be opened) with the text ready.
class CouponShareButtons extends StatelessWidget {
  final List<String> codes;
  final double percent;
  final DateTime validUntil;

  const CouponShareButtons({
    super.key,
    required this.codes,
    required this.percent,
    required this.validUntil,
  });

  Future<void> _send(BuildContext context, String message) async {
    final messenger = ScaffoldMessenger.of(context);
    final opened = await CouponShare.open(message);
    if (opened) return;
    try {
      await SharePlus.instance.share(ShareParams(text: message));
    } catch (_) {
      messenger.showSnackBar(
        const SnackBar(
          content: Text('Could not open WhatsApp or the share sheet.'),
        ),
      );
    }
  }

  @override
  Widget build(BuildContext context) {
    final businessName = context
        .read<AppStateController>()
        .settings
        .businessName;
    final parts = CouponShare.messages(
      codes: codes,
      percent: percent,
      validUntil: validUntil,
      businessName: businessName,
    );
    return Wrap(
      spacing: 8,
      runSpacing: 8,
      children: [
        for (var i = 0; i < parts.length; i++)
          FilledButton.icon(
            onPressed: () => _send(context, parts[i]),
            icon: const Icon(Icons.share_outlined),
            label: Text(
              parts.length == 1
                  ? 'Share codes'
                  : 'Share part ${i + 1} of ${parts.length}',
            ),
          ),
      ],
    );
  }
}
