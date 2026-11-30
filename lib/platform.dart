import 'dart:convert';

import 'package:flutter/services.dart';

import 'store.dart';

const platform = MethodChannel('doit/platform');
const defaultBellVolume = 0.4;
const bellPresets = <ObjectMap>[
  {'name': '内置出餐铃'},
  {'name': '清脆双音', 'preset': 'bright'},
  {'name': '柔和单音', 'preset': 'soft'},
];

double bellVolume(TodoStore store) =>
    (store.setting<num>('bellVolume') ?? defaultBellVolume).toDouble();

Future<ObjectMap?> pickBell() async =>
    platform.invokeMapMethod<String, dynamic>('chooseBell');

Future<String?> importBackupFile() async {
  final bytes = await platform.invokeMethod<Uint8List>('backupFile');
  return bytes == null ? null : utf8.decode(bytes);
}

Future<void> playBell(TodoStore store, {ObjectMap? audio}) {
  final selected = audio ?? store.setting<ObjectMap>('bellAudio');
  return platform.invokeMethod<void>('bell', {
    'volume': bellVolume(store),
    'path': selected?['path'],
    'preset': selected?['preset'],
  });
}

Future<void> playTaskBell(TodoStore store) async {
  if (store.setting<bool>('bell') == false) return;
  try {
    await playBell(store);
  } on PlatformException {
    await platform.invokeMethod<void>('bell', {'volume': bellVolume(store)});
  }
}
