import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import '../coupon_boxes.dart';
import '../coupon_math.dart';
import '../coupon_share.dart';
import '../models/coupon_settings.dart';

/// Manager-only: the receipt-code discount % and how many days a coupon
/// stays valid. Reached from the Coupon Codes screen, behind the manager
/// password.
///
/// Both settings apply only to receipts saved and codes generated after the
/// change. Every earlier receipt and batch keeps the values it was created
/// with, because those are stored on the records themselves.
///
/// A receipt-code discount of 0 turns receipt-code discounts off: receipts
/// saved while it is 0 carry no coupon offer and their codes are refused.
/// Setting a percent again turns them back on for receipts saved from then.
class CouponSettingsPage extends StatefulWidget {
  const CouponSettingsPage({super.key});

  @override
  State<CouponSettingsPage> createState() => _CouponSettingsPageState();
}

class _CouponSettingsPageState extends State<CouponSettingsPage> {
  late CouponSettings _current;
  final _percent = TextEditingController();
  final _days = TextEditingController();
  String? _error;
  bool _saving = false;

  @override
  void initState() {
    super.initState();
    _load();
  }

  void _load() {
    _current = CouponBoxes.settings;
    _percent.text = CouponShare.formatPercent(_current.receiptCouponPercent);
    _days.text = _current.couponValidityDays.toString();
  }

  /// "5%", or "Off (0%)" when receipt codes give no discount.
  static String _percentLabel(double percent) => percent <= 0
      ? 'Off (0%)'
      : '${CouponShare.formatPercent(percent)}%';

  @override
  void dispose() {
    _percent.dispose();
    _days.dispose();
    super.dispose();
  }

  Future<void> _save() async {
    final percent = double.tryParse(_percent.text.trim().replaceAll(',', '.'));
    final days = int.tryParse(_days.text.trim());
    final problem = CouponMath.validateSettingsInput(
      receiptPercent: percent,
      validityDays: days,
    );
    if (problem != null || percent == null || days == null) {
      setState(() => _error = problem ?? 'Check the numbers and try again.');
      return;
    }
    final rounded = CouponMath.roundPercent(percent);
    if (rounded == _current.receiptCouponPercent &&
        days == _current.couponValidityDays) {
      setState(() => _error = 'Nothing has changed.');
      return;
    }

    final String effect;
    if (rounded <= 0) {
      effect =
          'Receipts saved from now on will have no coupon discount: they print no coupon offer and their codes cannot be used as coupons, even after you turn discounts back on. Receipts saved earlier keep their discount. Manager codes are not affected.';
    } else if (_current.receiptCouponPercent <= 0) {
      effect =
          'Receipt-code discounts come back on for receipts saved from now on. Receipts saved while discounts were off stay without a discount.';
    } else {
      effect =
          'These apply only to receipts saved and codes generated from now on. Earlier receipts and batches keep the discount and validity they were made with.';
    }

    final go = await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: const Text('Save coupon settings?'),
        content: Text(
          'Receipt-code discount: ${_percentLabel(rounded)}\n'
          'Coupon validity: $days days\n\n'
          '$effect',
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.of(ctx).pop(false),
            child: const Text('Cancel'),
          ),
          FilledButton(
            onPressed: () => Navigator.of(ctx).pop(true),
            child: const Text('Save'),
          ),
        ],
      ),
    );
    if (go != true || !mounted) return;

    setState(() {
      _saving = true;
      _error = null;
    });
    var saved = false;
    try {
      saved = await CouponBoxes.saveSettings(
        CouponSettings(
          receiptCouponPercent: rounded,
          couponPrefix: _current.couponPrefix,
          couponValidityDays: days,
        ),
      );
    } catch (_) {
      saved = false;
    }
    if (!mounted) return;
    setState(() {
      _saving = false;
      if (saved) {
        _load();
      } else {
        _error = 'The settings could not be saved. Nothing was changed.';
      }
    });
    if (saved) {
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(content: Text('Coupon settings saved.')),
      );
    }
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    return Scaffold(
      appBar: AppBar(title: const Text('Coupon Settings')),
      body: ListView(
        padding: const EdgeInsets.all(16),
        children: [
          Card(
            child: Padding(
              padding: const EdgeInsets.all(16),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  Text('Now in use', style: theme.textTheme.titleMedium),
                  const SizedBox(height: 4),
                  Text(
                    'Receipt-code discount: ${_percentLabel(_current.receiptCouponPercent)}\n'
                    'Coupon validity: ${_current.couponValidityDays} days\n'
                    'Receipts saved before the coupon update: '
                    '${CouponShare.formatPercent(CouponSettings.legacyReceiptPercent)}% for '
                    '${CouponSettings.legacyValidityDays} days (fixed).',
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
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  Text('Change', style: theme.textTheme.titleMedium),
                  const SizedBox(height: 4),
                  const Text(
                    'Changes apply only to receipts saved and codes generated afterwards.',
                  ),
                  const SizedBox(height: 12),
                  TextField(
                    controller: _percent,
                    keyboardType: const TextInputType.numberWithOptions(
                      decimal: true,
                    ),
                    decoration: const InputDecoration(
                      labelText:
                          'Receipt-code discount % (0 = off, or 0.5 to 50)',
                      helperText:
                          'What a new receipt\'s own code is worth to a future customer. Enter 0 to stop giving receipt-code discounts; enter a percent again to turn them back on.',
                      helperMaxLines: 3,
                      border: OutlineInputBorder(),
                    ),
                  ),
                  const SizedBox(height: 12),
                  TextField(
                    controller: _days,
                    keyboardType: TextInputType.number,
                    inputFormatters: [FilteringTextInputFormatter.digitsOnly],
                    decoration: const InputDecoration(
                      labelText: 'Coupon validity in days (1 to 365)',
                      helperText:
                          'For manager codes from the day they are made, and for receipt codes from the day the sale is fully paid.',
                      helperMaxLines: 3,
                      border: OutlineInputBorder(),
                    ),
                  ),
                  if (_error != null) ...[
                    const SizedBox(height: 8),
                    Text(
                      _error!,
                      style: TextStyle(color: theme.colorScheme.error),
                    ),
                  ],
                  const SizedBox(height: 12),
                  FilledButton.icon(
                    onPressed: _saving ? null : _save,
                    icon: const Icon(Icons.save_outlined),
                    label: Text(_saving ? 'Saving...' : 'Save'),
                  ),
                ],
              ),
            ),
          ),
        ],
      ),
    );
  }
}
