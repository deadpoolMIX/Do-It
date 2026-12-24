import 'dart:io';
import 'dart:ui' show PointerDeviceKind;

import 'package:do_it/backup.dart';
import 'package:do_it/lan_sync.dart';
import 'package:do_it/main.dart';
import 'package:do_it/platform.dart';
import 'package:do_it/store.dart';
import 'package:do_it/theme.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';

class _TestBackups extends Fake implements Backups {
  @override
  Future<void> exportIfDue() async {}
}

Future<void> _openHome(WidgetTester tester, TodoStore store) async {
  debugDefaultTargetPlatformOverride = TargetPlatform.windows;
  addTearDown(() => debugDefaultTargetPlatformOverride = null);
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
}

void main() {
  testWidgets(
    'existing lists can be dragged into categories and back to the root',
    (tester) async {
      final store = TodoStore(':memory:');
      final source = store.addCategory('Existing list');
      store.addTask(source, const TodoDraft('Keep this task', []));
      final group = store.addGroup('Work');
      final other = store.addCategory('Work list', group: group);
      store.saveSetting('collapsedGroups', [group]);
      await _openHome(tester, store);

      Future<void> dragTo(Finder from, Finder to) async {
        final start = tester.getCenter(from);
        final target = tester.getCenter(to);
        final gesture = await tester.startGesture(
          start,
          kind: PointerDeviceKind.mouse,
        );
        for (var i = 1; i <= 5; i++) {
          await gesture.moveTo(start + (target - start) * (i / 5));
          await tester.pump();
        }
        await gesture.up();
        await tester.pumpAndSettle();
      }

      await dragTo(find.text('Existing list').first, find.text('Work'));
      expect(store.listsInGroup(group).map((item) => item.id), [other, source]);
      expect(find.text('Work list'), findsOneWidget);
      expect(store.tasks(source).single.title, 'Keep this task');

      await dragTo(find.text('Existing list').first, find.text('列表'));
      expect(store.groupOf(store.entry(source)!), isNull);
      expect(store.tasks(source).single.title, 'Keep this task');
    },
    skip: !Platform.isWindows,
  );

  testWidgets(
    'mouse right swipe on blank list space opens only auto-hide drawer mode',
    (tester) async {
      final store = TodoStore(':memory:');
      final list = store.addCategory('Test list');
      store.addTask(list, const TodoDraft('Task', []));
      store.saveSetting('side', false);
      store.saveSetting('mainAuto', true);
      store.saveSetting('mainBounds', {'docked': true});
      await _openHome(tester, store);

      Future<void> swipeBlank() async {
        final gesture = await tester.startGesture(
          const Offset(180, 400),
          kind: PointerDeviceKind.mouse,
        );
        await gesture.moveBy(const Offset(100, 0));
        await gesture.up();
        await tester.pumpAndSettle();
      }

      await swipeBlank();
      expect(store.setting<bool>('side'), isTrue);
      await tester.tap(find.byTooltip('收起列表栏'));
      await tester.pumpAndSettle();

      store.saveSetting('mainAuto', false);
      await tester.pumpAndSettle();
      await swipeBlank();
      expect(store.setting<bool>('side'), isFalse);

      store.saveSetting('mainAuto', true);
      store.saveSetting('mainBounds', {'docked': false});
      await tester.pumpAndSettle();
      await swipeBlank();
      expect(store.setting<bool>('side'), isFalse);
    },
    skip: !Platform.isWindows,
  );

  testWidgets('dragging a category header moves all its lists together', (
    tester,
  ) async {
    final store = TodoStore(':memory:');
    final group = store.addGroup('Work');
    final first = store.addCategory('List one', group: group);
    final second = store.addCategory('List two', group: group);
    final other = store.addGroup('Other');
    store.addCategory('Another list', group: other);
    await _openHome(tester, store);

    final groupLabel = find.text('Work');
    final gesture = await tester.startGesture(
      tester.getCenter(groupLabel),
      kind: PointerDeviceKind.mouse,
    );
    await gesture.moveBy(const Offset(0, 24));
    await tester.pumpAndSettle();
    for (var step = 0; step < 7; step++) {
      await gesture.moveBy(const Offset(0, 40));
      await tester.pumpAndSettle();
    }
    await gesture.up();
    await tester.pumpAndSettle();

    expect(store.navigationRoots.map((item) => item.id), [other, group]);
    expect(store.listsInGroup(group).map((item) => item.id), [first, second]);
  }, skip: !Platform.isWindows);

  testWidgets(
    'docked sidebar opens within the window and closes on list selection',
    (tester) async {
      final store = TodoStore(':memory:');
      store.addCategory('First list');
      final second = store.addCategory('Second list');
      store.saveSetting('side', false);
      store.saveSetting('mainBounds', {'docked': true});
      await _openHome(tester, store);

      final bar = find.byType(WindowBar);
      final initial = tester.getRect(bar);
      await tester.tap(find.byTooltip('展开列表栏'));
      await tester.pumpAndSettle();
      expect(tester.getRect(bar), initial);

      await tester.tap(find.text('Second list').hitTestable());
      await tester.pumpAndSettle();
      expect(store.setting<String>('category'), second);
      expect(store.setting<bool>('side'), isFalse);
      expect(tester.getRect(bar), initial);

      store.saveSetting('mainBounds', {'docked': false});
      await tester.pumpAndSettle();
      await tester.tap(find.byTooltip('展开列表栏'));
      await tester.pumpAndSettle();
      expect(tester.getRect(bar).left, greaterThan(initial.left));
    },
    skip: !Platform.isWindows,
  );
}
