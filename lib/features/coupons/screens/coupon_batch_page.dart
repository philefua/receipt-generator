import 'package:flutter/material.dart';

import '../coupon_admin.dart';
import '../coupon_boxes.dart';
import '../coupon_service.dart';
import '../coupon_share.dart';
import '../models/coupon_batch.dart';
import 'coupon_share_buttons.dart';

/// Manager-only: the codes of one batch. Re-share the codes that can still be
/// used, or void one unused code.
class CouponBatchPage extends StatefulWidget {
  final String batchId;

  const CouponBatchPage({super.key, required this.batchId});

  @override
  State<CouponBatchPage> createState() => _CouponBatchPageState();
}

class _CouponBatchPageState extends State<CouponBatchPage> {
  void _snack(String text) {
    ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text(text)));
  }

  Future<void> _void(String code) async {
    final sure = await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: const Text('Void this code?'),
        content: Text('$code will stop working. This cannot be undone.'),
        actions: [
          TextButton(
            onPressed: () => Navigator.of(ctx).pop(false),
            child: const Text('Cancel'),
          ),
          FilledButton(
            onPressed: () => Navigator.of(ctx).pop(true),
            child: const Text('Void code'),
          ),
        ],
      ),
    );
    if (sure != true || !mounted) return;
    final problem = await CouponAdmin.instance.voidCode(code);
    if (!mounted) return;
    setState(() {});
    _snack(problem ?? 'Code voided.');
  }

  String _statusText(CouponRow row) {
    switch (row.state) {
      case CouponState.active:
        return 'Unused';
      case CouponState.used:
        return 'Used on ${CouponValidation.formatDate(row.usedOn ?? row.code.createdAt)}';
      case CouponState.expired:
        return 'Expired on ${CouponValidation.formatDate(row.code.expiresOn)}';
      case CouponState.voided:
        return 'Voided';
    }
  }

  @override
  Widget build(BuildContext context) {
    final CouponBatch? batch = CouponBoxes.batches?.get(widget.batchId);
    if (batch == null) {
      return Scaffold(
        appBar: AppBar(title: const Text('Coupon batch')),
        body: const Center(child: Text('This batch could not be found.')),
      );
    }

    final rows = CouponAdmin.instance.rowsForBatch(widget.batchId);
    final shareable = [
      for (final r in rows)
        if (r.state == CouponState.active) r.code,
    ];
    final validUntil = rows.isEmpty
        ? batch.createdAt
        : rows.first.code.expiresOn;

    return Scaffold(
      appBar: AppBar(title: const Text('Coupon batch')),
      body: ListView(
        padding: const EdgeInsets.all(16),
        children: [
          Card(
            child: Padding(
              padding: const EdgeInsets.all(16),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(
                    '${batch.quantity} codes, ${CouponShare.formatPercent(batch.discountPercent)}% each',
                    style: Theme.of(context).textTheme.titleMedium,
                  ),
                  const SizedBox(height: 4),
                  Text(
                    'Made on ${CouponValidation.formatDate(batch.createdAt)}',
                  ),
                  Text(
                    'Valid until ${CouponValidation.formatDate(validUntil)}',
                  ),
                ],
              ),
            ),
          ),
          const SizedBox(height: 16),
          Card(
            child: Padding(
              padding: const EdgeInsets.all(16),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(
                    'Share again',
                    style: Theme.of(context).textTheme.titleMedium,
                  ),
                  const SizedBox(height: 8),
                  if (shareable.isEmpty)
                    const Text(
                      'No unused, unexpired codes left to share in this batch.',
                    )
                  else ...[
                    Text(
                      '${shareable.length} codes can still be used. Used, voided and expired codes are left out.',
                    ),
                    const SizedBox(height: 8),
                    CouponShareButtons(
                      codes: [for (final c in shareable) c.code],
                      percent: batch.discountPercent,
                      validUntil: validUntil,
                    ),
                  ],
                ],
              ),
            ),
          ),
          const SizedBox(height: 16),
          Text('Codes', style: Theme.of(context).textTheme.titleMedium),
          const SizedBox(height: 8),
          for (final row in rows)
            Card(
              child: ListTile(
                title: SelectableText(row.code.code),
                subtitle: Text(_statusText(row)),
                trailing: row.state == CouponState.active
                    ? TextButton(
                        onPressed: () => _void(row.code.code),
                        child: const Text('Void'),
                      )
                    : null,
              ),
            ),
        ],
      ),
    );
  }
}
