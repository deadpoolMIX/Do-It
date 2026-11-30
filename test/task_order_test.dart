import 'package:do_it/store.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  test('新增待办排在当前清单首位，并保留已有待办的顺序', () {
    final store = TodoStore(':memory:');
    addTearDown(store.dispose);
    final category = store.addCategory('清单');
    final otherCategory = store.addCategory('另一张清单');
    store.addTask(otherCategory, const TodoDraft('其他待办', []));
    store.addTask(category, const TodoDraft('旧待办一', []));
    store.addTask(category, const TodoDraft('旧待办二', []));

    final tasks = store.pendingTasks(category);
    store.reorder(tasks, 1, 0);
    final existingOrder = tasks.map((task) => task.title).toList();

    store.addTask(category, const TodoDraft('新待办一', ['步骤一', '步骤二']));
    store.addTask(category, const TodoDraft('新待办二', []));

    final pending = store.pendingTasks(category);
    expect(pending.map((task) => task.title), [
      '新待办二',
      '新待办一',
      ...existingOrder,
    ]);
    expect(store.steps(pending[1].id).map((step) => step.title), [
      '步骤一',
      '步骤二',
    ]);
    expect(store.pendingTasks(otherCategory).single.title, '其他待办');
  });

  test('新增待办能排在排序值过小的同步待办之前', () {
    final store = TodoStore(':memory:');
    addTearDown(store.dispose);
    final category = store.addCategory('清单');
    store.addTask(category, const TodoDraft('旧待办', []));
    final existing = store.pendingTasks(category).single;
    final rank = existing.cells['rank']!;
    const peer = 'other-device';
    store.receive(peer, {
      'through': 1,
      'cells': [
        Cell(
          rank.id,
          rank.kind,
          rank.key,
          -1e100,
          rank.time + 1,
          peer,
        ).toWire(),
      ],
    });

    store.addTask(category, const TodoDraft('新待办', []));

    final pending = store.pendingTasks(category);
    expect(pending.map((task) => task.title), ['新待办', '旧待办']);
    expect(pending.first.rank, lessThan(pending.last.rank));
  });
}
