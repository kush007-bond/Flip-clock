import 'dart:async';
import 'dart:convert';
import 'dart:math' as math;

import 'package:flutter/services.dart';
import 'package:material_ui/material_ui.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'session.dart';
import 'study_ui.dart';

const _bg = Colors.black;
const _card = Color(0xFF202020);
const _digit = Color(0xFFE2E2E8);
const _label = Color(0xFF8A8A8A);
const _green = Color(0xFF34C759);

Future<void> main() async {
  WidgetsFlutterBinding.ensureInitialized();
  await SystemChrome.setPreferredOrientations([DeviceOrientation.landscapeLeft, DeviceOrientation.landscapeRight]);
  await SystemChrome.setEnabledSystemUIMode(SystemUiMode.immersiveSticky);
  runApp(FlipClockApp(prefs: await SharedPreferences.getInstance()));
}

class FlipClockApp extends StatelessWidget {
  const FlipClockApp({super.key, required this.prefs, this.session});
  final SharedPreferences prefs;
  final SessionApi? session;

  @override
  Widget build(BuildContext context) => MaterialApp(
        debugShowCheckedModeBanner: false,
        theme: ThemeData(brightness: Brightness.dark, scaffoldBackgroundColor: _bg),
        home: Home(prefs: prefs, session: session ?? SessionApi()),
      );
}

class Home extends StatefulWidget {
  const Home({super.key, required this.prefs, required this.session});
  final SharedPreferences prefs;
  final SessionApi session;

  @override
  State<Home> createState() => _HomeState();
}

class _HomeState extends State<Home> with WidgetsBindingObserver {
  // Pages: 0 stopwatch (left), 1 clock (center), 2 pomodoro (right).
  final _pages = PageController(initialPage: 1);
  late final Timer _ticker;
  final _sw = Stopwatch();

  bool _pomRunning = false, _pomBreak = false;
  DateTime _pomEnd = DateTime.now();
  late Duration _pomLeft = _phaseLen; // only read while paused

  SessionStatus _st = const SessionStatus();
  DateTime _lastRefresh = DateTime(0);
  double? _brightness;

  SharedPreferences get _p => widget.prefs;
  bool get _h24 => _p.getBool('h24') ?? false;
  bool get _showDate => _p.getBool('date') ?? true;
  bool get _showSec => _p.getBool('sec') ?? true;
  int get _focusMin => _p.getInt('focus') ?? 25;
  int get _breakMin => _p.getInt('break') ?? 5;
  Duration get _phaseLen => Duration(minutes: _pomBreak ? _breakMin : _focusMin);
  Duration get _pomRemaining => _pomRunning ? _pomEnd.difference(DateTime.now()) : _pomLeft;

  SessionApi get _api => widget.session;

  @override
  void initState() {
    super.initState();
    _loadPomodoro();
    // ponytail: one 200ms ticker drives all three pages; per-page timers if battery ever matters.
    _ticker = Timer.periodic(const Duration(milliseconds: 200), (_) => setState(_onTick));
    WidgetsBinding.instance.addObserver(this);
    _api.onChanged(_refresh);
    _refresh();
  }

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    _ticker.cancel();
    _pages.dispose();
    super.dispose();
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    if (state == AppLifecycleState.resumed) _refresh();
  }

  void _onTick() {
    _checkPomodoro();
    final a = _st.active;
    if (a == null) return;
    // While a session runs, re-read state once it should have ended, and every 30 s for the battery level.
    final since = DateTime.now().difference(_lastRefresh).inSeconds;
    if (since >= (DateTime.now().isAfter(a.end) ? 2 : 30)) _refresh();
  }

  Future<void> _refresh() async {
    _lastRefresh = DateTime.now();
    final st = await _api.status();
    if (!mounted) return;
    setState(() => _st = st);
    final a = st.active;
    // A session that just started: open on its page, with Pomodoro started fresh (decision 2).
    if (a != null && _p.getInt('sessionHandled') != a.start.millisecondsSinceEpoch) {
      _p.setInt('sessionHandled', a.start.millisecondsSinceEpoch);
      final page = a.opensOn == 'clock' ? 1 : 2;
      if (_pages.hasClients) _pages.jumpToPage(page);
      if (page == 2) {
        setState(() {
          _pomBreak = false;
          _pomRunning = true;
          _pomEnd = DateTime.now().add(_phaseLen);
        });
        _savePomodoro();
      }
    }
    // The g35 has an LCD: lower the brightness during sessions, more on low battery.
    final b = a == null ? null : (st.lowBattery ? 0.12 : 0.35);
    if (b != _brightness) {
      _brightness = b;
      _api.setBrightness(b);
    }
  }

  /// Pomodoro state is saved on every change, so a killed process resumes mid-session (the end time is wall clock).
  void _savePomodoro() => _p.setString('pom', jsonEncode({'running': _pomRunning, 'break': _pomBreak, 'end': _pomEnd.millisecondsSinceEpoch, 'left': _pomLeft.inMilliseconds}));

  void _loadPomodoro() {
    try {
      final m = jsonDecode(_p.getString('pom') ?? '') as Map<String, dynamic>;
      _pomRunning = m['running'] as bool;
      _pomBreak = m['break'] as bool;
      _pomEnd = DateTime.fromMillisecondsSinceEpoch(m['end'] as int);
      _pomLeft = Duration(milliseconds: m['left'] as int);
    } catch (_) {} // nothing saved yet
  }

  void _checkPomodoro() {
    if (!_pomRunning || _pomRemaining > Duration.zero) return;
    _pomBreak = !_pomBreak;
    _pomEnd = DateTime.now().add(_phaseLen);
    _savePomodoro();
    HapticFeedback.vibrate();
    SystemSound.play(SystemSoundType.alert);
  }

  void _pomToggle() => setState(() {
        if (_pomRunning) {
          _pomLeft = _pomRemaining;
        } else {
          _pomEnd = DateTime.now().add(_pomLeft);
        }
        _pomRunning = !_pomRunning;
        _savePomodoro();
      });

  void _pomReset() => setState(() {
        _pomRunning = false;
        _pomBreak = false;
        _pomLeft = _phaseLen;
        _savePomodoro();
      });

  void _swToggle() => setState(() => _sw.isRunning ? _sw.stop() : _sw.start());
  void _swReset() => setState(() => _sw..stop()..reset());

  Future<void> _openSettings() => showDialog(
        context: context,
        barrierColor: Colors.black54,
        builder: (_) => StatefulBuilder(builder: (context, setD) {
          void update(VoidCallback f) {
            setState(f);
            setD(() {});
          }

          Future<void> refreshDialog() async {
            await _refresh();
            if (context.mounted) setD(() {});
          }

          Widget toggle(String title, String key, bool value) => SwitchListTile(
                title: Text(title),
                value: value,
                activeTrackColor: _green,
                activeThumbColor: Colors.white,
                onChanged: (v) => update(() => _p.setBool(key, v)),
              );

          Widget stepper(String title, String key, int value, int max) => ListTile(
                title: Text(title),
                trailing: Row(mainAxisSize: MainAxisSize.min, children: [
                  IconButton(
                    icon: const Icon(Icons.remove),
                    onPressed: value > 1 ? () => update(() => _setMinutes(key, value - 1)) : null,
                  ),
                  SizedBox(width: 56, child: Text('$value min', textAlign: TextAlign.center)),
                  IconButton(
                    icon: const Icon(Icons.add),
                    onPressed: value < max ? () => update(() => _setMinutes(key, value + 1)) : null,
                  ),
                ]),
              );

          Widget header(String t) => Padding(
                padding: const EdgeInsets.fromLTRB(16, 16, 16, 4),
                child: Text(t, style: const TextStyle(color: Color(0xFF9DB4FF), fontWeight: FontWeight.w700, letterSpacing: 1)),
              );

          return Dialog(
            backgroundColor: const Color(0xFF262626),
            shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(16)),
            child: ConstrainedBox(
              constraints: const BoxConstraints(maxWidth: 520),
              child: SingleChildScrollView(
                padding: const EdgeInsets.symmetric(vertical: 8),
                child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                  header('CLOCK'),
                  toggle('24 Hour', 'h24', _h24),
                  toggle('Show date', 'date', _showDate),
                  toggle('Show seconds', 'sec', _showSec),
                  header('POMODORO'),
                  stepper('Focus time', 'focus', _focusMin, 120),
                  stepper('Break time', 'break', _breakMin, 60),
                  header('STUDY HOURS'),
                  StudyHoursSection(api: _api, status: _st, h24: _h24, refresh: refreshDialog),
                ]),
              ),
            ),
          );
        }),
      );

  void _setMinutes(String key, int v) {
    _p.setInt(key, v);
    if (!_pomRunning) _pomLeft = _phaseLen; // paused/idle timer picks up the new length
    _savePomodoro();
  }

  @override
  Widget build(BuildContext context) {
    final now = DateTime.now();
    final active = _st.active;
    return Scaffold(
      body: Stack(children: [
        GestureDetector(
          behavior: HitTestBehavior.opaque,
          onTap: _openSettings,
          child: PageView(
            controller: _pages,
            children: [
              for (final (i, page) in [_stopwatch(), _clock(now), _pomodoro()].indexed)
                AnimatedBuilder(
                  animation: _pages,
                  // Subtle fade + scale as a page slides away from center.
                  builder: (_, child) {
                    final p = _pages.hasClients && _pages.position.haveDimensions ? _pages.page! : 1.0;
                    final d = (p - i).abs().clamp(0.0, 1.0);
                    return Opacity(opacity: 1 - d * 0.6, child: Transform.scale(scale: 1 - d * 0.08, child: child));
                  },
                  child: page,
                ),
            ],
          ),
        ),
        if (active != null)
          Positioned(
            left: 0,
            right: 0,
            bottom: 0,
            child: SessionBar(active: active, h24: _h24, lowBattery: _st.lowBattery, onSos: _api.sos),
          ),
      ]),
    );
  }

  Widget _clock(DateTime now) {
    const days = ['Mon', 'Tue', 'Wed', 'Thu', 'Fri', 'Sat', 'Sun'];
    final h = _h24 ? now.hour.toString().padLeft(2, '0') : '${now.hour % 12 == 0 ? 12 : now.hour % 12}';
    return _Face(
      title: _showDate ? '${now.month}  /  ${now.day}  /  ${days[now.weekday - 1]}' : '',
      left: h,
      right: _two(now.minute),
      corner: _h24 ? null : (now.hour < 12 ? 'AM' : 'PM'),
      seconds: _showSec ? _two(now.second) : null,
    );
  }

  Widget _pomodoro() {
    final s = (_pomRemaining.inMilliseconds / 1000).ceil().clamp(0, 1 << 30);
    return _Face(
      title: _pomBreak ? 'BREAK' : 'POMODORO',
      left: _two(s ~/ 60),
      right: _two(s % 60),
      buttons: [
        _RoundButton(Icons.settings_outlined, _openSettings),
        _RoundButton(Icons.stop_rounded, _pomReset),
        _RoundButton(_pomRunning ? Icons.pause_rounded : Icons.play_arrow_rounded, _pomToggle),
      ],
    );
  }

  Widget _stopwatch() {
    final s = _sw.elapsed.inSeconds;
    return _Face(
      title: 'STOPWATCH',
      left: _two(s ~/ 60), // ponytail: minutes keep counting past 99 (3 digits); hours card if anyone runs it that long
      right: _two(s % 60),
      buttons: [
        _RoundButton(Icons.settings_outlined, _openSettings),
        _RoundButton(Icons.stop_rounded, _swReset),
        _RoundButton(_sw.isRunning ? Icons.pause_rounded : Icons.play_arrow_rounded, _swToggle),
      ],
    );
  }
}

String _two(int n) => n.toString().padLeft(2, '0');

/// Title on top, two big flip cards, optional AM/PM, seconds chip and side buttons.
class _Face extends StatelessWidget {
  const _Face({required this.title, required this.left, required this.right, this.corner, this.seconds, this.buttons});
  final String title, left, right;
  final String? corner, seconds;
  final List<Widget>? buttons;

  @override
  Widget build(BuildContext context) => LayoutBuilder(builder: (context, c) {
        final side = math.min(c.maxHeight * 0.78, (c.maxWidth - 220) / 2);
        final gap = side * 0.045;
        final labelStyle = TextStyle(color: _label, fontSize: side * 0.065, fontWeight: FontWeight.w800, letterSpacing: 1.5);
        final rail = SizedBox(width: 90, child: buttons == null ? null : Column(mainAxisSize: MainAxisSize.min, children: buttons!));
        return Column(mainAxisAlignment: MainAxisAlignment.center, children: [
          SizedBox(height: side * 0.12, child: Center(child: Text(title, style: labelStyle))),
          SizedBox(height: side * 0.02),
          Row(mainAxisAlignment: MainAxisAlignment.center, children: [
            const SizedBox(width: 90),
            Stack(children: [
              FlipCard(text: left, size: side),
              if (corner != null)
                Positioned(left: side * 0.04, top: side * 0.03, child: Text(corner!, style: labelStyle.copyWith(color: const Color(0xFFBDBDBD), fontSize: side * 0.075))),
            ]),
            SizedBox(width: gap),
            Stack(clipBehavior: Clip.none, children: [
              FlipCard(text: right, size: side),
              if (seconds != null)
                Positioned(right: -side * 0.04, bottom: -side * 0.04, child: FlipCard(text: seconds!, size: side * 0.2, color: const Color(0xFF333333))),
            ]),
            rail,
          ]),
        ]);
      });
}

class _RoundButton extends StatelessWidget {
  const _RoundButton(this.icon, this.onTap);
  final IconData icon;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) => Padding(
        padding: const EdgeInsets.symmetric(vertical: 10),
        child: Material(
          color: Colors.white,
          shape: const CircleBorder(),
          child: InkWell(
            customBorder: const CircleBorder(),
            onTap: onTap,
            child: SizedBox.square(dimension: 46, child: Icon(icon, color: const Color(0xFF555555), size: 24)),
          ),
        ),
      );
}

/// Split-flap card: old top half falls forward, new bottom half lands with a slight rebound.
class FlipCard extends StatefulWidget {
  const FlipCard({super.key, required this.text, required this.size, this.color = _card});
  final String text;
  final double size;
  final Color color;

  @override
  State<FlipCard> createState() => _FlipCardState();
}

class _FlipCardState extends State<FlipCard> with SingleTickerProviderStateMixin {
  late final _c = AnimationController(vsync: this, duration: const Duration(milliseconds: 550), value: 1);
  late String _prev = widget.text;

  @override
  void didUpdateWidget(FlipCard old) {
    super.didUpdateWidget(old);
    if (old.text != widget.text) {
      _prev = old.text;
      _c.forward(from: 0);
    }
  }

  @override
  void dispose() {
    _c.dispose();
    super.dispose();
  }

  Widget _half(String text, {required bool top, double shade = 0}) {
    final s = widget.size;
    return ClipRect(
      child: Align(
        alignment: top ? Alignment.topCenter : Alignment.bottomCenter,
        heightFactor: 0.5,
        child: Container(
          width: s,
          height: s,
          decoration: BoxDecoration(color: widget.color, borderRadius: BorderRadius.circular(s * 0.05)),
          foregroundDecoration: BoxDecoration(
            color: Colors.black.withValues(alpha: shade),
            borderRadius: BorderRadius.circular(s * 0.05),
          ),
          padding: EdgeInsets.symmetric(horizontal: s * 0.1),
          alignment: Alignment.center,
          child: FittedBox(
            child: Text(
              text,
              style: TextStyle(fontFamily: 'Bebas', fontSize: s * 0.8, height: 1, color: _digit, letterSpacing: s * 0.02),
            ),
          ),
        ),
      ),
    );
  }

  @override
  Widget build(BuildContext context) => AnimatedBuilder(
        animation: _c,
        builder: (context, _) {
          final t = _c.value;
          final cur = widget.text;
          final top = Curves.easeIn.transform((t * 2).clamp(0.0, 1.0)); // 0..1 over first half
          final bottom = Curves.easeOutBack.transform(((t - 0.5) * 2).clamp(0.0, 1.0)); // 0..1 over second half
          final line = widget.size * 0.008;
          return Stack(alignment: Alignment.center, children: [
            Column(mainAxisSize: MainAxisSize.min, children: [
              Stack(children: [
                _half(cur, top: true),
                if (t < 0.5)
                  Transform(
                    alignment: Alignment.bottomCenter,
                    transform: Matrix4.identity()
                      ..setEntry(3, 2, 0.0015)
                      ..rotateX(top * math.pi / 2),
                    child: _half(_prev, top: true, shade: top * 0.5),
                  ),
              ]),
              Stack(children: [
                _half(t < 1 ? _prev : cur, top: false),
                if (t >= 0.5)
                  Transform(
                    alignment: Alignment.topCenter,
                    transform: Matrix4.identity()
                      ..setEntry(3, 2, 0.0015)
                      ..rotateX((bottom - 1) * math.pi / 2),
                    child: _half(cur, top: false, shade: (1 - bottom).clamp(0.0, 1.0) * 0.5),
                  ),
              ]),
            ]),
            Container(width: widget.size, height: line, color: _bg), // the hinge line across the middle
          ]);
        },
      );
}
