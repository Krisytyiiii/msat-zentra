// Zentra mobile — landing-read warmup.
//
// After sign-in (and after a term switch) the first tap should already have
// data. This asks the same Dio client for the handful of reads the landing
// screens use, so the cache is populated before the user navigates. It is
// best-effort: offline, signed-out and failed requests are all ignored.

import 'dart:async';

import 'package:connectivity_plus/connectivity_plus.dart';
import 'package:dio/dio.dart';

import '../api_client.dart';
import 'cache_policy.dart';
import 'query_cache.dart';

class CacheWarmup {
  static bool _running = false;
  static String? _doneFor;

  /// Warms the reads for [role]/[portal] once per account + term. The landing
  /// screen's own request usually lands first; each path is skipped when its
  /// cache entry is already fresh, so warmup never duplicates that work.
  static Future<void> run({
    required ApiClient api,
    required String? userId,
    required String? role,
    required String? portal,
    required String? termId,
    required String? childId,
  }) async {
    if (userId == null || userId.isEmpty) return;
    final scope = '$userId|$role|$portal|$termId|$childId';
    if (_running || _doneFor == scope) return;
    _running = true;
    try {
      final connectivity = await Connectivity().checkConnectivity();
      if (connectivity.contains(ConnectivityResult.none)) return;

      final reads = <({String path, Map<String, dynamic>? query})>[];
      if (portal == 'student') {
        final term = _termQuery(termId);
        reads.addAll([
          (path: '/api/student/me', query: term),
          (path: '/api/student/terms', query: null),
          (path: '/api/student/home', query: term),
          (path: '/api/student/grades', query: term),
          (path: '/api/student/attendance', query: term),
          (path: '/api/student/schedule', query: term),
          (
            path: '/api/student/modules',
            query: {...?term, 'page': 1, 'pageSize': 15},
          ),
          (path: '/api/student/sessions', query: null),
          (path: '/api/notifications/', query: null),
        ]);
      } else if (portal == 'parent') {
        final term = _termQuery(termId);
        reads.addAll([
          (path: '/api/parent/me', query: null),
          (path: '/api/parent/children', query: null),
          (path: '/api/notifications/', query: null),
        ]);
        if (childId != null && childId.isNotEmpty) {
          final base = '/api/parent/children/$childId';
          reads.addAll([
            (path: '$base/home', query: term),
            (path: '$base/grades', query: term),
            (path: '$base/attendance', query: term),
            (path: '$base/schedule', query: term),
            (
              path: '$base/modules',
              query: {...?term, 'page': 1, 'pageSize': 15},
            ),
            (path: '$base/sessions', query: null),
          ]);
        }
      } else if (role == 'adm_coordinator') {
        reads.addAll([
          (path: '/api/adm/dashboard', query: null),
          (path: '/api/adm/devices', query: null),
          (path: '/api/notifications/', query: null),
        ]);
      } else if (role == 'adviser' || role == 'subject_teacher') {
        reads.addAll([
          (path: '/api/teacher/overview', query: const {'scope': 'critical'}),
          (path: '/api/teacher/my-load', query: null),
          (path: '/api/notifications/', query: null),
        ]);
        if (role == 'adviser') {
          reads.add((path: '/api/teacher/advisory/students', query: null));
        }
      }

      _doneFor = scope;
      for (var i = 0; i < reads.length; i += 3) {
        final batch = reads.skip(i).take(3).toList();
        await Future.wait([
          for (final read in batch) _fetch(api, read.path, read.query),
        ]);
      }
    } catch (_) {
      // Warmup is an optimization; a failure must never block the app.
    } finally {
      _running = false;
    }
  }

  /// Allows a new account/term to warm even when the previous warmup used the
  /// same role (sign-out then sign-in as another teacher, for example).
  static void reset() => _doneFor = null;

  static Map<String, dynamic>? _termQuery(String? termId) =>
      termId == null || termId.isEmpty ? null : {'termId': termId};

  static Future<void> _fetch(
    ApiClient api,
    String path,
    Map<String, dynamic>? query,
  ) async {
    final cache = QueryCache.active;
    if (cache != null) {
      final policy = cachePolicyForGet(path);
      final key = cache.keyFor(
        RequestOptions(path: path, method: 'GET', queryParameters: query),
      );
      if (policy != null && key != null) {
        final entry = cache.read(key, policy);
        if (entry != null && cache.isFresh(entry, policy)) return;
      }
    }
    try {
      await api.dio.get<dynamic>(path, queryParameters: query);
    } on DioException {
      // Missing data / not placed yet: the screen owns that message.
    }
  }
}
