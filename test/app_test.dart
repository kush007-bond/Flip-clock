import 'dart:io';

import 'package:flipclock/main.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:shared_preferences/shared_preferences.dart';

void main() {
  setUpAll(() async {
    final bytes = File('assets/fonts/BebasNeue-Regular.ttf').readAsBytesSync();
    await (FontLoader('Bebas')..addFont(Future.value(ByteData.sublistView(bytes)))).load();
  });

  testWidgets('swipe between pages, settings edit pomodoro focus time', (tester) async {
    tester.view.physicalSize = const Size(1600, 720);
    tester.view.devicePixelRatio = 2;
    addTearDown(tester.view.reset);
    SharedPreferences.setMockInitialValues({});
    await tester.pumpWidget(FlipClockApp(prefs: await SharedPreferences.getInstance()));
    await tester.pump();

    // Center = clock.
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
    expect(find.text('26 min'), findsOneWidget);
    await tester.tapAt(const Offset(10, 10)); // dismiss
    await tester.pump(const Duration(milliseconds: 200)); // dialog gone, 25 -> 26 flip mid-way
    await settle(tester);
    expect(find.text('26'), findsWidgets);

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
