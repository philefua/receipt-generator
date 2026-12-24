import '../finance/reminder_logic.dart';

/// Turns what the cashier types into the number that is saved and sent to
/// WhatsApp.
class PhoneInput {
  /// 11 digits starting 070, 071, 080, 081, 090 or 091.
  static final RegExp _local = RegExp(r'^0[789][01]\d{8}$');
  static final RegExp _international = RegExp(r'^\+\d{8,15}$');
  static final RegExp _separators = RegExp(r'[\s\-()]');

  /// The +234... (or other international) form, or null when the text is not
  /// a usable number.
  static String? toSaved(String typed) {
    final text = typed.replaceAll(_separators, '');
    if (!_local.hasMatch(text) && !_international.hasMatch(text)) return null;
    final result = '+${ReminderLogic.normalizePhone(text)}';
    return _international.hasMatch(result) ? result : null;
  }
}
