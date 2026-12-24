import 'package:flutter/material.dart';
import 'package:provider/provider.dart';

import '../features/coupons/applied_coupon.dart';
import '../features/coupons/coupon_service.dart';
import '../features/customer_suggestions/customer_directory.dart';
import '../features/customer_suggestions/customer_suggest_field.dart';
import '../features/customer_suggestions/device_contacts.dart';
import '../features/customer_suggestions/phone_input.dart';
import '../features/finance/widgets/balance_payment_button.dart';
import '../models/product_preset.dart';
import '../models/receipt.dart';
import '../services/thermal_printer_service.dart';
import '../services/whatsapp_share_service.dart';
import '../state/app_state_controller.dart';
import '../widgets/receipt_preview_widget.dart';
import 'product_picker_page.dart';

class FrontendPage extends StatefulWidget {
  const FrontendPage({super.key});

  @override
  State<FrontendPage> createState() => _FrontendPageState();
}

class _FrontendPageState extends State<FrontendPage> {
  final GlobalKey<FormState> _customerFormKey = GlobalKey<FormState>();
  final TextEditingController _customerNameController =
      TextEditingController();
  final TextEditingController _customerWhatsappController =
      TextEditingController();

  final TextEditingController _itemNameController = TextEditingController();
  final TextEditingController _itemPriceController = TextEditingController();
  final TextEditingController _quantityController =
      TextEditingController(text: '1');
  final TextEditingController _couponController = TextEditingController();
  final TextEditingController _depositController = TextEditingController();

  final FocusNode _customerNameFocus = FocusNode();
  final FocusNode _customerWhatsappFocus = FocusNode();

  static const DeviceContacts _deviceContacts = DeviceContacts();
  List<RawCustomer> _contacts = const [];
  CustomerDirectory _directory = CustomerDirectory.empty;
  bool _contactsAllowed = true;
  DateTime? _contactsReadAt;

  ProductPreset? _selectedPreset;
  String _paymentMethod = 'Cash';
  bool _customerFieldsValid = false;
  bool _checkingCoupon = false;
  String? _couponError;

  @override
  void initState() {
    super.initState();
    _customerNameController.addListener(_revalidateCustomerFields);
    _customerWhatsappController.addListener(_revalidateCustomerFields);
    _depositController.addListener(() => setState(() {}));
    _customerNameFocus.addListener(_onCustomerFocus);
    _customerWhatsappFocus.addListener(_onCustomerFocus);
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (mounted) _loadContacts(ask: true);
    });
  }

  /// Past receipts are available at once; contacts are added when allowed.
  void _rebuildDirectory() {
    final history = context.read<AppStateController>().receiptHistory;
    _directory = CustomerDirectory.build(
      receipts: history.map(
        (r) => (name: r.customerName, phone: r.customerWhatsapp),
      ),
      contacts: _contacts,
    );
  }

  Future<void> _loadContacts({bool ask = false}) async {
    _rebuildDirectory();
    final allowed = await _deviceContacts.allowed(ask: ask);
    if (!mounted) return;
    if (allowed) {
      _contactsReadAt = DateTime.now();
      final contacts = await _deviceContacts.read();
      if (!mounted) return;
      _contacts = contacts;
    } else {
      _contacts = const [];
    }
    _rebuildDirectory();
    setState(() => _contactsAllowed = allowed);
  }

  /// Picks up newly saved contacts when a customer field is tapped, at most
  /// once every 30 seconds. Never shows the permission dialog.
  void _onCustomerFocus() {
    if (!_customerNameFocus.hasFocus && !_customerWhatsappFocus.hasFocus) {
      return;
    }
    final last = _contactsReadAt;
    if (last == null ||
        DateTime.now().difference(last) > const Duration(seconds: 30)) {
      _loadContacts();
    } else {
      _rebuildDirectory();
    }
  }

  /// Shown under the number field when the saved form differs from the typed
  /// one, so the cashier can check it.
  String? _savedNumberNote;

  void _revalidateCustomerFields() {
    final saved = PhoneInput.toSaved(_customerWhatsappController.text);
    final valid =
        _customerNameController.text.trim().isNotEmpty && saved != null;
    final note = saved == null || saved == _customerWhatsappController.text.trim()
        ? null
        : 'Will save as $saved';
    if (valid != _customerFieldsValid || note != _savedNumberNote) {
      setState(() {
        _customerFieldsValid = valid;
        _savedNumberNote = note;
      });
    }
  }

  @override
  void dispose() {
    _customerNameController.dispose();
    _customerWhatsappController.dispose();
    _customerNameFocus.dispose();
    _customerWhatsappFocus.dispose();
    _itemNameController.dispose();
    _itemPriceController.dispose();
    _quantityController.dispose();
    _couponController.dispose();
    _depositController.dispose();
    super.dispose();
  }

  Future<void> _openProductPicker(
    BuildContext context,
    AppStateController controller,
  ) async {
    final selected = await Navigator.of(context).push<ProductPreset>(
      MaterialPageRoute(
        builder: (_) => ProductPickerPage(
          products: controller.productPresets,
          currencySymbol: controller.settings.currencySymbol,
        ),
      ),
    );

    if (selected != null) {
      setState(() {
        _selectedPreset = selected;
        _itemNameController.text = selected.name;
        _itemPriceController.text = selected.price.toStringAsFixed(2);
      });
    }
  }

  void _clearPresetSelection() {
    setState(() {
      _selectedPreset = null;
      _itemNameController.clear();
      _itemPriceController.clear();
    });
  }

  void _addItemToReceipt(BuildContext context) {
    final controller = context.read<AppStateController>();
    final name = _itemNameController.text.trim();
    final price = double.tryParse(_itemPriceController.text.trim());
    final quantity = int.tryParse(_quantityController.text.trim());

    if (name.isEmpty || price == null || price < 0) {
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(content: Text('Enter a valid description and price.')),
      );
      return;
    }
    if (quantity == null || quantity <= 0) {
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(content: Text('Quantity must be at least 1.')),
      );
      return;
    }

    if (_selectedPreset != null && _selectedPreset!.name == name) {
      controller.addToCart(_selectedPreset!, quantity: quantity);
    } else {
      controller.addManualItemToCart(
        name: name,
        unitPrice: price,
        quantity: quantity,
      );
    }

    setState(() {
      _selectedPreset = null;
      _itemNameController.clear();
      _itemPriceController.clear();
      _quantityController.text = '1';
    });
  }

  /// Editing the coupon box after a check drops the coupon and its discount
  /// at once, so a changed code never keeps the old code's discount.
  void _onCouponTextChanged(AppStateController controller, String value) {
    final applied = controller.appliedCoupon;
    if (applied != null && value.trim() != applied.code) {
      controller.clearCoupon();
    }
    setState(() => _couponError = null);
  }

  void _clearCouponEntry(AppStateController controller) {
    controller.clearCoupon();
    setState(() {
      _couponController.clear();
      _couponError = null;
    });
  }

  Future<void> _validateCoupon(AppStateController controller) async {
    if (_checkingCoupon) return;
    final typed = _couponController.text;
    controller.clearCoupon();
    if (typed.trim().isEmpty) {
      setState(() => _couponError = 'Enter a coupon code.');
      return;
    }
    setState(() {
      _checkingCoupon = true;
      _couponError = null;
    });
    String? error;
    try {
      final result = await CouponService.instance.validate(typed);
      if (!mounted) return;
      if (result.isValid) {
        controller.applyCoupon(result);
      } else {
        error = result.message;
      }
    } catch (_) {
      error = 'Could not check the code. Please try again.';
    }
    if (!mounted) return;
    setState(() {
      _checkingCoupon = false;
      _couponError = error;
    });
  }

  Widget _buildCouponEntry(AppStateController controller) {
    final applied = controller.appliedCoupon;
    final hasText = _couponController.text.isNotEmpty;
    final scheme = Theme.of(context).colorScheme;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Row(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Expanded(
              child: TextField(
                controller: _couponController,
                textInputAction: TextInputAction.done,
                autocorrect: false,
                enableSuggestions: false,
                decoration: InputDecoration(
                  labelText: 'Coupon code (optional)',
                  border: const OutlineInputBorder(),
                  prefixIcon: const Icon(Icons.local_offer_outlined),
                  helperText: 'Codes are case-sensitive.',
                  suffixIcon: hasText
                      ? IconButton(
                          tooltip: 'Clear coupon',
                          icon: const Icon(Icons.close),
                          onPressed: () => _clearCouponEntry(controller),
                        )
                      : null,
                ),
                onChanged: (value) => _onCouponTextChanged(controller, value),
                onSubmitted: (_) => _validateCoupon(controller),
              ),
            ),
            const SizedBox(width: 10),
            Padding(
              padding: const EdgeInsets.only(top: 6),
              child: FilledButton(
                onPressed:
                    _checkingCoupon ? null : () => _validateCoupon(controller),
                child: _checkingCoupon
                    ? const SizedBox(
                        width: 18,
                        height: 18,
                        child: CircularProgressIndicator(strokeWidth: 2),
                      )
                    : const Text('Validate'),
              ),
            ),
          ],
        ),
        if (applied != null) ...[
          const SizedBox(height: 8),
          Container(
            padding: const EdgeInsets.all(10),
            decoration: BoxDecoration(
              color: scheme.primaryContainer,
              borderRadius: BorderRadius.circular(8),
            ),
            child: Row(
              children: [
                Icon(Icons.check_circle_outline, color: scheme.primary),
                const SizedBox(width: 8),
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(
                        applied.discountLine,
                        style: const TextStyle(fontWeight: FontWeight.bold),
                      ),
                      Text(applied.validMessage),
                    ],
                  ),
                ),
              ],
            ),
          ),
        ] else if (_couponError != null) ...[
          const SizedBox(height: 8),
          Row(
            children: [
              Icon(Icons.error_outline, color: scheme.error, size: 20),
              const SizedBox(width: 8),
              Expanded(
                child: Text(
                  _couponError!,
                  style: TextStyle(color: scheme.error),
                ),
              ),
            ],
          ),
        ],
      ],
    );
  }

  double _resolveDepositPaid(double totalPayable) {
    final entered = double.tryParse(_depositController.text.trim());
    // Blank = paid in full. A typed 0 = nothing paid yet (all of it is owed).
    if (entered == null || entered < 0) return totalPayable;
    if (entered >= totalPayable) return totalPayable;
    return entered;
  }

  double _resolveBalanceOwed(double totalPayable) {
    final deposit = _resolveDepositPaid(totalPayable);
    final balance = totalPayable - deposit;
    return balance < 0 ? 0 : balance;
  }

  Future<void> _processReceipt(BuildContext context) async {
    final controller = context.read<AppStateController>();
    if (!_customerFormKey.currentState!.validate()) return;
    if (controller.cart.isEmpty) {
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(content: Text('Add at least one item to the receipt.')),
      );
      return;
    }

    // A coupon box that was typed in but not validated (or edited since)
    // must not be saved as a reference.
    final couponBlock = CouponEntryGate.blockMessage(
      typed: _couponController.text,
      applied: controller.appliedCoupon,
    );
    if (couponBlock != null) {
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(content: Text(couponBlock)),
      );
      return;
    }

    final depositPaid = _resolveDepositPaid(controller.totalPayable);

    try {
      final receipt = await controller.finalizeAndSaveReceipt(
        cashierName: 'Front Desk',
        customerName: _customerNameController.text.trim(),
        // The form has already refused anything toSaved cannot read.
        customerWhatsapp:
            PhoneInput.toSaved(_customerWhatsappController.text)!,
        paymentMethod: _paymentMethod,
        couponReference: controller.appliedCoupon?.code ?? '',
        depositPaid: depositPaid,
      );

      if (!context.mounted) return;
      _customerNameController.clear();
      _customerWhatsappController.clear();
      _couponController.clear();
      _couponError = null;
      _depositController.clear();
      _rebuildDirectory(); // the customer just saved is suggested next time
      setState(() => _paymentMethod = 'Cash');

      showDialog(
        context: context,
        builder: (_) => _ReceiptResultDialog(receipt: receipt),
      );
    } on CouponRejectedException catch (e) {
      if (!context.mounted) return;
      setState(() => _couponError = e.message);
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
          content: Text(
            'Coupon not accepted: ${e.message}. The discount was removed '
            'and nothing was saved.',
          ),
        ),
      );
    } catch (e) {
      if (!context.mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(content: Text('Could not process receipt: $e')),
      );
    }
  }

  Widget _buildHeader(BuildContext context) {
    final settings = context.watch<AppStateController>().settings;
    final socialChips = <Widget>[
      if (settings.whatsapp.isNotEmpty)
        _SocialChip(icon: Icons.chat_outlined, label: settings.whatsapp),
      if (settings.website.isNotEmpty)
        _SocialChip(icon: Icons.language_outlined, label: settings.website),
      if (settings.instagram.isNotEmpty)
        _SocialChip(icon: Icons.camera_alt_outlined, label: settings.instagram),
      if (settings.facebook.isNotEmpty)
        _SocialChip(icon: Icons.facebook_outlined, label: settings.facebook),
    ];

    return Card(
      child: Padding(
        padding: const EdgeInsets.all(16),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Text(
              settings.businessName,
              style: const TextStyle(
                fontSize: 22,
                fontWeight: FontWeight.bold,
              ),
            ),
            if (settings.address.isNotEmpty) ...[
              const SizedBox(height: 4),
              Text(
                settings.address,
                style: TextStyle(color: Colors.grey.shade700),
              ),
            ],
            if (socialChips.isNotEmpty) ...[
              const SizedBox(height: 10),
              Wrap(spacing: 8, runSpacing: 8, children: socialChips),
            ],
            if (settings.footnote.isNotEmpty) ...[
              const SizedBox(height: 10),
              Text(
                settings.footnote,
                style: TextStyle(
                  fontStyle: FontStyle.italic,
                  color: Colors.grey.shade600,
                  fontSize: 13,
                ),
              ),
            ],
          ],
        ),
      ),
    );
  }

  Widget _buildCustomerForm() {
    return Card(
      child: Padding(
        padding: const EdgeInsets.all(16),
        child: Form(
          key: _customerFormKey,
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              const Text(
                'Customer Details',
                style: TextStyle(fontSize: 16, fontWeight: FontWeight.bold),
              ),
              const SizedBox(height: 12),
              CustomerSuggestField(
                controller: _customerNameController,
                focusNode: _customerNameFocus,
                directory: () => _directory,
                valueOf: (s) => s.name,
                onPicked: (s) => _customerWhatsappController.text = s.phone,
                decoration: const InputDecoration(
                  labelText: 'Customer Name',
                  border: OutlineInputBorder(),
                  prefixIcon: Icon(Icons.person_outline),
                ),
                validator: (value) => (value == null || value.trim().isEmpty)
                    ? 'Customer name is required'
                    : null,
              ),
              const SizedBox(height: 12),
              CustomerSuggestField(
                controller: _customerWhatsappController,
                focusNode: _customerWhatsappFocus,
                directory: () => _directory,
                valueOf: (s) => s.phone,
                onPicked: (s) => _customerNameController.text = s.name,
                keyboardType: TextInputType.phone,
                decoration: InputDecoration(
                  labelText: 'WhatsApp Number',
                  border: const OutlineInputBorder(),
                  prefixIcon: const Icon(Icons.chat_outlined),
                  hintText: 'e.g. 08023920619 or +2348023920619',
                  helperText: _savedNumberNote,
                ),
                validator: (value) {
                  if (value == null || value.trim().isEmpty) {
                    return 'WhatsApp number is required';
                  }
                  if (PhoneInput.toSaved(value) == null) {
                    return 'Enter e.g. 08023920619 or +2348023920619';
                  }
                  return null;
                },
              ),
              if (!_contactsAllowed)
                Align(
                  alignment: Alignment.centerLeft,
                  child: TextButton.icon(
                    onPressed: () => _loadContacts(ask: true),
                    icon: const Icon(Icons.contacts_outlined),
                    label: const Text('Allow contacts for more suggestions'),
                  ),
                ),
            ],
          ),
        ),
      ),
    );
  }

  Widget _buildItemEntry(BuildContext context) {
    final controller = context.watch<AppStateController>();

    return Card(
      child: Padding(
        padding: const EdgeInsets.all(16),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            const Text(
              'Add Item',
              style: TextStyle(fontSize: 16, fontWeight: FontWeight.bold),
            ),
            const SizedBox(height: 12),
            InkWell(
              onTap: () => _openProductPicker(context, controller),
              child: InputDecorator(
                decoration: InputDecoration(
                  labelText: 'Select Preset Product',
                  border: const OutlineInputBorder(),
                  prefixIcon: const Icon(Icons.inventory_2_outlined),
                  suffixIcon: _selectedPreset != null
                      ? IconButton(
                          icon: const Icon(Icons.clear),
                          onPressed: _clearPresetSelection,
                        )
                      : const Icon(Icons.chevron_right),
                ),
                child: Text(
                  _selectedPreset != null
                      ? '${_selectedPreset!.name} (${controller.settings.currencySymbol}${_selectedPreset!.price.toStringAsFixed(2)})'
                      : 'Tap to browse preset products',
                  style: TextStyle(
                    color: _selectedPreset != null
                        ? Theme.of(context).textTheme.bodyLarge?.color
                        : Colors.grey.shade600,
                  ),
                  overflow: TextOverflow.ellipsis,
                ),
              ),
            ),
            const SizedBox(height: 12),
            TextField(
              controller: _itemNameController,
              decoration: const InputDecoration(
                labelText: 'Item Description',
                border: OutlineInputBorder(),
              ),
            ),
            const SizedBox(height: 12),
            Row(
              children: [
                Expanded(
                  child: TextField(
                    controller: _itemPriceController,
                    keyboardType:
                        const TextInputType.numberWithOptions(decimal: true),
                    decoration: const InputDecoration(
                      labelText: 'Unit Price',
                      border: OutlineInputBorder(),
                    ),
                  ),
                ),
                const SizedBox(width: 10),
                Expanded(
                  child: TextField(
                    controller: _quantityController,
                    keyboardType: TextInputType.number,
                    decoration: const InputDecoration(
                      labelText: 'Quantity',
                      border: OutlineInputBorder(),
                    ),
                  ),
                ),
              ],
            ),
            const SizedBox(height: 12),
            _buildCouponEntry(controller),
            const SizedBox(height: 12),
            ElevatedButton.icon(
              onPressed: () => _addItemToReceipt(context),
              icon: const Icon(Icons.add_shopping_cart_outlined),
              label: const Text('Add Item to Receipt'),
            ),
          ],
        ),
      ),
    );
  }

  Widget _buildItemsTable(BuildContext context, double width) {
    final controller = context.watch<AppStateController>();
    final cart = controller.cart;
    final currency = controller.settings.currencySymbol;
    final isWide = width >= 700;

    return Card(
      child: Padding(
        padding: const EdgeInsets.all(16),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            const Text(
              'Receipt Items',
              style: TextStyle(fontSize: 16, fontWeight: FontWeight.bold),
            ),
            const SizedBox(height: 12),
            if (cart.isEmpty)
              const Padding(
                padding: EdgeInsets.symmetric(vertical: 20),
                child: Center(child: Text('No items added yet.')),
              )
            else if (isWide)
              SingleChildScrollView(
                scrollDirection: Axis.horizontal,
                child: DataTable(
                  columns: const [
                    DataColumn(label: Text('Description')),
                    DataColumn(label: Text('Unit Price')),
                    DataColumn(label: Text('Qty')),
                    DataColumn(label: Text('Line Total')),
                    DataColumn(label: Text('')),
                  ],
                  rows: cart.map((item) {
                    return DataRow(cells: [
                      DataCell(Text(item.name)),
                      DataCell(Text('$currency${item.unitPrice.toStringAsFixed(2)}')),
                      DataCell(Text('${item.quantity}')),
                      DataCell(Text('$currency${item.lineTotal.toStringAsFixed(2)}')),
                      DataCell(
                        IconButton(
                          icon: const Icon(Icons.delete_outline),
                          onPressed: () => controller.removeFromCart(item.id),
                        ),
                      ),
                    ]);
                  }).toList(),
                ),
              )
            else
              ConstrainedBox(
                constraints: const BoxConstraints(maxHeight: 280),
                child: ListView.builder(
                  shrinkWrap: true,
                  itemCount: cart.length,
                  itemBuilder: (context, index) {
                    final item = cart[index];
                    return ListTile(
                      title: Text(item.name),
                      subtitle: Text(
                        '$currency${item.unitPrice.toStringAsFixed(2)} x ${item.quantity}',
                      ),
                      trailing: Row(
                        mainAxisSize: MainAxisSize.min,
                        children: [
                          Text(
                            '$currency${item.lineTotal.toStringAsFixed(2)}',
                            style: const TextStyle(fontWeight: FontWeight.bold),
                          ),
                          IconButton(
                            icon: const Icon(Icons.delete_outline),
                            onPressed: () => controller.removeFromCart(item.id),
                          ),
                        ],
                      ),
                    );
                  },
                ),
              ),
          ],
        ),
      ),
    );
  }

  Widget _buildSummaryPanel(BuildContext context) {
    final controller = context.watch<AppStateController>();
    final currency = controller.settings.currencySymbol;
    final totalPayable = controller.totalPayable;
    final depositPaid = _resolveDepositPaid(totalPayable);
    final balanceOwed = _resolveBalanceOwed(totalPayable);
    final hasPartialDeposit = _depositController.text.trim().isNotEmpty &&
        (double.tryParse(_depositController.text.trim()) ?? -1) >= 0 &&
        balanceOwed > 0;

    return Card(
      child: Padding(
        padding: const EdgeInsets.all(16),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            const Text(
              'Order Summary',
              style: TextStyle(fontSize: 16, fontWeight: FontWeight.bold),
            ),
            const SizedBox(height: 12),
            _summaryRow('Subtotal', controller.subtotal, currency),
            _summaryRow(
              'Discount (${controller.discountPercent.toStringAsFixed(1)}%)',
              -controller.discountAmount,
              currency,
            ),
            const Divider(height: 20),
            Container(
              padding: const EdgeInsets.all(14),
              decoration: BoxDecoration(
                color: Theme.of(context).colorScheme.primaryContainer,
                borderRadius: BorderRadius.circular(10),
              ),
              child: Row(
                mainAxisAlignment: MainAxisAlignment.spaceBetween,
                children: [
                  const Text(
                    'Amount Payable',
                    style: TextStyle(fontSize: 16, fontWeight: FontWeight.bold),
                  ),
                  Text(
                    '$currency${totalPayable.toStringAsFixed(2)}',
                    style: TextStyle(
                      fontSize: 20,
                      fontWeight: FontWeight.bold,
                      color: Theme.of(context).colorScheme.onPrimaryContainer,
                    ),
                  ),
                ],
              ),
            ),
            const SizedBox(height: 16),
            TextField(
              controller: _depositController,
              keyboardType: const TextInputType.numberWithOptions(decimal: true),
              decoration: const InputDecoration(
                labelText: 'Deposit Paid (optional)',
                border: OutlineInputBorder(),
                prefixIcon: Icon(Icons.savings_outlined),
                hintText: 'Blank = paid in full, 0 = nothing paid yet',
              ),
            ),
            if (hasPartialDeposit) ...[
              const SizedBox(height: 12),
              Container(
                padding: const EdgeInsets.all(14),
                decoration: BoxDecoration(
                  color: Colors.red.shade50,
                  border: Border.all(color: Colors.red.shade200),
                  borderRadius: BorderRadius.circular(10),
                ),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  children: [
                    _summaryRow('Deposit Paid', depositPaid, currency),
                    Padding(
                      padding: const EdgeInsets.only(top: 4),
                      child: Row(
                        mainAxisAlignment: MainAxisAlignment.spaceBetween,
                        children: [
                          Text(
                            'Balance Owed',
                            style: TextStyle(
                              fontSize: 16,
                              fontWeight: FontWeight.bold,
                              color: Colors.red.shade800,
                            ),
                          ),
                          Text(
                            '$currency${balanceOwed.toStringAsFixed(2)}',
                            style: TextStyle(
                              fontSize: 18,
                              fontWeight: FontWeight.bold,
                              color: Colors.red.shade800,
                            ),
                          ),
                        ],
                      ),
                    ),
                  ],
                ),
              ),
            ],
            const SizedBox(height: 16),
            DropdownButtonFormField<String>(
              initialValue: _paymentMethod,
              decoration: const InputDecoration(
                labelText: 'Payment Method',
                border: OutlineInputBorder(),
                prefixIcon: Icon(Icons.payments_outlined),
              ),
              items: const [
                DropdownMenuItem(value: 'Cash', child: Text('Cash')),
                DropdownMenuItem(value: 'Transfer', child: Text('Transfer')),
                DropdownMenuItem(value: 'POS', child: Text('POS')),
              ],
              onChanged: (value) {
                if (value != null) setState(() => _paymentMethod = value);
              },
            ),
            const SizedBox(height: 16),
            SizedBox(
              width: double.infinity,
              child: ElevatedButton.icon(
                onPressed: (_customerFieldsValid && controller.cart.isNotEmpty)
                    ? () => _processReceipt(context)
                    : null,
                icon: const Icon(Icons.receipt_long_outlined),
                label: const Padding(
                  padding: EdgeInsets.symmetric(vertical: 10),
                  child: Text('Process Receipt'),
                ),
              ),
            ),
          ],
        ),
      ),
    );
  }

  Widget _summaryRow(String label, double value, String currency) {
    return Padding(
      padding: const EdgeInsets.symmetric(vertical: 4),
      child: Row(
        mainAxisAlignment: MainAxisAlignment.spaceBetween,
        children: [
          Text(label),
          Text('$currency${value.toStringAsFixed(2)}'),
        ],
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      body: SafeArea(
        child: LayoutBuilder(
          builder: (context, constraints) {
            final isWide = constraints.maxWidth >= 900;

            final leftColumn = SingleChildScrollView(
              padding: const EdgeInsets.all(12),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  _buildHeader(context),
                  const SizedBox(height: 12),
                  const BalancePaymentButton(),
                  const SizedBox(height: 12),
                  _buildCustomerForm(),
                  const SizedBox(height: 12),
                  _buildItemEntry(context),
                  const SizedBox(height: 12),
                  _buildItemsTable(context, constraints.maxWidth),
                  if (!isWide) const SizedBox(height: 12),
                  if (!isWide) _buildSummaryPanel(context),
                ],
              ),
            );

            if (!isWide) {
              return leftColumn;
            }

            return Row(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Expanded(flex: 6, child: leftColumn),
                SizedBox(
                  width: 360,
                  child: SingleChildScrollView(
                    padding: const EdgeInsets.fromLTRB(0, 12, 12, 12),
                    child: _buildSummaryPanel(context),
                  ),
                ),
              ],
            );
          },
        ),
      ),
    );
  }
}

class _ReceiptResultDialog extends StatefulWidget {
  final Receipt receipt;

  const _ReceiptResultDialog({required this.receipt});

  @override
  State<_ReceiptResultDialog> createState() => _ReceiptResultDialogState();
}

class _ReceiptResultDialogState extends State<_ReceiptResultDialog> {
  bool _isPrinting = false;
  bool _isSharing = false;

  Future<void> _handlePrint(AppStateController controller) async {
    setState(() => _isPrinting = true);
    final result = await ThermalPrinterService.instance.printReceipt(
      receipt: widget.receipt,
      business: controller.settings,
    );
    if (!mounted) return;
    setState(() => _isPrinting = false);
    ScaffoldMessenger.of(context).showSnackBar(
      SnackBar(
        content: Text(result.message),
        backgroundColor:
            result.success ? Colors.green.shade700 : Colors.red.shade700,
      ),
    );
  }

  Future<void> _handleShare(AppStateController controller) async {
    setState(() => _isSharing = true);
    try {
      final result = await WhatsappShareService.instance
          .shareReceiptDetailsToCustomer(
        receipt: widget.receipt,
        business: controller.settings,
      );
      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
          content: Text(result.message),
          backgroundColor:
              result.success ? Colors.green.shade700 : Colors.red.shade700,
        ),
      );
    } catch (e) {
      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
          content: Text('Failed to share receipt: $e'),
          backgroundColor: Colors.red.shade700,
        ),
      );
    } finally {
      if (mounted) {
        setState(() => _isSharing = false);
      }
    }
  }

  @override
  Widget build(BuildContext context) {
    final controller = context.watch<AppStateController>();

    return AlertDialog(
      title: const Text('Receipt Processed'),
      content: SizedBox(
        width: 380,
        child: SingleChildScrollView(
          child: ReceiptPreviewWidget(
            receipt: widget.receipt,
            business: controller.settings,
          ),
        ),
      ),
      actions: [
        TextButton.icon(
          onPressed: _isPrinting ? null : () => _handlePrint(controller),
          icon: _isPrinting
              ? const SizedBox(
                  width: 16,
                  height: 16,
                  child: CircularProgressIndicator(strokeWidth: 2),
                )
              : const Icon(Icons.print_outlined),
          label: Text(_isPrinting ? 'Printing...' : 'Print'),
        ),
        TextButton.icon(
          onPressed: _isSharing ? null : () => _handleShare(controller),
          icon: _isSharing
              ? const SizedBox(
                  width: 16,
                  height: 16,
                  child: CircularProgressIndicator(strokeWidth: 2),
                )
              : const Icon(Icons.share_outlined),
          label: Text(_isSharing ? 'Sharing...' : 'Share'),
        ),
        ElevatedButton(
          onPressed: () => Navigator.of(context).pop(),
          child: const Text('Done'),
        ),
      ],
    );
  }
}

class _SocialChip extends StatelessWidget {
  final IconData icon;
  final String label;

  const _SocialChip({required this.icon, required this.label});

  @override
  Widget build(BuildContext context) {
    return Chip(
      avatar: Icon(icon, size: 16),
      label: Text(label, style: const TextStyle(fontSize: 12)),
      visualDensity: VisualDensity.compact,
    );
  }
}