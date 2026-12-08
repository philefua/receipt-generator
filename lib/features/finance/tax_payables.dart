import 'dart:convert';


/// A tax or pension charge, or a remittance that reduces it. Amounts are kobo
/// and are entered by the user; no rates are built in.
class TaxEntry {
  static const taxes = ['VAT', 'WHT', 'PAYE', 'Pension', 'Income tax'];

  final String id, tax, note, voidReason;
  final bool remittance;
  final DateTime date;
  final int amount;

  const TaxEntry(
      {required this.id,
      required this.tax,
      required this.remittance,
      required this.date,
      required this.amount,
      this.note = '',
      this.voidReason = ''});

  /// What is still payable for [tax] on [at]. Below zero means overpaid.
  static int payable(Iterable<TaxEntry> all, String tax, DateTime at) => all
      .where((e) =>
          e.tax == tax && e.voidReason.isEmpty && !e.date.isAfter(at))
      .fold(0, (t, e) => t + (e.remittance ? -e.amount : e.amount));

  TaxEntry voided(String reason) => TaxEntry(
      id: id,
      tax: tax,
      remittance: remittance,
      date: date,
      amount: amount,
      note: note,
      voidReason: reason);

  String encode() => jsonEncode({
        'id': id,
        'tax': tax,
        'remittance': remittance,
        'date': date.toIso8601String(),
        'amount': amount,
        'note': note,
        'voidReason': voidReason,
      });

  static TaxEntry decode(String text) {
    final m = jsonDecode(text) as Map<String, dynamic>;
    return TaxEntry(
        id: m['id'] as String,
        tax: m['tax'] as String,
        remittance: m['remittance'] as bool,
        date: DateTime.parse(m['date'] as String),
        amount: m['amount'] as int,
        note: m['note'] as String,
        voidReason: m['voidReason'] as String);
  }
}
