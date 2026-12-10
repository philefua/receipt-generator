import 'package:hive/hive.dart';

import 'finance_boxes.dart';
import 'finance_repository.dart';
import 'models/business_profile.dart';
import 'models/date_text.dart';

/// Reads and writes the business type setting. One JSON text record in the
/// business profile box (no Hive adapter, no typeId).
///
/// Rules enforced here, not only in the screens:
///  - the type is one of the three choices, never guessed
///  - the year end is a real calendar day and month
///  - a changed type keeps the old one in the history
///  - once owner-fund records exist, the type cannot be changed here (the
///    conversion with opening balances comes with the owner-fund screens)
class BusinessProfileRepository {
  BusinessProfileRepository._();
  static final BusinessProfileRepository instance =
      BusinessProfileRepository._();

  /// Phase 2 replaces this with a check for owner-fund records.
  static bool Function() ownerFundRecordsExist = () => false;

  Box<dynamic>? get box {
    try {
      return Hive.isBoxOpen(FinanceBoxes.businessProfileBox)
          ? Hive.box<dynamic>(FinanceBoxes.businessProfileBox)
          : null;
    } catch (_) {
      return null;
    }
  }

  bool get isReady => box != null;

  /// The saved profile, or an empty one ("Not set") when none is saved.
  BusinessProfile get profile =>
      BusinessProfile.tryParse(box?.get(BusinessProfile.recordKey)) ??
      BusinessProfile.empty;

  bool get isTypeSet => profile.hasType;

  /// True for a real calendar day and month (29 February is allowed).
  static bool validYearEnd(int day, int month) {
    if (month < 1 || month > 12 || day < 1) return false;
    return DateTime(2000, month, day).month == month;
  }

  /// Saves the business type, its effective date and the year end. Returns an
  /// error message, or null on success. Also sets the financial-year start
  /// month in Finance Settings to the month after the year end.
  Future<String?> save({
    required String type,
    required DateTime effectiveDate,
    required int yearEndDay,
    required int yearEndMonth,
    bool depositForSharesAsLiability = false,
    DateTime? now,
  }) async {
    final b = box;
    if (b == null) return 'Business type is not available on this device.';
    if (!BusinessType.isValid(type)) return 'Choose the business type.';
    if (!validYearEnd(yearEndDay, yearEndMonth)) {
      return 'Enter a valid year-end date.';
    }
    final clock = now ?? DateTime.now();
    final eff = onlyDate(effectiveDate);
    final current = profile;
    final changing = current.hasType && current.type != type;
    if (changing) {
      if (ownerFundRecordsExist()) {
        return 'Owner fund records already exist, so the type cannot be changed here yet.';
      }
      final prev = current.effectiveDate;
      if (prev != null && eff.isBefore(prev)) {
        return 'The new type cannot take effect before ${ymd(prev)}.';
      }
    }
    final next = BusinessProfile(
      type: type,
      effectiveDate: eff,
      yearEndDay: yearEndDay,
      yearEndMonth: yearEndMonth,
      depositForSharesAsLiability:
          type == BusinessType.limited ? depositForSharesAsLiability : false,
      history: changing
          ? [
              ...current.history,
              BusinessTypeChange(
                type: current.type,
                effectiveDate: current.effectiveDate,
                changedAt: clock,
              ),
            ]
          : current.history,
    );

    final fr = FinanceRepository.instance;
    if (fr.isReady) {
      try {
        final s = fr.settings;
        final month = next.financialYearStartMonth;
        if (s.financialYearStartMonth != month) {
          s.financialYearStartMonth = month;
          await fr.saveSettings(s);
        }
      } catch (_) {
        return 'The financial-year start month could not be updated. Nothing was saved.';
      }
    }
    try {
      await b.put(BusinessProfile.recordKey, next.toJsonString());
    } catch (_) {
      return 'Could not save the business type. Please try again.';
    }
    return null;
  }
}
