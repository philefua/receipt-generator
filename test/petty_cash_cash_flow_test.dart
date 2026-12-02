import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:hive/hive.dart';
import 'package:receipt_generator/features/finance/balance_repository.dart';
import 'package:receipt_generator/features/finance/finance_boxes.dart';
import 'package:receipt_generator/features/finance/models/petty_cash_out.dart';
import 'package:receipt_generator/features/finance/models/petty_cash_topup.dart';
import 'package:receipt_generator/features/finance/petty_cash_math.dart';
import 'package:receipt_generator/features/finance/petty_cash_repository.dart';
import 'package:receipt_generator/features/finance/report_engine.dart';
import 'package:receipt_generator/features/finance/report_inputs.dart';
import 'package:receipt_generator/features/finance/report_period.dart';
import 'package:receipt_generator/models/receipt.dart';

FloatEntry e(DateTime d, int minor, {bool voided = false}) =>
    FloatEntry(date: d, amountMinor: minor, voided: voided);

int mm(num naira) => (naira * 100).round();

void main() {
  group('cash received by a receipt', () {
    test('only Cash counts, ignoring case and spaces', () {
      expect(isCashPayment('Cash'), isTrue);
      expect(isCashPayment(' cash '), isTrue);
      expect(isCashPayment('POS'), isFalse);
      expect(isCashPayment('Bank transfer'), isFalse);
      expect(isCashPayment(''), isFalse);
    });

    test('a sale counts its deposit, a balance payment counts its total', () {
      expect(
          cashReceivedMinor(
              paymentMethod: 'Cash',
              isBalancePayment: false,
              totalMinor: 1000000,
              depositMinor: 400000),
          400000);
      expect(
          cashReceivedMinor(
              paymentMethod: 'Cash',
              isBalancePayment: true,
              totalMinor: 600000,
              depositMinor: 0),
          600000);
    });

    test('a receipt not paid in Cash counts nothing', () {
      expect(
          cashReceivedMinor(
              paymentMethod: 'POS',
              isBalancePayment: false,
              totalMinor: 500000,
              depositMinor: 500000),
          0);
    });

    test('a negative or zero amount counts nothing', () {
      expect(
          cashReceivedMinor(
              paymentMethod: 'Cash',
              isBalancePayment: false,
              totalMinor: 100,
              depositMinor: 0),
          0);
      expect(
          cashReceivedMinor(
              paymentMethod: 'Cash',
              isBalancePayment: false,
              totalMinor: 100,
              depositMinor: -5),
          0);
    });
  });

  group('cash sales since the start day', () {
    final receipts = [
      e(DateTime(2026, 11, 9, 23, 59), 1000),
      e(DateTime(2026, 11, 10, 8), 2000),
      e(DateTime(2026, 11, 11), 3000),
      e(DateTime(2026, 11, 12), 0),
    ];

    test('count from the whole start day, and nothing before it', () {
      final got = cashSalesSince(DateTime(2026, 11, 10, 15), receipts);
      expect(got.map((x) => x.amountMinor), [2000, 3000]);
    });

    test('count nothing while there is no start day', () {
      expect(cashSalesSince(null, receipts), isEmpty);
    });
  });

  group('float balance with cash sales and cash-outs', () {
    test('top-ups and cash sales in, cash-outs and cash expenses out', () {
      final b = floatBalanceMinor(
        topUps: [e(DateTime(2026, 11, 1), 100000)],
        cashSales: [e(DateTime(2026, 11, 2), 50000), e(DateTime(2026, 11, 3), 25000)],
        cashOuts: [e(DateTime(2026, 11, 4), 60000)],
        cashExpenses: [e(DateTime(2026, 11, 5), 10000)],
      );
      expect(b, 105000);
    });

    test('voided entries are left out and asOf counts whole days', () {
      final b = floatBalanceMinor(
        topUps: [e(DateTime(2026, 11, 1), 100000)],
        cashSales: [
          e(DateTime(2026, 11, 2), 50000),
          e(DateTime(2026, 11, 2), 99999, voided: true),
        ],
        cashOuts: [
          e(DateTime(2026, 11, 3), 20000),
          e(DateTime(2026, 11, 3), 77777, voided: true),
          e(DateTime(2026, 11, 9), 5000),
        ],
        cashExpenses: const [],
        asOf: DateTime(2026, 11, 3),
      );
      expect(b, 130000);
    });

    test('the old two-list call still works', () {
      expect(
        floatBalanceMinor(
          topUps: [e(DateTime(2026, 11, 1), 500)],
          cashExpenses: [e(DateTime(2026, 11, 2), 200)],
        ),
        300,
      );
    });
  });

  group('sources and reasons', () {
    test('the form no longer offers Cash sales, but old records stay valid', () {
      expect(PettyCashSource.manualChoices,
          isNot(contains(PettyCashSource.cashSales)));
      expect(PettyCashSource.isValid(PettyCashSource.cashSales), isTrue);
    });

    test('cash-out reasons are checked', () {
      expect(CashOutReason.isValid(CashOutReason.banked), isTrue);
      expect(CashOutReason.isValid(CashOutReason.ownerTook), isTrue);
      expect(CashOutReason.isValid('expense'), isFalse);
      expect(CashOutReason.label(CashOutReason.banked), 'Banked');
    });
  });

  group('cash-out record', () {
    final o = PettyCashCashOut(
      id: 'po_1',
      date: DateTime(2026, 11, 20),
      createdAt: DateTime(2026, 11, 20, 9, 30),
      amountMinor: 250000,
      reason: CashOutReason.banked,
      note: 'Deposit slip 12',
    );

    test('keeps every field through its JSON text', () {
      final back = PettyCashCashOut.tryParse(o.toJsonString())!;
      expect(back.id, 'po_1');
      expect(back.date, DateTime(2026, 11, 20));
      expect(back.amountMinor, 250000);
      expect(back.amount, 2500);
      expect(back.reason, CashOutReason.banked);
      expect(back.note, 'Deposit slip 12');
      expect(back.isVoided, isFalse);
    });

    test('voiding keeps the record and adds the reason', () {
      final v = o.voided(DateTime(2026, 11, 21), 'Wrong amount');
      final back = PettyCashCashOut.tryParse(v.toJsonString())!;
      expect(back.isVoided, isTrue);
      expect(back.voidReason, 'Wrong amount');
    });

    test('a top-up and a cash-out are never read as each other', () {
      final t = PettyCashTopUp(
        id: 'pc_1',
        date: DateTime(2026, 11, 20),
        createdAt: DateTime(2026, 11, 20, 9),
        amountMinor: 1000,
        source: PettyCashSource.other,
      );
      expect(PettyCashTopUp.tryParse(o.toJsonString()), isNull);
      expect(PettyCashCashOut.tryParse(t.toJsonString()), isNull);
      expect(PettyCashTopUp.tryParse(t.toJsonString()), isNotNull);
    });

    test('damaged text is skipped, not thrown', () {
      expect(PettyCashCashOut.tryParse(null), isNull);
      expect(PettyCashCashOut.tryParse('not json'), isNull);
      expect(PettyCashCashOut.tryParse('{"kind":"out","id":"x"}'), isNull);
    });
  });

  group('petty cash repository with cash sales and cash-outs', () {
    late Directory dir;
    final repo = PettyCashRepository.instance;
    final clock = DateTime(2026, 11, 22, 10);

    Receipt receipt(
      String code,
      DateTime at, {
      required double total,
      double? deposit,
      double balance = 0,
      String method = 'Cash',
      bool balancePayment = false,
    }) =>
        Receipt(
          receiptCode: code,
          issuedAt: at,
          items: const [],
          subtotal: total,
          discountPercent: 0,
          discountAmount: 0,
          totalPayable: total,
          cashierName: 'Test',
          paymentMethod: method,
          depositPaid: deposit ?? total,
          balanceOwed: balance,
          receiptType:
              balancePayment ? Receipt.typeBalancePayment : Receipt.typeSale,
        );

    Future<String?> topUp({
      double amount = 1000,
      DateTime? date,
    }) =>
        repo.addTopUp(
          date: date ?? DateTime(2026, 11, 22),
          amount: amount,
          source: PettyCashSource.bankWithdrawal,
          now: clock,
        );

    setUp(() async {
      dir = Directory.systemTemp.createTempSync('petty_cash_flow_');
      Hive.init(dir.path);
      FinanceBoxes.registerAdapters();
      if (!Hive.isAdapterRegistered(2)) {
        Hive.registerAdapter(ReceiptItemAdapter());
      }
      if (!Hive.isAdapterRegistered(3)) {
        Hive.registerAdapter(ReceiptAdapter());
      }
      await FinanceBoxes.openAll();
      await Hive.openBox<Receipt>(BalanceRepository.receiptsBoxName);
    });

    tearDown(() async {
      await Hive.close();
      if (dir.existsSync()) dir.deleteSync(recursive: true);
    });

    Future<void> addReceipts(List<Receipt> list) async {
      final box = Hive.box<Receipt>(BalanceRepository.receiptsBoxName);
      for (final r in list) {
        await box.add(r);
      }
    }

    test('cash sales do not count until petty cash is started', () async {
      await addReceipts([receipt('A1', DateTime(2026, 11, 22), total: 5000)]);
      expect(repo.hasStarted, isFalse);
      expect(repo.autoSalesFrom, isNull);
      expect(repo.cashSales(), isEmpty);
      expect(repo.balanceMinor(), 0);
    });

    test('the first top-up starts the count on its own day', () async {
      expect(await topUp(date: DateTime(2026, 11, 20)), isNull);
      expect(repo.autoSalesFrom, DateTime(2026, 11, 20));
      // A later top-up does not move it.
      expect(await topUp(date: DateTime(2026, 11, 22)), isNull);
      expect(repo.autoSalesFrom, DateTime(2026, 11, 20));
    });

    test('every cash receipt feeds the float, other payments do not', () async {
      expect(await topUp(amount: 1000), isNull); // 22 Nov, starts the count
      await addReceipts([
        // Paid in full in Cash.
        receipt('A1', DateTime(2026, 11, 22), total: 5000),
        // Deposit only: 4,000 of 10,000 was paid.
        receipt('A2', DateTime(2026, 11, 22),
            total: 10000, deposit: 4000, balance: 6000),
        // The rest paid later in Cash.
        receipt('A2-B', DateTime(2026, 11, 22),
            total: 6000, balancePayment: true),
        // Old receipt with no deposit and no balance: paid in full.
        receipt('A0', DateTime(2026, 11, 22), total: 2000, deposit: 0),
        // Not Cash.
        receipt('A3', DateTime(2026, 11, 22), total: 7000, method: 'POS'),
        // Before the start day.
        receipt('A4', DateTime(2026, 11, 21), total: 3000),
      ]);
      // 1,000 top-up + 5,000 + 4,000 + 6,000 + 2,000 cash sales.
      expect(repo.balanceMinor(), mm(18000));
    });

    test('the start day can be moved, but not into the future', () async {
      expect(await topUp(), isNull);
      await addReceipts([receipt('A4', DateTime(2026, 11, 21), total: 3000)]);
      expect(repo.balanceMinor(), mm(1000));

      expect(await repo.setAutoSalesFrom(DateTime(2026, 11, 21), now: clock),
          isNull);
      expect(repo.autoSalesFrom, DateTime(2026, 11, 21));
      expect(repo.balanceMinor(), mm(4000));

      expect(await repo.setAutoSalesFrom(DateTime(2026, 12, 1), now: clock),
          isNotNull);
      expect(repo.autoSalesFrom, DateTime(2026, 11, 21));
    });

    test('a shop that started before this setting counts from today', () async {
      final old = PettyCashTopUp(
        id: 'pc_1',
        date: DateTime(2026, 11, 1),
        createdAt: DateTime(2026, 11, 1, 9),
        amountMinor: mm(500),
        source: PettyCashSource.cashSales,
      );
      await repo.box!.put(old.id, old.toJsonString());
      expect(repo.hasStarted, isTrue);
      expect(repo.autoSalesFrom, isNull);

      await repo.ensureAutoSalesStart(now: clock);
      expect(repo.autoSalesFrom, DateTime(2026, 11, 22));

      // It does nothing when the day is already set.
      await repo.setAutoSalesFrom(DateTime(2026, 11, 10), now: clock);
      await repo.ensureAutoSalesStart(now: clock);
      expect(repo.autoSalesFrom, DateTime(2026, 11, 10));
    });

    test('a top-up added to such a shop does not pull the start back', () async {
      final old = PettyCashTopUp(
        id: 'pc_1',
        date: DateTime(2026, 11, 1),
        createdAt: DateTime(2026, 11, 1, 9),
        amountMinor: mm(500),
        source: PettyCashSource.other,
      );
      await repo.box!.put(old.id, old.toJsonString());
      expect(await topUp(date: DateTime(2026, 11, 5)), isNull);
      expect(repo.autoSalesFrom, DateTime(2026, 11, 22));
    });

    test('a cash-out leaves the float and voiding it puts the cash back',
        () async {
      expect(await topUp(amount: 1000), isNull);
      expect(
          await repo.addCashOut(
              date: DateTime(2026, 11, 22),
              amount: 400,
              reason: CashOutReason.banked,
              note: '  slip  ',
              now: clock),
          isNull);
      expect(repo.balanceMinor(), mm(600));

      final out = repo.allCashOuts().single;
      expect(out.id, startsWith(PettyCashRepository.outIdPrefix));
      expect(out.note, 'slip');
      expect(repo.all().length, 1); // the cash-out is not a top-up

      expect(await repo.voidCashOut(out.id, '  '), isNotNull);
      expect(await repo.voidCashOut(out.id, 'Entered twice', now: clock), isNull);
      expect(repo.balanceMinor(), mm(1000));
      expect(repo.allCashOuts().single.isVoided, isTrue);
      expect(await repo.voidCashOut(out.id, 'Again', now: clock), isNotNull);
    });

    test('a cash-out can take the float below zero, with no block', () async {
      expect(await topUp(amount: 100), isNull);
      expect(
          await repo.addCashOut(
              date: DateTime(2026, 11, 22),
              amount: 250,
              reason: CashOutReason.ownerTook,
              now: clock),
          isNull);
      expect(repo.balanceMinor(), mm(-150));
    });

    test('the cash-out rules are enforced', () async {
      expect(await topUp(), isNull);
      Future<String?> add({
        double amount = 100,
        String reason = CashOutReason.banked,
        DateTime? date,
        String note = '',
      }) =>
          repo.addCashOut(
              date: date ?? DateTime(2026, 11, 22),
              amount: amount,
              reason: reason,
              note: note,
              now: clock);

      expect(await add(amount: 0), isNotNull);
      expect(await add(amount: -5), isNotNull);
      expect(await add(amount: 0.004), isNotNull);
      expect(await add(reason: 'expense'), isNotNull);
      expect(await add(date: DateTime(2026, 11, 23)), isNotNull);
      expect(await add(note: 'x' * 201), isNotNull);
      expect(repo.allCashOuts(), isEmpty);
    });

    test('the balance can be read as at an earlier day', () async {
      expect(await topUp(amount: 1000, date: DateTime(2026, 11, 1)), isNull);
      await repo.setAutoSalesFrom(DateTime(2026, 11, 1), now: clock);
      await addReceipts([
        receipt('A1', DateTime(2026, 11, 3), total: 500),
        receipt('A2', DateTime(2026, 11, 8), total: 700),
      ]);
      await repo.addCashOut(
          date: DateTime(2026, 11, 5),
          amount: 200,
          reason: CashOutReason.banked,
          now: clock);
      expect(repo.balanceMinor(asOf: DateTime(2026, 11, 2)), mm(1000));
      expect(repo.balanceMinor(asOf: DateTime(2026, 11, 4)), mm(1500));
      expect(repo.balanceMinor(asOf: DateTime(2026, 11, 6)), mm(1300));
      expect(repo.balanceMinor(), mm(2000));
    });

    test('the settings entry is not read as a top-up or a cash-out', () async {
      expect(await topUp(), isNull);
      expect(repo.box!.containsKey(PettyCashRepository.autoSalesFromKey), isTrue);
      expect(repo.all().length, 1);
      expect(repo.allCashOuts(), isEmpty);
    });
  });

  group('reports', () {
    final period =
        ReportPeriod.custom(DateTime(2026, 11, 1), DateTime(2026, 11, 30));

    ReportReceipt rec(
      String code,
      DateTime at,
      num total,
      num deposit, {
      String method = 'Cash',
      bool balancePayment = false,
    }) =>
        ReportReceipt(
          code: code,
          issuedAt: at,
          isBalancePayment: balancePayment,
          linkedCode: balancePayment ? 'A2' : null,
          totalMinor: mm(total),
          depositMinor: mm(deposit),
          paymentMethod: method,
        );

    ReportExpense spend(String id, DateTime d, num amount,
            {bool voided = false}) =>
        ReportExpense(
          id: id,
          date: d,
          categoryId: 'seed_op_rent',
          categoryName: 'Rent',
          group: 'operating',
          amountMinor: mm(amount),
          paidFrom: 'Cash',
          voided: voided,
        );

    ReportInput build({DateTime? autoFrom, bool withOuts = true}) => ReportInput(
          receipts: [
            rec('A1', DateTime(2026, 11, 5), 5000, 5000),
            rec('A2', DateTime(2026, 11, 6), 8000, 3000),
            rec('A2-B', DateTime(2026, 11, 9), 5000, 5000, balancePayment: true),
            rec('A3', DateTime(2026, 11, 7), 9000, 9000, method: 'POS'),
            rec('A0', DateTime(2026, 11, 1), 777, 777), // before the start day
            rec('A9', DateTime(2026, 12, 3), 4000, 4000), // after the period
          ],
          expenses: [
            spend('c1', DateTime(2026, 11, 12), 300),
            spend('v1', DateTime(2026, 11, 13), 5000, voided: true),
          ],
          pettyCash: [
            ReportPettyCashTopUp(
                date: DateTime(2026, 11, 2), amountMinor: mm(1000)),
          ],
          pettyCashOuts: withOuts
              ? [
                  ReportPettyCashOut(
                      date: DateTime(2026, 11, 10), amountMinor: mm(2500)),
                  ReportPettyCashOut(
                      date: DateTime(2026, 11, 11),
                      amountMinor: mm(999),
                      voided: true),
                  ReportPettyCashOut(
                      date: DateTime(2026, 12, 2), amountMinor: mm(100)),
                ]
              : const [],
          pettyCashAutoFrom: autoFrom,
        );

    test('the balance adds cash sales and takes off cash-outs', () {
      final rep =
          ReportEngine.generate(build(autoFrom: DateTime(2026, 11, 2)), period);
      // 1,000 top-up + 5,000 + 3,000 + 5,000 cash sales - 2,500 cash-out
      // - 300 expense paid from Cash. POS, voided, before and after are left out.
      expect(rep.summary.pettyCashBalanceMinor, mm(11200));
    });

    test('no cash sales count while there is no start day', () {
      final rep = ReportEngine.generate(build(), period);
      expect(rep.summary.pettyCashBalanceMinor, mm(-1800));
    });

    test('cash-outs and the start day change neither profit nor cash movement',
        () {
      final a = ReportEngine.generate(build(withOuts: false), period);
      final b = ReportEngine.generate(
          build(autoFrom: DateTime(2026, 11, 2)), period);
      expect(b.summary.netProfitMinor, a.summary.netProfitMinor);
      expect(b.summary.cashInMinor, a.summary.cashInMinor);
      expect(b.summary.cashOutMinor, a.summary.cashOutMinor);
      expect(b.summary.cashNetMinor, a.summary.cashNetMinor);
      expect(b.cashflow.closingBalanceMinor, a.cashflow.closingBalanceMinor);
    });
  });
}
