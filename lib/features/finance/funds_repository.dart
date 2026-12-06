import 'package:hive/hive.dart';

import 'accounts_repository.dart';
import 'business_profile_repository.dart';
import 'finance_boxes.dart';
import 'fund_math.dart';
import 'models/business_profile.dart';
import 'models/date_text.dart';
import 'models/fund_entry.dart';
import 'models/owner_person.dart';
import 'owners_repository.dart';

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

  const FundDraft({
    required this.kind,
    required this.date,
    required this.amount,
    this.personId = '',
    this.accountId = '',
    this.sourceName = '',
    this.description = '',
    this.note = '',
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
///  - no edit and no delete; the only change allowed is voiding, with a
///    reason. A loan or an advance cannot be voided while repayments or
///    returns depend on it.
///
/// Nothing here moves the petty cash float or writes to the Loans register.
/// That is Phase 2c.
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
    if (kind == FundKind.shares && !p.hasRole(OwnerRole.shareholder)) {
      return '${p.name} is not a shareholder.';
    }
    if ((kind == FundKind.directorAdvance || kind == FundKind.advanceReturned) &&
        !p.hasRole(OwnerRole.director)) {
      return '${p.name} is not a director.';
    }
    if (kind == FundKind.dividend) {
      if (!p.hasRole(OwnerRole.shareholder)) return '${p.name} is not a shareholder.';
      if (p.sharesAt(d.date) <= 0) {
        return '${p.name} holds no shares on that date, so no dividend can be paid.';
      }
    }
    return null;
  }

  String? _accountProblem(FundDraft d, AccountsRepository accounts) {
    final aid = d.accountId.trim();
    if (!FundKind.needsAccount(d.kind)) {
      return aid.isEmpty ? null : 'A non-cash asset moves no money, so it has no account.';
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
    if (!FundKind.allowedFor(type).contains(d.kind)) {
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

    var stamp = clock.microsecondsSinceEpoch;
    while (b.containsKey('$idPrefix$stamp')) {
      stamp++;
    }
    final id = '$idPrefix$stamp';
    final entry = FundEntry(
      id: id,
      kind: d.kind,
      date: dateOnly(d.date),
      createdAt: clock,
      amountMinor: (d.amount * 100).round(),
      personId: d.personId.trim(),
      accountId: FundKind.needsAccount(d.kind) ? d.accountId.trim() : '',
      sourceName: FundKind.needsSourceName(d.kind) ? d.sourceName.trim() : '',
      description:
          FundKind.needsDescription(d.kind) ? d.description.trim() : '',
      note: d.note.trim(),
    );

    final existing = all();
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
    if (d.kind == FundKind.shares) {
      warning = sharesOverCapitalWarning(
        paidMinor: totalSharesPaidMinor([...existing, entry]),
        capitalMinor: owners.shareCapitalMinor(),
      );
    }

    try {
      await b.put(id, entry.toJsonString());
    } catch (_) {
      return const FundSaveResult.failed(
          'Could not save the entry. Please try again.');
    }
    return FundSaveResult.saved(id, warning: warning);
  }

  /// Voids an entry with a reason. Returns an error message, or null.
  Future<String?> voidEntry(String id, String reason, {DateTime? now}) async {
    final b = box;
    if (b == null) return _unavailable;
    final e = byId(id);
    if (e == null) return 'That entry could not be found.';
    if (e.isVoided) return 'This entry is already voided.';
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
    if (e.kind == FundKind.directorAdvance) {
      final others = [for (final x in all()) if (x.id != id) x];
      final bad = firstNegativeAdvanceDate([...others, voided], e.personId);
      if (bad != null) {
        return 'Returned advances depend on this advance. Void the returns '
            'dated from ${ymd(bad)} first.';
      }
    }
    try {
      await b.put(id, voided.toJsonString());
    } catch (_) {
      return 'Could not void the entry. Please try again.';
    }
    return null;
  }
}
