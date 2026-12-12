# حساباتي للكهربائي

أساس تطبيق أندرويد عربي يعمل بدون اتصال. هذه نسخة اختبار توافق وليست جاهزة للبيع أو لحفظ بيانات حقيقية. تتضمن إدارة العملاء والأعمال والمصنعية، ولا تشمل النسخ الاحتياطي أو الحماية.

## الاختبار

- Flutter 3.38.10 وJDK 17؛ إعداد Android هو minSdk 23 وtargetSdk 37 وcompileSdk 37.2.
- `flutter pub get --enforce-lockfile` ثم `flutter analyze --no-pub` و`flutter test --no-pub`.
- تختبر GitHub Actions التشغيل على محاكي Android API 23. حزمة APK الناتجة موقعة بمفتاح اختبار، وليست للتوزيع النهائي.
- اختبارات التوافق تستخدم بيانات مصطنعة فقط. فحص واجهة البصمة لا يثبت قبول بصمة مسجلة. فتح ملف PDF ومشاركته عبر تطبيق آخر واختيار ملف عبر SAF تحتاج اختبارًا عمليًا منفصلًا قبل اعتماد التوافق. اختبارات النسخ والاستعادة لا تستخدم قاعدة بيانات حقيقية في هذه المرحلة.

## Toolchain notes

Flutter is pinned because the upstream engine raises its Android floor to API 24 in Flutter 3.41. Review the availability and support status of the pinned Android plugins before distribution; do not upgrade dependencies without repeating device compatibility tests. The included Cairo font instances are covered by the bundled SIL Open Font License.

## Data layer baseline

Schema version 1 implements the six accounting/settings tables, SQLite foreign-key restrictions, integrity checks, report views, and transactional ledger operations. The current phase exposes customer, job and materials screens. The API 23 probe runs the same on-disk schema smoke test as the host. See [validation clarifications](docs/v2-2-clarifications.md) for approved interpretation notes. Backup/restore implementation, real fingerprint authentication, Android document picker round trips and PDF opening/sharing are still separate acceptance items.


## Customers and jobs

Customer management includes normalized name/phone search and confirmed transactional deletion. Jobs can be created fixed-price or detailed, edited, cancelled/reactivated, converted in either direction, and deleted with confirmation. Inline material entry is limited to detailed job creation and fixed-to-detailed conversion; Standalone material editing and grouping are also available from the job and home screens. Customer payments, balances and statements are now exposed. The personal vault is now exposed separately.


## Collections and customer statements

Collections belong to customers rather than jobs, including future accounting dates. Removing or changing a collection recomputes the customer balance but does not affect the personal vault. Home shows total dues and advances separately. Statements default to the current month through today; the inclusive dates are editable, and cancelled jobs are optional references with no financial effect. Statements show current records rather than a historical snapshot.


## Personal vault

The personal vault is separate from customer collections and job accounts. It has no opening balance. Its reports open at all dates and show the net of the selected movements, not an opening or carry-forward balance. PDF export and backup/restore are separate planned phases.

## Reports and PDF

Work, labour, cancelled work, collections, dues, advances, customers, materials, statements and the personal vault have offline Cairo-font PDF output. Save uses Android's document picker. Open uses a read-only URI for a separate PDF viewer; share opens the Android share sheet. Successful external handoffs use a private temporary export directory, with stale files pruned on subsequent exports. Confirm that a viewer is installed on the device. Backups are not part of this phase.
