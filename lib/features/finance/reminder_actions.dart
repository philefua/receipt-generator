import 'package:flutter/material.dart';
import 'package:provider/provider.dart';

import '../../services/whatsapp_share_service.dart';
import '../../state/app_state_controller.dart';
import 'balance_repository.dart';
import 'reminder_log.dart';
import 'reminder_logic.dart';

/// What the cashier screens do to remind a customer who owes. Shared by the
/// Balance Payment screen (the main place) and anything else that needs it.
class ReminderActions {
  ReminderActions._();

  /// Every customer who owes and has a usable WhatsApp number, grouped by
  /// number, biggest debt first. Uses the same "who still owes" rules as the
  /// Balance Payment screen, so write-offs and linked old receipts are
  /// respected.
  static List<ReminderTarget> owingTargets() {
    final open = BalanceRepository.instance.openBalances();
    return ReminderLogic.targets([
      for (final o in open)
        OwingSale(
          code: o.sale.receiptCode,
          issuedAt: o.sale.issuedAt,
          customerName: o.sale.customerName,
          customerWhatsapp: o.sale.customerWhatsapp,
          outstandingMinor: o.outstandingMinor,
        ),
    ]);
  }

  /// Opens the customer's WhatsApp chat with the reminder ready to send. Asks
  /// first when the same customer was already reminded today. True when
  /// WhatsApp was opened.
  static Future<bool> remind(
    BuildContext context,
    ReminderTarget target,
  ) async {
    final settings = context.read<AppStateController>().settings;
    final messenger = ScaffoldMessenger.of(context);
    if (ReminderLog.remindedToday(target.phone)) {
      final who = target.name.isEmpty ? 'This customer' : target.name;
      final again = await showDialog<bool>(
        context: context,
        builder: (ctx) => AlertDialog(
          title: const Text('Already reminded today'),
          content: Text('$who was already reminded today. '
              'Send another reminder?'),
          actions: [
            TextButton(
              onPressed: () => Navigator.of(ctx).pop(false),
              child: const Text('Cancel'),
            ),
            FilledButton(
              onPressed: () => Navigator.of(ctx).pop(true),
              child: const Text('Send again'),
            ),
          ],
        ),
      );
      if (again != true) return false;
    }
    final result = await WhatsappShareService.instance.openWhatsAppChat(
      phoneNumber: target.phone,
      message: ReminderLogic.buildMessage(
        target: target,
        businessName: settings.businessName,
        currency: settings.currencySymbol,
      ),
    );
    if (result.success) {
      await ReminderLog.markReminded(target.phone);
    } else {
      messenger.showSnackBar(SnackBar(content: Text(result.message)));
    }
    return result.success;
  }
}