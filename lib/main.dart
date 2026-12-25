import 'dart:async';
import 'dart:convert';
import 'dart:math' as math;

import 'package:flutter/services.dart';
import 'package:material_ui/material_ui.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'session.dart';
import 'study_ui.dart';

const _green = Color(0xFF34C759);
const _accent = Color(0xFF9DB4FF);

typedef ClockTheme = ({String name, Color bg, Color card, Color digit, Color label});

const themes = <ClockTheme>[
  (name: 'Classic', bg: Colors.black, card: Color(0xFF202020), digit: Color(0xFFE2E2E8), label: Color(0xFF8A8A8A)),
  (name: 'AMOLED', bg: Colors.black, card: Color(0xFF0B0B0B), digit: Color(0xFFFFFFFF), label: Color(0xFF6E6E6E)),
  (name: 'Paper', bg: Color(0xFFE9E6E0), card: Color(0xFFFBFAF7), digit: Color(0xFF242424), label: Color(0xFF8C877E)),
  (name: 'Amber', bg: Color(0xFF110B04), card: Color(0xFF261A0C), digit: Color(0xFFFFB347), label: Color(0xFF8F6A3A)),
  (name: 'Midnight', bg: Color(0xFF040817), card: Color(0xFF111B36), digit: Color(0xFFA9BCFF), label: Color(0xFF5D6C9C)),
  (name: 'Forest', bg: Color(0xFF04100A), card: Color(0xFF0F2519), digit: Color(0xFF86E8AA), label: Color(0xFF4F8A64)),
  (name: 'Ember', bg: Color(0xFF120405), card: Color(0xFF2A0D10), digit: Color(0xFFFF7A6E), label: Color(0xFF94504A)),
];

// null family = system Roboto. scale/dy are calibration knobs (em units): fonts differ in digit
// height and in where digits sit inside the line box, and the split line must cut them in half.
typedef ClockFont = ({String name, String? family, double scale, double dy});

const fonts = <ClockFont>[
  (name: 'Bebas', family: 'Bebas', scale: 1.33, dy: 0.12),
  (name: 'Anton', family: 'Anton', scale: 1.09, dy: 0.15),
  (name: 'Mono', family: 'ShareTechMono', scale: 1.35, dy: 0.07),
  (name: 'Rubik', family: 'RubikMonoOne', scale: 1.75, dy: 0.08),
  (name: 'Serif', family: 'DMSerif', scale: 1.43, dy: 0.08),
  (name: 'System', family: null, scale: 1.32, dy: 0.065),
];

typedef Battery = ({int level, bool charging});

/// Fed by MainActivity.kt: {level: 0-100, charging: bool} on every battery change.
const batteryChannel = EventChannel('flipclock/battery');

/// Next/previous multiple of 5 from [v], clamped to [5, max]. 26 +5 -> 30, 26 -5 -> 25.
int stepFive(int v, int dir, int max) => (dir > 0 ? (v ~/ 5 + 1) * 5 : ((v - 1) ~/ 5) * 5).clamp(5, max);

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
        theme: ThemeData(brightness: Brightness.dark),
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
  Battery? _battery;
  StreamSubscription<dynamic>? _batterySub;

  SessionStatus _st = const SessionStatus();
  DateTime _lastRefresh = DateTime(0);
  double? _brightness;

  SharedPreferences get _p => widget.prefs;
  bool get _h24 => _p.getBool('h24') ?? false;
  bool get _showDate => _p.getBool('date') ?? true;
  bool get _showSec => _p.getBool('sec') ?? true;
  bool get _showBattery => _p.getBool('battery') ?? true;
  ClockFont get _font => fonts[(_p.getInt('font') ?? 0).clamp(0, fonts.length - 1)];
  int get _focusMin => _p.getInt('focus') ?? 25;
  int get _breakMin => _p.getInt('break') ?? 5;
  ClockTheme get _th => themes[(_p.getInt('theme') ?? 0).clamp(0, themes.length - 1)];
  Duration get _phaseLen => Duration(minutes: _pomBreak ? _breakMin : _focusMin);
  Duration get _pomRemaining => _pomRunning ? _pomEnd.difference(DateTime.now()) : _pomLeft;

  SessionApi get _api => widget.session;

  @override
  void initState() {
    super.initState();
    _loadPomodoro();
    // ponytail: one 200ms ticker drives all three pages; per-page timers if battery ever matters.
    _ticker = Timer.periodic(const Duration(milliseconds: 200), (_) => setState(_onTick));
    _batterySub = batteryChannel.receiveBroadcastStream().listen(
      (e) {
        final m = e as Map;
        setState(() => _battery = (level: m['level'] as int, charging: m['charging'] as bool));
      },
      onError: (Object _) {}, // no battery info -> badge just stays hidden
    );
    WidgetsBinding.instance.addObserver(this);
    _api.onChanged(_refresh);
    _refresh();
  }

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    _ticker.cancel();
    _batterySub?.cancel();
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
    final isNew = a != null && _p.getInt('sessionHandled') != a.start.millisecondsSinceEpoch;
    // The session the Pomodoro was sized to is over (or another one started): the user's own Pomodoro comes back.
    if ((a == null || isNew) && _p.getString(_pomStash) != null) {
      setState(() => _loadPomodoro(_pomStash));
      _p.remove(_pomStash);
      _p.remove(_pomSessionEnd);
      _savePomodoro();
    }
    // A session that just started: open on its page; Pomodoro runs one block until the session ends.
    if (a != null && isNew) {
      _p.setInt('sessionHandled', a.start.millisecondsSinceEpoch);
      final page = a.opensOn == 'clock' ? 1 : 2;
      if (_pages.hasClients) _pages.jumpToPage(page);
      if (page == 2) {
        // Kept paused, so it doesn't ring mid-session; focus/break settings are never touched.
        _p.setString(_pomStash, jsonEncode({..._pomJson(), 'running': false, 'left': _pomRemaining.inMilliseconds}));
        _p.setInt(_pomSessionEnd, a.end.millisecondsSinceEpoch);
        final now = DateTime.now();
        setState(() {
          _pomBreak = false;
          _pomRunning = true;
          _pomEnd = now.add(sessionPomodoro(a.end, now));
        });
        _savePomodoro();
      }
    }
    // Session extended: the timer's end moves by the same amount.
    final pinned = _p.getInt(_pomSessionEnd);
    if (a != null && pinned != null && pinned != a.end.millisecondsSinceEpoch) {
      final delta = Duration(milliseconds: a.end.millisecondsSinceEpoch - pinned);
      _p.setInt(_pomSessionEnd, a.end.millisecondsSinceEpoch);
      if (!_pomBreak) {
        setState(() {
          if (_pomRunning) {
            _pomEnd = _pomEnd.add(delta);
          } else {
            _pomLeft += delta;
          }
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
  void _savePomodoro() => _p.setString('pom', jsonEncode(_pomJson()));
  Map<String, Object> _pomJson() => {'running': _pomRunning, 'break': _pomBreak, 'end': _pomEnd.millisecondsSinceEpoch, 'left': _pomLeft.inMilliseconds};

  /// The user's own Pomodoro while a session runs its own, and the session end that one is sized to.
  static const _pomStash = 'pomBeforeSession', _pomSessionEnd = 'pomSessionEnd';

  void _loadPomodoro([String key = 'pom']) {
    try {
      final m = jsonDecode(_p.getString(key) ?? '') as Map<String, dynamic>;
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

  void _setMinutes(String key, int v) {
    _p.setInt(key, v);
    if (!_pomRunning) _pomLeft = _phaseLen; // paused/idle timer picks up the new length
    _savePomodoro();
  }

  Future<void> _openSettings() => showDialog(
        context: context,
        barrierColor: Colors.black54,
        builder: (_) => StatefulBuilder(builder: (context, setD) {
          void update(VoidCallback f) {
            HapticFeedback.selectionClick();
            setState(() {
              f(); // block body on purpose: prefs setters return a Future, which setState rejects
            });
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
                    tooltip: '−5 min',
                    icon: const Icon(Icons.remove),
                    onPressed: value > 5 ? () => update(() => _setMinutes(key, stepFive(value, -1, max))) : null,
                  ),
                  SizedBox(width: 64, child: Text('$value min', textAlign: TextAlign.center)),
                  IconButton(
                    tooltip: '+5 min',
                    icon: const Icon(Icons.add),
                    onPressed: value < max ? () => update(() => _setMinutes(key, stepFive(value, 1, max))) : null,
                  ),
                ]),
              );

          Widget header(String t) => Padding(
                padding: const EdgeInsets.fromLTRB(16, 16, 16, 4),
                child: Text(t, style: const TextStyle(color: _accent, fontWeight: FontWeight.w700, letterSpacing: 1)),
              );

          return Dialog(
            backgroundColor: const Color(0xFF262626),
            shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(16)),
            clipBehavior: Clip.antiAlias,
            child: SizedBox(
              width: 640,
              height: 420, // Dialog clamps this to the screen on short landscape phones.
              child: Row(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
                SizedBox(
                  width: 150,
                  child: SingleChildScrollView(
                    padding: const EdgeInsets.symmetric(vertical: 8),
                    child: Column(children: [
                      header('THEME'),
                      for (final (i, t) in themes.indexed)
                        _ThemeSwatch(t, selected: t == _th, onTap: () => update(() => _p.setInt('theme', i))),
                    ]),
                  ),
                ),
                const VerticalDivider(width: 1, color: Color(0xFF3A3A3A)),
                Expanded(
                  child: SingleChildScrollView(
                    padding: const EdgeInsets.symmetric(vertical: 8),
                    child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                      header('POMODORO'),
                      stepper('Focus time', 'focus', _focusMin, 120),
                      stepper('Break time', 'break', _breakMin, 60),
                      header('FONT'),
                      Padding(
                        padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 4),
                        child: Wrap(spacing: 8, runSpacing: 8, children: [
                          for (final (i, f) in fonts.indexed)
                            ChoiceChip(
                              tooltip: f.name,
                              showCheckmark: false,
                              selected: f == _font,
                              selectedColor: _accent.withValues(alpha: 0.25),
                              side: BorderSide(color: f == _font ? _accent : const Color(0xFF555555)),
                              label: Text('12:34', style: _digitStyle(f, 20)),
                              onSelected: (_) => update(() => _p.setInt('font', i)),
                            ),
                        ]),
                      ),
                      header('CLOCK'),
                      toggle('24 Hour', 'h24', _h24),
                      toggle('Show date', 'date', _showDate),
                      toggle('Show seconds', 'sec', _showSec),
                      toggle('Show battery', 'battery', _showBattery),
                      header('STUDY HOURS'),
                      StudyHoursSection(api: _api, status: _st, h24: _h24, refresh: refreshDialog),
                    ]),
                  ),
                ),
              ]),
            ),
          );
        }),
      );

  @override
  Widget build(BuildContext context) {
    final now = DateTime.now();
    final th = _th;
    final font = _font;
    final active = _st.active;
    // During a session Back does nothing; leaving early goes through the early-exit flow.
    return PopScope(
      canPop: active == null,
      child: Scaffold(
        backgroundColor: th.bg,
        body: GestureDetector(
          behavior: HitTestBehavior.opaque,
          onTap: _openSettings,
          child: Stack(children: [
            PageView(
              controller: _pages,
              onPageChanged: (_) => HapticFeedback.selectionClick(),
              children: [
                for (final (i, page) in [_stopwatch(th, font), _clock(now, th, font), _pomodoro(th, font)].indexed)
                  AnimatedBuilder(
                    animation: _pages,
                    // Subtle fade + scale as a page slides away from center.
                    builder: (_, child) {
                      final d = (_page - i).abs().clamp(0.0, 1.0);
                      return Opacity(opacity: 1 - d * 0.6, child: Transform.scale(scale: 1 - d * 0.08, child: child));
                    },
                    child: page,
                  ),
              ],
            ),
            // Page dots: hint that the screen swipes, and where you are.
            Positioned(
              left: 0,
              right: 0,
              bottom: 6,
              child: AnimatedBuilder(
                animation: _pages,
                builder: (_, _) => Row(mainAxisAlignment: MainAxisAlignment.center, children: [
                  for (var i = 0; i < 3; i++)
                    Container(
                      margin: const EdgeInsets.symmetric(horizontal: 4),
                      width: 6 + 12 * (1 - (_page - i).abs().clamp(0.0, 1.0)),
                      height: 6,
                      decoration: BoxDecoration(color: th.label.withValues(alpha: 0.7), borderRadius: BorderRadius.circular(3)),
                    ),
                ]),
              ),
            ),
            if (active != null)
              Positioned(
                left: 0,
                right: 0,
                bottom: 14, // above the page dots
                child: SessionBar(active: active, h24: _h24, lowBattery: _st.lowBattery, onSos: _api.sos),
              ),
          ]),
        ),
      ),
    );
  }

  double get _page => _pages.hasClients && _pages.position.haveDimensions ? _pages.page! : 1.0;

  Widget _clock(DateTime now, ClockTheme th, ClockFont font) {
    const days = ['Mon', 'Tue', 'Wed', 'Thu', 'Fri', 'Sat', 'Sun'];
    final h = _h24 ? now.hour.toString().padLeft(2, '0') : '${now.hour % 12 == 0 ? 12 : now.hour % 12}';
    return _Face(
      th: th,
      font: font,
      title: _showDate ? '${now.month}  /  ${now.day}  /  ${days[now.weekday - 1]}' : '',
      left: h,
      right: _two(now.minute),
      corner: _h24 ? null : (now.hour < 12 ? 'AM' : 'PM'),
      seconds: _showSec ? _two(now.second) : null,
      battery: _showBattery ? _battery : null,
    );
  }

  Widget _pomodoro(ClockTheme th, ClockFont font) {
    final t = timerDigits((_pomRemaining.inMilliseconds / 1000).ceil().clamp(0, 1 << 30));
    return _Face(
      th: th,
      font: font,
      title: _pomBreak ? 'BREAK' : 'POMODORO',
      left: t.left,
      right: t.right,
      seconds: t.seconds,
      buttons: [
        _RoundButton(th, Icons.settings_outlined, 'Settings', _openSettings),
        _RoundButton(th, Icons.stop_rounded, 'Reset', _pomReset),
        _RoundButton(th, _pomRunning ? Icons.pause_rounded : Icons.play_arrow_rounded, _pomRunning ? 'Pause' : 'Start', _pomToggle),
      ],
    );
  }

  Widget _stopwatch(ClockTheme th, ClockFont font) {
    final s = _sw.elapsed.inSeconds;
    return _Face(
      th: th,
      font: font,
      title: 'STOPWATCH',
      left: _two(s ~/ 60), // ponytail: minutes keep counting past 99 (3 digits); hours card if anyone runs it that long
      right: _two(s % 60),
      buttons: [
        _RoundButton(th, Icons.settings_outlined, 'Settings', _openSettings),
        _RoundButton(th, Icons.stop_rounded, 'Reset', _swReset),
        _RoundButton(th, _sw.isRunning ? Icons.pause_rounded : Icons.play_arrow_rounded, _sw.isRunning ? 'Pause' : 'Start', _swToggle),
      ],
    );
  }
}

String _two(int n) => n.toString().padLeft(2, '0');

TextStyle _digitStyle(ClockFont f, double size) => TextStyle(
      fontFamily: f.family,
      fontSize: size,
      height: 1,
      // Only the system font has real weights; the bundled ones are single-weight (no faux bold).
      fontWeight: f.family == null ? FontWeight.w700 : null,
    );

const _batteryBars = [
  Icons.battery_0_bar, Icons.battery_1_bar, Icons.battery_2_bar, Icons.battery_3_bar,
  Icons.battery_4_bar, Icons.battery_5_bar, Icons.battery_6_bar, Icons.battery_full,
];

/// Mini "9 41" preview of a theme for the settings list.
class _ThemeSwatch extends StatelessWidget {
  const _ThemeSwatch(this.t, {required this.selected, required this.onTap});
  final ClockTheme t;
  final bool selected;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    Widget mini(String s) => Container(
          width: 34,
          height: 30,
          margin: const EdgeInsets.all(2),
          alignment: Alignment.center,
          decoration: BoxDecoration(color: t.card, borderRadius: BorderRadius.circular(4)),
          child: Text(s, style: TextStyle(fontFamily: 'Bebas', fontSize: 22, height: 1, color: t.digit)),
        );
    return Semantics(
      label: '${t.name} theme',
      selected: selected,
      button: true,
      child: GestureDetector(
        onTap: onTap,
        child: Padding(
          padding: const EdgeInsets.symmetric(vertical: 6),
          child: Column(children: [
            AnimatedContainer(
              duration: const Duration(milliseconds: 200),
              padding: const EdgeInsets.all(5),
              decoration: BoxDecoration(
                color: t.bg,
                borderRadius: BorderRadius.circular(8),
                border: Border.all(color: selected ? _accent : const Color(0xFF555555), width: selected ? 2 : 1),
              ),
              child: Row(mainAxisSize: MainAxisSize.min, children: [mini('9'), mini('41')]),
            ),
            const SizedBox(height: 4),
            Text(t.name, style: TextStyle(fontSize: 12, color: selected ? _accent : const Color(0xFFAAAAAA))),
          ]),
        ),
      ),
    );
  }
}

/// Title on top, two big flip cards, optional AM/PM, seconds chip and side buttons.
class _Face extends StatelessWidget {
  const _Face({
    required this.th,
    required this.font,
    required this.title,
    required this.left,
    required this.right,
    this.corner,
    this.seconds,
    this.battery,
    this.buttons,
  });
  final ClockTheme th;
  final ClockFont font;
  final Battery? battery;
  final String title, left, right;
  final String? corner, seconds;
  final List<Widget>? buttons;

  @override
  Widget build(BuildContext context) => LayoutBuilder(builder: (context, c) {
        final side = math.min(c.maxHeight * 0.78, (c.maxWidth - 220) / 2);
        final gap = side * 0.045;
        final labelStyle = TextStyle(color: th.label, fontSize: side * 0.065, fontWeight: FontWeight.w800, letterSpacing: 1.5);
        final rail = SizedBox(width: 90, child: buttons == null ? null : Column(mainAxisSize: MainAxisSize.min, children: buttons!));
        return Column(mainAxisAlignment: MainAxisAlignment.center, children: [
          SizedBox(
            height: side * 0.12,
            child: Row(mainAxisAlignment: MainAxisAlignment.center, children: [
              Text(title, style: labelStyle),
              if (battery case final b?) ...[
                if (title.isNotEmpty) Text('  /  ', style: labelStyle),
                _batteryIcon(b, labelStyle),
              ],
            ]),
          ),
          SizedBox(height: side * 0.02),
          Row(mainAxisAlignment: MainAxisAlignment.center, children: [
            const SizedBox(width: 90),
            Stack(children: [
              FlipCard(text: left, size: side, th: th, font: font),
              if (corner != null)
                Positioned(
                  left: side * 0.04,
                  top: side * 0.03,
                  child: Text(corner!, style: labelStyle.copyWith(color: th.digit.withValues(alpha: 0.75), fontSize: side * 0.075)),
                ),
            ]),
            SizedBox(width: gap),
            Stack(clipBehavior: Clip.none, children: [
              FlipCard(text: right, size: side, th: th, font: font),
              if (seconds != null)
                Positioned(right: -side * 0.04, bottom: -side * 0.04, child: FlipCard(text: seconds!, size: side * 0.2, th: th, font: font, small: true)),
            ]),
            rail,
          ]),
        ]);
      });

  Widget _batteryIcon(Battery b, TextStyle style) {
    final color = b.charging ? _green : (b.level <= 15 ? const Color(0xFFFF5A52) : style.color);
    final icon = b.charging ? Icons.battery_charging_full : _batteryBars[(b.level * 7 / 100).round().clamp(0, 7)];
    return Semantics(
      label: 'Battery ${b.level} percent${b.charging ? ', charging' : ''}',
      child: Row(mainAxisSize: MainAxisSize.min, children: [
        RotatedBox(quarterTurns: 1, child: Icon(icon, color: color, size: style.fontSize! * 1.4)),
        const SizedBox(width: 4),
        Text('${b.level}%', style: style.copyWith(color: color)),
      ]),
    );
  }
}

class _RoundButton extends StatelessWidget {
  const _RoundButton(this.th, this.icon, this.label, this.onTap);
  final ClockTheme th;
  final IconData icon;
  final String label;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) => Padding(
        padding: const EdgeInsets.symmetric(vertical: 10),
        child: Tooltip(
          message: label,
          child: Material(
            color: th.digit,
            shape: const CircleBorder(),
            child: InkWell(
              customBorder: const CircleBorder(),
              onTap: () {
                HapticFeedback.lightImpact();
                onTap();
              },
              child: SizedBox.square(dimension: 46, child: Icon(icon, color: th.card, size: 24)),
            ),
          ),
        ),
      );
}

/// Split-flap card: old top half falls forward, new bottom half lands with a slight rebound.
class FlipCard extends StatefulWidget {
  const FlipCard({super.key, required this.text, required this.size, required this.th, required this.font, this.small = false});
  final String text;
  final double size;
  final ClockTheme th;
  final ClockFont font;
  final bool small; // the seconds chip sits a shade lighter than the big cards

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
    final th = widget.th;
    final card = widget.small ? Color.lerp(th.card, th.digit, 0.08)! : th.card;
    return ClipRect(
      child: Align(
        alignment: top ? Alignment.topCenter : Alignment.bottomCenter,
        heightFactor: 0.5,
        child: Container(
          width: s,
          height: s,
          decoration: BoxDecoration(color: card, borderRadius: BorderRadius.circular(s * 0.05)),
          foregroundDecoration: BoxDecoration(
            color: Colors.black.withValues(alpha: shade),
            borderRadius: BorderRadius.circular(s * 0.05),
          ),
          padding: EdgeInsets.symmetric(horizontal: s * 0.1),
          alignment: Alignment.center,
          child: FittedBox(
            fit: BoxFit.scaleDown, // only shrink (e.g. 3-digit stopwatch minutes), never inflate
            child: Transform.translate(
              offset: Offset(0, widget.font.dy * s * 0.6 * widget.font.scale),
              child: Text(
                text,
                style: _digitStyle(widget.font, s * 0.6 * widget.font.scale).copyWith(color: th.digit, letterSpacing: s * 0.02),
              ),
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
            Container(width: widget.size, height: line, color: widget.th.bg), // the hinge line across the middle
          ]);
        },
      );
}
