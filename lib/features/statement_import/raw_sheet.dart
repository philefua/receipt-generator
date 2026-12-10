/// A sheet of raw cell values, exactly as a reader found them.
///
/// Cells are null, String, int, double, bool or DateTime. Nothing is cleaned
/// here: the parser decides what each cell means, because banks mix types in
/// one column (text amounts, ints, floats and empty strings side by side).
///
/// Row 0 is the first row of the sheet, so `sheetRow = index + 1` matches what
/// the user sees in Excel.
class RawSheet {
  final String name;
  final List<List<Object?>> rows;

  const RawSheet(this.name, this.rows);

  /// Safe cell access: short rows (trailing empty cells are often dropped)
  /// and negative or too-large indexes give null instead of throwing.
  static Object? cellAt(List<Object?> row, int? col) {
    if (col == null || col < 0 || col >= row.length) return null;
    return row[col];
  }
}

/// Thrown when a file cannot be read at all (damaged, wrong type, empty).
/// The message is written for the user.
class StatementReadException implements Exception {
  final String message;
  const StatementReadException(this.message);

  @override
  String toString() => message;
}
