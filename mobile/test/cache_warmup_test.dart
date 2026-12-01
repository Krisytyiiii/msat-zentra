import 'dart:convert';

import 'package:dio/dio.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:hive_flutter/hive_flutter.dart';
import 'package:zentra_mobile/core/api_client.dart';
import 'package:zentra_mobile/core/cache/cache_interceptor.dart';
import 'package:zentra_mobile/core/cache/cache_warmup.dart';
import 'package:zentra_mobile/core/cache/query_cache.dart';
import 'package:zentra_mobile/core/config.dart';

const _storeBox = 'zentra.test.warmup.query';

class WarmupAdapter implements HttpClientAdapter {
  final paths = <String, int>{};
  final queries = <String>[];

  @override
  Future<ResponseBody> fetch(
    RequestOptions options,
    Stream<Uint8List>? requestStream,
    Future<void>? cancelFuture,
  ) async {
    paths.update(options.path, (n) => n + 1, ifAbsent: () => 1);
    queries.add(options.path);
    Object? data;
    if (options.path == '/api/adm/referrals/all') {
      data = {
        'rows': [
          for (var i = 1; i <= 12; i++) {'id': 'profile-$i'},
        ],
        'total': 12,
        'page': 1,
        'totalPages': 1,
      };
    } else {
      data = {'ok': true};
    }
    return ResponseBody.fromString(
      jsonEncode(data),
      200,
      headers: {
        Headers.contentTypeHeader: ['application/json'],
      },
    );
  }

  @override
  void close({bool force = false}) {}
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  late QueryCache cache;
  late ApiClient api;
  late WarmupAdapter adapter;

  setUpAll(() async {
    await Hive.openBox(_storeBox, bytes: Uint8List(0));
    await Hive.openBox(AppConfig.portalBox, bytes: Uint8List(0));
    await Hive.openBox(AppConfig.termScopeBox, bytes: Uint8List(0));
    // The warmup asks the platform before touching the network.
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(
          const MethodChannel('dev.fluttercommunity.plus/connectivity'),
          (call) async => <String>['wifi'],
        );
  });

  setUp(() async {
    await Hive.box(_storeBox).clear();
    Hive.box(AppConfig.portalBox).put('userId', 'coordinator-1');
    Hive.box(AppConfig.portalBox).put('role', 'adm_coordinator');
    cache = QueryCache(
      box: Hive.box(_storeBox),
      portalBox: Hive.box(AppConfig.portalBox),
      termBox: Hive.box(AppConfig.termScopeBox),
      schema: 1,
    );
    QueryCache.install(cache);
    CacheWarmup.reset();
    api = ApiClient();
    api.dio.interceptors.clear();
    api.dio.interceptors.add(CacheInterceptor(cache, api.dio));
    adapter = WarmupAdapter();
    api.dio.httpClientAdapter = adapter;
  });

  tearDown(() {
    QueryCache.install(null);
    api.dio.close();
  });

  tearDownAll(() async {
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(
          const MethodChannel('dev.fluttercommunity.plus/connectivity'),
          null,
        );
    await Hive.close();
  });

  test('the coordinator warms every desk cohort before the first tap', () async {
    await CacheWarmup.run(
      api: api,
      userId: 'coordinator-1',
      role: 'adm_coordinator',
      portal: 'staff',
      termId: null,
      childId: null,
    );

    expect(adapter.paths['/api/adm/dashboard'], 1);
    expect(adapter.paths['/api/adm/devices'], 1);
    expect(adapter.paths['/api/adm/settings/profile'], 1);
    expect(adapter.paths['/api/notifications/'], 1);

    // Every desk cohort is saved, not just the default referrals view. The
    // case warmup re-reads the `all` cohort from the cache written just above,
    // so only the five variants reach the adapter again.
    final cohortReads = adapter.queries
        .where((path) => path == '/api/adm/referrals/all')
        .length;
    expect(cohortReads, 5); // all + four stages
    expect(adapter.paths['/api/adm/approvals'], 1);
  });

  test('the newest case files are saved once and never re-fetched', () async {
    await CacheWarmup.run(
      api: api,
      userId: 'coordinator-1',
      role: 'adm_coordinator',
      portal: 'staff',
      termId: null,
      childId: null,
    );

    // Ten cases are capped out of the twelve on the board, each with the
    // referral view and the enrolled/student-file view.
    const cases = 10;
    for (var i = 1; i <= cases; i++) {
      expect(adapter.paths['/api/adm/case/profile-$i'], 1, reason: 'case $i');
      expect(adapter.paths['/api/adm/cases/profile-$i'], 1, reason: 'file $i');
    }
    expect(adapter.paths['/api/adm/case/profile-11'], isNull);
    expect(adapter.paths['/api/adm/cases/profile-12'], isNull);

    // They are on the disk tier: a cold offline launch can open them.
    final keys = Hive.box(_storeBox).keys.whereType<String>().toList();
    expect(keys.any((k) => k.contains('|GET|/api/adm/case/profile-1')), isTrue);
    expect(
      keys.any((k) => k.contains('|GET|/api/adm/cases/profile-1')),
      isTrue,
    );

    // A second warmup for the same account is a no-op (case already saved).
    CacheWarmup.reset();
    await CacheWarmup.run(
      api: api,
      userId: 'coordinator-1',
      role: 'adm_coordinator',
      portal: 'staff',
      termId: null,
      childId: null,
    );
    expect(adapter.paths['/api/adm/case/profile-1'], 1);
  });
}
