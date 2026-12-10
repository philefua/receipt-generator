import 'package:flutter/material.dart';

import '../accounts_repository.dart';
import '../models/fund_account.dart';

/// A dropdown of the accounts an owner-fund entry can use: Cash first, then the
/// active bank accounts. Used by the Phase 2b forms.
///
/// No account is chosen until the user picks one, so an entry never lands in
/// Cash by default. [selectedId] is kept in the list even when its account has
/// since been made inactive, so an old selection still shows its name.
class AccountPicker extends StatelessWidget {
  final String? selectedId;
  final ValueChanged<String?> onChanged;
  final String label;

  const AccountPicker({
    super.key,
    required this.selectedId,
    required this.onChanged,
    this.label = 'Account',
  });

  @override
  Widget build(BuildContext context) {
    final repo = AccountsRepository.instance;
    final options = repo.active();
    final keep = selectedId;
    if (keep != null && !options.any((a) => a.id == keep)) {
      final old = repo.byId(keep);
      if (old != null) options.add(old);
    }
    final value =
        (keep != null && options.any((a) => a.id == keep)) ? keep : null;
    return DropdownButtonFormField<String>(
      initialValue: value,
      decoration: InputDecoration(labelText: label),
      items: [
        for (final FundAccount a in options)
          DropdownMenuItem(
            value: a.id,
            child: Text(a.active ? a.name : '${a.name} (inactive)'),
          ),
      ],
      onChanged: onChanged,
    );
  }
}
