# حساباتي للكهربائي

أساس تطبيق أندرويد عربي يعمل بدون اتصال. هذه نسخة اختبار توافق وليست جاهزة للبيع أو لحفظ بيانات حقيقية. لا تحتوي على شاشات محاسبية أو مخطط قاعدة البيانات الفعلي.

## الاختبار

- Flutter 3.38.10 وJDK 17؛ إعداد Android هو minSdk 23 وtargetSdk 37 وcompileSdk 37.2.
- `flutter pub get --enforce-lockfile` ثم `flutter analyze --no-pub` و`flutter test --no-pub`.
- تختبر GitHub Actions التشغيل على محاكي Android API 23. حزمة APK الناتجة موقعة بمفتاح اختبار، وليست للتوزيع النهائي.
- اختبارات التوافق تستخدم بيانات مصطنعة فقط. فحص واجهة البصمة لا يثبت قبول بصمة مسجلة. فتح ملف PDF ومشاركته عبر تطبيق آخر واختيار ملف عبر SAF تحتاج اختبارًا عمليًا منفصلًا قبل اعتماد التوافق. اختبارات النسخ والاستعادة لا تستخدم قاعدة بيانات حقيقية في هذه المرحلة.

## Toolchain notes

Flutter is pinned because the upstream engine raises its Android floor to API 24 in Flutter 3.41. Review the availability and support status of the pinned Android plugins before distribution; do not upgrade dependencies without repeating device compatibility tests. The included Cairo font instances are covered by the bundled SIL Open Font License.

## Data layer baseline

Schema version 1 implements the six accounting/settings tables, SQLite foreign-key restrictions, integrity checks, report views, and transactional ledger operations. The shell still has no accounting screens. The API 23 probe runs the same on-disk schema smoke test as the host. See [validation clarifications](docs/v2-2-clarifications.md) for approved interpretation notes. Backup/restore implementation, real fingerprint authentication, Android document picker round trips and PDF opening/sharing are still separate acceptance items.
