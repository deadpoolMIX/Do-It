import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:flutter/services.dart';

import 'platform.dart';
import 'store.dart';

const _androidBackup = MethodChannel('doit/backup');
const _interval = Duration(days: 7);

class Backups {
  Backups(this.store) {
    if (Platform.isAndroid) {
      _androidBackup.setMethodCallHandler((_) => exportIfDue());
      unawaited(_scheduleAndroid());
    } else {
      Timer.periodic(const Duration(hours: 1), (_) => unawaited(exportIfDue()));
    }
    unawaited(exportIfDue());
  }

  final TodoStore store;
  bool _writing = false;

  ObjectMap? get folder => store.setting<ObjectMap>('backupFolder');
  bool get automatic => store.setting<bool>('backupAutomatic') ?? true;

  Future<void> chooseFolder() async {
    final picked = await platform.invokeMapMethod<String, dynamic>(
      'chooseBackupFolder',
    );
    if (picked == null || picked['path'] == folder?['path']) return;
    store.saveSetting('backupSince', DateTime.now().toIso8601String());
    store.saveSetting('backupLastExport', null);
    store.saveSetting('backupError', null);
    store.saveSetting('backupFolder', picked);
    await _scheduleAndroid();
  }

  Future<void> setAutomatic(bool value) async {
    store.saveSetting('backupAutomatic', value);
    await _scheduleAndroid();
    if (value) await exportIfDue();
  }

  Future<void> _scheduleAndroid() async {
    if (Platform.isAndroid) {
      await _androidBackup.invokeMethod<void>(
        'schedule',
        automatic && folder != null,
      );
    }
  }

  Future<void> exportIfDue() async {
    if (!automatic || folder == null) return;
    final anchor = DateTime.tryParse(
      store.setting<String>('backupLastExport') ??
          store.setting<String>('backupSince') ??
          '',
    );
    if (anchor == null || DateTime.now().difference(anchor) < _interval) return;
    try {
      await export();
    } on Exception {
      // The settings page surfaces the failure. The next check retries it.
    }
  }

  Future<bool> export() async {
    final path = folder?['path'] as String?;
    if (path == null || _writing) return false;
    _writing = true;
    try {
      final now = DateTime.now();
      final stamp = now.toIso8601String().replaceAll(RegExp(r'[:.]'), '-');
      final name = 'DoIt-backup-$stamp.json';
      final content = store.exportBackup();
      if (Platform.isAndroid) {
        await _androidBackup.invokeMethod<void>('write', {
          'path': path,
          'name': name,
          'bytes': Uint8List.fromList(utf8.encode(content)),
        });
      } else {
        final target = File('$path${Platform.pathSeparator}$name');
        final temporary = File('${target.path}.tmp');
        await temporary.writeAsString(content, flush: true);
        await temporary.rename(target.path);
      }
      store.saveSetting('backupLastExport', now.toIso8601String());
      store.saveSetting('backupError', null);
      return true;
    } on Exception {
      store.saveSetting('backupError', '无法写入备份，请检查或重新选择文件夹');
      rethrow;
    } finally {
      _writing = false;
    }
  }
}
