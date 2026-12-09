import 'dart:convert';

import 'package:hive/hive.dart';

import 'finance_boxes.dart';
import 'models/fund_account.dart';

/// The outcome of [AccountsRepository.addBank].
class AccountSaveResult {
  final String? error;
  final String? id;

  const AccountSaveResult.failed(String message)
      : error = message,
        id = null;

  const AccountSaveResult.saved(this.id) : error = null;

  bool get ok => error == null;
}

/// Reads and writes the accounts list: the built-in Cash account and the
/// manager's named bank accounts. Uses only the `hive` package so it can be
/// tested directly.
///
/// Rules enforced here, not only in the screens:
///  - Cash is built in: it cannot be renamed, made inactive or deleted
///  - bank account names are unique (ignoring case) and cannot be "Cash"
///  - an account used by a record is made inactive, never deleted
///  - nothing here touches the "Paid from" text on expenses, loans, assets or
///    receipts; those records keep the text they were saved with
class AccountsRepository {
  AccountsRepository._();
  static final AccountsRepository instance = AccountsRepository._();

  static const int maxNameLength = 60;
  static const int maxNoteLength = 100;

  /// Phase 2b points this at "does any owner-fund entry use this account?".
  static bool Function(String accountId) referenceCheck = (_) => false;

  Box<dynamic>? get box {
    try {
      return Hive.isBoxOpen(FinanceBoxes.accountsBox)
          ? Hive.box<dynamic>(FinanceBoxes.accountsBox)
          : null;
    } catch (_) {
      return null;
    }
  }

  bool get isReady => box != null;

  static const String _unavailable =
      'The accounts list is not available on this device.';

  // ---- reading ---------------------------------------------------------------

  /// The stored bank accounts, oldest first. Damaged records are skipped.
  List<FundAccount> banks() {
    final b = box;
    if (b == null) return const [];
    final list = <FundAccount>[];
    try {
      for (final v in b.values) {
        final a = FundAccount.tryParse(v);
        if (a != null) list.add(a);
      }
    } catch (_) {
      return const [];
    }
    list.sort((a, c) {
      final d = a.createdAt.compareTo(c.createdAt);
      return d != 0 ? d : a.id.compareTo(c.id);
    });
    return list;
  }

  /// Cash first, then every bank account (inactive ones included).
  List<FundAccount> all() => [FundAccount.cash, ...banks()];

  /// Cash first, then the active bank accounts. This is what a form offers.
  List<FundAccount> active() =>
      [for (final a in all()) if (a.active) a];

  FundAccount? byId(String id) {
    if (id == FundAccount.cashId) return FundAccount.cash;
    try {
      return FundAccount.tryParse(box?.get(id));
    } catch (_) {
      return null;
    }
  }

  /// The name to show for [id]. An account that can no longer be found (for
  /// example after a restore of an older backup) shows as unknown instead of
  /// stopping a screen.
  String nameOf(String id) => byId(id)?.name ?? 'Unknown account';

  // ---- names -----------------------------------------------------------------

  static bool _isReservedName(String name) {
    final n = name.trim().toLowerCase();
    return n == 'cash' || n == FundAccount.cashName.toLowerCase();
  }

  String? _nameProblem(String name, String? exceptId) {
    if (name.isEmpty) return 'Enter a name for the account.';
    if (name.length > maxNameLength) {
      return 'The name is too long (at most $maxNameLength characters).';
    }
    if (_isReservedName(name)) {
      return 'Cash is already in the list. Enter the name of a bank account.';
    }
    for (final a in banks()) {
      if (a.id != exceptId && a.name.toLowerCase() == name.toLowerCase()) {
        return 'An account with this name already exists.';
      }
    }
    return null;
  }

  static String? _noteProblem(String note) => note.length > maxNoteLength
      ? 'The note is too long (at most $maxNoteLength characters).'
      : null;

  // ---- changes ---------------------------------------------------------------

  Future<AccountSaveResult> addBank({
    required String name,
    String note = '',
    DateTime? now,
  }) async {
    final b = box;
    if (b == null) return const AccountSaveResult.failed(_unavailable);
    final clean = name.trim();
    final cleanNote = note.trim();
    final nameErr = _nameProblem(clean, null);
    if (nameErr != null) return AccountSaveResult.failed(nameErr);
    final noteErr = _noteProblem(cleanNote);
    if (noteErr != null) return AccountSaveResult.failed(noteErr);
    final clock = now ?? DateTime.now();
    var stamp = clock.microsecondsSinceEpoch;
    while (b.containsKey('${FundAccount.idPrefix}$stamp')) {
      stamp++;
    }
    final id = '${FundAccount.idPrefix}$stamp';
    final account = FundAccount(
      id: id,
      name: clean,
      kind: AccountKind.bank,
      active: true,
      createdAt: clock,
      note: cleanNote,
    );
    try {
      await b.put(id, account.toJsonString());
    } catch (_) {
      return const AccountSaveResult.failed(
          'Could not save the account. Please try again.');
    }
    return AccountSaveResult.saved(id);
  }

  /// Changes a bank account's name and note. Records that used the account
  /// keep pointing at it, so they show the new name.
  Future<String?> updateBank(
    String id, {
    required String name,
    String note = '',
  }) async {
    final b = box;
    if (b == null) return _unavailable;
    if (id == FundAccount.cashId) return 'Cash is built in and cannot be changed.';
    final a = byId(id);
    if (a == null) return 'That account could not be found.';
    final clean = name.trim();
    final cleanNote = note.trim();
    final nameErr = _nameProblem(clean, id);
    if (nameErr != null) return nameErr;
    final noteErr = _noteProblem(cleanNote);
    if (noteErr != null) return noteErr;
    try {
      await b.put(id, a.copyWith(name: clean, note: cleanNote).toJsonString());
    } catch (_) {
      return 'Could not save the account. Please try again.';
    }
    return null;
  }

  Future<String?> setActive(String id, bool active) async {
    final b = box;
    if (b == null) return _unavailable;
    if (id == FundAccount.cashId) {
      return 'Cash is built in and cannot be made inactive.';
    }
    final a = byId(id);
    if (a == null) return 'That account could not be found.';
    if (a.active == active) return null;
    try {
      await b.put(id, a.copyWith(active: active).toJsonString());
    } catch (_) {
      return 'Could not save the change. Please try again.';
    }
    return null;
  }

  /// True when a record uses the account, so it can only be made inactive.
  bool isReferenced(String id) {
    try {
      return referenceCheck(id);
    } catch (_) {
      // When in doubt, keep the account.
      return true;
    }
  }

  /// Deletes an account that was added by mistake and is used by no record.
  Future<String?> deleteBank(String id) async {
    final b = box;
    if (b == null) return _unavailable;
    if (id == FundAccount.cashId) return 'Cash is built in and cannot be deleted.';
    if (byId(id) == null) return 'That account could not be found.';
    if (isReferenced(id)) {
      return 'This account is used by records, so it cannot be deleted. Make it inactive instead.';
    }
    try {
      await b.delete(id);
    } catch (_) {
      return 'Could not delete the account. Please try again.';
    }
    return null;
  }

  // ---- the bank behind each payment method ------------------------------------

  /// Stored in the accounts box, so it goes into every backup. It is not an
  /// account record, so [banks] skips it.
  static const String methodBanksKey = 'method_banks';

  /// Payment method, as typed, to bank account id. Empty when nothing is set
  /// or the setting cannot be read.
  Map<String, String> methodBankChoices() {
    try {
      final v = box?.get(methodBanksKey);
      if (v is! String) return const {};
      final m = jsonDecode(v);
      if (m is! Map) return const {};
      return {
        for (final e in m.entries)
          if (e.key is String && e.value is String)
            (e.key as String).trim(): e.value as String,
      };
    } catch (_) {
      return const {};
    }
  }

  /// Payment method, lower case, to bank account id.
  Map<String, String> methodBanks() => {
        for (final e in methodBankChoices().entries)
          e.key.toLowerCase(): e.value,
      };

  /// Sets the bank that money paid by [method] goes into. A null [accountId]
  /// clears it. Old records follow the setting too: none of them is changed.
  Future<String?> setMethodBank(String method, String? accountId) async {
    final b = box;
    if (b == null) return _unavailable;
    final key = method.trim();
    final lower = key.toLowerCase();
    if (key.isEmpty) return 'Enter the payment method.';
    if (lower == 'cash' || lower == FundAccount.cashName.toLowerCase()) {
      return 'Cash goes into petty cash, not a bank.';
    }
    if (accountId != null && (byId(accountId) == null ||
        accountId == FundAccount.cashId)) {
      return 'Choose a bank account.';
    }
    final next = Map<String, String>.of(methodBankChoices())
      ..removeWhere((k, _) => k.toLowerCase() == lower);
    if (accountId != null) {
      next[key] = accountId;
    }
    try {
      await b.put(methodBanksKey, jsonEncode(next));
    } catch (_) {
      return 'Could not save. Please try again.';
    }
    return null;
  }
}
