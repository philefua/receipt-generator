import 'package:flutter_test/flutter_test.dart';
import 'package:receipt_generator/features/finance/bank_ledger.dart';
import 'package:receipt_generator/features/finance/cash_settlements.dart';
import 'package:receipt_generator/features/finance/models/fund_entry.dart';
import 'package:receipt_generator/features/finance/obligations.dart';
import 'package:receipt_generator/features/finance/report_inputs.dart';
import 'package:receipt_generator/features/finance/tax_payables.dart';

void main() {
  final day = DateTime(2026, 11, 5);
  const banks = {'acct_1': 'Providus', 'acct_2': 'PalmPay'};
  const resolver = BankResolver(banks, {'transfer': 'acct_1', 'pos': 'acct_2'});

  ReportReceipt sale(String method, int deposit, {bool balance = false}) =>
      ReportReceipt(
        code: 'R$deposit',
        issuedAt: day,
        isBalancePayment: balance,
        totalMinor: deposit * 2,
        depositMinor: deposit,
        paymentMethod: method,
      );

  ReportExpense spend(String paidFrom, int amount, {bool voided = false}) =>
      ReportExpense(
        id: 'e$amount',
        date: day,
        categoryId: 'c',
        categoryName: 'C',
        group: 'operating',
        amountMinor: amount,
        paidFrom: paidFrom,
        voided: voided,
      );

  FundEntry fund(String kind, String account, int amount) => FundEntry(
        id: 'f$amount',
        kind: kind,
        date: day,
        createdAt: day,
        amountMinor: amount,
        accountId: account,
      );

  group('BankResolver', () {
    test('an account id or name finds the account, in any case', () {
      expect(resolver.accountFor('acct_2'), 'acct_2');
      expect(resolver.accountFor('  providus '), 'acct_1');
    });

    test('a payment method uses the bank chosen for it', () {
      expect(resolver.accountFor('Transfer'), 'acct_1');
      expect(resolver.accountFor('POS'), 'acct_2');
    });

    test('a method with no bank chosen gives no account', () {
      expect(resolver.accountFor('Card'), '');
    });

    test('a chosen bank that no longer exists gives no account', () {
      const r = BankResolver(banks, {'card': 'acct_gone'});
      expect(r.accountFor('Card'), '');
    });

    test('every way of writing Cash is cash', () {
      for (final c in ['Cash', 'cash', 'Cash (petty cash)', floatCash]) {
        expect(BankResolver.isCash(c), isTrue, reason: c);
      }
      expect(BankResolver.isCash('Transfer'), isFalse);
    });
  });

  group('bankMoves', () {
    test('sales by transfer and POS go in; cash sales are left to petty cash',
        () {
      final m = bankMoves(
          input: ReportInput(receipts: [
            sale('Transfer', 1000),
            sale('POS', 2000),
            sale('Cash', 3000),
            sale('Transfer', 400, balance: true),
          ]),
          resolver: resolver);
      expect(m.length, 3);
      expect(m.where((x) => x.account == 'acct_1').fold(0, (t, x) => t + x.amount),
          1000 + 800);
      expect(m.where((x) => x.account == 'acct_2').single.amount, 2000);
    });

    test('expenses paid from a bank come out; voided ones do not', () {
      final m = bankMoves(
          input: ReportInput(expenses: [
            spend('Providus', 500),
            spend('Providus', 700, voided: true),
            spend('Cash', 900),
          ]),
          resolver: resolver);
      expect(m.single.account, 'acct_1');
      expect(m.single.amount, -500);
    });

    test('a bill payment line is left to the bills register', () {
      final m = bankMoves(
          input: ReportInput(expenses: [
            ReportExpense(
                id: 'paid:b1:0',
                date: DateTime(2026, 11, 10),
                categoryId: '',
                categoryName: 'Supplier',
                group: 'operating',
                amountMinor: 500,
                paidFrom: 'Providus',
                cashOnly: true),
          ]),
          resolver: resolver);
      expect(m, isEmpty);
    });

    test('owner money moves its bank, but loans are left to the register', () {
      final m = bankMoves(
          input: const ReportInput(),
          resolver: resolver,
          funds: [
            fund(FundKind.directorAdvance, 'acct_1', 25000000),
            fund(FundKind.shares, 'acct_2', 100000),
            fund(FundKind.directorLoan, 'acct_1', 999),
            fund(FundKind.drawings, 'cash', 888),
            fund(FundKind.nonCashAsset, '', 777),
          ]);
      expect(m.length, 2);
      expect(m.firstWhere((x) => x.account == 'acct_1').amount, -25000000);
      expect(m.firstWhere((x) => x.account == 'acct_2').amount, 100000);
    });

    test('bills and tax paid from a bank come out; from petty cash they do not',
        () {
      final m = bankMoves(
          input: const ReportInput(),
          resolver: resolver,
          bills: [
            Obligation(
                id: 'o1',
                kind: Obligation.supplier,
                name: 'Paper',
                date: day,
                amount: 5000,
                payments: [(date: day, amount: 3000), (date: day, amount: 1000)],
                paidFrom: const ['acct_1', floatCash]),
          ],
          taxes: [
            TaxEntry(
                id: 't1',
                tax: 'VAT',
                remittance: true,
                date: day,
                amount: 400,
                paidFrom: 'acct_2'),
            TaxEntry(
                id: 't2', tax: 'VAT', remittance: false, date: day, amount: 1000),
          ]);
      expect(m.length, 2);
      expect(m.firstWhere((x) => x.account == 'acct_1').amount, -3000);
      expect(m.firstWhere((x) => x.account == 'acct_2').amount, -400);
    });

    test('money with no method is filed as Not recorded', () {
      final m = bankMoves(
          input: ReportInput(expenses: [spend('', 600)]), resolver: resolver);
      expect(m.single.via, 'Not recorded');
      expect(m.single.account, '');
    });

    test('a bank chosen for Not recorded picks it up', () {
      const r = BankResolver(banks, {'not recorded': 'acct_2'});
      final m = bankMoves(
          input: ReportInput(expenses: [spend('', 600)]), resolver: r);
      expect(m.single.account, 'acct_2');
    });
  });
}
