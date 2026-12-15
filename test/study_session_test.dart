import 'dart:io';

import 'package:flipclock/main.dart';
import 'package:flipclock/study_ui.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:shared_preferences/shared_preferences.dart';

const channel = MethodChannel('flipclock/session');

/// Fake native side: answers `status` from [state] and records every call.
class FakeNative {
  Map<String, Object?> state = {'sessions': <Object?>[], 'active': null, 'permissions': <String, bool>{}, 'dnd': true, 'log': <Object?>[]};
  final calls = <MethodCall>[];

  Future<Object?> handle(MethodCall call) async {
    calls.add(call);
    switch (call.method) {
      case 'status':
        return state;
      case 'saveSessions':
        state = {...state, 'sessions': call.arguments};
        return null;
      case 'endEarly':
        state = {...state, 'active': null};
        return null;
    }
    return null;
  }

  Iterable<String> get methods => calls.map((c) => c.method);
}

void main() {
  late FakeNative native;

  setUpAll(() async {
    final bytes = File('assets/fonts/BebasNeue-Regular.ttf').readAsBytesSync();
    await (FontLoader('Bebas')..addFont(Future.value(ByteData.sublistView(bytes)))).load();
  });

  setUp(() {
    native = FakeNative();
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger.setMockMethodCallHandler(channel, native.handle);
  });

  tearDown(() => TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger.setMockMethodCallHandler(channel, null));

  Future<void> start(WidgetTester tester, [Map<String, Object> prefs = const {}]) async {
    tester.view.physicalSize = const Size(1600, 900);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    SharedPreferences.setMockInitialValues(prefs);
    await tester.pumpWidget(FlipClockApp(prefs: await SharedPreferences.getInstance()));
    await settle(tester);
  }

  testWidgets('a session that starts opens Pomodoro running, with the end time and SOS', (tester) async {
    final now = DateTime.now();
    native.state = {
      ...native.state,
      'active': {'start': now.millisecondsSinceEpoch, 'end': now.add(const Duration(hours: 2)).millisecondsSinceEpoch, 'opensOn': 'pomodoro', 'label': ''},
    };
    await start(tester);

    expect(find.text('POMODORO'), findsOneWidget);
    expect(find.byIcon(Icons.pause_rounded), findsOneWidget); // already running
    expect(find.textContaining('STUDYING UNTIL'), findsOneWidget);
    expect(native.calls.where((c) => c.method == 'setBrightness').last.arguments, 0.35);

    await tester.tap(find.text('SOS'));
    await tester.pump();
    expect(native.methods, contains('sos'));

    // The session ends: the native side says so and the bar goes away, brightness goes back.
    native.state = {...native.state, 'active': null};
    await tester.binding.defaultBinaryMessenger.handlePlatformMessage(channel.name, channel.codec.encodeMethodCall(const MethodCall('changed')), (_) {});
    await settle(tester);
    expect(find.textContaining('STUDYING UNTIL'), findsNothing);
    expect(native.calls.where((c) => c.method == 'setBrightness').last.arguments, isNull);
  });

  testWidgets('a 2 h session opens a 2:00:00 Pomodoro, running; the user\'s own Pomodoro comes back after', (tester) async {
    final now = DateTime.now();
    native.state = {
      ...native.state,
      'active': {'start': now.millisecondsSinceEpoch, 'end': now.add(const Duration(hours: 2)).millisecondsSinceEpoch, 'opensOn': 'pomodoro', 'label': ''},
    };
    await start(tester, {'focus': 40});

    int shown() {
      final t = [for (final c in tester.widgetList<FlipCard>(find.byType(FlipCard))) int.parse(c.text)];
      return t.length == 3 ? t[0] * 3600 + t[1] * 60 + t[2] : t[0] * 60 + t[1];
    }

    expect(find.text('POMODORO'), findsOneWidget);
    expect(find.byIcon(Icons.pause_rounded), findsOneWidget); // running
    expect(shown(), inInclusiveRange(2 * 3600 - 5, 2 * 3600)); // about 2:00:00
    expect(find.text('2'), findsWidgets); // hours card (each flip card draws both halves)

    // Extended by 30 min: the running timer follows the new end.
    native.state = {
      ...native.state,
      'active': {...native.state['active']! as Map, 'end': now.add(const Duration(hours: 2, minutes: 30)).millisecondsSinceEpoch},
    };
    await tester.binding.defaultBinaryMessenger.handlePlatformMessage(channel.name, channel.codec.encodeMethodCall(const MethodCall('changed')), (_) {});
    await settle(tester);
    expect(shown(), inInclusiveRange(2 * 3600 + 30 * 60 - 5, 2 * 3600 + 30 * 60));

    // Session over: the user's own 40 min Pomodoro is back, paused, settings untouched.
    native.state = {...native.state, 'active': null};
    await tester.binding.defaultBinaryMessenger.handlePlatformMessage(channel.name, channel.codec.encodeMethodCall(const MethodCall('changed')), (_) {});
    await settle(tester);
    expect(shown(), 40 * 60);
    expect(find.byIcon(Icons.play_arrow_rounded), findsOneWidget);
    final prefs = await SharedPreferences.getInstance();
    expect(prefs.getInt('focus'), 40);
  });

  testWidgets('add study hours from settings', (tester) async {
    await start(tester);
    await tester.tapAt(const Offset(400, 40));
    await settle(tester);
    await tester.ensureVisible(find.text('Add study hours'));
    await tester.tap(find.text('Add study hours'));
    await settle(tester);
    expect(find.text('Add study hours'), findsNWidgets(2)); // tile + editor title

    await tester.enterText(find.byType(TextField), 'Economics');
    await tester.tap(find.text('Save'));
    await settle(tester);

    final saved = native.calls.lastWhere((c) => c.method == 'saveSessions').arguments as List;
    final s = saved.single as Map;
    expect(s['label'], 'Economics');
    expect(s['days'], [1, 2, 3, 4, 5]);
    expect(s['start'], 18 * 60);
    expect(s['end'], 20 * 60);
    expect(s['opensOn'], 'pomodoro');
    expect(find.textContaining('Mon, Tue, Wed, Thu, Fri'), findsOneWidget);
  });

  testWidgets('early exit needs a 5 s hold, the sentence, and a 30 s wait', (tester) async {
    bool? result;
    await tester.pumpWidget(
      MaterialApp(
        home: Builder(
          builder: (context) => TextButton(
            onPressed: () async => result = await showDialog<bool>(context: context, builder: (_) => const EarlyExitDialog()),
            child: const Text('open'),
          ),
        ),
      ),
    );
    await tester.tap(find.text('open'));
    await tester.pumpAndSettle();

    // Letting go early starts over.
    var g = await tester.startGesture(tester.getCenter(find.byKey(const Key('holdToLeave'))));
    await tester.pump(const Duration(seconds: 3));
    await g.up();
    await tester.pump(const Duration(seconds: 3));
    expect(find.byKey(const Key('holdToLeave')), findsOneWidget);

    g = await tester.startGesture(tester.getCenter(find.byKey(const Key('holdToLeave'))));
    await tester.pump(const Duration(milliseconds: 5100));
    await g.up();
    await tester.pump();
    expect(find.text(EarlyExitDialog.sentence), findsOneWidget);

    await tester.enterText(find.byType(TextField), 'i am choosing to stop studying');
    await tester.pump();
    expect(tester.widget<FilledButton>(find.byType(FilledButton)).onPressed, isNull);
    await tester.enterText(find.byType(TextField), 'I am choosing to stop studying early.');
    await tester.pump();
    await tester.tap(find.text('Next'));
    await tester.pump(const Duration(seconds: 10));
    expect(tester.widget<FilledButton>(find.byType(FilledButton)).onPressed, isNull);
    await tester.pump(const Duration(seconds: 21));
    await tester.tap(find.text('End session'));
    await tester.pumpAndSettle();
    expect(result, isTrue);
  });
}

// pumpAndSettle never returns on the clock: its ticker schedules a frame every 200ms.
Future<void> settle(WidgetTester tester) async {
  for (var i = 0; i < 20; i++) {
    await tester.pump(const Duration(milliseconds: 100));
  }
}
