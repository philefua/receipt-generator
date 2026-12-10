import 'dart:convert';

/// Compares the balance in your books with the bank statement or cash count.
/// Amounts are kobo. No adjusting entry is ever made.
int reconciliationDifference(
        {required int book,
        required int actual,
        int inTransit = 0,
        int unpresented = 0}) =>
    actual + inTransit - unpresented - book;

/// Reads one saved reconciliation or cash count.
Map<String, dynamic> reconciliationRecord(String text) =>
    jsonDecode(text) as Map<String, dynamic>;
