import 'package:flutter/material.dart';

import '../core/utils/money.dart';
import '../core/utils/text_limits.dart';
import '../core/database/settings_store.dart';
import '../core/database/ledger_store.dart' show VaultCategoryMismatch;

String? optionalText(String value) =>
    value.trim().isEmpty ? null : value.trim();
String? requiredText(String? value) =>
    optionalText(value ?? '') == null ? 'هذا الحقل مطلوب' : null;

/// Length-aware validators (V2.2 §20.10 b). Values are rejected, never cut.
String? requiredLimitedText(String? value, int limit) =>
    requiredLimited(value, limit);
String? limitedText(String? value, int limit) => lengthProblem(value, limit);

String errorMessage(Object error) {
  if (error is TextTooLong) return error.message;
  if (error is MoneyException) return error.message;
  if (error is FormatException) return error.message;
  if (error is VaultCategoryMismatch) return 'التصنيف لا يناسب نوع الحركة';
  if (error is ArgumentError) return 'راجع الحقول والقيم المدخلة.';
  return 'تعذّر إتمام العملية. لم تُحفظ تغييرات غير مكتملة.';
}

String egp(int value, {NumberFormat? format}) {
  final digits = value.toString();
  final negative = digits.startsWith('-');
  final magnitude = (negative ? digits.substring(1) : digits).padLeft(3, '0');
  final main = magnitude.substring(0, magnitude.length - 2);
  final groups = main.replaceAllMapped(
    RegExp(r'\B(?=(\d{3})+(?!\d))'),
    (_) => ',',
  );
  final unit =
      '${negative ? '-' : ''}$groups.${magnitude.substring(magnitude.length - 2)}';
  if (format != NumberFormat.arabic) return '$unit ج.م.';
  final localized = String.fromCharCodes(
    unit.codeUnits.map((c) => c >= 48 && c <= 57 ? c - 48 + 0x660 : c),
  );
  return '${localized.replaceAll(',', '٬').replaceAll('.', '٫')} ج.م.';
}

String amountInput(int piastres) =>
    '${piastres ~/ 100}.${(piastres % 100).toString().padLeft(2, '0')}';
String isoDate(DateTime value) =>
    '${value.year.toString().padLeft(4, '0')}-${value.month.toString().padLeft(2, '0')}-${value.day.toString().padLeft(2, '0')}';

Future<bool> confirmAction(
  BuildContext context, {
  required String title,
  required String message,
  required String action,
}) async =>
    await showDialog<bool>(
      context: context,
      builder: (dialog) => AlertDialog(
        title: Text(title),
        content: Text(message),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(dialog, false),
            child: const Text('رجوع'),
          ),
          FilledButton(
            onPressed: () => Navigator.pop(dialog, true),
            child: Text(action),
          ),
        ],
      ),
    ) ??
    false;

class ProblemNotice extends StatelessWidget {
  const ProblemNotice(this.error, {this.retry, super.key});
  final Object error;
  final VoidCallback? retry;
  @override
  Widget build(BuildContext context) => Center(
    child: Padding(
      padding: const EdgeInsets.all(20),
      child: Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          Text(errorMessage(error), textAlign: TextAlign.center),
          if (retry != null)
            TextButton(onPressed: retry, child: const Text('إعادة المحاولة')),
        ],
      ),
    ),
  );
}

String quantityInput(int milli) {
  final decimal = (milli % 1000)
      .toString()
      .padLeft(3, '0')
      .replaceFirst(RegExp(r'0+$'), '');
  return '${milli ~/ 1000}${decimal.isEmpty ? '' : '.$decimal'}';
}

String decimalDisplay(String value, NumberFormat? format) {
  if (format != NumberFormat.arabic) return value;
  return String.fromCharCodes(
    value.codeUnits.map((c) => c >= 48 && c <= 57 ? c - 48 + 0x660 : c),
  ).replaceAll('.', '٫');
}
