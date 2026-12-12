import 'dart:async';
import 'dart:typed_data';

import 'package:flutter/material.dart';
import 'package:hive_flutter/hive_flutter.dart';
import 'package:intl/intl.dart';
import 'package:provider/provider.dart';

import 'features/coupons/trusted_clock.dart';
import 'features/finance/auto_backup_service.dart';
import 'features/finance/backup_service.dart';
import 'features/finance/finance_boxes.dart';
import 'features/finance/widgets/log_expense_action.dart';
import 'models/business_settings.dart';
import 'models/license_state.dart';
import 'models/product_preset.dart';
import 'models/receipt.dart';
import 'pages/backend_page.dart';
import 'pages/frontend_page.dart';
import 'pages/license_lockout_page.dart';
import 'pages/printer_setup_page.dart';
import 'pages/receipt_history_page.dart';
import 'services/google_drive_service.dart';
import 'services/google_sheets_service.dart';
import 'services/history_export.dart';
import 'services/license_service.dart';
import 'state/app_state_controller.dart';

Future<void> main() async {
  WidgetsFlutterBinding.ensureInitialized();
  await Hive.initFlutter();

  Hive.registerAdapter(BusinessSettingsAdapter());
  Hive.registerAdapter(ProductPresetAdapter());
  Hive.registerAdapter(ReceiptItemAdapter());
  Hive.registerAdapter(ReceiptAdapter());
  Hive.registerAdapter(LicenseStateAdapter());
  FinanceBoxes.registerAdapters();
  // Finishes a restore the manager staged earlier. Must run before any box
  // is opened. Never throws.
  await BackupService.applyPendingRestore();

  final controller = AppStateController();
  await controller.init();
  await FinanceBoxes.openAll(); // never throws; finance is optional at launch
  await BackupService.openMeta(); // remembers last backup / last restore
  await TrustedClock.instance.raise(); // coupon date check; never throws

  runApp(
    ChangeNotifierProvider.value(
      value: controller,
      child: const ReceiptGeneratorApp(),
    ),
  );
}

class ReceiptGeneratorApp extends StatelessWidget {
  const ReceiptGeneratorApp({super.key});

  @override
  Widget build(BuildContext context) {
    return MaterialApp(
      title: 'PrintiBooks',
      debugShowCheckedModeBanner: false,
      theme: ThemeData(
        useMaterial3: true,
        colorSchemeSeed: Colors.indigo,
      ),
      home: const RootShell(),
    );
  }
}

class RootShell extends StatefulWidget {
  const RootShell({super.key});

  @override
  State<RootShell> createState() => _RootShellState();
}

class _RootShellState extends State<RootShell> with WidgetsBindingObserver {
  int _selectedIndex = 0;
  Timer? _autoBackupTimer;

  bool _isCheckingLicense = true;
  bool _isLicensed = false;

  static const List<Widget> _pages = [
    FrontendPage(),
    BackendPage(),
  ];

  static const List<String> _titles = [
    'Cashier',
    'Manager',
  ];

  @override
  void initState() {
    super.initState();
    _runAutoSyncIfDue();
    WidgetsBinding.instance.addObserver(this);
    _autoBackupTimer = Timer.periodic(
      const Duration(hours: 1),
      (_) => _runAutoBackupIfDue(),
    );
    Future<void>.delayed(const Duration(seconds: 15), _runAutoBackupIfDue);
    _checkLicenseStatus();
    _ensureDeviceRegistered();
  }

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    _autoBackupTimer?.cancel();
    super.dispose();
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    if (state == AppLifecycleState.resumed) {
      _runAutoBackupIfDue();
    }
  }

  /// Uploads a full backup to Google Drive when the manager's schedule says
  /// one is due. Silent; the result shows on the Backup & Restore page.
  Future<void> _runAutoBackupIfDue() async {
    if (!mounted || !_isLicensed) return;
    await AutoBackupService.runIfDue();
  }

  Future<void> _checkLicenseStatus() async {
    final isLicensed = await LicenseService.instance.isLicensedActive();
    if (!mounted) return;
    setState(() {
      _isLicensed = isLicensed;
      _isCheckingLicense = false;
    });
  }

  /// Registers/checks this device in with the central device registry,
  /// if due (first time, or 24+ hours since last check-in). Runs
  /// silently in the background — any correction to trial dates from
  /// a first-time reconciliation takes effect on the next license
  /// check (e.g. next launch), not immediately, so it never interrupts
  /// whatever the cashier is currently doing.
  Future<void> _ensureDeviceRegistered() async {
    final controller = context.read<AppStateController>();
    await LicenseService.instance.ensureDeviceRegistered(
      businessName: controller.settings.businessName,
      whatsappNumber: controller.settings.whatsapp,
    );
  }

  /// Silently attempts a Drive backup and/or product Sheet sync on app
  /// launch, if 24+ hours have passed since the last one. Requires a
  /// previously-connected Google account (restored via silent sign-in) —
  /// if no account is connected, this does nothing, since there is no
  /// prompt-free way to sign in automatically.
  Future<void> _runAutoSyncIfDue() async {
    final controller = context.read<AppStateController>();

    final signedIn = await GoogleDriveService.instance.trySilentSignIn();
    if (!signedIn) return;

    if (controller.isBackupDue) {
      try {
        final bytes = await _buildHistoryExcelBytes(controller);
        final fileName =
            'receipt_history_backup_${DateFormat('yyyyMMdd_HHmmss').format(DateTime.now())}.xlsx';
        final result = await GoogleDriveService.instance.uploadExcelBackup(
          bytes: bytes,
          fileName: fileName,
        );
        if (result.success) {
          await controller.recordBackupCompleted();
        }
      } catch (_) {
        // Silent failure is intentional here — this is a background,
        // non-blocking check. The manager can always trigger it manually
        // from the Backup Now button if needed.
      }
    }

    if (controller.isSyncDue) {
      try {
        final result = await GoogleSheetsService.instance.fetchProducts(
          fileId: controller.settings.googleSheetId,
        );
        if (result.success) {
          await controller.replaceProductPresetsFromSync(
            result.products.map((p) => MapEntry(p.name, p.price)).toList(),
          );
          await controller.recordSyncCompleted();
        }
      } catch (_) {
        // Same reasoning — silent, non-blocking background attempt.
      }
    }
  }

  Future<Uint8List> _buildHistoryExcelBytes(AppStateController controller) async {
    return HistoryExport.buildBytes(controller.receiptHistory);
  }

  @override
  Widget build(BuildContext context) {
    if (_isCheckingLicense) {
      return const Scaffold(
        body: Center(child: CircularProgressIndicator()),
      );
    }

    if (!_isLicensed) {
      return LicenseLockoutPage(
        onLicenseActivated: _checkLicenseStatus,
      );
    }

    return Scaffold(
      appBar: AppBar(
        title: Text(_titles[_selectedIndex]),
        actions: [
          IconButton(
            tooltip: 'Printer Setup',
            icon: const Icon(Icons.print_outlined),
            onPressed: () {
              Navigator.of(context).push(
                MaterialPageRoute(
                  builder: (_) => const PrinterSetupPage(),
                ),
              );
            },
          ),
          const LogExpenseAction(),
          IconButton(
            tooltip: 'Receipt History',
            icon: const Icon(Icons.history_outlined),
            onPressed: () {
              Navigator.of(context).push(
                MaterialPageRoute(
                  builder: (_) => const ReceiptHistoryPage(),
                ),
              );
            },
          ),
        ],
      ),
      body: IndexedStack(index: _selectedIndex, children: _pages),
      bottomNavigationBar: NavigationBar(
        selectedIndex: _selectedIndex,
        onDestinationSelected: (index) {
          setState(() => _selectedIndex = index);
        },
        destinations: const [
          NavigationDestination(
            icon: Icon(Icons.point_of_sale_outlined),
            selectedIcon: Icon(Icons.point_of_sale),
            label: 'Cashier',
          ),
          NavigationDestination(
            icon: Icon(Icons.admin_panel_settings_outlined),
            selectedIcon: Icon(Icons.admin_panel_settings),
            label: 'Manager',
          ),
        ],
      ),
    );
  }
}