import 'import_rules.dart';

/// What came of reading a rules file.
class RulesImportResult {
  /// The rules to save.
  final ImportRules rules;

  /// Type mappings in the file that point at a category this device does not
  /// have (or has archived). They were left out.
  final int droppedMappings;

  /// Payee rules left out for the same reason.
  final int droppedPayeeRules;

  const RulesImportResult({
    required this.rules,
    this.droppedMappings = 0,
    this.droppedPayeeRules = 0,
  });

  bool get droppedAnything => droppedMappings > 0 || droppedPayeeRules > 0;
}

/// Reads rules exported from another tablet (or an earlier export) and
/// combines them with the rules already saved here.
///
/// Category ids are only meaningful on the device that made them, so entries
/// that point at a category [usableCategoryIds] does not contain are dropped
/// and counted, never kept pointing at nothing.
///
/// [replace] false (merge): what is in the file is added to what is here, and
/// the file wins where both have an entry for the same thing.
/// [replace] true: the file's rules take over. Account roles already saved
/// here are kept, because they belong to this device's accounts.
///
/// Throws [FormatException] with a plain message when the text is not a rules
/// file from this app.
RulesImportResult importRules(
  String text,
  ImportRules current, {
  required Set<String> usableCategoryIds,
  required bool replace,
}) {
  final incoming = ImportRules.fromJsonString(text);

  var droppedMappings = 0;
  final typeMap = {
    for (final e in incoming.typeMap.entries)
      if (usableCategoryIds.contains(e.value)) e.key: e.value,
  };
  droppedMappings = incoming.typeMap.length - typeMap.length;

  final payeeRules = [
    for (final r in incoming.payeeRules)
      if (usableCategoryIds.contains(r.categoryId)) r,
  ];
  final droppedPayeeRules = incoming.payeeRules.length - payeeRules.length;

  final fallback = usableCategoryIds.contains(incoming.fallbackCategoryId)
      ? incoming.fallbackCategoryId
      : current.fallbackCategoryId;

  final cleaned = incoming.copyWith(
    typeMap: typeMap,
    payeeRules: payeeRules,
    fallbackCategoryId: fallback,
  );

  final ImportRules result;
  if (replace) {
    result = cleaned.copyWith(
      accountRoles: {...current.accountRoles, ...cleaned.accountRoles},
    );
  } else {
    result = current.mergeWith(cleaned);
  }

  return RulesImportResult(
    rules: result,
    droppedMappings: droppedMappings,
    droppedPayeeRules: droppedPayeeRules,
  );
}

/// File name for an export, e.g. Printiverse_import_rules_20261129.json.
String rulesExportFileName(DateTime now) {
  String two(int n) => n.toString().padLeft(2, '0');
  return 'Printiverse_import_rules_${now.year}${two(now.month)}${two(now.day)}.json';
}

/// A readable name for an account key saved by [accountKeyFor].
///   acct:0123456789          -> Account 0123456789
///   profile:palmpay_xlsx:ACME -> PalmPay: ACME
///   profile:palmpay_xlsx:     -> PalmPay account
String accountKeyLabel(String key) {
  if (key.startsWith('acct:')) return 'Account ${key.substring(5)}';
  if (key.startsWith('profile:')) {
    final rest = key.substring(8);
    final colon = rest.indexOf(':');
    final profileId = colon < 0 ? rest : rest.substring(0, colon);
    final name = colon < 0 ? '' : rest.substring(colon + 1).trim();
    final bank = profileId.split('_').first;
    final pretty =
        bank.isEmpty ? profileId : bank[0].toUpperCase() + bank.substring(1);
    return name.isEmpty ? '$pretty account' : '$pretty: $name';
  }
  return key;
}
