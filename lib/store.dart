import 'dart:convert';
import 'dart:math';

import 'package:flutter/foundation.dart';
import 'package:sqlite3/sqlite3.dart';

String randomKey([int bytes = 16]) {
  final random = Random.secure();
  return List.generate(
    bytes,
    (_) => random.nextInt(256).toRadixString(16).padLeft(2, '0'),
  ).join();
}

typedef ObjectMap = Map<String, dynamic>;

class Entry {
  Entry(this.id, this.kind, this.cells);

  final String id;
  final String kind;
  final Map<String, Cell> cells;

  T? value<T>(String key) => cells[key]?.value as T?;
  String get title => value<String>('title') ?? '';
  String get note => value<String>('note') ?? '';
  String? get parent => value<String>('parent');
  double get rank => (value<num>('rank') ?? 0).toDouble();
  bool get done => value<bool>('done') ?? false;

  bool get visible {
    final life = cells['life'];
    if (life == null || title.isEmpty) return false;
    if (life.value == true) return true;
    return ['title', 'parent', 'activity', 'done'].any((key) {
      final edit = cells[key];
      return edit != null && edit.compareVersion(life) > 0;
    });
  }

  ObjectMap toView() => {'id': id, 'title': title, 'done': done};
}

class Cell {
  const Cell(this.id, this.kind, this.key, this.value, this.time, this.author);

  final String id;
  final String kind;
  final String key;
  final Object? value;
  final int time;
  final String author;

  int compareVersion(Cell other) {
    final comparison = time.compareTo(other.time);
    return comparison == 0 ? author.compareTo(other.author) : comparison;
  }

  factory Cell.fromRow(Row row) => Cell(
    row['id'],
    row['kind'],
    row['field'],
    jsonDecode(row['value']),
    row['time'],
    row['author'],
  );

  factory Cell.fromWire(List<dynamic> wire) =>
      Cell(wire[0], wire[1], wire[2], wire[3], wire[4], wire[5]);

  List<Object?> toWire() => [id, kind, key, value, time, author];
}

class TodoDraft {
  const TodoDraft(this.title, this.steps);
  final String title;
  final List<String> steps;
}

typedef _BackupRow = ({String id, String kind, ObjectMap fields});

class TodoBackup {
  TodoBackup._(this._rows, this.categoryCount, this.taskCount, this.groupCount);

  final List<_BackupRow> _rows;
  final int categoryCount;
  final int taskCount;
  final int groupCount;

  factory TodoBackup.decode(String json) {
    final data = jsonDecode(
      json.startsWith('\uFEFF') ? json.substring(1) : json,
    );
    if (data case {
      'format': 'do-it-backup',
      'version': 1,
      'categories': final List categories,
    }) {
      final rows = <_BackupRow>[];
      final ids = <String>{};
      final groupIds = <String>{};
      var taskCount = 0;

      _BackupRow row(Map raw, String kind, [String? parent]) {
        if (raw
            case {
              'id': final String id,
              'title': final String title,
              'rank': final num rank,
            }
            when id.isNotEmpty &&
                title.trim().isNotEmpty &&
                rank.isFinite &&
                ids.add(id)) {
          return (
            id: id,
            kind: kind,
            fields: {
              'title': title,
              'life': true,
              'rank': rank,
              if (parent != null) 'parent': parent,
            },
          );
        }
        throw const FormatException('Invalid or duplicate backup entry');
      }

      final groups = data['groups'] ?? const [];
      if (groups is! List) throw const FormatException('Invalid backup groups');
      for (final group in groups) {
        if (group is! Map) throw const FormatException('Invalid backup group');
        final item = row(group, 'group');
        groupIds.add(item.id);
        rows.add(item);
      }

      for (final category in categories) {
        if (category case {'tasks': final List tasks}) {
          final list = row(category as Map, 'category');
          final group = category['group'];
          if (group != null &&
              (group is! String || !groupIds.contains(group))) {
            throw const FormatException('Invalid backup list group');
          }
          list.fields['group'] = group;
          rows.add(list);
          for (final task in tasks) {
            if (task case {
              'done': final bool done,
              'note': final String note,
              'steps': final List steps,
            }) {
              final item = row(task as Map, 'task', list.id);
              for (final step in steps) {
                if (step case {'done': final bool checked}) {
                  final subtask = row(step as Map, 'step', item.id);
                  subtask.fields['done'] = checked;
                  rows.add(subtask);
                } else {
                  throw const FormatException('Invalid backup step');
                }
              }
              // Write task completion after its steps so sync preserves the
              // state of a task restored after all steps were checked.
              item.fields.addAll({'done': done, 'note': note});
              rows.add(item);
              taskCount++;
            } else {
              throw const FormatException('Invalid backup task');
            }
          }
        } else {
          throw const FormatException('Invalid backup category');
        }
      }
      return TodoBackup._(rows, categories.length, taskCount, groupIds.length);
    }
    throw const FormatException('Unsupported backup format');
  }
}

class TodoStore extends ChangeNotifier {
  TodoStore(String path) : _db = sqlite3.open(path) {
    _db.execute('''
      PRAGMA journal_mode = WAL;
      CREATE TABLE IF NOT EXISTS settings (
        key TEXT PRIMARY KEY, value TEXT NOT NULL
      );
      CREATE TABLE IF NOT EXISTS cells (
        id TEXT NOT NULL, kind TEXT NOT NULL, field TEXT NOT NULL,
        value TEXT NOT NULL, time INTEGER NOT NULL, author TEXT NOT NULL,
        revision INTEGER NOT NULL, PRIMARY KEY(id, field)
      );
      CREATE INDEX IF NOT EXISTS cells_revision ON cells(revision);
    ''');
    device = setting<String>('device') ?? randomKey();
    _putSetting('device', device);
    final counters = _db
        .select(
          'SELECT COALESCE(MAX(time), 0) AS time, COALESCE(MAX(revision), 0) AS revision FROM cells',
        )
        .single;
    _time = counters['time'];
    _revision = counters['revision'];
    _load();
  }

  final Database _db;
  late final String device;
  late int _time;
  late int _revision;
  final _entries = <String, Entry>{};
  final _settings = <String, Object?>{};

  T? setting<T>(String key) {
    if (!_settings.containsKey(key)) {
      final rows = _db.select('SELECT value FROM settings WHERE key = ?', [
        key,
      ]);
      _settings[key] = rows.isEmpty ? null : jsonDecode(rows.single['value']);
    }
    return _settings[key] as T?;
  }

  void _putSetting(String key, Object? value) {
    _db.execute('INSERT OR REPLACE INTO settings VALUES (?, ?)', [
      key,
      jsonEncode(value),
    ]);
    _settings[key] = value;
  }

  void saveSetting(String key, Object? value) {
    _putSetting(key, value);
    notifyListeners();
  }

  void _load() {
    _entries.clear();
    for (final row in _db.select('SELECT * FROM cells')) {
      final cell = Cell.fromRow(row);
      _entries
              .putIfAbsent(cell.id, () => Entry(cell.id, cell.kind, {}))
              .cells[cell.key] =
          cell;
    }
  }

  Entry? entry(String id) => _entries[id];

  List<Entry> children(String kind, [String? parent]) {
    return _entries.values.where((item) {
      return item.kind == kind && item.parent == parent && item.visible;
    }).toList()..sort((a, b) {
      final rank = a.rank.compareTo(b.rank);
      return rank == 0 ? a.id.compareTo(b.id) : rank;
    });
  }

  List<Entry> get groups => children('group');

  String? groupOf(Entry list) {
    final group = entry(list.value<String>('group') ?? '');
    return group?.kind == 'group' && group!.visible ? group.id : null;
  }

  List<Entry> listsInGroup(String? group) =>
      children('category').where((list) => groupOf(list) == group).toList();

  List<Entry> get navigationRoots =>
      [...listsInGroup(null), ...groups]..sort((a, b) {
        final rank = a.rank.compareTo(b.rank);
        return rank == 0 ? a.id.compareTo(b.id) : rank;
      });

  List<Entry> get categories => [
    for (final item in navigationRoots)
      if (item.kind == 'group') ...listsInGroup(item.id) else item,
  ];
  List<Entry> tasks(String category) => children('task', category);
  List<Entry> pendingTasks(String category) =>
      tasks(category).where((task) => !task.done).toList();
  List<Entry> steps(String task) => children('step', task);

  bool _isVisibleTask(Entry? task) =>
      task != null &&
      task.kind == 'task' &&
      task.visible &&
      _entries[task.parent]?.visible == true;

  bool isActiveTask(Entry? task) => _isVisibleTask(task) && !task!.done;

  void _transaction(VoidCallback run) {
    _db.execute('BEGIN IMMEDIATE');
    try {
      run();
      _db.execute('COMMIT');
    } catch (_) {
      _db.execute('ROLLBACK');
      _load();
      rethrow;
    }
    notifyListeners();
  }

  int _nextTime() =>
      _time = max(DateTime.now().microsecondsSinceEpoch, _time + 1);

  void _write(Cell cell) {
    final existing = _entries[cell.id]?.cells[cell.key];
    if (existing != null && cell.compareVersion(existing) <= 0) return;
    _db.execute('INSERT OR REPLACE INTO cells VALUES (?, ?, ?, ?, ?, ?, ?)', [
      cell.id,
      cell.kind,
      cell.key,
      jsonEncode(cell.value),
      cell.time,
      cell.author,
      ++_revision,
    ]);
    _entries
            .putIfAbsent(cell.id, () => Entry(cell.id, cell.kind, {}))
            .cells[cell.key] =
        cell;
    _time = max(_time, cell.time);
  }

  void _edit(String id, String kind, ObjectMap values) {
    final time = _nextTime();
    for (final field in values.entries) {
      _write(Cell(id, kind, field.key, field.value, time, device));
    }
  }

  void _change(Entry entry, ObjectMap values) =>
      _edit(entry.id, entry.kind, values);

  double _nextRank(List<Entry> items) =>
      items.isEmpty ? 0 : items.last.rank + 1024;

  String addCategory(String title, {String? group}) {
    if (group != null && !groups.any((item) => item.id == group)) group = null;
    final id = randomKey();
    _transaction(
      () => _edit(id, 'category', {
        'title': title,
        'life': true,
        'rank': _nextRank(
          group == null ? navigationRoots : listsInGroup(group),
        ),
        'group': ?group,
      }),
    );
    return id;
  }

  String addGroup(String title) {
    final id = randomKey();
    _transaction(
      () => _edit(id, 'group', {
        'title': title,
        'life': true,
        'rank': _nextRank(navigationRoots),
      }),
    );
    return id;
  }

  void moveList(
    Entry list,
    String? group, {
    String? beside,
    bool after = true,
  }) {
    if (list.kind != 'category' || !list.visible || beside == list.id) return;
    if (group != null && !groups.any((item) => item.id == group)) return;
    final siblings = group == null ? navigationRoots : listsInGroup(group);
    final unchangedGroup = groupOf(list) == group;
    if (unchangedGroup && beside == null) return;
    final previousIndex = siblings.indexWhere((item) => item.id == list.id);
    if (previousIndex != -1) siblings.removeAt(previousIndex);
    final neighbor = beside == null
        ? -1
        : siblings.indexWhere((item) => item.id == beside);
    if (beside != null && neighbor == -1) return;
    final index = neighbor == -1 ? siblings.length : neighbor + (after ? 1 : 0);
    if (unchangedGroup && index == previousIndex) return;
    siblings.insert(index, list);
    _saveOrder(siblings, index, unchangedGroup ? const {} : {'group': group});
  }

  void removeGroup(Entry group) {
    if (group.kind != 'group' || !group.visible) return;
    var rank = _nextRank(navigationRoots);
    _transaction(() {
      for (final list in listsInGroup(group.id)) {
        _change(list, {'group': null, 'rank': rank});
        rank += 1024;
      }
      _change(group, {'life': false});
    });
  }

  void rename(Entry entry, String title) {
    if (entry.title == title) return;
    _transaction(() {
      _change(entry, {'title': title});
      if (entry.kind == 'step') _touchTask(entry.parent!);
    });
  }

  void saveNote(String id, String note) {
    final task = entry(id);
    if (!_isVisibleTask(task)) return;
    final content = note.trim().isEmpty ? '' : note;
    if (task!.note == content) return;
    _transaction(() => _change(task, {'note': content}));
  }

  void removeCategory(Entry category) {
    _transaction(() => _change(category, {'life': false}));
  }

  void addTask(String category, TodoDraft draft) {
    final id = randomKey();
    _transaction(() {
      final existing = tasks(category);
      final firstRank = existing.firstOrNull?.rank;
      var rank = firstRank == null ? 0.0 : firstRank - 1024;
      if (rank == firstRank) {
        // A large imported rank can round back to itself when shifted.
        for (final (index, task) in existing.indexed) {
          _change(task, {'rank': (index + 1) * 1024.0});
        }
        rank = 0;
      }
      _edit(id, 'task', {
        'title': draft.title,
        'life': true,
        'parent': category,
        'rank': rank,
      });
      for (final (index, title) in draft.steps.indexed) {
        _newStep(id, title, index * 1024.0);
      }
    });
  }

  void moveTasks(Iterable<Entry> selection, String category) {
    if (entry(category)?.visible != true) return;
    final moving = selection
        .where((task) => _isVisibleTask(task) && task.parent != category)
        .toList();
    if (moving.isEmpty) return;
    var rank = _nextRank(tasks(category));
    _transaction(() {
      for (final task in moving) {
        _change(task, {'parent': category, 'rank': rank});
        rank += 1024;
      }
    });
  }

  void _newStep(String task, String title, double rank) {
    _edit(randomKey(), 'step', {
      'title': title,
      'life': true,
      'parent': task,
      'rank': rank,
      'done': false,
    });
  }

  void _touchTask(String id) => _edit(id, 'task', {'activity': true});

  void addStep(Entry task, String title) {
    _transaction(() {
      _newStep(task.id, title, _nextRank(steps(task.id)));
      _touchTask(task.id);
    });
  }

  void removeStep(Entry step) {
    _transaction(() {
      _change(step, {'life': false});
      _touchTask(step.parent!);
    });
  }

  VoidCallback? toggleStep(Entry step, bool done) {
    final task = entry(step.parent!);
    if (!isActiveTask(task) || !step.visible || step.done == done) return null;
    var completed = false;
    _transaction(() {
      _change(step, {'done': done});
      _touchTask(task!.id);
      if (done && steps(task.id).every((item) => item.done)) {
        _change(task, {'done': true});
        completed = true;
      }
    });
    if (!completed) return null;
    return () => _transaction(() {
      _change(step, {'done': false});
      _change(task!, {'done': false});
    });
  }

  VoidCallback? completeTask(Entry task) {
    if (!isActiveTask(task)) return null;
    _transaction(() => _change(task, {'done': true}));
    return () => restoreTask(task);
  }

  void restoreTask(Entry task) {
    if (!_isVisibleTask(task) || !task.done) return;
    _transaction(() => _change(task, {'done': false}));
  }

  VoidCallback? removeTask(Entry task) {
    if (!_isVisibleTask(task)) return null;
    _transaction(() => _change(task, {'life': false}));
    return () => _transaction(() => _change(task, {'life': true}));
  }

  void reorder(List<Entry> items, int oldIndex, int newIndex) {
    if (newIndex == oldIndex) return;
    final moved = items.removeAt(oldIndex);
    items.insert(newIndex, moved);
    _saveOrder(items, newIndex, const {});
  }

  void _saveOrder(List<Entry> items, int newIndex, ObjectMap changes) {
    final moved = items[newIndex];
    final before = newIndex == 0 ? null : items[newIndex - 1].rank;
    final after = newIndex == items.length - 1
        ? null
        : items[newIndex + 1].rank;
    final rank = before == null
        ? (after == null ? 0.0 : after - 1024)
        : after == null
        ? before + 1024
        : (before + after) / 2;
    _transaction(() {
      if (!rank.isFinite || rank == before || rank == after) {
        for (final (index, item) in items.indexed) {
          _change(item, {
            if (index == newIndex) ...changes,
            'rank': index * 1024.0,
          });
        }
      } else {
        _change(moved, {...changes, 'rank': rank});
      }
    });
  }

  List<String> get pinned =>
      (setting<List<dynamic>>('pinned') ?? []).cast<String>();

  void pin(Iterable<String> ids) =>
      saveSetting('pinned', {...pinned, ...ids}.toList());

  void unpin(String id) =>
      saveSetting('pinned', pinned.where((item) => item != id).toList());

  void reorderPinned(List<String> visible, int oldIndex, int newIndex) {
    visible.insert(newIndex, visible.removeAt(oldIndex));
    final ordered = visible.iterator;
    saveSetting(
      'pinned',
      pinned.map((id) {
        if (!visible.contains(id)) return id;
        ordered.moveNext();
        return ordered.current;
      }).toList(),
    );
  }

  String exportBackup() {
    ObjectMap item(Entry entry) => {
      'id': entry.id,
      'title': entry.title,
      'rank': entry.rank,
    };
    List<Entry> backupTasks(String category) {
      final all = tasks(category);
      final completed = all.where((task) => task.done).toList()
        ..sort((a, b) => a.cells['done']!.compareVersion(b.cells['done']!));
      return [...all.where((task) => !task.done), ...completed];
    }

    return const JsonEncoder.withIndent('  ').convert({
      'format': 'do-it-backup',
      'version': 1,
      'groups': groups.map(item).toList(),
      'categories': [
        for (final category in categories)
          {
            ...item(category),
            if (groupOf(category) case final String group) 'group': group,
            'tasks': [
              for (final task in backupTasks(category.id))
                {
                  ...item(task),
                  'done': task.done,
                  'note': task.note,
                  'steps': [
                    for (final step in steps(task.id))
                      {...item(step), 'done': step.done},
                  ],
                },
            ],
          },
      ],
    });
  }

  void importBackup(TodoBackup backup, {bool replace = false}) {
    for (final row in backup._rows) {
      final local = entry(row.id);
      if (local != null && local.kind != row.kind) {
        throw const FormatException('Conflicting backup entry type');
      }
    }
    _transaction(() {
      if (replace) {
        final restored = backup._rows.map((row) => row.id).toSet();
        for (final local in _entries.values) {
          if (local.visible && !restored.contains(local.id)) {
            _change(local, {'life': false});
          }
        }
      }
      for (final row in backup._rows) {
        _edit(row.id, row.kind, row.fields);
      }
    });
  }

  int remoteCursor(String peer) => setting<int>('cursor:$peer') ?? 0;

  ObjectMap changesAfter(int cursor) => {
    'through': _revision,
    'cells': _db
        .select('SELECT * FROM cells WHERE revision > ? ORDER BY revision', [
          cursor,
        ])
        .map((row) => Cell.fromRow(row).toWire())
        .toList(),
  };

  void receive(String peer, ObjectMap batch) {
    final through = batch['through'] as int;
    if (through <= remoteCursor(peer)) return;
    _transaction(() {
      final affected = <String>{};
      for (final wire in batch['cells'] as List<dynamic>) {
        final cell = Cell.fromWire(wire as List<dynamic>);
        _write(cell);
        if (cell.kind == 'task') affected.add(cell.id);
        if (cell.kind == 'step' && cell.key == 'done' && cell.value == true) {
          final parent = entry(cell.id)?.parent;
          if (parent != null) affected.add(parent);
        }
      }
      for (final id in affected) {
        final task = entry(id);
        if (!isActiveTask(task)) continue;
        final taskSteps = steps(id);
        final completion = task!.cells['done'];
        if (taskSteps.every((step) => step.done) &&
            taskSteps.any(
              (step) =>
                  completion == null ||
                  step.cells['done']!.compareVersion(completion) > 0,
            )) {
          _change(task, {'done': true});
        }
      }
      _putSetting('cursor:$peer', through);
    });
  }
}
