// Tax withheld on a dividend payment, as a charge in Tax payables.
// Pure: the repository saves and voids the charge together with the entry.

import 'models/fund_entry.dart';
import 'tax_payables.dart';

/// The Tax payables charge for the tax withheld on dividend payment [e]: tax
/// WHT, dated the day of the payment, for the amount withheld. Its id is the
/// entry's [FundEntry.taxEntryId], so the two stay linked.
TaxEntry withholdingChargeFor(FundEntry e, String personName) => TaxEntry(
      id: e.taxEntryId,
      tax: 'WHT',
      remittance: false,
      date: e.date,
      amount: e.withheldMinor,
      note: 'Withheld on a dividend paid to '
          '${personName.isEmpty ? 'a shareholder' : personName}. '
          'Entered in owner funds.',
    );

/// True when [t] is a WHT charge made by a dividend payment. Profit and loss
/// never included it and the entry's own figures already account for it, so
/// the balance sheet must not take it off equity a second time.
bool isDividendWithholding(TaxEntry t) =>
    t.id.startsWith(FundEntry.taxIdPrefix);

/// Tax withheld on dividends paid on [asOf], for everyone, voided entries
/// left out.
int totalWithheldMinor(Iterable<FundEntry> entries, {DateTime? asOf}) {
  var total = 0;
  for (final e in entries) {
    if (e.kind != FundKind.dividendPaid || e.isVoided) continue;
    if (asOf != null &&
        e.date.isAfter(DateTime(asOf.year, asOf.month, asOf.day))) {
      continue;
    }
    total += e.withheldMinor;
  }
  return total;
}
