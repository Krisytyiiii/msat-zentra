import 'dart:convert';

import 'package:dio/dio.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:hive_flutter/hive_flutter.dart';
import 'package:zentra_mobile/core/api_client.dart';
import 'package:zentra_mobile/core/config.dart';
import 'package:zentra_mobile/core/sync_outbox.dart';
import 'package:zentra_mobile/features/teacher/gradebook_data.dart';
import 'package:zentra_mobile/features/teacher/score_saves.dart';
import 'package:zentra_mobile/features/workspace/attendance_data.dart';
import 'package:zentra_mobile/features/workspace/attendance_saves.dart';

const _connectivity = MethodChannel('dev.fluttercommunity.plus/connectivity');

String _jwt({String sub = 'user-1'}) {
  String enc(Map<String, dynamic> value) =>
      base64Url.encode(utf8.encode(jsonEncode(value))).replaceAll('=', '');
  return '${enc({'alg': 'none'})}.${enc({'sub': sub})}.signature';
}

class _TokenApi extends ApiClient {
  _TokenApi({String sub = 'user-1'}) : _token = _jwt(sub: sub) {
    dio.interceptors.clear();
  }
  final String _token;
  @override
  Future<String?> accessToken() async => _token;
}

class _Adapter implements HttpClientAdapter {
  _Adapter(this.responder);

  /// Returns the body for a request, or throws a connection error when null.
  final Object? Function(RequestOptions options) responder;
  final paths = <String>[];

  @override
  Future<ResponseBody> fetch(
    RequestOptions options,
    Stream<Uint8List>? requestStream,
    Future<void>? cancelFuture,
  ) async {
    paths.add(options.path);
    final body = responder(options);
    if (body == null) {
      throw DioException.connectionError(
        requestOptions: options,
        reason: 'offline',
      );
    }
    return ResponseBody.fromString(
      jsonEncode(body),
      200,
      headers: {
        Headers.contentTypeHeader: ['application/json'],
      },
    );
  }

  @override
  void close({bool force = false}) {}
}

ApiClient _api(Object? Function(RequestOptions) responder) {
  final api = _TokenApi();
  api.dio.httpClientAdapter = _Adapter(responder);
  return api;
}

Map<String, dynamic> _classRecord() => {
  'assignment': <String, dynamic>{},
  'students': <Object>[],
  'components': <Object>[],
};

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  setUpAll(() async {
    await Hive.openBox(AppConfig.portalBox, bytes: Uint8List(0));
    await Hive.openBox(AppConfig.termScopeBox, bytes: Uint8List(0));
    await Hive.openBox(AppConfig.outboxBox, bytes: Uint8List(0));
    await Hive.openBox(AppConfig.cacheBox, bytes: Uint8List(0));
  });

  setUp(() async {
    await Hive.box(AppConfig.portalBox).clear();
    await Hive.box(AppConfig.termScopeBox).clear();
    await Hive.box(AppConfig.outboxBox).clear();
    await Hive.box(AppConfig.cacheBox).clear();
    Hive.box(AppConfig.portalBox)
      ..put('userId', 'user-1')
      ..put('role', 'adviser');
    Hive.box(AppConfig.termScopeBox)
      ..put('schoolYearId', 'year-1')
      ..put('termId', 'term-1');
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(_connectivity, (_) async => ['wifi']);
  });

  tearDownAll(() async {
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(_connectivity, null);
    await Hive.close();
  });

  test(
    'discarding a queued assessment removes it and its scores only',
    () async {
      final box = Hive.box(AppConfig.outboxBox);
      final create = Outbox.assessmentCreatePath('c1');
      await box.add({
        'opId': 'create',
        'owner': 'user-1',
        'method': 'POST',
        'path': create,
        'body': {'id': 'a1'},
        'termId': 'term-1',
        'schoolYearId': 'year-1',
      });
      await box.add({
        'opId': 'score',
        'owner': 'user-1',
        'method': 'POST',
        'path': Outbox.assessmentScorePath('a1'),
        'body': {'studentId': 's1', 'rawScore': 90},
        'termId': 'term-1',
        'schoolYearId': 'year-1',
      });
      await box.add({
        'opId': 'attendance',
        'owner': 'user-1',
        'method': 'POST',
        'path': '/api/attendance/bulk',
        'body': {'records': []},
        'termId': 'term-1',
        'schoolYearId': 'year-1',
      });

      final outbox = Outbox(_TokenApi());
      expect(outbox.hasPendingAssessmentCreate('a1'), isTrue);
      expect(outbox.pendingAssessmentCreates('c1'), hasLength(1));

      await outbox.discardAssessmentCreate('a1');

      expect(outbox.hasPendingAssessmentCreate('a1'), isFalse);
      expect(outbox.pendingCount, 1);
      expect(outbox.pending.single['path'], '/api/attendance/bulk');
    },
  );

  test('discarding one queued save removes only its operations', () async {
    final box = Hive.box(AppConfig.outboxBox);
    await box.add({
      'opId': 'op1',
      'owner': 'user-1',
      'method': 'POST',
      'path': '/api/attendance/bulk',
      'body': <String, dynamic>{},
    });
    await box.add({
      'opId': 'op2',
      'owner': 'user-1',
      'method': 'POST',
      'path': '/api/grades/assessments/a/score',
      'body': <String, dynamic>{},
    });

    final outbox = Outbox(_TokenApi());
    await outbox.discardOperations({'op1'});

    expect(outbox.pendingCount, 1);
    expect(outbox.pending.single['opId'], 'op2');
  });

  test('the class record shows an assessment created offline', () async {
    await Hive.box(AppConfig.outboxBox).add({
      'opId': 'create',
      'owner': 'user-1',
      'method': 'POST',
      'path': Outbox.assessmentCreatePath('c1'),
      'body': {
        'id': 'a1',
        'componentType': 'WRITTEN_WORK',
        'title': 'Offline quiz',
        'maxScore': 20,
        'audience': 'regular',
        'dateGiven': '2026-11-10T00:00:00.000Z',
      },
      'termId': 'term-1',
      'schoolYearId': 'year-1',
    });
    // Another term's queued assessment must not leak into this record.
    await Hive.box(AppConfig.outboxBox).add({
      'opId': 'other',
      'owner': 'user-1',
      'method': 'POST',
      'path': Outbox.assessmentCreatePath('c1'),
      'body': {
        'id': 'a2',
        'componentType': 'EXAM',
        'title': 'Other term exam',
        'maxScore': 50,
        'audience': 'regular',
        'dateGiven': '2026-11-11T00:00:00.000Z',
      },
      'termId': 'term-2',
      'schoolYearId': 'year-1',
    });

    final service = GradebookService(_api((options) => _classRecord()));
    final record = await service.load('c1');

    expect(record.assessments.map((a) => a.id), ['a1']);
    expect(record.assessments.single.title, 'Offline quiz');
    expect(record.assessments.single.type, 'WRITTEN_WORK');
    expect(record.assessments.single.maxScore, 20);
  });

  test('a dropped score save is queued instead of failing', () async {
    final api = _api(
      (options) => options.path.endsWith('/scores') ? null : {'results': []},
    );
    final outbox = Outbox(api);
    final outcome = await runScoreSave(
      api: api,
      outbox: outbox,
      service: GradebookService(api),
      request: ScoreSaveRequest(
        assessmentId: 'a1',
        jobs: [
          {'studentId': 's1', 'rawScore': 90},
          {'studentId': 's2', 'rawScore': 80},
        ],
        queuedIds: const {},
      ),
      termIsCurrent: () => true,
    );

    expect(outcome.queued, 2);
    expect(outcome.saved, 0);
    expect(outbox.pendingCount, 2);
    expect(outbox.pending.map((op) => op['path']).toSet(), {
      '/api/grades/assessments/a1/score',
    });
  });

  test('a dropped attendance save is queued instead of failing', () async {
    final api = _api(
      (options) => options.path.endsWith('/bulk') ? null : <String, dynamic>{},
    );
    final outbox = Outbox(api);
    final pair = AttendancePair('section', 'Arts', 'subject', 'Math');
    final sheet = AttendanceSheet(
      learners: [
        AttendanceLearner({'studentId': 'roster:r1', 'name': 'Juan Dela Cruz'}),
      ],
      marks: const {},
      gate: const AttendanceGate(1, 'Open', locked: false),
      termId: 'term-1',
      start: '2026-11-01',
      end: '2026-12-31',
      mine: true,
      canMark: true,
    );
    final request = AttendanceSaveRequest(
      pair: pair,
      sheet: sheet,
      date: '2026-11-10',
      draftKey: 'draft',
      records: {'roster:r1': 'present'},
      queueBehindExisting: false,
    );

    final result = await runAttendanceSave(
      api: api,
      outbox: outbox,
      request: request,
      termIsCurrent: () => true,
    );

    expect(result.queued, 1);
    expect(result.saved, 0);
    expect(outbox.pendingCount, 1);
    expect(outbox.pending.single['path'], '/api/attendance/bulk');
  });
}
