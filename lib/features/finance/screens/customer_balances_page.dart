import 'package:flutter/material.dart';
import 'package:hive/hive.dart';

import '../../../models/receipt.dart';
import '../balance_math.dart';
import '../balance_repository.dart';
import '../job_delivery.dart';
import '../legacy_link_repository.dart';
import '../writeoff_totals.dart';
import 'settle_balances_page.dart';

class CustomerBalancesPage extends StatefulWidget {
  const CustomerBalancesPage({super.key});

  @override
  State<CustomerBalancesPage> createState() => _CustomerBalancesPageState();
}

class _CustomerBalancesPageState extends State<CustomerBalancesPage> {
  final repo = JobDeliveryRepository.instance;
  String query = '';

  String money(int k) => '₦${(k / 100).toStringAsFixed(2)}';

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

    return Scaffold(
      appBar: AppBar(title: const Text('Customer deposits and receivables')),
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
                return ListTile(
                  title: Text('${r.receiptCode}  ${r.customerName}'),
                  subtitle: Text('Paid ${money(job.paidMinor)} · '
                      'Owing ${money(job.outstandingMinor)} · '
                      '${pending ? 'Not delivered' : 'Delivered'}'),
                  trailing: TextButton(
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
                );
              },
            ),
          ),
        ],
      ),
    );
  }
}
