import 'package:flutter/foundation.dart';
import 'package:hive/hive.dart';

import '../finance/finance_boxes.dart';
import 'rules/import_rules.dart';

/// Saves the importer's rules on the device. They live in one text value in
/// the `import_rules_box` Hive box, which is part of every backup.
///
/// Nothing here throws: a box that is not open or text that cannot be read
/// gives the default rules, and [loadProblem] says so, so the screen can warn
/// before the user saves over it.
class ImportRulesStore {
  static const String rulesKey = 'rules';

  /// Kept when stored text cannot be read, so saving new rules does not
  /// destroy it.
  static const String unreadableKey = 'rules_unreadable';

  final Box<dynamic>? _boxOverride;

  /// Set by [load] when stored rules exist but could not be read.
  String? loadProblem;

  ImportRulesStore({@visibleForTesting Box<dynamic>? box}) : _boxOverride = box;

  Box<dynamic>? get _box {
    if (_boxOverride != null) return _boxOverride;
    if (!Hive.isBoxOpen(FinanceBoxes.importRulesBox)) return null;
    try {
      return Hive.box<dynamic>(FinanceBoxes.importRulesBox);
    } catch (_) {
      return null;
    }
  }

  /// The saved rules, or the defaults when there are none or they are unreadable.
  ImportRules load() {
    loadProblem = null;
    final box = _box;
    if (box == null) {
      loadProblem = 'The rules storage is not open.';
      return const ImportRules();
    }
    final stored = box.get(rulesKey);
    if (stored == null) return const ImportRules();
    if (stored is! String) {
      loadProblem = 'The saved rules are in an unexpected format.';
      return const ImportRules();
    }
    try {
      return ImportRules.fromJsonString(stored);
    } on FormatException catch (e) {
      loadProblem = 'The saved rules could not be read: ${e.message}';
      return const ImportRules();
    }
  }

  /// Saves [rules]. Returns false when the storage is not open.
  Future<bool> save(ImportRules rules) async {
    final box = _box;
    if (box == null) return false;

    // Do not destroy rules we could not read: keep the old text aside.
    final previous = box.get(rulesKey);
    if (previous is String) {
      try {
        ImportRules.fromJsonString(previous);
      } on FormatException {
        await box.put(unreadableKey, previous);
      }
    }

    await box.put(rulesKey, rules.toJsonString());
    loadProblem = null;
    return true;
  }
}
