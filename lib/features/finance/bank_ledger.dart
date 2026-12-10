import 'cash_settlements.dart';
import 'models/fund_account.dart';
import 'models/fund_entry.dart';
import 'obligations.dart';
import 'petty_cash_math.dart';
import 'report_engine.dart';
import 'report_inputs.dart';
import 'tax_payables.dart';

// Every movement of money through a bank account, read from the registers.
//
// Records say where money went in different ways: an account id (bills,
// taxes, owner funds), an account name (statement imports, loans) or a payment
// method such as "Transfer" or "POS" (receipts). [BankResolver] turns each of
// them into a bank account, using the manager's choice of bank for each
// payment method. Cash is left out: the petty cash float already counts it.
//
// Pure: the caller reads Hive, so this can be tested directly.

/// One movement through a bank. [amount] is kobo: positive in, negative out.
/// [account] is the bank account id, or empty when no bank is set for [via].
class BankMove {
  final DateTime date;
  final String account, via;
  final int amount;
  const BankMove(this.date, this.account, this.via, this.amount);
}

/// Turns the text a record holds into a bank account id.
class BankResolver {
  /// Bank account id to name, every bank account.
  final Map<String, String> banks;

  /// Payment method (any case) to bank account id.
  final Map<String, String> methodBanks;

  const BankResolver(this.banks, this.methodBanks);

  static bool isCash(String via) {
    final v = via.trim().toLowerCase();
    return v == FundAccount.cashId ||
        v == floatCash ||
        v == pettyCashPaidFrom.toLowerCase() ||
        v == FundAccount.cashName.toLowerCase();
  }

  /// The bank account id, or empty when no bank is known for [via].
  String accountFor(String via) {
    final v = via.trim();
    if (banks.containsKey(v)) return v;
    final lower = v.toLowerCase();
    for (final e in banks.entries) {
      if (e.value.trim().toLowerCase() == lower) return e.key;
    }
    final id = methodBanks[lower.isEmpty ? notRecordedKey : lower];
    return id != null && banks.containsKey(id) ? id : '';
  }

  /// The method name money with no method is filed under.
  static final String notRecordedKey = ReportEngine.notRecorded.toLowerCase();
}

List<BankMove> bankMoves({
  required ReportInput input,
  required BankResolver resolver,
  Iterable<Obligation> bills = const [],
  Iterable<TaxEntry> taxes = const [],
  Iterable<FundEntry> funds = const [],
}) {
  final out = <BankMove>[];
  void add(DateTime date, String via, int amount) {
    if (amount == 0 || BankResolver.isCash(via)) return;
    final name = via.trim().isEmpty ? ReportEngine.notRecorded : via.trim();
    out.add(BankMove(DateTime(date.year, date.month, date.day),
        resolver.accountFor(name), name, amount));
  }

  // The same money the Cashflow counts, by the method each record names.
  for (final r in input.receipts) {
    add(r.issuedAt, r.paymentMethod,
        r.isBalancePayment ? r.totalMinor : r.depositMinor);
  }
  for (final x in input.expenses) {
    // Bill and tax payments are read from their registers below.
    if (x.voided || x.nonCash || x.cashOnly) continue;
    add(x.date, x.paidFrom, -x.amountMinor);
  }
  for (final a in input.assets) {
    if (a.spec.voided) continue;
    if (!a.isOpeningBalance) {
      add(a.spec.purchaseDate, a.paymentMethod, -a.spec.costMinor);
    }
    final retired = a.spec.retiredDate;
    if (retired != null && a.spec.proceedsMinor > 0) {
      add(retired, ReportEngine.notRecorded, a.spec.proceedsMinor);
    }
  }
  final voidedLoans = {
    for (final l in input.loans)
      if (l.spec.voided) l.id,
  };
  for (final l in input.loans) {
    if (l.spec.voided || l.isOpeningBalance) continue;
    add(l.spec.dateReceived, l.receivedInto, l.spec.principalMinor);
  }
  for (final p in input.repayments) {
    final r = p.spec;
    if (r.voided || voidedLoans.contains(r.loanId)) continue;
    add(r.date, p.paymentMethod, -(r.principalMinor + r.interestMinor));
  }
  // Cash banked from petty cash goes into a bank; a bank withdrawal for petty
  // cash comes out of one (the record does not say which).
  for (final o in input.pettyCashOuts) {
    if (o.voided || !o.banked) continue;
    add(o.date, o.toMethod, o.amountMinor);
  }
  for (final t in input.pettyCash) {
    if (t.voided || t.source != PettyCashSource.bankWithdrawal) continue;
    add(t.date, ReportEngine.notRecorded, -t.amountMinor);
  }

  // Money the Cashflow does not read: bills, taxes and owner funds.
  for (final o in bills) {
    if (o.voidReason.isNotEmpty) continue;
    if (o.kind == Obligation.prepayment) {
      final from = o.paidFrom.isEmpty ? '' : o.paidFrom.first;
      add(o.date, from, -o.amount);
    } else {
      for (var i = 0; i < o.payments.length; i++) {
        add(o.payments[i].date, i < o.paidFrom.length ? o.paidFrom[i] : '',
            -o.payments[i].amount);
      }
    }
  }
  for (final t in taxes) {
    if (!t.remittance || t.voidReason.isNotEmpty) continue;
    add(t.date, t.paidFrom, -t.amount);
  }
  for (final e in funds) {
    // Loans and their repayments move money through the Loans register, and
    // an entry tied to a petty cash cash-out moved no bank money.
    if (e.isVoided ||
        e.accountId.isEmpty ||
        e.cashOutId.isNotEmpty ||
        e.kind == FundKind.directorLoan ||
        e.kind == FundKind.loanRepayment) {
      continue;
    }
    if (FundKind.isMoneyIn(e.kind)) add(e.date, e.accountId, e.amountMinor);
    if (FundKind.isMoneyOut(e.kind)) add(e.date, e.accountId, -e.amountMinor);
  }
  return out;
}
