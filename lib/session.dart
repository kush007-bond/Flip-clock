import 'package:flutter/services.dart';

/// One block of study hours (the Kotlin `StudySession` owns the schedule maths; this mirrors it).
/// Times are minutes since midnight. End before start crosses midnight (22:00 to 01:00).
class StudySession {
  const StudySession({
    required this.id,
    this.label = '',
    this.weekly = true,
    this.days = const {},
    this.date,
    required this.start,
    required this.end,
    this.opensOn = 'pomodoro',
    this.enabled = true,
    this.skip,
  });

  final String id, label, opensOn;
  final bool weekly, enabled;
  final Set<int> days; // 1 = Monday .. 7 = Sunday, like DateTime.weekday
  final DateTime? date, skip; // date-only values
  final int start, end;

  StudySession copyWith({
    String? label,
    bool? weekly,
    Set<int>? days,
    DateTime? date,
    int? start,
    int? end,
    String? opensOn,
    bool? enabled,
    DateTime? Function()? skip,
  }) => StudySession(
    id: id,
    label: label ?? this.label,
    weekly: weekly ?? this.weekly,
    days: days ?? this.days,
    date: date ?? this.date,
    start: start ?? this.start,
    end: end ?? this.end,
    opensOn: opensOn ?? this.opensOn,
    enabled: enabled ?? this.enabled,
    skip: skip != null ? skip() : this.skip,
  );

  Map<String, Object?> toMap() => {
    'id': id,
    'label': label,
    'weekly': weekly,
    'days': (days.toList()..sort()),
    'date': date == null ? null : ymd(date!),
    'start': start,
    'end': end,
    'opensOn': opensOn,
    'enabled': enabled,
    'skip': skip == null ? null : ymd(skip!),
  };

  static StudySession fromMap(Map<Object?, Object?> m) => StudySession(
    id: m['id']! as String,
    label: (m['label'] as String?) ?? '',
    weekly: (m['weekly'] as bool?) ?? true,
    days: {for (final d in (m['days'] as List?) ?? const []) (d as num).toInt()},
    date: _parse(m['date']),
    start: (m['start']! as num).toInt(),
    end: (m['end']! as num).toInt(),
    opensOn: (m['opensOn'] as String?) ?? 'pomodoro',
    enabled: (m['enabled'] as bool?) ?? true,
    skip: _parse(m['skip']),
  );

  static DateTime? _parse(Object? v) => v is String ? DateTime.tryParse(v) : null;
}

String ymd(DateTime d) => '${d.year.toString().padLeft(4, '0')}-${_two(d.month)}-${_two(d.day)}';
String _two(int n) => n.toString().padLeft(2, '0');
DateTime _day(DateTime d) => DateTime(d.year, d.month, d.day);

/// Same rules as Kotlin `Schedule.validate`, so the editor can say what's wrong before saving.
String? validateSession(StudySession s) {
  if (s.start == s.end) return "Start and end can't be the same time.";
  if (s.weekly && s.days.isEmpty) return 'Pick at least one day.';
  if (!s.weekly && s.date == null) return 'Pick a date.';
  return null;
}

/// Length in minutes, capped at 8 hours like the native side.
int sessionMinutes(StudySession s) => ((s.end - s.start + 1440) % 1440).clamp(0, 8 * 60);

/// Start date of the next occurrence that hasn't started yet (the one "Skip next" skips).
DateTime? nextOccurrence(StudySession s, DateTime now) {
  if (!s.weekly) return null;
  for (var i = 0; i < 8; i++) {
    final d = _day(now).add(Duration(days: i));
    final start = d.add(Duration(minutes: s.start));
    if (s.days.contains(d.weekday) && start.isAfter(now)) return d;
  }
  return null;
}

/// True while the skip date is still ahead (a stale skip is ignored by the schedule anyway).
bool skipPending(StudySession s, DateTime now) => s.skip != null && !_day(s.skip!).isBefore(_day(now));

const weekdays = ['Mon', 'Tue', 'Wed', 'Thu', 'Fri', 'Sat', 'Sun'];
const _months = ['Jan', 'Feb', 'Mar', 'Apr', 'May', 'Jun', 'Jul', 'Aug', 'Sep', 'Oct', 'Nov', 'Dec'];

String fmtMinutes(int m, bool h24) {
  final h = m ~/ 60, min = _two(m % 60);
  if (h24) return '${_two(h)}:$min';
  return '${h % 12 == 0 ? 12 : h % 12}:$min ${h < 12 ? 'AM' : 'PM'}';
}

String fmtTime(DateTime t, bool h24) => fmtMinutes(t.hour * 60 + t.minute, h24);
String fmtDate(DateTime d) => '${d.day} ${_months[d.month - 1]}';

/// "Mon, Wed, Fri · 6:00 PM to 9:00 PM" or "18 Dec · 10:00 to 12:00".
String describeSession(StudySession s, bool h24) {
  final when = s.weekly
      ? (s.days.length == 7 ? 'Every day' : [for (final d in s.days.toList()..sort()) weekdays[d - 1]].join(', '))
      : (s.date == null ? '' : fmtDate(s.date!));
  return '$when · ${fmtMinutes(s.start, h24)} to ${fmtMinutes(s.end, h24)}';
}

class ActiveSession {
  const ActiveSession({required this.start, required this.end, this.opensOn = 'pomodoro', this.label = ''});
  final DateTime start, end;
  final String opensOn, label;
}

/// Everything the Flutter side needs from the native session layer, read in one call.
class SessionStatus {
  const SessionStatus({
    this.sessions = const [],
    this.active,
    this.permissions = const {},
    this.restrictedLikely = false,
    this.motorola = false,
    this.battery,
    this.charging = false,
    this.dnd = true,
    this.log = const [],
  });

  final List<StudySession> sessions;
  final ActiveSession? active;
  final Map<String, bool> permissions;
  final bool restrictedLikely, motorola, charging, dnd;
  final int? battery;
  final List<String> log;

  /// Low battery during a session: dim the clock further and show "Plug in".
  bool get lowBattery => battery != null && battery! <= 15 && !charging;

  /// Permissions a session can't work without (DND is optional).
  static const required = ['exactAlarm', 'notifications', 'overlay', 'usage', 'phone', 'fullScreen', 'battery'];
  int get missing => required.where((k) => permissions[k] == false).length;

  static SessionStatus fromMap(Map<Object?, Object?> m) {
    final a = m['active'] as Map?;
    DateTime ms(Object? v) => DateTime.fromMillisecondsSinceEpoch((v! as num).toInt());
    return SessionStatus(
      sessions: [for (final s in (m['sessions'] as List?) ?? const []) StudySession.fromMap(s as Map)],
      active: a == null
          ? null
          : ActiveSession(start: ms(a['start']), end: ms(a['end']), opensOn: (a['opensOn'] as String?) ?? 'pomodoro', label: (a['label'] as String?) ?? ''),
      permissions: {for (final e in ((m['permissions'] as Map?) ?? const {}).entries) e.key as String: e.value == true},
      restrictedLikely: m['restrictedLikely'] == true,
      motorola: m['motorola'] == true,
      battery: (m['battery'] as num?)?.toInt(),
      charging: m['charging'] == true,
      dnd: m['dnd'] != false,
      log: [for (final l in (m['log'] as List?) ?? const []) l as String],
    );
  }
}

/// The `flipclock/session` channel. Every call degrades to a no-op when the native side is
/// missing (tests, or a platform without it), so the plain clock keeps working.
class SessionApi {
  SessionApi([MethodChannel? channel]) : _ch = channel ?? const MethodChannel('flipclock/session');
  final MethodChannel _ch;

  void onChanged(void Function() f) => _ch.setMethodCallHandler((call) async {
    if (call.method == 'changed') f();
  });

  Future<T?> _call<T>(String method, [Object? args]) async {
    try {
      return await _ch.invokeMethod<T>(method, args);
    } on MissingPluginException {
      return null;
    } on PlatformException {
      return null;
    }
  }

  Future<SessionStatus> status() async {
    final m = await _call<Map<Object?, Object?>>('status');
    return m == null ? const SessionStatus() : SessionStatus.fromMap(m);
  }

  /// Returns an error message, or null when saved.
  Future<String?> saveSessions(List<StudySession> list) async {
    try {
      return await _ch.invokeMethod<String>('saveSessions', [for (final s in list) s.toMap()]);
    } on MissingPluginException {
      return 'Study hours need the Android app.';
    } on PlatformException catch (e) {
      return e.message ?? "Couldn't save.";
    }
  }

  Future<void> endEarly() => _call('endEarly');
  Future<void> sos() => _call('sos');
  Future<void> setDnd(bool on) => _call('setDnd', on);
  Future<void> setBrightness(double? v) => _call('setBrightness', v);
  Future<void> openSetting(String which) => _call('openSetting', which);
  Future<void> requestPermission(String which) => _call('requestPermission', which);
}

/// The Pomodoro a study session runs: one focus block lasting until the session ends.
/// Remaining time, not the planned length, so a late start, an app restart, a reboot or a
/// relaunch by the focus guard still ends exactly at the session end. Never negative.
Duration sessionPomodoro(DateTime end, DateTime now) {
  final d = end.difference(now);
  return d.isNegative ? Duration.zero : d;
}

/// Countdown digits for the flip cards: MM:SS under an hour, H:MM with SS on the seconds chip from an hour up.
({String left, String right, String? seconds}) timerDigits(int s) => s < 3600
    ? (left: _two(s ~/ 60), right: _two(s % 60), seconds: null)
    : (left: '${s ~/ 3600}', right: _two(s % 3600 ~/ 60), seconds: _two(s % 60));

/// "30:00", "2:00:00".
String fmtTimer(Duration d) {
  final t = timerDigits(d.inSeconds);
  return t.seconds == null ? '${t.left}:${t.right}' : '${t.left}:${t.right}:${t.seconds}';
}
