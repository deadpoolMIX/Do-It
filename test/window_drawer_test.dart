import 'dart:io';

import 'package:do_it/backup.dart';
import 'package:do_it/lan_sync.dart';
import 'package:do_it/main.dart';
import 'package:do_it/platform.dart';
import 'package:do_it/store.dart';
import 'package:do_it/theme.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';

class _TestBackups extends Fake implements Backups {
  @override
  Future<void> exportIfDue() async {}
}

void main() {
  testWidgets('任务详情允许抽屉收起，重新展开时保留备注草稿', (tester) async {
    final store = TodoStore(':memory:');
    final category = store.addCategory('清单');
    store.addTask(category, const TodoDraft('测试待办', []));
    store.saveSetting('mainAuto', true);
    final sync = LanSync(store);
    final appearance = ValueNotifier<TodoAppearance>((
      accent: TodoAccent.grass,
      mode: ThemeMode.light,
    ));
    final messenger = tester.binding.defaultBinaryMessenger;
    var drawerHeld = false;
    messenger.setMockMethodCallHandler(platform, (call) async {
      if (call.method == 'hold') drawerHeld = call.arguments as bool;
      return null;
    });
    addTearDown(() {
      messenger.setMockMethodCallHandler(platform, null);
      appearance.dispose();
      sync.dispose();
      store.dispose();
    });

    await tester.pumpWidget(
      DoItTheme(
        appearance: appearance,
        home: Home(
          store: store,
          sync: sync,
          backups: _TestBackups(),
          appearance: appearance,
        ),
      ),
    );
    await tester.pumpAndSettle();
    await tester.tap(find.bySemanticsLabel('打开待办详情'));
    await tester.pumpAndSettle();
    expect(find.text('待办详情'), findsOneWidget);

    final note = find.widgetWithText(TextFormField, '备注');
    await tester.enterText(note, '保留的草稿');
    expect(drawerHeld, isFalse);

    tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.inactive);
    tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.hidden);
    await tester.pump();
    tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.inactive);
    tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.resumed);
    await tester.pumpAndSettle();
    expect(find.text('待办详情'), findsOneWidget);
    expect(find.text('保留的草稿'), findsOneWidget);

    await tester.tap(find.byTooltip('关闭详情'));
    await tester.pumpAndSettle();
    expect(store.tasks(category).single.note, '保留的草稿');
  }, skip: !Platform.isWindows);
}
