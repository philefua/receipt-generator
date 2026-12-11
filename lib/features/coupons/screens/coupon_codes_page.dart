import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:provider/provider.dart';

import '../../../state/app_state_controller.dart';
import '../../finance/screens/backup_page.dart';
import '../coupon_admin.dart';
import '../coupon_boxes.dart';
import '../coupon_math.dart';
import '../coupon_service.dart';
import '../coupon_share.dart';
import '../trusted_clock.dart';
import 'coupon_batch_page.dart';
import 'coupon_settings_page.dart';
import 'coupon_share_buttons.dart';
import 'redeemed_coupons_page.dart';

/// Manager-only: make batches of discount codes, share them, and see how each
/// batch is being used. Reached from the Finance card in the Manager Backend,
/// behind the manager password.
class CouponCodesPage extends StatefulWidget {
  const CouponCodesPage({super.key});

  @override
  State<CouponCodesPage> createState() => _CouponCodesPageState();
}

class _CouponCodesPageState extends State<CouponCodesPage> {
  final _quantity = TextEditingController();
  final _percent = TextEditingController();

  bool _busy = false;
  String? _error;
  CouponBatchResult? _result;

  @override
  void dispose() {
    _quantity.dispose();
    _percent.dispose();
    super.dispose();
  }

  void _snack(String text) {
    ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text(text)));
  }

  Future<void> _generate() async {
    final quantity = int.tryParse(_quantity.text.trim());
    final percent = double.tryParse(_percent.text.trim().replaceAll(',', '.'));
    final problem = CouponMath.validateBatchInput(
      quantity: quantity,
      percent: percent,
    );
    if (problem != null || quantity == null || percent == null) {
      setState(() => _error = problem ?? 'Check the numbers and try again.');
      return;
    }
    setState(() {
      _busy = true;
      _error = null;
    });
    try {
      // Saved first. Sharing happens afterwards, so a cancelled or failed
      // share never loses the codes.
      final result = await CouponService.instance.generateBatch(
        quantity: quantity,
        percent: percent,
      );
      if (!mounted) return;
      setState(() {
        _result = result;
        _quantity.clear();
        _percent.clear();
      });
      await _offerBackup(result.codes.length);
    } on CouponException catch (e) {
      if (mounted) setState(() => _error = e.message);
    } catch (e) {
      if (mounted) setState(() => _error = 'Could not generate the codes: $e');
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  /// A batch made after the last backup is lost if the tablet is wiped, so
  /// suggest a backup now. It can be dismissed and never blocks sharing.
  Future<void> _offerBackup(int count) async {
    if (!mounted) return;
    final choice = await showDialog<String>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: const Text('Back up now?'),
        content: Text(
          '$count new codes were saved on this tablet. A batch made after your last backup is lost if the tablet is wiped, so it is a good idea to back up now.',
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.of(ctx).pop('later'),
            child: const Text('Later'),
          ),
          FilledButton(
            onPressed: () => Navigator.of(ctx).pop('backup'),
            child: const Text('Back up now'),
          ),
        ],
      ),
    );
    if (choice == 'backup' && mounted) {
      await Navigator.of(context)
          .push(MaterialPageRoute(builder: (_) => const ManagerBackupPage()));
    }
  }

  Future<void> _resetDateCheck() async {
    final controller = context.read<AppStateController>();
    final password = TextEditingController();
    final go = await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: const Text('Reset date check'),
        content: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            const Text(
              'Only do this if the tablet\'s date was once set far too far ahead and is correct now.\n\nAn incorrect date can make expired coupons valid again, or make valid coupons expire early.',
            ),
            const SizedBox(height: 12),
            TextField(
              controller: password,
              obscureText: true,
              decoration: const InputDecoration(labelText: 'Manager password'),
            ),
          ],
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.of(ctx).pop(false),
            child: const Text('Cancel'),
          ),
          FilledButton(
            onPressed: () => Navigator.of(ctx).pop(true),
            child: const Text('Reset'),
          ),
        ],
      ),
    );
    if (go != true || !mounted) return;
    if (!controller.verifyManagerPassword(password.text)) {
      _snack('Wrong Manager password. Nothing was changed.');
      return;
    }
    await TrustedClock.instance.resetToDeviceDate();
    if (!mounted) return;
    setState(() {});
    _snack(
      TrustedClock.instance.deviceDateIsBehind
          ? 'Reset done, but a saved record is dated later than this tablet, so the date cannot go lower than that.'
          : 'Date check reset.',
    );
  }

  Widget _dateNotice(BuildContext context) {
    final trusted = TrustedClock.instance.trustedToday();
    return Card(
      color: Theme.of(context).colorScheme.errorContainer,
      child: Padding(
        padding: const EdgeInsets.all(16),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Text(
              'This tablet\'s date is behind the last recorded date (${CouponValidation.formatDate(trusted)}). Coupon expiry uses the later date. Check the tablet\'s date.',
            ),
            const SizedBox(height: 8),
            OutlinedButton(
              onPressed: _resetDateCheck,
              child: const Text('Reset date check'),
            ),
          ],
        ),
      ),
    );
  }

  Widget _generateCard(BuildContext context) {
    return Card(
      child: Padding(
        padding: const EdgeInsets.all(16),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Text(
              'Make a batch of codes',
              style: Theme.of(context).textTheme.titleMedium,
            ),
            const SizedBox(height: 4),
            Text(
              'Every code in a batch gives the same discount and can be used once. Codes are valid for ${CouponBoxes.settings.couponValidityDays} days.',
            ),
            const SizedBox(height: 12),
            TextField(
              controller: _quantity,
              keyboardType: TextInputType.number,
              inputFormatters: [FilteringTextInputFormatter.digitsOnly],
              decoration: const InputDecoration(
                labelText: 'How many codes (1 to 200)',
                border: OutlineInputBorder(),
              ),
            ),
            const SizedBox(height: 12),
            TextField(
              controller: _percent,
              keyboardType: const TextInputType.numberWithOptions(
                decimal: true,
              ),
              decoration: const InputDecoration(
                labelText: 'Discount % (0.5 to 50, e.g. 2.5)',
                border: OutlineInputBorder(),
              ),
            ),
            if (_error != null) ...[
              const SizedBox(height: 8),
              Text(
                _error!,
                style: TextStyle(color: Theme.of(context).colorScheme.error),
              ),
            ],
            const SizedBox(height: 12),
            FilledButton.icon(
              onPressed: _busy ? null : _generate,
              icon: const Icon(Icons.confirmation_number_outlined),
              label: Text(_busy ? 'Making codes...' : 'Generate codes'),
            ),
          ],
        ),
      ),
    );
  }

  Widget _resultCard(BuildContext context, CouponBatchResult result) {
    final batch = result.batch;
    final validUntil = result.codes.first.expiresOn;
    return Card(
      child: Padding(
        padding: const EdgeInsets.all(16),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Text(
              '${batch.quantity} codes saved, ${CouponShare.formatPercent(batch.discountPercent)}% each',
              style: Theme.of(context).textTheme.titleMedium,
            ),
            Text('Valid until ${CouponValidation.formatDate(validUntil)}'),
            const SizedBox(height: 8),
            CouponShareButtons(
              codes: [for (final c in result.codes) c.code],
              percent: batch.discountPercent,
              validUntil: validUntil,
            ),
            const SizedBox(height: 12),
            SelectableText(result.codes.map((c) => c.code).join('\n')),
          ],
        ),
      ),
    );
  }

  /// Settings and the Redeemed coupons list.
  Widget _linksCard(BuildContext context) {
    final settings = CouponBoxes.settings;
    return Card(
      child: Padding(
        padding: const EdgeInsets.all(16),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Text(
              settings.receiptCouponPercent <= 0
                  ? 'Receipt-code discounts are off: new receipts give no coupon discount. Coupons are valid for ${settings.couponValidityDays} days.'
                  : 'Receipt codes are worth ${CouponShare.formatPercent(settings.receiptCouponPercent)}%. Coupons are valid for ${settings.couponValidityDays} days.',
            ),
            const SizedBox(height: 8),
            Wrap(
              spacing: 8,
              runSpacing: 8,
              children: [
                OutlinedButton.icon(
                  onPressed: () async {
                    await Navigator.of(context).push(
                      MaterialPageRoute(
                        builder: (_) => const CouponSettingsPage(),
                      ),
                    );
                    if (mounted) setState(() {});
                  },
                  icon: const Icon(Icons.tune),
                  label: const Text('Coupon settings'),
                ),
                OutlinedButton.icon(
                  onPressed: () => Navigator.of(context).push(
                    MaterialPageRoute(
                      builder: (_) => const RedeemedCouponsPage(),
                    ),
                  ),
                  icon: const Icon(Icons.receipt_long_outlined),
                  label: const Text('Redeemed coupons'),
                ),
              ],
            ),
          ],
        ),
      ),
    );
  }

  Widget _history(BuildContext context) {
    final batches = CouponAdmin.instance.batches();
    if (batches.isEmpty) {
      return const Padding(
        padding: EdgeInsets.symmetric(vertical: 8),
        child: Text('No batches yet.'),
      );
    }
    return Column(
      children: [
        for (final s in batches)
          Card(
            child: ListTile(
              title: Text(
                '${CouponValidation.formatDate(s.batch.createdAt)}: ${s.batch.quantity} codes, ${CouponShare.formatPercent(s.batch.discountPercent)}%',
              ),
              subtitle: Text(
                'Valid until ${CouponValidation.formatDate(s.lastValidDay)}\nUnused ${s.unused}, used ${s.used}, expired ${s.expired}, voided ${s.voided}',
              ),
              isThreeLine: true,
              trailing: const Icon(Icons.chevron_right),
              onTap: () async {
                await Navigator.of(context).push(
                  MaterialPageRoute(
                    builder: (_) => CouponBatchPage(batchId: s.batch.batchId),
                  ),
                );
                if (mounted) setState(() {});
              },
            ),
          ),
      ],
    );
  }

  @override
  Widget build(BuildContext context) {
    final ready = CouponBoxes.codes != null && CouponBoxes.batches != null;
    return Scaffold(
      appBar: AppBar(title: const Text('Coupon Codes')),
      body: !ready
          ? const Center(
              child: Padding(
                padding: EdgeInsets.all(24),
                child: Text(
                  'Coupon data could not be opened on this device. The rest of the app is not affected.',
                ),
              ),
            )
          : ListView(
              padding: const EdgeInsets.all(16),
              children: [
                if (TrustedClock.instance.deviceDateIsBehind) ...[
                  _dateNotice(context),
                  const SizedBox(height: 16),
                ],
                _linksCard(context),
                const SizedBox(height: 16),
                _generateCard(context),
                if (_result != null) ...[
                  const SizedBox(height: 16),
                  _resultCard(context, _result!),
                ],
                const SizedBox(height: 24),
                Text(
                  'Batch history',
                  style: Theme.of(context).textTheme.titleMedium,
                ),
                const SizedBox(height: 8),
                _history(context),
              ],
            ),
    );
  }
}
