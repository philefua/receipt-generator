import 'package:flutter/material.dart';
import 'package:intl/intl.dart';

import '../balance_math.dart';
import '../balance_repository.dart';
import '../reminder_actions.dart';
import '../reminder_log.dart';
import '../reminder_logic.dart';
import '../screens/remind_all_page.dart';

/// The cashier's list of customers who still owe. Tap a row to pick that
/// receipt for a balance payment, tap the WhatsApp icon to remind the
/// customer, or tap "Remind all" to go through everyone one after another.
/// Closes with the receipt code when a row is picked.
class OwingCustomersSheet extends StatefulWidget {
  final List<OpenBalance> open;
  final String currency;

  const OwingCustomersSheet({
    super.key,
    required this.open,
    required this.currency,
  });

  @override
  State<OwingCustomersSheet> createState() => _OwingCustomersSheetState();
}

class _OwingCustomersSheetState extends State<OwingCustomersSheet> {
  @override
  Widget build(BuildContext context) {
    final dateFormat = DateFormat('d MMM yyyy');
    final now = DateTime.now();
    final targets = ReminderActions.owingTargets();
    final byPhone = {for (final t in targets) t.phone: t};

    Widget row(OpenBalance o) {
      final target =
          byPhone[ReminderLogic.normalizePhone(o.sale.customerWhatsapp)];
      final base =
          '${o.sale.receiptCode} \u2022 ${dateFormat.format(o.sale.issuedAt)}';
      final second = target == null
          ? 'No WhatsApp number saved'
          : ReminderLogic.lastRemindedLabel(
              ReminderLog.lastReminded(target.phone), now);
      return ListTile(
        isThreeLine: true,
        title: Text(o.sale.customerName.isNotEmpty
            ? o.sale.customerName
            : 'Walk-in customer'),
        subtitle: Text('$base\n$second'),
        trailing: Row(
          mainAxisSize: MainAxisSize.min,
          children: [
            Text(
              '${widget.currency}${BalanceMath.fromMinor(o.outstandingMinor).toStringAsFixed(2)}',
              style: const TextStyle(fontWeight: FontWeight.bold),
            ),
            if (target != null)
              IconButton(
                tooltip: 'Remind on WhatsApp',
                icon: const Icon(Icons.chat_outlined),
                onPressed: () async {
                  await ReminderActions.remind(context, target);
                  if (mounted) setState(() {});
                },
              ),
          ],
        ),
        onTap: () => Navigator.of(context).pop(o.sale.receiptCode),
      );
    }

    return SafeArea(
      child: ConstrainedBox(
        constraints: BoxConstraints(
          maxHeight: MediaQuery.of(context).size.height * 0.7,
        ),
        child: ListView(
          shrinkWrap: true,
          children: [
            Padding(
              padding: const EdgeInsets.fromLTRB(16, 8, 8, 0),
              child: Row(
                children: [
                  const Expanded(
                    child: Text(
                      'Customers who still owe',
                      style:
                          TextStyle(fontSize: 16, fontWeight: FontWeight.bold),
                    ),
                  ),
                  TextButton.icon(
                    onPressed: targets.isEmpty
                        ? null
                        : () async {
                            await Navigator.of(context).push(
                              MaterialPageRoute(
                                builder: (_) => RemindAllPage(targets: targets),
                              ),
                            );
                            if (mounted) setState(() {});
                          },
                    icon: const Icon(Icons.campaign_outlined),
                    label: Text('Remind all (${targets.length})'),
                  ),
                ],
              ),
            ),
            for (final o in widget.open) row(o),
          ],
        ),
      ),
    );
  }
}