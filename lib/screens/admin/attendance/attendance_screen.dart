import '../../../widgets/live_screen.dart';
import '../../../widgets/saved_first.dart';
import 'dart:convert';

import 'package:flutter/material.dart';
import 'package:share_plus/share_plus.dart';

import '../../../core/roles/mobile_access.dart';
import '../../../core/theme/app_text_styles.dart';
import '../../../models/admin_records.dart';
import '../../../models/app_user.dart';
import '../../../models/attendance_summary.dart';
import '../../../models/delivery_attendance_record.dart';
import '../../../models/list_pagination.dart';
import '../../../providers/api_provider.dart';
import '../../../services/api_service.dart';
import '../../../widgets/admin/app_drawer.dart';

class AttendanceScreen extends StatefulWidget {
  const AttendanceScreen({super.key});

  @override
  State<AttendanceScreen> createState() => _AttendanceScreenState();
}

class _AttendanceScreenState extends State<AttendanceScreen>
    with LiveScreen, SavedFirst {
  @override
  bool get visible => !_busy;
  @override
  Future<void> reloadVisible() async => _load();

  static const _maxPages = 20;

  DateTime _date = DateTime.now();
  AttendanceSummary? _summary;
  bool _busy = false;
  bool _didLoad = false;
  String? _error;

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    if (!_didLoad) {
      _didLoad = true;
      _load();
    }
  }

  String _day(DateTime value) => value.toIso8601String().substring(0, 10);

  Future<List<AppUser>> _allStaff(ApiService service) async {
    final pagination = ListPagination()..pageSize = 100;
    final users = <AppUser>[];
    try {
      for (var page = 1; page <= _maxPages; page++) {
        pagination.page = page;
        users.addAll(await service.fetchUsers(pagination: pagination));
        if (page >= pagination.totalPages) break;
      }
    } finally {
      pagination.dispose();
    }
    return users;
  }

  Future<List<RecordMap>> _records(ApiService service, DateTime date) async {
    final records = <RecordMap>[];
    for (var page = 1; page <= _maxPages; page++) {
      final rows = AdminRows.parse(
        await service.adminRead('/attendance', {
          // `date` is one firm calendar day and wins on a server that knows
          // it; the range keeps an older server to the same day.
          'date': _day(date),
          'date_from': _day(date),
          'date_to': _day(date),
          'page': '$page',
          'page_size': '100',
        }),
        '/attendance',
        page,
      );
      records.addAll(rows.items);
      if (page >= rows.pages) break;
    }
    return records;
  }

  Future<void> _load() {
    final service = ApiProviderScope.read(context).service;
    final date = _date;
    return loadSavedFirst(
      view: _day(date),
      // Staff and attendance do not depend on each other: load both at once.
      fetch: () async {
        final results = await Future.wait<Object>([
          _allStaff(service),
          _records(service, date),
        ]);
        return AttendanceSummary.from(
          results[0] as List<AppUser>,
          results[1] as List<RecordMap>,
        );
      },
      show: (summary) => _summary = summary,
      loading: (value) {
        _busy = value;
        if (value) _summary = null;
      },
      failed: (error) => _error = error == null
          ? null
          : 'Unable to load attendance. Check access and connection.',
    );
  }

  void _message(String text) =>
      ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text(text)));

  Future<void> _pickDate() async {
    final picked = await showDatePicker(
      context: context,
      firstDate: DateTime(2000),
      lastDate: DateTime.now(),
      initialDate: _date,
    );
    if (picked == null || !mounted) return;
    _date = picked;
    await _load();
  }

  Future<void> _setLogout(StaffAttendance row) async {
    final picked = await showTimePicker(
      context: context,
      helpText: 'Logout time for ${row.name}',
      initialTime: TimeOfDay.fromDateTime(
        row.record?.checkOut?.toLocal() ??
            DateTime(_date.year, _date.month, _date.day, 18),
      ),
    );
    if (picked == null || !mounted) return;
    final logout = DateTime(
      _date.year,
      _date.month,
      _date.day,
      picked.hour,
      picked.minute,
    );
    final login = row.record?.checkIn?.toLocal();
    if (login != null && !logout.isAfter(login)) {
      _message('Logout time must be after the login time.');
      return;
    }
    if (logout.isAfter(DateTime.now())) {
      _message('Logout time cannot be in the future.');
      return;
    }
    setState(() => _busy = true);
    try {
      await ApiProviderScope.read(
        context,
      ).service.setAttendanceLogout(row.recordId, logout);
      if (!mounted) return;
      _message('Logout time saved.');
      await _load();
    } on ApiException catch (error) {
      if (!mounted) return;
      setState(() => _busy = false);
      _message(
        error.statusCode == 404 || error.statusCode == 405
            ? 'The server does not support correcting attendance yet.'
            : error.message,
      );
    } catch (_) {
      if (!mounted) return;
      setState(() => _busy = false);
      _message('Could not save. Refresh before trying again.');
    }
  }

  /// The admin's own attendance, as before.
  Future<void> _clock(bool login) async {
    final confirmed = await showDialog<bool>(
      context: context,
      builder: (dialog) => AlertDialog(
        title: Text(login ? 'Log yourself in now?' : 'Log yourself out now?'),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(dialog, false),
            child: const Text('Cancel'),
          ),
          FilledButton(
            onPressed: () => Navigator.pop(dialog, true),
            child: const Text('Continue'),
          ),
        ],
      ),
    );
    if (confirmed != true || !mounted) return;
    setState(() => _busy = true);
    try {
      await ApiProviderScope.read(context).service.checkInAttendance(
        login ? 'office_check_in' : 'final_check_out',
      );
      if (!mounted) return;
      _message('Attendance recorded.');
      _date = DateTime.now();
      await _load();
    } catch (_) {
      if (!mounted) return;
      setState(() => _busy = false);
      _message('Could not confirm the result. Refresh before trying again.');
    }
  }

  Future<void> _share(AttendanceSummary summary) async {
    final box = context.findRenderObject() as RenderBox;
    final csv = attendanceCsv([
      for (final row in summary.rows)
        if (row.record != null) {...row.raw, 'employee_name': row.name},
    ]);
    await Share.shareXFiles(
      [
        XFile.fromData(
          utf8.encode(csv),
          mimeType: 'text/csv',
          name: 'attendance.csv',
        ),
      ],
      fileNameOverrides: ['attendance.csv'],
      sharePositionOrigin: box.localToGlobal(Offset.zero) & box.size,
    );
  }

  @override
  Widget build(BuildContext context) {
    if (!verifiedOwner(ApiProviderScope.of(context).authMe)) {
      return const Scaffold(body: Center(child: Text('Admin access required')));
    }
    final summary = _summary;
    return Scaffold(
      drawer: const AppDrawer(activeItem: 'Attendance'),
      appBar: AppBar(
        title: const Text('Attendance'),
        actions: [
          if (summary != null && summary.attended > 0)
            IconButton(
              tooltip: 'Share attendance',
              icon: const Icon(Icons.ios_share),
              onPressed: _busy ? null : () => _share(summary),
            ),
          IconButton(
            tooltip: 'Refresh',
            icon: const Icon(Icons.refresh),
            onPressed: _busy ? null : _load,
          ),
        ],
      ),
      body: SafeArea(
        child: RefreshIndicator(
          onRefresh: _load,
          child: ListView(
            padding: const EdgeInsets.all(16),
            physics: const AlwaysScrollableScrollPhysics(),
            children: [
              OutlinedButton.icon(
                onPressed: _busy ? null : _pickDate,
                icon: const Icon(Icons.calendar_month),
                label: Text(formatAttendanceDate(_date)),
              ),
              Wrap(
                spacing: 8,
                children: [
                  OutlinedButton(
                    onPressed: _busy ? null : () => _clock(true),
                    child: const Text('Login'),
                  ),
                  OutlinedButton(
                    onPressed: _busy ? null : () => _clock(false),
                    child: const Text('Logout'),
                  ),
                ],
              ),
              if (_busy) const LinearProgressIndicator(),
              if (_error != null) ...[
                Text(_error!),
                TextButton(onPressed: _load, child: const Text('Retry')),
              ],
              if (summary != null) ...[
                const SizedBox(height: 8),
                Row(
                  children: [
                    _Metric('Total Staff', '${summary.total}'),
                    _Metric('Attended Staff', '${summary.attended}'),
                  ],
                ),
                Row(
                  children: [
                    _Metric('Not Attended', '${summary.notAttended}'),
                    _Metric(
                      'Attendance',
                      '${summary.percentage.toStringAsFixed(2)}%',
                    ),
                  ],
                ),
                const SizedBox(height: 8),
                if (summary.rows.isEmpty)
                  const Center(child: Text('No staff found')),
                for (final row in summary.rows)
                  _StaffRow(
                    row: row,
                    onSetLogout: _busy || row.recordId.isEmpty
                        ? null
                        : () => _setLogout(row),
                  ),
              ],
            ],
          ),
        ),
      ),
    );
  }
}

class _Metric extends StatelessWidget {
  final String label;
  final String value;

  const _Metric(this.label, this.value);

  @override
  Widget build(BuildContext context) {
    return Expanded(
      child: Card(
        child: Padding(
          padding: const EdgeInsets.all(12),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text(value, style: AppTextStyles.importantNumber),
              Text(label, style: AppTextStyles.smallStrong),
            ],
          ),
        ),
      ),
    );
  }
}

class _StaffRow extends StatelessWidget {
  final StaffAttendance row;
  final VoidCallback? onSetLogout;

  const _StaffRow({required this.row, required this.onSetLogout});

  /// The server's figure; absent until both login and logout are recorded.
  static String _worked(Object? value) {
    final minutes = int.tryParse('${value ?? ''}');
    return minutes == null ? '' : '\nWorked: ${minutes ~/ 60}h ${minutes % 60}m';
  }

  @override
  Widget build(BuildContext context) {
    final record = row.record;
    final role = row.role.replaceAll('_', ' ');
    return Card(
      child: ListTile(
        title: Text(row.name),
        subtitle: Text(
          record?.checkIn == null
              ? '$role\nNot attended'
              : '$role\nLogin: ${formatAttendanceTime(record!.checkIn)}  '
                    'Logout: ${formatAttendanceTime(record.checkOut)}'
                    '${_worked(row.raw['working_minutes'])}',
        ),
        isThreeLine: true,
        trailing: record?.checkIn == null
            ? null
            : IconButton(
                tooltip: 'Set logout time',
                icon: const Icon(Icons.edit_calendar_outlined),
                onPressed: onSetLogout,
              ),
      ),
    );
  }
}
