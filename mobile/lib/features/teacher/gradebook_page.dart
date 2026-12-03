import 'package:dio/dio.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';
import 'package:lucide_icons_flutter/lucide_icons.dart';
import 'package:uuid/uuid.dart';

import '../../design/adviser_navigation.dart';
import '../../design/shell.dart' show staffNavigationHiddenProvider;

import 'package:hive_flutter/hive_flutter.dart';

import '../../core/api_client.dart';
import '../../core/config.dart';
import '../../core/connectivity.dart';
import '../../core/save_tasks.dart';
import '../../core/session.dart';
import '../../core/sync_outbox.dart';
import '../../shared/models.dart';
import '../../shared/user_messages.dart';
import '../../shared/widgets.dart';
import '../../shared/floating_add.dart';
import 'assessment_actions.dart';
import 'class_record_cards.dart';
import 'gradebook_data.dart';
import 'gradebook_forms.dart';
import 'assessment_score_page.dart';
import 'assessments_page.dart';
import '../home/role_home.dart' show StaffShellScope;

class GradebookPage extends ConsumerStatefulWidget {
  const GradebookPage({super.key, required this.classId, required this.title});
  final String classId;
  final String title;
  @override
  ConsumerState<GradebookPage> createState() => _State();
}

class _State extends ConsumerState<GradebookPage> {
  ClassRecord? _data;
  bool _busy = true;
  bool _refreshing = false;
  bool _expanded = false;
  bool _editorOpen = false;
  String? _error;
  String? _refreshError;
  String _query = '';
  bool _descending = false;
  String _audience = 'regular';
  int _generation = 0;
  int _scopeVersion = 0;
  final _search = TextEditingController();
  final Map<String, double> _queued = {};
  GradebookService get _service =>
      GradebookService(ref.read(apiClientProvider));

  @override
  void initState() {
    super.initState();
    _load();
  }

  @override
  void dispose() {
    _search.dispose();
    super.dispose();
  }

  @override
  void didUpdateWidget(GradebookPage oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.classId != widget.classId) _resetScope();
  }

  void _resetScope() {
    _scopeVersion++;
    _expanded = false;
    _queued.clear();
    _search.clear();
    _query = '';
    _data = null;
    _load();
  }

  Future<void> _load({bool silent = false}) async {
    final generation = ++_generation;
    setState(() {
      _busy = !silent;
      _refreshing = silent;
      _error = null;
      _refreshError = null;
    });
    try {
      final data = await _service.load(widget.classId);
      if (!mounted || generation != _generation) return;
      final queued = <String, double>{};
      if (Hive.isBoxOpen(AppConfig.outboxBox)) {
        for (final op in ref.read(outboxProvider).pending) {
          final body = op['body'];
          if (body is! Map || body['rawScore'] is! num) continue;
          for (final assessment in data.assessments) {
            final path =
                '/api/grades/assessments/${Uri.encodeComponent(assessment.id)}/score';
            if (op['path'] == path &&
                data.learners.any((s) => s.id == body['studentId'])) {
              queued['${assessment.id}|${body['studentId']}'] =
                  (body['rawScore'] as num).toDouble();
            }
          }
        }
      }
      setState(() {
        _data = data;
        _queued
          ..clear()
          ..addAll(queued);
        _busy = false;
        _refreshing = false;
      });
    } catch (error) {
      if (!mounted || generation != _generation) return;
      setState(() {
        _busy = false;
        _refreshing = false;
        if (silent && _data != null) {
          _refreshError = userMessage(error);
        } else {
          _error = userMessage(error);
        }
      });
    }
  }

  void _checkScope(int version) {
    if (!mounted || version != _scopeVersion) {
      throw ApiException(
        'SCOPE_CHANGED',
        'The selected term changed. Close this form and try again.',
      );
    }
  }

  void _invalidate() {
    ref.invalidate(overviewProvider);
    ref.invalidate(overviewSecondaryProvider);
  }

  Future<void> _openAssessment(String id) async {
    if (_editorOpen) return;
    _editorOpen = true;
    try {
      final router = GoRouter.maybeOf(context);
      if (router != null) {
        await router.push<bool>(
          '/workspace/classes/${Uri.encodeComponent(widget.classId)}'
          '/assessments/${Uri.encodeComponent(id)}',
        );
      } else {
        await Navigator.of(context).push<bool>(
          MaterialPageRoute(
            builder: (_) =>
                AssessmentScorePage(classId: widget.classId, assessmentId: id),
          ),
        );
      }
      if (mounted) await _load(silent: true);
    } finally {
      _editorOpen = false;
    }
  }

  Future<void> _openAssessments() async {
    if (_editorOpen) return;
    _editorOpen = true;
    try {
      final router = GoRouter.maybeOf(context);
      if (router != null) {
        await router.push<void>(
          '/workspace/classes/${Uri.encodeComponent(widget.classId)}/assessments?audience=$_audience',
        );
      } else {
        await Navigator.of(context).push<void>(
          MaterialPageRoute(
            builder: (_) =>
                AssessmentsPage(classId: widget.classId, audience: _audience),
          ),
        );
      }
      if (mounted) await _load(silent: true);
    } finally {
      _editorOpen = false;
    }
  }

  Future<void> _add(String type) async {
    if (_editorOpen) return;
    setState(() => _expanded = false);
    _editorOpen = true;
    final version = _scopeVersion;
    final audience = _audience;
    final classId = widget.classId;
    String? createdId;
    final shellNavigation = ref.read(staffNavigationHiddenProvider.notifier);
    staffNavBarHidden.value = true;
    // Hide the shell's floating navigation too: it owns the save-task pill,
    // which must not float over the Add assessment sheet.
    shellNavigation.state = true;
    try {
      await showModalBottomSheet<bool>(
        context: context,
        isScrollControlled: true,
        isDismissible: false,
        enableDrag: false,
        backgroundColor: Theme.of(context).scaffoldBackgroundColor,
        barrierColor: const Color(0x660B1220),
        shape: const RoundedRectangleBorder(
          borderRadius: BorderRadius.vertical(top: Radius.circular(28)),
        ),
        builder: (_) => GradebookEditor.assessment(
          type: type,
          audience: audience,
          onAssessmentSave: (title, max, selectedAudience, dateGiven) async {
            _checkScope(version);
            // The temp id is local only: it links the queued create with the
            // scores entered against it while offline. The real server id wins
            // whenever it is known (online, or after a later sync).
            final assessmentId = const Uuid().v4();
            final knownIds = [
              for (final assessment
                  in _data?.assessments ?? const <RecordAssessment>[])
                assessment.id,
            ];
            final tasks = ref.read(saveTasksProvider);
            final outbox = ref.read(outboxProvider);
            final api = ref.read(apiClientProvider);
            final service = _service;
            final term = ref.read(termProvider);
            final expected = '${term?.schoolYearId}:${term?.id}';
            final checkOnline = ref.read(connectivityCheckProvider);
            final body = <String, dynamic>{
              'componentType': type,
              'title': title,
              'maxScore': max,
              'audience': selectedAudience,
              'dateGiven': dateGiven.toUtc().toIso8601String(),
            };
            String? liveId;
            var attemptedOnline = false;
            late final SaveTask task;
            task = tasks.submit(
              title: 'Assessment · $title',
              subtitle:
                  '${_data?.assignment['subjectName'] ?? 'Class Record'} · ${assessmentTypes[type] ?? type}',
              route:
                  '/workspace/classes/${Uri.encodeComponent(classId)}/assessments/${Uri.encodeComponent(assessmentId)}',
              recovery: {
                'scope': expected,
                'assessmentId': assessmentId,
                'classId': classId,
                'assessment': Map<String, dynamic>.from(body),
              },
              action: () async {
                var online = false;
                try {
                  online = await checkOnline();
                } catch (_) {
                  online = false;
                }
                if (online) {
                  attemptedOnline = true;
                  try {
                    liveId = await service.add(
                      classId,
                      type: type,
                      title: title,
                      maxScore: max,
                      audience: selectedAudience,
                      dateGiven: dateGiven,
                    );
                    return const SaveTaskResult(saved: 1);
                  } on DioException catch (error) {
                    // A client-side HTTP rejection is a form error. A lost
                    // connection or a server 5xx may still have created the
                    // row, so it goes to the queue and is reconciled first.
                    final status = error.response?.statusCode;
                    if (status != null && status < 500) {
                      throw api.toApiException(error);
                    }
                  }
                }
                final operationId = await outbox.enqueue(
                  method: 'POST',
                  path: Outbox.assessmentCreatePath(classId),
                  body: body,
                  meta: {
                    'assessmentId': assessmentId,
                    'classId': classId,
                    'knownAssessmentIds': knownIds,
                    // The online attempt may already have created the row.
                    'attempted': attemptedOnline,
                  },
                );
                await tasks.trackQueued(task, operationId, 1);
                return const SaveTaskResult(
                  queued: 1,
                  message: '1 assessment queued',
                );
              },
            );
            await task.finished;
            if (!mounted || version != _scopeVersion) return;
            if (task.status == SaveTaskStatus.failed) {
              throw ApiException(
                'SAVE_FAILED',
                task.error ?? 'The assessment could not be saved.',
              );
            }
            final finalId = liveId ?? assessmentId;
            if (liveId != null) {
              // Use the server's own id so the score editor opens the real row.
              task.recovery['assessmentId'] = liveId;
              final assessment = task.recovery['assessment'];
              if (assessment is Map) assessment['id'] = liveId;
              task.route =
                  '/workspace/classes/${Uri.encodeComponent(classId)}'
                  '/assessments/${Uri.encodeComponent(liveId!)}';
              tasks.checkpoint(task);
            }
            createdId = finalId;
            setState(() => _audience = selectedAudience);
            _invalidate();
            await _load(silent: true);
          },
        ),
      );
    } finally {
      _editorOpen = false;
      staffNavBarHidden.value = false;
      shellNavigation.state = false;
    }
    if (mounted && version == _scopeVersion && createdId != null) {
      await _openAssessment(createdId!);
    }
  }

  void _close() {
    final router = GoRouter.maybeOf(context);
    if (router != null && router.canPop()) {
      router.pop();
    } else if (router != null) {
      router.go('/workspace/classes');
    } else {
      Navigator.of(context).maybePop();
    }
  }

  @override
  Widget build(BuildContext context) {
    ref.listen(termProvider, (previous, next) {
      if (previous?.id != next?.id ||
          previous?.schoolYearId != next?.schoolYearId) {
        _resetScope();
      }
    });
    // A background sync turned queued rows into saved ones; repaint the record
    // so the queued assessment/score overlays disappear.
    ref.listen(saveTasksProvider.select((tasks) => tasks.syncRevision), (
      previous,
      next,
    ) {
      if (previous == next || !mounted || _editorOpen) return;
      _load(silent: true);
    });
    final data = _data;
    final canPop = ModalRoute.of(context)?.canPop ?? false;
    // Production records share the shell's mounted navigation. Standalone
    // previews keep the same adviser destinations without duplicating them.
    final isAdviser = ref.read(authProvider).role == 'adviser';
    final ownNavigation = isAdviser && !StaffShellScope.contains(context);
    return CallbackShortcuts(
      bindings: {
        const SingleActivator(LogicalKeyboardKey.escape): () {
          if (_expanded) setState(() => _expanded = false);
        },
      },
      child: PopScope(
        canPop: !_expanded,
        onPopInvokedWithResult: (didPop, _) {
          if (!didPop && _expanded) setState(() => _expanded = false);
        },
        child: Scaffold(
          // The adviser bar floats over the record exactly like Overview and
          // the rest of the shell; the learner list already reserves its lane.
          extendBody: ownNavigation,
          appBar: AppBar(
            backgroundColor: Theme.of(context).scaffoldBackgroundColor,
            surfaceTintColor: Colors.transparent,
            scrolledUnderElevation: 0,
            shape: Border(
              bottom: BorderSide(color: Theme.of(context).colorScheme.outline),
            ),
            centerTitle: true,
            leadingWidth: 64,
            leading: ZBackButton(
              icon: const Icon(Icons.chevron_left),
              tooltip: canPop ? 'Back' : 'Close',
              padding: EdgeInsets.zero,
              onPressed: _close,
            ),
            title: const Text('Grade Record'),
          ),
          bottomNavigationBar: ownNavigation
              ? AdviserBottomNavigation(
                  selectedPath: '/workspace/classes',
                  rerouteOnSelect: true,
                  isAdviser: isAdviser,
                )
              : null,
          body: AdviserBamaAccess(
            child: Stack(
              children: [
                if (_busy)
                  const LoadingView(layout: SkeletonLayout.record)
                else if (_error != null)
                  ErrorView(message: _error, onRetry: _load)
                else if (data != null)
                  _record(data),
                if (_expanded)
                  Positioned.fill(
                    child: GestureDetector(
                      behavior: HitTestBehavior.opaque,
                      onTap: () => setState(() => _expanded = false),
                      child: const ColoredBox(color: Colors.transparent),
                    ),
                  ),
                if (!_busy && _error == null && data != null)
                  Positioned(
                    key: const ValueKey('assessment-dial-anchor'),
                    right: 16,
                    bottom: 0,
                    child: FloatingAdd(
                      child: AssessmentActions(
                        expanded: _expanded,
                        onToggle: () => setState(() => _expanded = !_expanded),
                        onAdd: _add,
                      ),
                    ),
                  ),
              ],
            ),
          ),
        ),
      ),
    );
  }

  Widget _record(ClassRecord data) {
    final theme = Theme.of(context);
    final learners =
        data.learners.where((learner) {
          return learner.isAdm == (_audience == 'adm') &&
              (_query.isEmpty ||
                  learner.name.toLowerCase().contains(_query) ||
                  learner.displayName.toLowerCase().contains(_query) ||
                  learner.lrn.contains(_query));
        }).toList()..sort((a, b) {
          final order = a.displayName.toLowerCase().compareTo(
            b.displayName.toLowerCase(),
          );
          return _descending ? -order : order;
        });
    return NestedScrollView(
      headerSliverBuilder: (context, innerBoxIsScrolled) => [
        SliverToBoxAdapter(
          child: Padding(
            padding: const EdgeInsets.fromLTRB(12, 16, 12, 8),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                ZContentHeader(
                  title:
                      data.assignment['subjectName']?.toString() ??
                      widget.title,
                  icon: LucideIcons.notebookPen,
                  titleMetadata: [
                    Text(
                      'Manage assessments and scores.',
                      style: TextStyle(
                        fontSize: 11,
                        height: 1.3,
                        color: Theme.of(context).colorScheme.onSurfaceVariant,
                      ),
                    ),
                  ],
                  titleTrailing: _audienceSwitch(),
                ),
                const SizedBox(height: 12),
                Wrap(
                  spacing: 6,
                  runSpacing: 6,
                  children: [
                    if (data.assignment['schoolYear'] != null)
                      ZScopePill(
                        text: data.assignment['schoolYear'].toString(),
                        kind: ScopePillKind.schoolYear,
                        compact: true,
                      ),
                    if (data.assignment['termNumber'] != null)
                      ZScopePill(
                        text: 'Term ${data.assignment['termNumber']}',
                        kind: ScopePillKind.term,
                        compact: true,
                      ),
                    if (data.assignment['gradeLevel'] != null ||
                        data.assignment['sectionName'] != null)
                      ZScopePill(
                        text: [
                          if (data.assignment['gradeLevel'] != null)
                            data.assignment['gradeLevel']
                                .toString()
                                .replaceFirst(
                                  RegExp(r'^Grade\s*', caseSensitive: false),
                                  'G',
                                ),
                          if (data.assignment['sectionName'] != null)
                            data.assignment['sectionName'].toString(),
                        ].where((value) => value.isNotEmpty).join(' · '),
                        kind: ScopePillKind.grade,
                        label: 'Grade and section',
                        compact: true,
                      ),
                  ],
                ),
                const SizedBox(height: 12),
                _gradingWeights(data),
                const SizedBox(height: 12),
                Row(
                  children: [
                    Expanded(
                      flex: 3,
                      child: SizedBox(
                        height: 40,
                        child: TextField(
                          controller: _search,
                          textAlignVertical: TextAlignVertical.center,
                          textInputAction: TextInputAction.search,
                          style: const TextStyle(fontSize: 12),
                          decoration: InputDecoration(
                            hintText: 'Search learner or LRN',
                            prefixIcon: const Icon(Icons.search, size: 20),
                            suffixIcon: _search.text.isEmpty
                                ? null
                                : IconButton(
                                    tooltip: 'Clear search',
                                    icon: const Icon(Icons.close, size: 16),
                                    onPressed: () => setState(() {
                                      _search.clear();
                                      _query = '';
                                    }),
                                  ),
                            suffixIconConstraints: const BoxConstraints(
                              minWidth: 36,
                              minHeight: 36,
                            ),
                            isDense: true,
                            filled: true,
                            fillColor: theme.colorScheme.surfaceContainerLow,
                            contentPadding: const EdgeInsets.symmetric(
                              vertical: 8,
                              horizontal: 16,
                            ),
                            border: OutlineInputBorder(
                              borderRadius: BorderRadius.circular(999),
                              borderSide: BorderSide(
                                color: theme.colorScheme.outlineVariant,
                              ),
                            ),
                            enabledBorder: OutlineInputBorder(
                              borderRadius: BorderRadius.circular(999),
                              borderSide: BorderSide(
                                color: theme.colorScheme.outlineVariant,
                              ),
                            ),
                            focusedBorder: OutlineInputBorder(
                              borderRadius: BorderRadius.circular(999),
                              borderSide: BorderSide(
                                color: theme.colorScheme.primary,
                              ),
                            ),
                          ),
                          onChanged: (text) => setState(
                            () => _query = text.trim().toLowerCase(),
                          ),
                        ),
                      ),
                    ),
                  ],
                ),
                const SizedBox(height: 12),
                Row(
                  children: [
                    Expanded(
                      child: Text(
                        'Showing ${learners.length} ${learners.length == 1 ? 'record' : 'records'}',
                        style: TextStyle(
                          fontSize: 12,
                          color: theme.colorScheme.onSurfaceVariant,
                        ),
                      ),
                    ),
                    TextButton.icon(
                      onPressed: () =>
                          setState(() => _descending = !_descending),
                      icon: const Icon(LucideIcons.listFilter, size: 14),
                      label: Text(
                        _descending ? 'Name (Z-A)' : 'Name (A-Z)',
                        style: const TextStyle(fontSize: 12),
                      ),
                      style: TextButton.styleFrom(
                        foregroundColor: theme.colorScheme.onSurface,
                        padding: const EdgeInsets.symmetric(
                          horizontal: 8,
                          vertical: 0,
                        ),
                        minimumSize: Size.zero,
                        tapTargetSize: MaterialTapTargetSize.shrinkWrap,
                        visualDensity: VisualDensity.compact,
                      ),
                    ),
                  ],
                ),
                if (_queued.isNotEmpty) ...[
                  const SizedBox(height: 6),
                  Text(
                    'Queued scores are waiting to sync; grades remain server-confirmed.',
                    style: theme.textTheme.bodySmall,
                  ),
                ],
                if (_refreshError != null)
                  TextButton.icon(
                    onPressed: () => _load(silent: true),
                    icon: const Icon(Icons.refresh, size: 16),
                    label: const Text('Could not refresh. Try again.'),
                  ),
              ],
            ),
          ),
        ),
        if (_refreshing)
          const SliverToBoxAdapter(
            child: LinearProgressIndicator(minHeight: 2),
          ),
      ],
      body: learners.isEmpty
          ? SingleChildScrollView(
              padding: const EdgeInsets.fromLTRB(12, 4, 12, 120),
              child: ZEmpty(
                icon: _query.isNotEmpty
                    ? LucideIcons.search
                    : LucideIcons.users,
                title: _query.isNotEmpty
                    ? 'No learners match'
                    : _audience == 'adm'
                    ? 'No ADM learners'
                    : 'No learners yet',
                subtitle: _query.isNotEmpty
                    ? 'Try another name or LRN.'
                    : 'Learners in this group will appear here.',
              ),
            )
          : ClassRecordCards(
              key: ValueKey('${widget.classId}:$_scopeVersion:$_audience'),
              record: data,
              learners: learners,
              audience: _audience,
              queued: _queued,
              onOpen: (assessment) => _openAssessment(assessment.id),
            ),
    );
  }

  Widget _audienceSwitch() => OutlinedButton(
    onPressed: () => setState(() {
      _audience = _audience == 'regular' ? 'adm' : 'regular';
      _expanded = false;
    }),
    style: OutlinedButton.styleFrom(
      backgroundColor: Theme.of(context).brightness == Brightness.dark
          ? const Color(0x292B7FFF)
          : const Color(0xFFEAF2FF),
      foregroundColor: Theme.of(context).brightness == Brightness.dark
          ? const Color(0xFF8FB6F5)
          : const Color(0xFF2563EB),
      minimumSize: const Size(48, 28),
      padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 4),
      tapTargetSize: MaterialTapTargetSize.padded,
      visualDensity: VisualDensity.standard,
      side: BorderSide(
        color: Theme.of(context).brightness == Brightness.dark
            ? const Color(0x662B7FFF)
            : const Color(0xFFD4E4FF),
      ),
      shape: const StadiumBorder(),
      textStyle: const TextStyle(fontSize: 11, fontWeight: FontWeight.w600),
    ),
    child: Row(
      mainAxisSize: MainAxisSize.min,
      children: [
        const Icon(LucideIcons.users, size: 12),
        const SizedBox(width: 4),
        Text(_audience == 'regular' ? 'REG' : 'ADM'),
        const SizedBox(width: 4),
        const Icon(Icons.swap_horiz, size: 12),
      ],
    ),
  );

  static Color _wash(Color light) {
    final hsl = HSLColor.fromColor(light);
    return HSLColor.fromAHSL(0.16, hsl.hue, 0.45, 0.5).toColor();
  }

  static Color _lift(Color light) {
    final hsl = HSLColor.fromColor(light);
    return HSLColor.fromAHSL(
      hsl.alpha,
      hsl.hue,
      hsl.saturation.clamp(0.35, 0.9),
      0.68,
    ).toColor();
  }

  Widget _gradingWeights(ClassRecord data) {
    const categories = [
      ('WRITTEN_WORK', 'WRITTEN', Color(0xFF355CEC), Color(0xFFF3F6FF)),
      ('PERFORMANCE_TASK', 'PERFORM', Color(0xFFB96C13), Color(0xFFFFFBEB)),
      ('EXAM', 'EXAM', Color(0xFFC31850), Color(0xFFFFF2F5)),
    ];
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Row(
          children: [
            Expanded(
              child: Text(
                'GRADING WEIGHTS',
                style: TextStyle(
                  fontSize: 12,
                  fontWeight: FontWeight.w600,
                  color: Theme.of(context).colorScheme.onSurfaceVariant,
                ),
              ),
            ),
            TextButton(
              style: TextButton.styleFrom(
                padding: const EdgeInsets.symmetric(horizontal: 8),
                minimumSize: const Size(48, 28),
                tapTargetSize: MaterialTapTargetSize.shrinkWrap,
                visualDensity: VisualDensity.compact,
              ),
              onPressed: _openAssessments,
              child: const Text(
                'Assessments ›',
                style: TextStyle(fontSize: 12),
              ),
            ),
          ],
        ),
        const SizedBox(height: 4),
        LayoutBuilder(
          builder: (context, constraints) {
            final stack =
                constraints.maxWidth < 330 ||
                MediaQuery.textScalerOf(context).scale(12) > 16;
            final tiles = [
              for (final category in categories)
                Material(
                  color: Colors.transparent,
                  child: InkWell(
                    key: ValueKey('grading-weight-${category.$1}'),
                    onTap: _openAssessments,
                    borderRadius: BorderRadius.circular(18),
                    child: Builder(
                      builder: (context) {
                        final dark =
                            Theme.of(context).brightness == Brightness.dark;
                        final accent = dark ? _lift(category.$3) : category.$3;
                        final fill = dark ? _wash(category.$4) : category.$4;
                        return Container(
                          padding: const EdgeInsets.all(8),
                          decoration: BoxDecoration(
                            color: fill,
                            borderRadius: BorderRadius.circular(18),
                            border: Border.all(
                              color: accent.withValues(
                                alpha: dark ? 0.4 : 0.15,
                              ),
                            ),
                          ),
                          child: Column(
                            mainAxisSize: MainAxisSize.min,
                            children: [
                              Row(
                                children: [
                                  Expanded(
                                    child: Align(
                                      alignment: Alignment.centerLeft,
                                      child: FittedBox(
                                        fit: BoxFit.scaleDown,
                                        child: Text(
                                          category.$2,
                                          maxLines: 1,
                                          style: TextStyle(
                                            fontSize: 11,
                                            fontWeight: FontWeight.w600,
                                            color: accent,
                                          ),
                                        ),
                                      ),
                                    ),
                                  ),
                                  const SizedBox(width: 4),
                                  Text(
                                    '${gradeNumber(data.weights[category.$1] ?? 0)}%',
                                    style: TextStyle(
                                      fontSize: 12,
                                      fontWeight: FontWeight.w700,
                                      color: accent,
                                    ),
                                  ),
                                ],
                              ),
                              Row(
                                children: [
                                  Expanded(
                                    child: Text(
                                      '${data.assessments.where((a) => a.type == category.$1 && a.audience == _audience).length} ${category.$1 == 'EXAM' ? 'exams' : 'tasks'}',
                                      style: TextStyle(
                                        fontSize: 12,
                                        color: accent,
                                      ),
                                    ),
                                  ),
                                ],
                              ),
                            ],
                          ),
                        );
                      },
                    ),
                  ),
                ),
            ];
            if (stack) {
              return SingleChildScrollView(
                scrollDirection: Axis.horizontal,
                child: Row(
                  children: [
                    for (final tile in tiles)
                      Padding(
                        padding: const EdgeInsets.only(right: 8),
                        child: SizedBox(width: 180, child: tile),
                      ),
                  ],
                ),
              );
            }
            return Row(
              children: [
                for (final tile in tiles.indexed) ...[
                  if (tile.$1 > 0) const SizedBox(width: 8),
                  Expanded(child: tile.$2),
                ],
              ],
            );
          },
        ),
      ],
    );
  }
}
