import 'models/parsed_txn.dart';
import 'owner_class.dart';
import 'rules/category_type.dart';
import 'rules/import_categorizer.dart';
import 'rules/import_rules.dart';
import 'split_parts.dart';
import 'statement_classifier.dart';
import 'statement_parser.dart';

int _kobo(double v) => (v * 100).round();
double _money(int kobo) => kobo / 100.0;

/// What a line of the review list stands for.
enum ReviewRowType {
  /// One debit on the statement.
  spending,

  /// The bank charges (commission, stamp duty, VAT, levy) that belong to one
  /// transfer, shown as one line. Rows not tied to a transfer stand alone.
  bankCharges,
}

/// One line of the review list. Immutable: it is rebuilt whenever the user
/// changes a tick, a category or a rule.
class ReviewRow {
  /// Stable for one statement: "r<index>" for a debit, "g<ref>" for the
  /// charges of a transfer, "u<index>" for a charge with no transfer.
  final String id;
  final ReviewRowType type;
  final DateTime date;
  final String title;
  final String? subtitle;

  /// The bank's own text, for the detail sheet.
  final String? bankText;

  /// Positive amount in naira (or the business's currency).
  final double amount;

  /// Row in the source sheet (1-based).
  final int sourceRow;

  /// The payee a saved rule would be stored under. Null for bank charges and
  /// rows with no payee.
  final String? payee;

  /// The category the row would be posted under, or null when none is usable.
  final String? categoryId;

  /// True when the user picked the category on this screen.
  final bool categoryChanged;

  /// Ticked rows are the ones that would be posted.
  final bool selected;

  /// Why the row started unticked, when it did.
  final String? skipLabel;

  /// Why the row needs a human look. Only set on rows that are ticked.
  final String? flagReason;

  /// The payee is one of the owner's own names.
  final bool ownerTransfer;

  /// [ParsedTxn.index] of each statement row this line stands for: one for a
  /// debit, one or more for a line of bank charges.
  final List<int> txnIndexes;

  /// An earlier import already posted this row, and that expense is still
  /// there and not voided.
  final bool alreadyPosted;

  /// How the user split this debit (expense parts, loan principal, loan
  /// interest), or null for a debit posted whole under [categoryId].
  final RowSplit? split;

  /// True when the split is wrong in a way that must stop Post (parts that do
  /// not add up, no loan chosen, principal above what is owed).
  final bool blockPost;

  /// The user marked this debit as a cash withdrawal into petty cash. It posts
  /// a petty cash top-up and no expense, so it has no category and no split.
  final bool pettyCash;

  /// The payee is one of the owner's own names and the account is the
  /// business's. Such a transfer is never posted as an expense by default: it
  /// waits to be classified (loan repayment, dividend, advance, drawings).
  final bool ownerCandidate;

  /// How the user classified this transfer to an owner. A classified row posts
  /// a Director/Shareholder Funds entry and no expense, so it has no category,
  /// no split and no petty cash mark.
  final OwnerClass? ownerClass;

  const ReviewRow({
    required this.id,
    required this.type,
    required this.date,
    required this.title,
    this.subtitle,
    this.bankText,
    required this.amount,
    required this.sourceRow,
    this.payee,
    this.categoryId,
    this.categoryChanged = false,
    required this.selected,
    this.skipLabel,
    this.flagReason,
    this.ownerTransfer = false,
    this.txnIndexes = const [],
    this.alreadyPosted = false,
    this.split,
    this.blockPost = false,
    this.pettyCash = false,
    this.ownerCandidate = false,
    this.ownerClass,
  });

  bool get flagged => flagReason != null;

  /// A transfer to an owner that is still waiting to be classified. A
  /// category the user picked for it (it was business spending after all)
  /// ends the wait.
  bool get ownerPending =>
      ownerCandidate &&
      ownerClass == null &&
      split == null &&
      !pettyCash &&
      !categoryChanged &&
      !alreadyPosted;

  /// Posts a Director/Shareholder Funds entry.
  bool get isOwnerPayment => ownerClass != null;
  bool get isSplit => split != null;

  /// A split that includes a loan repayment.
  bool get isLoanRepayment => split?.hasLoan ?? false;

  /// This row already paid a bill or tax, so it must not post again.
  ReviewRow asSettled() => ReviewRow(
        id: id,
        type: type,
        date: date,
        title: title,
        subtitle: subtitle,
        bankText: bankText,
        amount: amount,
        sourceRow: sourceRow,
        payee: payee,
        categoryId: categoryId,
        selected: false,
        skipLabel: 'Paid a bill or tax',
        ownerTransfer: ownerTransfer,
        txnIndexes: txnIndexes,
        alreadyPosted: true,
      );

  ReviewRow withFlag(String reason, {bool block = false}) => ReviewRow(
        id: id,
        type: type,
        date: date,
        title: title,
        subtitle: subtitle,
        bankText: bankText,
        amount: amount,
        sourceRow: sourceRow,
        payee: payee,
        categoryId: categoryId,
        categoryChanged: categoryChanged,
        selected: selected,
        skipLabel: skipLabel,
        flagReason: reason,
        ownerTransfer: ownerTransfer,
        txnIndexes: txnIndexes,
        alreadyPosted: alreadyPosted,
        split: split,
        blockPost: block || blockPost,
        pettyCash: pettyCash,
        ownerCandidate: ownerCandidate,
        ownerClass: ownerClass,
      );
}

/// A row that never becomes an expense (money in, reversals). Shown on
/// request so every row of the file can be found.
class LeftOutRow {
  final ParsedTxn txn;
  final String reason;

  /// The user marked this credit as cash banked from the till or float. It
  /// posts a banked cash-out (cash down, bank up) and no income: the sale was
  /// already counted when the customer paid in cash.
  final bool cashDeposit;

  /// The user marked this credit as money from an owner, and said what it was.
  /// It posts a Director/Shareholder Funds entry and no income. [OwnerClass.
  /// personId] is empty only for money not yet decided.
  final OwnerClass? ownerIn;

  /// An earlier import already posted this row, and that record is still
  /// there and not voided.
  final bool alreadyPosted;

  const LeftOutRow(
    this.txn,
    this.reason, {
    this.cashDeposit = false,
    this.ownerIn,
    this.alreadyPosted = false,
  });

  /// Only plain money in can be a cash deposit. A reversal or an ignored row
  /// cannot, and neither can a debit.
  bool get canBeDeposit =>
      txn.isCredit && txn.kind == TxnKind.inflow && !alreadyPosted;

  DateTime get date => txn.date;
  double get amount => txn.isDebit ? txn.debit : txn.credit;
  String get title =>
      (txn.counterparty != null && txn.counterparty!.isNotEmpty)
          ? txn.counterparty!
          : txn.description;
}

class ReviewBuild {
  final List<ReviewRow> rows;
  final List<LeftOutRow> leftOut;

  const ReviewBuild(this.rows, this.leftOut);
}

class ReviewSummary {
  final int totalRows;
  final int selectedRows;
  final int skippedRows;
  final int flaggedRows;
  final int leftOutRows;
  final double selectedTotal;

  /// Lines an earlier import already posted.
  final int alreadyPostedRows;

  /// Ticked lines that cannot be posted as they are: an earlier import
  /// already posted them, or they have no category at all.
  final int blockingRows;

  /// Ticked lines flagged only because the importer was unsure of the
  /// category. They carry a suggested category (Miscellaneous when nothing
  /// matched) and may be posted.
  final int softFlaggedRows;

  /// Ticked lines that include a loan repayment, and the part of them that is
  /// loan principal plus interest.
  final int repaymentRows;
  final double repaymentTotal;

  /// Ticked lines marked as a cash withdrawal into petty cash, and their
  /// total. They post a top-up, not an expense.
  final int pettyCashRows;
  final double pettyCashTotal;

  /// Credits marked as a cash deposit (not posted before), and their total.
  /// They post a banked cash-out, not income and not an expense.
  final int cashDepositRows;
  final double cashDepositTotal;

  /// Ticked transfers to an owner that were classified (not posted before),
  /// and their total. They post Director/Shareholder Funds entries, not
  /// expenses.
  final int ownerPaymentRows;
  final double ownerPaymentTotal;

  /// Credits marked as money from an owner (not posted before), and their
  /// total.
  final int ownerReceiptRows;
  final double ownerReceiptTotal;

  /// Ticked transfers to an owner still waiting to be classified. They block
  /// posting: nothing may be counted as an expense by accident.
  final int ownerPendingRows;

  const ReviewSummary({
    required this.totalRows,
    required this.selectedRows,
    required this.skippedRows,
    required this.flaggedRows,
    required this.leftOutRows,
    required this.selectedTotal,
    this.alreadyPostedRows = 0,
    this.blockingRows = 0,
    this.softFlaggedRows = 0,
    this.repaymentRows = 0,
    this.repaymentTotal = 0,
    this.pettyCashRows = 0,
    this.pettyCashTotal = 0,
    this.cashDepositRows = 0,
    this.cashDepositTotal = 0,
    this.ownerPaymentRows = 0,
    this.ownerPaymentTotal = 0,
    this.ownerPendingRows = 0,
    this.ownerReceiptRows = 0,
    this.ownerReceiptTotal = 0,
  });
}

ReviewSummary summarizeReview(ReviewBuild build) {
  var selected = 0;
  var flagged = 0;
  var posted = 0;
  var blocking = 0;
  var soft = 0;
  var kobo = 0;
  var repayRows = 0;
  var repayKobo = 0;
  var pettyRows = 0;
  var pettyKobo = 0;
  var depositRows = 0;
  var depositKobo = 0;
  var ownerRows = 0;
  var ownerKobo = 0;
  var ownerPending = 0;
  var receiptRows = 0;
  var receiptKobo = 0;
  for (final l in build.leftOut) {
    if (l.ownerIn != null && !l.alreadyPosted) {
      receiptRows++;
      receiptKobo += _kobo(l.txn.credit);
    }
    if (l.cashDeposit && !l.alreadyPosted) {
      depositRows++;
      depositKobo += _kobo(l.txn.credit);
    }
  }
  for (final r in build.rows) {
    if (r.selected) {
      selected++;
      kobo += _kobo(r.amount);
      if (r.isLoanRepayment) {
        repayRows++;
        repayKobo += r.split!.loanKobo;
      }
      if (r.pettyCash && !r.alreadyPosted) {
        pettyRows++;
        pettyKobo += _kobo(r.amount);
      }
      if (r.isOwnerPayment && !r.alreadyPosted) {
        ownerRows++;
        ownerKobo += _kobo(r.amount);
      }
      if (r.ownerPending) ownerPending++;
      final noCategory = !r.isSplit &&
          !r.pettyCash &&
          !r.isOwnerPayment &&
          (r.categoryId == null || r.categoryId!.isEmpty);
      if (r.alreadyPosted || noCategory || r.blockPost) {
        blocking++;
      } else if (r.flagged) {
        soft++;
      }
    }
    if (r.flagged) flagged++;
    if (r.alreadyPosted) posted++;
  }
  return ReviewSummary(
    totalRows: build.rows.length,
    selectedRows: selected,
    skippedRows: build.rows.length - selected,
    flaggedRows: flagged,
    leftOutRows: build.leftOut.length,
    selectedTotal: _money(kobo),
    alreadyPostedRows: posted,
    blockingRows: blocking,
    softFlaggedRows: soft,
    repaymentRows: repayRows,
    repaymentTotal: _money(repayKobo),
    pettyCashRows: pettyRows,
    pettyCashTotal: _money(pettyKobo),
    cashDepositRows: depositRows,
    cashDepositTotal: _money(depositKobo),
    ownerPaymentRows: ownerRows,
    ownerPaymentTotal: _money(ownerKobo),
    ownerPendingRows: ownerPending,
    ownerReceiptRows: receiptRows,
    ownerReceiptTotal: _money(receiptKobo),
  );
}

/// Rows that share a suggested category.
class ReviewGroup {
  final String? categoryId;
  final String name;
  final List<ReviewRow> rows;

  const ReviewGroup(this.categoryId, this.name, this.rows);

  bool get isSplitGroup => categoryId == splitGroupKey;

  bool get isPettyCashGroup => categoryId == pettyCashGroupKey;

  bool get isOwnerGroup => categoryId == ownerGroupKey;

  int get selectedCount => rows.where((r) => r.selected).length;

  double get selectedTotal {
    var kobo = 0;
    for (final r in rows) {
      if (r.selected) kobo += _kobo(r.amount);
    }
    return _money(kobo);
  }
}

/// The group key of rows the user split (they have no single category).
const String splitGroupKey = '\u0000split';

/// The group key of rows marked as a cash withdrawal into petty cash.
const String pettyCashGroupKey = '\u0000petty';

/// The group key of transfers to an owner, classified or waiting to be.
const String ownerGroupKey = '\u0000owner';

/// Groups rows by category, sorted by category name. Split rows form one
/// group of their own, first, then cash withdrawals into petty cash. Rows with
/// no category come last.
List<ReviewGroup> groupRows(
  List<ReviewRow> rows,
  String Function(String? categoryId) nameOf,
) {
  final map = <String?, List<ReviewRow>>{};
  for (final r in rows) {
    final key = r.isSplit
        ? splitGroupKey
        : r.pettyCash
            ? pettyCashGroupKey
            : (r.isOwnerPayment || r.ownerPending)
                ? ownerGroupKey
                : r.categoryId;
    map.putIfAbsent(key, () => []).add(r);
  }
  final groups = [
    for (final e in map.entries)
      ReviewGroup(
        e.key,
        e.key == splitGroupKey
            ? 'Split rows and loan repayments'
            : e.key == pettyCashGroupKey
                ? 'Cash withdrawals (petty cash)'
                : e.key == ownerGroupKey
                    ? 'Transfers to an owner'
                    : nameOf(e.key),
        e.value,
      ),
  ];
  groups.sort((a, b) {
    if (a.categoryId == splitGroupKey) {
      return b.categoryId == splitGroupKey ? 0 : -1;
    }
    if (b.categoryId == splitGroupKey) return 1;
    if (a.categoryId == pettyCashGroupKey) {
      return b.categoryId == pettyCashGroupKey ? 0 : -1;
    }
    if (b.categoryId == pettyCashGroupKey) return 1;
    if (a.categoryId == ownerGroupKey) {
      return b.categoryId == ownerGroupKey ? 0 : -1;
    }
    if (b.categoryId == ownerGroupKey) return 1;
    if (a.categoryId == null) return b.categoryId == null ? 0 : 1;
    if (b.categoryId == null) return -1;
    return a.name.toLowerCase().compareTo(b.name.toLowerCase());
  });
  return groups;
}

String skipReasonLabel(SkipReason reason) => switch (reason) {
      SkipReason.inflow => 'Money in',
      SkipReason.reversal => 'Reversed',
      SkipReason.ignored => 'Ignored',
      SkipReason.personalAccount => 'Personal account',
      SkipReason.skipPattern => 'Savings or another skipped word',
      SkipReason.ownerTransferNotCounted =>
        'Transfer to your own account (not counted)',
    };

String? _decisionFlag(CategoryDecision d, String? categoryId) {
  if (!d.flagged) return null;
  final type = d.type;
  if (d.unmappedType && type != null) {
    return '${type.label} is not set to one of your categories yet.';
  }
  if (d.source == CategorySource.ownerFallback) {
    return categoryId == null
        ? 'Transfer to your own account. Choose what it was for.'
        : 'Transfer to your own account with no note.';
  }
  return categoryId == null
      ? 'No category matched. Choose one.'
      : 'No category matched.';
}

String _leftOutReason(ParsedTxn t) {
  switch (t.kind) {
    case TxnKind.inflow:
      return 'Money in';
    case TxnKind.reversal:
      return t.isCredit ? 'Money returned by a reversal' : 'Reversed transfer';
    case TxnKind.ignored:
      return 'Ignored';
    default:
      return 'Left out';
  }
}

const String _ownerTransferFlag =
    'Transfer to an owner. Choose what it was (loan repayment, dividend, '
    'advance or drawings), or pick a category if it was business spending. '
    'It is not posted as an expense until you do.';

const String _chargesUnmapped =
    'Bank charges are not set to one of your categories yet.';

const String _alreadyPostedFlag =
    'Already posted by an earlier import. Untick it, or void the earlier '
    'expense first.';

/// The note saved with an expense made from a statement line.
///
/// For one part of a split, [partLabel] says which part it is, for example
/// "part 1 of 2, Spare parts".
String expenseDescriptionFor(ReviewRow r, {String? partLabel}) {
  String? clean(String? s) {
    final t = s?.trim();
    return (t == null || t.isEmpty) ? null : t;
  }

  final sub = clean(r.subtitle);
  final bank = clean(clean(r.bankText)?.split('\n').first);
  final String detail;
  if (r.type == ReviewRowType.bankCharges) {
    detail = sub == null ? r.title : '${r.title}: $sub';
  } else {
    detail = sub ?? bank ?? r.title;
  }
  final suffix = partLabel == null ? '' : ' ($partLabel)';
  var base = 'Bank import: $detail';
  final room = 200 - suffix.length;
  if (base.length > room) base = base.substring(0, room < 0 ? 0 : room);
  final text = '$base$suffix';
  return text.length <= 200 ? text : text.substring(0, 200);
}

/// Turns a classified statement into the lines of the review list.
///
/// Nothing is written anywhere. The user's choices on the review screen are
/// passed in as [categoryOverrides] and [selectionOverrides] (by row id), so
/// the list can be rebuilt after the rules change without losing them.
///
/// Lines:
///  - every debit that can be spending (expense, owner transfer, savings)
///  - one "Bank charges" line per transfer that has charges, or one per
///    charge that could not be tied to a transfer
/// Everything else (money in, reversals) goes to [ReviewBuild.leftOut].
///
/// A line is flagged when it is ticked and still needs a person to look at
/// it: no category matched, the category type is not mapped yet, or the row
/// had a problem while it was read.
ReviewBuild buildReview({
  required ParseResult parsed,
  required ClassificationResult classification,
  required ImportRules rules,
  required AccountRole role,
  Set<String>? usableCategoryIds,
  Map<String, String> categoryOverrides = const {},
  Map<String, bool> selectionOverrides = const {},
  Set<int> alreadyPosted = const {},
  Map<String, RowSplit> splitOverrides = const {},
  List<LoanChoice> loans = const [],
  Set<String> pettyCashRows = const {},
  Set<int> cashDepositIndexes = const {},
  Map<String, OwnerClass> ownerClasses = const {},
  Map<int, OwnerClass> ownerReceipts = const {},
}) {
  bool usable(String? id) =>
      id != null && id.isNotEmpty && (usableCategoryIds?.contains(id) ?? true);

  final categorizer =
      ImportCategorizer(rules, usableCategoryIds: usableCategoryIds);

  final issueByRow = <int, String>{};
  for (final i in [...parsed.issues, ...classification.issues]) {
    final r = i.sheetRow;
    if (r != null) issueByRow.putIfAbsent(r, () => i.message);
  }

  final rows = <ReviewRow>[];
  final leftOut = <LeftOutRow>[];
  final byTxn = Map<ParsedTxn, ReviewRow>.identity();
  final coveredFees = Set<ParsedTxn>.identity();

  for (final t in classification.transactions) {
    final k = t.kind;
    if (k == TxnKind.expense ||
        k == TxnKind.ownerTransfer ||
        k == TxnKind.savings) {
      if (!t.isDebit) continue;
      final decision = categorizer.decide(t, role: role);
      final id = 'r${t.index}';
      final picked = categoryOverrides[id];
      final changed = usable(picked);
      final posted = alreadyPosted.contains(t.index);

      // A transfer to one of the owner's own names, from the business's
      // account, is not an expense unless the user says so by picking a
      // category for it. Whatever category a payee rule or the note would
      // suggest is not used: it waits to be classified instead.
      final candidate =
          decision.ownerTransfer && role == AccountRole.business;
      final ownerClass = (candidate && !posted) ? ownerClasses[id] : null;
      final categoryId =
          changed ? picked : (candidate ? null : decision.categoryId);
      final selected = selectionOverrides[id] ?? (!decision.skipped && !posted);

      // A cash withdrawal into petty cash is never split, and an already
      // posted row can no longer be marked. A classified owner transfer is
      // neither: it posts one Director/Shareholder Funds entry.
      final petty = pettyCashRows.contains(id) && !posted && ownerClass == null;
      final split =
          (petty || ownerClass != null) ? null : splitOverrides[id]?.normalized();
      String? flag;
      if (selected) {
        if (posted) flag = _alreadyPostedFlag;
        if (split == null && !petty && ownerClass == null) {
          if (candidate) {
            flag ??= changed ? null : _ownerTransferFlag;
          } else {
            flag ??= changed ? null : _decisionFlag(decision, categoryId);
          }
        }
        flag ??= issueByRow[t.sourceRow];
      }

      final payee = t.counterparty;
      final skip = decision.skipReason;
      var blockPost = false;
      if (split != null && selected) {
        final problem = posted
            ? null
            : splitProblem(
                split: split,
                debitKobo: _kobo(t.debit),
                date: t.date,
                loans: loans,
                categoryUsable: usable,
              );
        if (problem != null) {
          flag = problem;
          blockPost = true;
        }
      }
      final row = ReviewRow(
        id: id,
        type: ReviewRowType.spending,
        date: t.date,
        title: (payee != null && payee.isNotEmpty) ? payee : t.description,
        subtitle: t.narration,
        bankText: t.description,
        amount: t.debit,
        sourceRow: t.sourceRow,
        payee: (payee != null && payee.isNotEmpty) ? payee : null,
        categoryId:
            (split != null || petty || ownerClass != null) ? null : categoryId,
        categoryChanged:
            (split != null || petty || ownerClass != null) ? false : changed,
        selected: selected,
        skipLabel: posted
            ? 'Already posted'
            : (skip == null ? null : skipReasonLabel(skip)),
        flagReason: flag,
        ownerTransfer: decision.ownerTransfer,
        txnIndexes: [t.index],
        alreadyPosted: posted,
        split: split,
        blockPost: blockPost,
        pettyCash: petty,
        ownerCandidate: candidate,
        ownerClass: ownerClass,
      );
      rows.add(row);
      byTxn[t] = row;
    } else if (k == TxnKind.fee) {
      // Shown with its transfer, or on its own, below.
    } else {
      final posted = alreadyPosted.contains(t.index);
      leftOut.add(LeftOutRow(
        t,
        posted ? 'Already posted' : _leftOutReason(t),
        cashDeposit: !posted &&
            cashDepositIndexes.contains(t.index) &&
            t.isCredit &&
            t.kind == TxnKind.inflow,
        ownerIn: !posted && t.isCredit && t.kind == TxnKind.inflow
            ? ownerReceipts[t.index]
            : null,
        alreadyPosted: posted,
      ));
    }
  }

  final chargesMapped = rules.typeMap[CategoryType.bankCharges];
  final chargesOk = usable(chargesMapped);
  final chargesDefault = chargesOk
      ? chargesMapped
      : (usable(rules.fallbackCategoryId) ? rules.fallbackCategoryId : null);

  ReviewRow chargeRow({
    required String id,
    required DateTime date,
    required String title,
    String? subtitle,
    String? bankText,
    required double amount,
    required int sourceRow,
    required bool defaultSelected,
    required List<int> txnIndexes,
    bool posted = false,
    String? skipLabel,
    String? issue,
  }) {
    final picked = categoryOverrides[id];
    final changed = usable(picked);
    final selected = selectionOverrides[id] ?? defaultSelected;
    String? flag;
    if (selected) {
      if (posted) flag = _alreadyPostedFlag;
      flag ??= (changed || chargesOk) ? null : _chargesUnmapped;
      flag ??= issue;
    }
    return ReviewRow(
      id: id,
      type: ReviewRowType.bankCharges,
      date: date,
      title: title,
      subtitle: subtitle,
      bankText: bankText,
      amount: amount,
      sourceRow: sourceRow,
      categoryId: changed ? picked : chargesDefault,
      categoryChanged: changed,
      selected: selected,
      skipLabel: defaultSelected ? null : skipLabel,
      flagReason: flag,
      txnIndexes: txnIndexes,
      alreadyPosted: posted,
    );
  }

  for (final g in classification.feeGroups) {
    final fees = [
      for (final f in g.fees)
        if (f.kind == TxnKind.fee) f,
    ];
    if (fees.isEmpty) continue;
    coveredFees.addAll(fees);
    final feeIndexes = [for (final f in fees) f.index];
    final feesPosted = feeIndexes.any(alreadyPosted.contains);
    final parentRow = byTxn[g.parent];
    var kobo = 0;
    for (final f in fees) {
      kobo += _kobo(f.debit);
    }
    rows.add(chargeRow(
      id: 'g${g.ref}',
      date: g.parent.date,
      title: 'Bank charges',
      subtitle: 'On ${parentRow?.title ?? g.parent.description}',
      bankText: fees.map((f) => f.description).join('\n'),
      amount: _money(kobo),
      sourceRow: fees.first.sourceRow,
      defaultSelected:
          !feesPosted && (parentRow?.selected ?? role == AccountRole.business),
      skipLabel:
          feesPosted ? 'Already posted' : 'Follows the transfer it belongs to',
      txnIndexes: feeIndexes,
      posted: feesPosted,
    ));
  }

  for (final t in classification.transactions) {
    if (t.kind != TxnKind.fee || coveredFees.contains(t)) continue;
    rows.add(chargeRow(
      id: 'u${t.index}',
      date: t.date,
      title: t.description,
      subtitle: 'Bank charge not tied to a transfer',
      amount: t.debit,
      sourceRow: t.sourceRow,
      defaultSelected:
          !alreadyPosted.contains(t.index) && role == AccountRole.business,
      skipLabel: alreadyPosted.contains(t.index)
          ? 'Already posted'
          : 'Personal account',
      txnIndexes: [t.index],
      posted: alreadyPosted.contains(t.index),
      issue: issueByRow[t.sourceRow] ??
          'This bank charge could not be tied to a transfer.',
    ));
  }

  int byDate(DateTime a, int ar, DateTime b, int br) {
    final c = a.compareTo(b);
    return c != 0 ? c : ar.compareTo(br);
  }

  rows.sort((a, b) => byDate(a.date, a.sourceRow, b.date, b.sourceRow));

  // Principal across rows: several repayments in one import may hit the same
  // loan, so each is checked against what is left after the rows before it.
  final claims = <PrincipalClaim>[];
  for (var i = 0; i < rows.length; i++) {
    final r = rows[i];
    final s = r.split;
    if (s == null || !r.selected || r.blockPost || r.alreadyPosted) continue;
    final loanId = s.loanId;
    if (loanId == null || s.principalKobo <= 0) continue;
    claims.add(PrincipalClaim(
      rowId: r.id,
      date: r.date,
      order: i,
      loanId: loanId,
      principalKobo: s.principalKobo,
    ));
  }
  if (claims.isNotEmpty) {
    final over = principalOverruns(claims, loans);
    if (over.isNotEmpty) {
      for (var i = 0; i < rows.length; i++) {
        final msg = over[rows[i].id];
        if (msg != null) rows[i] = rows[i].withFlag(msg, block: true);
      }
    }
  }

  leftOut.sort((a, b) =>
      byDate(a.date, a.txn.sourceRow, b.date, b.txn.sourceRow));

  return ReviewBuild(rows, leftOut);
}
