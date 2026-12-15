import 'package:flipclock/session.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  // 15 Dec 2026 is a Tuesday.
  final tue = DateTime(2026, 12, 15);

  test('session round-trips through the channel map', () {
    final s = StudySession(id: 'a', label: 'Economics', days: const {5, 1}, start: 1320, end: 60, opensOn: 'clock', skip: tue);
    final back = StudySession.fromMap(s.toMap());
    expect(back.toMap(), s.toMap());
    expect(s.toMap()['days'], [1, 5]);
    expect(s.toMap()['skip'], '2026-12-15');
  });

  test('validation mirrors the native rules', () {
    expect(validateSession(const StudySession(id: 'a', days: {1}, start: 600, end: 600)), isNotNull);
    expect(validateSession(const StudySession(id: 'a', start: 600, end: 660)), isNotNull); // no days
    expect(validateSession(const StudySession(id: 'a', weekly: false, start: 600, end: 660)), isNotNull); // no date
    expect(validateSession(const StudySession(id: 'a', days: {1}, start: 1320, end: 60)), isNull); // crosses midnight
  });

  test('length crosses midnight and is capped at 8 hours', () {
    expect(sessionMinutes(const StudySession(id: 'a', start: 1320, end: 60)), 180);
    expect(sessionMinutes(const StudySession(id: 'a', start: 480, end: 1380)), 480);
  });

  test('next occurrence skips the one already started', () {
    const s = StudySession(id: 'a', days: {2, 4}, start: 18 * 60, end: 20 * 60);
    expect(nextOccurrence(s, tue.add(const Duration(hours: 9))), tue);
    expect(nextOccurrence(s, tue.add(const Duration(hours: 19))), DateTime(2026, 12, 17));
    expect(skipPending(s.copyWith(skip: () => tue), tue.add(const Duration(hours: 9))), isTrue);
    expect(skipPending(s.copyWith(skip: () => tue), DateTime(2026, 12, 16)), isFalse);
  });

  test('formatting', () {
    expect(fmtMinutes(18 * 60 + 5, false), '6:05 PM');
    expect(fmtMinutes(0, false), '12:00 AM');
    expect(fmtMinutes(18 * 60 + 5, true), '18:05');
    expect(describeSession(const StudySession(id: 'a', days: {5, 1, 3}, start: 1080, end: 1260), false), 'Mon, Wed, Fri · 6:00 PM to 9:00 PM');
  });

  test('status reads the native map, low battery only when not charging', () {
    final st = SessionStatus.fromMap({
      'sessions': [
        const StudySession(id: 'a', days: {1}, start: 1, end: 2).toMap(),
      ],
      'active': {'start': 0, 'end': 3600000, 'opensOn': 'clock', 'label': 'x'},
      'permissions': {'overlay': false, 'usage': true, 'dnd': false},
      'battery': 12,
      'charging': false,
    });
    expect(st.sessions.single.id, 'a');
    expect(st.active!.opensOn, 'clock');
    expect(st.lowBattery, isTrue);
    expect(st.missing, 1); // DND is optional
  });

  test('session Pomodoro runs until the session ends', () {
    final start = tue.add(const Duration(hours: 18));
    final end = start.add(const Duration(minutes: 30));
    // Normal start: the whole 30 minutes.
    expect(sessionPomodoro(end, start), const Duration(minutes: 30));
    expect(sessionPomodoro(start.add(const Duration(hours: 2)), start), const Duration(hours: 2));
    // Late start (or restart, reboot, relaunch) 10 min in: only what is left, so it still ends on time.
    expect(sessionPomodoro(end, start.add(const Duration(minutes: 10))), const Duration(minutes: 20));
    // Extended by an hour while 5 min in: the new end counts.
    expect(sessionPomodoro(end.add(const Duration(hours: 1)), start.add(const Duration(minutes: 5))), const Duration(minutes: 85));
    // Past the end: zero, never negative.
    expect(sessionPomodoro(end, end.add(const Duration(minutes: 1))), Duration.zero);
  });

  test('timer digits switch to hours from 60 minutes', () {
    expect(timerDigits(25 * 60), (left: '25', right: '00', seconds: null));
    expect(timerDigits(3599), (left: '59', right: '59', seconds: null));
    expect(timerDigits(3600), (left: '1', right: '00', seconds: '00'));
    expect(timerDigits(2 * 3600 + 5 * 60 + 9), (left: '2', right: '05', seconds: '09'));
    expect(fmtTimer(const Duration(minutes: 30)), '30:00');
    expect(fmtTimer(const Duration(hours: 1)), '1:00:00');
    expect(fmtTimer(const Duration(hours: 8)), '8:00:00');
  });
}
