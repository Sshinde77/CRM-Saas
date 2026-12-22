import 'dart:io';

import '../lib/models/field_work.dart';

int n = 0;
void check(bool ok, String what) {
  if (!ok) throw StateError(what);
  stdout.writeln('PASS $what');
  n++;
}

Future<void> rejects(Future<dynamic> Function() action, String name) async {
  try {
    await action();
  } on FormatException {
    check(true, name);
    return;
  }
  throw StateError(name);
}

Future<void> main() async {
  for (final kind in ['lead', 'customer']) {
    final v = visitRequest(kind, 'abc-01', ' Demo ', 'memo', '');
    check(
      v['${kind}_id'] == 'abc-01' &&
          v.keys.where((key) => key.endsWith('_id')).length == 1,
      '$kind visit linked once',
    );
    check(
      v['purpose'] == 'Demo' && v['status'] == 'in_progress',
      '$kind visit state',
    );
  }
  await rejects(
    () async => visitRequest('lead', '', 'x', '', ''),
    'empty ID rejected',
  );
  await rejects(
    () async => visitRequest('customer', 'id', '  ', '', ''),
    'missing purpose rejected',
  );
  final task = taskRequest(
    'abc',
    ' Call ',
    ' Test ',
    DateTime(2026, 12, 22),
    9,
    5,
    'high',
  );
  check(
    task['due_time'] == '09:05' && task['due_date'] == '2026-12-22',
    'local scheduled date and time',
  );
  check(
    task['lead_id'] == 'abc' &&
        task['priority'] == 'high' &&
        task['title'] == 'Call',
    'lead relation and priority',
  );
  check(
    fieldName({
          'customer': {'name': 'Demo'},
        }) ==
        'Demo',
    'nested name',
  );
  check(
    fieldDone({'status': 'completed'}) && !fieldDone({'status': 'pending'}),
    'completion state',
  );
  final q = <String>[];
  final list = await readActivity(false, (query) async {
    q.add(query['offset']!);
    return {
      'items': [
        {'id': 'f${q.length}'},
      ],
      'total': 2,
    };
  });
  check(list.length == 2 && q.join(',') == '0,1', 'offset pagination');
  final visits = await readActivity(
    true,
    (query) async => {
      'data': {
        'visits': [
          {'id': 'v${query['page']}'},
        ],
      },
      'pagination': {'total_pages': 3},
    },
  );
  check(visits.length == 3 && visits.last['id'] == 'v3', 'visit pagination');
  check((await readActivity(true, (_) async => [])).isEmpty, 'empty activity');
  await rejects(
    () => readActivity(
      false,
      (_) async => {
        'items': [
          {'id': 'duplicate'},
        ],
        'total': 2,
      },
    ),
    'duplicate page detected',
  );
  await rejects(
    () => readActivity(true, (_) async => {'items': [], 'total': 2}),
    'truncated result detected',
  );
  await rejects(
    () => readActivity(true, (_) async => {'unknown': 2}),
    'malformed response detected',
  );
  check(
    metricValue({'sales_amount': 20}, 'sales_amount') == '₹20.00',
    'sales from supplied metric',
  );
  check(metricValue({}, 'orders') == 'Unavailable', 'missing KPI is not zero');
  check(!stockBlocksCheckout(null), 'no vehicle session');
  check(
    stockBlocksCheckout({
      'session': {'status': 'OPEN'},
    }),
    'open session blocks checkout',
  );
  check(
    stockBlocksCheckout({'status': 'loaded'}),
    'loaded session blocks checkout',
  );
  check(
    !stockBlocksCheckout({'status': 'closed'}),
    'closed session allows checkout',
  );
  await rejects(
    () async => stockBlocksCheckout({'status': 'unknown'}),
    'unknown session fails closed',
  );
  check(
    collectionFeedback({'status': 'recorded'}).startsWith('Payment collected.'),
    'collection pending',
  );
  check(
    collectionFeedback({'collection_status': 'completed'})
        .contains('completed.'),
    'collection completed',
  );
  check(
    collectionFeedback({}).startsWith('Check'),
    'unrecognised payment result',
  );
  final attempt = ClosingAttempt(), counts = {'i': 2.0};
  attempt.remember('s', counts, 'Notes');
  check(attempt.canRetry('s', counts, 'Notes'), 'unchanged closing retry');
  counts['i'] = 1;
  check(
    !attempt.canRetry('s', counts, 'Notes'),
    'immutable verified stock snapshot',
  );
  check(
    !attempt.canRetry('s2', {'i': 2}, 'Notes'),
    'different session not retried',
  );
  attempt.reset();
  check(!attempt.reconciled, 'new attempt resets state');
  final order = {
    'data': {
      'order': {
        'assigned_delivery_partner_id': 'p',
        'fulfilment_status': 'assigned',
      },
    },
  };
  check(alreadyAssigned(order, 'p'), 'avoid duplicate assignment');
  check(
    !alreadyAssigned(order, 'other'),
    'different partner not silently accepted',
  );
  check(
    !alreadyAssigned({'delivery_partner_id': 'p'}, 'p'),
    'unconfirmed assignment',
  );
  stdout.writeln('$n standalone staff checks passed');
}
