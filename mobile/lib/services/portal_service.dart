// Student/parent portal queries (backend/src/modules/{student,parent}/portal.routes.ts).
// Non-staff roles may browse historical terms, so every term-scoped call sends
// an explicit `?termId=`; null means "whatever the server considers active".

import 'package:dio/dio.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:hive_flutter/hive_flutter.dart';

import '../core/api_client.dart';
import '../core/config.dart';
import '../core/session.dart';
import '../shared/attendance_meetups.dart';
import '../shared/models.dart';
import '../shared/user_messages.dart';

final portalTermIdProvider = StateProvider.autoDispose<String?>((ref) {
  final box = Hive.box(AppConfig.portalBox);
  final id = box.get('termId');
  return id is String && id.isNotEmpty ? id : null;
});

/// Remembers the browsed term for this device (cleared on logout with the rest
/// of `zentra.portal`) so opening a full-screen detail and coming back keeps
/// the historical scope instead of snapping to the current term.
void selectPortalTerm(WidgetRef ref, String? termId) {
  final box = Hive.box(AppConfig.portalBox);
  if (termId == null) {
    box.delete('termId');
  } else {
    box.put('termId', termId);
  }
  ref.read(portalTermIdProvider.notifier).state = termId;
}

final portalModulePageProvider = StateProvider.autoDispose<int>((ref) => 1);

Map<String, dynamic> _termQuery(Ref ref) {
  final id = ref.watch(portalTermIdProvider);
  return id == null ? const {} : {'termId': id};
}

/// Pull-to-refresh and a live-desk poll ask for the server's answer, not the
/// saved copy the cache interceptor would otherwise replay. The window is
/// short so a multi-read desk refetch (the attendance fan-out) rides the same
/// bypass; the fresh bodies still overwrite the store (the interceptor only
/// skips the *read*).
///
/// Reads opt in with `fresh: true`; a secondary read in the same fan-out stays
/// off the burst so a poll does not re-download every subject record.
DateTime? _freshUntil;

void markPortalFresh() {
  _freshUntil = DateTime.now().add(const Duration(seconds: 2));
}

/// Ends the bypass window early: a desk opened after a refresh gets the saved
/// copy instantly instead of inheriting the previous screen's fresh burst
/// (which made every navigation wait on the network).
void clearPortalFresh() {
  _freshUntil = null;
}

bool get _freshBurst => _freshUntil?.isAfter(DateTime.now()) ?? false;

Future<Map<String, dynamic>> _get(
  Ref ref,
  String path, {
  Map<String, dynamic>? query,
  bool fresh = false,
}) async {
  final api = ref.watch(apiClientProvider);
  try {
    final res = await api.dio.get(
      path,
      queryParameters: query,
      options: fresh && _freshBurst
          ? Options(headers: const {'x-zentra-fresh': '1'})
          : null,
    );
    return Map<String, dynamic>.from(res.data as Map);
  } on DioException catch (e) {
    throw api.toApiException(e);
  }
}

/// Copy for a portal read that failed while the device is offline. Screens use
/// it so a desk that was never opened online says "connect once" instead of a
/// generic network error (the detail screens already do this).
Object portalReadError(Object? error) {
  if (isOfflineError(error)) return offlineUnsavedMessage;
  return error ?? defaultUserError;
}

// ---- Student -------------------------------------------------------------

final studentMeProvider = FutureProvider.autoDispose<PortalLearner>((
  ref,
) async {
  final data = await _get(
    ref,
    '/api/student/me',
    query: _termQuery(ref),
    fresh: true,
  );
  final learner = data['learner'];
  if (learner is! Map) {
    // Active account with no class yet (or no learner profile at all). The
    // backend reports this as a placement state instead of a 404.
    throw ApiException(
      'NOT_PLACED',
      'Your account is not linked to a class yet. Ask your adviser for your class code.',
      statusCode: 409,
    );
  }
  return PortalLearner.fromJson(Map<String, dynamic>.from(learner));
});

final studentTermsProvider = FutureProvider.autoDispose<List<PortalTerm>>((
  ref,
) async {
  final data = await _get(ref, '/api/student/terms', fresh: true);
  return [
    for (final t in (data['terms'] as List? ?? []))
      PortalTerm.fromJson(Map<String, dynamic>.from(t as Map)),
  ];
});

final studentHomeProvider = FutureProvider.autoDispose<PortalHome>((ref) async {
  return PortalHome.fromJson(
    await _get(ref, '/api/student/home', query: _termQuery(ref), fresh: true),
  );
});

/// The learner's live risk level — the same engine value the intervention
/// desks show. `/api/risk/students/:id` lets a student read their own row
/// (`isSelf` in riskLookups.service) and a guardian read an approved linked
/// child, so both Overview desks share this provider.
/// It is always computed for the server's active term; the pages hide it while
/// an older term is being browsed.
final learnerRiskLevelProvider = FutureProvider.autoDispose
    .family<String?, String>((ref, studentId) async {
      if (studentId.isEmpty) return null;
      final data = await _get(
        ref,
        '/api/risk/students/${Uri.encodeComponent(studentId)}',
        fresh: true,
      );
      final level = (data['riskLevel'] ?? '').toString().trim();
      return level.isEmpty ? null : level;
    });

final studentGradesProvider = FutureProvider.autoDispose<PortalGrades>((
  ref,
) async {
  return PortalGrades.fromJson(
    await _get(ref, '/api/student/grades', query: _termQuery(ref), fresh: true),
  );
});

/// One subject's assessment record (read-only Grade Record).
final studentSubjectRecordProvider = FutureProvider.autoDispose
    .family<PortalSubjectRecord, String>((ref, subjectId) async {
      return PortalSubjectRecord.fromJson(
        await _get(
          ref,
          '/api/student/subjects/${Uri.encodeComponent(subjectId)}/record',
          query: _termQuery(ref),
          fresh: true,
        ),
      );
    });

final studentAttendanceProvider = FutureProvider.autoDispose<PortalAttendance>((
  ref,
) async {
  final base = PortalAttendance.fromJson(
    await _get(
      ref,
      '/api/student/attendance',
      query: _termQuery(ref),
      fresh: true,
    ),
  );
  // Rebuild each class on its elapsed meetups instead of only recorded rows.
  // The subject records and schedule are the same reads the detail desk uses,
  // so the mobile read cache serves them here as well.
  List<PortalScheduleSlot> slots = const [];
  try {
    slots = PortalSchedule.fromJson(
      await _get(ref, '/api/student/schedule', query: _termQuery(ref)),
    ).slots;
  } catch (_) {
    // Offline without a saved schedule: the heatmap fallback still counts one
    // meetup per scheduled day.
  }
  final entries = base.bySubject.map((subject) async {
    try {
      final detail = PortalSubjectAttendanceDetail.fromJson(
        await _get(
          ref,
          '/api/student/subjects/${Uri.encodeComponent(subject.subjectId)}/attendance',
          query: _termQuery(ref),
        ),
      );
      return MapEntry<String, PortalSubjectAttendanceDetail?>(
        subject.subjectId,
        withMeetupAttendance(detail, slots),
      );
    } catch (_) {
      return MapEntry<String, PortalSubjectAttendanceDetail?>(
        subject.subjectId,
        null,
      );
    }
  });
  final results = await Future.wait(entries);
  final details = <String, PortalSubjectAttendanceDetail>{
    for (final entry in results)
      if (entry.value != null) entry.key: entry.value!,
  };
  final subjects = [
    for (final subject in base.bySubject)
      withMeetupSubjectSummary(subject, details[subject.subjectId]),
  ];
  return PortalAttendance(
    term: base.term,
    summary: meetupOverallSummary(subjects),
    bySubject: subjects,
    recent: base.recent,
  );
});

/// One subject's attendance record (summary, log, heatmap).
final studentSubjectAttendanceProvider = FutureProvider.autoDispose
    .family<PortalSubjectAttendanceDetail, String>((ref, subjectId) async {
      return PortalSubjectAttendanceDetail.fromJson(
        await _get(
          ref,
          '/api/student/subjects/${Uri.encodeComponent(subjectId)}/attendance',
          query: _termQuery(ref),
          fresh: true,
        ),
      );
    });

/// One subject's attendance record with elapsed-meetup totals. The teacher
/// Student Profile gets these from its own endpoint; the portal rebuilds them
/// from the published timetable and this subject's heatmap/log.
final studentSubjectAttendanceViewProvider = FutureProvider.autoDispose
    .family<PortalSubjectAttendanceDetail, String>((ref, subjectId) async {
      final detail = await ref.watch(
        studentSubjectAttendanceProvider(subjectId).future,
      );
      List<PortalScheduleSlot> slots = const [];
      try {
        slots = (await ref.watch(studentScheduleProvider.future)).slots;
      } catch (_) {
        // Offline without a saved schedule: the heatmap fallback still counts one
        // meetup per scheduled day.
      }
      return withMeetupAttendance(detail, slots);
    });

final studentScheduleProvider = FutureProvider.autoDispose<PortalSchedule>((
  ref,
) async {
  return PortalSchedule.fromJson(
    await _get(
      ref,
      '/api/student/schedule',
      query: _termQuery(ref),
      fresh: true,
    ),
  );
});

final studentSessionsProvider = FutureProvider.autoDispose<List<PortalSession>>(
  (ref) async {
    final data = await _get(ref, '/api/student/sessions', fresh: true);
    return [
      for (final s in (data['sessions'] as List? ?? []))
        PortalSession.fromJson(Map<String, dynamic>.from(s as Map)),
    ];
  },
);

/// The learner's own self-reflection entries for the selected term.
final studentSelfReflectionsProvider =
    FutureProvider.autoDispose<PortalSelfReflectionFeed>((ref) async {
      return PortalSelfReflectionFeed.fromJson(
        await _get(
          ref,
          '/api/student/self-reflection',
          query: _termQuery(ref),
          fresh: true,
        ),
      );
    });

final studentModulesProvider = FutureProvider.autoDispose
    .family<PortalModules, String?>((ref, kind) async {
      final page = ref.watch(portalModulePageProvider);
      return PortalModules.fromJson(
        await _get(
          ref,
          '/api/student/modules',
          query: {
            ..._termQuery(ref),
            'page': page,
            'pageSize': 15,
            'kind': ?kind,
          },
          fresh: true,
        ),
      );
    });

// ---- Portal scope (term breadcrumbs + parent child picker) ---------------

/// The learner's terms, with the server's active term so the scope pills can
/// show the same term the data call resolved without duplicating date logic.
class PortalTermsResult {
  final List<PortalTerm> terms;
  final String? activeTermId;
  const PortalTermsResult({required this.terms, this.activeTermId});
}

final portalTermsResultProvider = FutureProvider.autoDispose<PortalTermsResult>(
  (ref) async {
    final role = ref.watch(authProvider).role;
    final childId = role == 'parent' ? ref.watch(selectedChildProvider) : null;
    if (role == 'parent' && childId == null) {
      return const PortalTermsResult(terms: []);
    }
    final path = role == 'parent'
        ? '/api/parent/children/$childId/terms'
        : '/api/student/terms';
    final data = await _get(ref, path, fresh: true);
    return PortalTermsResult(
      terms: [
        for (final t in (data['terms'] as List? ?? []))
          PortalTerm.fromJson(Map<String, dynamic>.from(t as Map)),
      ],
      activeTermId: data['activeTermId']?.toString(),
    );
  },
);

/// Term currently shown: the one picked from the drawer, else the server's
/// active term, else the newest term the learner has.
final portalScopeProvider = Provider.autoDispose<AsyncValue<PortalTerm?>>((
  ref,
) {
  final wanted = ref.watch(portalTermIdProvider);
  return ref.watch(portalTermsResultProvider).whenData((result) {
    final target = wanted ?? result.activeTermId;
    for (final term in result.terms) {
      if (term.id == target) return term;
    }
    return result.terms.isEmpty ? null : result.terms.first;
  });
});

/// Convenience for the page headers (`term.schoolYearName`, `term.termNumber`).
PortalTerm? portalScopeTerm(WidgetRef ref) =>
    ref.watch(portalScopeProvider).asData?.value;

// ---- Parent --------------------------------------------------------------

final parentChildrenProvider = FutureProvider.autoDispose<List<PortalChild>>((
  ref,
) async {
  final data = await _get(ref, '/api/parent/children', fresh: true);
  return [
    for (final c in (data['children'] as List? ?? []))
      PortalChild.fromJson(Map<String, dynamic>.from(c as Map)),
  ];
});

/// Pending LRN link requests filed by this guardian (approved links become
/// children). Polled by the parent overview while a request is waiting.
final parentLinkRequestsProvider =
    FutureProvider.autoDispose<List<PortalLinkRequest>>((ref) async {
      final data = await _get(ref, '/api/parent/link-requests', fresh: true);
      return [
        for (final r in (data['requests'] as List? ?? []))
          PortalLinkRequest.fromJson(Map<String, dynamic>.from(r as Map)),
      ];
    });

/// File an LRN link request; the administrator approves it from the school
/// desk, after which [parentChildrenProvider] starts returning the learner.
Future<void> requestParentLink(
  WidgetRef ref, {
  required String lrn,
  required String relationship,
}) async {
  final api = ref.read(apiClientProvider);
  try {
    await api.dio.post(
      '/api/parent/link-requests',
      data: {'lrn': lrn, 'relationship': relationship},
    );
  } on DioException catch (e) {
    throw api.toApiException(e);
  }
  ref.invalidate(parentLinkRequestsProvider);
  ref.invalidate(parentChildrenProvider);
}

/// Withdraw a pending link request.
Future<void> cancelParentLink(WidgetRef ref, String id) async {
  final api = ref.read(apiClientProvider);
  try {
    await api.dio.delete(
      '/api/parent/link-requests/${Uri.encodeComponent(id)}',
    );
  } on DioException catch (e) {
    throw api.toApiException(e);
  }
  ref.invalidate(parentLinkRequestsProvider);
}

/// The guardian's own identity for the account panel (name/email only).
final parentMeProvider = FutureProvider.autoDispose<PortalParent?>((ref) async {
  final data = await _get(ref, '/api/parent/me', fresh: true);
  final parent = data['parent'];
  return parent is Map
      ? PortalParent.fromJson(Map<String, dynamic>.from(parent))
      : null;
});

/// Last child the parent picked, remembered per device. Cleared on logout with
/// the rest of `zentra.portal`.
final _storedChildIdProvider = StateProvider<String?>((ref) {
  final box = Hive.box(AppConfig.portalBox);
  final id = box.get('childId');
  return id is String && id.isNotEmpty ? id : null;
});

/// Effective child: the remembered one when it is still linked, otherwise the
/// first approved child. Never null while the parent has a linked learner, so
/// a first login lands on a dashboard without an extra tap.
final selectedChildProvider = Provider.autoDispose<String?>((ref) {
  final stored = ref.watch(_storedChildIdProvider);
  final childrenAsync = ref.watch(parentChildrenProvider);
  final children = childrenAsync.asData?.value;
  // A loaded empty roster means nothing is linked: never keep pointing at a
  // learner the guardian can no longer read (every desk then shows the link
  // prompt instead of a 403 error). While the list is still loading, the
  // remembered child is restored for a fast first paint.
  if (children != null && children.isEmpty) return null;
  if (children == null || children.isEmpty) return stored;
  if (stored != null && children.any((c) => c.studentId == stored)) {
    return stored;
  }
  return children.first.studentId;
});

void selectPortalChild(WidgetRef ref, String childId) {
  Hive.box(AppConfig.portalBox).put('childId', childId);
  ref.read(_storedChildIdProvider.notifier).state = childId;
}

final parentHomeProvider = FutureProvider.autoDispose
    .family<PortalHome, String>((ref, childId) async {
      return PortalHome.fromJson(
        await _get(
          ref,
          '/api/parent/children/$childId/home',
          query: _termQuery(ref),
          fresh: true,
        ),
      );
    });

final parentGradesProvider = FutureProvider.autoDispose
    .family<PortalGrades, String>((ref, childId) async {
      return PortalGrades.fromJson(
        await _get(
          ref,
          '/api/parent/children/$childId/grades',
          query: _termQuery(ref),
          fresh: true,
        ),
      );
    });

/// Child + subject key for the shared Grade Record / Attendance Record screens.
typedef ParentSubjectKey = ({String childId, String subjectId});

/// One child's assessment record for a subject (read-only Grade Record).
final parentSubjectRecordProvider = FutureProvider.autoDispose
    .family<PortalSubjectRecord, ParentSubjectKey>((ref, key) async {
      return PortalSubjectRecord.fromJson(
        await _get(
          ref,
          '/api/parent/children/${Uri.encodeComponent(key.childId)}/subjects/'
          '${Uri.encodeComponent(key.subjectId)}/record',
          query: _termQuery(ref),
          fresh: true,
        ),
      );
    });

/// One child's attendance record for a subject (summary, log, heatmap).
final parentSubjectAttendanceProvider = FutureProvider.autoDispose
    .family<PortalSubjectAttendanceDetail, ParentSubjectKey>((ref, key) async {
      return PortalSubjectAttendanceDetail.fromJson(
        await _get(
          ref,
          '/api/parent/children/${Uri.encodeComponent(key.childId)}/subjects/'
          '${Uri.encodeComponent(key.subjectId)}/attendance',
          query: _termQuery(ref),
          fresh: true,
        ),
      );
    });

/// One child subject's attendance record with elapsed-meetup totals.
final parentSubjectAttendanceViewProvider = FutureProvider.autoDispose
    .family<PortalSubjectAttendanceDetail, ParentSubjectKey>((ref, key) async {
      final detail = await ref.watch(
        parentSubjectAttendanceProvider(key).future,
      );
      List<PortalScheduleSlot> slots = const [];
      try {
        slots = (await ref.watch(parentScheduleProvider(key.childId).future))
            .slots;
      } catch (_) {
        // Offline without a saved schedule: fall back to one meetup per day.
      }
      return withMeetupAttendance(detail, slots);
    });

final parentAttendanceProvider = FutureProvider.autoDispose
    .family<PortalAttendance, String>((ref, childId) async {
      final base = PortalAttendance.fromJson(
        await _get(
          ref,
          '/api/parent/children/$childId/attendance',
          query: _termQuery(ref),
          fresh: true,
        ),
      );
      List<PortalScheduleSlot> slots = const [];
      try {
        slots = PortalSchedule.fromJson(
          await _get(
            ref,
            '/api/parent/children/$childId/schedule',
            query: _termQuery(ref),
          ),
        ).slots;
      } catch (_) {
        // Offline without a saved schedule: fall back to one meetup per day.
      }
      final entries = base.bySubject.map((subject) async {
        try {
          final detail = PortalSubjectAttendanceDetail.fromJson(
            await _get(
              ref,
              '/api/parent/children/$childId/subjects/'
              '${Uri.encodeComponent(subject.subjectId)}/attendance',
              query: _termQuery(ref),
            ),
          );
          return MapEntry<String, PortalSubjectAttendanceDetail?>(
            subject.subjectId,
            withMeetupAttendance(detail, slots),
          );
        } catch (_) {
          return MapEntry<String, PortalSubjectAttendanceDetail?>(
            subject.subjectId,
            null,
          );
        }
      });
      final results = await Future.wait(entries);
      final details = <String, PortalSubjectAttendanceDetail>{
        for (final entry in results)
          if (entry.value != null) entry.key: entry.value!,
      };
      final subjects = [
        for (final subject in base.bySubject)
          withMeetupSubjectSummary(subject, details[subject.subjectId]),
      ];
      return PortalAttendance(
        term: base.term,
        summary: meetupOverallSummary(subjects),
        bySubject: subjects,
        recent: base.recent,
      );
    });

final parentScheduleProvider = FutureProvider.autoDispose
    .family<PortalSchedule, String>((ref, childId) async {
      return PortalSchedule.fromJson(
        await _get(
          ref,
          '/api/parent/children/$childId/schedule',
          query: _termQuery(ref),
          fresh: true,
        ),
      );
    });

final parentSessionsProvider = FutureProvider.autoDispose
    .family<List<PortalSession>, String>((ref, childId) async {
      final data = await _get(
        ref,
        '/api/parent/children/$childId/sessions',
        fresh: true,
      );
      return [
        for (final s in (data['sessions'] as List? ?? []))
          PortalSession.fromJson(Map<String, dynamic>.from(s as Map)),
      ];
    });

final parentModulesProvider = FutureProvider.autoDispose
    .family<PortalModules, String>((ref, childId) async {
      final page = ref.watch(portalModulePageProvider);
      return PortalModules.fromJson(
        await _get(
          ref,
          '/api/parent/children/$childId/modules',
          query: {..._termQuery(ref), 'page': page, 'pageSize': 15},
          fresh: true,
        ),
      );
    });

final parentTermsProvider = FutureProvider.autoDispose
    .family<List<PortalTerm>, String>((ref, childId) async {
      final data = await _get(
        ref,
        '/api/parent/children/$childId/terms',
        fresh: true,
      );
      return [
        for (final t in (data['terms'] as List? ?? []))
          PortalTerm.fromJson(Map<String, dynamic>.from(t as Map)),
      ];
    });
