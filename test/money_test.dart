import 'package:electrician/core/utils/money.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  test('parse piastres and thousandths without rounding or floating point', () {
    for (final text in ['12,50', '١٢٫٥٠', '۱۲.۵۰']) {
      expect(parsePiastres(text), 1250);
    }
    expect(
      parsePiastres(
        '99'
        '999'
        '999',
      ),
      maxAmount,
    );
    expect(parseQuantityMilli('99999.999'), maxQuantityMilli);
    for (final invalid in [
      '12.001',
      '1,000',
      '1،23',
      '1.',
      '-1',
      '1,2.3',
      '+2',
      '.1',
      '1 0',
    ]) {
      expect(
        () => parsePiastres(invalid),
        throwsFormatException,
        reason: invalid == '-1' || invalid == '+2' ? 'sign' : invalid,
      );
    }
  });
  test('64-bit extrema and carry/borrow checked before native overflow', () {
    expect(checkedAdd(maxSqlInt, -1), maxSqlInt - 1);
    expect(checkedSubtract(minSqlInt, minSqlInt), 0);
    expect(checkedSubtract(0, -maxSqlInt), maxSqlInt);
    for (final f in [
      () => checkedAdd(maxSqlInt, 1),
      () => checkedAdd(minSqlInt, -1),
      () => checkedSubtract(minSqlInt, 1),
      () => checkedSubtract(0, minSqlInt),
    ]) {
      expect(f, throwsA(same(overflow)));
    }
  });
  test('calendar validation and normalized Arabic source string', () {
    expect(validateAccountingDate('2024-02-29'), '2024-02-29');
    for (final s in ['2026-02-29', '2026-13-01', '2026-02-30', '2026-1-02']) {
      expect(() => validateAccountingDate(s), throwsFormatException);
    }
    expect(
      normalizeArabic('  إِمدَادُ مَدْرَسَـةٍ\tعَلَى ۱۲ '),
      'امداد مدرسه علي 12',
    );
  });
}
