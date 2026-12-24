import '../finance/reminder_logic.dart';

/// One name and WhatsApp number that can be suggested to the cashier.
class CustomerSuggestion {
  final String name;

  /// International form with the leading +, as the cashier form requires.
  final String phone;

  /// True when this number is on a saved receipt.
  final bool fromReceipts;

  /// Other names saved for the same number, so a search finds those too.
  final List<String> otherNames;

  const CustomerSuggestion({
    required this.name,
    required this.phone,
    required this.fromReceipts,
    this.otherNames = const [],
  });
}

/// A name and number exactly as stored, before cleaning.
typedef RawCustomer = ({String name, String phone});

/// Pure rules for customer suggestions: merging past receipts with tablet
/// contacts, and searching them. No storage and no Flutter.
class CustomerDirectory {
  final List<CustomerSuggestion> entries;

  const CustomerDirectory._(this.entries);

  static const CustomerDirectory empty = CustomerDirectory._([]);

  static final RegExp _valid = RegExp(r'^\+\d{8,15}$');

  /// Turns a stored number into the +234... form, or null when it cannot be
  /// used safely. A number without + is accepted only if it is Nigerian
  /// (0XXXXXXXXXX or 234...) or starts with 00.
  static String? toWhatsappFormat(String raw) {
    final trimmed = raw.trim();
    final digits = ReminderLogic.normalizePhone(trimmed);
    final international =
        trimmed.startsWith('+') || trimmed.startsWith('00');
    final nigerian = digits.length == 13 && digits.startsWith('234');
    if (!international && !nigerian) return null;
    final result = '+$digits';
    return _valid.hasMatch(result) ? result : null;
  }

  /// One entry per number. [receipts] must be newest first: the name on the
  /// latest receipt wins over older receipts and over the tablet contact.
  factory CustomerDirectory.build({
    required Iterable<RawCustomer> receipts,
    required Iterable<RawCustomer> contacts,
  }) {
    final names = <String, List<String>>{};
    final onReceipts = <String>{};

    void add(RawCustomer c, bool isReceipt) {
      final name = c.name.trim();
      final phone = toWhatsappFormat(c.phone);
      if (name.isEmpty || phone == null) return;
      if (isReceipt) onReceipts.add(phone);
      final list = names.putIfAbsent(phone, () => <String>[]);
      if (!list.any((n) => n.toLowerCase() == name.toLowerCase())) {
        list.add(name);
      }
    }

    for (final r in receipts) {
      add(r, true);
    }
    for (final c in contacts) {
      add(c, false);
    }

    return CustomerDirectory._([
      for (final e in names.entries)
        CustomerSuggestion(
          name: e.value.first,
          phone: e.key,
          fromReceipts: onReceipts.contains(e.key),
          otherNames: e.value.sublist(1),
        ),
    ]);
  }

  /// Matches for what the cashier has typed. Text made of digits searches
  /// numbers (from 3 digits); anything else searches names (from 2 letters).
  /// Past customers come first, then names that start with the text.
  List<CustomerSuggestion> search(String typed, {int limit = 6}) {
    final query = typed.trim().toLowerCase();
    final isNumber = RegExp(r'^\+?[\d\s\-()]+$').hasMatch(query);
    final ranked = <({int rank, CustomerSuggestion item})>[];

    if (isNumber) {
      final digits = query.replaceAll(RegExp(r'[^\d]'), '');
      if (digits.length < 3) return const [];
      // 080... is stored as +23480...
      final forms = [
        digits,
        if (digits.startsWith('0')) '234${digits.substring(1)}',
      ];
      for (final e in entries) {
        final stored = e.phone.substring(1);
        final starts = forms.any(stored.startsWith);
        if (!starts && !forms.any(stored.contains)) continue;
        ranked.add((rank: starts ? 0 : 1, item: e));
      }
    } else {
      if (query.length < 2) return const [];
      for (final e in entries) {
        final all = [e.name, ...e.otherNames].map((n) => n.toLowerCase());
        final starts = all.any(
          (n) => n.startsWith(query) || n.contains(' $query'),
        );
        if (!starts && !all.any((n) => n.contains(query))) continue;
        ranked.add((rank: starts ? 0 : 1, item: e));
      }
    }

    ranked.sort((a, b) {
      if (a.item.fromReceipts != b.item.fromReceipts) {
        return a.item.fromReceipts ? -1 : 1;
      }
      if (a.rank != b.rank) return a.rank.compareTo(b.rank);
      return a.item.name.toLowerCase().compareTo(b.item.name.toLowerCase());
    });
    return [for (final r in ranked.take(limit)) r.item];
  }
}
