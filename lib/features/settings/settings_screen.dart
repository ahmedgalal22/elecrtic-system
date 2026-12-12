import 'dart:async';
import 'dart:io';

import 'package:file_picker/file_picker.dart';
import 'package:flutter/material.dart';
import 'package:flutter_local_notifications/flutter_local_notifications.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:local_auth/local_auth.dart';

import '../../core/database/app_repository.dart';
import '../../core/database/settings_store.dart';
import '../../core/utils/money.dart';
import '../../shared/form_helpers.dart';
import '../backup/backup_codec.dart';
import '../backup/backup_service.dart';
import '../security/lock_state.dart';
import '../security/pin_service.dart';

final backupServiceProvider = FutureProvider<BackupService>(
  (ref) async => BackupService(await ref.watch(databaseHandleProvider.future)),
);

final lastBackupProvider = FutureProvider<DateTime?>(
  (ref) async => (await ref.watch(backupServiceProvider.future)).lastBackupAt(),
);

final reminderDueProvider = FutureProvider<bool>(
  (ref) async => (await ref.watch(backupServiceProvider.future)).reminderDue(),
);

final settingsStoreProvider = FutureProvider<SettingsStore>(
  (ref) async => SettingsStore((await ref.watch(databaseProvider.future))),
);

final reminderEnabledProvider = FutureProvider<bool>(
  (ref) async =>
      (await ref.watch(settingsStoreProvider.future)).backupReminderEnabled(),
);

final pinConfiguredProvider = FutureProvider<bool>(
  (ref) async => ref.watch(pinServiceProvider).hasPin(),
);

final biometricEnabledProvider = FutureProvider<bool>(
  (ref) async => ref.watch(pinServiceProvider).biometricEnabled(),
);

String arabicDate(DateTime value) {
  final local = value.toLocal();
  return '${local.year}-${local.month.toString().padLeft(2, '0')}-'
      '${local.day.toString().padLeft(2, '0')} '
      '${local.hour.toString().padLeft(2, '0')}:'
      '${local.minute.toString().padLeft(2, '0')}';
}

/// Posts the reminder notification when the user already allowed notifications.
/// It never asks here; the permission is requested only when the reminder is
/// switched on, as §21 requires.
Future<void> postBackupReminderNotification() async {
  if (!Platform.isAndroid) return;
  try {
    final plugin = FlutterLocalNotificationsPlugin();
    await plugin.initialize(
      settings: const InitializationSettings(
        android: AndroidInitializationSettings('@mipmap/ic_launcher'),
      ),
    );
    final android = plugin
        .resolvePlatformSpecificImplementation<
          AndroidFlutterLocalNotificationsPlugin
        >();
    if (await android?.areNotificationsEnabled() != true) return;
    await plugin.show(
      id: 7,
      title: 'نسخة احتياطية',
      body: 'مر أكثر من 7 أيام دون نسخة احتياطية.',
      notificationDetails: const NotificationDetails(
        android: AndroidNotificationDetails(
          'backup-reminder',
          'تذكير النسخ الاحتياطي',
        ),
      ),
    );
  } on Object {
    // The in-app reminder is enough when notifications are unavailable.
  }
}

class BackupReminderBanner extends ConsumerStatefulWidget {
  const BackupReminderBanner({super.key});
  @override
  ConsumerState<BackupReminderBanner> createState() =>
      _BackupReminderBannerState();
}

class _BackupReminderBannerState extends ConsumerState<BackupReminderBanner> {
  bool notified = false;

  @override
  Widget build(BuildContext context) {
    final due = ref.watch(reminderDueProvider).value ?? false;
    if (due && !notified) {
      notified = true;
      unawaited(postBackupReminderNotification());
    }
    if (!due) return const SizedBox.shrink();
    final theme = Theme.of(context);
    return Card(
      key: const Key('backup-reminder'),
      color: theme.colorScheme.secondaryContainer,
      child: Padding(
        padding: const EdgeInsets.all(12),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Text(
              'مر أكثر من 7 أيام دون نسخة احتياطية.',
              style: theme.textTheme.titleSmall,
            ),
            const SizedBox(height: 4),
            Text(
              'أنشئ نسخة من الإعدادات لحفظ بياناتك خارج الهاتف.',
              style: theme.textTheme.bodySmall,
            ),
          ],
        ),
      ),
    );
  }
}

class SettingsScreen extends ConsumerStatefulWidget {
  const SettingsScreen({super.key});
  @override
  ConsumerState<SettingsScreen> createState() => _SettingsScreenState();
}

class _SettingsScreenState extends ConsumerState<SettingsScreen> {
  bool busy = false;
  String? notice;
  bool noticeIsError = false;

  BackupService get service => ref.read(backupServiceProvider).requireValue;

  void _report(String message, {bool error = false}) => setState(() {
    notice = message;
    noticeIsError = error;
  });

  Future<void> _backup() async {
    if (busy) return;
    setState(() => busy = true);
    try {
      final saved = await service.save();
      if (saved == null) {
        _report('لم يتم اختيار مكان لحفظ النسخة.');
      } else {
        _report('تم إنشاء النسخة الاحتياطية والتحقق منها.');
        ref.invalidate(lastBackupProvider);
        ref.invalidate(reminderDueProvider);
      }
    } on BackupException catch (error) {
      _report(error.message, error: true);
    } on Object {
      _report('تعذّر إنشاء النسخة الاحتياطية. لم تتغير بياناتك.', error: true);
    } finally {
      if (mounted) setState(() => busy = false);
    }
  }

  Future<void> _restore() async {
    if (busy) return;
    final picked = await FilePicker.pickFiles(
      type: FileType.custom,
      allowedExtensions: const ['zip'],
    );
    final path = picked.isEmpty ? null : picked.single.path;
    if (path == null) return;
    if (!mounted) return;
    if (!await confirmAction(
      context,
      title: 'استعادة نسخة احتياطية؟',
      message:
          'سيتم استبدال كل البيانات الحالية بمحتوى النسخة. '
          'لو كانت النسخة غير صالحة لن تُستبدل بياناتك.',
      action: 'استعادة',
    )) {
      return;
    }
    setState(() => busy = true);
    try {
      final bytes = await File(path).readAsBytes();
      final snapshot = await service.restore(bytes);
      ref.invalidate(databaseProvider);
      ref.invalidate(lastBackupProvider);
      ref.invalidate(reminderDueProvider);
      ref.invalidate(settingsStoreProvider);
      _report(
        'تمت الاستعادة والتحقق: ${snapshot.customers.length} عميل، '
        '${snapshot.jobs.length} عمل، ${snapshot.materials.length} خامة، '
        '${snapshot.payments.length} تحصيل، ${snapshot.vault.length} حركة خزنة.',
      );
    } on BackupException catch (error) {
      _report(error.message, error: true);
    } on Object {
      _report('تعذّرت الاستعادة. بقيت بياناتك السابقة كما هي.', error: true);
    } finally {
      if (mounted) setState(() => busy = false);
    }
  }

  Future<void> _toggleReminder(bool value) async {
    final store = await ref.read(settingsStoreProvider.future);
    await store.setBackupReminderEnabled(value);
    if (value) await _requestNotifications();
    ref.invalidate(reminderEnabledProvider);
    ref.invalidate(reminderDueProvider);
  }

  Future<void> _requestNotifications() async {
    if (!Platform.isAndroid) return;
    try {
      final plugin = FlutterLocalNotificationsPlugin();
      await plugin.initialize(
        settings: const InitializationSettings(
          android: AndroidInitializationSettings('@mipmap/ic_launcher'),
        ),
      );
      await plugin
          .resolvePlatformSpecificImplementation<
            AndroidFlutterLocalNotificationsPlugin
          >()
          ?.requestNotificationsPermission();
    } on Object {
      // The in-app reminder still works without the permission.
    }
  }

  Future<void> _setNumberFormat(NumberFormat format) async {
    final store = await ref.read(settingsStoreProvider.future);
    await store.setNumberFormat(format);
    ref.invalidate(numberFormatProvider);
  }

  Future<String?> _askPin({required String title, bool confirmField = true}) {
    final pin = TextEditingController();
    final again = TextEditingController();
    final form = GlobalKey<FormState>();
    return showDialog<String>(
      context: context,
      builder: (dialog) => AlertDialog(
        title: Text(title),
        content: Form(
          key: form,
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              TextFormField(
                key: const Key('pin-input'),
                controller: pin,
                obscureText: true,
                keyboardType: TextInputType.number,
                decoration: const InputDecoration(labelText: 'الرقم السري'),
                validator: (value) =>
                    RegExp(
                      '^[0-9]{$pinMinimumLength,$pinMaximumLength}\$',
                    ).hasMatch(latinDigits(value ?? ''))
                    ? null
                    : 'من 4 إلى 6 أرقام',
              ),
              if (confirmField)
                TextFormField(
                  key: const Key('pin-confirm'),
                  controller: again,
                  obscureText: true,
                  keyboardType: TextInputType.number,
                  decoration: const InputDecoration(labelText: 'تأكيد الرقم'),
                  validator: (value) =>
                      value == pin.text ? null : 'الرقمان غير متطابقين',
                ),
            ],
          ),
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(dialog),
            child: const Text('إلغاء'),
          ),
          FilledButton(
            onPressed: () {
              if (form.currentState?.validate() ?? false) {
                Navigator.pop(dialog, pin.text);
              }
            },
            child: const Text('حفظ'),
          ),
        ],
      ),
    );
  }

  Future<bool> _verifyCurrentPin() async {
    final value = await _askPin(
      title: 'الرقم السري الحالي',
      confirmField: false,
    );
    if (value == null) return false;
    final result = await ref.read(pinServiceProvider).verify(value);
    if (!result.ok) {
      _report(
        result.failure == PinFailure.blocked
            ? 'محاولات كثيرة. حاول لاحقًا.'
            : 'الرقم السري غير صحيح.',
        error: true,
      );
      return false;
    }
    return true;
  }

  Future<void> _setPin() async {
    final value = await _askPin(title: 'إعداد رقم سري');
    if (value == null) return;
    await ref.read(pinServiceProvider).setPin(value);
    ref.invalidate(pinConfiguredProvider);
    _report('تم إعداد الرقم السري. سيُطلب عند كل فتح للتطبيق.');
  }

  Future<void> _changePin() async {
    if (!await _verifyCurrentPin()) return;
    final value = await _askPin(title: 'الرقم السري الجديد');
    if (value == null) return;
    await ref.read(pinServiceProvider).setPin(value);
    ref.invalidate(pinConfiguredProvider);
    _report('تم تغيير الرقم السري.');
  }

  Future<void> _removePin() async {
    if (!await _verifyCurrentPin()) return;
    if (!mounted) return;
    if (!await confirmAction(
      context,
      title: 'إزالة الرقم السري؟',
      message: 'لن يُطلب الرقم السري عند فتح التطبيق.',
      action: 'إزالة',
    )) {
      return;
    }
    await ref.read(pinServiceProvider).removePin();
    ref.invalidate(pinConfiguredProvider);
    ref.invalidate(biometricEnabledProvider);
    _report('تم إزالة الرقم السري.');
  }

  Future<void> _toggleBiometric(bool value) async {
    if (value) {
      final auth = LocalAuthentication();
      try {
        final available = await auth.canCheckBiometrics;
        if (!available) {
          _report(
            'لا توجد بصمة مسجلة على الجهاز. يظل الرقم السري متاحًا.',
            error: true,
          );
        }
      } on Object {
        // Reported by the lock screen when the prompt fails.
      }
    }
    await ref.read(pinServiceProvider).setBiometricEnabled(value);
    ref.invalidate(biometricEnabledProvider);
  }

  @override
  Widget build(BuildContext context) {
    final lastBackup = ref.watch(lastBackupProvider);
    final reminder = ref.watch(reminderEnabledProvider).value ?? false;
    final format = ref.watch(numberFormatProvider).value ?? NumberFormat.latin;
    final pinConfigured = ref.watch(pinConfiguredProvider).value ?? false;
    final biometric = ref.watch(biometricEnabledProvider).value ?? false;
    return Scaffold(
      appBar: AppBar(title: const Text('الإعدادات')),
      body: AbsorbPointer(
        absorbing: busy,
        child: ListView(
          padding: const EdgeInsets.all(16),
          children: [
            if (busy) const LinearProgressIndicator(),
            if (notice case final text?)
              Padding(
                padding: const EdgeInsets.only(bottom: 12),
                child: Text(
                  text,
                  style: TextStyle(
                    color: noticeIsError
                        ? Theme.of(context).colorScheme.error
                        : Theme.of(context).colorScheme.primary,
                  ),
                ),
              ),
            Card(
              child: Column(
                children: [
                  ListTile(
                    leading: const Icon(Icons.backup_outlined),
                    title: const Text('النسخة الاحتياطية'),
                    subtitle: Text(switch (lastBackup.value) {
                      final DateTime value => 'آخر نسخة: ${arabicDate(value)}',
                      _ => 'لم يتم إنشاء نسخة احتياطية بعد',
                    }, key: const Key('last-backup')),
                  ),
                  SwitchListTile(
                    key: const Key('reminder-switch'),
                    value: reminder,
                    onChanged: busy ? null : _toggleReminder,
                    title: const Text('تذكير عند مرور 7 أيام'),
                    subtitle: const Text('يظهر تذكير داخل التطبيق عند فتحه.'),
                  ),
                  Padding(
                    padding: const EdgeInsets.fromLTRB(16, 0, 16, 12),
                    child: Row(
                      children: [
                        Expanded(
                          child: FilledButton.icon(
                            key: const Key('create-backup'),
                            onPressed: busy ? null : _backup,
                            icon: const Icon(Icons.save_alt),
                            label: const Text('إنشاء نسخة'),
                          ),
                        ),
                        const SizedBox(width: 12),
                        Expanded(
                          child: OutlinedButton.icon(
                            key: const Key('restore-backup'),
                            onPressed: busy ? null : _restore,
                            icon: const Icon(Icons.restore),
                            label: const Text('استعادة'),
                          ),
                        ),
                      ],
                    ),
                  ),
                ],
              ),
            ),
            const SizedBox(height: 12),
            Card(
              child: Column(
                children: [
                  ListTile(
                    leading: const Icon(Icons.lock_outline),
                    title: const Text('قفل التطبيق'),
                    subtitle: Text(
                      pinConfigured
                          ? 'رقم سري مفعّل'
                          : 'لا يوجد رقم سري. التطبيق مفتوح عند التشغيل.',
                    ),
                  ),
                  Padding(
                    padding: const EdgeInsets.fromLTRB(16, 0, 16, 12),
                    child: Wrap(
                      spacing: 8,
                      runSpacing: 8,
                      children: [
                        FilledButton.tonalIcon(
                          key: const Key('set-pin'),
                          onPressed: busy
                              ? null
                              : (pinConfigured ? _changePin : _setPin),
                          icon: const Icon(Icons.pin_outlined),
                          label: Text(
                            pinConfigured
                                ? 'تغيير الرقم السري'
                                : 'إعداد رقم سري',
                          ),
                        ),
                        if (pinConfigured)
                          OutlinedButton.icon(
                            key: const Key('remove-pin'),
                            onPressed: busy ? null : _removePin,
                            icon: const Icon(Icons.lock_open),
                            label: const Text('إزالة الرقم السري'),
                          ),
                      ],
                    ),
                  ),
                  if (pinConfigured)
                    SwitchListTile(
                      key: const Key('biometric-switch'),
                      value: biometric,
                      onChanged: busy ? null : _toggleBiometric,
                      title: const Text('فتح بالبصمة'),
                      subtitle: const Text(
                        'البصمة تفتح التطبيق فقط ولا تشفّر البيانات.',
                      ),
                    ),
                ],
              ),
            ),
            const SizedBox(height: 12),
            Card(
              child: Column(
                children: [
                  ListTile(
                    leading: const Icon(Icons.pin_outlined),
                    title: const Text('تنسيق الأرقام'),
                    subtitle: Text(
                      format == NumberFormat.arabic
                          ? 'أرقام عربية ١٢٣'
                          : 'أرقام لاتينية 123',
                    ),
                  ),
                  RadioGroup<NumberFormat>(
                    groupValue: format,
                    onChanged: (value) {
                      if (value != null) _setNumberFormat(value);
                    },
                    child: const Column(
                      children: [
                        RadioListTile<NumberFormat>(
                          value: NumberFormat.latin,
                          title: Text('لاتينية'),
                        ),
                        RadioListTile<NumberFormat>(
                          value: NumberFormat.arabic,
                          title: Text('عربية'),
                        ),
                      ],
                    ),
                  ),
                ],
              ),
            ),
          ],
        ),
      ),
    );
  }
}
