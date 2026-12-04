part of 'main.dart';

// Teacher bottom navigation: Home | Records | Reports | Stats.
// All data comes from the teacher's claimed subjects and from local SQLite,
// so every tab also works offline.

// Students below this percentage are listed as "low attendance".
const double kLowAttendanceThreshold = 75;

// Data
class TSubject {
  final SemRef sem;
  final String subject;
  final String semLabel;
  final List<Map<String, String>> students; // {'roll': key, 'name': ...}
  final List<DateRecord> records; // sorted by id
  const TSubject({
    required this.sem,
    required this.subject,
    required this.semLabel,
    required this.students,
    required this.records,
  });

  String get key => '${sem.deptId}|${sem.section}|${sem.semester}|$subject';
  String get subtitle => 'Section ${sem.section} • $semLabel';
}

// All claimed subjects of the logged-in teacher with students and records.
// Reads SQLite only (one query per table and subject, never per student).
Future<List<TSubject>> loadTeacherSubjects() async {
  var claims = await LocalDb.claimsOf(AppSession.teacherId);
  if (claims.isEmpty) {
    try {
      final res = await _safeQuery(teacherClaimsRef(AppSession.teacherId));
      claims = [
        for (final d in res.docs)
          {
            'dept': (d.data()['dept'] ?? '').toString(),
            'section': (d.data()['section'] ?? '').toString(),
            'semester': (d.data()['semester'] ?? '').toString(),
            'subject': (d.data()['subject'] ?? '').toString(),
          }
      ];
    } catch (_) {}
  }
  if (claims.isEmpty) return <TSubject>[];

  final labels = <String, String>{};
  try {
    final db = await LocalDb._open();
    final rows = await db.query('semesters');
    for (final r in rows) {
      labels['${r['dept_id']}|${r['section']}|${r['semester']}'] =
          (r['label'] ?? '').toString();
    }
  } catch (_) {}

  final out = await Future.wait(claims.map((c) async {
    final sem =
        SemRef(c['dept'] ?? '', c['section'] ?? '', c['semester'] ?? '');
    final subject = c['subject'] ?? '';
    final names = Map<String, String>.from(await LocalDb.students(sem));
    final fathers = Map<String, String>.from(await LocalDb.fathers(sem));
    final ov = await LocalDb.overrides(sem, subject);
    ov.forEach((roll, o) {
      if (o['kind'] == 'hidden') {
        names.remove(roll);
        fathers.remove(roll);
      } else if (o['kind'] == 'extra') {
        names[roll] = o['name'] ?? '';
        fathers[roll] = o['father'] ?? '';
      }
    });
    var recs = await LocalDb.dateRecords(sem, subject);
    if (recs.isEmpty) {
      // This phone has no saved sessions for the subject yet (for example
      // records marked on another phone, or SQLite was never filled). Pull
      // them from the server into SQLite once, then read again.
      try {
        if (await LocalDb.refreshSubjectAttendance(sem, subject)) {
          recs = await LocalDb.dateRecords(sem, subject);
        }
        if (recs.isEmpty) {
          recs = await loadDateRecords(sem, subject);
        }
      } catch (e) {
        debugPrint('teacher records fallback: $e');
      }
    }
    recs.sort((a, b) => a.id.compareTo(b.id));
    final l = labels['${sem.deptId}|${sem.section}|${sem.semester}'] ?? '';
    return TSubject(
      sem: sem,
      subject: subject,
      semLabel: l.isEmpty ? defaultSemesterLabel(sem.semester) : l,
      students: _sortedStudents(names, fathers),
      records: recs,
    );
  }));
  out.sort((a, b) => a.subject.compareTo(b.subject));
  return out;
}

// Subjects (key = dept|section|semester|subject) that have at least one saved
// session on the given date (yyyy-MM-dd). One SQLite query.
Future<Set<String>> subjectsTakenOn(String ymd) async {
  try {
    final db = await LocalDb._open();
    final rows = await db.rawQuery(
        'SELECT DISTINCT dept_id, section, semester, subject FROM sessions WHERE session_id LIKE ?',
        ['$ymd%']);
    return {
      for (final r in rows)
        '${r['dept_id']}|${r['section']}|${r['semester']}|${r['subject']}'
    };
  } catch (e) {
    debugPrint('subjectsTakenOn error: $e');
    return <String>{};
  }
}

// Date filter (Today / This week / This month / Custom range)

class TDateFilter {
  String kind = 'all'; // all | today | week | month | custom
  DateTimeRange? custom;

  DateTime? _dateOf(String id) {
    try {
      return DateFormat('yyyy-MM-dd').parse(id.split('_Session_').first);
    } catch (_) {
      return null;
    }
  }

  bool matches(String id) {
    if (kind == 'all') return true;
    final d = _dateOf(id);
    if (d == null) return false;
    final now = DateTime.now();
    final today = DateTime(now.year, now.month, now.day);
    switch (kind) {
      case 'today':
        return d == today;
      case 'week':
        final start = today.subtract(Duration(days: today.weekday - 1));
        return !d.isBefore(start) &&
            d.isBefore(start.add(const Duration(days: 7)));
      case 'month':
        return d.year == now.year && d.month == now.month;
      case 'custom':
        final c = custom;
        if (c == null) return true;
        return !d.isBefore(c.start) && !d.isAfter(c.end);
    }
    return true;
  }

  String get label {
    switch (kind) {
      case 'today':
        return 'Today';
      case 'week':
        return 'This week';
      case 'month':
        return 'This month';
      case 'custom':
        final c = custom;
        if (c == null) return 'Custom range';
        final f = DateFormat('dd MMM yyyy');
        return '${f.format(c.start)} - ${f.format(c.end)}';
    }
    return 'All dates';
  }
}

class _TDateChips extends StatelessWidget {
  final TDateFilter filter;
  final VoidCallback onChanged;
  const _TDateChips(
      {required this.filter, required this.onChanged});

  Future<void> _pickRange(BuildContext context) async {
    final now = DateTime.now();
    final r = await showDateRangePicker(
      context: context,
      firstDate: DateTime(2020),
      lastDate: DateTime(now.year + 5),
      initialDateRange: filter.custom,
    );
    if (r == null) return;
    filter.kind = 'custom';
    filter.custom = DateTimeRange(
        start: r.start,
        end: DateTime(r.end.year, r.end.month, r.end.day));
    onChanged();
  }

  @override
  Widget build(BuildContext context) {
    Widget chip(String kind, String text) {
      final sel = filter.kind == kind;
      return Padding(
        padding: const EdgeInsets.only(right: 8),
        child: ChoiceChip(
          label: Text(kind == 'custom' && sel ? filter.label : text),
          selected: sel,
          showCheckmark: false,
          selectedColor: kAccent2,
          backgroundColor: kGlass,
          side: BorderSide(color: kAccentLine),
          labelStyle: TextStyle(
              color: sel ? Colors.white : kText, fontSize: 12.5, fontWeight: FontWeight.w600),
          onSelected: (_) {
            if (kind == 'custom') {
              _pickRange(context);
            } else {
              filter.kind = kind;
              onChanged();
            }
          },
        ),
      );
    }

    return SingleChildScrollView(
      scrollDirection: Axis.horizontal,
      padding: const EdgeInsets.symmetric(horizontal: 16),
      child: Row(children: [
          chip('all', 'All dates'),
        chip('today', 'Today'),
        chip('week', 'This week'),
        chip('month', 'This month'),
        chip('custom', 'Custom range'),
      ]),
    );
  }
}

// Simple title bar used by the Records / Reports / Stats tabs.
class _TabTitle extends StatelessWidget {
  final String title;
  final String subtitle;
  const _TabTitle({required this.title, required this.subtitle});

  @override
  Widget build(BuildContext context) {
    return Container(
      width: double.infinity,
      margin: const EdgeInsets.fromLTRB(16, 10, 16, 8),
      padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 12),
      decoration: BoxDecoration(
        color: kGlass,
        borderRadius: BorderRadius.circular(22),
        border: Border.all(color: kGlassBorder),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text(title,
              style:
                  const TextStyle(fontSize: 19, fontWeight: FontWeight.w800)),
          const SizedBox(height: 2),
          Text(subtitle, style: TextStyle(color: kMuted, fontSize: 12.5)),
        ],
      ),
    );
  }
}

// Shares / downloads a generated file. Web: share sheet or download. Mobile:
// writes the file and opens the share sheet (WhatsApp, Save to Files, ...).
Future<void> deliverTeacherFile(
    BuildContext context, List<int> bytes, String fileName,
    {required String text, required bool shareSheet}) async {
  if (kIsWeb) {
    if (shareSheet) {
      await webShareOrDownload(context, bytes, fileName, text: text);
    } else {
      downloadBytes(bytes, fileName);
    }
    return;
  }
  final dir = await getApplicationDocumentsDirectory();
  final path = '${dir.path}/$fileName';
  File(path)
    ..createSync(recursive: true)
    ..writeAsBytesSync(bytes);
  await SharePlus.instance.share(ShareParams(files: [XFile(path)], text: text));
}

// ---------------------------------------------------------------------------
// Shell
// ---------------------------------------------------------------------------
class TeacherShell extends StatefulWidget {
  const TeacherShell({super.key});

  @override
  State<TeacherShell> createState() => _TeacherShellState();
}

class _TeacherShellState extends State<TeacherShell> {
  int _index = 0;
  // Bumped when a data tab is opened, so it reloads from SQLite.
  final ValueNotifier<int> _tick = ValueNotifier<int>(0);
  final ValueNotifier<TeacherPerms> _perms =
      ValueNotifier<TeacherPerms>(TeacherPerms.none);
  StreamSubscription<DocumentSnapshot<Map<String, dynamic>>>? _permSub;

  @override
  void initState() {
    super.initState();
    _permSub = permissionsRef().snapshots().listen((s) {
      _perms.value = TeacherPerms.from(s.data());
    }, onError: (_) {});
  }

  @override
  void dispose() {
    _permSub?.cancel();
    _tick.dispose();
    _perms.dispose();
    super.dispose();
  }

  Widget _bar() {
    const radius = BorderRadius.vertical(top: Radius.circular(24));
    return Container(
      decoration: BoxDecoration(
        color: kBg,
        borderRadius: radius,
        border: Border(top: BorderSide(color: kGlassBorder)),
      ),
      child: ClipRRect(
        borderRadius: radius,
        child: NavigationBar(
          height: 66,
          elevation: 0,
          backgroundColor: Colors.transparent,
          surfaceTintColor: Colors.transparent,
          indicatorColor: kAccent2.withValues(alpha: 0.45),
          selectedIndex: _index,
          onDestinationSelected: (i) {
            setState(() => _index = i);
            if (i != 0) _tick.value++;
          },
          destinations: [
            NavigationDestination(
                icon: Icon(Icons.home_outlined),
                selectedIcon: Icon(Icons.home_rounded, color: kAccent),
                label: 'Home'),
            NavigationDestination(
                icon: Icon(Icons.edit_calendar_outlined),
                selectedIcon: Icon(Icons.edit_calendar, color: kAccent),
                label: 'Records'),
            NavigationDestination(
                icon: Icon(Icons.file_download_outlined),
                selectedIcon: Icon(Icons.file_download, color: kAccent),
                label: 'Reports'),
            NavigationDestination(
                icon: Icon(Icons.bar_chart_outlined),
                selectedIcon: Icon(Icons.bar_chart, color: kAccent),
                label: 'Stats'),
          ],
        ),
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    return PopScope(
      // Back on another tab goes to Home first.
      canPop: _index == 0,
      onPopInvokedWithResult: (didPop, _) {
        if (!didPop) setState(() => _index = 0);
      },
      child: Scaffold(
        body: IndexedStack(
          index: _index,
          children: [
            const TeacherHomeScreen(),
            TeacherRecordsTab(refresh: _tick, perms: _perms),
            TeacherReportsTab(refresh: _tick),
            TeacherStatsTab(refresh: _tick),
          ],
        ),
        bottomNavigationBar: _bar(),
      ),
    );
  }
}

// Base state: loads the teacher's subjects now and whenever the tab is opened.
abstract class _TeacherTabState<T extends StatefulWidget> extends State<T> {
  ValueNotifier<int> get refreshSignal;
  List<TSubject> subjects = [];
  bool loading = true;
  bool _busyLoading = false;

  @override
  void initState() {
    super.initState();
    refreshSignal.addListener(reload);
    reload();
  }

  @override
  void dispose() {
    refreshSignal.removeListener(reload);
    super.dispose();
  }

  Future<void> reload() async {
    if (_busyLoading) return;
    _busyLoading = true;
    try {
      final s = await loadTeacherSubjects();
      if (!mounted) return;
      setState(() {
        subjects = s;
        loading = false;
      });
    } catch (e) {
      debugPrint('Teacher tab load error: $e');
      if (mounted) setState(() => loading = false);
    } finally {
      _busyLoading = false;
    }
  }
}

// ---------------------------------------------------------------------------
// Records tab
// ---------------------------------------------------------------------------
class _RecRow {
  final TSubject s;
  final DateRecord r;
  const _RecRow(this.s, this.r);
}

class _StudentHit {
  final TSubject s;
  final DateRecord r;
  final String name;
  final String roll;
  final String status;
  const _StudentHit(this.s, this.r, this.name, this.roll, this.status);
}

class TeacherRecordsTab extends StatefulWidget {
  final ValueNotifier<int> refresh;
  final ValueNotifier<TeacherPerms> perms;
  const TeacherRecordsTab(
      {super.key, required this.refresh, required this.perms});

  @override
  State<TeacherRecordsTab> createState() => _TeacherRecordsTabState();
}

class _TeacherRecordsTabState extends _TeacherTabState<TeacherRecordsTab> {
  @override
  ValueNotifier<int> get refreshSignal => widget.refresh;

  final TDateFilter _date = TDateFilter();
  final TextEditingController _search = TextEditingController();
  String? _subjectKey; // null = all subjects
  String _q = '';

  @override
  void dispose() {
    _search.dispose();
    super.dispose();
  }

  DateTime? _dateOfId(String id) {
    try {
      return DateFormat('yyyy-MM-dd').parse(id.split('_Session_').first);
    } catch (_) {
      return null;
    }
  }

  int? _sessionOfId(String id) {
    try {
      return int.parse(id.split('_Session_').last);
    } catch (_) {
      return null;
    }
  }

  void _open(TSubject s, DateRecord r) {
    final p = widget.perms.value;
    final canEdit = p.master || p.edit;
    if (!canEdit) {
      showSnack(context, 'Editing is disabled by the administrator.');
    }
    Navigator.push(
      context,
      MaterialPageRoute(
        builder: (_) => SubjectAttendanceScreen(
          sem: s.sem,
          semLabel: s.semLabel,
          subjectName: s.subject,
          initialDate: _dateOfId(r.id),
          initialSession: _sessionOfId(r.id),
          fromRecords: true,
        ),
      ),
    ).then((_) => reload());
  }

  Widget _subjectFilter() {
    return Padding(
      padding: const EdgeInsets.fromLTRB(16, 0, 16, 8),
      child: Container(
        padding: const EdgeInsets.symmetric(horizontal: 12),
        decoration: BoxDecoration(
          color: kGlass,
          borderRadius: BorderRadius.circular(14),
          border: Border.all(color: kGlassBorder),
        ),
        child: DropdownButton<String?>(
          value: _subjectKey,
          isExpanded: true,
          underline: const SizedBox.shrink(),
          dropdownColor: kSurface,
          iconEnabledColor: kAccent,
          items: [
            const DropdownMenuItem<String?>(
                value: null, child: Text('All subjects')),
            for (final s in subjects)
              DropdownMenuItem<String?>(
                  value: s.key,
                  child: Text('${s.subject} • ${s.sem.section} • ${s.semLabel}',
                      overflow: TextOverflow.ellipsis)),
          ],
          onChanged: (v) => setState(() => _subjectKey = v),
        ),
      ),
    );
  }

  Widget _searchBox() {
    return Padding(
      padding: const EdgeInsets.fromLTRB(16, 0, 16, 8),
      child: TextField(
        controller: _search,
        onChanged: (v) => setState(() => _q = v.trim()),
        decoration: InputDecoration(
          hintText: 'Search student name or roll number',
          prefixIcon: Icon(Icons.search, color: kMuted),
          suffixIcon: _q.isEmpty
              ? null
              : IconButton(
                  icon: Icon(Icons.close, color: kMuted),
                  onPressed: () {
                    _search.clear();
                    setState(() => _q = '');
                  },
                ),
          filled: true,
          fillColor: kGlass,
          contentPadding: const EdgeInsets.symmetric(vertical: 10),
          border: OutlineInputBorder(
            borderRadius: BorderRadius.circular(14),
            borderSide: BorderSide(color: kGlassBorder),
          ),
          enabledBorder: OutlineInputBorder(
            borderRadius: BorderRadius.circular(14),
            borderSide: BorderSide(color: kGlassBorder),
          ),
        ),
      ),
    );
  }

  List<TSubject> get _scope => [
        for (final s in subjects)
          if (_subjectKey == null || s.key == _subjectKey) s
      ];

  // Search mode: one row per matching student and session.
  List<_StudentHit> _hits() {
    final q = _q.toLowerCase();
    final out = <_StudentHit>[];
    for (final s in _scope) {
      final matched = [
        for (final st in s.students)
          if ((st['name'] ?? '').toLowerCase().contains(q) ||
              rollOf(st['roll'] ?? '').toLowerCase().contains(q))
            st
      ];
      if (matched.isEmpty) continue;
      for (final r in s.records) {
        if (!_date.matches(r.id)) continue;
        for (final st in matched) {
          final v = r.status[st['roll'] ?? ''];
          if (v == null) continue;
          out.add(_StudentHit(s, r, st['name'] ?? '',
              rollOf(st['roll'] ?? ''), v));
        }
      }
    }
    out.sort((a, b) => b.r.id.compareTo(a.r.id));
    return out.length > 400 ? out.sublist(0, 400) : out;
  }

  Widget _chip(String text, Color color) => Container(
        padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 2),
        decoration: BoxDecoration(
          color: color.withValues(alpha: 0.2),
          borderRadius: BorderRadius.circular(999),
        ),
        child: Text(text,
            style: TextStyle(
                color: color, fontSize: 11, fontWeight: FontWeight.w700)),
      );

  String _dateHeader(String id) {
    final d = _dateOfId(id);
    return d == null ? id : DateFormat('EEE, dd MMM yyyy').format(d);
  }

  Widget _header(String text) => Padding(
        padding: const EdgeInsets.fromLTRB(24, 12, 24, 2),
        child: Text(text.toUpperCase(),
            style: TextStyle(
                color: kLabelBlue,
                fontSize: 11.5,
                fontWeight: FontWeight.w800,
                letterSpacing: 1.2)),
      );

  Widget _recordTile(_RecRow row) {
    final r = row.r;
    var p = 0, a = 0;
    for (final v in r.status.values) {
      if (v == 'P') p++;
      if (v == 'A') a++;
    }
    return AppCard(
      subtle: true,
      onTap: () => _open(row.s, r),
      child: Row(
        children: [
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(row.s.subject.toUpperCase(),
                    maxLines: 2,
                    overflow: TextOverflow.ellipsis,
                    style: kNameStyle.copyWith(fontSize: 14)),
                const SizedBox(height: 2),
                Text(row.s.subtitle,
                    style: TextStyle(color: kMuted, fontSize: 12.5)),
                const SizedBox(height: 6),
                Wrap(spacing: 6, runSpacing: 4, children: [
                  _chip('Session ${_sessionOfId(r.id) ?? '-'}', kLabelBlue),
                  if (r.isLab) _chip('Lab', kLabelBlue),
                  if (r.isFinal) _chip('Final', kLabelBlue),
                ]),
              ],
            ),
          ),
          Column(
            crossAxisAlignment: CrossAxisAlignment.end,
            children: [
              Text('P $p',
                  style: TextStyle(
                      color: kPresent,
                      fontSize: 13,
                      fontWeight: FontWeight.w800)),
              const SizedBox(height: 2),
              Text('A $a',
                  style: TextStyle(
                      color: kAbsent,
                      fontSize: 13,
                      fontWeight: FontWeight.w800)),
            ],
          ),
          const SizedBox(width: 6),
          Icon(Icons.chevron_right_rounded, color: kMuted),
        ],
      ),
    );
  }

  Widget _hitTile(_StudentHit h) {
    final present = h.status == 'P';
    return AppCard(
      subtle: true,
      onTap: () => _open(h.s, h.r),
      child: Row(
        children: [
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text('${h.name}  •  Roll ${h.roll}',
                    maxLines: 2,
                    overflow: TextOverflow.ellipsis,
                    style: kNameStyle.copyWith(fontSize: 14)),
                const SizedBox(height: 2),
                Text(
                    '${h.s.subject} • ${prettySession(h.r.id)}${h.r.isLab ? ' · Lab' : ''}',
                    style: TextStyle(color: kMuted, fontSize: 12.5)),
              ],
            ),
          ),
          _chip(present ? 'P' : 'A', present ? kPresent : kAbsent),
        ],
      ),
    );
  }

  Widget _list() {
    final items = <Widget>[];
    if (_q.isNotEmpty) {
      final hits = _hits();
      if (hits.isEmpty) {
        return const EmptyState(
            icon: Icons.search_off, text: 'No matching student found.');
      }
      String last = '';
      for (final h in hits) {
        final day = h.r.id.split('_Session_').first;
        if (day != last) {
          last = day;
          items.add(_header(_dateHeader(h.r.id)));
        }
        items.add(_hitTile(h));
      }
    } else {
      final rows = <_RecRow>[
        for (final s in _scope)
          for (final r in s.records)
            if (_date.matches(r.id)) _RecRow(s, r)
      ]..sort((a, b) {
          final c = b.r.id.compareTo(a.r.id);
          return c != 0 ? c : a.s.subject.compareTo(b.s.subject);
        });
      if (rows.isEmpty) {
        return const EmptyState(
            icon: Icons.event_busy_outlined,
            text: 'No attendance records for these filters.');
      }
      String last = '';
      for (final row in rows) {
        final day = row.r.id.split('_Session_').first;
        if (day != last) {
          last = day;
          items.add(_header(_dateHeader(row.r.id)));
        }
        items.add(_recordTile(row));
      }
    }
    return RefreshIndicator(
      onRefresh: reload,
      child: ListView(
        physics: const AlwaysScrollableScrollPhysics(),
        padding: const EdgeInsets.only(bottom: 24),
        children: items,
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    return SafeArea(
      bottom: false,
      child: Column(
        children: [
          const _TabTitle(
              title: 'Records',
              subtitle: 'Attendance of all your subjects in one place'),
          if (loading)
            const Expanded(child: Center(child: CircularProgressIndicator()))
          else if (subjects.isEmpty)
            const Expanded(
                child: EmptyState(
                    icon: Icons.bookmark_border,
                    text:
                        'You have not claimed any subject yet.\nClaim a subject from the Home tab.'))
          else ...[
            _subjectFilter(),
            _TDateChips(filter: _date, onChanged: () => setState(() {})),
            const SizedBox(height: 8),
            _searchBox(),
            Expanded(child: _list()),
          ],
        ],
      ),
    );
  }
}

// ---------------------------------------------------------------------------
// Reports tab (Excel / PDF / Share, overall period or one month)
// ---------------------------------------------------------------------------
class TeacherReportsTab extends StatefulWidget {
  final ValueNotifier<int> refresh;
  const TeacherReportsTab({super.key, required this.refresh});

  @override
  State<TeacherReportsTab> createState() => _TeacherReportsTabState();
}

class _TeacherReportsTabState extends _TeacherTabState<TeacherReportsTab> {
  @override
  ValueNotifier<int> get refreshSignal => widget.refresh;

  final TDateFilter _date = TDateFilter();
  bool _allSubjects = true;
  final Set<String> _selected = {};
  bool _monthly = false;
  late DateTime _month = DateTime(DateTime.now().year, DateTime.now().month);
  String _shareFormat = 'xlsx';
  bool _busy = false;

  List<TSubject> get _picked => [
        for (final s in subjects)
          if (_allSubjects || _selected.contains(s.key)) s
      ];

  List<DateRecord> _recsOf(TSubject s) {
    if (_monthly) {
      final prefix = DateFormat('yyyy-MM').format(_month);
      return [for (final r in s.records) if (r.id.startsWith(prefix)) r];
    }
    return [for (final r in s.records) if (_date.matches(r.id)) r];
  }

  String get _periodLabel =>
      _monthly ? DateFormat('MMMM yyyy').format(_month) : _date.label;

  String get _stamp => DateFormat('yyyyMMdd_HHmm').format(DateTime.now());

  Future<List<int>> _buildExcel(List<TSubject> subs) async {
    final files = <String, List<int>>{};
    for (final s in subs) {
      final recs = _recsOf(s);
      if (recs.isEmpty || s.students.isEmpty) continue;
      final bytes = buildAttendanceExcelBytes(
        info: await loadExcelInfo(s.sem, s.subject),
        recs: recs,
        students: s.students,
        useLetters: true,
        showFather: !_monthly,
        showMarks: !_monthly,
      );
      if (bytes == null || bytes.isEmpty) continue;
      final base = exportFileBase(s.sem, s.semLabel, s.subject);
      files['${base}_${_monthly ? DateFormat('yyyy-MM').format(_month) : 'Report'}.xlsx'] =
          bytes;
    }
    if (files.isEmpty) return <int>[];
    if (files.length == 1) {
      _lastName = files.keys.first;
      return files.values.first;
    }
    // The Excel builder writes one sheet per file, so several subjects go into
    // one ZIP with one Excel file per subject.
    final out = zip.Archive();
    files.forEach((name, data) {
      out.addFile(zip.ArchiveFile(name, data.length, data));
    });
    _lastName = 'SAM_Attendance_Excel_$_stamp.zip';
    return zip.ZipEncoder().encode(out) ?? <int>[];
  }

  Future<List<int>> _buildPdf(List<TSubject> subs) async {
    final doc = pw.Document();
    final navy = pdf_lib.PdfColor.fromInt(0xFF1F4CAA);
    final stripe = pdf_lib.PdfColor.fromInt(0xFFF3F6FB);
    final widgets = <pw.Widget>[];
    for (final s in subs) {
      final recs = _recsOf(s);
      if (recs.isEmpty || s.students.isEmpty) continue;
      final data = <List<String>>[];
      for (final st in s.students) {
        final key = st['roll'] ?? '';
        var p = 0, a = 0;
        for (final r in recs) {
          final v = r.status[key];
          if (v == 'P') p++;
          if (v == 'A') a++;
        }
        final pct = recs.isEmpty ? 0.0 : p / recs.length * 100;
        data.add([
          st['name'] ?? '',
          rollOf(key),
          '$p',
          '$a',
          '${pct.toStringAsFixed(1)}%'
        ]);
      }
      widgets.add(pw.SizedBox(height: 10));
      widgets.add(pw.Text(s.subject.toUpperCase(),
          style: pw.TextStyle(
              fontSize: 14, fontWeight: pw.FontWeight.bold, color: navy)));
      widgets.add(pw.Text(
          '${s.subtitle}  |  ${recs.length} session${recs.length == 1 ? '' : 's'}',
          style: const pw.TextStyle(fontSize: 10)));
      widgets.add(pw.SizedBox(height: 6));
      widgets.add(pw.TableHelper.fromTextArray(
        headers: ['Student', 'Roll No.', 'Present', 'Absent', 'Percentage'],
        data: data,
        headerStyle: pw.TextStyle(
            fontWeight: pw.FontWeight.bold,
            fontSize: 10,
            color: pdf_lib.PdfColors.white),
        headerDecoration: pw.BoxDecoration(color: navy),
        cellStyle: const pw.TextStyle(fontSize: 10),
        oddRowDecoration: pw.BoxDecoration(color: stripe),
        cellAlignments: {
          0: pw.Alignment.centerLeft,
          1: pw.Alignment.center,
          2: pw.Alignment.center,
          3: pw.Alignment.center,
          4: pw.Alignment.center,
        },
        columnWidths: {
          0: const pw.FlexColumnWidth(4),
          1: const pw.FlexColumnWidth(1.3),
          2: const pw.FlexColumnWidth(1.3),
          3: const pw.FlexColumnWidth(1.3),
          4: const pw.FlexColumnWidth(1.6),
        },
      ));
    }
    if (widgets.isEmpty) return <int>[];
    doc.addPage(pw.MultiPage(
      pageFormat: pdf_lib.PdfPageFormat.a4,
      margin: const pw.EdgeInsets.all(28),
      header: (ctx) => pw.Container(
        padding: const pw.EdgeInsets.only(bottom: 6),
        margin: const pw.EdgeInsets.only(bottom: 4),
        decoration: pw.BoxDecoration(
            border: pw.Border(bottom: pw.BorderSide(color: navy, width: 1.5))),
        child: pw.Row(
          mainAxisAlignment: pw.MainAxisAlignment.spaceBetween,
          children: [
            pw.Text('SAM',
                style: pw.TextStyle(
                    fontSize: 20, fontWeight: pw.FontWeight.bold, color: navy)),
            pw.Column(crossAxisAlignment: pw.CrossAxisAlignment.end, children: [
              pw.Text('Attendance Report',
                  style: pw.TextStyle(
                      fontSize: 12, fontWeight: pw.FontWeight.bold)),
              pw.Text('$_periodLabel  |  ${AppSession.teacherName}',
                  style: const pw.TextStyle(fontSize: 9)),
            ]),
          ],
        ),
      ),
      footer: (ctx) => pw.Align(
        alignment: pw.Alignment.centerRight,
        child: pw.Text('Page ${ctx.pageNumber} of ${ctx.pagesCount}',
            style: const pw.TextStyle(fontSize: 8)),
      ),
      build: (ctx) => widgets,
    ));
    _lastName = 'SAM_Attendance_Report_$_stamp.pdf';
    return await doc.save();
  }

  String _lastName = 'report';

  Future<void> _run(String format, {required bool shareSheet}) async {
    if (_busy) return;
    final subs = _picked;
    if (subs.isEmpty) {
      showSnack(context, 'Select at least one subject.', color: kAbsent);
      return;
    }
    setState(() => _busy = true);
    try {
      final bytes =
          format == 'pdf' ? await _buildPdf(subs) : await _buildExcel(subs);
      if (bytes.isEmpty) {
        if (mounted) {
          showSnack(context, 'No attendance records found for these filters.',
              color: kAbsent);
        }
        return;
      }
      if (!mounted) return;
      await deliverTeacherFile(context, bytes, _lastName,
          text: 'SAM attendance report - $_periodLabel',
          shareSheet: shareSheet);
    } catch (e) {
      debugPrint('Report error: $e');
      if (mounted) {
        showSnack(context, 'Could not create the report. Please try again.',
            color: kAbsent);
      }
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  Widget _sectionLabel(String t) => Padding(
        padding: const EdgeInsets.fromLTRB(24, 14, 24, 6),
        child: Text(t.toUpperCase(),
            style: TextStyle(
                color: kLabelBlue,
                fontSize: 11.5,
                fontWeight: FontWeight.w800,
                letterSpacing: 1.2)),
      );

  Widget _subjectPicker() {
    return Container(
      margin: const EdgeInsets.symmetric(horizontal: 16),
      decoration: BoxDecoration(
        color: kGlass,
        borderRadius: BorderRadius.circular(18),
        border: Border.all(color: kGlassBorder),
      ),
      child: Column(
        children: [
          CheckboxListTile(
            dense: true,
            activeColor: kAccent2,
            title: const Text('All subjects',
                style: TextStyle(fontWeight: FontWeight.w700)),
            value: _allSubjects,
            onChanged: (v) => setState(() => _allSubjects = v ?? true),
          ),
          if (!_allSubjects)
            for (final s in subjects)
              CheckboxListTile(
                dense: true,
                activeColor: kAccent2,
                title: Text(s.subject, overflow: TextOverflow.ellipsis),
                subtitle: Text(s.subtitle,
                    style: TextStyle(color: kMuted, fontSize: 12)),
                value: _selected.contains(s.key),
                onChanged: (v) => setState(() {
                  if (v == true) {
                    _selected.add(s.key);
                  } else {
                    _selected.remove(s.key);
                  }
                }),
              ),
        ],
      ),
    );
  }

  Widget _modeSwitch() {
    Widget chip(String text, bool monthly) => Padding(
          padding: const EdgeInsets.only(right: 8),
          child: ChoiceChip(
            label: Text(text),
            selected: _monthly == monthly,
            showCheckmark: false,
            selectedColor: kAccent2,
            backgroundColor: kGlass,
            side: BorderSide(color: kAccentLine),
            labelStyle: TextStyle(
                color: _monthly == monthly ? Colors.white : kText,
                fontSize: 12.5,
                fontWeight: FontWeight.w600),
            onSelected: (_) => setState(() => _monthly = monthly),
          ),
        );
    return Padding(
      padding: const EdgeInsets.symmetric(horizontal: 16),
      child: Row(children: [
        chip('Date range', false),
        chip('Monthly attendance', true),
      ]),
    );
  }

  Widget _monthPicker() {
    final now = DateTime.now();
    final months = [
      for (var i = 0; i < 12; i++) DateTime(now.year, now.month - i)
    ];
    return Padding(
      padding: const EdgeInsets.fromLTRB(16, 10, 16, 0),
      child: Container(
        padding: const EdgeInsets.symmetric(horizontal: 12),
        decoration: BoxDecoration(
          color: kGlass,
          borderRadius: BorderRadius.circular(14),
          border: Border.all(color: kGlassBorder),
        ),
        child: DropdownButton<DateTime>(
          value: months.firstWhere(
              (m) => m.year == _month.year && m.month == _month.month,
              orElse: () => months.first),
          isExpanded: true,
          underline: const SizedBox.shrink(),
          dropdownColor: kSurface,
          iconEnabledColor: kAccent,
          items: [
            for (final m in months)
              DropdownMenuItem(
                  value: m, child: Text(DateFormat('MMMM yyyy').format(m))),
          ],
          onChanged: (v) {
            if (v != null) setState(() => _month = v);
          },
        ),
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    return SafeArea(
      bottom: false,
      child: Column(
        children: [
          const _TabTitle(
              title: 'Reports',
              subtitle: 'Download or share Excel and PDF attendance reports'),
          if (loading)
            const Expanded(child: Center(child: CircularProgressIndicator()))
          else if (subjects.isEmpty)
            const Expanded(
                child: EmptyState(
                    icon: Icons.bookmark_border,
                    text:
                        'You have not claimed any subject yet.\nClaim a subject from the Home tab.'))
          else
            Expanded(
              child: ListView(
                padding: const EdgeInsets.only(bottom: 24),
                children: [
                  _sectionLabel('Subjects'),
                  _subjectPicker(),
                  _sectionLabel('Period'),
                  _modeSwitch(),
                  const SizedBox(height: 10),
                  if (_monthly)
                    _monthPicker()
                  else
                    _TDateChips(
                        filter: _date, onChanged: () => setState(() {})),
                  _sectionLabel('Export'),
                  Padding(
                    padding: const EdgeInsets.symmetric(horizontal: 16),
                    child: Row(
                      children: [
                        Expanded(
                          child: GradPill(
                            label: 'Download Excel',
                            icon: Icons.table_chart_outlined,
                            expand: true,
                            height: 46,
                            enabled: !_busy,
                            onTap: _busy
                                ? null
                                : () => _run('xlsx', shareSheet: false),
                          ),
                        ),
                        const SizedBox(width: 10),
                        Expanded(
                          child: GradPill(
                            label: 'Download PDF',
                            icon: Icons.picture_as_pdf_outlined,
                            expand: true,
                            height: 46,
                            enabled: !_busy,
                            onTap: _busy
                                ? null
                                : () => _run('pdf', shareSheet: false),
                          ),
                        ),
                      ],
                    ),
                  ),
                  const SizedBox(height: 10),
                  Padding(
                    padding: const EdgeInsets.symmetric(horizontal: 16),
                    child: Row(
                      children: [
                        ChoiceChip(
                          label: const Text('Excel'),
                          selected: _shareFormat == 'xlsx',
                          showCheckmark: false,
                          selectedColor: kAccent2,
                          backgroundColor: kGlass,
                          side: BorderSide(color: kAccentLine),
                          labelStyle: TextStyle(color: _shareFormat == 'xlsx' ? Colors.white : kText),
                          onSelected: (_) =>
                              setState(() => _shareFormat = 'xlsx'),
                        ),
                        const SizedBox(width: 8),
                        ChoiceChip(
                          label: const Text('PDF'),
                          selected: _shareFormat == 'pdf',
                          showCheckmark: false,
                          selectedColor: kAccent2,
                          backgroundColor: kGlass,
                          side: BorderSide(color: kAccentLine),
                          labelStyle: TextStyle(color: _shareFormat == 'pdf' ? Colors.white : kText),
                          onSelected: (_) =>
                              setState(() => _shareFormat = 'pdf'),
                        ),
                        const SizedBox(width: 12),
                        Expanded(
                          child: GradPill(
                            label: 'Share',
                            icon: Icons.share_outlined,
                            filled: false,
                            expand: true,
                            height: 44,
                            enabled: !_busy,
                            onTap: _busy
                                ? null
                                : () => _run(_shareFormat, shareSheet: true),
                          ),
                        ),
                      ],
                    ),
                  ),
                  if (_busy)
                    Padding(
                      padding: EdgeInsets.fromLTRB(16, 18, 16, 0),
                      child: Row(
                        mainAxisAlignment: MainAxisAlignment.center,
                        children: [
                          SizedBox(
                              width: 20,
                              height: 20,
                              child: CircularProgressIndicator(strokeWidth: 2)),
                          SizedBox(width: 12),
                          Text('Generating report...',
                              style: TextStyle(color: kMuted)),
                        ],
                      ),
                    ),
                ],
              ),
            ),
        ],
      ),
    );
  }
}

// ---------------------------------------------------------------------------
// Stats tab
// ---------------------------------------------------------------------------
class _LowRow {
  final String name;
  final String roll;
  final String subject;
  final double pct;
  final String subjectKey;
  const _LowRow(this.name, this.roll, this.subject, this.pct, this.subjectKey);
}

class _SubjStat {
  final TSubject s;
  final int sessions;
  final double? pct; // null = no sessions yet
  const _SubjStat(this.s, this.sessions, this.pct);
}

class TeacherStatsTab extends StatefulWidget {
  final ValueNotifier<int> refresh;
  const TeacherStatsTab({super.key, required this.refresh});

  @override
  State<TeacherStatsTab> createState() => _TeacherStatsTabState();
}

class _TeacherStatsTabState extends _TeacherTabState<TeacherStatsTab> {
  @override
  ValueNotifier<int> get refreshSignal => widget.refresh;

  final TDateFilter _date = TDateFilter();
  bool _busy = false;
  // Subject tapped in the list; null = show low-attendance students of all subjects.
  String? _selectedKey;

  // Student % = present sessions / sessions taken (same rule as the subject Stats).
  ({
    List<_SubjStat> subjects,
    List<_LowRow> low,
    double? overall,
    int students,
    int sessions
  }) _compute() {
    final stats = <_SubjStat>[];
    final low = <_LowRow>[];
    final studentKeys = <String>{};
    var sumPct = 0.0;
    var countPct = 0;
    var totalSessions = 0;
    for (final s in subjects) {
      final recs = [for (final r in s.records) if (_date.matches(r.id)) r];
      totalSessions += recs.length;
      double? subjPct;
      if (recs.isNotEmpty && s.students.isNotEmpty) {
        var sum = 0.0;
        for (final st in s.students) {
          final key = st['roll'] ?? '';
          studentKeys.add('${s.sem.deptId}|${s.sem.section}|${s.sem.semester}|$key');
          var p = 0;
          for (final r in recs) {
            if (r.status[key] == 'P') p++;
          }
          final pct = p / recs.length * 100;
          sum += pct;
          sumPct += pct;
          countPct++;
          if (pct < kLowAttendanceThreshold) {
            low.add(_LowRow(
                st['name'] ?? '', rollOf(key), s.subject, pct, s.key));
          }
        }
        subjPct = sum / s.students.length;
      } else {
        for (final st in s.students) {
          studentKeys.add(
              '${s.sem.deptId}|${s.sem.section}|${s.sem.semester}|${st['roll'] ?? ''}');
        }
      }
      stats.add(_SubjStat(s, recs.length, subjPct));
    }
    low.sort((a, b) => a.pct.compareTo(b.pct));
    return (
      subjects: stats,
      low: low,
      overall: countPct == 0 ? null : sumPct / countPct,
      students: studentKeys.length,
      sessions: totalSessions,
    );
  }

  Future<void> _exportLowPdf(List<_LowRow> low) async {
    if (_busy) return;
    if (low.isEmpty) {
      showSnack(context, 'No students below ${kLowAttendanceThreshold.toStringAsFixed(0)}% attendance.');
      return;
    }
    setState(() => _busy = true);
    try {
      final navy = pdf_lib.PdfColor.fromInt(0xFF1F4CAA);
      final stripe = pdf_lib.PdfColor.fromInt(0xFFF3F6FB);
      final doc = pw.Document();
      doc.addPage(pw.MultiPage(
        pageFormat: pdf_lib.PdfPageFormat.a4,
        margin: const pw.EdgeInsets.all(28),
        header: (ctx) => pw.Container(
          padding: const pw.EdgeInsets.only(bottom: 6),
          margin: const pw.EdgeInsets.only(bottom: 8),
          decoration: pw.BoxDecoration(
              border:
                  pw.Border(bottom: pw.BorderSide(color: navy, width: 1.5))),
          child: pw.Row(
            mainAxisAlignment: pw.MainAxisAlignment.spaceBetween,
            children: [
              pw.Text('SAM',
                  style: pw.TextStyle(
                      fontSize: 20,
                      fontWeight: pw.FontWeight.bold,
                      color: navy)),
              pw.Column(
                  crossAxisAlignment: pw.CrossAxisAlignment.end,
                  children: [
                    pw.Text(
                        'Low Attendance (below ${kLowAttendanceThreshold.toStringAsFixed(0)}%)',
                        style: pw.TextStyle(
                            fontSize: 12, fontWeight: pw.FontWeight.bold)),
                    pw.Text('${_date.label}  |  ${AppSession.teacherName}',
                        style: const pw.TextStyle(fontSize: 9)),
                  ]),
            ],
          ),
        ),
        footer: (ctx) => pw.Align(
          alignment: pw.Alignment.centerRight,
          child: pw.Text('Page ${ctx.pageNumber} of ${ctx.pagesCount}',
              style: const pw.TextStyle(fontSize: 8)),
        ),
        build: (ctx) => [
          pw.TableHelper.fromTextArray(
            headers: ['Student', 'Roll No.', 'Subject', 'Percentage'],
            data: [
              for (final r in low)
                [r.name, r.roll, r.subject, '${r.pct.toStringAsFixed(1)}%']
            ],
            headerStyle: pw.TextStyle(
                fontWeight: pw.FontWeight.bold,
                fontSize: 10,
                color: pdf_lib.PdfColors.white),
            headerDecoration: pw.BoxDecoration(color: navy),
            cellStyle: const pw.TextStyle(fontSize: 10),
            oddRowDecoration: pw.BoxDecoration(color: stripe),
            cellAlignments: {
              0: pw.Alignment.centerLeft,
              1: pw.Alignment.center,
              2: pw.Alignment.centerLeft,
              3: pw.Alignment.center,
            },
            columnWidths: {
              0: const pw.FlexColumnWidth(4),
              1: const pw.FlexColumnWidth(1.3),
              2: const pw.FlexColumnWidth(3),
              3: const pw.FlexColumnWidth(1.6),
            },
          ),
        ],
      ));
      final bytes = await doc.save();
      if (!mounted) return;
      await deliverTeacherFile(context, bytes,
          'SAM_Low_Attendance_${DateFormat('yyyyMMdd_HHmm').format(DateTime.now())}.pdf',
          text: 'SAM low attendance list - ${_date.label}', shareSheet: true);
    } catch (e) {
      debugPrint('Low attendance PDF error: $e');
      if (mounted) {
        showSnack(context, 'Could not create the PDF. Please try again.',
            color: kAbsent);
      }
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  Widget _summaryItem(String value, String label) => Expanded(
        child: Column(
          children: [
            Text(value,
                style: TextStyle(
                    fontSize: 18,
                    fontWeight: FontWeight.w800,
                    color: kText)),
            const SizedBox(height: 2),
            Text(label,
                textAlign: TextAlign.center,
                style: TextStyle(color: kMuted, fontSize: 11.5)),
          ],
        ),
      );

  Widget _summaryCard(double? overall, int students, int sessions) {
    final pct = overall;
    return AppCard(
      child: Column(
        children: [
          Text(pct == null ? '--' : '${pct.toStringAsFixed(1)}%',
              style: TextStyle(
                  fontSize: 36,
                  fontWeight: FontWeight.w800,
                  color: pct == null || pct >= kLowAttendanceThreshold
                      ? kPresent
                      : kAbsent)),
          Text('Overall attendance',
              style: TextStyle(color: kMuted, fontSize: 12.5)),
          const SizedBox(height: 12),
          Row(children: [
            _summaryItem('${subjects.length}', 'Subjects'),
            _summaryItem('$students', 'Students'),
            _summaryItem('$sessions', 'Sessions taken'),
          ]),
        ],
      ),
    );
  }

  Widget _subjectTile(_SubjStat st) {
    final pct = st.pct;
    final ok = pct == null || pct >= kLowAttendanceThreshold;
    final selected = _selectedKey == st.s.key;
    return GestureDetector(
      behavior: HitTestBehavior.opaque,
      onTap: () => setState(
          () => _selectedKey = selected ? null : st.s.key),
      child: AppCard(
      subtle: true,
      borderColor: selected ? kLabelBlue : null,
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(st.s.subject.toUpperCase(),
                        maxLines: 2,
                        overflow: TextOverflow.ellipsis,
                        style: kNameStyle.copyWith(fontSize: 14)),
                    const SizedBox(height: 2),
                    Text('${st.s.subtitle} • ${st.sessions} sessions',
                        style:
                            TextStyle(color: kMuted, fontSize: 12.5)),
                  ],
                ),
              ),
              Text(pct == null ? '--' : '${pct.toStringAsFixed(1)}%',
                  style: TextStyle(
                      fontSize: 16,
                      fontWeight: FontWeight.w800,
                      color: ok ? kPresent : kAbsent)),
            ],
          ),
          const SizedBox(height: 8),
          ClipRRect(
            borderRadius: BorderRadius.circular(8),
            child: LinearProgressIndicator(
              value: ((pct ?? 0) / 100).clamp(0.0, 1.0),
              minHeight: 8,
              backgroundColor: kFillMid,
              valueColor:
                  AlwaysStoppedAnimation<Color>(ok ? kPresent : kAbsent),
            ),
          ),
        ],
      ),
    ));
  }

  Widget _lowTile(_LowRow r) => AppCard(
        subtle: true,
        borderColor: kAbsent.withValues(alpha: 0.6),
        child: Row(
          children: [
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text('${r.name}  •  Roll ${r.roll}',
                      maxLines: 2,
                      overflow: TextOverflow.ellipsis,
                      style: kNameStyle.copyWith(fontSize: 14)),
                  const SizedBox(height: 2),
                  Text(r.subject,
                      style: TextStyle(color: kMuted, fontSize: 12.5)),
                ],
              ),
            ),
            Text('${r.pct.toStringAsFixed(1)}%',
                style: TextStyle(
                    color: kAbsent,
                    fontSize: 15,
                    fontWeight: FontWeight.w800)),
          ],
        ),
      );

  Widget _label(String t) => Padding(
        padding: const EdgeInsets.fromLTRB(24, 14, 24, 4),
        child: Text(t.toUpperCase(),
            style: TextStyle(
                color: kLabelBlue,
                fontSize: 11.5,
                fontWeight: FontWeight.w800,
                letterSpacing: 1.2)),
      );

  @override
  Widget build(BuildContext context) {
    return SafeArea(
      bottom: false,
      child: Column(
        children: [
          const _TabTitle(
              title: 'Stats',
              subtitle: 'Overall percentages and low attendance students'),
          if (loading)
            const Expanded(child: Center(child: CircularProgressIndicator()))
          else if (subjects.isEmpty)
            const Expanded(
                child: EmptyState(
                    icon: Icons.bookmark_border,
                    text:
                        'You have not claimed any subject yet.\nClaim a subject from the Home tab.'))
          else
            Expanded(child: _body()),
        ],
      ),
    );
  }

  Widget _body() {
    final c = _compute();
    // If the selected subject no longer exists, fall back to all subjects.
    if (_selectedKey != null &&
        !c.subjects.any((s) => s.s.key == _selectedKey)) {
      _selectedKey = null;
    }
    final lowList = _selectedKey == null
        ? c.low
        : [for (final r in c.low) if (r.subjectKey == _selectedKey) r];
    final selStat = _selectedKey == null
        ? null
        : c.subjects.firstWhere((s) => s.s.key == _selectedKey);
    final shown = lowList.length > 100 ? lowList.sublist(0, 100) : lowList;
    return RefreshIndicator(
      onRefresh: reload,
      child: ListView(
        physics: const AlwaysScrollableScrollPhysics(),
        padding: const EdgeInsets.only(bottom: 24),
        children: [
          _TDateChips(filter: _date, onChanged: () => setState(() {})),
          const SizedBox(height: 6),
          _summaryCard(c.overall, c.students, c.sessions),
          _label('Subjects'),
          for (final st in c.subjects) _subjectTile(st),
          _label(
              'Low attendance (below ${kLowAttendanceThreshold.toStringAsFixed(0)}%)'),
          if (selStat != null)
            Padding(
              padding: const EdgeInsets.fromLTRB(24, 2, 24, 6),
              child: Row(children: [
                Expanded(
                  child: Text(
                      'Showing only: ${selStat.s.subject} - ${selStat.s.subtitle}',
                      style: TextStyle(color: kMuted, fontSize: 12.5)),
                ),
                TextButton(
                  onPressed: () => setState(() => _selectedKey = null),
                  child: const Text('Show all'),
                ),
              ]),
            )
          else
            Padding(
              padding: EdgeInsets.fromLTRB(24, 0, 24, 4),
              child: Text('Tap a subject above to see only its low attendance students.',
                  style: TextStyle(color: kMuted, fontSize: 12)),
            ),
          if (lowList.isEmpty)
            Padding(
              padding: EdgeInsets.fromLTRB(24, 6, 24, 6),
              child: Text('No student is below the limit.',
                  style: TextStyle(color: kMuted)),
            )
          else ...[
            for (final r in shown) _lowTile(r),
            if (lowList.length > shown.length)
              Padding(
                padding: const EdgeInsets.fromLTRB(24, 6, 24, 0),
                child: Text(
                    'Showing the lowest ${shown.length} of ${lowList.length}. The PDF has the full list.',
                    style: TextStyle(color: kMuted, fontSize: 12)),
              ),
          ],
          Padding(
            padding: const EdgeInsets.fromLTRB(16, 14, 16, 0),
            child: GradPill(
              label: 'Export low attendance list (PDF)',
              icon: Icons.picture_as_pdf_outlined,
              expand: true,
              height: 46,
              enabled: !_busy,
              onTap: _busy ? null : () => _exportLowPdf(lowList),
            ),
          ),
          if (_busy)
            const Padding(
              padding: EdgeInsets.only(top: 14),
              child: Center(
                  child: SizedBox(
                      width: 22,
                      height: 22,
                      child: CircularProgressIndicator(strokeWidth: 2))),
            ),
        ],
      ),
    );
  }
}
