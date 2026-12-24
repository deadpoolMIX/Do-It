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
  testWidgets('完成提示可以撤销，并在设定时间后自动关闭', (tester) async {
    final store = TodoStore(':memory:');
    final category = store.addCategory('清单');
    store.addTask(category, const TodoDraft('测试待办', []));
    store.saveSetting('bell', false);
    final sync = LanSync(store);
    final appearance = ValueNotifier<TodoAppearance>((
      accent: TodoAccent.grass,
      mode: ThemeMode.light,
    ));
    final messenger = tester.binding.defaultBinaryMessenger;
    messenger.setMockMethodCallHandler(platform, (_) async => null);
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

    final complete = find.byTooltip('完成待办');
    await tester.tap(complete);
    await tester.pumpAndSettle();
    await tester.tap(find.text('撤销'));
    await tester.pumpAndSettle();
    expect(complete, findsOneWidget);

    await tester.tap(complete);
    await tester.pumpAndSettle();
    final snackBar = tester.widget<SnackBar>(find.byType(SnackBar));
    expect(snackBar.duration, const Duration(milliseconds: 1500));
    await tester.pump(const Duration(seconds: 1));
    expect(find.text('待办已完成'), findsOneWidget);
    expect(find.text('撤销'), findsOneWidget);

    await tester.pump(const Duration(milliseconds: 500));
    await tester.pumpAndSettle();
    expect(find.text('待办已完成'), findsNothing);
    expect(find.text('撤销'), findsNothing);
  });
}
