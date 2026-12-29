import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:crm_saas/services/api_service.dart';
import 'package:crm_saas/services/offline_cache.dart';
import 'package:crm_saas/widgets/saved_first.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_secure_storage/flutter_secure_storage.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:shared_preferences/shared_preferences.dart';

http.Response json(Object body, [int status = 200]) =>
    http.Response(jsonEncode(body), status);

class _List extends StatefulWidget {
  const _List(this.fetch);
  final Future<String> Function() fetch;
  @override
  State<_List> createState() => _ListState();
}

class _ListState extends State<_List> with SavedFirst {
  String? data;
  bool loading = true;
  Object? error;

  Future<void> load([String view = 'a']) => loadSavedFirst(
    view: view,
    fetch: widget.fetch,
    show: (value) => data = value,
    loading: (value) => loading = value,
    failed: (value) => error = value,
  );

  @override
  void initState() {
    super.initState();
    load();
  }

  @override
  Widget build(BuildContext context) => Scaffold(
    body: Text(
      loading
          ? 'spinner'
          : error != null
          ? 'error'
          : data!,
    ),
  );
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  setUp(() {
    SharedPreferences.setMockInitialValues({});
    FlutterSecureStorage.setMockInitialValues({});
    ApiService.setAccessToken('old-token');
    ApiService.setRefreshToken('refresh');
    ApiService.onSessionExpired = null;
  });

  group('saved data', () {
    test('peek returns the last response without using the network', () async {
      var calls = 0;
      final api = ApiService(
        client: MockClient((_) async => json({'name': 'v${++calls}'})),
      );
      expect(await ApiService.peek(api.fetchOrganizationMe), isNull);
      await api.fetchOrganizationMe();
      ApiService.markCacheStale();

      final saved = await ApiService.peek(api.fetchOrganizationMe);
      expect(saved, {'name': 'v1'});
      expect(calls, 1);
      expect(await api.fetchOrganizationMe(), {'name': 'v2'});
    });

    test('a different user never sees the previous saved data', () async {
      final api = ApiService(client: MockClient((_) async => json({'a': 1})));
      await api.fetchOrganizationMe();
      ApiService.setAccessToken('someone-else');
      expect(await ApiService.peek(api.fetchOrganizationMe), isNull);
    });

    testWidgets('a failed reload keeps what is on screen', (tester) async {
      var fail = false;
      await tester.pumpWidget(
        MaterialApp(
          home: _List(() async => fail ? throw Exception() : 'rows'),
        ),
      );
      await tester.pumpAndSettle();
      expect(find.text('rows'), findsOneWidget);

      fail = true;
      final state = tester.state<_ListState>(find.byType(_List));
      unawaited(state.load());
      await tester.pump();
      expect(find.text('spinner'), findsNothing);
      await tester.pump();
      expect(find.text('rows'), findsOneWidget);
      expect(find.textContaining('Could not refresh'), findsOneWidget);

      // A view that was never loaded still reports the error.
      await state.load('other');
      await tester.pump();
      expect(find.text('error'), findsOneWidget);
    });
  });

  group('session', () {
    ApiService server({required int refreshStatus, List<String>? log}) =>
        ApiService(
          client: MockClient((request) async {
            if (request.url.path.endsWith('/refresh')) {
              log?.add('refresh');
              await Future<void>.delayed(const Duration(milliseconds: 10));
              return json({
                'access_token': 'new-token',
                'refresh_token': 'next',
              }, refreshStatus);
            }
            final fresh = request.headers.values.any(
              (value) => value.endsWith('new-token'),
            );
            return fresh ? json({'ok': true}) : json({}, 401);
          }),
        );

    test('requests expiring together refresh the token once', () async {
      final log = <String>[];
      final api = server(refreshStatus: 200, log: log);
      await Future.wait([
        api.fetchOrganizationMe(),
        api.fetchOrganizationSettings(),
      ]);
      expect(log, ['refresh']);
      expect(ApiService.accessToken, 'new-token');
    });

    test('a server error while refreshing keeps the user signed in', () async {
      var expired = false;
      ApiService.onSessionExpired = () => expired = true;
      final api = server(refreshStatus: 503);
      await expectLater(api.fetchOrganizationMe(), throwsA(isA<ApiException>()));
      expect(ApiService.accessToken, 'old-token');
      expect(expired, isFalse);
    });

    test('a rejected refresh token signs the user out', () async {
      var expired = false;
      ApiService.onSessionExpired = () => expired = true;
      final api = server(refreshStatus: 401);
      await expectLater(api.fetchOrganizationMe(), throwsA(isA<ApiException>()));
      expect(ApiService.accessToken, isNull);
      expect(expired, isTrue);
    });
  });

  test('the on-device cache is encrypted and removed on clear', () async {
    final dir = await Directory.systemTemp.createTemp('cache');
    addTearDown(() => dir.delete(recursive: true));
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(
          const MethodChannel('plugins.flutter.io/path_provider'),
          (_) async => dir.path,
        );
    final cache = OfflineCache.instance;
    await cache.open();
    cache.scheduleSave(
      () => [
        {'k': 'customer-name'},
      ],
    );
    await Future<void>.delayed(const Duration(milliseconds: 2500));
    final file = File('${dir.path}/offline_cache.bin');
    expect(await file.exists(), isTrue);
    expect(
      String.fromCharCodes(await file.readAsBytes()),
      isNot(contains('customer-name')),
    );
    expect(await cache.open(), [
      {'k': 'customer-name'},
    ]);
    await cache.clear();
    expect(await file.exists(), isFalse);
  });
}
