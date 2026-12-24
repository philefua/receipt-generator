import 'package:flutter/material.dart';

import 'customer_directory.dart';

/// A form field that drops down matching customers while the cashier types.
/// Typing a new name or number works as before.
class CustomerSuggestField extends StatelessWidget {
  final TextEditingController controller;
  final FocusNode focusNode;
  final TextInputType? keyboardType;
  final InputDecoration decoration;
  final FormFieldValidator<String>? validator;

  /// Read on every keystroke, so it always searches the latest list.
  final CustomerDirectory Function() directory;

  /// What this field shows once a suggestion is picked.
  final String Function(CustomerSuggestion) valueOf;

  /// Fills the other field.
  final ValueChanged<CustomerSuggestion> onPicked;

  const CustomerSuggestField({
    super.key,
    required this.controller,
    required this.focusNode,
    required this.directory,
    required this.valueOf,
    required this.onPicked,
    required this.decoration,
    this.keyboardType,
    this.validator,
  });

  @override
  Widget build(BuildContext context) {
    return LayoutBuilder(
      builder: (context, constraints) => RawAutocomplete<CustomerSuggestion>(
        textEditingController: controller,
        focusNode: focusNode,
        displayStringForOption: valueOf,
        optionsBuilder: (value) {
          final matches = directory().search(value.text);
          // Nothing to offer once the only match is already filled in.
          if (matches.length == 1 && valueOf(matches.first) == value.text) {
            return const <CustomerSuggestion>[];
          }
          return matches;
        },
        onSelected: onPicked,
        fieldViewBuilder: (context, textController, node, onSubmitted) =>
            TextFormField(
          controller: textController,
          focusNode: node,
          keyboardType: keyboardType,
          decoration: decoration,
          validator: validator,
        ),
        optionsViewBuilder: (context, onSelected, options) => Align(
          alignment: Alignment.topLeft,
          child: Material(
            elevation: 4,
            borderRadius: BorderRadius.circular(8),
            child: ConstrainedBox(
              constraints: BoxConstraints(
                maxHeight: 240,
                maxWidth: constraints.maxWidth,
              ),
              child: ListView(
                padding: EdgeInsets.zero,
                shrinkWrap: true,
                children: [
                  for (final option in options)
                    ListTile(
                      dense: true,
                      leading: Icon(
                        option.fromReceipts
                            ? Icons.history
                            : Icons.contacts_outlined,
                      ),
                      title: Text(option.name),
                      subtitle: Text(option.phone),
                      onTap: () => onSelected(option),
                    ),
                ],
              ),
            ),
          ),
        ),
      ),
    );
  }
}
