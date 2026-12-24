import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:receipt_generator/features/customer_suggestions/customer_directory.dart';
import 'package:receipt_generator/features/customer_suggestions/customer_suggest_field.dart';

void main() {
  testWidgets('picking a suggestion fills both values', (tester) async {
    final name = TextEditingController();
    final focus = FocusNode();
    var phone = '';
    final directory = CustomerDirectory.build(
      receipts: const [(name: 'Ada Obi', phone: '+2348023920619')],
      contacts: const [],
    );

    await tester.pumpWidget(MaterialApp(
      home: Scaffold(
        body: CustomerSuggestField(
          controller: name,
          focusNode: focus,
          directory: () => directory,
          valueOf: (s) => s.name,
          onPicked: (s) => phone = s.phone,
          decoration: const InputDecoration(labelText: 'Customer Name'),
        ),
      ),
    ));

    await tester.enterText(find.byType(TextFormField), 'ad');
    await tester.pumpAndSettle();
    await tester.tap(find.text('+2348023920619'));
    await tester.pumpAndSettle();

    expect(name.text, 'Ada Obi');
    expect(phone, '+2348023920619');

    name.dispose();
    focus.dispose();
  });
}
