import 'bank_profile.dart';
import 'cell_parsers.dart';
import 'raw_sheet.dart';

/// A sheet recognised as a known bank layout.
class ProfileMatch {
  final BankProfile profile;
  final RawSheet sheet;

  /// Index of the header row (0-based). Sheet row number is headerRow + 1.
  final int headerRow;

  const ProfileMatch(this.profile, this.sheet, this.headerRow);
}

/// Finds which bank layout a file is. The header row is scanned for, never
/// assumed: Providus has account details and merged cells above it.
///
/// A profile matches when every one of its detect headers appears in one row
/// (case-insensitive, trimmed). When several match, the one that lists more
/// headers wins, since it is the more specific. Returns null when nothing
/// matches (the caller then offers the column-mapping screen).
ProfileMatch? detectProfile(
  List<RawSheet> sheets,
  List<BankProfile> profiles, {
  int scanRows = 40,
}) {
  for (final sheet in sheets) {
    final limit = sheet.rows.length < scanRows ? sheet.rows.length : scanRows;
    for (var r = 0; r < limit; r++) {
      final present = <String>{
        for (final c in sheet.rows[r])
          if (cellText(c).isNotEmpty) normalizeLabel(c),
      };
      if (present.isEmpty) continue;

      BankProfile? best;
      for (final p in profiles) {
        final ok = p.detectHeaders.every((h) => present.contains(normalizeLabel(h)));
        if (!ok) continue;
        if (best == null || p.detectHeaders.length > best.detectHeaders.length) {
          best = p;
        }
      }
      if (best != null) return ProfileMatch(best, sheet, r);
    }
  }
  return null;
}
