import 'package:flutter/gestures.dart';
import 'package:flutter/services.dart';
import 'package:material_ui/material_ui.dart';

import 'store.dart';
import 'theme.dart';

class ReorderRow extends StatelessWidget {
  const ReorderRow({
    super.key,
    required this.index,
    required this.child,
    this.onLongPress,
    this.enabled = true,
  });
  final int? index;
  final Widget child;
  final VoidCallback? onLongPress;
  final bool enabled;

  @override
  Widget build(BuildContext context) {
    final position = index;
    final select = onLongPress;
    if (position == null) {
      return select == null
          ? child
          : GestureDetector(
              behavior: HitTestBehavior.opaque,
              onLongPress: enabled ? select : null,
              child: child,
            );
    }
    if (Theme.of(context).platform != TargetPlatform.android) {
      return _VerticalReorder(index: position, enabled: enabled, child: child);
    }
    return select == null
        ? ReorderableDelayedDragStartListener(
            index: position,
            enabled: enabled,
            child: child,
          )
        : _SelectOrReorder(
            index: position,
            enabled: enabled,
            select: select,
            child: child,
          );
  }
}

class _SelectOrReorder extends ReorderableDragStartListener {
  const _SelectOrReorder({
    required super.index,
    required super.child,
    super.enabled,
    required this.select,
  });

  final VoidCallback select;

  @override
  MultiDragGestureRecognizer createRecognizer() => _TaskHoldRecognizer(select);
}

class _TaskHoldRecognizer extends DelayedMultiDragGestureRecognizer {
  _TaskHoldRecognizer(this.select);

  final VoidCallback select;

  @override
  void addAllowedPointer(PointerDownEvent event) {
    // Flutter installs the list's reorder callback before adding the pointer.
    final startReorder = onStart!;
    onStart = (position) => _TaskHold(position, startReorder, select);
    super.addAllowedPointer(event);
  }
}

class _TaskHold extends Drag {
  _TaskHold(this.start, this.startReorder, this.select);

  final Offset start;
  final GestureMultiDragStartCallback startReorder;
  final VoidCallback select;
  Offset movement = Offset.zero;
  Drag? reorder;

  @override
  void update(DragUpdateDetails details) {
    if (reorder != null) {
      reorder!.update(details);
      return;
    }
    movement += details.delta;
    if (movement.dy.abs() <= kTouchSlop ||
        movement.dy.abs() <= movement.dx.abs()) {
      return;
    }
    reorder = startReorder(start);
    reorder?.update(
      DragUpdateDetails(delta: movement, globalPosition: start + movement),
    );
  }

  @override
  void end(DragEndDetails details) {
    if (reorder != null) {
      reorder!.end(details);
    } else if (movement.distance <= kTouchSlop) {
      select();
    }
  }

  @override
  void cancel() => reorder?.cancel();
}

class _VerticalReorder extends ReorderableDragStartListener {
  const _VerticalReorder({
    required super.index,
    required super.child,
    super.enabled,
  });

  @override
  MultiDragGestureRecognizer createRecognizer() =>
      VerticalMultiDragGestureRecognizer(debugOwner: this);
}

Widget rowProxy(Widget child, int index, Animation<double> animation) => child;

class _StepSurface extends StatelessWidget {
  const _StepSurface({required this.child});
  final Widget child;

  @override
  Widget build(BuildContext context) {
    final colors = Theme.of(context).colorScheme;
    return Material(
      color: colors.surface,
      shape: RoundedRectangleBorder(
        borderRadius: BorderRadius.circular(8),
        side: BorderSide(color: colors.outlineVariant),
      ),
      child: child,
    );
  }
}

class SwipeDelete extends StatelessWidget {
  const SwipeDelete({
    super.key,
    required this.id,
    required this.onDelete,
    required this.child,
    this.enabled = true,
  });
  final String id;
  final VoidCallback onDelete;
  final Widget child;
  final bool enabled;

  @override
  Widget build(BuildContext context) {
    final colors = Theme.of(context).colorScheme;
    Widget background(Alignment alignment) => Container(
      decoration: BoxDecoration(
        color: colors.errorContainer,
        borderRadius: BorderRadius.circular(11),
      ),
      alignment: alignment,
      padding: const EdgeInsets.symmetric(horizontal: 16),
      child: Icon(Icons.delete_outline_rounded, color: colors.onErrorContainer),
    );
    return ClipRect(
      child: Dismissible(
        key: ValueKey(id),
        direction: !enabled
            ? DismissDirection.none
            : Theme.of(context).platform == TargetPlatform.android
            ? DismissDirection.endToStart
            : DismissDirection.horizontal,
        background: background(Alignment.centerLeft),
        secondaryBackground: background(Alignment.centerRight),
        onDismissed: (_) => onDelete(),
        child: child,
      ),
    );
  }
}

class TaskTile extends StatefulWidget {
  const TaskTile({
    super.key,
    required this.task,
    required this.steps,
    required this.onComplete,
    required this.onStep,
    required this.onRename,
    this.onDelete,
    this.onPin,
    this.onMove,
    this.onOpen,
    this.onContextMenu,
    this.onReorderSteps,
    this.onRenameStep,
    this.onDeleteStep,
    this.onAddStep,
    this.index,
    this.pinned = false,
    this.selected,
    this.hasNote = false,
    this.onSelect,
    this.onLongPress,
    this.onHold,
    this.initiallyExpanded = false,
  });

  final ObjectMap task;
  final List<ObjectMap> steps;
  final VoidCallback onComplete;
  final void Function(String, bool)? onStep;
  final ValueChanged<String> onRename;
  final VoidCallback? onDelete;
  final VoidCallback? onPin;
  final VoidCallback? onMove;
  final VoidCallback? onOpen;
  final GestureTapUpCallback? onContextMenu;
  final ReorderCallback? onReorderSteps;
  final void Function(String, String)? onRenameStep;
  final ValueChanged<String>? onDeleteStep;
  final VoidCallback? onAddStep;
  final int? index;
  final bool pinned;
  final bool? selected;
  final bool hasNote;
  final VoidCallback? onSelect;
  final VoidCallback? onLongPress;
  final ValueChanged<bool>? onHold;
  final bool initiallyExpanded;

  @override
  State<TaskTile> createState() => _TaskTileState();
}

class _TaskTileState extends State<TaskTile> {
  late bool open = widget.initiallyExpanded;
  int editingTitles = 0;

  void _holdTitle(bool editing) {
    widget.onHold?.call(editing);
    editingTitles += editing ? 1 : -1;
    // A step can disappear during a store update while its editor is open.
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (mounted) setState(() {});
    });
    WidgetsBinding.instance.ensureVisualUpdate();
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final colors = theme.colorScheme;
    final completed = widget.task['done'] == true;
    final done = widget.steps.where((step) => step['done'] == true).length;
    final onBodyTap = widget.onSelect ?? widget.onOpen;
    final cardBorder = RoundedRectangleBorder(
      borderRadius: BorderRadius.circular(11),
      side: BorderSide(color: colors.outlineVariant),
    );
    final titleStyle = completed
        ? theme.textTheme.titleMedium?.copyWith(
            color: widget.selected == null ? colors.onSurfaceVariant : null,
            decoration: TextDecoration.lineThrough,
          )
        : theme.textTheme.titleMedium;
    Widget buttonArea(Widget button) => onBodyTap == null
        ? button
        : ClipOval(clipBehavior: Clip.none, child: button);
    final body = Column(
      children: [
        Row(
          children: [
            if (widget.selected != null)
              Checkbox(
                value: widget.selected,
                onChanged: (_) => widget.onSelect?.call(),
              )
            else
              buttonArea(
                IconButton(
                  onPressed: widget.onComplete,
                  tooltip: completed ? '恢复待办' : '完成待办',
                  icon: Icon(
                    completed
                        ? Icons.check_circle_rounded
                        : Icons.radio_button_unchecked_rounded,
                    color: completed ? colors.primary : null,
                    size: 21,
                  ),
                ),
              ),
            Expanded(
              child: ConstrainedBox(
                constraints: const BoxConstraints(minHeight: 44),
                child: Align(
                  alignment: Alignment.centerLeft,
                  child: Column(
                    mainAxisSize: MainAxisSize.min,
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      if (widget.selected != null)
                        Padding(
                          padding: const EdgeInsets.symmetric(
                            vertical: 8,
                            horizontal: 2,
                          ),
                          child: Text(widget.task['title'], style: titleStyle),
                        )
                      else
                        InlineTitle(
                          title: widget.task['title'],
                          style: titleStyle,
                          onSave: widget.onRename,
                          onHold: _holdTitle,
                        ),
                      if (widget.steps.isNotEmpty || widget.hasNote)
                        Padding(
                          padding: const EdgeInsets.only(left: 2, bottom: 5),
                          child: Wrap(
                            spacing: 7,
                            crossAxisAlignment: WrapCrossAlignment.center,
                            children: [
                              if (widget.steps.isNotEmpty)
                                Text(
                                  '$done/${widget.steps.length} 步',
                                  style: theme.textTheme.labelSmall?.copyWith(
                                    color: colors.primary,
                                  ),
                                ),
                              if (widget.hasNote)
                                Semantics(
                                  label: '有备注',
                                  child: Icon(
                                    Icons.star_rounded,
                                    size: 13,
                                    color: colors.primary,
                                  ),
                                ),
                            ],
                          ),
                        ),
                    ],
                  ),
                ),
              ),
            ),
            if (widget.selected == null &&
                (widget.steps.isNotEmpty || widget.onAddStep != null))
              buttonArea(
                IconButton(
                  tooltip: open ? '收起步骤' : '展开步骤',
                  onPressed: () => setState(() => open = !open),
                  icon: Icon(
                    open ? Icons.expand_less : Icons.expand_more,
                    size: 19,
                  ),
                ),
              ),
            if (widget.selected == null && widget.onPin != null)
              buttonArea(
                IconButton(
                  tooltip: widget.pinned ? '取消置顶' : '置顶待办',
                  onPressed: widget.onPin,
                  color: widget.pinned ? colors.primary : null,
                  icon: Icon(
                    widget.pinned
                        ? Icons.push_pin_rounded
                        : Icons.push_pin_outlined,
                    size: 18,
                  ),
                ),
              ),
            const SizedBox(width: 2),
          ],
        ),
        if (open && widget.selected == null)
          Padding(
            padding: const EdgeInsets.fromLTRB(12, 0, 9, 4),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                const Divider(height: 1),
                if (widget.steps.isNotEmpty)
                  ReorderableListView.builder(
                    padding: const EdgeInsets.only(top: 5),
                    buildDefaultDragHandles: false,
                    proxyDecorator: rowProxy,
                    shrinkWrap: true,
                    physics: const NeverScrollableScrollPhysics(),
                    itemCount: widget.steps.length,
                    onReorderItem: widget.onReorderSteps ?? (_, _) {},
                    onReorderStart: (_) => widget.onHold?.call(true),
                    onReorderEnd: (_) => widget.onHold?.call(false),
                    itemBuilder: (context, index) {
                      final step = widget.steps[index];
                      final id = step['id'] as String;
                      final checked = step['done'] == true;
                      final style = theme.textTheme.bodyMedium?.copyWith(
                        decoration: checked ? TextDecoration.lineThrough : null,
                        color: checked ? colors.onSurfaceVariant : null,
                      );
                      final row = ReorderRow(
                        enabled: editingTitles == 0,
                        index:
                            widget.onReorderSteps != null &&
                                widget.steps.length > 1
                            ? index
                            : null,
                        child: _StepSurface(
                          child: Row(
                            children: [
                              Checkbox(
                                value: checked,
                                onChanged: widget.onStep == null
                                    ? null
                                    : (value) => widget.onStep!(id, value!),
                              ),
                              Expanded(
                                child: widget.onRenameStep == null
                                    ? Text(step['title'], style: style)
                                    : Align(
                                        alignment: Alignment.centerLeft,
                                        child: InlineTitle(
                                          title: step['title'],
                                          style: style,
                                          onSave: (title) =>
                                              widget.onRenameStep!(id, title),
                                          onHold: _holdTitle,
                                        ),
                                      ),
                              ),
                              if (widget.initiallyExpanded &&
                                  widget.onDeleteStep != null)
                                IconButton(
                                  tooltip: '删除步骤',
                                  icon: const Icon(
                                    Icons.delete_outline,
                                    size: 18,
                                  ),
                                  onPressed: () => widget.onDeleteStep!(id),
                                ),
                            ],
                          ),
                        ),
                      );
                      return Padding(
                        key: ValueKey(id),
                        padding: const EdgeInsets.only(bottom: 4),
                        child: widget.onDeleteStep == null
                            ? row
                            : SwipeDelete(
                                id: id,
                                enabled: editingTitles == 0,
                                onDelete: () => widget.onDeleteStep!(id),
                                child: row,
                              ),
                      );
                    },
                  ),
                Wrap(
                  spacing: 4,
                  children: [
                    if (widget.onAddStep != null)
                      TextButton.icon(
                        onPressed: widget.onAddStep,
                        icon: const Icon(Icons.add, size: 17),
                        label: const Text('添加步骤'),
                      ),
                    if (widget.onMove != null)
                      TextButton.icon(
                        onPressed: widget.onMove,
                        icon: const Icon(
                          Icons.drive_file_move_outline,
                          size: 17,
                        ),
                        label: const Text('移动到列表'),
                      ),
                  ],
                ),
              ],
            ),
          ),
      ],
    );
    final content = Material(
      shape: cardBorder,
      color: widget.selected == true
          ? colors.secondaryContainer
          : colors.surface,
      child: onBodyTap == null
          ? body
          : Semantics(
              container: true,
              explicitChildNodes: true,
              label: widget.onOpen == null ? '选择待办' : '打开待办详情',
              button: true,
              onTap: onBodyTap,
              child: InkWell(
                onTap: onBodyTap,
                customBorder: cardBorder,
                excludeFromSemantics: true,
                child: body,
              ),
            ),
    );
    final reorderable = ReorderRow(
      index: widget.index,
      enabled: editingTitles == 0,
      onLongPress: widget.onLongPress,
      child: content,
    );
    final row = widget.onContextMenu == null
        ? reorderable
        : GestureDetector(
            behavior: HitTestBehavior.opaque,
            onSecondaryTapUp: widget.onContextMenu,
            child: reorderable,
          );
    return Padding(
      padding: const EdgeInsets.only(bottom: 5),
      child: widget.onDelete == null || widget.selected != null
          ? row
          : SwipeDelete(
              id: widget.task['id'],
              enabled: editingTitles == 0,
              onDelete: widget.onDelete!,
              child: row,
            ),
    );
  }
}

class InlineTitle extends StatefulWidget {
  const InlineTitle({
    super.key,
    required this.title,
    required this.onSave,
    this.style,
    this.onHold,
    this.compact = false,
  });
  final String title;
  final ValueChanged<String> onSave;
  final TextStyle? style;
  final ValueChanged<bool>? onHold;
  final bool compact;

  @override
  State<InlineTitle> createState() => _InlineTitleState();
}

class _InlineTitleState extends State<InlineTitle> {
  final input = TextEditingController();
  final focus = FocusNode();
  bool editing = false;

  @override
  void initState() {
    super.initState();
    focus.addListener(() {
      if (!focus.hasFocus) finish();
    });
  }

  void start() {
    input.text = widget.title;
    input.selection = TextSelection.collapsed(offset: input.text.length);
    setState(() => editing = true);
    widget.onHold?.call(true);
    focus.requestFocus();
  }

  void finish({bool save = true}) {
    if (!editing) return;
    final title = input.text.trim();
    setState(() => editing = false);
    widget.onHold?.call(false);
    if (save && title.isNotEmpty && title != widget.title) widget.onSave(title);
  }

  @override
  void dispose() {
    if (editing) widget.onHold?.call(false);
    focus.dispose();
    input.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => editing
      ? CallbackShortcuts(
          bindings: {
            const SingleActivator(LogicalKeyboardKey.escape): () =>
                finish(save: false),
          },
          child: TextField(
            controller: input,
            focusNode: focus,
            maxLength: 160,
            minLines: 1,
            maxLines: widget.compact ? 1 : null,
            keyboardType: widget.compact
                ? TextInputType.text
                : TextInputType.multiline,
            textInputAction: TextInputAction.done,
            style: widget.style,
            onSubmitted: (_) => finish(),
            onTapOutside: (_) => focus.unfocus(),
            decoration: InputDecoration(
              isDense: true,
              counterText: '',
              contentPadding: EdgeInsets.symmetric(
                vertical: widget.compact ? 5 : 8,
                horizontal: 5,
              ),
              border: const OutlineInputBorder(),
            ),
          ),
        )
      : InkWell(
          onTap: start,
          mouseCursor: SystemMouseCursors.text,
          child: Padding(
            padding: EdgeInsets.symmetric(
              vertical: widget.compact ? 5 : 8,
              horizontal: 2,
            ),
            child: Text(
              widget.title,
              style: widget.style,
              maxLines: widget.compact ? 1 : null,
              overflow: widget.compact ? TextOverflow.ellipsis : null,
            ),
          ),
        );
}

Future<String?> textPrompt(
  BuildContext context,
  String title,
  String label, [
  String initial = '',
]) => showDialog<String>(
  context: context,
  builder: (_) => _TextPrompt(title, label, initial),
);

class _TextPrompt extends StatefulWidget {
  const _TextPrompt(this.title, this.label, this.initial);
  final String title;
  final String label;
  final String initial;

  @override
  State<_TextPrompt> createState() => _TextPromptState();
}

class _TextPromptState extends State<_TextPrompt> {
  late final input = TextEditingController(text: widget.initial);

  @override
  void dispose() {
    input.dispose();
    super.dispose();
  }

  void save() {
    final text = input.text.trim();
    if (text.isNotEmpty) Navigator.pop(context, text);
  }

  @override
  Widget build(BuildContext context) => CompactDialog(
    title: widget.title,
    content: TextField(
      controller: input,
      autofocus: true,
      maxLength: 160,
      decoration: compactField(widget.label),
      onSubmitted: (_) => save(),
    ),
    actions: [
      TextButton(
        onPressed: () => Navigator.pop(context),
        child: const Text('取消'),
      ),
      FilledButton(onPressed: save, child: const Text('保存')),
    ],
  );
}

class NewTaskDialog extends StatefulWidget {
  const NewTaskDialog({super.key, this.initial = ''});
  final String initial;

  @override
  State<NewTaskDialog> createState() => _NewTaskDialogState();
}

class _NewTaskDialogState extends State<NewTaskDialog> {
  late final title = TextEditingController(text: widget.initial);
  final step = TextEditingController();
  final steps = <(String, String)>[];

  @override
  void dispose() {
    title.dispose();
    step.dispose();
    super.dispose();
  }

  void addStep() {
    final content = step.text.trim();
    if (content.isEmpty) return;
    setState(() => steps.add((randomKey(5), content)));
    step.clear();
  }

  void save() {
    final content = title.text.trim();
    if (content.isEmpty) return;
    addStep();
    Navigator.pop(
      context,
      TodoDraft(content, steps.map((item) => item.$2).toList()),
    );
  }

  @override
  Widget build(BuildContext context) => CompactDialog(
    title: '新建待办',
    width: 390,
    content: Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        TextField(
          controller: title,
          autofocus: true,
          maxLength: 160,
          decoration: compactField('待办名称'),
          onSubmitted: (_) => save(),
        ),
        const SizedBox(height: 6),
        if (steps.isNotEmpty)
          ReorderableListView.builder(
            padding: EdgeInsets.zero,
            buildDefaultDragHandles: false,
            proxyDecorator: rowProxy,
            shrinkWrap: true,
            physics: const NeverScrollableScrollPhysics(),
            itemCount: steps.length,
            onReorderItem: (from, to) =>
                setState(() => steps.insert(to, steps.removeAt(from))),
            itemBuilder: (_, index) => Padding(
              key: ValueKey(steps[index].$1),
              padding: const EdgeInsets.only(bottom: 4),
              child: ReorderRow(
                index: steps.length > 1 ? index : null,
                child: _StepSurface(
                  child: ListTile(
                    dense: true,
                    contentPadding: const EdgeInsets.only(left: 8),
                    title: Text(steps[index].$2),
                    trailing: IconButton(
                      tooltip: '移除此步骤',
                      onPressed: () => setState(() => steps.removeAt(index)),
                      icon: const Icon(Icons.close, size: 18),
                    ),
                  ),
                ),
              ),
            ),
          ),
        TextField(
          controller: step,
          maxLength: 160,
          decoration: compactField(
            '添加一步',
            action: IconButton(
              onPressed: addStep,
              tooltip: '添加步骤',
              icon: const Icon(Icons.add, size: 19),
            ),
          ),
          onSubmitted: (_) => addStep(),
        ),
      ],
    ),
    actions: [
      TextButton(
        onPressed: () => Navigator.pop(context),
        child: const Text('取消'),
      ),
      FilledButton(onPressed: save, child: const Text('添加')),
    ],
  );
}
