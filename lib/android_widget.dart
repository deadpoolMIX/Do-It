import 'dart:async';
import 'dart:convert';

import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';

import 'lan_sync.dart';
import 'store.dart';
import 'theme.dart';

const androidWidget = MethodChannel('doit/widget');
const _widgetAdd = MethodChannel('doit/widget_add');

ValueNotifier<bool> connectAndroidWidget(
  TodoStore store,
  LanSync sync,
  ValueNotifier<TodoAppearance> appearance,
) {
  final add = ValueNotifier(false);
  _widgetAdd.setMethodCallHandler((_) async => add.value = true);

  String? lastSnapshot;
  void publish() {
    final selected = store.entry(store.setting<String>('category') ?? '');
    final category = selected?.visible == true
        ? selected
        : store.categories.firstOrNull;
    final snapshot = jsonEncode({
      'version': 3,
      'category': category?.title,
      'mode': appearance.value.mode.name,
      'color': appearance.value.accent.ink.toARGB32().toSigned(32),
      'darkColor': appearance.value.accent.swatch.toARGB32().toSigned(32),
      'tasks': [
        if (category != null)
          for (final task in store.pendingTasks(category.id))
            {'id': task.id, 'title': task.title},
      ],
    });
    if (snapshot == lastSnapshot) return;
    lastSnapshot = snapshot;
    unawaited(androidWidget.invokeMethod<void>('updateWidget', snapshot));
  }

  store.addListener(publish);
  appearance.addListener(publish);
  publish();
  androidWidget.setMethodCallHandler((_) async {
    publish();
    if (!sync.paired) return '待办已刷新，尚未配对电脑';
    if (sync.connecting) {
      await _waitWhile(sync, () => sync.connecting);
      if (!sync.connected) return sync.error ?? '未连接到电脑';
    }
    await sync.refresh();
    await _waitWhile(sync, () => sync.busy);
    return sync.error ?? (sync.connected ? '待办已刷新' : '未连接到电脑');
  });
  return add;
}

Future<void> _waitWhile(LanSync sync, bool Function() waiting) async {
  if (!waiting()) return;
  final done = Completer<void>();
  void check() {
    if (waiting()) return;
    sync.removeListener(check);
    done.complete();
  }

  sync.addListener(check);
  await done.future;
}
