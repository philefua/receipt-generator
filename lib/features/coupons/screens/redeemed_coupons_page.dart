import 'package:flutter/material.dart';
import 'package:provider/provider.dart';

import '../../../state/app_state_controller.dart';
import '../coupon_records.dart';
import '../coupon_service.dart';
import '../coupon_share.dart';

/// Manager-only list of every coupon used on a sale, newest first, for
/// settling disputes. Built from the receipts alone: a code counts as used
/// when a receipt saved after the coupon update carries it.
class RedeemedCouponsPage extends StatefulWidget {
  const RedeemedCouponsPage({super.key});

  @override
  State<RedeemedCouponsPage> createState() => _RedeemedCouponsPageState();
}

class _RedeemedCouponsPageState extends State<RedeemedCouponsPage> {
  final _search = TextEditingController();
  late final List<RedeemedCoupon> _all;

  @override
  void initState() {
    super.initState();
    _all = CouponRecords.redeemedFromHive();
  }

  @override
  void dispose() {
    _search.dispose();
    super.dispose();
  }

  String _time(DateTime d) =>
      '${d.hour.toString().padLeft(2, '0')}:${d.minute.toString().padLeft(2, '0')}';

  @override
  Widget build(BuildContext context) {
    final currency = context.read<AppStateController>().settings.currencySymbol;
    final shown = CouponRecords.filter(_all, _search.text);
    return Scaffold(
      appBar: AppBar(title: const Text('Redeemed Coupons')),
      body: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Padding(
            padding: const EdgeInsets.fromLTRB(16, 16, 16, 8),
            child: TextField(
              controller: _search,
              onChanged: (_) => setState(() {}),
              decoration: const InputDecoration(
                labelText: 'Search code, receipt, customer or number',
                prefixIcon: Icon(Icons.search),
                border: OutlineInputBorder(),
              ),
            ),
          ),
          Padding(
            padding: const EdgeInsets.symmetric(horizontal: 16),
            child: Text(
              _all.isEmpty
                  ? 'No coupon has been used yet.'
                  : '${shown.length} of ${_all.length} used coupons',
            ),
          ),
          const SizedBox(height: 8),
          Expanded(
            child: ListView.builder(
              padding: const EdgeInsets.fromLTRB(16, 0, 16, 16),
              itemCount: shown.length,
              itemBuilder: (context, i) {
                final e = shown[i];
                return Card(
                  child: ListTile(
                    title: SelectableText(e.code),
                    subtitle: Text(
                      '${e.sourceLabel}, ${CouponShare.formatPercent(e.appliedPercent)}% '
                      '($currency${e.discountAmount.toStringAsFixed(2)} off)\n'
                      'Used ${CouponValidation.formatDate(e.usedOn)} ${_time(e.usedOn)} '
                      'on receipt ${e.receiptCode}\n'
                      'Customer: ${e.customerName} ${e.customerWhatsapp}'
                      '${e.cashierName.isEmpty ? '' : '\nCashier: ${e.cashierName}'}',
                    ),
                    isThreeLine: true,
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
