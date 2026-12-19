import 'dart:convert';
import 'package:crypto/crypto.dart';
import 'package:flutter/foundation.dart';
import 'package:hive_flutter/hive_flutter.dart';
import 'package:uuid/uuid.dart';

import '../features/coupons/applied_coupon.dart';
import '../features/coupons/coupon_boxes.dart';
import '../features/coupons/coupon_math.dart';
import '../features/coupons/coupon_service.dart';
import '../features/coupons/trusted_clock.dart';
import '../models/business_settings.dart';
import '../models/cart_item.dart';
import '../models/product_preset.dart';
import '../models/receipt.dart';
import '../utils/discount_code_util.dart';

class AppStateController extends ChangeNotifier {
  static const String _settingsBoxName = 'settings_box';
  static const String _productsBoxName = 'products_box';
  static const String _receiptsBoxName = 'receipts_box';
  static const String _settingsKey = 'business_settings';

  late final Box<BusinessSettings> _settingsBox;
  late final Box<ProductPreset> _productsBox;
  late final Box<Receipt> _receiptsBox;

  final List<CartItem> _cart = [];
  double _discountPercent = 0;
  AppliedCoupon? _appliedCoupon;
  bool _saving = false;
  bool _initialized = false;

  bool get isInitialized => _initialized;

  Future<void> init() async {
    if (_initialized) return;

    _settingsBox = await Hive.openBox<BusinessSettings>(_settingsBoxName);
    _productsBox = await Hive.openBox<ProductPreset>(_productsBoxName);
    _receiptsBox = await Hive.openBox<Receipt>(_receiptsBoxName);

    if (!_settingsBox.containsKey(_settingsKey)) {
      await _settingsBox.put(
        _settingsKey,
        BusinessSettings(managerPasswordHash: _hashPassword('admin123')),
      );
    }

    _initialized = true;
    notifyListeners();
  }

  BusinessSettings get settings => _settingsBox.get(_settingsKey)!;

  static String _hashPassword(String raw) =>
      sha256.convert(utf8.encode(raw)).toString();

  bool verifyManagerPassword(String attempt) =>
      settings.managerPasswordHash == _hashPassword(attempt);

  Future<void> updateManagerPassword(String newPassword) async {
    settings.managerPasswordHash = _hashPassword(newPassword);
    await settings.save();
    notifyListeners();
  }

  Future<void> updateBusinessDetails({
    String? businessName,
    String? address,
    String? phone,
    String? logoPath,
    String? currencySymbol,
    String? whatsapp,
    String? website,
    String? instagram,
    String? facebook,
    String? footnote,
  }) async {
    final s = settings;
    if (businessName != null) s.businessName = businessName;
    if (address != null) s.address = address;
    if (phone != null) s.phone = phone;
    if (logoPath != null) s.logoPath = logoPath;
    if (currencySymbol != null) s.currencySymbol = currencySymbol;
    if (whatsapp != null) s.whatsapp = whatsapp;
    if (website != null) s.website = website;
    if (instagram != null) s.instagram = instagram;
    if (facebook != null) s.facebook = facebook;
    if (footnote != null) s.footnote = footnote;
    await s.save();
    notifyListeners();
  }

  Future<void> updateGoogleSheetId(String sheetIdOrUrl) async {
    settings.googleSheetId = sheetIdOrUrl.trim();
    await settings.save();
    notifyListeners();
  }

  /// Records that a Drive backup just completed successfully, used by the
  /// automatic daily check to know when it last ran.
  Future<void> recordBackupCompleted() async {
    settings.lastBackupAt = DateTime.now();
    await settings.save();
    notifyListeners();
  }

  /// Records that a Sheets product sync just completed successfully.
  Future<void> recordSyncCompleted() async {
    settings.lastSyncAt = DateTime.now();
    await settings.save();
    notifyListeners();
  }

  /// True if 24+ hours have passed since the last successful backup, or
  /// if a backup has never run at all.
  bool get isBackupDue {
    final last = settings.lastBackupAt;
    if (last == null) return true;
    return DateTime.now().difference(last) >= const Duration(hours: 24);
  }

  /// True if 24+ hours have passed since the last successful sync, or if
  /// a sync has never run at all. Only meaningful once a Google Sheet has
  /// actually been configured.
  bool get isSyncDue {
    if (settings.googleSheetId.trim().isEmpty) return false;
    final last = settings.lastSyncAt;
    if (last == null) return true;
    return DateTime.now().difference(last) >= const Duration(hours: 24);
  }

 List<ProductPreset> get productPresets {
    final active = _productsBox.values.where((p) => p.isActive).toList();
    active.sort(
      (a, b) => a.name.trim().toLowerCase().compareTo(b.name.trim().toLowerCase()),
    );
    return List.unmodifiable(active);
  }

  Future<void> addProductPreset({
    required String name,
    required double price,
    String? category,
  }) async {
    final preset = ProductPreset(
      id: const Uuid().v4(),
      name: name,
      price: price,
      category: category,
    );
    await _productsBox.put(preset.id, preset);
    notifyListeners();
  }

  Future<void> updateProductPreset(
    String id, {
    String? name,
    double? price,
    String? category,
  }) async {
    final preset = _productsBox.get(id);
    if (preset == null) return;
    if (name != null) preset.name = name;
    if (price != null) preset.price = price;
    if (category != null) preset.category = category;
    await preset.save();
    notifyListeners();
  }

  Future<void> deactivateProductPreset(String id) async {
    final preset = _productsBox.get(id);
    if (preset == null) return;
    preset.isActive = false;
    await preset.save();
    notifyListeners();
  }

  /// Replaces all active preset products with [products] — used by the
  /// Google Sheets sync to make local presets match the remote sheet
  /// exactly. Existing products not present in the new list are
  /// deactivated (soft-deleted, consistent with the rest of the app's
  /// deletion behavior), rather than hard-deleted.
  Future<void> replaceProductPresetsFromSync(
    List<MapEntry<String, double>> products,
  ) async {
    final existingByName = <String, ProductPreset>{
      for (final p in _productsBox.values.where((p) => p.isActive))
        p.name.trim().toLowerCase(): p,
    };

    final incomingNames = <String>{};

    for (final entry in products) {
      final name = entry.key.trim();
      final price = entry.value;
      final key = name.toLowerCase();
      incomingNames.add(key);

      final existing = existingByName[key];
      if (existing != null) {
        existing.price = price;
        await existing.save();
      } else {
        final preset = ProductPreset(
          id: const Uuid().v4(),
          name: name,
          price: price,
        );
        await _productsBox.put(preset.id, preset);
      }
    }

    for (final entry in existingByName.entries) {
      if (!incomingNames.contains(entry.key)) {
        entry.value.isActive = false;
        await entry.value.save();
      }
    }

    notifyListeners();
  }

  List<CartItem> get cart => List.unmodifiable(_cart);

  double get discountPercent => _discountPercent;

  /// The coupon the cashier validated for this sale, or null.
  AppliedCoupon? get appliedCoupon => _appliedCoupon;

  void addToCart(ProductPreset product, {int quantity = 1}) {
    final existingIndex = _cart.indexWhere((c) => c.presetId == product.id);
    if (existingIndex != -1) {
      _cart[existingIndex].quantity += quantity;
    } else {
      _cart.add(CartItem(
        id: const Uuid().v4(),
        presetId: product.id,
        name: product.name,
        unitPrice: product.price,
        quantity: quantity,
      ));
    }
    notifyListeners();
  }

  void addManualItemToCart({
    required String name,
    required double unitPrice,
    int quantity = 1,
  }) {
    if (name.trim().isEmpty || unitPrice < 0 || quantity <= 0) {
      throw ArgumentError('Invalid manual item details.');
    }
    _cart.add(CartItem(
      id: const Uuid().v4(),
      presetId: null,
      name: name.trim(),
      unitPrice: unitPrice,
      quantity: quantity,
    ));
    notifyListeners();
  }

  void updateCartQuantity(String cartItemId, int quantity) {
    if (quantity <= 0) {
      removeFromCart(cartItemId);
      return;
    }
    final index = _cart.indexWhere((c) => c.id == cartItemId);
    if (index != -1) {
      _cart[index].quantity = quantity;
      notifyListeners();
    }
  }

  void removeFromCart(String cartItemId) {
    _cart.removeWhere((c) => c.id == cartItemId);
    notifyListeners();
  }

  void clearCart() {
    _cart.clear();
    _discountPercent = 0;
    _appliedCoupon = null;
    notifyListeners();
  }

  /// Uses a validated coupon for this sale. Its % becomes the sale's discount.
  /// This and [clearCoupon] are the only ways the cashier screen changes the
  /// discount. Throws [ArgumentError] when [validation] is not a valid check.
  void applyCoupon(CouponValidation validation) {
    final applied = AppliedCoupon.fromValidation(validation);
    _appliedCoupon = applied;
    _discountPercent = applied.percent.clamp(0, 100).toDouble();
    notifyListeners();
  }

  /// Drops the coupon and its discount straight away.
  void clearCoupon() {
    if (_appliedCoupon == null && _discountPercent == 0) return;
    _appliedCoupon = null;
    _discountPercent = 0;
    notifyListeners();
  }

  /// Kept for existing tests only. The cashier screen no longer calls it:
  /// a discount now comes only from a validated coupon.
  @visibleForTesting
  void setDiscountPercent(double percent) {
    if (percent < 0 || percent > 100) {
      throw ArgumentError('Discount percent must be between 0 and 100.');
    }
    _discountPercent = percent;
    notifyListeners();
  }

  double get subtotal => _cart.fold(0.0, (sum, item) => sum + item.lineTotal);

  double get discountAmount =>
      CouponMath.discountAmount(subtotal, _discountPercent);

  double get totalPayable => CouponMath.totalPayable(subtotal, discountAmount);

  int _nextDailyCounter(DateTime now) {
    final todayKey = now.year * 10000 + now.month * 100 + now.day;
    final s = settings;
    if (s.lastReceiptCounterDate != todayKey) {
      s.lastReceiptCounterDate = todayKey;
      s.dailyReceiptCounter = 0;
    }
    s.dailyReceiptCounter += 1;
    return s.dailyReceiptCounter;
  }

  /// Saves the sale as a receipt. One save runs at a time, so two taps (or two
  /// callers) can never both consume the same coupon code.
  Future<Receipt> finalizeAndSaveReceipt({
    required String cashierName,
    required String customerName,
    required String customerWhatsapp,
    required String paymentMethod,
    String couponReference = '',
    double? depositPaid,
  }) async {
    if (_saving) {
      throw StateError('A receipt is already being saved.');
    }
    _saving = true;
    try {
      return await _finalizeAndSave(
        cashierName: cashierName,
        customerName: customerName,
        customerWhatsapp: customerWhatsapp,
        paymentMethod: paymentMethod,
        couponReference: couponReference,
        depositPaid: depositPaid,
      );
    } finally {
      _saving = false;
    }
  }

  Future<Receipt> _finalizeAndSave({
    required String cashierName,
    required String customerName,
    required String customerWhatsapp,
    required String paymentMethod,
    required String couponReference,
    required double? depositPaid,
  }) async {
    if (_cart.isEmpty) {
      throw StateError('Cannot finalize an empty cart.');
    }
    if (customerName.trim().isEmpty || customerWhatsapp.trim().isEmpty) {
      throw StateError('Customer name and WhatsApp number are required.');
    }

    // Re-check the coupon now. There is no await from this check to the
    // receipt write below, so a code used by another draft meanwhile, a
    // balance that changed, or a code that expired is caught, and two drafts
    // can never both consume one code. Saving the receipt IS the redemption.
    var savedReference = couponReference.trim();
    final applied = _appliedCoupon;
    if (applied != null) {
      final check = CouponService.instance.validateSync(
        applied.code,
        receipts: _receiptsBox.values,
      );
      if (!check.isValid || check.allowedPercent == null) {
        clearCoupon();
        throw CouponRejectedException(check);
      }
      _discountPercent = check.allowedPercent!.clamp(0, 100).toDouble();
      savedReference = check.code;
    }

    final now = DateTime.now();
    final counter = _nextDailyCounter(now);
    final code = DiscountCodeUtil.generateReceiptCode(
      date: now,
      dailyOrderNumber: counter,
    );

    final frozenItems = _cart
        .map((c) => ReceiptItem(
              productId: c.presetId ?? 'manual',
              name: c.name,
              unitPrice: c.unitPrice,
              quantity: c.quantity,
              lineTotal: double.parse(c.lineTotal.toStringAsFixed(2)),
            ))
        .toList(growable: false);

    final resolvedTotalPayable = totalPayable;
    // Blank (null) = paid in full. An explicit 0 means nothing paid yet.
    final resolvedDepositPaid = (depositPaid == null || depositPaid < 0)
        ? resolvedTotalPayable
        : (depositPaid > resolvedTotalPayable
            ? resolvedTotalPayable
            : depositPaid);
    final resolvedBalanceOwed = double.parse(
      (resolvedTotalPayable - resolvedDepositPaid).toStringAsFixed(2),
    );

    // The coupon this receipt's own code is worth, fixed now and never changed.
    final couponSettings = CouponBoxes.settings;

    final receipt = Receipt(
      receiptCode: code,
      issuedAt: now,
      items: frozenItems,
      subtotal: subtotal,
      discountPercent: _discountPercent,
      discountAmount: discountAmount,
      totalPayable: resolvedTotalPayable,
      cashierName: cashierName,
      isLocked: true,
      customerName: customerName.trim(),
      customerWhatsapp: customerWhatsapp.trim(),
      paymentMethod: paymentMethod,
      couponReference: savedReference,
      depositPaid: resolvedDepositPaid,
      balanceOwed: resolvedBalanceOwed < 0 ? 0 : resolvedBalanceOwed,
      issuedCouponPercent: couponSettings.receiptCouponPercent,
      issuedCouponValidDays: couponSettings.couponValidityDays,
    );

    await _receiptsBox.add(receipt);
    await settings.save();
    await TrustedClock.instance.raise(); // never throws

    clearCart();
    return receipt;
  }

  List<Receipt> get receiptHistory {
    final list = _receiptsBox.values.toList();
    list.sort((a, b) => b.issuedAt.compareTo(a.issuedAt));
    return List.unmodifiable(list);
  }

  /// Lets the finance feature tell the screens that the receipts box changed
  /// (it saves balance receipts itself).
  void notifyReceiptsChanged() => notifyListeners();

  Receipt? findReceiptByCode(String code) {
    try {
      return _receiptsBox.values.firstWhere((r) => r.receiptCode == code);
    } catch (_) {
      return null;
    }
  }
}