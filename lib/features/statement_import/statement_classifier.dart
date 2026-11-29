import 'bank_profile.dart';
import 'models/parsed_txn.dart';
import 'models/txn_group.dart';
import 'statement_parser.dart';

/// Settings the classifier reads. I-3 fills the user-editable ones from the
/// rules store; the defaults here are what a business gets before it edits
/// anything.
class ClassifyOptions {
  /// A debit whose bank-supplied label contains one of these is a savings
  /// move, not an expense.
  static const List<String> defaultSkipPatterns = ['savings', 'auto deposit'];

  /// Rows that start with one of these are reversals.
  static const List<String> defaultReversalPrefixes = ['REVERSAL'];

  /// Labels the bank puts on rows that are never a transfer. They are not
  /// offered as the parent of a fee when fees are tied to transfers by timing,
  /// so an airtime purchase made between a transfer and its fee does not take
  /// the fee.
  static const List<String> defaultServicePrefixes = [
    'Top up',
    'Buy ',
    'Electricity',
  ];

  final List<String> skipPatterns;

  /// The owner's own names. A debit to one of them is an owner transfer.
  /// Matched as a set of words, so word order does not matter.
  final List<String> ownerNames;

  final List<String> reversalPrefixes;
  final List<String> serviceLabelPrefixes;

  const ClassifyOptions({
    this.skipPatterns = defaultSkipPatterns,
    this.ownerNames = const [],
    this.reversalPrefixes = defaultReversalPrefixes,
    this.serviceLabelPrefixes = defaultServicePrefixes,
  });
}

class ClassificationResult {
  /// The same rows the parser produced, with kind, counterparty, narration and
  /// groupRef filled in. File order is kept.
  final List<ParsedTxn> transactions;

  /// Every transfer that has fee rows, with those fees. Sorted by the
  /// transfer's position in the file.
  final List<FeeGroup> feeGroups;

  final List<ReversalGroup> reversalGroups;

  /// Fee rows that could not be tied to a transfer in this statement.
  final List<ParsedTxn> unlinkedFees;

  /// Things the review screen should point out (partial or unmatched
  /// reversals, fees without a transfer).
  final List<ParseIssue> issues;

  const ClassificationResult({
    required this.transactions,
    required this.feeGroups,
    required this.reversalGroups,
    required this.unlinkedFees,
    required this.issues,
  });

  int count(TxnKind kind) => transactions.where((t) => t.kind == kind).length;

  /// Sum of the amounts of the rows of one kind.
  double amountOf(TxnKind kind) {
    var kobo = 0;
    for (final t in transactions) {
      if (t.kind == kind) kobo += ((t.debit + t.credit) * 100).round();
    }
    return kobo / 100.0;
  }
}

/// A name as a sorted, upper-case set of words ("PHIL EFUA AIJENOMWEHI" and
/// "AIJENOMWEHI PHIL EFUA" give the same text). Empty when there is no word.
String nameTokenKey(String name) {
  final tokens = name
      .toUpperCase()
      .split(RegExp(r'[^A-Z0-9]+'))
      .where((t) => t.isNotEmpty)
      .toList()
    ..sort();
  return tokens.join(' ');
}

/// True when both names have the same words, in any order.
bool sameNameTokens(String a, String b) {
  final ka = nameTokenKey(a);
  return ka.isNotEmpty && ka == nameTokenKey(b);
}

/// Upper case with everything but letters and digits removed. Survives the
/// wrapped and space-less text some exports produce.
String _key(String s) => s.toUpperCase().replaceAll(RegExp(r'[^A-Z0-9]'), '');

bool _isAlnum(String c) {
  final u = c.codeUnitAt(0);
  return (u >= 0x30 && u <= 0x39) ||
      (u >= 0x41 && u <= 0x5A) ||
      (u >= 0x61 && u <= 0x7A);
}

List<String> _allRefs(String text, RegExp re) =>
    [for (final m in re.allMatches(text)) m.group(0)!];

/// Fills in what each row is: fee, reversal, savings, owner transfer, expense
/// or inflow, plus payee, narration and the links between a transfer, its
/// fees and its reversals. Nothing is removed: every row stays in the list and
/// the review screen decides what to show.
///
/// Order of the decisions (handoff section 6.2):
///  1. credits are inflows, unless they are reversals
///  2. fee rows are fees, tied to a transfer
///  3. reversal rows are reversals; a group whose debits and reversal credits
///     cancel out is dropped from the expenses whole (transfer, fees and
///     reversals all become [TxnKind.reversal])
///  4. debits that match a skip pattern are savings
///  5. debits to the owner's own names are owner transfers
///  6. everything else is an expense
///
/// Calling it again on the same rows gives the same result.
ClassificationResult classifyStatement(
  ParseResult result, {
  ClassifyOptions options = const ClassifyOptions(),
}) {
  final profile = result.profile;
  final rule = profile.feeLink;
  final txns = result.transactions;
  final issues = <ParseIssue>[];

  final feeKeys = [for (final l in rule.feeLabels) _key(l)]
      .where((k) => k.isNotEmpty)
      .toList();
  final reversalKeys = [for (final l in options.reversalPrefixes) _key(l)]
      .where((k) => k.isNotEmpty)
      .toList();
  final serviceKeys = [for (final l in options.serviceLabelPrefixes) _key(l)]
      .where((k) => k.isNotEmpty)
      .toList();
  final skipKeys = [for (final l in options.skipPatterns) _key(l)]
      .where((k) => k.isNotEmpty)
      .toList();
  final RegExp? refRe =
      rule.refRegex == null ? null : RegExp(rule.refRegex!);

  // 0. Start from the parser's provisional values.
  for (final t in txns) {
    t.kind = t.debit > 0 ? TxnKind.expense : TxnKind.inflow;
    t.counterparty = null;
    t.narration = null;
    t.groupRef = null;
  }

  final norm = Map<ParsedTxn, String>.identity();
  for (final t in txns) {
    norm[t] = t.normalizedDescription;
  }
  bool startsWithAny(ParsedTxn t, List<String> keys) =>
      keys.any((k) => norm[t]!.startsWith(k));

  final reversalRows = Set<ParsedTxn>.identity();
  final feeRows = Set<ParsedTxn>.identity();
  for (final t in txns) {
    if (startsWithAny(t, reversalKeys)) {
      reversalRows.add(t);
    } else if (t.isDebit && startsWithAny(t, feeKeys)) {
      feeRows.add(t);
    }
  }
  for (final t in reversalRows) {
    t.kind = TxnKind.reversal;
  }
  for (final t in feeRows) {
    t.kind = TxnKind.fee;
  }

  // Payee and narration of the rows that are neither fees nor reversals.
  final accountName = result.metadata.customerName;
  for (final t in txns) {
    if (!t.isDebit || reversalRows.contains(t) || feeRows.contains(t)) continue;
    _extractCounterparty(t, profile.counterpartyPrefix, refRe, accountName);
  }

  bool isSkipRow(ParsedTxn t) =>
      t.isDebit &&
      t.counterparty == null &&
      skipKeys.any((k) => norm[t]!.contains(k));

  // 2. Tie fees to transfers.
  final feeGroups = <FeeGroup>[];
  final unlinkedFees = <ParsedTxn>[];
  // Every debit row that carries a reference, by reference: the rows a
  // reversal with that reference could be cancelling.
  final debitsByRef = <String, List<ParsedTxn>>{};

  if (rule.strategy == FeeLinkStrategy.reference && refRe != null) {
    final parentsByRef = <String, List<ParsedTxn>>{};
    final feesByRef = <String, List<ParsedTxn>>{};
    for (final t in txns) {
      if (!t.isDebit || reversalRows.contains(t)) continue;
      final refs = _allRefs(t.description, refRe);
      if (refs.isEmpty) {
        if (feeRows.contains(t)) unlinkedFees.add(t);
        continue;
      }
      final ref = refs.last;
      (feeRows.contains(t) ? feesByRef : parentsByRef)
          .putIfAbsent(ref, () => [])
          .add(t);
    }

    for (final ref in {...parentsByRef.keys, ...feesByRef.keys}) {
      debitsByRef[ref] = [
        ...?parentsByRef[ref],
        ...?feesByRef[ref],
      ];
    }

    for (final e in feesByRef.entries) {
      final parents = parentsByRef[e.key];
      if (parents == null || parents.isEmpty) {
        unlinkedFees.addAll(e.value);
        continue;
      }
      final parent = parents.reduce((a, b) => b.debit > a.debit ? b : a);
      feeGroups.add(FeeGroup(e.key, parent, e.value));
      for (final t in [...parents, ...e.value]) {
        t.groupRef = e.key;
      }
    }
  } else if (rule.strategy == FeeLinkStrategy.adjacency) {
    final parents = [
      for (final t in txns)
        if (t.isDebit &&
            !reversalRows.contains(t) &&
            !feeRows.contains(t) &&
            !startsWithAny(t, serviceKeys) &&
            !isSkipRow(t))
          t,
    ];
    final fees = feeRows.toList()
      ..sort((a, b) {
        final c = a.date.compareTo(b.date);
        return c != 0 ? c : a.index.compareTo(b.index);
      });

    final linked = Map<ParsedTxn, List<ParsedTxn>>.identity();
    for (final fee in fees) {
      ParsedTxn? best;
      for (final p in parents) {
        final seconds = fee.date.difference(p.date).inSeconds;
        if (seconds < 0 || seconds > rule.maxSeconds) continue;
        if (best == null ||
            p.date.isAfter(best.date) ||
            (p.date == best.date && p.debit > best.debit)) {
          best = p;
        }
      }
      if (best == null) {
        unlinkedFees.add(fee);
      } else {
        linked.putIfAbsent(best, () => []).add(fee);
      }
    }
    for (final e in linked.entries) {
      final ref = 'adj:${e.key.index}';
      e.key.groupRef = ref;
      for (final f in e.value) {
        f.groupRef = ref;
      }
      feeGroups.add(FeeGroup(ref, e.key, e.value));
    }
  } else {
    unlinkedFees.addAll(feeRows);
  }

  feeGroups.sort((a, b) => a.parent.index.compareTo(b.parent.index));
  unlinkedFees.sort((a, b) => a.index.compareTo(b.index));
  for (final f in unlinkedFees) {
    issues.add(ParseIssue(
        f.sourceRow, 'This bank charge could not be tied to a transfer.'));
  }

  // 3. Reversals.
  final reversalGroups = <ReversalGroup>[];
  final reversalsByRef = <String, List<ParsedTxn>>{};
  for (final t in txns) {
    if (!reversalRows.contains(t)) continue;
    String? ref;
    if (refRe != null) {
      final refs = _allRefs(t.description, refRe);
      for (final r in refs) {
        if (debitsByRef.containsKey(r)) {
          ref = r;
          break;
        }
      }
      ref ??= refs.isEmpty ? null : refs.first;
    }
    ref ??= 'row-${t.sourceRow}';
    reversalsByRef.putIfAbsent(ref, () => []).add(t);
  }

  for (final e in reversalsByRef.entries) {
    final group =
        ReversalGroup(e.key, debitsByRef[e.key] ?? const [], e.value);
    reversalGroups.add(group);
    for (final t in [...group.debits, ...group.reversals]) {
      t.groupRef = e.key;
    }
    final firstRow = group.reversals.first.sourceRow;
    switch (group.status) {
      case ReversalStatus.netted:
        for (final t in [...group.debits, ...group.reversals]) {
          t.kind = TxnKind.reversal;
        }
      case ReversalStatus.partial:
        issues.add(ParseIssue(
            firstRow,
            'Only part of this transfer was reversed '
            '(${group.net.toStringAsFixed(2)} was not returned).'));
      case ReversalStatus.unmatched:
        issues.add(ParseIssue(
            firstRow,
            group.debits.isEmpty
                ? 'This reversal has no matching transfer in this statement '
                    '(it may be in an earlier one).'
                : 'More was reversed than was sent '
                    '(${(-group.net).toStringAsFixed(2)} extra).'));
    }
  }

  // 4 to 6. What is left.
  final ownerKeys = {
    for (final n in options.ownerNames) nameTokenKey(n),
  }..remove('');
  for (final t in txns) {
    if (t.kind != TxnKind.expense) continue;
    if (isSkipRow(t)) {
      t.kind = TxnKind.savings;
      continue;
    }
    final cp = t.counterparty;
    if (cp != null && ownerKeys.contains(nameTokenKey(cp))) {
      t.kind = TxnKind.ownerTransfer;
    }
  }

  return ClassificationResult(
    transactions: txns,
    feeGroups: feeGroups,
    reversalGroups: reversalGroups,
    unlinkedFees: unlinkedFees,
    issues: issues,
  );
}

/// Payee and narration of a debit.
///
///  - A fixed prefix in front of the payee ("Send to "): the payee is the rest.
///  - Otherwise, a "|" starts the payee and " from " ends it:
///    `OUTWARD TRANSFER (N) PRV: To <Bank>|<PAYEE> from <SENDER> <NARRATION>/<ref>`
///    The narration is what follows the sender's name. The sender's name is
///    found by walking the account's own name letter by letter, ignoring
///    spaces, so a spaced-out or truncated name ("P R I N T ... LIMI") still
///    matches. When it cannot be found the narration is left empty instead of
///    guessed.
void _extractCounterparty(
  ParsedTxn t,
  String? prefix,
  RegExp? refRe,
  String? accountName,
) {
  final d = t.description.trim();
  if (prefix != null &&
      prefix.isNotEmpty &&
      d.toLowerCase().startsWith(prefix.toLowerCase())) {
    final name = d.substring(prefix.length).trim();
    if (name.isNotEmpty) t.counterparty = name;
    return;
  }

  final bar = d.indexOf('|');
  if (bar < 0) return;
  final afterBar = d.substring(bar + 1);
  final from = RegExp(r'\s+from\s+', caseSensitive: false).firstMatch(afterBar);

  if (from == null) {
    final payee = _beforeRef(afterBar, refRe).trim();
    if (payee.isNotEmpty) t.counterparty = payee;
    return;
  }

  final payee = afterBar.substring(0, from.start).trim();
  if (payee.isNotEmpty) t.counterparty = payee;
  t.narration = _narrationAfterSender(
      _beforeRef(afterBar.substring(from.end), refRe), accountName);
}

/// [s] without the reference at its end (and the "/" in front of it).
String _beforeRef(String s, RegExp? refRe) {
  if (refRe == null) return s;
  final matches = refRe.allMatches(s).toList();
  if (matches.isEmpty) return s;
  var out = s.substring(0, matches.last.start).trimRight();
  if (out.endsWith('/')) out = out.substring(0, out.length - 1).trimRight();
  return out;
}

String? _narrationAfterSender(String rest, String? accountName) {
  if (accountName == null) return null;
  final want = _key(accountName);
  if (want.isEmpty) return null;

  var matched = 0; // letters of the account name found so far
  var end = 0; // index in [rest] just after the last matched letter
  var i = 0;
  var stoppedOnMismatch = false;
  for (; i < rest.length && matched < want.length; i++) {
    final c = rest[i];
    if (!_isAlnum(c)) continue;
    if (c.toUpperCase() == want[matched]) {
      matched++;
      end = i + 1;
    } else {
      stoppedOnMismatch = true;
      break;
    }
  }

  final needed = want.length < 3 ? want.length : 3;
  if (matched < needed) return null;

  // A truncated sender ("... LIMI") followed by a narration that happens to
  // start with the next letter of the name ("Tools") would eat that letter.
  // When the letter that stopped the match touches the matched text, it is
  // the middle of a word, so the whole word belongs to the narration.
  if (stoppedOnMismatch && i == end) {
    var s = end;
    while (s > 0 && _isAlnum(rest[s - 1])) {
      s--;
    }
    end = s;
  }

  final narration =
      rest.substring(end).replaceFirst(RegExp(r'^[\s\-:,.]+'), '').trim();
  return narration.isEmpty ? null : narration;
}
