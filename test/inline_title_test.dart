import 'package:do_it/task_views.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';

void main() {
  testWidgets(
    'editing a long task title wraps text and disables swipe deletion',
    (tester) async {
      const title =
          'A long task title that needs more than one line to display';
      var deleted = false;
      String? saved;
      await tester.pumpWidget(
        MaterialApp(
          theme: ThemeData(platform: TargetPlatform.windows),
          home: Scaffold(
            body: Align(
              alignment: Alignment.topLeft,
              child: SizedBox(
                width: 320,
                child: TaskTile(
                  task: {'id': 'task', 'title': title, 'done': false},
                  steps: const [],
                  onComplete: () {},
                  onStep: null,
                  onRename: (value) => saved = value,
                  onDelete: () => deleted = true,
                ),
              ),
            ),
          ),
        ),
      );
      await tester.tap(find.text(title));
      await tester.pumpAndSettle();
      expect(tester.widget<TextField>(find.byType(TextField)).maxLines, isNull);
      expect(
        tester.widget<Dismissible>(find.byType(Dismissible)).direction,
        DismissDirection.none,
      );
      await tester.drag(find.byType(TextField), const Offset(220, 0));
      await tester.pumpAndSettle();
      expect(deleted, isFalse);
      await tester.enterText(find.byType(TextField), 'Updated title');
      await tester.testTextInput.receiveAction(TextInputAction.done);
      await tester.pumpAndSettle();
      expect(saved, 'Updated title');
      expect(
        tester.widget<Dismissible>(find.byType(Dismissible)).direction,
        DismissDirection.horizontal,
      );
    },
  );
}
