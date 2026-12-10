import 'package:flutter_test/flutter_test.dart';
import 'package:receipt_generator/features/statement_import/import_batch.dart';

void main() {
  group('ImportBatch', () {
    final batch = ImportBatch(
      id: 'b_1',
      postedAt: DateTime(2026, 11, 29, 14, 30, 5),
      fileName: 'statement.xlsx',
      accountKey: 'acct:0123456789',
      expenseIds: const ['exp_1', 'exp_2'],
      total: 6050.5,
    );

    test('survives being stored and read back', () {
      final back = ImportBatch.tryParse(batch.toJsonString())!;
      expect(back.id, 'b_1');
      expect(back.postedAt, DateTime(2026, 11, 29, 14, 30, 5));
      expect(back.fileName, 'statement.xlsx');
      expect(back.accountKey, 'acct:0123456789');
      expect(back.expenseIds, ['exp_1', 'exp_2']);
      expect(back.total, 6050.5);
      expect(back.undone, isFalse);
      expect(back.storageKey, 'batch:b_1');
    });

    test('marking it undone keeps everything else', () {
      final done = batch.markUndone(DateTime(2026, 11, 30, 8));
      expect(done.undone, isTrue);
      final back = ImportBatch.tryParse(done.toJsonString())!;
      expect(back.undone, isTrue);
      expect(back.undoneAt, DateTime(2026, 11, 30, 8));
      expect(back.expenseIds, ['exp_1', 'exp_2']);
      expect(batch.undone, isFalse);
    });

    test('anything that is not a batch reads as null', () {
      expect(ImportBatch.tryParse(null), isNull);
      expect(ImportBatch.tryParse(42), isNull);
      expect(ImportBatch.tryParse('not json'), isNull);
      expect(ImportBatch.tryParse('[1,2]'), isNull);
      expect(ImportBatch.tryParse('{"id":"x"}'), isNull);
      expect(
          ImportBatch.tryParse(
              '{"id":"","postedAt":"2026-11-29T10:00:00","expenseIds":[],"total":1}'),
          isNull);
    });

    test('odd values inside a stored batch are tolerated', () {
      final b = ImportBatch.tryParse(
          '{"id":"b_9","postedAt":"2026-11-29T10:00:00","expenseIds":["a",3,null],"total":5}')!;
      expect(b.expenseIds, ['a']);
      expect(b.fileName, 'Statement');
      expect(b.total, 5.0);
    });
  });
}
