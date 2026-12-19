import 'package:flutter/material.dart';

import '../reminder_actions.dart';
import '../reminder_log.dart';
import '../reminder_logic.dart';

/// Shown on the Balance Payment screen under a customer who owes: one tap
/// opens their WhatsApp chat with the reminder ready, and a small line says
/// when they were last reminded.
class OwingReminderButton extends StatefulWidget {
  final String whatsapp;

  const OwingReminderButton({super.key, required this.whatsapp});

  @override
  State<OwingReminderButton> createState() => _OwingReminderButtonState();
}

class _OwingReminderButtonState extends State<OwingReminderButton> {
  @override
  Widget build(BuildContext context) {
    final phone = ReminderLogic.normalizePhone(widget.whatsapp);
    ReminderTarget? target;
    for (final t in ReminderActions.owingTargets()) {
      if (t.phone == phone) {
        target = t;
        break;
      }
    }
    final small = Theme.of(context).textTheme.bodySmall;
    if (target == null) {
      return Padding(
        padding: const EdgeInsets.only(top: 8),
        child: Text(
          'No WhatsApp number saved for this customer.',
          textAlign: TextAlign.center,
          style: small,
        ),
      );
    }
    final found = target;
    return Padding(
      padding: const EdgeInsets.only(top: 8),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          OutlinedButton.icon(
            onPressed: () async {
              await ReminderActions.remind(context, found);
              if (mounted) setState(() {});
            },
            icon: const Icon(Icons.chat_outlined),
            label: const Text('Remind customer on WhatsApp'),
          ),
          Padding(
            padding: const EdgeInsets.only(top: 4),
            child: Text(
              ReminderLogic.lastRemindedLabel(
                ReminderLog.lastReminded(found.phone),
                DateTime.now(),
              ),
              textAlign: TextAlign.center,
              style: small,
            ),
          ),
        ],
      ),
    );
  }
}