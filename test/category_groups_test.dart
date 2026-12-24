import 'package:do_it/store.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  test(
    'dropping beside a list preserves its destination category and order',
    () {
      final store = TodoStore(':memory:');
      addTearDown(store.dispose);
      final group = store.addGroup('Work');
      final first = store.addCategory('First', group: group);
      final second = store.addCategory('Second', group: group);
      final existing = store.addCategory('Existing');
      store.moveList(
        store.entry(existing)!,
        group,
        beside: first,
        after: false,
      );
      expect(store.listsInGroup(group).map((item) => item.id), [
        existing,
        first,
        second,
      ]);
      store.moveList(store.entry(existing)!, group, beside: second);
      expect(store.listsInGroup(group).map((item) => item.id), [
        first,
        second,
        existing,
      ]);
    },
  );
  test('lists can move between categories without losing tasks', () {
    final store = TodoStore(':memory:');
    addTearDown(store.dispose);
    final existing = store.addCategory('Existing list');
    store.addTask(existing, const TodoDraft('Task', ['Step']));
    final first = store.addGroup('First');
    final second = store.addGroup('Second');
    final added = store.addCategory('New list', group: first);

    store.moveList(store.entry(existing)!, first);
    expect(store.listsInGroup(first).map((item) => item.id), [added, existing]);
    store.moveList(store.entry(existing)!, second);
    expect(store.listsInGroup(second).single.id, existing);
    expect(store.tasks(existing).single.title, 'Task');
    store.removeGroup(store.entry(second)!);
    expect(store.groupOf(store.entry(existing)!), isNull);
    expect(store.navigationRoots.map((item) => item.id), [first, existing]);
    expect(store.tasks(existing).single.title, 'Task');
  });

  test('category membership and order are preserved by backup and sync', () {
    final store = TodoStore(':memory:');
    final restored = TodoStore(':memory:');
    final peer = TodoStore(':memory:');
    addTearDown(store.dispose);
    addTearDown(restored.dispose);
    addTearDown(peer.dispose);
    final group = store.addGroup('Category');
    final first = store.addCategory('First', group: group);
    final second = store.addCategory('Second', group: group);
    store.reorder(store.listsInGroup(group), 1, 0);
    store.addTask(first, const TodoDraft('Task', []));
    restored.importBackup(TodoBackup.decode(store.exportBackup()));
    peer.receive(store.device, store.changesAfter(0));

    for (final target in [restored, peer]) {
      expect(target.groups.single.id, group);
      expect(target.listsInGroup(group).map((item) => item.id), [
        second,
        first,
      ]);
      expect(target.tasks(first).single.title, 'Task');
    }
  });
}
