/// What a statement row turned out to be. I-1 only sets the provisional
/// values (debit: expense, credit: inflow); the classifier (I-2) refines them.
enum TxnKind {
  expense,
  fee,
  reversal,
  ownerTransfer,
  savings,
  inflow,
  ignored,
}

/// One row of a bank statement in a bank-independent shape.
class ParsedTxn {
  /// Position among the parsed rows, in file order (0-based).
  final int index;

  /// Row number in the source sheet (1-based, as Excel shows it).
  final int sourceRow;

  /// ID printed by the bank. May be missing, and some banks print IDs of
  /// slightly different lengths, so it is never the only duplicate check.
  final String? bankRef;

  /// The transaction date (never the value date). Date-only statements carry
  /// midnight.
  final DateTime date;

  /// Raw detail / remarks text, trimmed.
  final String description;

  /// Payee, filled by the normalizer (I-2).
  String? counterparty;

  /// User-typed note when the bank carries one, filled by the normalizer.
  String? narration;

  /// Positive number. 0 when the row is a credit.
  final double debit;

  /// Positive number. 0 when the row is a debit.
  final double credit;

  /// Running balance when the statement has one.
  final double? balance;

  /// Links fee and reversal rows to a parent transfer (I-2).
  String? groupRef;

  TxnKind kind;

  ParsedTxn({
    required this.index,
    required this.sourceRow,
    this.bankRef,
    required this.date,
    required this.description,
    this.counterparty,
    this.narration,
    required this.debit,
    required this.credit,
    this.balance,
    this.groupRef,
    TxnKind? kind,
  }) : kind = kind ?? (debit > 0 ? TxnKind.expense : TxnKind.inflow);

  bool get isDebit => debit > 0;
  bool get isCredit => credit > 0;

  /// Debits negative, credits positive.
  double get signedAmount => double.parse((credit - debit).toStringAsFixed(2));

  /// Description in upper case with every space and punctuation mark removed.
  /// Survives the wrapped and space-less text some exports produce.
  String get normalizedDescription =>
      description.toUpperCase().replaceAll(RegExp(r'[^A-Z0-9]'), '');

  /// The text a duplicate fingerprint is built from (hashed in I-5):
  /// account, timestamp to the second, signed amount, normalized description,
  /// and the running balance when the statement has one.
  ///
  /// The bank reference is deliberately left out: some banks print the same
  /// transaction with an ID of a different length in another export, which
  /// would hide a real duplicate. Use [bankRef] as a second signal instead.
  String fingerprintSource(String accountKey) {
    String two(int n) => n.toString().padLeft(2, '0');
    final d = date;
    final stamp = '${d.year.toString().padLeft(4, '0')}-${two(d.month)}-'
        '${two(d.day)}T${two(d.hour)}:${two(d.minute)}:${two(d.second)}';
    final bal = balance == null ? '' : balance!.toStringAsFixed(2);
    return [
      accountKey,
      stamp,
      signedAmount.toStringAsFixed(2),
      normalizedDescription,
      bal,
    ].join('|');
  }
}
