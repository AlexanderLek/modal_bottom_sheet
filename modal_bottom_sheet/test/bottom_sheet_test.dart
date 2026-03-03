import 'package:flutter/cupertino.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:modal_bottom_sheet/modal_bottom_sheet.dart';

void main() {
  group(
    'Route.mainState are well-controlled by `mainState`',
    () {
      Future<void> testInitStateAndDispose(
        WidgetTester tester,
        Future<void> Function(BuildContext context, WidgetBuilder builder)
            onPressed,
      ) async {
        int initState = 0, dispose = 0;
        await _pumpWidget(
          tester: tester,
          onPressed: (context) => onPressed(
            context,
            (_) => _TestWidget(
              onInitState: () => initState++,
              onDispose: () => dispose++,
            ),
          ),
        );
        expect(initState, 0);
        await tester.tap(_textButtonWithText('Press me'));
        await tester.pumpAndSettle();
        expect(initState, 1);
        expect(dispose, 0);
        await tester.tap(_textButtonWithText('TestWidget push'));
        await tester.pumpAndSettle();
        expect(initState, 1);
        expect(dispose, 0);
        await tester.tap(_textButtonWithText('TestWidget pushed pop'));
        await tester.pumpAndSettle();
        expect(initState, 1);
        expect(dispose, 0);
        await tester.tap(_textButtonWithText('TestWidget pop'));
        await tester.pumpAndSettle();
        expect(initState, 1);
        expect(dispose, 1);
      }

      testWidgets('with showCupertinoModalBottomSheet', (tester) {
        return testInitStateAndDispose(
          tester,
          (context, builder) => showCupertinoModalBottomSheet(
            context: context,
            builder: builder,
          ),
        );
      });
      testWidgets('with showMaterialModalBottomSheet', (tester) {
        return testInitStateAndDispose(
          tester,
          (context, builder) => showMaterialModalBottomSheet(
            context: context,
            builder: builder,
          ),
        );
      });
    },
  );

  testWidgets(
    'inner scroll keeps moving up without lifting finger after sheet fully expands',
    (tester) async {
      ScrollController? modalController;

      await _pumpWidget(
        tester: tester,
        onPressed: (context) {
          showMaterialModalBottomSheet<void>(
            context: context,
            builder: (context) {
              final controller = ModalScrollController.of(context)!;
              modalController = controller;
              return Material(
                child: ListView.builder(
                  controller: controller,
                  itemCount: 200,
                  itemBuilder: (_, index) => SizedBox(
                    height: 56,
                    child: Text('Item $index'),
                  ),
                ),
              );
            },
          );
        },
      );

      await tester.tap(_textButtonWithText('Press me'));
      await tester.pumpAndSettle();
      expect(modalController, isNotNull);

      final gesture = await tester.startGesture(
        tester.getCenter(find.text('Item 3')),
      );
      await gesture.moveBy(Offset(0, 120));
      await tester.pump(Duration(milliseconds: 16));
      await gesture.moveBy(Offset(0, -260));
      await tester.pump(Duration(milliseconds: 16));

      final beforeContinueUp = modalController!.offset;
      await gesture.moveBy(Offset(0, -120));
      await tester.pump(Duration(milliseconds: 16));
      final afterContinueUp = modalController!.offset;

      await gesture.up();
      await tester.pumpAndSettle();

      expect(afterContinueUp, greaterThan(beforeContinueUp));
    },
  );

  testWidgets(
    'bar modal keeps inner scroll moving up without lifting finger',
    (tester) async {
      ScrollController? modalController;

      await _pumpWidget(
        tester: tester,
        onPressed: (context) {
          showBarModalBottomSheet<void>(
            context: context,
            expand: true,
            builder: (context) {
              final controller = ModalScrollController.of(context)!;
              modalController = controller;
              return Material(
                child: ListView.builder(
                  controller: controller,
                  physics: ClampingScrollPhysics(),
                  itemCount: 200,
                  itemBuilder: (_, index) => SizedBox(
                    height: 56,
                    child: Text('Item $index'),
                  ),
                ),
              );
            },
          );
        },
      );

      await tester.tap(_textButtonWithText('Press me'));
      await tester.pumpAndSettle();
      expect(modalController, isNotNull);

      final gesture = await tester.startGesture(
        tester.getCenter(find.text('Item 3')),
      );
      await gesture.moveBy(Offset(0, 140));
      await tester.pump(Duration(milliseconds: 16));
      await gesture.moveBy(Offset(0, -320));
      await tester.pump(Duration(milliseconds: 16));

      final beforeContinueUp = modalController!.offset;
      await gesture.moveBy(Offset(0, -120));
      await tester.pump(Duration(milliseconds: 16));
      final afterContinueUp = modalController!.offset;

      await gesture.up();
      await tester.pumpAndSettle();

      expect(afterContinueUp, greaterThan(beforeContinueUp));
    },
  );
}

Future<void> _pumpWidget({
  required WidgetTester tester,
  required void Function(BuildContext context) onPressed,
}) {
  return tester.pumpWidget(
    MaterialApp(
      home: Builder(
        builder: (context) => Scaffold(
          body: Center(
            child: TextButton(
              onPressed: () => onPressed(context),
              child: Text('Press me'),
            ),
          ),
        ),
      ),
    ),
  );
}

Finder _textButtonWithText(String text) {
  return find.widgetWithText(TextButton, text);
}

class _TestWidget extends StatefulWidget {
  const _TestWidget({
    this.onInitState,
    this.onDispose,
  });

  final VoidCallback? onInitState;
  final VoidCallback? onDispose;

  @override
  State<_TestWidget> createState() => _TestWidgetState();
}

class _TestWidgetState extends State<_TestWidget> {
  @override
  void initState() {
    super.initState();
    widget.onInitState?.call();
  }

  @override
  void dispose() {
    widget.onDispose?.call();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      body: Column(
        mainAxisAlignment: MainAxisAlignment.center,
        children: [
          TextButton(
            onPressed: () => Navigator.of(context).push(
              defaultPageRoute(
                targetPlatform: Theme.of(context).platform,
                builder: (context) => Scaffold(
                  body: Center(
                    child: TextButton(
                      onPressed: () => Navigator.of(context).pop(),
                      child: Text('TestWidget pushed pop'),
                    ),
                  ),
                ),
              ),
            ),
            child: Text('TestWidget push'),
          ),
          TextButton(
            onPressed: () => Navigator.of(context).pop(),
            child: Text('TestWidget pop'),
          ),
        ],
      ),
    );
  }
}

PageRoute<T> defaultPageRoute<T>({
  required TargetPlatform targetPlatform,
  required WidgetBuilder builder,
  RouteSettings? settings,
  bool maintainState = true,
  bool fullscreenDialog = false,
}) {
  switch (targetPlatform) {
    case TargetPlatform.iOS:
    case TargetPlatform.macOS:
      return CupertinoPageRoute<T>(
        builder: builder,
        settings: settings,
        maintainState: maintainState,
        fullscreenDialog: fullscreenDialog,
      );
    default:
      return MaterialPageRoute<T>(
        builder: builder,
        settings: settings,
        maintainState: maintainState,
        fullscreenDialog: fullscreenDialog,
      );
  }
}
