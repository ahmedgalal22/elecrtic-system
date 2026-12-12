const maxAmount = 9999999900;
const maxQuantityMilli = 99999999;
const maxSqlInt = 9223372036854775807;
const minSqlInt = -9223372036854775807 - 1;

class MoneyException implements Exception {
  const MoneyException(this.code, this.message);
  final String code;
  final String message;
  @override
  String toString() => message;
}

const overflow = MoneyException(
  'overflow',
  'تعذر حساب الإجمالي بسبب تجاوز السعة الرقمية المدعومة',
);
const amountLimit = MoneyException(
  'amount_limit',
  'القيمة تتجاوز الحد الأقصى المسموح به وهو 99,999,999 جنيه',
);
const materialLimit = MoneyException(
  'material_limit',
  'قيمة تكلفة الخامة تتجاوز الحد الأقصى المسموح به',
);
const jobLimit = MoneyException(
  'job_limit',
  'إجمالي العمل يتجاوز الحد الأقصى المسموح به',
);

int checkedAdd(int a, int b) {
  if ((b > 0 && a > maxSqlInt - b) || (b < 0 && a < minSqlInt - b)) {
    throw overflow;
  }
  return a + b;
}

int checkedSubtract(int a, int b) {
  if ((b > 0 && a < minSqlInt + b) || (b < 0 && a > maxSqlInt + b)) {
    throw overflow;
  }
  return a - b;
}

int validateAmount(int amount, {bool allowZero = false}) {
  if (amount > maxAmount) throw amountLimit;
  if (amount < (allowZero ? 0 : 1)) throw ArgumentError.value(amount, 'amount');
  return amount;
}

int rawMaterialCost(int quantityMilli, int unitPrice) {
  if (quantityMilli < 1 || quantityMilli > maxQuantityMilli) {
    throw ArgumentError.value(quantityMilli, 'quantityMilli');
  }
  validateAmount(unitPrice, allowZero: true);
  if (unitPrice > (maxSqlInt - 500) ~/ quantityMilli) throw overflow;
  return (quantityMilli * unitPrice + 500) ~/ 1000;
}

int materialCost(int quantityMilli, int unitPrice) {
  final cost = rawMaterialCost(quantityMilli, unitPrice);
  if (cost > maxAmount) throw materialLimit;
  return cost;
}

int detailedJobTotal(int labor, Iterable<int> materialCosts) {
  var total = validateAmount(labor, allowZero: true);
  for (final cost in materialCosts) {
    if (cost < 0) throw ArgumentError.value(cost, 'materialCost');
    if (cost > maxAmount) throw materialLimit;
    if (cost > maxAmount - total) throw jobLimit;
    total += cost;
  }
  if (total == 0) {
    throw const MoneyException(
      'zero_job',
      'يجب أن يكون إجمالي العمل أكبر من صفر',
    );
  }
  return total;
}

String latinDigits(String value) => String.fromCharCodes(
  value.runes.map((r) {
    if (r >= 0x660 && r <= 0x669) return r - 0x660 + 48;
    if (r >= 0x6f0 && r <= 0x6f9) return r - 0x6f0 + 48;
    return r;
  }),
);

int parsePiastres(String value, {bool allowZero = false}) => validateAmount(
  _parseScaled(value, 2, maxAmount, amountLimit),
  allowZero: allowZero,
);
int parseQuantityMilli(String value) {
  final quantity = _parseScaled(
    value,
    3,
    maxQuantityMilli,
    const FormatException('الكمية أكبر من الحد المسموح'),
  );
  if (quantity == 0) {
    throw const FormatException('الكمية يجب أن تكون أكبر من صفر');
  }
  return quantity;
}

int _parseScaled(
  String value,
  int fractionDigits,
  int limit,
  Exception limitError,
) {
  final source = latinDigits(value).trim();
  final match = RegExp(
    '^([0-9]+)(?:[.,٫]([0-9]{1,$fractionDigits}))?\$',
  ).firstMatch(source);
  if (match == null) {
    throw const FormatException('صيغة الرقم أو دقته غير صحيحة');
  }
  final digits = match[1]! + (match[2] ?? '').padRight(fractionDigits, '0');
  var result = 0;
  for (final code in digits.codeUnits) {
    final digit = code - 48;
    if (result > (limit - digit) ~/ 10) throw limitError;
    result = result * 10 + digit;
  }
  return result;
}

String validateAccountingDate(String value) {
  final match = RegExp(r'^([0-9]{4})-([0-9]{2})-([0-9]{2})$').firstMatch(value);
  if (match == null) throw const FormatException('صيغة التاريخ غير صحيحة');
  final year = int.parse(match[1]!);
  final month = int.parse(match[2]!);
  final day = int.parse(match[3]!);
  final date = DateTime.utc(year, month, day);
  if (year == 0 ||
      date.year != year ||
      date.month != month ||
      date.day != day) {
    throw const FormatException('التاريخ غير صحيح');
  }
  return value;
}

String normalizeArabic(String input) => latinDigits(input)
    .replaceAll(
      RegExp(r'[\u0610-\u061A\u064B-\u065F\u0670\u06D6-\u06ED\u0640]'),
      '',
    )
    .replaceAll(RegExp('[أإآ]'), 'ا')
    .replaceAll('ة', 'ه')
    .replaceAll('ى', 'ي')
    .replaceAll(RegExp(r'\s+'), ' ')
    .trim();

String? normalizePhone(String? phone) {
  if (phone == null) return null;
  final latin = latinDigits(phone).replaceAll(RegExp(r'^[ ]+|[ ]+$'), '');
  if (!RegExp(r'^\+?[0-9 ,\-]+$').hasMatch(latin)) {
    throw const FormatException('صيغة رقم الهاتف غير صحيحة');
  }
  final normalized = latin.replaceAll(RegExp(r'[ ,\-]'), '');
  if (!RegExp(r'^\+?[0-9]+$').hasMatch(normalized)) {
    throw const FormatException(
      'رقم الهاتف يجب أن يحتوي على رقم واحد على الأقل',
    );
  }
  return normalized;
}
