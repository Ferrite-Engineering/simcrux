// Copyright 2026 Ferrite Engineering LLC
// SPDX-License-Identifier: Apache-2.0

import 'package:crux_ide_layout/crux_ide_layout.dart';
import 'package:crux_material/crux_material.dart';
import 'package:crux_workspace/crux_workspace.dart' as crux;
import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:simcrux/core/shortcuts/shortcut_bindings_provider.dart';
import 'package:simcrux/core/shortcuts/shortcut_manager_widget.dart';
import 'package:simcrux/core/shortcuts/simcrux_action.dart';

/// Send the platform-appropriate modifier (Cmd on macOS, Ctrl
/// otherwise) wrapped around [trigger]. Matches the
/// `defaultBindings()` rule.
Future<void> _sendModifiedKey(
  WidgetTester tester,
  LogicalKeyboardKey trigger,
) async {
  final isMac = defaultTargetPlatform == TargetPlatform.macOS;
  final modifier = isMac
      ? LogicalKeyboardKey.metaLeft
      : LogicalKeyboardKey.controlLeft;
  await tester.sendKeyDownEvent(modifier);
  await tester.sendKeyDownEvent(trigger);
  await tester.sendKeyUpEvent(trigger);
  await tester.sendKeyUpEvent(modifier);
}

void main() {
  testWidgets('fires handler when a bound shortcut is pressed', (tester) async {
    var fired = 0;
    await tester.pumpWidget(
      ProviderScope(
        child: MaterialApp(
          home: ShortcutManagerWidget(
            handlers: <SimcruxAction, VoidCallback>{
              SimcruxAction.openProject: () => fired++,
            },
            child: const Scaffold(
              body: Focus(autofocus: true, child: SizedBox.shrink()),
            ),
          ),
        ),
      ),
    );
    await tester.pump();

    await _sendModifiedKey(tester, LogicalKeyboardKey.keyO);
    await tester.pump();

    expect(fired, equals(1));
  });

  testWidgets('does not throw when no handler is registered', (tester) async {
    await tester.pumpWidget(
      const ProviderScope(
        child: MaterialApp(
          home: ShortcutManagerWidget(
            child: Scaffold(
              body: Focus(autofocus: true, child: SizedBox.shrink()),
            ),
          ),
        ),
      ),
    );
    await tester.pump();
    await _sendModifiedKey(tester, LogicalKeyboardKey.keyO);
    await tester.pump();
    expect(tester.takeException(), isNull);
  });

  group('Cross-probe Selection (Cmd/Ctrl+Shift+Enter)', () {
    Future<void> sendChord(WidgetTester tester) async {
      final isMac = defaultTargetPlatform == TargetPlatform.macOS;
      final modifier = isMac
          ? LogicalKeyboardKey.metaLeft
          : LogicalKeyboardKey.controlLeft;
      await tester.sendKeyDownEvent(modifier);
      await tester.sendKeyDownEvent(LogicalKeyboardKey.shiftLeft);
      await tester.sendKeyDownEvent(LogicalKeyboardKey.enter);
      await tester.sendKeyUpEvent(LogicalKeyboardKey.enter);
      await tester.sendKeyUpEvent(LogicalKeyboardKey.shiftLeft);
      await tester.sendKeyUpEvent(modifier);
    }

    /// Mounts the manager with [body] and an observer above it that counts
    /// the Enter key-downs the manager did NOT handle, which is what a text
    /// field would see.
    Future<({int Function() fired, int Function() leftToTheField})> pump(
      WidgetTester tester,
      Widget body,
    ) async {
      var fired = 0;
      var leftToTheField = 0;
      await tester.pumpWidget(
        ProviderScope(
          child: MaterialApp(
            home: Focus(
              onKeyEvent: (node, event) {
                if (event is KeyDownEvent &&
                    event.logicalKey == LogicalKeyboardKey.enter) {
                  leftToTheField++;
                }
                return KeyEventResult.ignored;
              },
              child: ShortcutManagerWidget(
                handlers: <SimcruxAction, VoidCallback>{
                  SimcruxAction.crossProbeSelection: () => fired++,
                },
                child: Scaffold(body: body),
              ),
            ),
          ),
        ),
      );
      await tester.pump();
      return (fired: () => fired, leftToTheField: () => leftToTheField);
    }

    testWidgets('fires the command when nothing takes text', (tester) async {
      final seen = await pump(
        tester,
        const Focus(autofocus: true, child: SizedBox.shrink()),
      );

      await sendChord(tester);
      await tester.pump();

      expect(seen.fired(), 1);
      expect(seen.leftToTheField(), 0, reason: 'the command took the key');
    });

    testWidgets('is ignored in a focused text field: nothing is sent and the '
        'field is left the key', (tester) async {
      final controller = TextEditingController();
      addTearDown(controller.dispose);
      final seen = await pump(
        tester,
        TextField(controller: controller, autofocus: true, maxLines: null),
      );
      await tester.tap(find.byType(TextField));
      await tester.pump();

      await sendChord(tester);
      await tester.pump();

      expect(seen.fired(), 0);
      expect(
        seen.leftToTheField(),
        1,
        reason: 'the chord ends in Enter, which the field uses',
      );
    });

    testWidgets('a remapped chord is ignored in a text field too', (
      tester,
    ) async {
      final controller = TextEditingController();
      addTearDown(controller.dispose);
      var fired = 0;
      var leftToTheField = 0;
      final container = ProviderContainer();
      addTearDown(container.dispose);
      // The user moved the command to Cmd/Ctrl+Alt+Enter.
      container
          .read(shortcutBindingsProvider.notifier)
          .setBinding(
            SimcruxAction.crossProbeSelection,
            SingleActivator(
              LogicalKeyboardKey.enter,
              control: defaultTargetPlatform != TargetPlatform.macOS,
              meta: defaultTargetPlatform == TargetPlatform.macOS,
              alt: true,
            ),
          );
      await tester.pumpWidget(
        UncontrolledProviderScope(
          container: container,
          child: MaterialApp(
            home: Focus(
              onKeyEvent: (node, event) {
                if (event is KeyDownEvent &&
                    event.logicalKey == LogicalKeyboardKey.enter) {
                  leftToTheField++;
                }
                return KeyEventResult.ignored;
              },
              child: ShortcutManagerWidget(
                handlers: <SimcruxAction, VoidCallback>{
                  SimcruxAction.crossProbeSelection: () => fired++,
                },
                child: Scaffold(
                  body: TextField(
                    controller: controller,
                    autofocus: true,
                    maxLines: null,
                  ),
                ),
              ),
            ),
          ),
        ),
      );
      await tester.pump();
      await tester.tap(find.byType(TextField));
      await tester.pump();

      final isMac = defaultTargetPlatform == TargetPlatform.macOS;
      final modifier = isMac
          ? LogicalKeyboardKey.metaLeft
          : LogicalKeyboardKey.controlLeft;
      await tester.sendKeyDownEvent(modifier);
      await tester.sendKeyDownEvent(LogicalKeyboardKey.altLeft);
      await tester.sendKeyDownEvent(LogicalKeyboardKey.enter);
      await tester.sendKeyUpEvent(LogicalKeyboardKey.enter);
      await tester.sendKeyUpEvent(LogicalKeyboardKey.altLeft);
      await tester.sendKeyUpEvent(modifier);
      await tester.pump();

      expect(fired, 0);
      expect(leftToTheField, 1);
    });
  });

  testWidgets('passes plain letter through when text field has focus '
      '(no Ctrl/Cmd)', (tester) async {
    var fired = 0;
    final controller = TextEditingController();
    addTearDown(controller.dispose);

    await tester.pumpWidget(
      ProviderScope(
        child: MaterialApp(
          home: ShortcutManagerWidget(
            handlers: <SimcruxAction, VoidCallback>{
              SimcruxAction.openProject: () => fired++,
            },
            child: Scaffold(
              body: TextField(
                controller: controller,
                autofocus: true,
              ),
            ),
          ),
        ),
      ),
    );
    await tester.pump();
    await tester.tap(find.byType(TextField));
    await tester.pump();

    // Plain 'o' (no Ctrl/Cmd) — the text field should receive it; the
    // shortcut manager must NOT fire openProject.
    await tester.sendKeyEvent(LogicalKeyboardKey.keyO);
    await tester.pump();

    expect(fired, equals(0));
  });

  testWidgets(
    'conflict precedence: a freshly remapped action wins the contested chord',
    (tester) async {
      var runFired = false;
      var reRunFired = false;
      await tester.pumpWidget(
        ProviderScope(
          child: MaterialApp(
            home: ShortcutManagerWidget(
              handlers: <SimcruxAction, VoidCallback>{
                SimcruxAction.runRegression: () => runFired = true,
                SimcruxAction.reRunSelected: () => reRunFired = true,
              },
              child: const Scaffold(
                body: Focus(autofocus: true, child: SizedBox.shrink()),
              ),
            ),
          ),
        ),
      );
      await tester.pump();

      // runRegression holds F5 by default. Remap reRunSelected ONTO it
      // (reRunSelected becomes the customized interloper). Reuse runRegression's
      // own activator so the test tracks the default, whatever it is.
      final container = ProviderScope.containerOf(
        tester.element(find.byType(ShortcutManagerWidget)),
      );
      final runChord = container.read(
        shortcutBindingsProvider,
      )[SimcruxAction.runRegression]!;
      container
          .read(shortcutBindingsProvider.notifier)
          .setBinding(SimcruxAction.reRunSelected, runChord);
      await tester.pump();

      await tester.sendKeyEvent(LogicalKeyboardKey.f5);
      await tester.pump();

      // The user's remap fires; the default owner is shadowed (does not fire).
      expect(reRunFired, isTrue);
      expect(runFired, isFalse);
    },
  );

  group('a bare Space or Enter binding', () {
    // Space and Enter are how keyboard and screen-reader users activate the
    // focused control. A user binding either one to an action must not take
    // them away from buttons; away from a control the binding still fires.
    Future<(int Function(), int Function())> pumpWithSpaceBound(
      WidgetTester tester, {
      required bool focusButton,
      LogicalKeyboardKey key = LogicalKeyboardKey.space,
    }) async {
      var fired = 0;
      var pressed = 0;
      await tester.pumpWidget(
        ProviderScope(
          child: MaterialApp(
            home: ShortcutManagerWidget(
              handlers: <SimcruxAction, VoidCallback>{
                SimcruxAction.runRegression: () => fired++,
              },
              child: Scaffold(
                body: Column(
                  children: [
                    TextButton(
                      autofocus: focusButton,
                      onPressed: () => pressed++,
                      child: const Text('Run'),
                    ),
                    Focus(
                      autofocus: !focusButton,
                      child: const SizedBox(width: 10, height: 10),
                    ),
                  ],
                ),
              ),
            ),
          ),
        ),
      );
      await tester.pump();
      ProviderScope.containerOf(
            tester.element(find.byType(ShortcutManagerWidget)),
          )
          .read(shortcutBindingsProvider.notifier)
          .setBinding(SimcruxAction.runRegression, SingleActivator(key));
      await tester.pump();
      return (() => fired, () => pressed);
    }

    testWidgets('Space activates the focused button instead', (tester) async {
      final (fired, pressed) = await pumpWithSpaceBound(
        tester,
        focusButton: true,
      );
      await tester.sendKeyEvent(LogicalKeyboardKey.space);
      await tester.pump();
      expect(pressed(), 1);
      expect(fired(), 0);
    });

    testWidgets('Enter activates the focused button instead', (tester) async {
      final (fired, pressed) = await pumpWithSpaceBound(
        tester,
        focusButton: true,
        key: LogicalKeyboardKey.enter,
      );
      await tester.sendKeyEvent(LogicalKeyboardKey.enter);
      await tester.pump();
      expect(pressed(), 1);
      expect(fired(), 0);
    });

    testWidgets('still fires when focus is not on a control', (tester) async {
      final (fired, pressed) = await pumpWithSpaceBound(
        tester,
        focusButton: false,
      );
      await tester.sendKeyEvent(LogicalKeyboardKey.space);
      await tester.pump();
      expect(fired(), 1);
      expect(pressed(), 0);
    });
  });

  group('a bare Escape binding (Cancel Regression)', () {
    // The app mounts the manager in MaterialApp's builder, above the
    // Navigator, so it sees a key before an open popup does. Escape is bound
    // to Cancel Regression by default; on an open menu it must close the
    // menu, not cancel. See crux-shared#27.
    Future<int Function()> pumpAboveNavigator(
      WidgetTester tester, {
      bool Function(SimcruxAction action)? isEnabled,
    }) async {
      var cancelled = 0;
      await tester.pumpWidget(
        ProviderScope(
          child: MaterialApp(
            builder: (context, child) => ShortcutManagerWidget(
              handlers: <SimcruxAction, VoidCallback>{
                SimcruxAction.cancelRegression: () => cancelled++,
              },
              isEnabled: isEnabled,
              child: child!,
            ),
            home: Scaffold(
              body: Builder(
                builder: (context) => TextButton(
                  autofocus: true,
                  onPressed: () => showMenu<int>(
                    context: context,
                    position: RelativeRect.fill,
                    items: const [
                      PopupMenuItem<int>(value: 1, child: Text('Re-run')),
                    ],
                  ),
                  child: const Text('Menu'),
                ),
              ),
            ),
          ),
        ),
      );
      await tester.pump();
      return () => cancelled;
    }

    testWidgets('Escape on an open menu closes it and does not cancel', (
      tester,
    ) async {
      final cancelled = await pumpAboveNavigator(tester);
      await tester.tap(find.text('Menu'));
      await tester.pumpAndSettle();
      expect(find.text('Re-run'), findsOneWidget);

      await tester.sendKeyEvent(LogicalKeyboardKey.escape);
      await tester.pumpAndSettle();

      expect(find.text('Re-run'), findsNothing);
      expect(cancelled(), 0);
    });

    // A tab-modal dialog is pushed on the tab's own navigator, inside the
    // screen's route, which stays current: Escape must close the dialog and
    // not also cancel the regression behind it.
    testWidgets('Escape in a tab dialog closes it and does not cancel', (
      tester,
    ) async {
      var cancelled = 0;
      final navigators = crux.CruxTabNavigators();
      final key = navigators.keyFor(crux.TabId.generate());
      await tester.pumpWidget(
        ProviderScope(
          child: MaterialApp(
            builder: (context, child) => ShortcutManagerWidget(
              handlers: <SimcruxAction, VoidCallback>{
                SimcruxAction.cancelRegression: () => cancelled++,
              },
              child: child!,
            ),
            home: Scaffold(
              body: crux.CruxTabNavigatorHost(
                navigatorKey: key,
                builder: (_) => Builder(
                  builder: (context) => TextButton(
                    autofocus: true,
                    onPressed: () => showCruxDialog<void>(
                      context: context,
                      navigator: key.currentState,
                      builder: (_) => Dialog(
                        child: TextButton(
                          autofocus: true,
                          onPressed: () {},
                          child: const Text('In dialog'),
                        ),
                      ),
                    ),
                    child: const Text('Open'),
                  ),
                ),
              ),
            ),
          ),
        ),
      );
      await tester.pump();
      await tester.tap(find.text('Open'));
      await tester.pumpAndSettle();
      expect(find.text('In dialog'), findsOneWidget);

      await tester.sendKeyEvent(LogicalKeyboardKey.escape);
      await tester.pumpAndSettle();

      expect(find.text('In dialog'), findsNothing);
      expect(cancelled, 0);
    });

    // A pushed page route (not a popup) on the tab's navigator is the case
    // `_isPopupFocused` cannot see.
    testWidgets('Escape in a page pushed on a tab navigator does not cancel', (
      tester,
    ) async {
      var cancelled = 0;
      final key = crux.CruxTabNavigators().keyFor(crux.TabId.generate());
      await tester.pumpWidget(
        ProviderScope(
          child: MaterialApp(
            builder: (context, child) => ShortcutManagerWidget(
              handlers: <SimcruxAction, VoidCallback>{
                SimcruxAction.cancelRegression: () => cancelled++,
              },
              child: child!,
            ),
            home: Scaffold(
              body: crux.CruxTabNavigatorHost(
                navigatorKey: key,
                builder: (_) => Builder(
                  builder: (context) => TextButton(
                    autofocus: true,
                    onPressed: () => key.currentState!.push<void>(
                      MaterialPageRoute<void>(
                        builder: (_) => Scaffold(
                          body: TextButton(
                            autofocus: true,
                            onPressed: () {},
                            child: const Text('On page'),
                          ),
                        ),
                      ),
                    ),
                    child: const Text('Open'),
                  ),
                ),
              ),
            ),
          ),
        ),
      );
      await tester.pump();
      await tester.tap(find.text('Open'));
      await tester.pumpAndSettle();
      expect(find.text('On page'), findsOneWidget);

      await tester.sendKeyEvent(LogicalKeyboardKey.escape);
      await tester.pumpAndSettle();

      expect(cancelled, 0);
    });

    testWidgets('Escape with no popup open still cancels', (tester) async {
      final cancelled = await pumpAboveNavigator(tester);
      await tester.sendKeyEvent(LogicalKeyboardKey.escape);
      await tester.pump();
      expect(cancelled(), 1);
    });

    testWidgets('Escape does not fire Cancel Regression while it is disabled', (
      tester,
    ) async {
      final cancelled = await pumpAboveNavigator(
        tester,
        isEnabled: (action) => action != SimcruxAction.cancelRegression,
      );
      await tester.sendKeyEvent(LogicalKeyboardKey.escape);
      await tester.pump();
      expect(cancelled(), 0);
    });
  });
}
