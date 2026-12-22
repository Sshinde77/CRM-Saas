import 'dart:io';

import '../lib/core/roles/mobile_access.dart';
import '../lib/core/roles/app_role.dart';
import '../lib/models/auth_models.dart';
import '../lib/models/admin_records.dart';

int passed = 0;
void check(bool ok, String label) {
  if (!ok) throw StateError(label);
  stdout.writeln('PASS $label');
  passed++;
}

void main() {
  AuthMeResponse me(String role, bool full) => AuthMeResponse.fromJson({
    'user': {'role': role},
    'full_access': full,
  });
  check(acceptsMobileProfile('admin', me('admin', true)), 'verified owner');
  check(verifiedOwner(me('business_owner', true)), 'owner alias');
  check(!acceptsMobileProfile('admin', null), 'missing profile');
  check(!acceptsMobileProfile('admin', me('admin', false)), 'restricted admin');
  check(!acceptsMobileProfile('sales', me('admin', true)), 'role mismatch');
  check(
    !acceptsMobileProfile('super_admin', me('super_admin', true)),
    'platform admin blocked',
  );
  for (final r in ['sales_officer', 'delivery_partner', 'accountant']) {
    check(
      acceptsMobileProfile(r, me(r, false)) &&
          !verifiedOwner(me(r, false)) &&
          AppRole.fromRaw(r) != AppRole.unknown,
      '$r mapping',
    );
  }
  final rows = [
    {'name': 'A', 'email': 'private', 'token': 'private', 'status': 'open'},
  ];
  check(
    AdminRows.parse(rows, '/invoices', 1).items.length == 1,
    'unpaged records',
  );
  check(
    AdminRows.parse(
          {
            'data': {'items': rows},
            'pagination': {'total': 51, 'page_size': 25},
          },
          '/deliveries',
          1,
        ).pages ==
        3,
    'server paging',
  );
  check(
    AdminRows.parse(
          {
            'dashboard': {'recent_activity': rows},
          },
          '/dashboard/admin',
          1,
        ).items.length ==
        1,
    'recent activity',
  );
  check(
    AdminRows.parse(
          {
            'summary': {'amount': 23},
          },
          '/reports/sales',
          1,
        ).items.single['amount'] ==
        23,
    'summary response',
  );
  check(
    !visibleFields(rows.first).containsValue('private'),
    'display allowlist',
  );
  check(
    visibleFields({
          'permissions': {
            'orders': {'read': true, 'delete': false},
          },
        })['orders access'] ==
        'read',
    'permission summary',
  );
  check(
    attendanceCsv([
      {'name': '  =1+1', 'token': 'secret'},
    ]).contains("'  =1+1"),
    'spreadsheet formula escaped',
  );
  check(!attendanceCsv(rows).contains('private'), 'attendance minimisation');
  for (final bad in [
    {
      'items': [42],
    },
    {'unexpected': 0},
    {'items': rows, 'page': 2, 'total_pages': 3},
  ]) {
    bool rejected = false;
    try {
      AdminRows.parse(bad, '/attendance', 1);
    } on FormatException {
      rejected = true;
    }
    check(rejected, 'invalid response or mismatched page');
  }
  final source = {
    'workspace': 'sales',
    'permissions': {
      'orders': {'view': true, 'edit': false},
    },
  };
  final matrix = roleTemplate(source);
  matrix['orders']!['edit'] = true;
  check(
    roleTemplate(source)['orders']!['edit'] == false,
    'template mutation isolation',
  );
  bool blocked = false;
  try {
    roleTemplate({
      'workspace': 'sales',
      'permissions': {
        'orders': {'view': 'yes'},
      },
    });
  } on FormatException {
    blocked = true;
  }
  check(blocked, 'invalid permission matrix rejected');
  stdout.writeln('$passed checks passed');
}
