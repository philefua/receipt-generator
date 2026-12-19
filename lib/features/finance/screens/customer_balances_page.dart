import 'package:flutter/material.dart';
import 'package:hive/hive.dart';
import 'package:provider/provider.dart';

import '../../../models/receipt.dart';
import '../../../services/whatsapp_share_service.dart';
import '../../../state/app_state_controller.dart';
import '../balance_math.dart';
import '../balance_repository.dart';
import '../job_delivery.dart';
import '../legacy_link_repository.dart';
import '../reminder_log.dart';
import '../reminder_logic.dart';
import '../writeoff_totals.dart';
import 'remind_all_page.dart';
import 'settle_balances_page.dart';

class CustomerBalancesPage extends StatefulWidget {
  const CustomerBalancesPage({super.key});

  @override
  State<CustomerBalancesPage> createState() => _CustomerBalancesPageState();
}

class _CustomerBalancesPageState extends State<CustomerBalancesPage> {
  final repo = JobDeliveryRepository.instance;
  String query = '';

  String money(int k) => '\u20A6${(k / 100).toStringAsFixed(2)}';

  /// Opens the customer's WhatsApp chat with the reminder ready to send.
  /// Asks first when the same customer was already reminded today.
  Future<void> _remind(ReminderTarget target) async {
    final settings = context.read<AppStateController>().settings;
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
      if (again != true || !mounted) return;
    }
    final result = await WhatsappShareService.instance.openWhatsAppChat(
      phoneNumber: target.phone,
      message: ReminderLogic.buildMessage(
        target: target,
        businessName: settings.businessName,
        currency: settings.currencySymbol,
      ),
    );
    if (result.success) await ReminderLog.markReminded(target.phone);
    if (!mounted) return;
    setState(() {});
    if (!result.success) {
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(content: Text(result.message)),
      );
    }
  }

  @override
  Widget build(BuildContext context) {
    final all = Hive.isBoxOpen(BalanceRepository.receiptsBoxName)
        ? Hive.box<Receipt>(BalanceRepository.receiptsBoxName).values.toList()
        : <Receipt>[];
    final owed = BalanceRepository.outstandingByCode(all);
    final off = WriteoffTotals.read();
    final linked =
        LegacyLinkRepository.instance.adjustmentsFor(all).linkedCodes;
    final sales = all
        .where((r) => !r.isBalancePayment && !linked.contains(r.receiptCode))
        .toList()
      ..sort((a, b) => b.issuedAt.compareTo(a.issuedAt));
    final jobs = {
      for (final r in sales)
        r.receiptCode: CustomerJob(
            r.receiptCode,
            BalanceMath.toMinor(r.totalPayable),
            owed[r.receiptCode] ?? 0,
            off[r.receiptCode] ?? 0)
    };
    final totals = customerTotals(jobs.values, repo.isPending);
    final q = query.trim().toLowerCase();
    // Without a search, show only jobs that are pending or still owing.
    final shown = sales
        .where((r) => q.isEmpty
            ? repo.isPending(r.receiptCode) ||
                jobs[r.receiptCode]!.outstandingMinor > 0
            : '${r.receiptCode} ${r.customerName}'.toLowerCase().contains(q))
        .toList();

    // Customers who owe, grouped by WhatsApp number, for the reminders.
    final targets = ReminderLogic.targets([
      for (final r in sales)
        OwingSale(
          code: r.receiptCode,
          issuedAt: r.issuedAt,
          customerName: r.customerName,
          customerWhatsapp: r.customerWhatsapp,
          outstandingMinor: jobs[r.receiptCode]!.outstandingMinor,
        ),
    ]);
    final targetByPhone = {for (final t in targets) t.phone: t};
    final now = DateTime.now();

    return Scaffold(
      appBar: AppBar(
        title: const Text('Customer deposits and receivables'),
        actions: [
          TextButton.icon(
            onPressed: targets.isEmpty
                ? null
                : () async {
                    await Navigator.of(context).push(MaterialPageRoute(
                        builder: (_) => RemindAllPage(targets: targets)));
                    if (mounted) setState(() {});
                  },
            icon: const Icon(Icons.campaign_outlined),
            label: Text('Remind all (${targets.length})'),
          ),
        ],
      ),
      body: Column(
        children: [
          ListTile(
            title: Text('Customer deposits: ${money(totals.deposits)}'),
            subtitle: Text('Receivables: ${money(totals.receivables)}'),
            trailing: TextButton(
              onPressed: () async {
                await Navigator.of(context).push(MaterialPageRoute(
                    builder: (_) => const SettleBalancesPage()));
                if (mounted) setState(() {});
              },
              child: const Text('Write off'),
            ),
          ),
          Padding(
            padding: const EdgeInsets.symmetric(horizontal: 16),
            child: TextField(
              decoration: const InputDecoration(
                  labelText: 'Find any receipt number or customer'),
              onChanged: (v) => setState(() => query = v),
            ),
          ),
          Expanded(
            child: ListView.builder(
              itemCount: shown.length,
              itemBuilder: (_, i) {
                final r = shown[i];
                final job = jobs[r.receiptCode]!;
                final pending = repo.isPending(r.receiptCode);
                final target = job.outstandingMinor > 0
                    ? targetByPhone[
                        ReminderLogic.normalizePhone(r.customerWhatsapp)]
                    : null;
                final detail = 'Paid ${money(job.paidMinor)} \u00B7 '
                    'Owing ${money(job.outstandingMinor)} \u00B7 '
                    '${pending ? 'Not delivered' : 'Delivered'}';
                return ListTile(
                  isThreeLine: target != null,
                  title: Text('${r.receiptCode}  ${r.customerName}'),
                  subtitle: Text(target == null
                      ? detail
                      : '$detail\n${ReminderLogic.lastRemindedLabel(ReminderLog.lastReminded(target.phone), now)}'),
                  trailing: Row(
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      if (target != null)
                        IconButton(
                          tooltip: 'Remind on WhatsApp',
                          icon: const Icon(Icons.chat_outlined),
                          onPressed: () => _remind(target),
                        ),
                      TextButton(
                        onPressed: () async {
                          if (pending) {
                            await repo.markDelivered(
                                r.receiptCode, DateTime.now());
                          } else {
                            await repo.markPending(r.receiptCode);
                          }
                          if (mounted) setState(() {});
                        },
                        child: Text(pending ? 'Delivered' : 'Not delivered'),
                      ),
                    ],
                  ),
                );
              },
            ),
          ),
        ],
      ),
    );
  }
}