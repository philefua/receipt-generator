import 'package:flutter/material.dart';

import '../../coupons/coupon_boxes.dart';
import '../../coupons/screens/coupon_codes_page.dart';
import '../asset_repository.dart';
import '../backup_service.dart';
import '../finance_boxes.dart';
import '../expense_repository.dart';
import '../finance_repository.dart';
import '../legacy_link_repository.dart';
import '../loan_repository.dart';
import '../screens/assets_page.dart';
import '../screens/backup_page.dart';
import '../screens/expenses_page.dart';
import '../screens/finance_settings_page.dart';
import '../screens/business_type_page.dart';
import '../business_profile_repository.dart';
import '../accounts_repository.dart';
import '../screens/accounts_page.dart';
import '../screens/opening_balances_page.dart';
import '../screens/customer_balances_page.dart';
import '../screens/stock_and_bills_page.dart';
import '../screens/tax_payables_page.dart';
import '../screens/reconciliation_page.dart';
import '../screens/double_entry_page.dart';
import '../screens/balance_sheet_page.dart';
import '../funds_repository.dart';
import '../models/business_profile.dart';
import '../screens/funds_page.dart';
import '../screens/loans_page.dart';
import '../screens/reports_page.dart';
import '../screens/settle_balances_page.dart';
import '../settlement_repository.dart';
import '../screens/unmatched_balance_payments_page.dart';
import '../../statement_import/screens/import_settings_page.dart';

/// The single entry card shown inside the Manager Backend (behind the manager
/// password). Later phases add Reports, Assets and Loans here.
class FinanceHubCard extends StatefulWidget {
  const FinanceHubCard({super.key});

  @override
  State<FinanceHubCard> createState() => _FinanceHubCardState();
}

class _FinanceHubCardState extends State<FinanceHubCard> {
  @override
  Widget build(BuildContext context) {
    final ready = FinanceRepository.instance.isReady;
    final legacyReady = ready && LegacyLinkRepository.instance.isReady;
    final unmatched =
        legacyReady ? LegacyLinkRepository.instance.needsReviewCount() : 0;
    return Card(
      child: Padding(
        padding: const EdgeInsets.all(16),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Text('Finance', style: Theme.of(context).textTheme.titleMedium),
            const SizedBox(height: 8),
            if (ready && BusinessProfileRepository.instance.isReady) ...[
              OutlinedButton.icon(
                onPressed: () {
                  try {
                    Navigator.of(context).push(MaterialPageRoute(
                        builder: (_) => const BusinessTypePage()));
                  } catch (_) {
                    ScaffoldMessenger.of(context).showSnackBar(const SnackBar(
                        content: Text('Could not open Business type and people.')));
                  }
                },
                icon: const Icon(Icons.business_outlined),
                label: const Text('Business type and people'),
              ),
              const SizedBox(height: 8),
            ],
            if (ready && AccountsRepository.instance.isReady) ...[
              OutlinedButton.icon(
                onPressed: () {
                  try {
                    Navigator.of(context).push(MaterialPageRoute(
                        builder: (_) => const AccountsPage()));
                  } catch (_) {
                    ScaffoldMessenger.of(context).showSnackBar(const SnackBar(
                        content: Text('Could not open Accounts.')));
                  }
                },
                icon: const Icon(Icons.account_balance_outlined),
                label: const Text('Accounts (cash and banks)'),
              ),
              const SizedBox(height: 8),
            ],
            if (ready) ...[
              OutlinedButton.icon(
                onPressed: () => Navigator.of(context).push(MaterialPageRoute(
                    builder: (_) => const CustomerBalancesPage())),
                icon: const Icon(Icons.local_shipping_outlined),
                label: const Text('Customer deposits and receivables'),
              ),
              const SizedBox(height: 8),
            ],
            if (ready) ...[
              OutlinedButton.icon(
                onPressed: () => Navigator.of(context).push(MaterialPageRoute(
                    builder: (_) => const StockAndBillsPage())),
                icon: const Icon(Icons.inventory_2_outlined),
                label: const Text('Stock, bills and prepayments'),
              ),
              const SizedBox(height: 8),
            ],
            if (ready) ...[
              OutlinedButton.icon(
                onPressed: () => Navigator.of(context).push(MaterialPageRoute(
                    builder: (_) => const TaxPayablesPage())),
                icon: const Icon(Icons.receipt_long_outlined),
                label: const Text('Tax and pension payables'),
              ),
              const SizedBox(height: 8),
            ],
            if (ready) ...[
              OutlinedButton.icon(
                onPressed: () => Navigator.of(context).push(MaterialPageRoute(
                    builder: (_) => const ReconciliationPage())),
                icon: const Icon(Icons.fact_check_outlined),
                label: const Text('Bank reconciliation and cash count'),
              ),
              const SizedBox(height: 8),
            ],
            if (ready) ...[
              OutlinedButton.icon(
                onPressed: () => Navigator.of(context).push(MaterialPageRoute(
                    builder: (_) => const DoubleEntryPage())),
                icon: const Icon(Icons.content_copy_outlined),
                label: const Text('Review double entries'),
              ),
              const SizedBox(height: 8),
            ],
            if (ready && BusinessProfileRepository.instance.profile.hasType) ...[
              OutlinedButton.icon(
                onPressed: () => Navigator.of(context).push(MaterialPageRoute(
                    builder: (_) => const BalanceSheetPage())),
                icon: const Icon(Icons.account_balance_wallet_outlined),
                label: const Text('Balance sheet'),
              ),
              const SizedBox(height: 8),
              OutlinedButton.icon(
                onPressed: () => Navigator.of(context).push(MaterialPageRoute(
                    builder: (_) => const OpeningBalancesPage())),
                icon: const Icon(Icons.balance_outlined),
                label: const Text('Opening balances'),
              ),
              const SizedBox(height: 8),
            ],
            if (ready &&
                FundsRepository.instance.isReady &&
                BusinessType.isValid(
                    BusinessProfileRepository.instance.profile.type)) ...[
              OutlinedButton.icon(
                onPressed: () {
                  try {
                    Navigator.of(context).push(MaterialPageRoute(
                        builder: (_) => const FundsPage()));
                  } catch (_) {
                    ScaffoldMessenger.of(context).showSnackBar(const SnackBar(
                        content: Text('Could not open owner funds.')));
                  }
                },
                icon: const Icon(Icons.savings_outlined),
                label: Text(BusinessType.fundsTitle(
                    BusinessProfileRepository.instance.profile.type)),
              ),
              const SizedBox(height: 8),
            ],
            const SizedBox(height: 8),
            if (!ready)
              Text(
                'Finance data could not be opened on this device. The rest of the app is not affected.'
                '${FinanceBoxes.failures.isEmpty ? '' : '\n(${FinanceBoxes.failures.keys.join(', ')})'}',
              ),
            if (ready && ExpenseRepository.instance.isReady) ...[
              OutlinedButton.icon(
                onPressed: () {
                  try {
                    Navigator.of(context).push(MaterialPageRoute(
                        builder: (_) => const ManagerExpensesPage()));
                  } catch (_) {
                    ScaffoldMessenger.of(context).showSnackBar(const SnackBar(
                        content: Text('Could not open Expenses.')));
                  }
                },
                icon: const Icon(Icons.receipt_long_outlined),
                label: const Text('Expenses'),
              ),
              const SizedBox(height: 8),
              OutlinedButton.icon(
                onPressed: () {
                  try {
                    Navigator.of(context).push(MaterialPageRoute(
                        builder: (_) => const ImportSettingsPage()));
                  } catch (_) {
                    ScaffoldMessenger.of(context).showSnackBar(const SnackBar(
                        content:
                            Text('Could not open Statement import settings.')));
                  }
                },
                icon: const Icon(Icons.tune_outlined),
                label: const Text('Statement import settings'),
              ),
              const SizedBox(height: 8),
            ],
            if (legacyReady) ...[
              OutlinedButton.icon(
                onPressed: () {
                  try {
                    Navigator.of(context).push(MaterialPageRoute(
                        builder: (_) => const UnmatchedBalancePaymentsPage()));
                  } catch (_) {
                    ScaffoldMessenger.of(context).showSnackBar(const SnackBar(
                        content: Text(
                            'Could not open Unmatched balance payments.')));
                  }
                },
                icon: const Icon(Icons.link_off_outlined),
                label: Text(unmatched > 0
                    ? 'Unmatched balance payments ($unmatched)'
                    : 'Unmatched balance payments'),
              ),
              const SizedBox(height: 8),
            ],
            if (ready && SettlementRepository.instance.isReady) ...[
              OutlinedButton.icon(
                onPressed: () {
                  try {
                    Navigator.of(context).push(MaterialPageRoute(
                        builder: (_) => const SettleBalancesPage()));
                  } catch (_) {
                    ScaffoldMessenger.of(context).showSnackBar(const SnackBar(
                        content: Text('Could not open Settle with adjustment.')));
                  }
                },
                icon: const Icon(Icons.balance_outlined),
                label: const Text('Settle with adjustment'),
              ),
              const SizedBox(height: 8),
            ],
            if (ready && AssetRepository.instance.isReady) ...[
              OutlinedButton.icon(
                onPressed: () {
                  try {
                    Navigator.of(context).push(MaterialPageRoute(
                        builder: (_) => const ManagerAssetsPage()));
                  } catch (_) {
                    ScaffoldMessenger.of(context).showSnackBar(const SnackBar(
                        content: Text('Could not open Assets.')));
                  }
                },
                icon: const Icon(Icons.inventory_2_outlined),
                label: const Text('Assets'),
              ),
              const SizedBox(height: 8),
            ],
            if (ready && LoanRepository.instance.isReady) ...[
              OutlinedButton.icon(
                onPressed: () {
                  try {
                    Navigator.of(context).push(MaterialPageRoute(
                        builder: (_) => const ManagerLoansPage()));
                  } catch (_) {
                    ScaffoldMessenger.of(context).showSnackBar(const SnackBar(
                        content: Text('Could not open Loans.')));
                  }
                },
                icon: const Icon(Icons.account_balance_outlined),
                label: const Text('Loans'),
              ),
              const SizedBox(height: 8),
            ],
            if (CouponBoxes.codes != null && CouponBoxes.batches != null) ...[
              OutlinedButton.icon(
                onPressed: () {
                  try {
                    Navigator.of(context).push(MaterialPageRoute(
                        builder: (_) => const CouponCodesPage()));
                  } catch (_) {
                    ScaffoldMessenger.of(context).showSnackBar(const SnackBar(
                        content: Text('Could not open Coupon Codes.')));
                  }
                },
                icon: const Icon(Icons.confirmation_number_outlined),
                label: const Text('Coupon Codes'),
              ),
              const SizedBox(height: 8),
            ],
            OutlinedButton.icon(
              onPressed: () async {
                try {
                  await Navigator.of(context).push(MaterialPageRoute(
                      builder: (_) => const ManagerBackupPage()));
                } catch (_) {
                  if (!context.mounted) return;
                  ScaffoldMessenger.of(context).showSnackBar(const SnackBar(
                      content: Text('Could not open Backup & Restore.')));
                }
                if (mounted) setState(() {});
              },
              icon: const Icon(Icons.backup_outlined),
              label: Text(BackupService.reminderDue(
                  startMonth: BackupService.currentStartMonth())
                  ? 'Backup & Restore (backup due)'
                  : 'Backup & Restore'),
            ),
            const SizedBox(height: 8),
            if (ready) ...[
              OutlinedButton.icon(
                onPressed: () {
                  try {
                    Navigator.of(context).push(MaterialPageRoute(
                        builder: (_) => const ManagerReportsPage()));
                  } catch (_) {
                    ScaffoldMessenger.of(context).showSnackBar(const SnackBar(
                        content: Text('Could not open Reports.')));
                  }
                },
                icon: const Icon(Icons.assessment_outlined),
                label: const Text('Reports'),
              ),
              const SizedBox(height: 8),
            ],
            if (ready)
              OutlinedButton.icon(
                onPressed: () {
                  try {
                    Navigator.of(context).push(MaterialPageRoute(
                        builder: (_) => const FinanceSettingsPage()));
                  } catch (_) {
                    ScaffoldMessenger.of(context).showSnackBar(const SnackBar(
                        content: Text('Could not open Finance Settings.')));
                  }
                },
                icon: const Icon(Icons.tune),
                label: const Text('Finance Settings'),
              ),
          ],
        ),
      ),
    );
  }
}
