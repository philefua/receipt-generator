import 'package:flutter/material.dart';
import 'package:provider/provider.dart';

import '../../../services/whatsapp_share_service.dart';
import '../../../state/app_state_controller.dart';
import '../reminder_log.dart';
import '../reminder_logic.dart';

/// Steps through every customer who owes, one at a time. Tap "Open WhatsApp"
/// to get that customer's message ready in WhatsApp, press Send there, come
/// back, and the next customer is waiting.
class RemindAllPage extends StatefulWidget {
  final List<ReminderTarget> targets;

  const RemindAllPage({super.key, required this.targets});

  @override
  State<RemindAllPage> createState() => _RemindAllPageState();
}

class _RemindAllPageState extends State<RemindAllPage> {
  bool _includeToday = false;
  bool _busy = false;
  int _index = 0;
  int _opened = 0;
  int _skipped = 0;
  late List<ReminderTarget> _queue;

  @override
  void initState() {
    super.initState();
    _rebuildQueue();
  }

  void _rebuildQueue() {
    _queue = [
      for (final t in widget.targets)
        if (_includeToday || !ReminderLog.remindedToday(t.phone)) t,
    ];
    _index = 0;
    _opened = 0;
    _skipped = 0;
  }

  Future<void> _send(ReminderTarget t) async {
    setState(() => _busy = true);
    final settings = context.read<AppStateController>().settings;
    final result = await WhatsappShareService.instance.openWhatsAppChat(
      phoneNumber: t.phone,
      message: ReminderLogic.buildMessage(
        target: t,
        businessName: settings.businessName,
        currency: settings.currencySymbol,
      ),
    );
    if (result.success) await ReminderLog.markReminded(t.phone);
    if (!mounted) return;
    setState(() {
      _busy = false;
      if (result.success) {
        _opened++;
        _index++;
      }
    });
    if (!result.success) {
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(content: Text(result.message)),
      );
    }
  }

  void _skip() {
    setState(() {
      _skipped++;
      _index++;
    });
  }

  @override
  Widget build(BuildContext context) {
    final settings = context.read<AppStateController>().settings;
    final theme = Theme.of(context);
    final done = _index >= _queue.length;

    Widget body;
    if (widget.targets.isEmpty) {
      body = const Center(
        child: Padding(
          padding: EdgeInsets.all(24),
          child: Text('Nobody who owes has a WhatsApp number saved.'),
        ),
      );
    } else if (done) {
      body = Center(
        child: Padding(
          padding: const EdgeInsets.all(24),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              Icon(Icons.check_circle_outline,
                  size: 56, color: theme.colorScheme.primary),
              const SizedBox(height: 12),
              Text(
                _queue.isEmpty
                    ? 'Everyone who owes has already been reminded today.'
                    : 'All done. Reminders opened: $_opened. Skipped: '
                        '$_skipped.',
                textAlign: TextAlign.center,
              ),
              const SizedBox(height: 16),
              FilledButton(
                onPressed: () => Navigator.of(context).pop(),
                child: const Text('Close'),
              ),
            ],
          ),
        ),
      );
    } else {
      final t = _queue[_index];
      final message = ReminderLogic.buildMessage(
        target: t,
        businessName: settings.businessName,
        currency: settings.currencySymbol,
      );
      final last = ReminderLog.lastReminded(t.phone);
      body = ListView(
        padding: const EdgeInsets.all(16),
        children: [
          Text('Customer ${_index + 1} of ${_queue.length}',
              style: theme.textTheme.labelLarge),
          const SizedBox(height: 8),
          LinearProgressIndicator(value: _index / _queue.length),
          const SizedBox(height: 16),
          Card(
            child: Padding(
              padding: const EdgeInsets.all(16),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(t.name.isEmpty ? '(no name)' : t.name,
                      style: theme.textTheme.titleLarge),
                  const SizedBox(height: 4),
                  Text('+${t.phone}'),
                  const SizedBox(height: 8),
                  Text(
                    'Owes ${ReminderLogic.formatMoney(t.totalMinor, settings.currencySymbol)}',
                    style: theme.textTheme.titleMedium,
                  ),
                  for (final i in t.items)
                    Text('${i.code}: ${ReminderLogic.formatMoney(i.outstandingMinor, settings.currencySymbol)}'),
                  const SizedBox(height: 8),
                  Text(ReminderLogic.lastRemindedLabel(last, DateTime.now()),
                      style: theme.textTheme.bodySmall),
                ],
              ),
            ),
          ),
          const SizedBox(height: 12),
          Container(
            padding: const EdgeInsets.all(12),
            decoration: BoxDecoration(
              color: theme.colorScheme.surfaceContainerHighest,
              borderRadius: BorderRadius.circular(10),
            ),
            child: Text(message),
          ),
          const SizedBox(height: 16),
          FilledButton.icon(
            onPressed: _busy ? null : () => _send(t),
            icon: const Icon(Icons.chat_outlined),
            label: const Text('Open WhatsApp'),
          ),
          const SizedBox(height: 8),
          OutlinedButton(
            onPressed: _busy ? null : _skip,
            child: const Text('Skip this customer'),
          ),
        ],
      );
    }

    return Scaffold(
      appBar: AppBar(title: const Text('Remind all')),
      body: Column(
        children: [
          SwitchListTile(
            title: const Text('Include customers already reminded today'),
            value: _includeToday,
            onChanged: _busy
                ? null
                : (v) => setState(() {
                      _includeToday = v;
                      _rebuildQueue();
                    }),
          ),
          const Divider(height: 1),
          Expanded(child: body),
        ],
      ),
    );
  }
}