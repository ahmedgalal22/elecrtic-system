/// Field length policy (V2.2 §20.10 b, approved Dec 12 2026).
///
/// Limits are counted in Unicode characters (runes) after trimming leading and
/// trailing whitespace for validation only. Stored and restored values are
/// never truncated or rewritten; over-limit input is rejected with a message.
const nameTextLimit = 200;
const unitTextLimit = 60;
const addressTextLimit = 500;
const longTextLimit = 2000;

class TextTooLong implements Exception {
  const TextTooLong(this.limit);
  final int limit;
  String get message => 'النص أطول من الحد المسموح ($limit حرفًا).';
  @override
  String toString() => message;
}

int textLength(String value) => value.trim().runes.length;

void validateTextLength(String? value, int limit) {
  if (value != null && textLength(value) > limit) throw TextTooLong(limit);
}

/// Form validator helper: null when the value fits, otherwise a message.
String? lengthProblem(String? value, int limit) =>
    value != null && textLength(value) > limit
    ? 'الحد الأقصى $limit حرفًا'
    : null;

String? requiredLimited(String? value, int limit) =>
    value == null || value.trim().isEmpty
    ? 'هذا الحقل مطلوب'
    : lengthProblem(value, limit);
