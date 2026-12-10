// Soft warnings about money a company advances to its directors. Pure Dart.
// They never block an entry: whether an advance is allowed depends on the
// facts, so the app points the manager to the accountant instead of deciding.

/// Shown when an advance to a director is saved or classified.
const String camaAdvanceEntryWarning =
    'CAMA 2020 restricts loans by a company to its directors, and loans to '
    'directors must be disclosed in the financial statements. Ask your '
    'accountant whether this advance is allowed, and get it returned or '
    'accounted for.';

/// One director and what they still owe the business on advances.
typedef DirectorAdvance = ({String name, int minor});

/// The warning for the balance sheet, or null when no director owes anything.
/// [advances] is what each director owes (advances paid less advances
/// returned); a director who owes nothing, or has paid back more than was
/// advanced, is left out. [money] writes an amount in minor units.
String? camaDirectorAdvanceWarning(
  List<DirectorAdvance> advances,
  String Function(int minor) money,
) {
  final owing = [
    for (final a in advances)
      if (a.minor > 0) a,
  ];
  if (owing.isEmpty) return null;
  final total = owing.fold<int>(0, (t, a) => t + a.minor);
  final who = owing.map((a) => '${a.name} ${money(a.minor)}').join(', ');
  return '${money(total)} is due from directors ($who). CAMA 2020 restricts '
      'loans by a company to its directors, and they must be disclosed in the '
      'financial statements. Ask your accountant whether these advances are '
      'allowed, and get them returned or accounted for.';
}
