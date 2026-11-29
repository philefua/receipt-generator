import 'parsed_txn.dart';

int _kobo(double v) => (v * 100).round();
double _fromKobo(int k) => k / 100.0;

/// A transfer and the bank charges that belong to it (commission, stamp duty,
/// VAT, levy). Posted as one linked "Bank charges" entry per parent.
class FeeGroup {
  /// The reference that ties the rows together, or "adj:<index>" when the
  /// fees were tied to the transfer by timing (PalmPay).
  final String ref;

  /// The transfer the fees belong to.
  final ParsedTxn parent;
  final List<ParsedTxn> fees;

  const FeeGroup(this.ref, this.parent, this.fees);

  double get feeTotal =>
      _fromKobo(fees.fold<int>(0, (s, t) => s + _kobo(t.debit)));
}

enum ReversalStatus {
  /// Debits and reversal credits cancel out. The whole group leaves the
  /// expense list.
  netted,

  /// Only part of the money came back. The group stays as it is and is shown
  /// for review.
  partial,

  /// There is nothing to net against in this statement (the original debit is
  /// in an earlier statement), or more came back than went out. Shown
  /// unmatched, never dropped.
  unmatched,
}

/// A group of rows tied together by one reference, where part of it is a
/// reversal.
class ReversalGroup {
  final String ref;

  /// The transfer and its fees (everything the reversal could be cancelling).
  final List<ParsedTxn> debits;

  /// The reversal rows.
  final List<ParsedTxn> reversals;

  const ReversalGroup(this.ref, this.debits, this.reversals);

  double get debitTotal =>
      _fromKobo(debits.fold<int>(0, (s, t) => s + _kobo(t.debit)));
  double get reversalTotal =>
      _fromKobo(reversals.fold<int>(0, (s, t) => s + _kobo(t.credit)));

  /// Debits minus reversal credits.
  double get net => _fromKobo(_netKobo);

  int get _netKobo =>
      debits.fold<int>(0, (s, t) => s + _kobo(t.debit)) -
      reversals.fold<int>(0, (s, t) => s + _kobo(t.credit));

  ReversalStatus get status {
    if (debits.isEmpty) return ReversalStatus.unmatched;
    final n = _netKobo;
    if (n.abs() <= 1) return ReversalStatus.netted;
    if (n > 1) return ReversalStatus.partial;
    return ReversalStatus.unmatched;
  }
}
