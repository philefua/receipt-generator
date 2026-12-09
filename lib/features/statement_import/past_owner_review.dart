import '../finance/accounts_repository.dart';
import '../finance/business_profile_repository.dart';
import '../finance/expense_repository.dart';
import '../finance/funds_repository.dart';
import '../finance/models/expense.dart';
import '../finance/models/expense_category.dart';
import '../finance/models/fund_account.dart';
import '../finance/models/fund_entry.dart';
import '../finance/petty_cash_math.dart' show drawsOnPettyCash;
import 'import_ledger.dart';

/// An expense already saved that may really be money paid to an owner,
/// director, shareholder or partner.
class PastOwnerCandidate {
  final Expense expense;

  /// True when the expense looks like an owner payment: it is booked as Owner
  /// drawings, or its vendor or description names someone in the people
  /// register (or one of the owner's own names saved for statement imports).
  final bool likely;

  /// Why it is listed, in plain words.
  final String reason;

  const PastOwnerCandidate({
    required this.expense,
    required this.likely,
    required this.reason,
  });
}

/// Finds past expenses that may be owner payments, and reclassifies one when
/// the manager says so. Nothing is ever reclassified by itself.
class PastOwnerReview {
  PastOwnerReview._();

  static const String miscCategoryId = 'seed_op_misc';
  static const String drawingsCategoryId = 'seed_np_drawings';

  static final RegExp _notWord = RegExp(r'[^a-z0-9]+');

  static Set<String> _words(String text) => {
        for (final w in text.toLowerCase().split(_notWord))
          if (w.isNotEmpty) w,
      };

  /// The first of [names] whose every word appears in [text], or null.
  static String? nameIn(String text, Iterable<String> names) {
    final have = _words(text);
    if (have.isEmpty) return null;
    for (final n in names) {
      final want = _words(n);
      if (want.isNotEmpty && want.every(have.contains)) return n.trim();
    }
    return null;
  }

  /// True for an expense the review looks at: not voided, and booked as
  /// Miscellaneous or in a Not in P&L category.
  static bool isEligible(Expense e) =>
      !e.isVoided &&
      (e.categoryId == miscCategoryId ||
          e.categoryType == ExpenseCategory.groupNotInPnl);

  /// The expenses to review, newest first. [names] are the people in the
  /// register and the owner's own names. Expenses in [dismissed] are left out.
  /// With [onlyLikely] only the ones that look like owner payments are kept.
  static List<PastOwnerCandidate> candidates({
    required Iterable<Expense> expenses,
    required Iterable<String> names,
    Set<String> dismissed = const {},
    bool onlyLikely = true,
  }) {
    final nameList = [
      for (final n in names)
        if (n.trim().isNotEmpty) n,
    ];
    final out = <PastOwnerCandidate>[];
    for (final e in expenses) {
      if (!isEligible(e) || dismissed.contains(e.id)) continue;
      final where = e.categoryId == miscCategoryId
          ? 'Booked as Miscellaneous'
          : e.categoryId == drawingsCategoryId
              ? 'Booked as Owner drawings'
              : 'Booked as Not in P&L';
      final hit = nameIn('${e.vendor ?? ''} ${e.description}', nameList);
      final likely = e.categoryId == drawingsCategoryId || hit != null;
      if (onlyLikely && !likely) continue;
      out.add(PastOwnerCandidate(
        expense: e,
        likely: likely,
        reason: hit == null ? where : '$where. Mentions $hit',
      ));
    }
    out.sort((a, b) {
      final d = b.expense.date.compareTo(a.expense.date);
      return d != 0 ? d : b.expense.createdAt.compareTo(a.expense.createdAt);
    });
    return out;
  }

  /// The account the money probably came out of: Cash, the bank chosen for the
  /// payment method, or a bank with the same name. Null when that cannot be
  /// told, so the manager picks one.
  static String? guessAccountId(Expense e) {
    if (drawsOnPettyCash(e.paidFrom)) return FundAccount.cashId;
    final accounts = AccountsRepository.instance;
    final want = e.paidFrom.trim().toLowerCase();
    final viaMethod = accounts.methodBanks()[want];
    if (viaMethod != null && accounts.byId(viaMethod) != null) return viaMethod;
    for (final a in accounts.active()) {
      if (!a.isCash && a.name.trim().toLowerCase() == want) return a.id;
    }
    return null;
  }

  static String _noteFor(Expense e) {
    final what = (e.vendor ?? '').trim().isNotEmpty
        ? (e.vendor ?? '').trim()
        : e.description.trim();
    final text =
        'Reclassified from an expense${what.isEmpty ? '' : ': $what'}';
    return text.length <= FundsRepository.maxNoteLength
        ? text
        : text.substring(0, FundsRepository.maxNoteLength);
  }

  /// Turns [expense] into an owner funds entry of [kind] for [personId], paid
  /// from [accountId]. The entry is saved first; only then is the expense
  /// voided, with a reason, so the money is counted once. When the expense
  /// cannot be voided the entry is taken back out.
  ///
  /// The date and amount stay as they were. If the expense came from a bank
  /// statement, the statement row now points at the new entry, so importing
  /// the same statement again does not post it a second time.
  static Future<FundSaveResult> reclassify({
    required Expense expense,
    required String kind,
    required String personId,
    required String accountId,
    String loanId = '',
    ImportLedger? ledger,
    DateTime? now,
  }) async {
    if (expense.isVoided) {
      return const FundSaveResult.failed('This expense is already voided.');
    }
    final funds = FundsRepository.instance;
    final type = BusinessProfileRepository.instance.profile.type;
    final added = await funds.add(
      FundDraft(
        kind: kind,
        date: expense.date,
        amount: expense.amount,
        personId: personId,
        accountId: accountId,
        loanId: loanId,
        note: _noteFor(expense),
      ),
      now: now,
    );
    if (!added.ok) return added;
    final err = await ExpenseRepository.instance.voidExpense(
      expense,
      'Reclassified as ${FundKind.label(kind, type)} in owner funds',
      now: now,
    );
    if (err != null) {
      await funds.discardEntries([added.id!]);
      return FundSaveResult.failed(err);
    }
    await (ledger ?? ImportLedger()).replaceRecordId(expense.id, added.id!);
    return added;
  }
}
