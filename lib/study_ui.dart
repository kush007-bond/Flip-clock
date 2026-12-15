import 'dart:async';

import 'package:material_ui/material_ui.dart';

import 'session.dart';

const _red = Color(0xFFFF453A);
const _green = Color(0xFF34C759);
const _muted = Color(0xFF8A8A8A);

/// The "STUDY HOURS" part of the settings dialog. [refresh] reloads the status and rebuilds the dialog.
class StudyHoursSection extends StatelessWidget {
  const StudyHoursSection({super.key, required this.api, required this.status, required this.h24, required this.refresh});
  final SessionApi api;
  final SessionStatus status;
  final bool h24;
  final Future<void> Function() refresh;

  Future<void> _save(BuildContext context, List<StudySession> list) async {
    final err = await api.saveSessions(list);
    await refresh();
    if (err != null && context.mounted) {
      ScaffoldMessenger.maybeOf(context)?.showSnackBar(SnackBar(content: Text(err)));
    }
  }

  Future<void> _edit(BuildContext context, [StudySession? s]) async {
    final r = await showDialog<EditResult>(
      context: context,
      builder: (_) => SessionEditor(initial: s, h24: h24),
    );
    if (r == null || !context.mounted) return;
    final rest = [
      for (final x in status.sessions)
        if (x.id != r.session.id) x,
    ];
    await _save(context, r.deleted ? rest : [...rest, r.session]);
  }

  @override
  Widget build(BuildContext context) {
    final a = status.active;
    final missing = status.missing;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        if (a != null) ...[
          ListTile(
            leading: const Icon(Icons.lock_clock, color: _green),
            title: Text('Studying until ${fmtTime(a.end, h24)}'),
            subtitle: a.label.isEmpty ? null : Text(a.label),
          ),
          ListTile(
            leading: const Icon(Icons.logout, color: _red),
            title: const Text('End session early'),
            onTap: () async {
              final ok = await showDialog<bool>(context: context, barrierDismissible: false, builder: (_) => const EarlyExitDialog());
              if (ok == true) {
                await api.endEarly();
                await refresh();
              }
            },
          ),
        ],
        for (final s in status.sessions)
          ListTile(
            title: Text(describeSession(s, h24)),
            subtitle: Text(
              [
                if (s.label.isNotEmpty) s.label,
                s.opensOn == 'clock' ? 'Opens the clock' : 'Opens Pomodoro',
                if (skipPending(s, DateTime.now())) 'skipping ${fmtDate(s.skip!)}',
              ].join(' · '),
            ),
            trailing: Switch(
              value: s.enabled,
              activeTrackColor: _green,
              onChanged: (v) => _save(context, [for (final x in status.sessions) x.id == s.id ? x.copyWith(enabled: v) : x]),
            ),
            onTap: () => _edit(context, s),
          ),
        ListTile(leading: const Icon(Icons.add), title: const Text('Add study hours'), onTap: () => _edit(context)),
        SwitchListTile(
          title: const Text('Do Not Disturb during sessions'),
          subtitle: const Text('Calls from anyone still ring'),
          value: status.dnd,
          activeTrackColor: _green,
          activeThumbColor: Colors.white,
          onChanged: (v) async {
            await api.setDnd(v);
            await refresh();
          },
        ),
        ListTile(
          leading: Icon(missing == 0 ? Icons.check_circle : Icons.error_outline, color: missing == 0 ? _green : _red),
          title: const Text('Permissions and setup'),
          subtitle: Text(missing == 0 ? 'Ready' : '$missing still needed'),
          onTap: () async {
            await showDialog<void>(
              context: context,
              builder: (_) => SetupDialog(api: api),
            );
            await refresh();
          },
        ),
        if (status.log.isNotEmpty)
          ListTile(
            title: const Text('Session log'),
            subtitle: Text(status.log.first),
            onTap: () => showDialog<void>(
              context: context,
              builder: (_) => AlertDialog(
                title: const Text('Session log'),
                content: SingleChildScrollView(child: Text(status.log.join('\n'))),
              ),
            ),
          ),
      ],
    );
  }
}

class EditResult {
  const EditResult(this.session, {this.deleted = false});
  final StudySession session;
  final bool deleted;
}

/// Add or edit one block of study hours.
class SessionEditor extends StatefulWidget {
  const SessionEditor({super.key, this.initial, required this.h24});
  final StudySession? initial;
  final bool h24;

  @override
  State<SessionEditor> createState() => _SessionEditorState();
}

class _SessionEditorState extends State<SessionEditor> {
  late StudySession s =
      widget.initial ?? StudySession(id: DateTime.now().microsecondsSinceEpoch.toString(), days: const {1, 2, 3, 4, 5}, start: 18 * 60, end: 20 * 60);
  late final _label = TextEditingController(text: s.label);
  String? _error;

  @override
  void dispose() {
    _label.dispose();
    super.dispose();
  }

  Future<void> _pickTime(bool start) async {
    final m = start ? s.start : s.end;
    final t = await showTimePicker(
      context: context,
      initialTime: TimeOfDay(hour: m ~/ 60, minute: m % 60),
    );
    if (t != null) setState(() => s = start ? s.copyWith(start: t.hour * 60 + t.minute) : s.copyWith(end: t.hour * 60 + t.minute));
  }

  Future<void> _pickDate() async {
    final now = DateTime.now();
    final d = await showDatePicker(
      context: context,
      firstDate: DateTime(now.year, now.month, now.day),
      lastDate: now.add(const Duration(days: 366)),
      initialDate: s.date ?? now,
    );
    if (d != null) setState(() => s = s.copyWith(date: d));
  }

  @override
  Widget build(BuildContext context) {
    final now = DateTime.now();
    final next = nextOccurrence(s, now);
    final mins = sessionMinutes(s);
    final capped = ((s.end - s.start + 1440) % 1440) > 8 * 60;
    return AlertDialog(
      backgroundColor: const Color(0xFF262626),
      title: Text(widget.initial == null ? 'Add study hours' : 'Edit study hours'),
      content: SizedBox(
        width: 480,
        child: SingleChildScrollView(
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              TextField(
                controller: _label,
                decoration: const InputDecoration(labelText: 'Label (optional)', hintText: 'Economics'),
              ),
              const SizedBox(height: 12),
              Wrap(
                spacing: 8,
                children: [
                  ChoiceChip(label: const Text('Weekly'), selected: s.weekly, onSelected: (_) => setState(() => s = s.copyWith(weekly: true))),
                  ChoiceChip(label: const Text('Once'), selected: !s.weekly, onSelected: (_) => setState(() => s = s.copyWith(weekly: false))),
                ],
              ),
              const SizedBox(height: 8),
              if (s.weekly)
                Wrap(
                  spacing: 6,
                  runSpacing: 6,
                  children: [
                    for (var d = 1; d <= 7; d++)
                      FilterChip(
                        label: Text(weekdays[d - 1]),
                        selected: s.days.contains(d),
                        onSelected: (on) => setState(() => s = s.copyWith(days: on ? {...s.days, d} : ({...s.days}..remove(d)))),
                      ),
                  ],
                )
              else
                ListTile(
                  contentPadding: EdgeInsets.zero,
                  title: const Text('Date'),
                  trailing: Text(s.date == null ? 'Pick' : fmtDate(s.date!)),
                  onTap: _pickDate,
                ),
              ListTile(
                contentPadding: EdgeInsets.zero,
                title: const Text('Starts'),
                trailing: Text(fmtMinutes(s.start, widget.h24)),
                onTap: () => _pickTime(true),
              ),
              ListTile(
                contentPadding: EdgeInsets.zero,
                title: const Text('Ends'),
                subtitle: Text(
                  capped
                      ? 'Capped at 8 hours'
                      : s.end < s.start
                      ? 'Next day · ${mins ~/ 60} h ${mins % 60} min'
                      : '${mins ~/ 60} h ${mins % 60} min',
                ),
                trailing: Text(fmtMinutes(s.end, widget.h24)),
                onTap: () => _pickTime(false),
              ),
              const Text('Opens on', style: TextStyle(color: _muted)),
              Wrap(
                spacing: 8,
                children: [
                  ChoiceChip(
                    label: const Text('Pomodoro, running'),
                    selected: s.opensOn == 'pomodoro',
                    onSelected: (_) => setState(() => s = s.copyWith(opensOn: 'pomodoro')),
                  ),
                  ChoiceChip(
                    label: const Text('Clock'),
                    selected: s.opensOn == 'clock',
                    onSelected: (_) => setState(() => s = s.copyWith(opensOn: 'clock')),
                  ),
                ],
              ),
              if (s.opensOn == 'pomodoro')
                Padding(
                  padding: const EdgeInsets.only(top: 4),
                  child: Text(
                    'Pomodoro runs for the whole session (${fmtTimer(Duration(minutes: mins))}) and ends with it.',
                    style: const TextStyle(color: _muted, fontSize: 12),
                  ),
                ),
              if (s.weekly && next != null)
                CheckboxListTile(
                  contentPadding: EdgeInsets.zero,
                  title: Text('Skip next (${fmtDate(next)})'),
                  value: s.skip != null && ymd(s.skip!) == ymd(next),
                  onChanged: (v) => setState(() => s = s.copyWith(skip: () => v == true ? next : null)),
                ),
              if (_error != null)
                Padding(
                  padding: const EdgeInsets.only(top: 8),
                  child: Text(_error!, style: const TextStyle(color: _red)),
                ),
            ],
          ),
        ),
      ),
      actions: [
        if (widget.initial != null)
          TextButton(
            onPressed: () => Navigator.pop(context, EditResult(s, deleted: true)),
            child: const Text('Delete', style: TextStyle(color: _red)),
          ),
        TextButton(onPressed: () => Navigator.pop(context), child: const Text('Cancel')),
        FilledButton(
          onPressed: () {
            final out = s.copyWith(label: _label.text.trim());
            final err = validateSession(out);
            if (err != null) return setState(() => _error = err);
            Navigator.pop(context, EditResult(out));
          },
          child: const Text('Save'),
        ),
      ],
    );
  }
}

/// Leaving early (decision 5): hold for 5 seconds, type a sentence, then wait 30 seconds.
class EarlyExitDialog extends StatefulWidget {
  const EarlyExitDialog({super.key});
  static const sentence = 'I am choosing to stop studying early';
  static const hold = Duration(seconds: 5), wait = Duration(seconds: 30);

  @override
  State<EarlyExitDialog> createState() => _EarlyExitDialogState();
}

class _EarlyExitDialogState extends State<EarlyExitDialog> {
  int _step = 0; // 0 hold, 1 type, 2 wait
  Timer? _timer;
  int? _ticks; // 100 ms ticks since the current countdown started; null when none runs
  final _typed = TextEditingController();

  @override
  void dispose() {
    _timer?.cancel();
    _typed.dispose();
    super.dispose();
  }

  void _tick(Duration total, VoidCallback done) {
    _timer?.cancel();
    _ticks = 0;
    _timer = Timer.periodic(const Duration(milliseconds: 100), (t) {
      _ticks = _ticks! + 1;
      if (_ticks! * 100 >= total.inMilliseconds) {
        t.cancel();
        done();
      }
      setState(() {});
    });
  }

  void _stop() => setState(() {
    _timer?.cancel();
    _ticks = null;
  });

  double _progress(Duration total) => _ticks == null ? 0 : (_ticks! * 100 / total.inMilliseconds).clamp(0.0, 1.0);

  @override
  Widget build(BuildContext context) {
    final Widget body;
    switch (_step) {
      case 0:
        body = Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            const Text('Hold the button for 5 seconds.'),
            const SizedBox(height: 16),
            Listener(
              onPointerDown: (_) => _tick(
                EarlyExitDialog.hold,
                () => setState(() {
                  _step = 1;
                  _ticks = null;
                }),
              ),
              onPointerUp: (_) => _step == 0 ? _stop() : null,
              onPointerCancel: (_) => _step == 0 ? _stop() : null,
              child: Container(
                key: const Key('holdToLeave'),
                width: 220,
                height: 56,
                alignment: Alignment.center,
                decoration: BoxDecoration(
                  border: Border.all(color: _red),
                  borderRadius: BorderRadius.circular(28),
                ),
                child: Stack(
                  alignment: Alignment.center,
                  children: [
                    Positioned.fill(
                      child: ClipRRect(
                        borderRadius: BorderRadius.circular(28),
                        child: LinearProgressIndicator(
                          value: _progress(EarlyExitDialog.hold),
                          color: _red.withValues(alpha: 0.4),
                          backgroundColor: Colors.transparent,
                        ),
                      ),
                    ),
                    const Text('Hold to leave'),
                  ],
                ),
              ),
            ),
          ],
        );
      case 1:
        final ok = _typed.text.trim().toLowerCase().replaceAll(RegExp(r'[.!]+$'), '') == EarlyExitDialog.sentence.toLowerCase();
        body = Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            const Text('Type this sentence:'),
            const SizedBox(height: 6),
            const Text(EarlyExitDialog.sentence, style: TextStyle(fontWeight: FontWeight.w700)),
            TextField(controller: _typed, autofocus: true, onChanged: (_) => setState(() {})),
            const SizedBox(height: 12),
            FilledButton(
              onPressed: ok
                  ? () {
                      setState(() => _step = 2);
                      _tick(EarlyExitDialog.wait, () {});
                    }
                  : null,
              child: const Text('Next'),
            ),
          ],
        );
      default:
        final left = EarlyExitDialog.wait.inSeconds - (_progress(EarlyExitDialog.wait) * EarlyExitDialog.wait.inSeconds).floor();
        final done = _progress(EarlyExitDialog.wait) >= 1;
        body = Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            Text(done ? 'You can end the session now. It will be written to the session log.' : 'Wait $left seconds.'),
            const SizedBox(height: 12),
            FilledButton(
              style: FilledButton.styleFrom(backgroundColor: _red),
              onPressed: done ? () => Navigator.pop(context, true) : null,
              child: const Text('End session'),
            ),
          ],
        );
    }
    return AlertDialog(
      backgroundColor: const Color(0xFF262626),
      title: const Text('End session early?'),
      content: SizedBox(width: 400, child: body),
      actions: [TextButton(onPressed: () => Navigator.pop(context, false), child: const Text('Keep studying'))],
    );
  }
}

/// One-time checklist: each row has a status dot and a button that opens the right setting.
class SetupDialog extends StatefulWidget {
  const SetupDialog({super.key, required this.api});
  final SessionApi api;

  @override
  State<SetupDialog> createState() => _SetupDialogState();
}

class _SetupDialogState extends State<SetupDialog> with WidgetsBindingObserver {
  SessionStatus _st = const SessionStatus();

  static const _rows = [
    ('exactAlarm', 'Exact alarms', 'Starts sessions on time ("Alarms & reminders")', false),
    ('notifications', 'Notifications', 'Session notice and the full-screen start', true),
    ('overlay', 'Display over other apps', 'Lets the clock open while you use another app', false),
    ('usage', 'Usage access', 'Lets the guard see which app is in front', false),
    ('phone', 'Phone state', 'Steps aside while a call rings or is on', true),
    ('fullScreen', 'Full-screen alerts', 'Opens the clock over the lock screen', false),
    ('battery', 'Battery: Unrestricted', 'App info > App battery usage > Unrestricted', false),
    ('dnd', 'Do Not Disturb access (optional)', 'Silences everything but calls during sessions', false),
  ];

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
    _load();
  }

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    super.dispose();
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    if (state == AppLifecycleState.resumed) _load(); // back from a settings page
  }

  Future<void> _load() async {
    final st = await widget.api.status();
    if (mounted) setState(() => _st = st);
  }

  @override
  Widget build(BuildContext context) {
    final p = _st.permissions;
    final restricted = _st.restrictedLikely && (p['overlay'] == false || p['usage'] == false);
    return AlertDialog(
      backgroundColor: const Color(0xFF262626),
      title: const Text('Permissions and setup'),
      content: SizedBox(
        width: 520,
        child: SingleChildScrollView(
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              if (restricted)
                _note(
                  'Greyed-out toggles?',
                  'Android blocks "Display over other apps" and "Usage access" for apps installed from a file. '
                      'Open App info, tap the three dots, choose "Allow restricted settings", then come back.',
                  () => widget.api.openSetting('appInfo'),
                  'Open App info',
                ),
              for (final (key, title, sub, runtime) in _rows)
                ListTile(
                  contentPadding: EdgeInsets.zero,
                  leading: Icon(Icons.circle, size: 14, color: p[key] == true ? _green : _red),
                  title: Text(title),
                  subtitle: Text(sub),
                  trailing: p[key] == true
                      ? null
                      : TextButton(
                          onPressed: () async {
                            await (runtime ? widget.api.requestPermission(key) : widget.api.openSetting(key));
                            await _load();
                          },
                          child: const Text('Allow'),
                        ),
                ),
              if (_st.motorola)
                _note(
                  'Motorola battery',
                  'Motorola can stop background apps, which cancels the next session\'s alarm. '
                      'In Settings > Battery, turn off "Improve battery while inactive". If a morning session ever fails to start, turn off Adaptive battery too.',
                  () => widget.api.openSetting('batterySettings'),
                  'Open battery settings',
                ),
              const Padding(
                padding: EdgeInsets.only(top: 8),
                child: Text('Tip: search Settings for "App pinning" only if you later want strict mode.', style: TextStyle(color: _muted, fontSize: 12)),
              ),
            ],
          ),
        ),
      ),
      actions: [TextButton(onPressed: () => Navigator.pop(context), child: const Text('Done'))],
    );
  }

  Widget _note(String title, String text, VoidCallback onTap, String button) => Container(
    margin: const EdgeInsets.symmetric(vertical: 8),
    padding: const EdgeInsets.all(12),
    decoration: BoxDecoration(color: const Color(0xFF333333), borderRadius: BorderRadius.circular(12)),
    child: Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Text(title, style: const TextStyle(fontWeight: FontWeight.w700)),
        const SizedBox(height: 4),
        Text(text),
        Align(
          alignment: Alignment.centerRight,
          child: TextButton(onPressed: onTap, child: Text(button)),
        ),
      ],
    ),
  );
}

/// Bottom bar while a session runs: always-visible SOS, end time, and "Plug in" on low battery.
class SessionBar extends StatelessWidget {
  const SessionBar({super.key, required this.active, required this.h24, required this.lowBattery, required this.onSos});
  final ActiveSession active;
  final bool h24, lowBattery;
  final VoidCallback onSos;

  @override
  Widget build(BuildContext context) => Padding(
    padding: const EdgeInsets.fromLTRB(16, 0, 16, 10),
    child: Row(
      children: [
        OutlinedButton(
          onPressed: onSos,
          style: OutlinedButton.styleFrom(
            foregroundColor: _red,
            side: const BorderSide(color: _red),
            visualDensity: VisualDensity.compact,
          ),
          child: const Text('SOS'),
        ),
        Expanded(
          child: Text(
            'STUDYING UNTIL ${fmtTime(active.end, h24)}${lowBattery ? '  ·  PLUG IN' : ''}',
            textAlign: TextAlign.center,
            style: TextStyle(color: lowBattery ? _red : _muted, fontWeight: FontWeight.w800, letterSpacing: 1.5),
          ),
        ),
        const SizedBox(width: 64),
      ],
    ),
  );
}
