import 'dart:io';

import 'package:flipclock/main.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:shared_preferences/shared_preferences.dart';

void main() {
  setUpAll(() async {
    for (final (family, file) in [
      ('Bebas', 'BebasNeue'),
      ('Anton', 'Anton'),
      ('ShareTechMono', 'ShareTechMono'),
      ('RubikMonoOne', 'RubikMonoOne'),
      ('DMSerif', 'DMSerifDisplay'),
    ]) {
      final bytes = File('assets/fonts/$file-Regular.ttf').readAsBytesSync();
      await (FontLoader(family)..addFont(Future.value(ByteData.sublistView(bytes)))).load();
    }
  });

  test('stepFive snaps to multiples of 5 and clamps', () {
    expect(stepFive(25, 1, 120), 30);
    expect(stepFive(25, -1, 120), 20);
    expect(stepFive(26, 1, 120), 30);
    expect(stepFive(26, -1, 120), 25);
    expect(stepFive(5, -1, 120), 5);
    expect(stepFive(120, 1, 120), 120);
  });

  testWidgets('swipe between pages, settings edit pomodoro focus time', (tester) async {
    tester.view.physicalSize = const Size(1600, 720);
    tester.view.devicePixelRatio = 2;
    addTearDown(tester.view.reset);
    tester.binding.defaultBinaryMessenger.setMockStreamHandler(
      batteryChannel,
      MockStreamHandler.inline(onListen: (_, sink) => sink.success({'level': 80, 'charging': false})),
    );
    SharedPreferences.setMockInitialValues({});
    final prefs = await SharedPreferences.getInstance();
    await tester.pumpWidget(FlipClockApp(prefs: prefs));
    await tester.pump();

    // Center = clock, with live battery from the platform stream.
    await tester.pump();
    expect(find.text('80%'), findsOneWidget);
    expect(find.text('STOPWATCH'), findsNothing);
    expect(find.text('POMODORO'), findsNothing);

    // Swipe left -> pomodoro on the right.
    await tester.fling(find.byType(FlipClockApp), const Offset(-600, 0), 2000);
    await settle(tester);
    expect(find.text('POMODORO'), findsOneWidget);
    expect(find.text('25'), findsWidgets);

    // One tap anywhere opens settings; bump focus 25 -> 26.
    await tester.tapAt(const Offset(400, 40));
    await settle(tester);
    expect(find.text('25 min'), findsOneWidget);
    await tester.tap(find.byIcon(Icons.add).first);
    await tester.pump();
    expect(find.text('30 min'), findsOneWidget);

    // Pick a theme from the swatch list.
    await tester.tap(find.text('Paper'));
    await tester.pump();
    expect(prefs.getInt('theme'), 2);

    // Pick a font.
    await tester.ensureVisible(find.byTooltip('Mono'));
    await tester.tap(find.byTooltip('Mono'));
    await tester.pump();
    expect(prefs.getInt('font'), 2);

    await tester.tapAt(const Offset(10, 10)); // dismiss
    await settle(tester);
    expect(find.text('30'), findsWidgets);

    // Swipe right twice -> stopwatch on the left.
    for (var i = 0; i < 2; i++) {
      await tester.fling(find.byType(FlipClockApp), const Offset(600, 0), 2000);
      await settle(tester);
    }
    expect(find.text('STOPWATCH'), findsOneWidget);
  });
}

// pumpAndSettle never returns: the clock ticker schedules a frame every 200ms.
Future<void> settle(WidgetTester tester) async {
  for (var i = 0; i < 20; i++) {
    await tester.pump(const Duration(milliseconds: 100));
  }
}

