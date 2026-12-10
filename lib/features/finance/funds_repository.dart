import 'package:hive/hive.dart';

import 'accounts_repository.dart';
import 'business_profile_repository.dart';
import 'cama_rules.dart';
import 'dividend_withholding.dart';
import 'finance_boxes.dart';
import 'finance_repository.dart';
import 'fund_math.dart';
import 'loan_repository.dart';
import 'models/business_profile.dart';
import 'models/cac_filing.dart';
import 'models/date_text.dart';
import 'models/expense_category.dart';
import 'models/fund_account.dart';
import 'models/fund_entry.dart';
import 'models/loan.dart';
import 'models/loan_transaction.dart';
import 'models/owner_person.dart';
import 'models/petty_cash_out.dart';
import 'owners_repository.dart';
import 'petty_cash_repository.dart';
import 'petty_cash_math.dart' show CashOutReason, pettyCashPaidFrom;
import 'profit_sharing.dart';
import 'tax_payables.dart';

/// One entry to be saved, for [FundsRepository.add].
class FundDraft {
  final String kind;
  final DateTime date;

  /// In naira (or the business currency). Saved as whole minor units.
  final double amount;
  final String personId;
  final String accountId;
  final String sourceName;
  final String description;
  final String note;

  /// For a loan repayment: the loan being paid back (from
  /// [FundsRepository.ownerLoansFor]). Left empty, the person's only
  /// outstanding loan is used; with several, one must be chosen.
  final String loanId;

  /// For classifying cash the owner took out of petty cash: the cash-out.
  /// The kind, date and amount must then match it. See
  /// [FundsRepository.add].
  final String cashOutId;

  /// For an expense paid by a person: the expense category, and
  /// [FundKind.treatmentLoan] or [FundKind.treatmentCapital].
  final String categoryId;
  final String treatment;

  /// For an allotment (required) and for money for shares (optional): the
  /// number of shares and the nominal value of one share in minor units. Shares
  /// x nominal value is share capital; the rest of the amount is premium.
  final int shareCount;
  final int nominalMinor;

  /// For a dividend paid: the tax withheld, in naira. Then [amount] is the
  /// whole dividend settled and the cash paid is [amount] less this. Saved as
  /// a WHT charge in Tax payables as well as on the entry.
  final double withheld;

  const FundDraft({
    required this.kind,
    required this.date,
    required this.amount,
    this.personId = '',
    this.accountId = '',
    this.sourceName = '',
    this.description = '',
    this.note = '',
    this.loanId = '',
    this.cashOutId = '',
    this.categoryId = '',
    this.treatment = '',
    this.shareCount = 0,
    this.nominalMinor = 0,
    this.withheld = 0,
  });
}

/// The outcome of [FundsRepository.add].
class FundSaveResult {
  /// A message for the user, or null when the entry was saved.
  final String? error;
  final String? id;

  /// A soft message that does not stop the save, or null.
  final String? warning;

  const FundSaveResult.failed(String message)
      : error = message,
        id = null,
        warning = null;

  const FundSaveResult.saved(this.id, {this.warning}) : error = null;

  bool get ok => error == null;
}

/// The outcome of declaring one dividend to every shareholder.
class DeclareAllResult {
  /// A message for the user, or null when every part was saved.
  final String? error;

  /// The entries saved, one per shareholder.
  final List<String> ids;

  /// Each shareholder's part in minor units, person id to amount, in the
  /// order of the people register.
  final Map<String, int> partsMinor;

  const DeclareAllResult.failed(String message)
      : error = message,
        ids = const [],
        partsMinor = const {};

  const DeclareAllResult.saved(this.ids, this.partsMinor) : error = null;

  bool get ok => error == null;
}

/// Reads and writes Director/Shareholder Funds entries. Uses only the `hive`
/// package and the other finance repositories, so it can be tested directly.
///
/// Rules enforced here, not only in the screens:
///  - the business type must be saved first; the kinds offered follow it (a
///    limited company has shares, dividends and director advances; a sole
///    proprietor or partnership has capital and drawings)
///  - amount above zero; the date cannot be in the future
///  - every money entry names an account (Cash or an active bank account); a
///    non-cash asset has no account
///  - a loan repayment can never take what is owed to the person below zero,
///    on any date; an advance returned can never take what the director owes
///    below zero
///  - a dividend goes to a shareholder who holds shares on that date
///  - money for shares goes to a shareholder; an advance goes to a director
///  - a deposit for shares goes to a shareholder and is held until an
///    allotment turns it into shares; an allotment can never be more than the
///    person has deposited, on any date, and needs the number of shares and
///    the nominal value (shares x nominal value is capital, the rest premium)
///  - a declared dividend goes to a shareholder who holds shares on that
///    date; a payment against it can never be more than is declared and
///    unpaid, on any date, and needs only that the person is a shareholder
///  - a deposit or a declared dividend cannot be voided while an allotment or
///    a payment depends on it
///  - no edit and no delete; the only change allowed is voiding, with a
///    reason. A loan or an advance cannot be voided while repayments or
///    returns depend on it.
///
/// Loans and repayments go through the Loans register (Phase 2c part 2):
///  - a loan from a person creates a loan there (lender type "owner", lender
///    name the person's name) and the entry keeps the loan's id
///  - a loan repayment creates a repayment on one of that person's loans, with
///    no interest, and the entry keeps the loan's and the repayment's ids
///  - voiding the entry voids the loan or repayment there too
///  - the register moves the petty cash float for these, so they are not
///    counted again here (see [movesPettyCashFloat])
/// Cash the owner took out of petty cash can be classified (drawings,
/// dividend or director advance): the entry is linked to the cash-out, which
/// stays as it is and keeps moving the float, so the entry does not move it
/// again. A cash-out can be classified once; voiding the entry puts it back
/// in the list to classify.
/// Tax withheld on a dividend payment (Phase 6b-4): the entry's amount is the
/// cash paid, the tax withheld is saved with it and as a WHT charge in Tax
/// payables, and the dividend settled is both together. Voiding the payment
/// voids the charge. Either both records are saved or neither.
/// Either both records are saved or neither. Entries saved before the link
/// have no loan id and stay as they were.
class FundsRepository {
  FundsRepository._();
  static final FundsRepository instance = FundsRepository._();

  static const String idPrefix = 'fnd_';
  static const int maxNoteLength = 200;
  static const int maxNameLength = 100;
  static const int maxDescriptionLength = 100;
  static const int maxReasonLength = 200;
  static const double maxAmount = 1000000000000;

  Box<dynamic>? get box {
    try {
      return Hive.isBoxOpen(FinanceBoxes.fundsBox)
          ? Hive.box<dynamic>(FinanceBoxes.fundsBox)
          : null;
    } catch (_) {
      return null;
    }
  }

  bool get isReady => box != null;

  static const String _unavailable =
      'Owner funds are not available on this device.';

  // ---- reading ---------------------------------------------------------------

  /// Every entry, voided ones included, oldest first. Damaged records are
  /// skipped.
  List<FundEntry> all() {
    final b = box;
    if (b == null) return const [];
    final list = <FundEntry>[];
    try {
      for (final v in b.values) {
        final e = FundEntry.tryParse(v);
        if (e != null) list.add(e);
      }
    } catch (_) {
      return const [];
    }
    list.sort((a, c) {
      final d = a.date.compareTo(c.date);
      if (d != 0) return d;
      final t = a.createdAt.compareTo(c.createdAt);
      return t != 0 ? t : a.id.compareTo(c.id);
    });
    return list;
  }

  FundEntry? byId(String id) {
    try {
      return FundEntry.tryParse(box?.get(id));
    } catch (_) {
      return null;
    }
  }

  /// What the company owes [personId] on loans on [asOf] (today when null).
  int loanBalanceMinorOf(String personId, {DateTime? asOf}) =>
      loanBalanceMinor(all(), personId, asOf: asOf ?? DateTime.now());

  PersonFundSummary summaryOf(String personId, {DateTime? asOf}) =>
      summarisePerson(all(), personId, asOf: asOf ?? DateTime.now());

  /// True when any entry (voided ones included) uses the person, so the person
  /// can only be made inactive. When the box is not available this says yes,
  /// to be safe.
  bool usesPerson(String personId) => _uses((e) => e.personId == personId);

  /// True when any entry (voided ones included) uses the account.
  bool usesAccount(String accountId) =>
      _uses((e) => e.accountId == accountId);

  bool _uses(bool Function(FundEntry e) test) {
    if (box == null) return true;
    try {
      return all().any(test);
    } catch (_) {
      return true;
    }
  }

  Box<dynamic>? get _taxBox {
    try {
      return Hive.isBoxOpen(FinanceBoxes.taxBox)
          ? Hive.box<dynamic>(FinanceBoxes.taxBox)
          : null;
    } catch (_) {
      return null;
    }
  }

  // ---- Partnership profit sharing --------------------------------------------

  /// The year ends for which profit (or loss) is shared and not voided.
  Set<DateTime> profitSharedDates() => {
        for (final e in all())
          if (FundKind.isProfitShare(e.kind) && !e.isVoided) e.date,
      };

  /// Shares [profitMinor] (negative for a loss) for the year ended [yearEnd]
  /// between the partners, one entry each, by the profit shares on that day.
  /// All the entries are saved or none. No money moves. Returns an error
  /// message, or null.
  Future<String?> shareProfit(
      {required DateTime yearEnd,
      required int profitMinor,
      DateTime? now}) async {
    final b = box;
    if (b == null) return _unavailable;
    if (BusinessProfileRepository.instance.profile.type !=
        BusinessType.partnership) {
      return 'Profit is shared between partners, in a partnership.';
    }
    final clock = now ?? DateTime.now();
    final day = dateOnly(yearEnd);
    if (day.isAfter(dateOnly(clock))) {
      return 'The year end cannot be in the future.';
    }
    if (profitMinor == 0) return 'There is no profit or loss to share.';
    if (profitSharedDates().contains(day)) {
      return 'Profit for the year ended ${ymd(day)} is already shared. Void '
          'it first to share it again.';
    }
    final bp = <String, int>{
      for (final p in OwnersRepository.instance.all())
        if (p.profitShareBpAt(day) > 0) p.id: p.profitShareBpAt(day),
    };
    final problem = profitShareProblem(bp);
    if (problem != null) return problem;

    final loss = profitMinor < 0;
    final note = loss
        ? 'Share of the loss for the year ended ${ymd(day)}'
        : 'Share of the profit for the year ended ${ymd(day)}';
    var stamp = clock.microsecondsSinceEpoch;
    final saved = <String>[];
    for (final line in planProfitShares(profitMinor, bp)) {
      if (line.amountMinor == 0) continue;
      while (b.containsKey('$idPrefix$stamp')) {
        stamp++;
      }
      final id = '$idPrefix$stamp';
      final entry = FundEntry(
        id: id,
        kind: loss ? FundKind.lossShare : FundKind.profitShare,
        date: day,
        createdAt: clock,
        amountMinor: line.amountMinor.abs(),
        personId: line.personId,
        note: note,
      );
      try {
        await b.put(id, entry.toJsonString());
        saved.add(id);
      } catch (_) {
        for (final done in saved) {
          try {
            await b.delete(done);
          } catch (_) {}
        }
        return 'Could not save the profit sharing. Please try again.';
      }
    }
    return null;
  }

  /// Voids every profit (or loss) share dated [yearEnd], so the year can be
  /// shared again. All are voided or none. Returns an error message, or null.
  Future<String?> voidProfitShare(DateTime yearEnd, String reason,
      {DateTime? now}) async {
    final b = box;
    if (b == null) return _unavailable;
    final clean = reason.trim();
    if (clean.isEmpty) return 'Enter the reason for voiding.';
    if (clean.length > maxReasonLength) {
      return 'The reason is too long (at most $maxReasonLength characters).';
    }
    final day = dateOnly(yearEnd);
    final live = [
      for (final e in all())
        if (FundKind.isProfitShare(e.kind) && !e.isVoided && e.date == day) e
    ];
    if (live.isEmpty) return 'No profit shared for ${ymd(day)} was found.';
    final clock = now ?? DateTime.now();
    final done = <FundEntry>[];
    for (final e in live) {
      try {
        await b.put(e.id, e.voided(clock, clean).toJsonString());
        done.add(e);
      } catch (_) {
        for (final d in done) {
          try {
            await b.put(d.id, d.toJsonString());
          } catch (_) {}
        }
        return 'Could not void the profit sharing. Please try again.';
      }
    }
    return null;
  }

  // ---- CAC return of allotment -----------------------------------------------

  /// The date each allotment's return was filed with the CAC, by allotment id.
  /// Kept as a small separate record in the funds box, because entries are
  /// never edited. Damaged records are skipped.
  Map<String, DateTime> cacFilings() {
    final b = box;
    if (b == null) return const {};
    final out = <String, DateTime>{};
    try {
      for (final v in b.values) {
        final f = CacFiling.tryParse(v);
        if (f != null) out[f.allotmentId] = f.filedOn;
      }
    } catch (_) {
      return const {};
    }
    return out;
  }

  /// The allotments that are not voided and whose return has not been filed,
  /// oldest first.
  List<FundEntry> unfiledAllotments() {
    final filed = cacFilings();
    return [
      for (final e in all())
        if (e.kind == FundKind.allotDeposit &&
            !e.isVoided &&
            !filed.containsKey(e.id))
          e,
    ];
  }

  /// Records the day the return of allotment for [allotmentId] was filed.
  /// Returns an error message, or null. A filing can be recorded once; clear it
  /// first to record another date.
  Future<String?> recordCacFiling(String allotmentId, DateTime filedOn,
      {DateTime? now}) async {
    final b = box;
    if (b == null) return _unavailable;
    final e = byId(allotmentId);
    if (e == null || e.kind != FundKind.allotDeposit) {
      return 'That allotment could not be found.';
    }
    if (e.isVoided) return 'That allotment is voided.';
    final clock = now ?? DateTime.now();
    final day = dateOnly(filedOn);
    if (day.isAfter(dateOnly(clock))) {
      return 'The filing date cannot be in the future.';
    }
    if (day.isBefore(e.date)) {
      return 'The return cannot be filed before the allotment (${ymd(e.date)}).';
    }
    if (cacFilings().containsKey(allotmentId)) {
      return 'A filing date is already recorded. Clear it first to change it.';
    }
    try {
      await b.put(
          CacFiling.keyFor(allotmentId),
          CacFiling.encode(
              allotmentId: allotmentId, filedOn: day, recordedAt: clock));
    } catch (_) {
      return 'Could not save the filing date. Please try again.';
    }
    return null;
  }

  /// Removes a recorded filing date, so the allotment shows as not filed
  /// again. Returns an error message, or null.
  Future<String?> clearCacFiling(String allotmentId) async {
    final b = box;
    if (b == null) return _unavailable;
    if (!cacFilings().containsKey(allotmentId)) {
      return 'No filing date is recorded for that allotment.';
    }
    try {
      await b.delete(CacFiling.keyFor(allotmentId));
    } catch (_) {
      return 'Could not clear the filing date. Please try again.';
    }
    return null;
  }

  // ---- cash taken by the owner ----------------------------------------------

  /// The ids of the cash-outs that a live entry classifies.
  Set<String> classifiedCashOutIds() => {
        for (final e in all())
          if (!e.isVoided && e.cashOutId.isNotEmpty) e.cashOutId,
      };

  /// The live entry that classifies [cashOutId], or null.
  FundEntry? classificationOf(String cashOutId) {
    for (final e in all()) {
      if (!e.isVoided && e.cashOutId == cashOutId) return e;
    }
    return null;
  }

  /// The "Taken by owner" cash-outs that are not voided, newest first, with
  /// the entry that classifies each (null when not yet classified).
  List<({PettyCashCashOut cashOut, FundEntry? entry})> ownerCashOuts() {
    final entries = {
      for (final e in all())
        if (!e.isVoided && e.cashOutId.isNotEmpty) e.cashOutId: e,
    };
    return [
      for (final o in PettyCashRepository.instance.allCashOuts())
        if (!o.isVoided && o.reason == CashOutReason.ownerTook)
          (cashOut: o, entry: entries[o.id]),
    ];
  }

  String? _cashOutProblem(FundDraft d) {
    final id = d.cashOutId.trim();
    if (!FundKind.forCashTakenByOwner.contains(d.kind)) {
      return 'Cash the owner took can be recorded as drawings, a dividend or '
          'an advance to a director.';
    }
    PettyCashCashOut? out;
    for (final o in PettyCashRepository.instance.allCashOuts()) {
      if (o.id == id) out = o;
    }
    if (out == null) return 'That cash-out could not be found.';
    if (out.isVoided) return 'That cash-out is voided.';
    if (out.reason != CashOutReason.ownerTook) {
      return 'That cash-out was not marked as taken by the owner.';
    }
    if (classificationOf(id) != null) {
      return 'That cash-out is already classified. Void its entry first to '
          'classify it again.';
    }
    if (d.accountId.trim() != FundAccount.cashId) {
      return 'Cash the owner took came out of Cash (petty cash).';
    }
    if ((d.amount * 100).round() != out.amountMinor ||
        dateOnly(d.date) != dateOnly(out.date)) {
      return 'The amount and date must match the cash-out.';
    }
    return null;
  }

  // ---- loans register --------------------------------------------------------

  /// What a loan or repayment is paid from or received into, as the Loans
  /// register names it. Cash must be spelled the way the petty cash float
  /// expects, because that is how the register decides to move the float.
  String registerAccountName(String accountId) {
    if (accountId == FundAccount.cashId) return pettyCashPaidFrom;
    return AccountsRepository.instance.byId(accountId)?.name ?? '';
  }

  /// The loans from [personId] that still have something owed, oldest first.
  /// These are the loans a repayment can be made against.
  List<LoanSnapshot> ownerLoansFor(String personId) {
    final loans = LoanRepository.instance;
    final lb = loans.loanBox;
    if (lb == null || personId.isEmpty) return const [];
    final out = <LoanSnapshot>[];
    for (final e in all()) {
      if (e.isVoided ||
          e.kind != FundKind.directorLoan ||
          e.personId != personId ||
          e.loanId.isEmpty) {
        continue;
      }
      final loan = lb.get(e.loanId);
      if (loan == null) continue;
      final snap = loans.snapshot(loan);
      if (snap.isActive) out.add(snap);
    }
    return out;
  }

  // ---- checks ----------------------------------------------------------------

  static DateTime dateOnly(DateTime d) => DateTime(d.year, d.month, d.day);

  /// What is wrong with the draft on its own (no register or account lookups),
  /// or null.
  static String? problemWith(FundDraft d, DateTime today) {
    if (!FundKind.isValid(d.kind)) return 'Choose what kind of entry this is.';
    if (d.amount.isNaN || d.amount.isInfinite || d.amount <= 0) {
      return 'Enter an amount above zero.';
    }
    if (d.amount > maxAmount) return 'That amount is too large.';
    if (double.parse(d.amount.toStringAsFixed(2)) <= 0) {
      return 'Enter an amount above zero.';
    }
    if (dateOnly(d.date).isAfter(dateOnly(today))) {
      return 'The date cannot be in the future.';
    }
    if (d.withheld.isNaN || d.withheld.isInfinite || d.withheld < 0) {
      return 'The tax withheld cannot be negative.';
    }
    if (d.withheld > 0) {
      if (!FundKind.usesWithholding(d.kind)) {
        return 'Tax can be withheld only on a dividend payment.';
      }
      if ((d.withheld * 100).round() >= (d.amount * 100).round()) {
        return 'The tax withheld must be less than the dividend.';
      }
    }
    if (d.note.trim().length > maxNoteLength) {
      return 'The note is too long (at most $maxNoteLength characters).';
    }
    if (FundKind.needsSourceName(d.kind)) {
      final s = d.sourceName.trim();
      if (s.isEmpty) return 'Enter who gave the grant.';
      if (s.length > maxNameLength) {
        return 'The name is too long (at most $maxNameLength characters).';
      }
    }
    if (FundKind.needsExpense(d.kind)) {
      if (d.categoryId.trim().isEmpty) {
        return 'Choose what the money was spent on.';
      }
      if (!FundKind.treatments.contains(d.treatment)) {
        return 'Choose whether the business pays it back or takes it as capital.';
      }
    }
    final count = d.shareCount;
    final nominal = d.nominalMinor;
    if (count < 0 || nominal < 0) {
      return 'The number of shares and the nominal value cannot be negative.';
    }
    if (FundKind.usesShareCount(d.kind)) {
      if (d.kind == FundKind.allotDeposit && (count <= 0 || nominal <= 0)) {
        return 'Enter the number of shares and the nominal value of one share.';
      }
      if (count > 0 || nominal > 0) {
        if (count <= 0 || nominal <= 0) {
          return 'Enter both the number of shares and the nominal value of '
              'one share, or neither.';
        }
        if (count > OwnersRepository.maxShares) {
          return 'That number of shares is too large.';
        }
        final amountMinor = (d.amount * 100).round();
        if (count > amountMinor ~/ nominal) {
          return 'Share capital (shares x nominal value) cannot be more than '
              'the amount.';
        }
      }
    } else if (count != 0 || nominal != 0) {
      return 'A number of shares applies only to money for shares and to '
          'allotments.';
    }
    if (FundKind.needsDescription(d.kind)) {
      final s = d.description.trim();
      if (s.isEmpty) return 'Enter what was put in, for example "Printing machine".';
      if (s.length > maxDescriptionLength) {
        return 'The description is too long (at most $maxDescriptionLength characters).';
      }
    }
    return null;
  }

  String? _personProblem(FundDraft d, OwnersRepository owners) {
    final kind = d.kind;
    final pid = d.personId.trim();
    if (kind == FundKind.outsideGrant) {
      return pid.isEmpty ? null : 'A grant from outside the company has no person.';
    }
    if (pid.isEmpty) {
      return kind == FundKind.undecided ? null : 'Choose the person.';
    }
    final p = owners.byId(pid);
    if (p == null) return 'That person could not be found.';
    if (!p.active) return '${p.name} is inactive. Make them active first.';
    if ((kind == FundKind.shares ||
            kind == FundKind.depositForShares ||
            kind == FundKind.allotDeposit ||
            kind == FundKind.dividendPaid) &&
        !p.hasRole(OwnerRole.shareholder)) {
      return '${p.name} is not a shareholder.';
    }
    if ((kind == FundKind.directorAdvance || kind == FundKind.advanceReturned) &&
        !p.hasRole(OwnerRole.director)) {
      return '${p.name} is not a director.';
    }
    if (kind == FundKind.dividend || kind == FundKind.dividendDeclared) {
      if (!p.hasRole(OwnerRole.shareholder)) return '${p.name} is not a shareholder.';
      if (p.sharesAt(d.date) <= 0) {
        return '${p.name} holds no shares on that date, so no dividend can be paid.';
      }
    }
    return null;
  }

  /// Finds an expense category that profit and loss counts (direct or
  /// operating) by id. Replaced in tests.
  static bool Function(String id) categoryExists = (id) {
    final repo = FinanceRepository.instance;
    for (final g in [
      ExpenseCategory.groupDirect,
      ExpenseCategory.groupOperating
    ]) {
      if (repo.expenseCategories(g).any((c) => c.id == id)) return true;
    }
    return false;
  };

  String? _accountProblem(FundDraft d, AccountsRepository accounts) {
    final aid = d.accountId.trim();
    if (!FundKind.needsAccount(d.kind)) {
      if (aid.isEmpty) return null;
      if (d.kind == FundKind.paidForBusiness) {
        return 'The person paid it, so no business account moved.';
      }
      if (d.kind == FundKind.nonCashAsset) {
        return 'A non-cash asset moves no money, so it has no account.';
      }
      return 'No money moves for this entry, so it has no account.';
    }
    if (aid.isEmpty) return 'Choose the account the money went into or came from.';
    final a = accounts.byId(aid);
    if (a == null) return 'That account could not be found.';
    if (!a.active) return '${a.name} is inactive. Choose another account.';
    return null;
  }

  // ---- changes ---------------------------------------------------------------

  /// Saves one entry. Every check runs first; when one fails nothing is saved.
  Future<FundSaveResult> add(FundDraft d, {DateTime? now}) async {
    final b = box;
    if (b == null) return const FundSaveResult.failed(_unavailable);
    final type = BusinessProfileRepository.instance.profile.type;
    if (!BusinessType.isValid(type)) {
      return const FundSaveResult.failed(
          'Choose and save the business type first.');
    }
    if (!FundKind.acceptedFor(type).contains(d.kind)) {
      return FundSaveResult.failed(
          'This kind of entry is not available for a ${BusinessType.label(type)}.');
    }
    final clock = now ?? DateTime.now();
    final basic = problemWith(d, clock);
    if (basic != null) return FundSaveResult.failed(basic);
    final owners = OwnersRepository.instance;
    final personErr = _personProblem(d, owners);
    if (personErr != null) return FundSaveResult.failed(personErr);
    final accountErr = _accountProblem(d, AccountsRepository.instance);
    if (accountErr != null) return FundSaveResult.failed(accountErr);
    if (d.cashOutId.trim().isNotEmpty) {
      final cashErr = _cashOutProblem(d);
      if (cashErr != null) return FundSaveResult.failed(cashErr);
    }
    if (FundKind.needsExpense(d.kind) && !categoryExists(d.categoryId.trim())) {
      return const FundSaveResult.failed(
          'That expense is not one profit and loss counts. Choose another.');
    }

    var stamp = clock.microsecondsSinceEpoch;
    while (b.containsKey('$idPrefix$stamp')) {
      stamp++;
    }
    final id = '$idPrefix$stamp';
    final withheldMinor = FundKind.usesWithholding(d.kind)
        ? (d.withheld * 100).round()
        : 0;
    var entry = FundEntry(
      id: id,
      kind: d.kind,
      date: dateOnly(d.date),
      createdAt: clock,
      amountMinor: (d.amount * 100).round() - withheldMinor,
      withheldMinor: withheldMinor,
      taxEntryId: withheldMinor > 0 ? '${FundEntry.taxIdPrefix}$id' : '',
      personId: d.personId.trim(),
      accountId: FundKind.needsAccount(d.kind) ? d.accountId.trim() : '',
      sourceName: FundKind.needsSourceName(d.kind) ? d.sourceName.trim() : '',
      description:
          FundKind.needsDescription(d.kind) ? d.description.trim() : '',
      note: d.note.trim(),
      cashOutId: d.cashOutId.trim(),
      categoryId: FundKind.needsExpense(d.kind) ? d.categoryId.trim() : '',
      treatment: FundKind.needsExpense(d.kind) ? d.treatment : '',
      shareCount: FundKind.usesShareCount(d.kind) ? d.shareCount : 0,
      nominalMinor: FundKind.usesShareCount(d.kind) ? d.nominalMinor : 0,
    );

    final existing = all();
    if (d.kind == FundKind.allotDeposit) {
      final bad =
          firstNegativeDepositDate([...existing, entry], entry.personId);
      if (bad != null) {
        final name = owners.byId(entry.personId)?.name ?? 'this person';
        return FundSaveResult.failed(
            '$name has not deposited that much for shares by ${ymd(bad)}. '
            'An allotment cannot be more than the deposits received up to '
            'that date.');
      }
    }
    if (d.kind == FundKind.dividendPaid) {
      final bad = firstNegativeDividendPayableDate(
          [...existing, entry], entry.personId);
      if (bad != null) {
        final name = owners.byId(entry.personId)?.name ?? 'this person';
        return FundSaveResult.failed(
            'No dividend is declared for $name to that amount on ${ymd(bad)}. '
            'A payment cannot be more than the dividends declared up to that '
            'date.');
      }
    }
    if (d.kind == FundKind.expenseRepaid) {
      final bad =
          firstNegativeExpenseOwedDate([...existing, entry], entry.personId);
      if (bad != null) {
        final name = owners.byId(entry.personId)?.name ?? 'this person';
        return FundSaveResult.failed(
            'The business does not owe $name that much for expenses they '
            'paid on ${ymd(bad)}. A repayment cannot be more than those '
            'expenses.');
      }
    }
    if (d.kind == FundKind.loanRepayment) {
      final bad = firstNegativeLoanDate([...existing, entry], entry.personId);
      if (bad != null) {
        final name = owners.byId(entry.personId)?.name ?? 'this person';
        return FundSaveResult.failed(
            'The company does not owe $name that much on ${ymd(bad)}. '
            'A repayment cannot be more than the loans received up to that date.');
      }
    }

    if (d.kind == FundKind.advanceReturned) {
      final bad =
          firstNegativeAdvanceDate([...existing, entry], entry.personId);
      if (bad != null) {
        final name = owners.byId(entry.personId)?.name ?? 'this person';
        return FundSaveResult.failed(
            '$name does not owe the business that much on ${ymd(bad)}. '
            'An advance returned cannot be more than the advances paid up to that date.');
      }
    }

    String? warning;
    if (withheldMinor > 0) {
      warning = 'Tax withheld is now owed in Tax payables (WHT). Record the '
          'payment there when you remit it.';
    }
    if (d.kind == FundKind.shares) {
      warning = sharesOverCapitalWarning(
        paidMinor: shareCapitalAddedMinor([...existing, entry]),
        capitalMinor: owners.shareCapitalMinor(),
      );
    } else if (d.kind == FundKind.allotDeposit) {
      warning = 'Now update the shareholding in the people register to match, '
          'and file the return of allotment with the CAC.';
    } else if (d.kind == FundKind.directorAdvance) {
      warning = camaAdvanceEntryWarning;
    }

    // The Loans register half. Saved first, so a refusal there stops the whole
    // entry; undone below if the entry itself cannot be saved.
    final loans = LoanRepository.instance;
    String? newLoanId;
    String? newTxnId;
    if (d.kind == FundKind.directorLoan) {
      if (loans.loanBox == null) {
        return const FundSaveResult.failed(
            'Loans are not available on this device.');
      }
      final person = owners.byId(entry.personId);
      final r = await loans.saveLoan(
        lenderName: person?.name ?? '',
        lenderType: Loan.ownerLenderType,
        dateReceived: entry.date,
        principal: d.amount,
        receivedInto: registerAccountName(entry.accountId),
        notes: entry.note.isEmpty
            ? 'Entered in owner funds'
            : 'Entered in owner funds. ${entry.note}',
        now: clock,
      );
      if (!r.ok) return FundSaveResult.failed(r.error!);
      newLoanId = r.id;
      entry = _withLoanLinks(entry, loanId: r.id!);
    } else if (d.kind == FundKind.loanRepayment) {
      final options = ownerLoansFor(entry.personId);
      var target = d.loanId.trim();
      if (target.isEmpty) {
        if (options.length == 1) {
          target = options.first.loan.id;
        } else if (options.length > 1) {
          return const FundSaveResult.failed(
              'Choose which loan this repayment is for.');
        }
        // No loan in the register: an entry from before the link. It is saved
        // on its own, as it always was.
      } else if (!options.any((o) => o.loan.id == target)) {
        return const FundSaveResult.failed(
            'That loan is not one this person is still owed on.');
      }
      if (target.isNotEmpty) {
        final r = await loans.saveRepayment(
          loanId: target,
          date: entry.date,
          principalAmount: d.amount,
          paymentMethod: registerAccountName(entry.accountId),
          note: entry.note.isEmpty
              ? 'Entered in owner funds'
              : 'Entered in owner funds. ${entry.note}',
          now: clock,
        );
        if (!r.ok) return FundSaveResult.failed(r.error!);
        newTxnId = r.id;
        entry = _withLoanLinks(entry, loanId: target, loanTxnId: r.id!);
      }
    }

    // The Tax payables half: the WHT charge for tax withheld on a dividend.
    String? newTaxId;
    if (entry.withheldMinor > 0) {
      final tb = _taxBox;
      if (tb == null) {
        return const FundSaveResult.failed(
            'Tax payables are not available on this device.');
      }
      final charge =
          withholdingChargeFor(entry, owners.byId(entry.personId)?.name ?? '');
      try {
        await tb.put(charge.id, charge.encode());
        newTaxId = charge.id;
      } catch (_) {
        return const FundSaveResult.failed(
            'Could not save the tax withheld. Please try again.');
      }
    }

    try {
      await b.put(id, entry.toJsonString());
    } catch (_) {
      if (newTaxId != null) {
        try {
          await _taxBox?.delete(newTaxId);
        } catch (_) {}
      }
      if (newTxnId != null) await loans.discardRepayment(newTxnId);
      if (newLoanId != null) await loans.discardLoan(newLoanId);
      return const FundSaveResult.failed(
          'Could not save the entry. Please try again.');
    }
    return FundSaveResult.saved(id, warning: warning);
  }

  /// The parts a dividend of [amount] declared on [date] would give each
  /// shareholder, by the shares each holds on that date in the people
  /// register. Person id to minor units; empty when no one holds shares.
  /// Nothing is saved.
  Map<String, int> dividendPartsByShares(DateTime date, double amount) {
    if (!amount.isFinite) return {};
    final day = dateOnly(date);
    return splitByShares((amount * 100).round(), {
      for (final p in OwnersRepository.instance.all())
        if (p.sharesAt(day) > 0) p.id: p.sharesAt(day),
    });
  }

  /// Declares one dividend of [amount] to every person who holds shares on
  /// [date], split by the shares each holds then (see [splitByShares]), saved
  /// as one "Dividend declared" entry per shareholder. All the parts are
  /// checked together first; if one cannot be saved, none is kept.
  Future<DeclareAllResult> declareToAllShareholders({
    required DateTime date,
    required double amount,
    String note = '',
    DateTime? now,
  }) async {
    if (box == null) return const DeclareAllResult.failed(_unavailable);
    final type = BusinessProfileRepository.instance.profile.type;
    if (type != BusinessType.limited) {
      return const DeclareAllResult.failed(
          'Only a limited company declares dividends to shareholders.');
    }
    if (!amount.isFinite || (amount * 100).round() <= 0) {
      return const DeclareAllResult.failed('Enter an amount above zero.');
    }
    final parts = dividendPartsByShares(date, amount);
    if (parts.isEmpty) {
      return DeclareAllResult.failed(
          'No one holds shares on ${ymd(dateOnly(date))}. Record the '
          'shareholdings in the people register first.');
    }
    if (parts.values.any((v) => v <= 0)) {
      return DeclareAllResult.failed(
          'The amount is too small to split between ${parts.length} '
          'shareholders.');
    }
    final owners = OwnersRepository.instance;
    final ids = parts.keys.toList();
    final drafts = [
      for (final id in ids)
        FundDraft(
          kind: FundKind.dividendDeclared,
          date: date,
          amount: parts[id]! / 100,
          personId: id,
          note: note,
        ),
    ];
    final problem = checkBatch(drafts, now: now);
    if (problem != null) {
      final name = owners.byId(ids[problem.index])?.name ?? 'A shareholder';
      return DeclareAllResult.failed('$name: ${problem.message}');
    }
    final saved = <String>[];
    for (var i = 0; i < drafts.length; i++) {
      final r = await add(drafts[i], now: now);
      if (!r.ok) {
        await discardEntries(saved);
        final name = owners.byId(ids[i])?.name ?? 'A shareholder';
        return DeclareAllResult.failed(
            '$name: ${r.error} Nothing was saved.');
      }
      saved.add(r.id!);
    }
    return DeclareAllResult.saved(saved, parts);
  }

  /// Checks several drafts together without saving anything, for a caller
  /// that saves them one after another (the statement importer). Every check
  /// [add] makes on its own runs here too, and the loan repayments are also
  /// checked against each other: two repayments in one batch cannot together
  /// take a loan, or what is owed to the person, below zero.
  ///
  /// Returns the position of the first draft that cannot be saved and why, or
  /// null when all of them can.
  ({int index, String message})? checkBatch(List<FundDraft> drafts,
      {DateTime? now}) {
    if (box == null) return (index: 0, message: _unavailable);
    final type = BusinessProfileRepository.instance.profile.type;
    if (!BusinessType.isValid(type)) {
      return (index: 0, message: 'Choose and save the business type first.');
    }
    final clock = now ?? DateTime.now();
    final owners = OwnersRepository.instance;
    final accounts = AccountsRepository.instance;
    final allowed = FundKind.acceptedFor(type);
    final existing = all();
    final pending = <FundEntry>[];
    final principalByLoan = <String, int>{};

    for (var i = 0; i < drafts.length; i++) {
      final d = drafts[i];
      if (!allowed.contains(d.kind)) {
        return (
          index: i,
          message:
              'This kind of entry is not available for a ${BusinessType.label(type)}.',
        );
      }
      final basic = problemWith(d, clock);
      if (basic != null) return (index: i, message: basic);
      final personErr = _personProblem(d, owners);
      if (personErr != null) return (index: i, message: personErr);
      final accountErr = _accountProblem(d, accounts);
      if (accountErr != null) return (index: i, message: accountErr);

      final batchWithheld = FundKind.usesWithholding(d.kind)
          ? (d.withheld * 100).round()
          : 0;
      final entry = FundEntry(
        id: 'check_$i',
        kind: d.kind,
        date: dateOnly(d.date),
        createdAt: clock,
        amountMinor: (d.amount * 100).round() - batchWithheld,
        withheldMinor: batchWithheld,
        personId: d.personId.trim(),
        accountId: FundKind.needsAccount(d.kind) ? d.accountId.trim() : '',
        shareCount: FundKind.usesShareCount(d.kind) ? d.shareCount : 0,
        nominalMinor: FundKind.usesShareCount(d.kind) ? d.nominalMinor : 0,
      );
      pending.add(entry);

      if (d.kind == FundKind.allotDeposit) {
        final bad = firstNegativeDepositDate(
            [...existing, ...pending], entry.personId);
        if (bad != null) {
          final name = owners.byId(entry.personId)?.name ?? 'this person';
          return (
            index: i,
            message: '$name has not deposited that much for shares by '
                '${ymd(bad)}.',
          );
        }
      }

      if (d.kind == FundKind.dividendPaid) {
        final bad = firstNegativeDividendPayableDate(
            [...existing, ...pending], entry.personId);
        if (bad != null) {
          final name = owners.byId(entry.personId)?.name ?? 'this person';
          return (
            index: i,
            message: 'No dividend is declared for $name to that amount on '
                '${ymd(bad)}.',
          );
        }
      }

      if (d.kind == FundKind.expenseRepaid) {
        final bad = firstNegativeExpenseOwedDate(
            [...existing, ...pending], entry.personId);
        if (bad != null) {
          final name = owners.byId(entry.personId)?.name ?? 'this person';
          return (
            index: i,
            message: 'The business does not owe $name that much for expenses '
                'they paid on ${ymd(bad)}.',
          );
        }
      }

      if (d.kind == FundKind.advanceReturned) {
        final bad =
            firstNegativeAdvanceDate([...existing, ...pending], entry.personId);
        if (bad != null) {
          final name = owners.byId(entry.personId)?.name ?? 'this person';
          return (
            index: i,
            message: '$name does not owe the business that much on ${ymd(bad)}.',
          );
        }
      }

      if (d.kind == FundKind.loanRepayment) {
        final options = ownerLoansFor(entry.personId);
        var target = d.loanId.trim();
        if (target.isEmpty) {
          if (options.length == 1) {
            target = options.first.loan.id;
          } else if (options.length > 1) {
            return (
              index: i,
              message: 'Choose which loan this repayment is for.',
            );
          }
        } else if (!options.any((o) => o.loan.id == target)) {
          return (
            index: i,
            message: 'That loan is not one this person is still owed on.',
          );
        }
        if (target.isNotEmpty) {
          final used = (principalByLoan[target] ?? 0) + entry.amountMinor;
          principalByLoan[target] = used;
          final snap = options.firstWhere((o) => o.loan.id == target);
          if (used > snap.outstandingMinor) {
            return (
              index: i,
              message: 'That is more than is still owed on the loan.',
            );
          }
        }
        final bad =
            firstNegativeLoanDate([...existing, ...pending], entry.personId);
        if (bad != null) {
          final name = owners.byId(entry.personId)?.name ?? 'this person';
          return (
            index: i,
            message: 'The company does not owe $name that much on ${ymd(bad)}. '
                'A repayment cannot be more than the loans received up to '
                'that date.',
          );
        }
      }
    }
    return null;
  }

  /// Takes back entries that were saved a moment ago in a posting that then
  /// failed, together with the loan record each one made. Not a user action:
  /// nothing is left behind, as if they had never been saved. Returns false
  /// when something could not be taken back.
  Future<bool> discardEntries(List<String> ids) async {
    final b = box;
    if (b == null) return false;
    final loans = LoanRepository.instance;
    var ok = true;
    for (final id in ids) {
      try {
        final e = byId(id);
        if (e != null) {
          if (e.loanTxnId.isNotEmpty) await loans.discardRepayment(e.loanTxnId);
          if (e.kind == FundKind.directorLoan && e.loanId.isNotEmpty) {
            await loans.discardLoan(e.loanId);
          }
          if (e.taxEntryId.isNotEmpty) await _taxBox?.delete(e.taxEntryId);
        }
        await b.delete(id);
      } catch (_) {
        ok = false;
      }
    }
    return ok;
  }

  FundEntry _withLoanLinks(FundEntry e,
          {required String loanId, String loanTxnId = ''}) =>
      FundEntry(
        id: e.id,
        kind: e.kind,
        date: e.date,
        createdAt: e.createdAt,
        amountMinor: e.amountMinor,
        personId: e.personId,
        accountId: e.accountId,
        sourceName: e.sourceName,
        description: e.description,
        note: e.note,
        loanId: loanId,
        loanTxnId: loanTxnId,
        cashOutId: e.cashOutId,
      );

  /// Voids an entry with a reason. Returns an error message, or null.
  Future<String?> voidEntry(String id, String reason, {DateTime? now}) async {
    final b = box;
    if (b == null) return _unavailable;
    final e = byId(id);
    if (e == null) return 'That entry could not be found.';
    if (e.isVoided) return 'This entry is already voided.';
    if (FundKind.isProfitShare(e.kind)) {
      return 'Profit is shared for the whole year at once, so it is voided '
          'for the whole year too. Void the profit shared for '
          '${ymd(e.date)}.';
    }
    final clean = reason.trim();
    if (clean.isEmpty) return 'Enter the reason for voiding.';
    if (clean.length > maxReasonLength) {
      return 'The reason is too long (at most $maxReasonLength characters).';
    }
    final clock = now ?? DateTime.now();
    final voided = e.voided(clock, clean);
    if (e.kind == FundKind.directorLoan) {
      final others = [for (final x in all()) if (x.id != id) x];
      final bad = firstNegativeLoanDate([...others, voided], e.personId);
      if (bad != null) {
        return 'Repayments depend on this loan. Void the repayments dated '
            'from ${ymd(bad)} first.';
      }
    }
    if (e.kind == FundKind.paidForBusiness &&
        e.treatment == FundKind.treatmentLoan) {
      final others = [for (final x in all()) if (x.id != id) x];
      final bad = firstNegativeExpenseOwedDate([...others, voided], e.personId);
      if (bad != null) {
        return 'Repayments depend on this expense. Void the repayments dated '
            'from ${ymd(bad)} first.';
      }
    }
    if (e.kind == FundKind.depositForShares) {
      final others = [for (final x in all()) if (x.id != id) x];
      final bad = firstNegativeDepositDate([...others, voided], e.personId);
      if (bad != null) {
        return 'An allotment depends on this deposit. Void the allotments '
            'dated from ${ymd(bad)} first.';
      }
    }
    if (e.kind == FundKind.dividendDeclared) {
      final others = [for (final x in all()) if (x.id != id) x];
      final bad =
          firstNegativeDividendPayableDate([...others, voided], e.personId);
      if (bad != null) {
        return 'Payments depend on this declared dividend. Void the payments '
            'dated from ${ymd(bad)} first.';
      }
    }
    if (e.kind == FundKind.directorAdvance) {
      final others = [for (final x in all()) if (x.id != id) x];
      final bad = firstNegativeAdvanceDate([...others, voided], e.personId);
      if (bad != null) {
        return 'Returned advances depend on this advance. Void the returns '
            'dated from ${ymd(bad)} first.';
      }
    }

    // The Tax payables half: the WHT charge made for tax withheld on a
    // dividend payment, voided with it. Put back below if the entry itself
    // cannot be saved.
    String? taxBackup;
    if (e.taxEntryId.isNotEmpty) {
      final tb = _taxBox;
      if (tb == null) {
        return 'Tax payables are not available on this device.';
      }
      try {
        final raw = tb.get(e.taxEntryId);
        if (raw is String) {
          final charge = TaxEntry.decode(raw);
          if (charge.voidReason.isEmpty) {
            await tb.put(e.taxEntryId,
                charge.voided('Dividend payment voided: $clean').encode());
            taxBackup = raw;
          }
        }
      } catch (_) {
        return 'Could not void the tax withheld. Please try again.';
      }
    }

    // The Loans register half, voided first so a refusal there stops the
    // whole void; put back below if the entry itself cannot be saved.
    final loans = LoanRepository.instance;
    final note = 'Owner funds entry voided: $clean';
    Loan? voidedLoan;
    LoanTransaction? voidedTxn;
    if (e.kind == FundKind.directorLoan && e.loanId.isNotEmpty) {
      final loan = loans.loanBox?.get(e.loanId);
      if (loan != null && loan.voidedAt == null) {
        final err = await loans.voidLoan(loan, note, now: clock);
        if (err != null) return err;
        voidedLoan = loan;
      }
    }
    if (e.kind == FundKind.loanRepayment && e.loanTxnId.isNotEmpty) {
      final t = loans.transactionBox?.get(e.loanTxnId);
      if (t != null && t.voidedAt == null) {
        final err = await loans.voidRepayment(t, note, now: clock);
        if (err != null) return err;
        voidedTxn = t;
      }
    }

    try {
      await b.put(id, voided.toJsonString());
    } catch (_) {
      if (taxBackup != null) {
        try {
          await _taxBox?.put(e.taxEntryId, taxBackup);
        } catch (_) {}
      }
      if (voidedLoan != null) await loans.unvoidLoan(voidedLoan);
      if (voidedTxn != null) await loans.unvoidRepayment(voidedTxn);
      return 'Could not void the entry. Please try again.';
    }
    return null;
  }
}
