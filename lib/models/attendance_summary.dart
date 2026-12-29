import '../core/roles/app_role.dart';
import 'admin_records.dart';
import 'app_user.dart';
import 'delivery_attendance_record.dart';

class StaffAttendance {
  final String userId;
  final String name;
  final String role;
  final RecordMap raw;
  final DeliveryAttendanceRecord? record;

  const StaffAttendance({
    required this.userId,
    required this.name,
    required this.role,
    this.raw = const {},
    this.record,
  });

  String get recordId => raw['id']?.toString() ?? '';
  bool get attended => record?.checkIn != null;
}

/// One day's attendance measured against all staff, not only those who logged
/// in. The Company Admin and deactivated accounts are not counted.
class AttendanceSummary {
  final List<StaffAttendance> rows;

  const AttendanceSummary(this.rows);

  factory AttendanceSummary.from(List<AppUser> users, List<RecordMap> records) {
    final byUser = <String, RecordMap>{
      for (final row in records) '${row['user_id'] ?? row['employee_id']}': row,
    };
    final rows = [
      for (final user in users)
        if (user.isActive != false && !_isAdmin(user))
          StaffAttendance(
            userId: user.id,
            name: user.name.trim().isNotEmpty ? user.name : user.email,
            role: user.role ?? user.systemRole ?? '',
            raw: byUser[user.id] ?? const {},
            record: byUser[user.id] == null
                ? null
                : DeliveryAttendanceRecord.fromJson(byUser[user.id]!),
          ),
    ];
    // Those who attended first, then by name.
    rows.sort(
      (a, b) => a.attended == b.attended
          ? a.name.toLowerCase().compareTo(b.name.toLowerCase())
          : (a.attended ? -1 : 1),
    );
    return AttendanceSummary(rows);
  }

  static bool _isAdmin(AppUser user) {
    final role = AppRole.fromRaw(user.role ?? user.systemRole);
    return role == AppRole.admin || role == AppRole.superAdmin;
  }

  int get total => rows.length;
  int get attended => rows.where((row) => row.attended).length;
  int get notAttended => total - attended;
  double get percentage => total == 0 ? 0 : attended / total * 100;
}
