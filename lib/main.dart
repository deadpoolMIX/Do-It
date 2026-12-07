import 'dart:async';
import 'dart:io';
import 'dart:ui' show PointerDeviceKind;

import 'package:material_ui/material_ui.dart';
import 'package:flutter/services.dart';

import 'android_widget.dart';
import 'backup.dart';
import 'lan_sync.dart';
import 'platform.dart';
import 'settings.dart';
import 'store.dart';
import 'task_views.dart';
import 'theme.dart';

Future<void> main(List<String> args) async {
  WidgetsFlutterBinding.ensureInitialized();
  if (args.contains('--pinned')) {
    final appearance = ValueNotifier<TodoAppearance>((
      accent: TodoAccent.grass,
      mode: ThemeMode.system,
    ));
    runApp(
      DoItTheme(
        appearance: appearance,
        home: PinnedWindow(appearance: appearance),
      ),
    );
    return;
  }
  final host = Platform.isAndroid ? androidWidget : platform;
  final path = (await host.invokeMethod<String>('dataDirectory'))!;
  final folder = await Directory(path).create(recursive: true);
  final store = TodoStore(
    '${folder.path}${Platform.pathSeparator}do-it.sqlite3',
  );
  final appearance = ValueNotifier<TodoAppearance>((
    accent: TodoAccent.fromName(store.setting('themeAccent')),
    mode: todoThemeMode(store.setting('themeMode')),
  ));
  final sync = LanSync(store);
  final widgetAdd = Platform.isAndroid
      ? connectAndroidWidget(store, sync, appearance)
      : null;
  runApp(
    DoItTheme(
      appearance: appearance,
      home: Home(
        store: store,
        sync: sync,
        backups: Backups(store),
        appearance: appearance,
        widgetAdd: widgetAdd,
      ),
    ),
  );
}

class DoItTheme extends StatelessWidget {
  const DoItTheme({super.key, required this.home, required this.appearance});
  final Widget home;
  final ValueNotifier<TodoAppearance> appearance;
  static final _drawerGesture = _AndroidDrawerGesture();

  @override
  Widget build(BuildContext context) => ValueListenableBuilder(
    valueListenable: appearance,
    child: home,
    builder: (context, selected, child) => MaterialApp(
      title: 'Do It',
      debugShowCheckedModeBanner: false,
      theme: selected.accent.theme(),
      darkTheme: selected.accent.theme(Brightness.dark),
      themeMode: selected.mode,
      locale: const Locale('zh', 'CN'),
      supportedLocales: const [Locale('zh', 'CN')],
      localizationsDelegates: GlobalMaterialLocalizations.delegates,
      navigatorObservers: [if (Platform.isAndroid) _drawerGesture],
      home: child,
    ),
  );
}

class _AndroidDrawerGesture extends NavigatorObserver {
  @override
  void didChangeTop(Route<dynamic> topRoute, Route<dynamic>? previousTopRoute) {
    unawaited(
      androidWidget.invokeMethod<void>(
        'drawerGesture',
        topRoute.settings.name == Navigator.defaultRouteName,
      ),
    );
  }
}

class Home extends StatefulWidget {
  const Home({
    super.key,
    required this.store,
    required this.sync,
    required this.backups,
    required this.appearance,
    this.widgetAdd,
  });
  final TodoStore store;
  final LanSync sync;
  final Backups backups;
  final ValueNotifier<TodoAppearance> appearance;
  final ValueNotifier<bool>? widgetAdd;

  @override
  State<Home> createState() => _HomeState();
}

class _HomeState extends State<Home> with WidgetsBindingObserver {
  TodoStore get store => widget.store;
  LanSync get sync => widget.sync;
  bool get windows => Platform.isWindows;
  final shellKey = GlobalKey<ScaffoldState>();
  final composer = TextEditingController();
  final inputFocus = FocusNode();
  final marked = <String>{};
  final expandedCompleted = <String>{};
  String? categoryId;
  bool marking = false;
  bool side = true;
  bool settingsOpen = false;
  int holds = 0;
  int? drawerPointer;
  Offset? drawerSwipeOrigin;

  void _startDrawerSwipe(PointerDownEvent event) {
    if (drawerPointer != null) {
      drawerSwipeOrigin = null;
      return;
    }
    if (event.kind != PointerDeviceKind.touch ||
        shellKey.currentState?.isDrawerOpen != false ||
        ModalRoute.isCurrentOf(context) != true) {
      return;
    }
    drawerPointer = event.pointer;
    drawerSwipeOrigin = event.position;
  }

  void _trackDrawerSwipe(PointerMoveEvent event) {
    final origin = drawerSwipeOrigin;
    if (event.pointer != drawerPointer || origin == null) return;
    final distance = event.position - origin;
    if (distance.dx < -18 ||
        (distance.dy.abs() > 18 && distance.dy.abs() > distance.dx)) {
      drawerSwipeOrigin = null;
    }
  }

  void _finishDrawerSwipe(PointerUpEvent event) {
    if (event.pointer != drawerPointer) return;
    final origin = drawerSwipeOrigin;
    _cancelDrawerSwipe(event);
    if (origin == null) return;
    final distance = event.position - origin;
    if (distance.dx > 52 && distance.dx > distance.dy.abs() * 2) {
      shellKey.currentState?.openDrawer();
    }
  }

  void _cancelDrawerSwipe(PointerEvent event) {
    if (event.pointer != drawerPointer) return;
    drawerPointer = null;
    drawerSwipeOrigin = null;
  }

  @override
  void initState() {
    super.initState();
    categoryId = store.setting<String>('category');
    side = store.setting<bool>('side') ?? true;
    WidgetsBinding.instance.addObserver(this);
    if (windows) {
      store.addListener(_updatePinned);
      platform.setMethodCallHandler(_fromNative);
      WidgetsBinding.instance.addPostFrameCallback((_) {
        _configureWindows();
        if (_pins().isNotEmpty && store.setting<bool>('hidePinned') != true)
          _showPinned();
      });
    } else if (Platform.isAndroid) {
      widget.widgetAdd?.addListener(_openWidgetComposer);
      _openWidgetComposer();
    }
    if (windows) {
      sync.start();
    } else {
      sync.foreground(
        WidgetsBinding.instance.lifecycleState == AppLifecycleState.resumed,
      );
    }
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    sync.foreground(state == AppLifecycleState.resumed);
    if (state == AppLifecycleState.resumed) {
      unawaited(widget.backups.exportIfDue());
    }
  }

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    if (windows) store.removeListener(_updatePinned);
    widget.widgetAdd?.removeListener(_openWidgetComposer);
    composer.dispose();
    inputFocus.dispose();
    super.dispose();
  }

  ObjectMap _windowOptions() => {
    for (final (key, fallback) in [
      ('mainSnap', true),
      ('mainAuto', false),
      ('mainTopmost', false),
      ('floatSnap', true),
      ('floatAuto', false),
      ('minimizeToTray', true),
    ])
      key: store.setting<bool>(key) ?? fallback,
    'side': side,
    'mainBounds': store.setting<ObjectMap>('mainBounds'),
    'floatBounds': store.setting<ObjectMap>('floatBounds'),
  };

  void _configureWindows() {
    if (windows)
      unawaited(platform.invokeMethod<void>('configure', _windowOptions()));
  }

  List<Entry> _pins() => store.pinned
      .map(store.entry)
      .where(store.isActiveTask)
      .cast<Entry>()
      .toList();

  ObjectMap _pinView() => {
    'accent': widget.appearance.value.accent.name,
    'mode': widget.appearance.value.mode.name,
    'tasks': [
      for (final task in _pins())
        {
          ...task.toView(),
          'steps': store.steps(task.id).map((step) => step.toView()).toList(),
        },
    ],
  };

  void _updatePinned() {
    if (windows)
      unawaited(platform.invokeMethod<void>('pinnedData', _pinView()));
  }

  Entry? _activeCategory(List<Entry> categories) {
    final selected = store.entry(categoryId ?? '');
    return selected?.visible == true ? selected : categories.firstOrNull;
  }

  void _openWidgetComposer() {
    final request = widget.widgetAdd;
    if (request?.value != true) return;
    WidgetsBinding.instance.addPostFrameCallback((_) async {
      if (!mounted || !request!.value) return;
      request.value = false;
      Navigator.of(context).popUntil(ModalRoute.withName('/'));
      if (marking) _cancelSelection();
      var category = _activeCategory(store.categories);
      if (category == null) {
        await _newCategory();
        if (!mounted) return;
        category = _activeCategory(store.categories);
      }
      if (category != null) await _newTask(category);
    });
    WidgetsBinding.instance.ensureVisualUpdate();
  }

  void _showPinned() {
    store.saveSetting('hidePinned', false);
    unawaited(platform.invokeMethod<void>('showPinned', _pinView()));
  }

  void _pin(Iterable<String> ids) {
    store.pin(ids);
    _showPinned();
  }

  Future<Object?> _fromNative(MethodCall call) async {
    switch (call.method) {
      case 'bounds':
        final bounds = Map<String, dynamic>.from(call.arguments as Map);
        store.saveSetting(bounds.remove('name') as String, bounds);
      case 'pinnedReady':
        _updatePinned();
      case 'pinnedHidden':
        store.saveSetting('hidePinned', true);
      case 'showPinned':
        _showPinned();
      case 'pinnedAction':
        final action = Map<String, dynamic>.from(call.arguments as Map);
        final id = action['id'];
        final item = id is String ? store.entry(id) : null;
        switch (action['action']) {
          case 'finish':
            if (item != null)
              _finish(store.completeTask(item), '待办已完成', pinned: true);
          case 'delete':
            if (item != null)
              _finish(store.removeTask(item), '待办已删除', pinned: true);
          case 'rename':
            if (item?.visible == true) store.rename(item!, action['title']);
          case 'unpin':
            if (item != null) store.unpin(item.id);
          case 'reorder':
            store.reorderPinned(
              _pins().map((task) => task.id).toList(),
              action['from'],
              action['to'],
            );
          case 'step':
            final stepId = action['step'];
            final step = stepId is String ? store.entry(stepId) : null;
            if (store.isActiveTask(item) && step != null && step.parent == id) {
              _finish(
                store.toggleStep(step, action['done'] == true),
                '待办已完成',
                pinned: true,
              );
            }
          case 'undo':
            _undoPinned?.call();
            _undoPinned = null;
          case 'open':
            if (store.isActiveTask(item)) unawaited(_showTaskDetails(item!));
        }
    }
    return null;
  }

  VoidCallback? _undoPinned;

  void _finish(VoidCallback? undo, String message, {bool pinned = false}) {
    if (undo == null) return;
    unawaited(playTaskBell(store));
    if (pinned) {
      _undoPinned = undo;
      unawaited(platform.invokeMethod<void>('pinnedUndo', message));
    } else {
      final messenger = ScaffoldMessenger.of(context);
      messenger.clearSnackBars();
      messenger.showSnackBar(
        SnackBar(
          content: Text(message),
          duration: const Duration(seconds: 5),
          persist: false,
          action: SnackBarAction(label: '撤销', onPressed: undo),
        ),
      );
    }
  }

  void _hold(bool value) {
    if (!windows) return;
    holds += value ? 1 : -1;
    _updateHold();
  }

  void _updateHold() {
    if (windows) unawaited(platform.invokeMethod<void>('hold', holds > 0));
  }

  Future<T?> _duringEdit<T>(Future<T?> Function() open) async {
    _hold(true);
    try {
      return await open();
    } finally {
      _hold(false);
    }
  }

  void _choose(Entry category) {
    setState(() {
      categoryId = category.id;
      settingsOpen = false;
      marking = false;
      marked.clear();
    });
    store.saveSetting('category', category.id);
    if (!windows && shellKey.currentState?.isDrawerOpen == true)
      Navigator.pop(context);
  }

  Future<void> _newCategory() async {
    final title = await _duringEdit(() => textPrompt(context, '新建分类', '分类名称'));
    if (title != null) _choose(store.entry(store.addCategory(title))!);
  }

  Future<void> _categoryAction(Entry category, String action) async {
    if (action == 'rename') {
      final title = await _duringEdit(
        () => textPrompt(context, '重命名分类', '分类名称', category.title),
      );
      if (title != null) store.rename(category, title);
      return;
    }
    final count = store.tasks(category.id).length;
    final confirmed = await _duringEdit(
      () => showDialog<bool>(
        context: context,
        builder: (context) => CompactDialog(
          title: '删除分类？',
          content: Text(
            count == 0
                ? '将删除「${category.title}」。'
                : '「${category.title}」及其中的 $count 条待办将一起移除。',
          ),
          actions: [
            TextButton(
              onPressed: () => Navigator.pop(context),
              child: const Text('取消'),
            ),
            FilledButton(
              onPressed: () => Navigator.pop(context, true),
              child: const Text('删除分类'),
            ),
          ],
        ),
      ),
    );
    if (confirmed == true) {
      store.removeCategory(category);
      if (count != 0) unawaited(playTaskBell(store));
    }
  }

  void _quickAdd(Entry category) {
    final title = composer.text.trim();
    if (title.isEmpty || !category.visible) return;
    store.addTask(category.id, TodoDraft(title, const []));
    composer.clear();
    inputFocus.requestFocus();
  }

  Future<void> _newTask(Entry category) async {
    final draft = await _duringEdit(
      () => showDialog<TodoDraft>(
        context: context,
        builder: (_) => NewTaskDialog(initial: composer.text),
      ),
    );
    if (draft != null && category.visible) {
      store.addTask(category.id, draft);
      composer.clear();
    }
  }

  Future<void> _taskContextMenu(
    Entry task,
    TapUpDetails details, {
    required bool selectable,
  }) async {
    final source = task.parent!;
    final batch = selectable && marked.contains(task.id);
    final tasks = batch ? _selectedTasks(source) : [task];
    final overlay =
        Navigator.of(context).overlay!.context.findRenderObject() as RenderBox;
    final position = overlay.globalToLocal(details.globalPosition);
    final move = await _duringEdit(
      () => showMenu<bool>(
        context: context,
        position: RelativeRect.fromSize(position & Size.zero, overlay.size),
        items: [
          PopupMenuItem(
            value: true,
            child: Text(tasks.length > 1 ? '移动所选待办到分类' : '移动到分类'),
          ),
        ],
      ),
    );
    if (move == true && mounted) await _moveTasks(tasks, source);
  }

  List<Entry> _selectedTasks(String category) =>
      store.tasks(category).where((task) => marked.contains(task.id)).toList();

  void _cancelSelection() => setState(() {
    marking = false;
    marked.clear();
  });

  Future<void> _moveTasks(List<Entry> tasks, String source) async {
    final destinations = store.categories.where((item) => item.id != source);
    if (tasks.isEmpty || destinations.isEmpty) return;
    final target = await _duringEdit(
      () => showDialog<Entry>(
        context: context,
        builder: (context) => CompactDialog(
          title: tasks.length > 1 ? '移动 ${tasks.length} 条待办到分类' : '移动到分类',
          content: Column(
            children: [
              for (final item in destinations)
                ListTile(
                  dense: true,
                  onTap: () => Navigator.pop(context, item),
                  title: Text(item.title),
                ),
            ],
          ),
        ),
      ),
    );
    if (!mounted || target?.visible != true) return;
    final moving = tasks
        .where((task) => task.parent == source && task.visible)
        .toList();
    store.moveTasks(moving, target!.id);
    if (marking) {
      setState(() {
        marked.removeAll(moving.map((task) => task.id));
        if (marked.isEmpty) marking = false;
      });
    }
  }

  void _togglePin(Entry task) {
    if (store.pinned.contains(task.id)) {
      store.unpin(task.id);
    } else {
      _pin([task.id]);
    }
  }

  Future<void> _addStep(Entry task) async {
    final title = await _duringEdit(() => textPrompt(context, '添加步骤', '步骤名称'));
    if (title != null && store.isActiveTask(task)) store.addStep(task, title);
  }

  void _toggleSide() {
    if (!windows) {
      shellKey.currentState?.openDrawer();
      return;
    }
    setState(() => side = !side);
    store.saveSetting('side', side);
    _configureWindows();
  }

  Future<void> _backup(BackupAction action) => _duringEdit(() async {
    final exporting = action == BackupAction.export;
    final replace = action == BackupAction.replace;
    final title = replace ? '覆盖导入' : '合并导入';
    void notify(String message) {
      if (mounted) {
        ScaffoldMessenger.of(context)
            .showSnackBar(SnackBar(content: Text(message)));
      }
    }

    try {
      if (action == BackupAction.folder) {
        await widget.backups.chooseFolder();
        return;
      }
      if (exporting) {
        if (await widget.backups.export()) notify('备份已导出');
        return;
      }
      final json = await importBackupFile();
      if (json == null || !mounted) return;
      final backup = TodoBackup.decode(json);
      final impact = replace
          ? '不在备份中的本地分类、待办和步骤将被删除，删除会随局域网同步。'
          : '相同编号的条目会更新，其余本地数据保留。';
      final confirm = await showDialog<bool>(
        context: context,
        builder: (context) => CompactDialog(
          title: title,
          content: Text(
            '备份包含 ${backup.categoryCount} 个分类、${backup.taskCount} 条待办。'
            '$impact',
          ),
          actions: [
            TextButton(
              onPressed: () => Navigator.pop(context),
              child: const Text('取消'),
            ),
            FilledButton(
              onPressed: () => Navigator.pop(context, true),
              style: replace
                  ? FilledButton.styleFrom(
                      backgroundColor: Theme.of(context).colorScheme.error,
                      foregroundColor: Theme.of(context).colorScheme.onError,
                    )
                  : null,
              child: Text(title),
            ),
          ],
        ),
      );
      if (confirm == true && mounted) {
        store.importBackup(backup, replace: replace);
        if (replace && marking) _cancelSelection();
        notify('$title完成，共 ${backup.taskCount} 条待办');
      }
    } on FormatException {
      notify('无法导入，请选择有效的 Do It JSON 备份');
    } on Exception {
      notify(switch (action) {
        BackupAction.folder => '无法选择备份文件夹',
        BackupAction.export => '备份写入失败，请检查保存文件夹',
        _ => '备份读取或导入失败',
      });
    }
  });

  Widget _settings() => SettingsPanel(
    store: store,
    backups: widget.backups,
    onBackup: _backup,
    onAccentChanged: (accent) {
      widget.appearance.value = (
        accent: accent,
        mode: widget.appearance.value.mode,
      );
      store.saveSetting('themeAccent', accent.name);
    },
    onModeChanged: (mode) {
      widget.appearance.value = (
        accent: widget.appearance.value.accent,
        mode: mode,
      );
      store.saveSetting('themeMode', mode.name);
    },
    pickAudio: () => _duringEdit(pickBell),
    setOption: (key, value) {
      store.saveSetting(key, value);
      _configureWindows();
    },
  );

  Future<void> _panel(bool connection) async {
    if (windows && !connection) {
      setState(() => settingsOpen = !settingsOpen);
      return;
    }
    final label = connection ? '局域网同步' : '设置';
    final content = connection ? SyncPanel(sync: sync) : _settings();
    if (windows) {
      unawaited(sync.updateHostAddress());
      await _duringEdit(
        () => showDialog<void>(
          context: context,
          builder: (context) => Dialog(
            insetPadding: const EdgeInsets.all(12),
            child: ConstrainedBox(
              constraints: const BoxConstraints(maxWidth: 430, maxHeight: 490),
              child: Column(
                mainAxisSize: MainAxisSize.min,
                children: [
                  ListTile(
                    dense: true,
                    minTileHeight: 40,
                    title: Text(
                      label,
                      style: Theme.of(context).textTheme.titleMedium,
                    ),
                    trailing: IconButton(
                      tooltip: '关闭',
                      onPressed: () => Navigator.pop(context),
                      icon: const Icon(Icons.close),
                    ),
                  ),
                  Flexible(child: content),
                ],
              ),
            ),
          ),
        ),
      );
    } else {
      await Navigator.push<void>(
        context,
        MaterialPageRoute(
          builder: (context) => Scaffold(
            appBar: AppBar(title: Text(label)),
            body: SafeArea(child: content),
          ),
        ),
      );
    }
  }

  Widget _sidebar(List<Entry> categories, Entry? active) {
    final colors = Theme.of(context).colorScheme;
    return ColoredBox(
      color: colors.surfaceContainer,
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          if (!windows)
            const Padding(
              padding: EdgeInsets.fromLTRB(20, 20, 20, 10),
              child: Text(
                'Do It',
                style: TextStyle(fontSize: 28, fontWeight: FontWeight.w700),
              ),
            ),
          Padding(
            padding: const EdgeInsets.fromLTRB(16, 10, 8, 8),
            child: Row(
              children: [
                Expanded(
                  child: Text(
                    '分类',
                    style: Theme.of(context).textTheme.titleSmall,
                  ),
                ),
                IconButton(
                  tooltip: '新建分类',
                  onPressed: _newCategory,
                  icon: const Icon(Icons.add, size: 20),
                ),
              ],
            ),
          ),
          Expanded(
            child: ReorderableListView.builder(
              padding: const EdgeInsets.symmetric(horizontal: 8),
              buildDefaultDragHandles: false,
              proxyDecorator: rowProxy,
              itemCount: categories.length,
              onReorderStart: (_) => _hold(true),
              onReorderEnd: (_) => _hold(false),
              onReorderItem: (from, to) => store.reorder(categories, from, to),
              itemBuilder: (context, index) {
                final category = categories[index];
                final selected = category.id == active?.id;
                return ReorderRow(
                  key: ValueKey(category.id),
                  index: categories.length > 1 ? index : null,
                  child: Material(
                    color: selected
                        ? colors.secondaryContainer
                        : Colors.transparent,
                    borderRadius: BorderRadius.circular(12),
                    child: Row(
                      children: [
                        Expanded(
                          child: InkWell(
                            borderRadius: BorderRadius.circular(12),
                            onTap: () => _choose(category),
                            child: Padding(
                              padding: const EdgeInsets.symmetric(
                                horizontal: 8,
                                vertical: 13,
                              ),
                              child: Text(
                                category.title,
                                maxLines: 1,
                                overflow: TextOverflow.ellipsis,
                              ),
                            ),
                          ),
                        ),
                        for (final (action, label, icon) in const [
                          ('rename', '重命名分类', Icons.edit_outlined),
                          ('delete', '删除分类', Icons.delete_outline_rounded),
                        ])
                          IconButton(
                            tooltip: label,
                            visualDensity: windows
                                ? VisualDensity.compact
                                : null,
                            onPressed: () => _categoryAction(category, action),
                            icon: Icon(icon, size: 20),
                          ),
                      ],
                    ),
                  ),
                );
              },
            ),
          ),
          if (!windows)
            ListTile(
              leading: const Icon(Icons.settings_outlined),
              title: const Text('设置'),
              onTap: () {
                Navigator.pop(context);
                _panel(false);
              },
            ),
        ],
      ),
    );
  }

  Widget _taskTile(
    Entry task, {
    int? index,
    bool selectable = false,
    bool details = false,
  }) {
    final steps = store.steps(task.id);
    final canEditSteps = !task.done;
    final canMove = store.categories.length > 1;
    return TaskTile(
      key: ValueKey(task.id),
      task: task.toView(),
      steps: steps.map((step) => step.toView()).toList(),
      hasNote: task.note.trim().isNotEmpty,
      pinned: windows && store.pinned.contains(task.id),
      selected: selectable ? marked.contains(task.id) : null,
      onSelect: selectable
          ? () => setState(() {
              if (!marked.remove(task.id)) marked.add(task.id);
            })
          : null,
      onLongPress: !windows && !marking && !details
          ? () => setState(() {
              marking = true;
              marked.add(task.id);
            })
          : null,
      index: index,
      initiallyExpanded: details,
      onOpen: selectable || details ? null : () => _showTaskDetails(task),
      onRename: (title) => store.rename(task, title),
      onDelete: () => _finish(store.removeTask(task), '待办已删除'),
      onPin: windows && !task.done ? () => _togglePin(task) : null,
      onMove: !windows && canMove
          ? () => _moveTasks([task], task.parent!)
          : null,
      onContextMenu: windows && canMove
          ? (details) => _taskContextMenu(task, details, selectable: selectable)
          : null,
      onComplete: task.done
          ? () => store.restoreTask(task)
          : () => _finish(store.completeTask(task), '待办已完成'),
      onStep: canEditSteps
          ? (id, done) =>
                _finish(store.toggleStep(store.entry(id)!, done), '待办已完成')
          : null,
      onAddStep: canEditSteps ? () => _addStep(task) : null,
      onRenameStep: canEditSteps
          ? (id, title) => store.rename(store.entry(id)!, title)
          : null,
      onDeleteStep: canEditSteps
          ? (id) => store.removeStep(store.entry(id)!)
          : null,
      onReorderSteps: canEditSteps
          ? (from, to) => store.reorder(steps, from, to)
          : null,
      onHold: _hold,
    );
  }

  Future<void> _showTaskDetails(Entry task) async {
    final original = task.note;
    var note = original;
    Widget details() => ListenableBuilder(
      listenable: store,
      builder: (context, _) {
        final current = store.entry(task.id);
        if (current?.visible != true ||
            store.entry(current!.parent!)?.visible != true) {
          return const Center(child: Text('待办已删除'));
        }
        return ListView(
          padding: const EdgeInsets.fromLTRB(12, 8, 12, 14),
          children: [
            _taskTile(current, details: true),
            const SizedBox(height: 10),
            TextFormField(
              initialValue: note,
              onChanged: (value) => note = value,
              minLines: 4,
              maxLines: null,
              keyboardType: TextInputType.multiline,
              decoration: InputDecoration(
                labelText: '备注',
                alignLabelWithHint: true,
                helperText: windows ? '关闭详情时保存' : '返回清单时保存',
              ),
            ),
          ],
        );
      },
    );
    if (windows) {
      await showGeneralDialog<void>(
        context: context,
        barrierDismissible: true,
        barrierLabel: '关闭待办详情',
        barrierColor: Colors.black38,
        pageBuilder: (context, _, _) => Align(
          alignment: Alignment.centerRight,
          child: Padding(
            padding: const EdgeInsets.fromLTRB(0, 1, 1, 1),
            child: SizedBox(
              width: (MediaQuery.sizeOf(context).width - 36).clamp(0.0, 390.0),
              height: double.infinity,
              child: Material(
                elevation: 4,
                color: Theme.of(context).colorScheme.surface,
                child: Column(
                  children: [
                    ListTile(
                      dense: true,
                      title: const Text('待办详情'),
                      trailing: IconButton(
                        tooltip: '关闭详情',
                        onPressed: () => Navigator.pop(context),
                        icon: const Icon(Icons.close),
                      ),
                    ),
                    const Divider(height: 1),
                    Expanded(child: details()),
                  ],
                ),
              ),
            ),
          ),
        ),
        transitionBuilder: (_, animation, _, child) => SlideTransition(
          position: animation.drive(
            Tween(
              begin: const Offset(1, 0),
              end: Offset.zero,
            ).chain(CurveTween(curve: Curves.easeOutCubic)),
          ),
          child: child,
        ),
      );
    } else {
      await Navigator.of(context).push<void>(
        MaterialPageRoute(
          builder: (_) => Scaffold(
            appBar: AppBar(title: const Text('待办详情')),
            body: SafeArea(top: false, child: details()),
          ),
        ),
      );
    }
    if (note != original) store.saveNote(task.id, note);
  }

  Widget _taskList(Entry category, List<Entry> tasks, List<Entry> completed) {
    final expanded = expandedCompleted.contains(category.id);
    return CustomScrollView(
      key: PageStorageKey(category.id),
      slivers: [
        if (tasks.isEmpty && completed.isEmpty)
          SliverToBoxAdapter(
            child: Padding(
              padding: const EdgeInsets.symmetric(vertical: 26),
              child: _empty(true),
            ),
          ),
        SliverPadding(
          padding: const EdgeInsets.fromLTRB(10, 4, 10, 0),
          sliver: SliverReorderableList(
            key: ValueKey(category.id),
            proxyDecorator: rowProxy,
            itemCount: tasks.length,
            onReorderStart: (_) => _hold(true),
            onReorderEnd: (_) => _hold(false),
            onReorderItem: (from, to) => store.reorder(tasks, from, to),
            itemBuilder: (_, index) => _taskTile(
              tasks[index],
              index: !marking && tasks.length > 1 ? index : null,
              selectable: marking,
            ),
          ),
        ),
        SliverToBoxAdapter(
          child: Align(
            alignment: Alignment.centerLeft,
            child: Padding(
              padding: const EdgeInsets.fromLTRB(10, 3, 10, 3),
              child: TextButton.icon(
                onPressed: completed.isEmpty
                    ? null
                    : () => setState(() {
                        if (!expandedCompleted.remove(category.id))
                          expandedCompleted.add(category.id);
                      }),
                icon: Icon(
                  expanded
                      ? Icons.expand_less_rounded
                      : Icons.expand_more_rounded,
                  size: 19,
                ),
                label: Text('已完成  ${completed.length}'),
              ),
            ),
          ),
        ),
        if (expanded)
          SliverPadding(
            padding: const EdgeInsets.fromLTRB(10, 0, 10, 8),
            sliver: SliverList.builder(
              itemCount: completed.length,
              itemBuilder: (_, index) =>
                  _taskTile(completed[index], selectable: marking),
            ),
          ),
      ],
    );
  }

  Widget _composer(Entry category) {
    final colors = Theme.of(context).colorScheme;
    return Padding(
      padding: const EdgeInsets.fromLTRB(10, 4, 10, 8),
      child: windows
          ? TextField(
              controller: composer,
              focusNode: inputFocus,
              maxLength: 160,
              onSubmitted: (_) => _quickAdd(category),
              decoration: InputDecoration(
                hintText: '添加待办',
                counterText: '',
                prefixIcon: IconButton(
                  tooltip: '添加待办',
                  onPressed: () => composer.text.trim().isEmpty
                      ? _newTask(category)
                      : _quickAdd(category),
                  icon: Icon(Icons.add, color: colors.primary),
                ),
                suffixIcon: IconButton(
                  tooltip: '添加带步骤的待办',
                  onPressed: () => _newTask(category),
                  icon: const Icon(Icons.playlist_add_rounded),
                ),
              ),
            )
          : SizedBox(
              width: double.infinity,
              child: FilledButton.icon(
                onPressed: () => _newTask(category),
                icon: const Icon(Icons.add),
                label: const Text('添加待办'),
              ),
            ),
    );
  }

  Widget _empty(bool hasCategory) {
    final colors = Theme.of(context).colorScheme;
    return Center(
      child: Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          DecoratedBox(
            decoration: BoxDecoration(
              color: colors.secondaryContainer,
              borderRadius: BorderRadius.circular(23),
            ),
            child: Padding(
              padding: const EdgeInsets.all(17),
              child: Icon(
                hasCategory
                    ? Icons.checklist_rounded
                    : Icons.folder_open_rounded,
                color: colors.onSecondaryContainer,
                size: 30,
              ),
            ),
          ),
          const SizedBox(height: 15),
          if (hasCategory)
            Text('这张清单还没有待办', style: Theme.of(context).textTheme.titleMedium)
          else
            FilledButton.tonalIcon(
              onPressed: _newCategory,
              icon: const Icon(Icons.add),
              label: const Text('新建分类'),
            ),
        ],
      ),
    );
  }

  Widget _content(Entry? category, List<Entry> all) {
    final theme = Theme.of(context);
    final tasks = all.where((task) => !task.done).toList();
    final completed = all.where((task) => task.done).toList()
      ..sort((a, b) => b.cells['done']!.compareVersion(a.cells['done']!));
    final selection = marking && category != null
        ? _selectedTasks(category.id)
        : const <Entry>[];
    final toPin = windows
        ? selection.where(store.isActiveTask).map((task) => task.id).toList()
        : const <String>[];
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        if (marking || (windows && category != null))
          Padding(
            padding: const EdgeInsets.fromLTRB(18, 0, 8, 0),
            child: Row(
              children: [
                Expanded(
                  child: Padding(
                    padding: const EdgeInsets.symmetric(vertical: 6),
                    child: Text(
                      marking
                          ? '已选 ${selection.length} 项'
                          : '${tasks.length} 条待办',
                      style: theme.textTheme.labelMedium?.copyWith(
                        color: theme.colorScheme.onSurfaceVariant,
                      ),
                    ),
                  ),
                ),
                if (marking) ...[
                  IconButton(
                    tooltip: '移动所选待办到分类',
                    icon: const Icon(Icons.drive_file_move_outline),
                    onPressed:
                        selection.isNotEmpty && store.categories.length > 1
                        ? () => _moveTasks(selection, category!.id)
                        : null,
                  ),
                  if (windows)
                    IconButton(
                      tooltip: '置顶所选待办',
                      onPressed: toPin.isEmpty
                          ? null
                          : () {
                              _pin(toPin);
                              _cancelSelection();
                            },
                      icon: const Icon(Icons.push_pin_rounded),
                    ),
                  IconButton(
                    tooltip: '取消选择',
                    icon: const Icon(Icons.close),
                    onPressed: _cancelSelection,
                  ),
                ] else if (windows && all.isNotEmpty)
                  IconButton(
                    tooltip: '多选待办',
                    onPressed: () => setState(() => marking = true),
                    icon: const Icon(Icons.checklist_rounded),
                  ),
              ],
            ),
          ),
        Expanded(
          child: category == null
              ? _empty(false)
              : _taskList(category, tasks, completed),
        ),
        if (category != null) _composer(category),
      ],
    );
  }

  @override
  Widget build(BuildContext context) => ListenableBuilder(
    listenable: Listenable.merge([store, sync]),
    builder: (context, _) {
      final categories = store.categories;
      final active = _activeCategory(categories);
      final tasks = active == null ? const <Entry>[] : store.tasks(active.id);
      final title = active?.title ?? '待办';
      final mainTopmost = store.setting<bool>('mainTopmost') ?? false;
      final theme = Theme.of(context);
      final colors = theme.colorScheme;
      final syncButton = IconButton(
        onPressed: () => _panel(true),
        tooltip: '局域网同步',
        icon: Icon(
          sync.connected ? Icons.sync_rounded : Icons.link_rounded,
          color: sync.connected ? colors.primary : null,
        ),
      );
      final scaffold = Scaffold(
        key: shellKey,
        drawerEnableOpenDragGesture: false,
        drawer: windows
            ? null
            : Drawer(child: SafeArea(child: _sidebar(categories, active))),
        appBar: windows
            ? null
            : AppBar(
                title: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    Text(
                      title,
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: const TextStyle(fontWeight: FontWeight.w700),
                    ),
                    if (active != null && !marking)
                      Text(
                        '${tasks.where((task) => !task.done).length} 条待办',
                        style: theme.textTheme.labelMedium?.copyWith(
                          color: colors.onSurfaceVariant,
                        ),
                      ),
                  ],
                ),
                leading: IconButton(
                  tooltip: '分类',
                  onPressed: _toggleSide,
                  icon: const Icon(Icons.menu),
                ),
                actions: [syncButton],
              ),
        body: windows
            ? WindowFrame(
                child: Row(
                  children: [
                    if (side)
                      Container(
                        width: 196,
                        decoration: BoxDecoration(
                          border: Border(
                            right: BorderSide(color: colors.outlineVariant),
                          ),
                        ),
                        child: _sidebar(categories, active),
                      ),
                    Expanded(
                      child: Column(
                        children: [
                          WindowBar(
                            title: settingsOpen ? '设置' : title,
                            leading: IconButton(
                              tooltip: side ? '收起分类栏' : '展开分类栏',
                              onPressed: _toggleSide,
                              icon: Icon(
                                side
                                    ? Icons.menu_open_rounded
                                    : Icons.menu_rounded,
                              ),
                            ),
                            actions: [
                              IconButton(
                                tooltip: mainTopmost ? '取消主窗口置顶' : '置顶主窗口',
                                isSelected: mainTopmost,
                                onPressed: () {
                                  store.saveSetting(
                                    'mainTopmost',
                                    !mainTopmost,
                                  );
                                  _configureWindows();
                                },
                                icon: const Icon(
                                  Icons.push_pin_outlined,
                                  size: 20,
                                ),
                                selectedIcon: Icon(
                                  Icons.push_pin_rounded,
                                  color: colors.primary,
                                  size: 20,
                                ),
                              ),
                              syncButton,
                              IconButton(
                                tooltip: settingsOpen ? '返回清单' : '设置',
                                onPressed: () => _panel(false),
                                icon: Icon(
                                  settingsOpen
                                      ? Icons.arrow_back_rounded
                                      : Icons.tune_rounded,
                                  size: 20,
                                ),
                              ),
                            ],
                          ),
                          Expanded(
                            child: settingsOpen
                                ? _settings()
                                : _content(active, tasks),
                          ),
                        ],
                      ),
                    ),
                  ],
                ),
              )
            : SafeArea(top: false, child: _content(active, tasks)),
      );
      return windows
          ? scaffold
          : Listener(
              onPointerDown: _startDrawerSwipe,
              onPointerMove: _trackDrawerSwipe,
              onPointerUp: _finishDrawerSwipe,
              onPointerCancel: _cancelDrawerSwipe,
              child: PopScope(
                canPop: !marking,
                onPopInvokedWithResult: (didPop, _) {
                  if (didPop || !marking) return;
                  if (shellKey.currentState?.isDrawerOpen == true) {
                    shellKey.currentState?.closeDrawer();
                  } else {
                    _cancelSelection();
                  }
                },
                child: scaffold,
              ),
            );
    },
  );
}

class WindowFrame extends StatelessWidget {
  const WindowFrame({super.key, required this.child});
  final Widget child;

  @override
  Widget build(BuildContext context) => DecoratedBox(
    position: DecorationPosition.foreground,
    decoration: BoxDecoration(
      border: Border.all(color: Theme.of(context).colorScheme.outlineVariant),
    ),
    child: child,
  );
}

class WindowBar extends StatelessWidget {
  const WindowBar({
    super.key,
    required this.title,
    this.leading,
    this.actions = const [],
  });
  final String title;
  final Widget? leading;
  final List<Widget> actions;

  @override
  Widget build(BuildContext context) {
    final colors = Theme.of(context).colorScheme;
    return Container(
      decoration: BoxDecoration(
        color: colors.surface,
        border: Border(bottom: BorderSide(color: colors.outlineVariant)),
      ),
      child: Material(
        color: Colors.transparent,
        child: SizedBox(
          height: 44,
          child: Row(
            children: [
              if (leading != null) leading! else const SizedBox(width: 12),
              Expanded(
                child: GestureDetector(
                  behavior: HitTestBehavior.opaque,
                  onPanStart: (_) =>
                      unawaited(platform.invokeMethod<void>('drag')),
                  child: Row(
                    children: [
                      Icon(
                        Icons.task_alt_rounded,
                        size: 19,
                        color: colors.primary,
                      ),
                      const SizedBox(width: 6),
                      Flexible(
                        child: Text(
                          title,
                          overflow: TextOverflow.ellipsis,
                          style: const TextStyle(fontWeight: FontWeight.w700),
                        ),
                      ),
                    ],
                  ),
                ),
              ),
              ...actions,
              IconButton(
                tooltip: '最小化',
                onPressed: () => platform.invokeMethod<void>('minimize'),
                icon: const Icon(Icons.remove, size: 20),
              ),
              IconButton(
                tooltip: '关闭',
                onPressed: () => platform.invokeMethod<void>('close'),
                icon: const Icon(Icons.close, size: 20),
              ),
              const SizedBox(width: 4),
            ],
          ),
        ),
      ),
    );
  }
}

class PinnedWindow extends StatefulWidget {
  const PinnedWindow({super.key, required this.appearance});
  final ValueNotifier<TodoAppearance> appearance;

  @override
  State<PinnedWindow> createState() => _PinnedWindowState();
}

class _PinnedWindowState extends State<PinnedWindow> {
  // Logical dimensions shared with the Windows runner's resize constraints.
  static const width = 218;
  static const rowHeight = 34;
  static const gripHeight = 9;
  static const bottomInset = 5;
  static const stepHeight = 27;
  static const undoHeight = 26;
  static const maxListHeight = rowHeight * 8;

  List<ObjectMap> tasks = [];
  final expanded = <String>{};
  String? undoMessage;
  Timer? undoTimer;
  Timer? emptyTimer;
  int? currentHeight;
  int holds = 0;

  List<Map> _steps(ObjectMap task) => (task['steps'] as List).cast<Map>();

  int get _height {
    final rows = tasks.fold(
      0,
      (height, task) =>
          height +
          rowHeight +
          (expanded.contains(task['id'])
              ? _steps(task).length * stepHeight
              : 0),
    );
    return rows.clamp(0, maxListHeight) +
        gripHeight +
        bottomInset +
        (undoMessage == null ? 0 : undoHeight);
  }

  void _hold(bool held) {
    holds += held ? 1 : -1;
    unawaited(platform.invokeMethod<void>('hold', holds > 0));
  }

  void _resize() {
    emptyTimer?.cancel();
    if (tasks.isEmpty && undoMessage == null) {
      emptyTimer = Timer(const Duration(milliseconds: 90), () {
        unawaited(platform.invokeMethod<void>('pinnedEmpty'));
      });
      return;
    }
    final height = _height;
    if (height == currentHeight) return;
    currentHeight = height;
    unawaited(platform.invokeMethod<void>('resizePinned', height));
  }

  void _toggleSteps(String id) {
    setState(() {
      if (!expanded.remove(id)) expanded.add(id);
    });
    _resize();
  }

  void _dismissUndo() {
    undoTimer?.cancel();
    setState(() => undoMessage = null);
    _resize();
  }

  @override
  void initState() {
    super.initState();
    platform.setMethodCallHandler((call) async {
      if (call.method == 'pinnedData') {
        final data = call.arguments as Map;
        widget.appearance.value = (
          accent: TodoAccent.fromName(data['accent']),
          mode: todoThemeMode(data['mode']),
        );
        setState(() {
          tasks = (data['tasks'] as List)
              .map((item) => Map<String, dynamic>.from(item as Map))
              .toList();
          final ids = tasks.map((task) => task['id']).toSet();
          expanded.retainAll(ids);
        });
        _resize();
      } else if (call.method == 'pinnedUndo') {
        undoTimer?.cancel();
        setState(() => undoMessage = call.arguments as String);
        undoTimer = Timer(const Duration(seconds: 5), _dismissUndo);
        _resize();
      }
    });
    unawaited(platform.invokeMethod<void>('pinnedReady'));
  }

  @override
  void dispose() {
    emptyTimer?.cancel();
    undoTimer?.cancel();
    platform.setMethodCallHandler(null);
    super.dispose();
  }

  Future<void> _action(String action, [ObjectMap details = const {}]) =>
      platform.invokeMethod<void>('pinnedAction', {
        'action': action,
        ...details,
      });

  Future<void> _menu([String? task]) async {
    final command = await platform.invokeMethod<int>(
      'pinnedMenu',
      task != null,
    );
    if (command == 1) await _action('open', {'id': task});
    if (command == 2) await platform.invokeMethod<void>('close');
  }

  Widget _row(int index) {
    final colors = Theme.of(context).colorScheme;
    final task = tasks[index];
    final id = task['id'] as String;
    final steps = _steps(task);
    final open = expanded.contains(id);
    Widget button(
      IconData icon,
      String tooltip,
      VoidCallback onPressed, {
      double width = 31,
    }) => SizedBox(
      width: width,
      child: IconButton(
        icon: Icon(icon, size: 17),
        tooltip: tooltip,
        onPressed: onPressed,
        padding: EdgeInsets.zero,
        style: IconButton.styleFrom(
          tapTargetSize: MaterialTapTargetSize.shrinkWrap,
        ),
      ),
    );
    return Padding(
      key: ValueKey(id),
      padding: const EdgeInsets.fromLTRB(2, 0, 2, 1),
      child: GestureDetector(
        onSecondaryTap: () => unawaited(_menu(id)),
        child: SwipeDelete(
          id: id,
          onDelete: () {
            setState(() => tasks.removeWhere((task) => task['id'] == id));
            _resize();
            unawaited(_action('delete', {'id': id}));
          },
          child: ReorderRow(
            index: tasks.length > 1 ? index : null,
            child: Material(
              color: colors.surface,
              shape: RoundedRectangleBorder(
                borderRadius: BorderRadius.circular(5),
                side: BorderSide(color: colors.outlineVariant),
              ),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  SizedBox(
                    height: rowHeight - 1,
                    child: Row(
                      children: [
                        button(
                          Icons.radio_button_unchecked_rounded,
                          '完成待办',
                          () => _action('finish', {'id': id}),
                        ),
                        Expanded(
                          child: InlineTitle(
                            title: task['title'],
                            style: Theme.of(context).textTheme.bodyMedium,
                            compact: true,
                            onSave: (title) =>
                                _action('rename', {'id': id, 'title': title}),
                            onHold: _hold,
                          ),
                        ),
                        if (steps.isNotEmpty)
                          button(
                            open ? Icons.expand_less : Icons.expand_more,
                            open ? '收起步骤' : '展开步骤',
                            () => _toggleSteps(id),
                            width: 24,
                          ),
                        button(
                          Icons.push_pin_rounded,
                          '取消置顶',
                          () => _action('unpin', {'id': id}),
                        ),
                      ],
                    ),
                  ),
                  if (open)
                    for (final step in steps) _stepRow(id, step),
                ],
              ),
            ),
          ),
        ),
      ),
    );
  }

  Widget _stepRow(String task, Map step) {
    final theme = Theme.of(context);
    final done = step['done'] == true;
    final title = step['title'] as String;
    return Container(
      height: stepHeight.toDouble(),
      margin: const EdgeInsets.symmetric(horizontal: 5),
      decoration: BoxDecoration(
        border: Border(
          top: BorderSide(color: theme.colorScheme.outlineVariant),
        ),
      ),
      child: Row(
        children: [
          SizedBox(
            width: 24,
            child: Checkbox(
              value: done,
              materialTapTargetSize: MaterialTapTargetSize.shrinkWrap,
              visualDensity: VisualDensity.compact,
              onChanged: (checked) => _action('step', {
                'id': task,
                'step': step['id'],
                'done': checked,
              }),
            ),
          ),
          const SizedBox(width: 4),
          Expanded(
            child: Tooltip(
              message: title,
              child: Text(
                title,
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                style: theme.textTheme.bodySmall?.copyWith(
                  decoration: done ? TextDecoration.lineThrough : null,
                ),
              ),
            ),
          ),
        ],
      ),
    );
  }

  @override
  Widget build(BuildContext context) => Scaffold(
    body: SizedBox.expand(
      child: FittedBox(
        fit: BoxFit.contain,
        child: SizedBox(
          width: width.toDouble(),
          height: _height.toDouble(),
          child: _contents(),
        ),
      ),
    ),
  );

  Widget _contents() => WindowFrame(
    child: Column(
      children: [
        MouseRegion(
          cursor: SystemMouseCursors.move,
          child: GestureDetector(
            behavior: HitTestBehavior.opaque,
            onPanStart: (_) => unawaited(platform.invokeMethod<void>('drag')),
            onSecondaryTap: () => unawaited(_menu()),
            child: SizedBox(
              height: gripHeight.toDouble(),
              width: double.infinity,
            ),
          ),
        ),
        Expanded(
          child: ReorderableListView.builder(
            padding: EdgeInsets.zero,
            buildDefaultDragHandles: false,
            proxyDecorator: rowProxy,
            itemCount: tasks.length,
            onReorderStart: (_) => _hold(true),
            onReorderEnd: (_) => _hold(false),
            onReorderItem: (from, to) =>
                _action('reorder', {'from': from, 'to': to}),
            itemBuilder: (_, index) => _row(index),
          ),
        ),
        if (undoMessage != null)
          SizedBox(
            height: undoHeight.toDouble(),
            child: Row(
              children: [
                const SizedBox(width: 7),
                Expanded(
                  child: Text(
                    undoMessage!,
                    overflow: TextOverflow.ellipsis,
                    style: Theme.of(context).textTheme.labelSmall,
                  ),
                ),
                TextButton(
                  style: TextButton.styleFrom(
                    minimumSize: const Size(36, 24),
                    tapTargetSize: MaterialTapTargetSize.shrinkWrap,
                    padding: const EdgeInsets.symmetric(horizontal: 6),
                  ),
                  onPressed: () {
                    unawaited(_action('undo'));
                    _dismissUndo();
                  },
                  child: const Text('撤销'),
                ),
              ],
            ),
          ),
        const SizedBox(height: bottomInset * 1.0),
      ],
    ),
  );
}
