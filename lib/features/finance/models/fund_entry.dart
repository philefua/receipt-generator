import 'dart:convert';

import 'business_profile.dart';

/// The kinds of Director/Shareholder Funds entry. Kept as text so no Hive
/// adapter is needed.
class FundKind {
  FundKind._();

  // Money the company receives.
  static const String directorLoan = 'director_loan';
  static const String shares = 'shares';
  static const String ownerGrant = 'owner_grant';
  static const String outsideGrant = 'outside_grant';
  static const String undecided = 'undecided';
  static const String capital = 'capital_introduced';
  static const String advanceReturned = 'advance_returned';

  // Money the company pays out.
  static const String loanRepayment = 'loan_repayment';
  static const String dividend = 'dividend';
  static const String directorAdvance = 'director_advance';
  static const String drawings = 'drawings';

  // No money moves: something other than cash put into the company.
  static const String nonCashAsset = 'non_cash_asset';

  /// A person paid a business expense out of their own pocket. No business
  /// money moves: the cost goes into profit, and the business owes the person
  /// the money or takes it as capital.
  static const String paidForBusiness = 'paid_for_business';

  /// The business pays a person back for expenses they paid for it.
  static const String expenseRepaid = 'expense_repaid';

  // Share money and dividends in two steps (Phase 6b). Each step is its own
  // entry, so the books show money received before shares exist, and a
  // dividend that is declared before it is paid.

  /// Money received that is to become shares later. Money in. Held as a
  /// deposit, not as share capital, until it is allotted.
  static const String depositForShares = 'deposit_for_shares';

  /// Turns a person's deposit into shares. No money moves. Needs the number of
  /// shares and the nominal value: shares x nominal value is share capital and
  /// the rest of the amount is share premium.
  static const String allotDeposit = 'allot_deposit';

  /// A dividend the company has decided to pay. No money moves: it is owed
  /// until it is paid.
  static const String dividendDeclared = 'dividend_declared';

  /// Money paid against a declared dividend. Money out.
  static const String dividendPaid = 'dividend_paid';

  // Partnership profit sharing (Phase 6b). Made by "Share the profit for a
  // year", never typed in. No money moves: the year's profit is credited to
  // each partner's current account, or a loss is debited to it.

  /// A partner's share of a year's profit.
  static const String profitShare = 'profit_share';

  /// A partner's share of a year's loss.
  static const String lossShare = 'loss_share';

  static const List<String> profitShareKinds = [profitShare, lossShare];

  /// True for the two kinds made by sharing a year's profit or loss.
  static bool isProfitShare(String k) => k == profitShare || k == lossShare;

  /// The four kinds above.
  static const List<String> shareDividendKinds = [
    depositForShares,
    allotDeposit,
    dividendDeclared,
    dividendPaid,
  ];

  /// What the business owes for an expense a person paid.
  static const String treatmentLoan = 'loan';
  static const String treatmentCapital = 'capital';
  static const List<String> treatments = [treatmentLoan, treatmentCapital];

  static const List<String> all = [
    directorLoan,
    shares,
    capital,
    ownerGrant,
    outsideGrant,
    undecided,
    advanceReturned,
    loanRepayment,
    dividend,
    directorAdvance,
    drawings,
    nonCashAsset,
    paidForBusiness,
    expenseRepaid,
    ...shareDividendKinds,
    ...profitShareKinds,
  ];

  /// The kinds each business type can record, in the order the form shows
  /// them. A limited company has shares, dividends and director advances; a
  /// sole proprietor or partnership has capital and drawings instead.
  static List<String> allowedFor(String type) {
    if (type == BusinessType.limited) {
      return const [
        directorLoan,
        shares,
        ownerGrant,
        outsideGrant,
        undecided,
        advanceReturned,
        loanRepayment,
        paidForBusiness,
        expenseRepaid,
        dividend,
        directorAdvance,
        nonCashAsset,
      ];
    }
    if (type == BusinessType.sole || type == BusinessType.partnership) {
      return const [
        capital,
        directorLoan,
        outsideGrant,
        undecided,
        loanRepayment,
        paidForBusiness,
        expenseRepaid,
        drawings,
        nonCashAsset,
      ];
    }
    return const [];
  }

  /// The kinds the entry rules accept for a business [type]: everything in
  /// [allowedFor], and for a limited company also the four share deposit and
  /// dividend kinds. [allowedFor] stays as the list the existing screens and
  /// the statement importer offer; a screen moves to this list when it is
  /// ready to take the new kinds.
  static List<String> acceptedFor(String type) {
    if (type != BusinessType.limited) return allowedFor(type);
    return const [
      directorLoan,
      shares,
      depositForShares,
      allotDeposit,
      ownerGrant,
      outsideGrant,
      undecided,
      advanceReturned,
      loanRepayment,
      paidForBusiness,
      expenseRepaid,
      dividend,
      dividendDeclared,
      dividendPaid,
      directorAdvance,
      nonCashAsset,
    ];
  }

  static bool isValid(String k) => all.contains(k);

  /// True when tax can be withheld from the payment: a dividend paid. Then
  /// the amount is the cash paid and the tax withheld is extra: the dividend
  /// settled is both together.
  static bool usesWithholding(String k) => k == dividendPaid;

  /// True when the entry is also kept in the Loans register: an owner loan
  /// creates a loan there and a repayment creates a repayment on it.
  static bool usesLoansRegister(String k) =>
      k == directorLoan || k == loanRepayment;

  /// The kinds cash the owner took out of petty cash can be classified as.
  /// A loan repayment is not one of them: it goes through the Loans register
  /// and moves the float itself, so enter it on the funds screen instead.
  static const List<String> forCashTakenByOwner = [
    drawings,
    dividend,
    directorAdvance,
  ];

  /// True when the company receives money for this kind.
  static bool isMoneyIn(String k) =>
      k == directorLoan ||
      k == shares ||
      k == depositForShares ||
      k == capital ||
      k == advanceReturned ||
      k == ownerGrant ||
      k == outsideGrant ||
      k == undecided;

  /// True when the company pays money out for this kind.
  static bool isMoneyOut(String k) =>
      k == loanRepayment ||
      k == dividend ||
      k == dividendPaid ||
      k == directorAdvance ||
      k == drawings ||
      k == expenseRepaid;

  /// True when an account (Cash or a bank) is needed. A non-cash asset, an
  /// allotment and a declared dividend move no money, so they have no account.
  static bool needsAccount(String k) =>
      k != nonCashAsset &&
      k != paidForBusiness &&
      k != allotDeposit &&
      k != dividendDeclared &&
      !isProfitShare(k);

  /// True when the entry can carry a number of shares and their nominal
  /// value: money for shares (optional) and an allotment (required).
  static bool usesShareCount(String k) => k == shares || k == allotDeposit;

  /// True when an expense category and a treatment (loan or capital) are
  /// needed.
  static bool needsExpense(String k) => k == paidForBusiness;

  /// What a treatment means, in the words of the business [type].
  static String treatmentLabel(String t, [String type = BusinessType.limited]) {
    if (t == treatmentLoan) return 'A loan: the business pays it back';
    return type == BusinessType.limited
        ? 'A grant: not paid back'
        : 'Capital put in: not paid back';
  }

  /// True when a person must be chosen.
  static bool needsPerson(String k) =>
      k != outsideGrant && k != undecided;

  /// True when the entry names who gave the money, as text, instead of a
  /// person from the register.
  static bool needsSourceName(String k) => k == outsideGrant;

  /// True when a short description is needed (what was put in).
  static bool needsDescription(String k) => k == nonCashAsset;

  /// The name shown for [k]. The loan and asset names follow the business
  /// [type] (owner, partner, or director and shareholder).
  static String label(String k, [String type = BusinessType.limited]) {
    switch (k) {
      case directorLoan:
        if (type == BusinessType.sole) return 'Loan from the owner';
        if (type == BusinessType.partnership) return 'Loan from a partner';
        return 'Loan from a director or shareholder';
      case shares:
        return 'Money paid for shares';
      case depositForShares:
        return 'Deposit for shares';
      case allotDeposit:
        return 'Allot shares for a deposit';
      case dividendDeclared:
        return 'Dividend declared';
      case dividendPaid:
        return 'Dividend paid';
      case profitShare:
        return 'Share of profit';
      case lossShare:
        return 'Share of loss';
      case capital:
        return type == BusinessType.partnership
            ? 'Capital put in by a partner'
            : 'Capital put in by the owner';
      case ownerGrant:
        return 'Grant from an owner (not repaid)';
      case outsideGrant:
        return 'Grant from outside the business';
      case undecided:
        return 'Money in, not yet decided';
      case advanceReturned:
        return 'Advance returned by a director';
      case loanRepayment:
        return 'Loan repayment';
      case dividend:
        return 'Dividend';
      case directorAdvance:
        return 'Advance to a director';
      case drawings:
        return type == BusinessType.partnership
            ? 'Drawings by a partner'
            : 'Drawings by the owner';
      case nonCashAsset:
        return 'Non-cash asset put in';
      case paidForBusiness:
        return 'Expense paid by a person';
      case expenseRepaid:
        return 'Repay a person for an expense they paid';
      default:
        return k;
    }
  }

  /// One line that tells the manager what the kind does.
  static String help(String k) {
    switch (k) {
      case directorLoan:
        return 'The business owes this money back. It adds to what is owed to the person.';
      case shares:
        return 'Money received for shares. Not income and not repaid.';
      case depositForShares:
        return 'Money received that will become shares later. Not income. It stays a deposit until you allot the shares.';
      case allotDeposit:
        return 'Turns a person\'s deposit into shares. No money moves. Shares x nominal value go to share capital and the rest to share premium.';
      case dividendDeclared:
        return 'A dividend the company has decided to pay a shareholder. No money moves yet: it is owed until you record the payment.';
      case dividendPaid:
        return 'Pays a shareholder a dividend already declared. It cannot be more than what is declared and not yet paid.';
      case profitShare:
        return 'A partner\'s share of the profit for a year, credited to their current account. No money moves.';
      case lossShare:
        return 'A partner\'s share of the loss for a year, taken off their current account. No money moves.';
      case ownerGrant:
        return 'Money an owner gave and does not want back. Not a loan.';
      case outsideGrant:
        return 'Money from a donor, agency or other outsider. Enter who gave it.';
      case undecided:
        return 'Money came in and you are not sure what it is. Void it and enter it again once you know.';
      case loanRepayment:
        return 'Pays back a loan from a director, shareholder, owner or partner. It cannot be more than what is owed.';
      case dividend:
        return 'Profit paid to a shareholder who holds shares on that date.';
      case directorAdvance:
        return 'Money the company pays a director to be repaid or accounted for later.';
      case capital:
        return 'Money put into the business as capital. Not income and not a loan.';
      case advanceReturned:
        return 'A director pays back an advance. It cannot be more than what is still outstanding.';
      case drawings:
        return 'Money taken out for personal use. Not an expense and not part of profit.';
      case nonCashAsset:
        return 'A machine, vehicle or stock put in by a person. No money moves, so no account.';
      case paidForBusiness:
        return 'A person paid a business cost from their own pocket. It counts as an expense, no business money moves, and you choose whether the business owes it back.';
      case expenseRepaid:
        return 'Pays back a person for expenses they paid. It cannot be more than the business owes them for such expenses.';
      default:
        return '';
    }
  }
}

/// One Director/Shareholder Funds entry. One JSON text record per entry in the
/// owner funds box.
///
/// Amount, date, kind, person and account are final. A mistake is corrected by
/// voiding (reason required) and adding a new entry. Nothing is edited and
/// nothing is deleted.
class FundEntry {
  final String id;
  final String kind;

  /// The day it happened (date only).
  final DateTime date;

  /// When the record was saved.
  final DateTime createdAt;

  /// Whole minor units (amount x 100). For a non-cash asset: its value.
  final int amountMinor;

  /// The person from the register. Empty for an outside grant and for money
  /// not yet decided when no person was chosen.
  final String personId;

  /// [FundAccount.cashId] or a bank account id. Empty for a non-cash asset.
  final String accountId;

  /// Who gave an outside grant, as text.
  final String sourceName;

  /// What a non-cash asset is.
  final String description;
  final String note;

  /// The loan in the Loans register: the loan this entry created (a loan from
  /// a person) or the loan it pays back (a loan repayment). Empty for every
  /// other kind, and for loan entries saved before the register was linked.
  final String loanId;

  /// The repayment in the Loans register that a loan repayment created. Empty
  /// for every other kind, and for repayments saved before the link.
  final String loanTxnId;

  /// The petty cash "Taken by owner" cash-out this entry classifies. The
  /// cash-out already moved the float, so an entry with this set never moves
  /// it again. Empty for every other entry.
  final String cashOutId;

  /// For an expense paid by a person: the expense category, and whether the
  /// business owes it back ([FundKind.treatmentLoan]) or takes it as capital.
  /// Empty for every other kind.
  final String categoryId;
  final String treatment;

  /// For an allotment, and for money for shares that names its shares: the
  /// number of shares and the nominal value of one share in minor units. Zero
  /// for every other entry, and for money for shares saved without them.
  final int shareCount;
  final int nominalMinor;

  /// For a dividend paid: the tax withheld, in minor units, and the id of the
  /// WHT charge in Tax payables made for it. [amountMinor] is the cash paid;
  /// the dividend settled is [grossMinor]. Zero and empty for every other
  /// entry, and for dividends paid before withholding was recorded.
  final int withheldMinor;
  final String taxEntryId;

  /// The id prefix of the Tax payables charge a dividend payment makes.
  static const String taxIdPrefix = 'fundwht_';

  final DateTime? voidedAt;
  final String? voidReason;

  const FundEntry({
    required this.id,
    required this.kind,
    required this.date,
    required this.createdAt,
    required this.amountMinor,
    this.personId = '',
    this.accountId = '',
    this.sourceName = '',
    this.description = '',
    this.note = '',
    this.loanId = '',
    this.loanTxnId = '',
    this.cashOutId = '',
    this.categoryId = '',
    this.treatment = '',
    this.shareCount = 0,
    this.nominalMinor = 0,
    this.withheldMinor = 0,
    this.taxEntryId = '',
    this.voidedAt,
    this.voidReason,
  });

  /// What the entry settles: the amount plus any tax withheld. Equal to
  /// [amountMinor] for every entry without withholding.
  int get grossMinor => amountMinor + withheldMinor;

  /// True when the Loans register holds this entry's loan or repayment.
  bool get isLinkedToLoans => loanId.isNotEmpty || loanTxnId.isNotEmpty;

  bool get isVoided => voidedAt != null;
  double get amount => amountMinor / 100.0;

  FundEntry voided(DateTime at, String reason) => FundEntry(
        id: id,
        kind: kind,
        date: date,
        createdAt: createdAt,
        amountMinor: amountMinor,
        personId: personId,
        accountId: accountId,
        sourceName: sourceName,
        description: description,
        note: note,
        loanId: loanId,
        loanTxnId: loanTxnId,
        cashOutId: cashOutId,
        categoryId: categoryId,
        treatment: treatment,
        shareCount: shareCount,
        nominalMinor: nominalMinor,
        withheldMinor: withheldMinor,
        taxEntryId: taxEntryId,
        voidedAt: at,
        voidReason: reason,
      );

  static String _dateText(DateTime d) =>
      '${d.year.toString().padLeft(4, '0')}-'
      '${d.month.toString().padLeft(2, '0')}-'
      '${d.day.toString().padLeft(2, '0')}';

  String toJsonString() => jsonEncode({
        'id': id,
        'kind': kind,
        'date': _dateText(date),
        'createdAt': createdAt.toIso8601String(),
        'amountMinor': amountMinor,
        if (personId.isNotEmpty) 'personId': personId,
        if (accountId.isNotEmpty) 'accountId': accountId,
        if (sourceName.isNotEmpty) 'sourceName': sourceName,
        if (description.isNotEmpty) 'description': description,
        if (note.isNotEmpty) 'note': note,
        if (loanId.isNotEmpty) 'loanId': loanId,
        if (loanTxnId.isNotEmpty) 'loanTxnId': loanTxnId,
        if (cashOutId.isNotEmpty) 'cashOutId': cashOutId,
        if (categoryId.isNotEmpty) 'categoryId': categoryId,
        if (treatment.isNotEmpty) 'treatment': treatment,
        if (shareCount > 0) 'shareCount': shareCount,
        if (nominalMinor > 0) 'nominalMinor': nominalMinor,
        if (withheldMinor > 0) 'withheldMinor': withheldMinor,
        if (taxEntryId.isNotEmpty) 'taxEntryId': taxEntryId,
        if (voidedAt != null) 'voidedAt': voidedAt!.toIso8601String(),
        if (voidReason != null) 'voidReason': voidReason,
      });

  /// Reads a stored entry. Returns null for anything that is not one, so a
  /// damaged record is skipped instead of stopping a screen.
  static FundEntry? tryParse(Object? stored) {
    if (stored is! String) return null;
    try {
      final j = jsonDecode(stored);
      if (j is! Map) return null;
      final id = j['id'];
      final kind = j['kind'];
      final date = DateTime.tryParse('${j['date']}');
      final created = DateTime.tryParse('${j['createdAt']}');
      final minor = j['amountMinor'];
      if (id is! String || id.isEmpty) return null;
      if (kind is! String || !FundKind.isValid(kind)) return null;
      if (date == null || created == null) return null;
      if (minor is! int || minor <= 0) return null;
      String text(String key) => j[key] is String ? j[key] as String : '';
      int whole(String key) {
        final v = j[key];
        return v is int && v > 0 ? v : 0;
      }

      final voidedAt = j['voidedAt'];
      final reason = j['voidReason'];
      return FundEntry(
        id: id,
        kind: kind,
        date: DateTime(date.year, date.month, date.day),
        createdAt: created,
        amountMinor: minor,
        personId: text('personId'),
        accountId: text('accountId'),
        sourceName: text('sourceName'),
        description: text('description'),
        note: text('note'),
        loanId: text('loanId'),
        loanTxnId: text('loanTxnId'),
        cashOutId: text('cashOutId'),
        categoryId: text('categoryId'),
        treatment: text('treatment'),
        shareCount: whole('shareCount'),
        nominalMinor: whole('nominalMinor'),
        withheldMinor: whole('withheldMinor'),
        taxEntryId: text('taxEntryId'),
        voidedAt: voidedAt is String ? DateTime.tryParse(voidedAt) : null,
        voidReason: reason is String ? reason : null,
      );
    } catch (_) {
      return null;
    }
  }
}
