// Chat with Bama — full web messaging parity (adviser-only filing surface).
// Anecdotal-only guided threads, welcome cards,
// inline picker cards, datetime sheet, preview card, confirm sheet, staged
// filing progress, filed cards, ended bar, delete flow, Hive persistence.
// Ports: BamaChat.tsx, BamaThread, BamaSidebar, BamaComposer, BamaFlowDialogs,
// useAnecdotalFlow.ts, bama-conversations.ts. No record preview (toast only).

import 'dart:async';
import 'dart:math' show Random;
import 'dart:ui' show ImageFilter;

import 'package:connectivity_plus/connectivity_plus.dart';
import 'package:dio/dio.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';
import 'package:hive_flutter/hive_flutter.dart';
import 'package:intl/intl.dart';
import 'package:lucide_icons_flutter/lucide_icons.dart';

import '../../shared/user_messages.dart';
import '../../core/config.dart';
import '../../core/session.dart';
import '../../core/sync_outbox.dart';
import '../../design/bama_mascot.dart';
import '../../design/status_palette.dart';
import '../../design/tokens.dart';
import '../../shared/widgets.dart';
import '../../shared/floating_add.dart';
import '../../shared/identity_tile.dart';
import '../adviser/advisory_list_page.dart'
    show advisoryProvider, archivedAdvisoryProvider;
import '../referral/referral_page.dart'
    show referralsProvider, referableProvider;
import '../anecdotal/anecdotal_data.dart'
    show anecdotalCategoryColor, anecdotalMineProvider;
import 'bama_conversations.dart';
import 'bama_flow.dart';
import 'bama_log_tile.dart';
import 'bama_service.dart';
import 'bama_writing_indicator.dart';
import '../../design/desk_theme.dart';

/// Messenger-style sent-bubble accent, shared by bubbles and the send button.
const _chatBlue = Color(0xFF0084FF);

/// Two messages from the same sender within this window form one visual group
/// (one avatar, one timestamp, tighter spacing) like a real chat thread.
const _groupWindow = Duration(minutes: 5);

class BamaChatPage extends ConsumerStatefulWidget {
  /// When true (e.g. opened via `/adviser/bama?new=1`), land on the welcome
  /// cards with no active thread — mirrors web `?new` deep-links. Threads
  /// are preserved in Chats.
  final bool freshEntry;

  /// Non-null only on the full-screen route, outside the staff shell.
  final String? conversationId;
  final bool newConversation;
  const BamaChatPage({
    super.key,
    this.freshEntry = false,
    this.conversationId,
    this.newConversation = false,
  });
  @override
  ConsumerState<BamaChatPage> createState() => _State();
}

class _State extends ConsumerState<BamaChatPage> {
  List<BamaConversation> _convos = [];
  List<BamaConversation> _legacyConvos = [];
  String? _activeId;
  // Ephemeral draft: a freshly opened thread that is NOT recorded until its
  // commit point (student picked). Never enters _convos, never persisted — leaving without
  // committing discards it silently.
  BamaConversation? _pending;
  bool _hydrated = false;
  int _nextMsgId = 1;
  Map<String, FlowSnapshot> _flows = {};

  final _draft = TextEditingController();
  final _studentQ = TextEditingController();
  final _scroll = ScrollController();
  List<Map<String, dynamic>> _students = [];
  List<Map<String, dynamic>> _classes = [];
  bool _optionsPending = true;
  String? _optionsError;

  bool _sending = false;
  bool _filing = false;
  bool _confirmFiling = false;
  int _fileProgress = 0;
  String _fileStage = '';
  String? _flowError;
  String _dateInput = '';
  String _timeInput = '';
  Timer? _replyTimer;
  Timer? _progressTimer;
  int _progressValue = 0;
  int? _writingMessageId;
  int _optionsGeneration = 0;
  bool _openingConversation = false;
  StreamSubscription<BoxEvent>? _storeChanges;
  bool _storeRefreshQueued = false;
  bool get _dedicated => widget.conversationId != null;

  @override
  void initState() {
    super.initState();
    _hydrate();
    if (_dedicated) {
      _activeId = widget.conversationId;
      if (_active == null &&
          widget.newConversation &&
          !_legacyConvos.any((c) => c.id == _activeId)) {
        _startDraft('anecdotal', id: widget.conversationId);
      }
      final flow = _flows[_activeId];
      _dateInput =
          flow?.observationDate ??
          (flow?.tier == null
              ? ''
              : DateTime.now().toIso8601String().split('T').first);
      _timeInput = flow?.observationTime ?? '';
      _loadOptions();
    } else {
      _activeId = null;
      // Route replacement (Start new chat) completes the old push future
      // early. Keep the landing snapshot current across those replacements too.
      _storeChanges = Hive.box(AppConfig.bamaBox).watch().listen((_) {
        if (_storeRefreshQueued) return;
        _storeRefreshQueued = true;
        scheduleMicrotask(() {
          _storeRefreshQueued = false;
          if (!mounted) return;
          _hydrate();
          _activeId = null;
        });
      });
    }
  }

  @override
  void dispose() {
    _storeChanges?.cancel();
    _replyTimer?.cancel();
    _progressTimer?.cancel();
    _draft.dispose();
    _studentQ.dispose();
    _scroll.dispose();
    super.dispose();
  }

  // --- persistence (keys mirror web localStorage) ---

  void _hydrate() {
    final box = Hive.box(AppConfig.bamaBox);
    final rawConvos = box.get('conversations');
    final flows = box.get('flows');
    final convos = <BamaConversation>[];
    if (rawConvos is List) {
      for (final c in rawConvos) {
        // Skip corrupt entries instead of killing the screen (Hive reads
        // maps as Map<dynamic, dynamic>; stale shapes must never crash).
        try {
          if (c is Map) {
            convos.add(BamaConversation.fromJson(Map<String, dynamic>.from(c)));
          }
        } catch (_) {}
      }
      convos.sort((a, b) => b.updatedAt.compareTo(a.updatedAt));
    }
    final parsedFlows = <String, FlowSnapshot>{};
    if (flows is Map) {
      for (final e in flows.entries) {
        try {
          if (e.value is Map) {
            parsedFlows[e.key.toString()] = FlowSnapshot.fromJson(
              Map<String, dynamic>.from(e.value as Map),
            );
          }
        } catch (_) {}
      }
    }
    setState(() {
      _convos = convos.where((c) => c.type == 'anecdotal').toList();
      // Keep old unsupported chats on disk, but never expose/resume them.
      _legacyConvos = convos.where((c) => c.type != 'anecdotal').toList();
      _activeId = box.get('activeId') as String?;
      if (_activeId != null && _convos.every((c) => c.id != _activeId)) {
        _activeId = null;
      }
      _nextMsgId = (box.get('nextId') as int?) ?? 1;
      _flows = parsedFlows;
      _hydrated = true;
    });
  }

  void _save() {
    if (!_hydrated) return;
    Hive.box(AppConfig.bamaBox).putAll({
      'conversations': [
        for (final c in [..._convos.take(50), ..._legacyConvos]) c.toJson(),
      ],
      'activeId': _activeId,
      'nextId': _nextMsgId,
      'flows': {for (final e in _flows.entries) e.key: e.value.toJson()},
    });
  }

  // --- selectors ---

  BamaConversation? get _active {
    if (_pending != null && _pending!.id == _activeId) return _pending;
    for (final c in _convos) {
      if (c.id == _activeId) return c;
    }
    return null;
  }

  bool _isPending(BamaConversation c) => _pending?.id == c.id;

  /// Record a draft thread: insert into the list and persist from now on.
  void _commitPending(BamaConversation c) {
    if (!_isPending(c)) return;
    _pending = null;
    _convos.removeWhere((e) => e.id == c.id);
    _convos.insert(0, c);
    while (_convos.length > 50) {
      _convos.removeLast();
    }
  }

  void _discardPending() {
    final pending = _pending;
    if (pending == null) return;
    _flows.remove(pending.id);
    _pending = null;
    if (_activeId == pending.id) _activeId = null;
  }

  bool get _anecMode => _active?.type == 'anecdotal';

  FlowSnapshot _flow() =>
      _flows.putIfAbsent(_activeId ?? '', () => FlowSnapshot());

  Map<String, String> get _sectionNames {
    final map = <String, String>{};
    for (final c in _classes) {
      final sid = c['sectionId']?.toString() ?? '';
      if (sid.isNotEmpty) map[sid] = c['sectionName']?.toString() ?? '';
    }
    return map;
  }

  Map<String, dynamic>? _studentById(String id) {
    for (final s in _students) {
      if (s['id']?.toString() == id) return s;
    }
    return null;
  }

  List<Map<String, dynamic>> get _studentMatches {
    final needle = _studentQ.text.trim().toLowerCase();
    final names = _sectionNames;
    final matches = _students.where((s) {
      if (needle.isEmpty) return true;
      return (s['name']?.toString() ?? '').toLowerCase().contains(needle) ||
          (s['lrn']?.toString() ?? '').contains(needle) ||
          (names[s['sectionId']?.toString()] ?? '').toLowerCase().contains(
            needle,
          );
    }).toList();
    return matches.take(60).toList();
  }

  List<Map<String, dynamic>> _classesFor(String? sectionId) {
    if (sectionId == null) return _classes;
    return _classes
        .where((c) => c['sectionId']?.toString() == sectionId)
        .toList();
  }

  Map<String, dynamic>? _selectedClass(FlowSnapshot f) {
    for (final c in _classes) {
      if ('${c['subjectId']}|${c['sectionId']}|${c['termId']}' == f.classKey) {
        return c;
      }
    }
    return null;
  }

  bool _canFile(FlowSnapshot f) =>
      f.incident.trim().isNotEmpty &&
      f.studentId.isNotEmpty &&
      _selectedClass(f) != null &&
      f.category != null &&
      f.tier != null &&
      f.observationDate != null &&
      !_filing;

  void _scrollToBottom() {
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!_scroll.hasClients) return;
      _scroll.jumpTo(0);
    });
  }

  void _touch(BamaConversation c) {
    if (c.messages.length > 200) {
      c.messages.removeRange(0, c.messages.length - 200);
    }
    if (_isPending(c)) return;
    _bump(c);
  }

  void _bump(BamaConversation c) {
    _convos.removeWhere((e) => e.id == c.id);
    _convos.insert(0, c);
    while (_convos.length > 50) {
      _convos.removeLast();
    }
  }

  int _mid() => _nextMsgId++;

  // --- options ---

  Future<void> _loadOptions() async {
    final generation = ++_optionsGeneration;
    try {
      // Same source web uses (fetchAnecdotalOptions): students + classes +
      // sectionClasses scoped to the teacher's sections and active term.
      final data = await ref.read(bamaServiceProvider).fetchOptions();
      if (!mounted || generation != _optionsGeneration) return;
      setState(() {
        _students = [
          for (final s in (data['students'] as List? ?? []))
            Map<String, dynamic>.from(s as Map),
        ];
        _classes = [
          for (final c in (data['sectionClasses'] as List? ?? []))
            Map<String, dynamic>.from(c as Map),
        ];
        _optionsPending = false;
        _optionsError = null;
      });
    } on DioException catch (e) {
      if (!mounted || generation != _optionsGeneration) return;
      final msg = userMessage(
        e,
        fallback: 'We couldn’t load your learners. Please try again.',
      );
      setState(() {
        _optionsPending = false;
        _optionsError = msg;
      });
    } catch (_) {
      if (!mounted || generation != _optionsGeneration) return;
      setState(() {
        _optionsPending = false;
        _optionsError = 'Couldn\'t load students. Check your connection.';
      });
    }
  }

  // --- threads ---

  void _startDraft(String type, {String? id}) {
    _cancelReply();
    _discardPending();
    final now = DateTime.now().millisecondsSinceEpoch;
    id ??= bamaNewId();
    _flows.remove(id);
    final convo = BamaConversation(
      id: id,
      type: type,
      title: 'New chat',
      messages: [],
      updatedAt: now,
    );
    setState(() {
      _pending = convo;
      _activeId = convo.id;
      _draft.clear();
      _studentQ.clear();
      _flowError = null;
      _dateInput = '';
      _timeInput = '';
      _confirmFiling = false;
    });
    _pushAssistant(bamaGreetings['anecdotal']!);
    _scrollToBottom();
  }

  void _startAnecdotalChat() => _openConversation(bamaNewId(), create: true);

  Future<void> _openConversation(String id, {bool create = false}) async {
    if (_openingConversation) return;
    final location =
        '/adviser/bama/conversation/${Uri.encodeComponent(id)}'
        '${create ? '?new=1' : ''}';
    if (_dedicated) {
      if (_filing) return;
      _cancelReply();
      context.pushReplacement(location);
      return;
    }
    _openingConversation = true;
    try {
      await context.push<void>(location);
      if (!mounted) return;
      // The child owns writes while open. Reload instead of saving the landing
      // screen's old snapshot over the child's latest answers or filed state.
      _hydrate();
      setState(() => _activeId = null);
    } finally {
      _openingConversation = false;
    }
  }

  void _backToWelcome() {
    if (_filing) return;
    _cancelReply();
    _discardPending();
    setState(() {
      if (!_dedicated) _activeId = null;
      _draft.clear();
      _flowError = null;
      _confirmFiling = false;
    });
    _save();
    if (_dedicated) {
      final router = GoRouter.of(context);
      if (router.canPop()) {
        router.pop();
      } else {
        router.go('/adviser/bama?new=1');
      }
    }
  }

  void _confirmDelete(BamaConversation target) {
    if (_activeId == target.id) _cancelReply();
    setState(() {
      _convos.removeWhere((c) => c.id == target.id);
      _flows.remove(target.id);
      if (_activeId == target.id) _activeId = null;
    });
    _save();
    if (_dedicated && _active == null) _backToWelcome();
  }

  /// Reset the flow back to [step] (student|class|category|tier|datetime),
  /// clearing that step and everything after it, then re-ask conversationally.
  /// Filed threads never reach here (composer/ended bar block edits).
  void _resetToStep(String step) {
    if (_sending || _filing) return;
    final active = _active;
    if (active == null || active.filed || active.type != 'anecdotal') return;
    final f = _flow();
    resetFlowTo(f, step);
    if (step == 'student') _studentQ.clear();
    if (step == 'datetime') {
      _dateInput = DateTime.now().toIso8601String().split('T').first;
      _timeInput = '';
    }
    setState(() {
      _flowError = null;
      _confirmFiling = false;
    });
    const prompts = {
      'student':
          'No problem — who is this report for? Pick a student to start over.',
      'class': 'No problem — which class is this report for?',
      'category': 'What is the category for this report?',
      'tier': 'What is the confidentiality tier?',
      'datetime': 'When did this happen? Pick the date of the incident below.',
    };
    _pushAssistant(prompts[step]!);
  }

  // --- anecdotal guided flow (mirrors useAnecdotalFlow) ---

  void _pushAssistant(String text, {Map<String, dynamic>? preview}) {
    final active = _active;
    if (active == null) return;
    _cancelReply();
    final message = BamaMessage(
      id: _mid(),
      fromUser: false,
      text: text,
      at: DateTime.now().millisecondsSinceEpoch,
      preview: preview,
    );
    active.messages.add(message);
    _touch(active);
    setState(() {
      _sending = true;
      _writingMessageId = message.id;
    });
    // Persist the prompt with the advanced flow immediately. If interrupted,
    // resuming shows the saved prompt rather than losing a question.
    _replyTimer = Timer(const Duration(milliseconds: 600), () {
      if (!mounted || _activeId != active.id) return;
      setState(() {
        _sending = false;
        _writingMessageId = null;
      });
      _scrollToBottom();
    });
    _save();
    _scrollToBottom();
  }

  void _cancelReply() {
    _replyTimer?.cancel();
    _replyTimer = null;
    _sending = false;
    _writingMessageId = null;
  }

  void _resume(String id) {
    if (!_convos.any((c) => c.id == id && c.type == 'anecdotal')) return;
    _openConversation(id);
  }

  void _pushUser(String text) {
    final active = _active;
    if (active == null) return;
    if (active.title == 'New chat') {
      active.title = bamaTitleOf(text);
    }
    active.messages.add(
      BamaMessage(
        id: _mid(),
        fromUser: true,
        text: text,
        at: DateTime.now().millisecondsSinceEpoch,
      ),
    );
    _touch(active);
    setState(() {});
    _save();
    _scrollToBottom();
  }

  void _handleStudentPick(String id) {
    if (_sending || _filing) return;
    final active = _active;
    if (active == null || active.filed) return;
    final f = _flow();
    if (f.studentId.isNotEmpty) return;
    final picked = _studentById(id);
    if (picked == null) return;
    final sectionClasses = _classesFor(picked['sectionId']?.toString());
    if (sectionClasses.isEmpty) {
      setState(
        () => _flowError =
            'No classes found for that student — pick another student.',
      );
      return;
    }
    _commitPending(active);
    setState(() {
      _flowError = null;
      _studentQ.clear();
    });
    f.studentId = id;
    if (active.title == 'New chat') {
      active.title = (picked['name']?.toString() ?? 'New chat');
    }
    _pushUser(picked['name']?.toString() ?? id);
    _pushAssistant('Which class is this report for?');
    _save();
  }

  void _handleClassPick(String key) {
    if (_sending || _filing) return;
    final active = _active;
    if (active == null || active.filed) return;
    final f = _flow();
    if (f.classKey.isNotEmpty) return;
    f.classKey = key;
    f.askedCategory = true;
    final picked = _selectedClass(f);
    _pushUser(picked == null ? key : '${picked['subjectName']}');
    _pushAssistant('What is the category for this report?');
    _save();
  }

  void _handleCategoryPick(String value) {
    if (_sending || _filing) return;
    final active = _active;
    if (active == null || active.filed) return;
    final f = _flow();
    if (f.category != null) return;
    f.category = value;
    f.askedTier = true;
    _pushUser(anecdotalCategoryLabels[value] ?? value);
    _pushAssistant('What is the confidentiality tier?');
    _save();
  }

  void _handleTierPick(String value) {
    if (_sending || _filing) return;
    final active = _active;
    if (active == null || active.filed) return;
    final f = _flow();
    if (f.tier != null) return;
    f.tier = value;
    f.askedDatetime = true;
    _dateInput = DateTime.now().toIso8601String().split('T').first;
    _timeInput = '';
    _pushUser(anecdotalTierLabels[value] ?? value);
    _pushAssistant(
      'When did this happen? Pick the date of the incident below.',
    );
    _save();
  }

  void _setTimeParts(String? hour, String? minute, String? ampm) {
    var h12 = 8;
    var min = '00';
    var ap = 'AM';
    final match = RegExp(r'^(\d{2}):(\d{2})$').firstMatch(_timeInput);
    if (match != null) {
      final h24 = int.parse(match.group(1)!);
      h12 = h24 % 12 == 0 ? 12 : h24 % 12;
      min = match.group(2)!;
      ap = h24 < 12 ? 'AM' : 'PM';
    }
    if (hour != null) h12 = int.parse(hour);
    if (minute != null) min = minute;
    if (ampm != null) ap = ampm;
    final h24 = ap == 'AM' ? h12 % 12 : (h12 % 12) + 12;
    setState(() => _timeInput = '${h24.toString().padLeft(2, '0')}:$min');
  }

  void _handleDatetimeConfirm() {
    if (_sending || _filing) return;
    final active = _active;
    if (active == null || active.filed) return;
    final f = _flow();
    if (_dateInput.isEmpty || f.observationDate != null) return;
    f.observationDate = _dateInput;
    f.observationTime = _timeInput;
    final when = _timeInput.length >= 5
        ? '$_dateInput at $_timeInput'
        : _dateInput;
    _pushUser(when);
    f.textQuestion = TextQuestion.incident;
    _pushAssistant(textQuestionLabels[TextQuestion.incident]!);
    _save();
  }

  void _handleAnecSend() {
    final active = _active;
    if (active == null || active.filed || _filing || _sending) return;
    final f = _flow();
    if (f.textQuestion != null) {
      final value = _draft.text.trim();
      final student = _studentById(f.studentId);
      if (value.isEmpty || student == null) return;
      switch (f.textQuestion!) {
        case TextQuestion.incident:
          f.incident = value;
          break;
        case TextQuestion.location:
          f.location = value;
          break;
        case TextQuestion.notes:
          f.notes = value;
          break;
        case TextQuestion.classPerformance:
          f.classPerf = value;
          break;
        case TextQuestion.attendance:
          f.attendance = value;
          break;
      }
      _pushUser(value);
      _draft.clear();
      f.textQuestion = nextQuestion[f.textQuestion];
      if (f.textQuestion != null) {
        _pushAssistant(textQuestionLabels[f.textQuestion]!);
      } else if (!f.previewShown &&
          _selectedClass(f) != null &&
          f.category != null &&
          f.tier != null &&
          f.observationDate != null) {
        f.previewShown = true;
        _pushAssistant(
          'Review the complete record before filing:',
          preview: _previewOf(f),
        );
      }
      _save();
      return;
    }
    if (_canFile(f)) setState(() => _confirmFiling = true);
  }

  Map<String, dynamic> _previewOf(FlowSnapshot f) {
    final student = _studentById(f.studentId);
    final cls = _selectedClass(f);
    final obs = f.observationTime.length >= 5
        ? '${f.observationDate} ${f.observationTime}'
        : '${f.observationDate}';
    return {
      'studentName': student?['name']?.toString() ?? '',
      'lrn': student?['lrn']?.toString() ?? '',
      'section': _sectionNames[student?['sectionId']?.toString()] ?? '—',
      'category': anecdotalCategoryLabels[f.category] ?? '',
      'tier': anecdotalTierLabels[f.tier] ?? '',
      'location': f.location.isEmpty ? 'Classroom' : f.location,
      'incident': f.incident,
      'notes': f.notes,
      'classPerformance': f.classPerf,
      'attendanceSummary': f.attendance,
      'observationDateTime': obs,
      'filedOn': DateFormat('MMM d, y').format(DateTime.now()),
      'subjectName': cls?['subjectName']?.toString() ?? '',
    };
  }

  Future<void> _fileRecord() async {
    final active = _active;
    if (active == null || active.filed || _filing || _sending) return;
    final f = _flow();
    final student = _studentById(f.studentId);
    if (student == null) {
      setState(() => _flowError = 'Pick a student first.');
      return;
    }
    if (f.category == null || f.tier == null) {
      setState(
        () => _flowError =
            'Answer the category and confidentiality questions above.',
      );
      return;
    }
    final cls = _selectedClass(f);
    if (cls == null) {
      setState(() => _flowError = 'Pick a class for this report.');
      return;
    }
    if (f.observationDate == null) {
      setState(() => _flowError = 'Confirm the observation date and time.');
      return;
    }
    if (f.incident.trim().isEmpty) {
      setState(() => _flowError = 'Describe the incident first.');
      return;
    }
    final note = f.incident.trim();
    final body = buildAnecdotalBody(
      studentId: f.studentId,
      sectionId: cls['sectionId']?.toString() ?? '',
      termId: cls['termId']?.toString() ?? '',
      observationDate: f.observationDate!,
      observationTime: f.observationTime,
      incident: note,
      location: f.location,
      notes: f.notes,
      classPerformance: f.classPerf,
      attendanceSummary: f.attendance,
      category: f.category!,
      tier: f.tier ?? 'restricted',
    );
    setState(() {
      _filing = true;
      _confirmFiling = false;
      _flowError = null;
      _fileProgress = 4;
      _fileStage = filingStageFor(4);
    });
    _progressValue = 4;
    _progressTimer?.cancel();
    _progressTimer = Timer.periodic(const Duration(milliseconds: 220), (_) {
      _progressValue = (_progressValue + 4 + Random().nextInt(9)).clamp(0, 97);
      if (!mounted) return;
      setState(() {
        _fileProgress = _progressValue;
        _fileStage = filingStageFor(_progressValue);
      });
    });
    try {
      final conn = await Connectivity().checkConnectivity();
      if (!mounted) return;
      if (conn.contains(ConnectivityResult.none)) {
        await ref
            .read(outboxProvider)
            .enqueue(method: 'POST', path: '/api/anecdotal', body: body);
        if (mounted && _activeId == active.id) {
          _pushAssistant('Saved offline — will file when you reconnect.');
        }
        return;
      }
      final result = await ref.read(bamaServiceProvider).createRecord(body);
      _progressTimer?.cancel();
      if (!mounted) return;
      setState(() {
        _fileProgress = 100;
        _fileStage = 'Done — GCForm-01 ready.';
      });
      final categoryLabel = anecdotalCategoryLabels[f.category] ?? '';
      final recordId = result['id']?.toString();
      final detail = _previewOf(f)
        ..['recordFiled'] = true
        ..['recordId'] = recordId;
      final name = student['name']?.toString() ?? '';
      active.messages.add(
        BamaMessage(
          id: _mid(),
          fromUser: true,
          text: '$categoryLabel — $note',
          at: DateTime.now().millisecondsSinceEpoch,
          detail: detail,
        ),
      );
      active.messages.add(
        BamaMessage(
          id: _mid(),
          fromUser: false,
          text: 'Anecdotal record filed.',
          at: DateTime.now().millisecondsSinceEpoch,
          detail: detail,
        ),
      );
      active.title = '$name · $categoryLabel · Filed';
      _touch(
        BamaConversation(
          id: active.id,
          type: 'anecdotal',
          title: active.title,
          messages: active.messages,
          updatedAt: DateTime.now().millisecondsSinceEpoch,
          filed: true,
        ),
      );
      _flows.remove(active.id);
      setState(() {});
      _save();
      _scrollToBottom();
      ref.invalidate(advisoryProvider);
      ref.invalidate(archivedAdvisoryProvider);
      ref.invalidate(referralsProvider);
      ref.invalidate(referableProvider);
      ref.invalidate(anecdotalMineProvider);
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(
            content: Text('Anecdotal record filed · $name · $categoryLabel.'),
          ),
        );
      }
    } on DioException catch (e) {
      final msg = userMessage(
        e,
        fallback: 'We couldn’t file this record. Please try again.',
      );
      if (!mounted) return;
      setState(() {
        _flowError = msg;
        _fileProgress = 0;
        _fileStage = '';
      });
      if (mounted) {
        ScaffoldMessenger.of(context)
            .showSnackBar(SnackBar(content: Text(msg)));
      }
    } catch (error) {
      if (!mounted) return;
      setState(() {
        _flowError = userMessage(
          error,
          fallback: 'We couldn’t file this record. Please try again.',
        );
      });
    } finally {
      _progressTimer?.cancel();
      if (mounted) setState(() => _filing = false);
    }
  }

  void _handleSend() {
    if (_anecMode && !_sending) _handleAnecSend();
  }

  @override
  Widget build(BuildContext context) {
    if (_dedicated) {
      ref.listen(termProvider, (previous, next) {
        if (previous?.id == next?.id &&
            previous?.schoolYearId == next?.schoolYearId) {
          return;
        }
        _backToWelcome();
        setState(() {
          _students = [];
          _classes = [];
          _optionsPending = true;
          _optionsError = null;
        });
        _loadOptions();
      });
    }
    // Adviser gate (mirrors web TeacherChatPage): subject teachers see notice.
    final overview = ref.watch(overviewProvider);
    final notAdviser = overview.maybeWhen(
      data: (d) => d['isAdviser'] == false,
      orElse: () => false,
    );
    if (notAdviser) {
      return _frame(
        const Center(
          child: Padding(
            padding: EdgeInsets.all(24),
            child: Text(
              'Chat with Bama is available to class advisers.',
              textAlign: TextAlign.center,
            ),
          ),
        ),
      );
    }
    if (!_hydrated) {
      return _frame(
        ScreenSkeleton(
          layout: _dedicated
              ? SkeletonLayout.conversation
              : SkeletonLayout.list,
          label: 'Loading Bama',
        ),
      );
    }
    final active = _dedicated ? _active : null;
    if (_dedicated && active == null) {
      return _frame(
        ZEmptyPage(
          icon: Icons.chat_bubble_outline,
          title: 'Conversation unavailable',
          subtitle: 'This saved anecdotal chat could not be found.',
          actionLabel: 'Back to Bama',
          onAction: _backToWelcome,
        ),
      );
    }
    return _frame(
      Stack(
        children: [
          Column(
            children: [
              Expanded(
                child: active == null
                    ? _Welcome(
                        conversations: _convos,
                        onStartAnecdotal: _startAnecdotalChat,
                        onResume: _resume,
                        onDelete: _askDelete,
                        onSeeAll: _openHistory,
                      )
                    : _ThreadView(
                        key: ValueKey(active.id),
                        active: active,
                        sending: _sending,
                        writingMessageId: _writingMessageId,
                        filing: _filing,
                        flow: _anecMode ? _flow() : null,
                        flowError: _flowError,
                        students: _students,
                        matches: _studentMatches,
                        studentQ: _studentQ,
                        onQueryChanged: () => setState(() {}),
                        sectionNames: _sectionNames,
                        classesFor: _classesFor,
                        optionsPending: _optionsPending,
                        optionsError: _optionsError,
                        onOptionsRetry: () {
                          setState(() {
                            _optionsPending = true;
                            _optionsError = null;
                          });
                          _loadOptions();
                        },
                        dateInput: _dateInput,
                        timeInput: _timeInput,
                        onStudentPick: _handleStudentPick,
                        onClassPick: _handleClassPick,
                        onCategoryPick: _handleCategoryPick,
                        onTierPick: _handleTierPick,
                        onDateChanged: (v) => setState(() => _dateInput = v),
                        onTimeParts: _setTimeParts,
                        onDatetimeConfirm: _handleDatetimeConfirm,
                        onFileRequest: () =>
                            setState(() => _confirmFiling = true),
                        onEditStep: _resetToStep,
                        scroll: _scroll,
                      ),
              ),
              if (active != null && active.filed)
                _EndedBar(onNew: _startAnecdotalChat)
              else if (active != null)
                _Composer(
                  draft: _draft,
                  active: active,
                  anecMode: _anecMode,
                  sending: _sending,
                  filing: _filing,
                  flow: _anecMode ? _flow() : null,
                  canFile: _anecMode ? _canFile(_flow()) : false,
                  onSend: _handleSend,
                  onChanged: (_) => setState(() {}),
                ),
            ],
          ),
          if (active == null)
            Positioned(
              right: 16,
              bottom: 0,
              child: FloatingAdd(
                child: FloatingActionButton(
                  tooltip: 'New anecdotal chat',
                  onPressed: _startAnecdotalChat,
                  child: const Icon(Icons.add),
                ),
              ),
            ),
          if (_filing)
            _FilingOverlay(progress: _fileProgress, stage: _fileStage),
          if (_confirmFiling && active != null && _anecMode)
            _ConfirmSheet(
              flow: _flow(),
              onKeep: () => setState(() => _confirmFiling = false),
              onFile: _fileRecord,
            ),
        ],
      ),
    );
  }

  Widget _frame(Widget body) {
    if (!_dedicated) return body;
    final active = _active;
    return PopScope(
      canPop: !_filing,
      onPopInvokedWithResult: (didPop, _) {
        if (!didPop) return;
        _cancelReply();
        _discardPending();
      },
      child: Scaffold(
        resizeToAvoidBottomInset: true,
        appBar: _ChatHeader(
          subtitle: 'Anecdotal Record Assistant',
          onBack: _backToWelcome,
          onDelete: active == null ? null : () => _askDelete(active),
          onEdit: _openEditSheet,
          canEdit:
              active != null &&
              !_sending &&
              !_filing &&
              !active.filed &&
              _flow().studentId.isNotEmpty,
          busy: _filing,
        ),
        body: SafeArea(top: false, child: body),
      ),
    );
  }

  Future<void> _openHistory(String type) async {
    _cancelReply();
    await context.push<void>(
      '/adviser/bama/history?type=$type',
      extra: {
        'type': type,
        'conversations': _convos,
        'onResume': (String id) async {
          if (mounted) await _openConversation(id);
        },
        'onDelete': (BamaConversation c) => _askDelete(c),
      },
    );
    if (mounted) {
      _hydrate();
      setState(() => _activeId = null);
    }
  }

  void _openEditSheet() {
    if (_sending || _filing) return;
    final active = _active;
    if (active == null || active.filed || active.type != 'anecdotal') return;
    final f = _flow();
    final student = _studentById(f.studentId);
    final cls = _selectedClass(f);
    final steps = <Map<String, String>>[];
    if (f.studentId.isNotEmpty) {
      steps.add({
        'step': 'student',
        'label': 'Student',
        'value': student?['name']?.toString() ?? f.studentId,
      });
    }
    if (f.classKey.isNotEmpty) {
      steps.add({
        'step': 'class',
        'label': 'Class',
        'value': cls == null
            ? f.classKey
            : '${cls['subjectName']} · ${cls['sectionName']}',
      });
    }
    if (f.category != null) {
      steps.add({
        'step': 'category',
        'label': 'Category',
        'value': anecdotalCategoryLabels[f.category] ?? f.category!,
      });
    }
    if (f.tier != null) {
      steps.add({
        'step': 'tier',
        'label': 'Confidentiality',
        'value': anecdotalTierLabels[f.tier] ?? f.tier!,
      });
    }
    if (f.observationDate != null) {
      steps.add({
        'step': 'datetime',
        'label': 'When',
        'value': f.observationTime.length >= 5
            ? '${f.observationDate} at ${f.observationTime}'
            : '${f.observationDate}',
      });
    }
    showModalBottomSheet(
      context: context,
      showDragHandle: true,
      shape: const RoundedRectangleBorder(
        borderRadius: BorderRadius.vertical(top: Radius.circular(6)),
      ),
      builder: (ctx) => Padding(
        padding: const EdgeInsets.all(16),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            const Text(
              'Change an answer',
              style: TextStyle(fontSize: 15, fontWeight: FontWeight.w600),
            ),
            const SizedBox(height: 4),
            Text(
              'Jump back to a step — everything after it is asked again.',
              style: Theme.of(ctx).textTheme.bodySmall,
            ),
            const SizedBox(height: 8),
            if (steps.isEmpty)
              const ZEmpty(
                compact: true,
                icon: Icons.edit_outlined,
                title: 'Nothing to change yet.',
              ),
            for (final s in steps)
              ListTile(
                dense: true,
                contentPadding: EdgeInsets.zero,
                title: Text(
                  s['label']!,
                  style: const TextStyle(
                    fontSize: 13,
                    fontWeight: FontWeight.w600,
                  ),
                ),
                subtitle: Text(
                  s['value']!,
                  style: Theme.of(ctx).textTheme.bodySmall,
                ),
                trailing: const Icon(Icons.edit_outlined, size: 18),
                onTap: () {
                  Navigator.pop(ctx);
                  _resetToStep(s['step']!);
                },
              ),
          ],
        ),
      ),
    );
  }

  void _askDelete(BamaConversation target) {
    showModalBottomSheet(
      context: context,
      showDragHandle: true,
      shape: const RoundedRectangleBorder(
        borderRadius: BorderRadius.vertical(top: Radius.circular(6)),
      ),
      builder: (ctx) => Padding(
        padding: const EdgeInsets.all(16),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            const Text(
              'Delete this chat?',
              style: TextStyle(fontSize: 15, fontWeight: FontWeight.w600),
            ),
            const SizedBox(height: 4),
            Text(
              '“${target.title}” will be permanently removed. This cannot be undone.',
              style: Theme.of(ctx).textTheme.bodySmall,
            ),
            const SizedBox(height: 12),
            Row(
              children: [
                Expanded(
                  child: OutlinedButton(
                    onPressed: () => Navigator.pop(ctx),
                    child: const Text('Cancel'),
                  ),
                ),
                const SizedBox(width: 8),
                Expanded(
                  child: FilledButton(
                    style: FilledButton.styleFrom(
                      backgroundColor: ZTokens.destructiveRed,
                      foregroundColor: Colors.white,
                    ),
                    onPressed: () {
                      Navigator.pop(ctx);
                      _confirmDelete(target);
                    },
                    child: const Text('Delete'),
                  ),
                ),
              ],
            ),
          ],
        ),
      ),
    );
  }
}

// --- in-chat header (message-style) ---

class _ChatHeader extends StatelessWidget implements PreferredSizeWidget {
  final String subtitle;
  final VoidCallback onBack;
  final VoidCallback? onDelete;
  final VoidCallback onEdit;
  final bool canEdit;
  final bool busy;
  const _ChatHeader({
    required this.subtitle,
    required this.onBack,
    required this.onDelete,
    required this.onEdit,
    required this.canEdit,
    required this.busy,
  });

  @override
  Size get preferredSize => const Size.fromHeight(73);

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final canPop = GoRouter.of(context).canPop();
    return AppBar(
      toolbarHeight: 72,
      backgroundColor: zCard(context),
      foregroundColor: zInk(context),
      surfaceTintColor: Colors.transparent,
      elevation: 0,
      scrolledUnderElevation: 0,
      leading: ZBackButton(
        icon: Icon(canPop ? Icons.chevron_left : Icons.close, size: 20),
        tooltip: canPop ? 'Back' : 'Close',
        onPressed: busy ? null : onBack,
      ),
      title: Row(
        children: [
          Stack(
            clipBehavior: Clip.none,
            children: [
              const BamaMascot(size: 38),
              Positioned(
                right: -1,
                bottom: -1,
                child: Container(
                  width: 12,
                  height: 12,
                  decoration: BoxDecoration(
                    color: const Color(0xFF22C55E),
                    shape: BoxShape.circle,
                    border: Border.all(color: zCard(context), width: 2),
                  ),
                ),
              ),
            ],
          ),
          const SizedBox(width: 10),
          Expanded(
            child: Column(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  'Bama',
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: TextStyle(
                    fontSize: 15,
                    fontWeight: FontWeight.w700,
                    color: zInk(context),
                  ),
                ),
                Text(
                  subtitle,
                  maxLines: 2,
                  overflow: TextOverflow.ellipsis,
                  style: theme.textTheme.bodySmall?.copyWith(
                    color: zMutedInk(context),
                  ),
                ),
              ],
            ),
          ),
        ],
      ),
      bottom: PreferredSize(
        preferredSize: const Size.fromHeight(1),
        child: Divider(height: 1, color: zLine(context)),
      ),
      actions: [
        if (onDelete != null)
          PopupMenuButton<String>(
            enabled: !busy,
            tooltip: 'Conversation actions',
            icon: const Icon(Icons.more_vert, size: 20),
            onSelected: (v) {
              if (v == 'edit') onEdit();
              if (v == 'delete') onDelete?.call();
            },
            itemBuilder: (_) => [
              if (canEdit)
                const PopupMenuItem(
                  value: 'edit',
                  child: Text('Change answer', style: TextStyle(fontSize: 13)),
                ),
              const PopupMenuItem(
                value: 'delete',
                child: Text('Delete chat', style: TextStyle(fontSize: 13)),
              ),
            ],
          ),
      ],
    );
  }
}

// --- welcome ---

class _Welcome extends StatelessWidget {
  final VoidCallback onStartAnecdotal;
  final List<BamaConversation> conversations;
  final ValueChanged<String> onResume;
  final ValueChanged<BamaConversation> onDelete;
  final ValueChanged<String> onSeeAll;
  const _Welcome({
    required this.onStartAnecdotal,
    required this.conversations,
    required this.onResume,
    required this.onDelete,
    required this.onSeeAll,
  });

  List<BamaConversation> _ofType(String type) => [
    for (final c in conversations)
      if (c.type == type) c,
  ];

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    return ListView(
      padding: const EdgeInsets.fromLTRB(16, 28, 16, 170),
      children: [
        const Center(child: BamaMascot(size: 92)),
        const SizedBox(height: 14),
        Center(
          child: Text(
            'Chat with Bama',
            style: TextStyle(
              fontSize: 20,
              fontWeight: FontWeight.w700,
              color: zInk(context),
            ),
          ),
        ),
        const SizedBox(height: 2),
        Center(
          child: Text(
            'Anecdotal Record Assistant',
            style: theme.textTheme.bodySmall?.copyWith(
              color: zMutedInk(context),
            ),
          ),
        ),
        const SizedBox(height: 6),
        Center(
          child: SizedBox(
            width: 340,
            child: Text(
              'File anecdotal records by chatting — Bama walks you through the student, class, details, and review, then files the record.',
              textAlign: TextAlign.center,
              style: theme.textTheme.bodySmall?.copyWith(
                color: zMutedInk(context),
              ),
            ),
          ),
        ),
        const SizedBox(height: 20),
        _EntryCard(
          title: 'Anecdotal record',
          subtitle: 'Write an incident report',
          onTap: onStartAnecdotal,
        ),
        const SizedBox(height: 22),
        _LogSection(
          title: 'Anecdotal logs',
          emptyText: 'No anecdotal chats yet.',
          items: _ofType('anecdotal'),
          onResume: onResume,
          onDelete: onDelete,
          onSeeAll: () => onSeeAll('anecdotal'),
        ),
      ],
    );
  }
}

class _EntryCard extends StatelessWidget {
  final String title;
  final String subtitle;
  final VoidCallback onTap;
  const _EntryCard({
    required this.title,
    required this.subtitle,
    required this.onTap,
  });

  @override
  Widget build(BuildContext context) => Material(
    color: zCard(context),
    borderRadius: BorderRadius.circular(16),
    child: InkWell(
      borderRadius: BorderRadius.circular(16),
      onTap: onTap,
      child: Ink(
        decoration: BoxDecoration(
          color: zCard(context),
          borderRadius: BorderRadius.circular(16),
          border: Border.all(color: zLine(context)),
        ),
        child: Padding(
          padding: const EdgeInsets.all(12),
          child: Row(
            children: [
              Container(
                width: 44,
                height: 44,
                decoration: BoxDecoration(
                  color: _chatBlue.withValues(alpha: 0.12),
                  borderRadius: BorderRadius.circular(14),
                ),
                child: const Icon(
                  Icons.edit_note_rounded,
                  size: 22,
                  color: _chatBlue,
                ),
              ),
              const SizedBox(width: 12),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      title,
                      style: TextStyle(
                        fontSize: 14,
                        fontWeight: FontWeight.w700,
                        color: zInk(context),
                      ),
                    ),
                    const SizedBox(height: 2),
                    Text(
                      subtitle,
                      style: TextStyle(fontSize: 12, color: zMutedInk(context)),
                    ),
                  ],
                ),
              ),
              Icon(Icons.chevron_right, size: 20, color: zMutedInk(context)),
            ],
          ),
        ),
      ),
    ),
  );
}

class _LogSection extends StatelessWidget {
  final String title;
  final String emptyText;
  final List<BamaConversation> items;
  final ValueChanged<String> onResume;
  final ValueChanged<BamaConversation> onDelete;
  final VoidCallback onSeeAll;
  const _LogSection({
    required this.title,
    required this.emptyText,
    required this.items,
    required this.onResume,
    required this.onDelete,
    required this.onSeeAll,
  });

  @override
  Widget build(BuildContext context) {
    final recent = items.take(3).toList();
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Padding(
          padding: const EdgeInsets.only(left: 4, bottom: 8),
          child: Row(
            children: [
              Expanded(
                child: Text(
                  title,
                  style: TextStyle(
                    fontSize: 12,
                    fontWeight: FontWeight.w700,
                    letterSpacing: 0.2,
                    color: zMutedInk(context),
                  ),
                ),
              ),
              if (items.isNotEmpty)
                TextButton(
                  style: TextButton.styleFrom(
                    visualDensity: VisualDensity.compact,
                    padding: const EdgeInsets.symmetric(horizontal: 8),
                    foregroundColor: _chatBlue,
                  ),
                  onPressed: onSeeAll,
                  child: Text(
                    'See all (${items.length})',
                    style: const TextStyle(fontSize: 12),
                  ),
                ),
            ],
          ),
        ),
        if (recent.isEmpty)
          ZEmpty(
            compact: true,
            icon: Icons.chat_bubble_outline,
            title: emptyText,
          )
        else
          Container(
            decoration: BoxDecoration(
              color: zCard(context),
              borderRadius: BorderRadius.circular(16),
              border: Border.all(color: zLine(context)),
            ),
            clipBehavior: Clip.antiAlias,
            child: Column(
              children: [
                for (var i = 0; i < recent.length; i++) ...[
                  if (i > 0)
                    Divider(
                      height: 1,
                      color: zLine(context),
                      indent: 70,
                      endIndent: 12,
                    ),
                  BamaLogTile(
                    conversation: recent[i],
                    onTap: () => onResume(recent[i].id),
                    onDelete: () => onDelete(recent[i]),
                  ),
                ],
              ],
            ),
          ),
      ],
    );
  }
}

// --- thread ---

class _ThreadView extends StatelessWidget {
  final BamaConversation active;
  final bool sending;
  final int? writingMessageId;
  final bool filing;
  final FlowSnapshot? flow;
  final String? flowError;
  final List<Map<String, dynamic>> students;
  final List<Map<String, dynamic>> matches;
  final TextEditingController studentQ;
  final VoidCallback onQueryChanged;
  final Map<String, String> sectionNames;
  final List<Map<String, dynamic>> Function(String?) classesFor;
  final bool optionsPending;
  final String? optionsError;
  final VoidCallback onOptionsRetry;
  final String dateInput;
  final String timeInput;
  final ValueChanged<String> onStudentPick;
  final ValueChanged<String> onClassPick;
  final ValueChanged<String> onCategoryPick;
  final ValueChanged<String> onTierPick;
  final ValueChanged<String> onDateChanged;
  final void Function(String?, String?, String?) onTimeParts;
  final VoidCallback onDatetimeConfirm;
  final VoidCallback onFileRequest;
  final ValueChanged<String> onEditStep;
  final ScrollController scroll;
  const _ThreadView({
    super.key,
    required this.active,
    required this.sending,
    required this.writingMessageId,
    required this.filing,
    required this.flow,
    required this.flowError,
    required this.students,
    required this.matches,
    required this.studentQ,
    required this.onQueryChanged,
    required this.sectionNames,
    required this.classesFor,
    required this.optionsPending,
    required this.optionsError,
    required this.onOptionsRetry,
    required this.dateInput,
    required this.timeInput,
    required this.onStudentPick,
    required this.onClassPick,
    required this.onCategoryPick,
    required this.onTierPick,
    required this.onDateChanged,
    required this.onTimeParts,
    required this.onDatetimeConfirm,
    required this.onFileRequest,
    required this.onEditStep,
    required this.scroll,
  });

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final f = flow;
    final anecOpen = active.type == 'anecdotal' && !active.filed && f != null;
    final messages = active.messages;
    final canvas = Color.alphaBlend(
      _chatBlue.withValues(
        alpha: theme.brightness == Brightness.dark ? 0.025 : 0.035,
      ),
      theme.colorScheme.surface,
    );
    return ColoredBox(
      color: canvas,
      child: LayoutBuilder(
        builder: (context, constraints) => ListView(
          controller: scroll,
          reverse: true,
          padding: const EdgeInsets.fromLTRB(12, 12, 12, 8),
          children: [
            ConstrainedBox(
              constraints: BoxConstraints(
                minHeight: (constraints.maxHeight - 20).clamp(
                  0.0,
                  double.infinity,
                ),
              ),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  for (var i = 0; i < messages.length; i++)
                    if (messages[i].id != writingMessageId) ...[
                      if (!_sameChatDay(i - 1, i))
                        _DayDivider(at: messages[i].at),
                      _Bubble(
                        message: messages[i],
                        firstInGroup: !_continuesGroup(i - 1, i),
                        lastInGroup: !_continuesGroup(i, i + 1),
                      ),
                    ],
                  if (sending || filing) const BamaWritingIndicator(),
                  if (anecOpen && !sending && !filing) ...[
                    const SizedBox(height: 4),
                    if (f.studentId.isEmpty)
                      _StudentPicker(
                        pending: optionsPending,
                        onQueryChanged: onQueryChanged,
                        loadError: optionsError,
                        onRetry: onOptionsRetry,
                        matches: matches,
                        total: students.length,
                        query: studentQ,
                        sectionNames: sectionNames,
                        onPick: onStudentPick,
                      )
                    else if (f.classKey.isEmpty)
                      _ClassPicker(
                        classes: classesFor(_studentSection(f)),
                        onPick: onClassPick,
                      )
                    else if (f.category == null)
                      _CategoryPicker(onPick: onCategoryPick)
                    else if (f.tier == null)
                      _TierPicker(onPick: onTierPick)
                    else if (f.observationDate == null)
                      _DatetimeCard(
                        dateInput: dateInput,
                        timeInput: timeInput,
                        onDateChanged: onDateChanged,
                        onTimeParts: onTimeParts,
                        onConfirm: onDatetimeConfirm,
                      )
                    else if (f.previewShown && f.textQuestion == null)
                      _PreviewCard(
                        flow: f,
                        sectionNames: sectionNames,
                        students: students,
                        onFile: onFileRequest,
                        filing: filing,
                        onEditStep: onEditStep,
                      ),
                  ],
                  if (flowError != null)
                    Padding(
                      padding: const EdgeInsets.only(top: 4),
                      child: Text(
                        flowError!,
                        style: TextStyle(
                          color: theme.colorScheme.error,
                          fontSize: 13,
                        ),
                      ),
                    ),
                ],
              ),
            ),
          ],
        ),
      ),
    );
  }

  bool _sameChatDay(int a, int b) {
    if (a < 0 || b >= active.messages.length) return false;
    return _sameDay(active.messages[a].at, active.messages[b].at);
  }

  /// True when message [j] visually continues the group ending at [i].
  bool _continuesGroup(int i, int j) {
    if (i < 0 || j >= active.messages.length) return false;
    final previous = active.messages[i];
    final next = active.messages[j];
    return previous.fromUser == next.fromUser &&
        _sameDay(previous.at, next.at) &&
        next.at - previous.at <= _groupWindow.inMilliseconds;
  }

  String? _studentSection(FlowSnapshot f) {
    for (final s in students) {
      if (s['id']?.toString() == f.studentId) return s['sectionId']?.toString();
    }
    return null;
  }
}

bool _sameDay(int a, int b) {
  final left = DateTime.fromMillisecondsSinceEpoch(a);
  final right = DateTime.fromMillisecondsSinceEpoch(b);
  return left.year == right.year &&
      left.month == right.month &&
      left.day == right.day;
}

String _clock(int at) =>
    DateFormat('h:mm a').format(DateTime.fromMillisecondsSinceEpoch(at));

class _DayDivider extends StatelessWidget {
  final int at;
  const _DayDivider({required this.at});

  @override
  Widget build(BuildContext context) {
    final date = DateTime.fromMillisecondsSinceEpoch(at);
    final now = DateTime.now();
    final days = DateTime(
      now.year,
      now.month,
      now.day,
    ).difference(DateTime(date.year, date.month, date.day)).inDays;
    final label = days == 0
        ? 'Today'
        : days == 1
        ? 'Yesterday'
        : DateFormat('EEEE, MMM d').format(date);
    return Padding(
      padding: const EdgeInsets.symmetric(vertical: 10),
      child: Center(
        child: Container(
          padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 4),
          decoration: BoxDecoration(
            color: zSoft(context),
            borderRadius: BorderRadius.circular(999),
            border: Border.all(color: zLine(context)),
          ),
          child: Text(
            label,
            style: TextStyle(
              fontSize: 11,
              fontWeight: FontWeight.w600,
              color: zMutedInk(context),
            ),
          ),
        ),
      ),
    );
  }
}

class _Bubble extends StatelessWidget {
  final BamaMessage message;
  final bool firstInGroup;
  final bool lastInGroup;
  const _Bubble({
    required this.message,
    required this.firstInGroup,
    required this.lastInGroup,
  });

  @override
  Widget build(BuildContext context) {
    final user = message.fromUser;
    const radius = Radius.circular(18);
    final tail = Radius.circular(lastInGroup ? 4 : 18);
    final bubble = Container(
      constraints: BoxConstraints(
        maxWidth: (MediaQuery.sizeOf(context).width - 104).clamp(160.0, 520.0),
      ),
      padding: const EdgeInsets.fromLTRB(14, 9, 14, 9),
      decoration: BoxDecoration(
        color: user ? _chatBlue : zSoft(context),
        borderRadius: BorderRadius.only(
          topLeft: radius,
          topRight: radius,
          bottomLeft: user ? radius : tail,
          bottomRight: user ? tail : radius,
        ),
        border: user ? null : Border.all(color: zLine(context)),
      ),
      child: Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text(
            message.text,
            style: TextStyle(
              fontSize: 14,
              height: 1.45,
              color: user ? Colors.white : zInk(context),
            ),
          ),
          if (message.preview != null)
            _InlinePreview(preview: message.preview!, onAccent: user),
          if (message.detail != null) _FiledTag(onAccent: user),
        ],
      ),
    );
    final row = Row(
      mainAxisAlignment: user ? MainAxisAlignment.end : MainAxisAlignment.start,
      crossAxisAlignment: CrossAxisAlignment.end,
      children: [
        if (!user) ...[
          SizedBox(
            width: 28,
            height: 28,
            child: lastInGroup ? const BamaMascot(size: 28) : null,
          ),
          const SizedBox(width: 8),
        ],
        Flexible(child: bubble),
      ],
    );
    return Padding(
      padding: EdgeInsets.only(
        top: firstInGroup ? 8 : 0,
        bottom: lastInGroup ? 4 : 0,
      ),
      child: Column(
        crossAxisAlignment: user
            ? CrossAxisAlignment.end
            : CrossAxisAlignment.start,
        children: [
          row,
          if (lastInGroup)
            Padding(
              padding: EdgeInsets.only(
                top: 3,
                left: user ? 0 : 36,
                right: user ? 2 : 0,
              ),
              child: Text(
                _clock(message.at),
                style: TextStyle(
                  fontSize: 10,
                  color: zMutedInk(context),
                  fontFeatures: const [FontFeature.tabularFigures()],
                ),
              ),
            ),
        ],
      ),
    );
  }
}

class _InlinePreview extends StatelessWidget {
  final Map<String, dynamic> preview;
  final bool onAccent;
  const _InlinePreview({required this.preview, required this.onAccent});

  @override
  Widget build(BuildContext context) {
    final labelInk = onAccent ? Colors.white70 : zMutedInk(context);
    final valueInk = onAccent ? Colors.white : zInk(context);
    Widget row(String label, String value) => Padding(
      padding: const EdgeInsets.symmetric(vertical: 2),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          SizedBox(
            width: 68,
            child: Text(
              label,
              style: TextStyle(
                fontSize: 11,
                fontWeight: FontWeight.w600,
                color: labelInk,
              ),
            ),
          ),
          Expanded(
            child: Text(value, style: TextStyle(fontSize: 12, color: valueInk)),
          ),
        ],
      ),
    );
    return Container(
      margin: const EdgeInsets.only(top: 8),
      padding: const EdgeInsets.all(10),
      decoration: BoxDecoration(
        color: onAccent ? Colors.white.withValues(alpha: 0.14) : zCard(context),
        borderRadius: BorderRadius.circular(10),
        border: Border.all(color: onAccent ? Colors.white24 : zLine(context)),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          row('Student', '${preview['studentName']} · ${preview['lrn']}'),
          row('Section', '${preview['section']}'),
          row('Category', '${preview['category']}'),
          row('Observed', '${preview['observationDateTime']}'),
        ],
      ),
    );
  }
}

class _FiledTag extends StatelessWidget {
  final bool onAccent;
  const _FiledTag({required this.onAccent});

  @override
  Widget build(BuildContext context) {
    final ink = onAccent ? Colors.white : zSuccessText(Theme.of(context));
    return Padding(
      padding: const EdgeInsets.only(top: 8),
      child: Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          Icon(Icons.check_circle_rounded, size: 14, color: ink),
          const SizedBox(width: 4),
          Text(
            'Record filed',
            style: TextStyle(
              fontSize: 11,
              fontWeight: FontWeight.w700,
              color: ink,
            ),
          ),
        ],
      ),
    );
  }
}

class _ClassPicker extends StatelessWidget {
  final List<Map<String, dynamic>> classes;
  final ValueChanged<String> onPick;
  const _ClassPicker({required this.classes, required this.onPick});

  @override
  Widget build(BuildContext context) {
    final muted = zMutedInk(context);
    Widget row(Map<String, dynamic> c) {
      final subject = (c['subjectName'] ?? 'Class').toString();
      final section = (c['sectionName'] ?? '').toString();
      final term = c['termNumber'];
      final meta = [
        if (section.isNotEmpty) section,
        if (term != null) 'Term $term',
      ].join(' · ');
      final key = '${c['subjectId']}|${c['sectionId']}|${c['termId']}';
      return InkWell(
        onTap: () => onPick(key),
        child: Padding(
          padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 8),
          child: Row(
            children: [
              ZIdentityTile(
                name: subject,
                seed: '${c['subjectId']}|${c['sectionId']}',
                size: 34,
              ),
              const SizedBox(width: 10),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      subject,
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: TextStyle(
                        fontSize: 13,
                        fontWeight: FontWeight.w600,
                        color: zInk(context),
                      ),
                    ),
                    if (meta.isNotEmpty) ...[
                      const SizedBox(height: 1),
                      Text(
                        meta,
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: TextStyle(fontSize: 11, color: muted),
                      ),
                    ],
                  ],
                ),
              ),
              const SizedBox(width: 6),
              Icon(Icons.chevron_right_rounded, size: 18, color: muted),
            ],
          ),
        ),
      );
    }

    return Container(
      margin: const EdgeInsets.only(bottom: 8),
      decoration: BoxDecoration(
        color: zCard(context),
        borderRadius: BorderRadius.circular(16),
        border: Border.all(color: zLine(context)),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Padding(
            padding: const EdgeInsets.fromLTRB(12, 12, 12, 10),
            child: Row(
              children: [
                Container(
                  width: 38,
                  height: 38,
                  decoration: BoxDecoration(
                    color: _chatBlue.withValues(alpha: 0.12),
                    borderRadius: BorderRadius.circular(12),
                  ),
                  child: const Icon(
                    Icons.menu_book_rounded,
                    size: 20,
                    color: _chatBlue,
                  ),
                ),
                const SizedBox(width: 10),
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(
                        'Which class is this report for?',
                        style: TextStyle(
                          fontSize: 14,
                          fontWeight: FontWeight.w700,
                          color: zInk(context),
                        ),
                      ),
                      const SizedBox(height: 1),
                      Text(
                        'Pick the class where it happened.',
                        style: TextStyle(fontSize: 12, color: muted),
                      ),
                    ],
                  ),
                ),
              ],
            ),
          ),
          if (classes.isEmpty)
            Padding(
              padding: const EdgeInsets.fromLTRB(12, 0, 12, 12),
              child: Text(
                'No classes found for this student’s section.',
                style: TextStyle(fontSize: 12, color: muted),
              ),
            )
          else
            Padding(
              padding: const EdgeInsets.fromLTRB(12, 0, 12, 12),
              child: Container(
                constraints: const BoxConstraints(maxHeight: 300),
                decoration: BoxDecoration(
                  borderRadius: BorderRadius.circular(12),
                  border: Border.all(color: zLine(context)),
                ),
                clipBehavior: Clip.antiAlias,
                child: ListView.separated(
                  shrinkWrap: true,
                  padding: EdgeInsets.zero,
                  itemCount: classes.length,
                  separatorBuilder: (context, _) =>
                      Divider(height: 1, color: zLine(context), indent: 54),
                  itemBuilder: (context, i) => row(classes[i]),
                ),
              ),
            ),
        ],
      ),
    );
  }
}

class _CategoryPicker extends StatelessWidget {
  final ValueChanged<String> onPick;
  const _CategoryPicker({required this.onPick});

  static const _icons = {
    'behavioral': Icons.psychology_alt_rounded,
    'bullying': Icons.shield_rounded,
    'academic': Icons.school_rounded,
    'attendance': Icons.event_busy_rounded,
    'health': Icons.medical_services_rounded,
  };

  @override
  Widget build(BuildContext context) {
    final muted = zMutedInk(context);
    return Container(
      margin: const EdgeInsets.only(bottom: 8),
      decoration: BoxDecoration(
        color: zCard(context),
        borderRadius: BorderRadius.circular(16),
        border: Border.all(color: zLine(context)),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Padding(
            padding: const EdgeInsets.fromLTRB(12, 12, 12, 10),
            child: Row(
              children: [
                Container(
                  width: 38,
                  height: 38,
                  decoration: BoxDecoration(
                    color: _chatBlue.withValues(alpha: 0.12),
                    borderRadius: BorderRadius.circular(12),
                  ),
                  child: const Icon(
                    Icons.sell_rounded,
                    size: 20,
                    color: _chatBlue,
                  ),
                ),
                const SizedBox(width: 10),
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(
                        'What is the category for this report?',
                        style: TextStyle(
                          fontSize: 14,
                          fontWeight: FontWeight.w700,
                          color: zInk(context),
                        ),
                      ),
                      const SizedBox(height: 1),
                      Text(
                        'Choose the one that fits best.',
                        style: TextStyle(fontSize: 12, color: muted),
                      ),
                    ],
                  ),
                ),
              ],
            ),
          ),
          Padding(
            padding: const EdgeInsets.fromLTRB(12, 0, 12, 12),
            child: LayoutBuilder(
              builder: (context, constraints) {
                const gap = 8.0;
                final width = (constraints.maxWidth - gap) / 2;
                return Wrap(
                  spacing: gap,
                  runSpacing: gap,
                  children: [
                    for (final value in anecdotalCategories)
                      SizedBox(
                        width: width,
                        child: _CategoryTile(
                          value: value,
                          icon: _icons[value] ?? Icons.label_rounded,
                          onTap: () => onPick(value),
                        ),
                      ),
                  ],
                );
              },
            ),
          ),
        ],
      ),
    );
  }
}

class _CategoryTile extends StatelessWidget {
  final String value;
  final IconData icon;
  final VoidCallback onTap;
  const _CategoryTile({
    required this.value,
    required this.icon,
    required this.onTap,
  });

  @override
  Widget build(BuildContext context) {
    final accent = anecdotalCategoryColor(value);
    return Material(
      color: zWash(context, accent.withValues(alpha: 0.13)),
      borderRadius: BorderRadius.circular(12),
      child: InkWell(
        borderRadius: BorderRadius.circular(12),
        onTap: onTap,
        child: Container(
          padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 11),
          decoration: BoxDecoration(
            borderRadius: BorderRadius.circular(12),
            border: Border.all(color: zLine(context)),
          ),
          child: Row(
            children: [
              Icon(icon, size: 18, color: zLift(context, accent)),
              const SizedBox(width: 8),
              Expanded(
                child: Text(
                  anecdotalCategoryLabels[value]!,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: TextStyle(
                    fontSize: 13,
                    fontWeight: FontWeight.w600,
                    color: zInk(context),
                  ),
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}

class _TierPicker extends StatelessWidget {
  final ValueChanged<String> onPick;
  const _TierPicker({required this.onPick});

  static const _copy = {
    'restricted': (
      icon: Icons.lock_rounded,
      tone: StatusTone.blue,
      hint: 'Default handling for most records.',
    ),
    'confidential': (
      icon: Icons.shield_rounded,
      tone: StatusTone.amber,
      hint: 'Flag this record as sensitive.',
    ),
  };

  @override
  Widget build(BuildContext context) {
    final muted = zMutedInk(context);
    return Container(
      margin: const EdgeInsets.only(bottom: 8),
      decoration: BoxDecoration(
        color: zCard(context),
        borderRadius: BorderRadius.circular(16),
        border: Border.all(color: zLine(context)),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Padding(
            padding: const EdgeInsets.fromLTRB(12, 12, 12, 10),
            child: Row(
              children: [
                Container(
                  width: 38,
                  height: 38,
                  decoration: BoxDecoration(
                    color: _chatBlue.withValues(alpha: 0.12),
                    borderRadius: BorderRadius.circular(12),
                  ),
                  child: const Icon(
                    Icons.privacy_tip_rounded,
                    size: 20,
                    color: _chatBlue,
                  ),
                ),
                const SizedBox(width: 10),
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(
                        'What is the confidentiality tier?',
                        style: TextStyle(
                          fontSize: 14,
                          fontWeight: FontWeight.w700,
                          color: zInk(context),
                        ),
                      ),
                      const SizedBox(height: 1),
                      Text(
                        'This marks how sensitive the record is.',
                        style: TextStyle(fontSize: 12, color: muted),
                      ),
                    ],
                  ),
                ),
              ],
            ),
          ),
          Padding(
            padding: const EdgeInsets.fromLTRB(12, 0, 12, 12),
            child: Container(
              decoration: BoxDecoration(
                borderRadius: BorderRadius.circular(12),
                border: Border.all(color: zLine(context)),
              ),
              clipBehavior: Clip.antiAlias,
              child: Column(
                children: [
                  for (var i = 0; i < anecdotalTiers.length; i++) ...[
                    if (i > 0)
                      Divider(height: 1, color: zLine(context), indent: 54),
                    _TierTile(
                      value: anecdotalTiers[i],
                      onTap: () => onPick(anecdotalTiers[i]),
                    ),
                  ],
                ],
              ),
            ),
          ),
        ],
      ),
    );
  }
}

class _TierTile extends StatelessWidget {
  final String value;
  final VoidCallback onTap;
  const _TierTile({required this.value, required this.onTap});

  @override
  Widget build(BuildContext context) {
    final muted = zMutedInk(context);
    final copy = _TierPicker._copy[value];
    final colors = statusColors(
      copy?.tone ?? StatusTone.neutral,
      Theme.of(context),
    );
    return InkWell(
      onTap: onTap,
      child: Padding(
        padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 10),
        child: Row(
          children: [
            Container(
              width: 34,
              height: 34,
              decoration: BoxDecoration(
                color: colors.background,
                borderRadius: BorderRadius.circular(10),
              ),
              child: Icon(
                copy?.icon ?? Icons.lock_rounded,
                size: 18,
                color: colors.foreground,
              ),
            ),
            const SizedBox(width: 10),
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(
                    anecdotalTierLabels[value]!,
                    style: TextStyle(
                      fontSize: 13,
                      fontWeight: FontWeight.w600,
                      color: zInk(context),
                    ),
                  ),
                  const SizedBox(height: 1),
                  Text(
                    copy?.hint ?? '',
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: TextStyle(fontSize: 11, color: muted),
                  ),
                ],
              ),
            ),
            const SizedBox(width: 6),
            Icon(Icons.chevron_right_rounded, size: 18, color: muted),
          ],
        ),
      ),
    );
  }
}

class _StudentPicker extends StatelessWidget {
  final bool pending;
  final String? loadError;
  final VoidCallback onRetry;
  final List<Map<String, dynamic>> matches;
  final int total;
  final TextEditingController query;
  final VoidCallback onQueryChanged;
  final Map<String, String> sectionNames;
  final ValueChanged<String> onPick;
  const _StudentPicker({
    required this.pending,
    required this.loadError,
    required this.onRetry,
    required this.matches,
    required this.total,
    required this.query,
    required this.onQueryChanged,
    required this.sectionNames,
    required this.onPick,
  });

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final muted = zMutedInk(context);
    return Container(
      margin: const EdgeInsets.only(bottom: 8),
      decoration: BoxDecoration(
        color: zCard(context),
        borderRadius: BorderRadius.circular(16),
        border: Border.all(color: zLine(context)),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Padding(
            padding: const EdgeInsets.fromLTRB(12, 12, 12, 10),
            child: Row(
              children: [
                Container(
                  width: 38,
                  height: 38,
                  decoration: BoxDecoration(
                    color: _chatBlue.withValues(alpha: 0.12),
                    borderRadius: BorderRadius.circular(12),
                  ),
                  child: const Icon(
                    Icons.person_search_rounded,
                    size: 20,
                    color: _chatBlue,
                  ),
                ),
                const SizedBox(width: 10),
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(
                        'Pick a student',
                        style: TextStyle(
                          fontSize: 14,
                          fontWeight: FontWeight.w700,
                          color: zInk(context),
                        ),
                      ),
                      const SizedBox(height: 1),
                      Text(
                        'Search name, LRN, or section',
                        style: TextStyle(fontSize: 12, color: muted),
                      ),
                    ],
                  ),
                ),
              ],
            ),
          ),
          Padding(
            padding: const EdgeInsets.symmetric(horizontal: 12),
            child: Container(
              decoration: BoxDecoration(
                color: zSoft(context),
                borderRadius: BorderRadius.circular(999),
                border: Border.all(color: zLine(context)),
              ),
              child: TextField(
                controller: query,
                textInputAction: TextInputAction.search,
                style: TextStyle(fontSize: 14, color: zInk(context)),
                decoration: InputDecoration(
                  isDense: true,
                  hintText: 'Search name, LRN, or section…',
                  hintStyle: TextStyle(fontSize: 13, color: muted),
                  prefixIcon: Icon(
                    Icons.search_rounded,
                    size: 18,
                    color: muted,
                  ),
                  prefixIconConstraints: const BoxConstraints(
                    minWidth: 38,
                    minHeight: 38,
                  ),
                  suffixIcon: query.text.isEmpty
                      ? null
                      : Tooltip(
                          message: 'Clear search',
                          child: InkWell(
                            customBorder: const CircleBorder(),
                            onTap: () {
                              query.clear();
                              onQueryChanged();
                            },
                            child: Padding(
                              padding: const EdgeInsets.all(8),
                              child: Icon(
                                Icons.close_rounded,
                                size: 15,
                                color: muted,
                              ),
                            ),
                          ),
                        ),
                  suffixIconConstraints: const BoxConstraints(
                    minWidth: 36,
                    minHeight: 36,
                  ),
                  contentPadding: const EdgeInsets.symmetric(
                    horizontal: 6,
                    vertical: 11,
                  ),
                  border: InputBorder.none,
                  enabledBorder: InputBorder.none,
                  focusedBorder: InputBorder.none,
                ),
                onChanged: (_) => onQueryChanged(),
              ),
            ),
          ),
          if (pending)
            const Padding(
              padding: EdgeInsets.fromLTRB(12, 10, 12, 0),
              child: ScreenSkeleton(
                layout: SkeletonLayout.notifications,
                label: 'Loading students',
                section: true,
                count: 3,
              ),
            )
          else if (loadError != null)
            Padding(
              padding: const EdgeInsets.fromLTRB(12, 10, 12, 12),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(
                    loadError!,
                    style: TextStyle(
                      color: theme.colorScheme.error,
                      fontSize: 13,
                    ),
                  ),
                  const SizedBox(height: 8),
                  Row(
                    children: [
                      OutlinedButton.icon(
                        onPressed: onRetry,
                        icon: const Icon(Icons.refresh, size: 16),
                        label: const Text('Retry'),
                      ),
                    ],
                  ),
                ],
              ),
            )
          else if (matches.isEmpty)
            const Padding(
              padding: EdgeInsets.fromLTRB(12, 10, 12, 12),
              child: ZEmpty(
                compact: true,
                icon: Icons.search_off_rounded,
                title: 'No students match',
                subtitle: 'Try a different name, LRN, or section.',
              ),
            )
          else
            Padding(
              padding: const EdgeInsets.fromLTRB(12, 10, 12, 0),
              child: Container(
                constraints: const BoxConstraints(maxHeight: 260),
                decoration: BoxDecoration(
                  borderRadius: BorderRadius.circular(12),
                  border: Border.all(color: zLine(context)),
                ),
                clipBehavior: Clip.antiAlias,
                child: ListView.separated(
                  shrinkWrap: true,
                  padding: EdgeInsets.zero,
                  itemCount: matches.length,
                  separatorBuilder: (context, _) =>
                      Divider(height: 1, color: zLine(context), indent: 54),
                  itemBuilder: (context, i) {
                    final s = matches[i];
                    final name = (s['name'] ?? '').toString();
                    final section =
                        sectionNames[s['sectionId']?.toString()] ?? '';
                    final meta = section.isEmpty
                        ? '${s['lrn'] ?? ''}'
                        : '${s['lrn'] ?? ''} · $section';
                    return InkWell(
                      onTap: () => onPick(s['id'].toString()),
                      child: Padding(
                        padding: const EdgeInsets.symmetric(
                          horizontal: 10,
                          vertical: 8,
                        ),
                        child: Row(
                          children: [
                            ZIdentityTile(
                              name: name,
                              seed: (s['lrn']?.toString() ?? '').isEmpty
                                  ? s['id']?.toString()
                                  : s['lrn']?.toString(),
                              size: 34,
                            ),
                            const SizedBox(width: 10),
                            Expanded(
                              child: Column(
                                crossAxisAlignment: CrossAxisAlignment.start,
                                children: [
                                  Text(
                                    name,
                                    maxLines: 1,
                                    overflow: TextOverflow.ellipsis,
                                    style: TextStyle(
                                      fontSize: 13,
                                      fontWeight: FontWeight.w600,
                                      color: zInk(context),
                                    ),
                                  ),
                                  const SizedBox(height: 1),
                                  Text(
                                    meta,
                                    maxLines: 1,
                                    overflow: TextOverflow.ellipsis,
                                    style: TextStyle(
                                      fontSize: 11,
                                      color: muted,
                                      fontFeatures: const [
                                        FontFeature.tabularFigures(),
                                      ],
                                    ),
                                  ),
                                ],
                              ),
                            ),
                            const SizedBox(width: 6),
                            Icon(
                              Icons.chevron_right_rounded,
                              size: 18,
                              color: muted,
                            ),
                          ],
                        ),
                      ),
                    );
                  },
                ),
              ),
            ),
          if (!pending && matches.isNotEmpty && total > matches.length)
            Padding(
              padding: const EdgeInsets.fromLTRB(16, 8, 16, 12),
              child: Text(
                '${total - matches.length} more — refine your search.',
                style: TextStyle(fontSize: 11, color: muted),
              ),
            )
          else
            const SizedBox(height: 10),
        ],
      ),
    );
  }
}

class _DatetimeCard extends StatelessWidget {
  final String dateInput;
  final String timeInput;
  final ValueChanged<String> onDateChanged;
  final void Function(String?, String?, String?) onTimeParts;
  final VoidCallback onConfirm;
  const _DatetimeCard({
    required this.dateInput,
    required this.timeInput,
    required this.onDateChanged,
    required this.onTimeParts,
    required this.onConfirm,
  });

  @override
  Widget build(BuildContext context) {
    final muted = zMutedInk(context);
    final date = DateTime.tryParse(dateInput);
    final dateLabel = date == null
        ? 'Select the date'
        : DateFormat('EEE, MMM d, yyyy').format(date);
    final time = RegExp(r'^(\d{2}):(\d{2})$').firstMatch(timeInput);
    final timeLabel = time == null
        ? 'Optional'
        : DateFormat('h:mm a').format(
            DateTime(
              2000,
              1,
              1,
              int.parse(time.group(1)!),
              int.parse(time.group(2)!),
            ),
          );

    Future<void> pickDate() async {
      final today = DateTime.now();
      final first = DateTime(today.year - 1);
      var initial = date ?? today;
      if (initial.isBefore(first)) initial = first;
      if (initial.isAfter(today)) initial = today;
      final picked = await showDatePicker(
        context: context,
        firstDate: first,
        lastDate: today,
        initialDate: initial,
      );
      if (picked != null) {
        onDateChanged(picked.toIso8601String().split('T').first);
      }
    }

    Future<void> pickTime() async {
      final picked = await showTimePicker(
        context: context,
        initialTime: time == null
            ? const TimeOfDay(hour: 8, minute: 0)
            : TimeOfDay(
                hour: int.parse(time.group(1)!),
                minute: int.parse(time.group(2)!),
              ),
      );
      if (picked == null) return;
      final h12 = picked.hour % 12 == 0 ? 12 : picked.hour % 12;
      onTimeParts(
        h12.toString().padLeft(2, '0'),
        picked.minute.toString().padLeft(2, '0'),
        picked.hour < 12 ? 'AM' : 'PM',
      );
    }

    return Container(
      margin: const EdgeInsets.only(bottom: 8),
      decoration: BoxDecoration(
        color: zCard(context),
        borderRadius: BorderRadius.circular(16),
        border: Border.all(color: zLine(context)),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Padding(
            padding: const EdgeInsets.fromLTRB(12, 12, 12, 10),
            child: Row(
              children: [
                Container(
                  width: 38,
                  height: 38,
                  decoration: BoxDecoration(
                    color: _chatBlue.withValues(alpha: 0.12),
                    borderRadius: BorderRadius.circular(12),
                  ),
                  child: const Icon(
                    Icons.event_note_rounded,
                    size: 20,
                    color: _chatBlue,
                  ),
                ),
                const SizedBox(width: 10),
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(
                        'When did this happen?',
                        style: TextStyle(
                          fontSize: 14,
                          fontWeight: FontWeight.w700,
                          color: zInk(context),
                        ),
                      ),
                      const SizedBox(height: 1),
                      Text(
                        'Pick the date of the incident, and a time if you know it.',
                        style: TextStyle(fontSize: 12, color: muted),
                      ),
                    ],
                  ),
                ),
              ],
            ),
          ),
          Padding(
            padding: const EdgeInsets.fromLTRB(12, 0, 12, 10),
            child: Container(
              decoration: BoxDecoration(
                borderRadius: BorderRadius.circular(12),
                border: Border.all(color: zLine(context)),
              ),
              clipBehavior: Clip.antiAlias,
              child: Column(
                children: [
                  _WhenRow(
                    icon: Icons.calendar_month_rounded,
                    tone: StatusTone.blue,
                    label: 'Date',
                    value: dateLabel,
                    filled: date != null,
                    onTap: pickDate,
                  ),
                  Divider(height: 1, color: zLine(context), indent: 54),
                  _WhenRow(
                    icon: Icons.schedule_rounded,
                    tone: StatusTone.teal,
                    label: 'Time',
                    value: timeLabel,
                    filled: time != null,
                    onTap: pickTime,
                  ),
                ],
              ),
            ),
          ),
          Padding(
            padding: const EdgeInsets.fromLTRB(12, 0, 12, 12),
            child: FilledButton(
              style: FilledButton.styleFrom(
                backgroundColor: _chatBlue,
                foregroundColor: Colors.white,
                minimumSize: const Size.fromHeight(44),
              ),
              onPressed: dateInput.isEmpty ? null : onConfirm,
              child: const Text('Confirm date'),
            ),
          ),
        ],
      ),
    );
  }
}

class _WhenRow extends StatelessWidget {
  final IconData icon;
  final StatusTone tone;
  final String label;
  final String value;
  final bool filled;
  final VoidCallback onTap;
  const _WhenRow({
    required this.icon,
    required this.tone,
    required this.label,
    required this.value,
    required this.filled,
    required this.onTap,
  });

  @override
  Widget build(BuildContext context) {
    final muted = zMutedInk(context);
    final colors = statusColors(tone, Theme.of(context));
    return InkWell(
      onTap: onTap,
      child: Padding(
        padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 10),
        child: Row(
          children: [
            Container(
              width: 34,
              height: 34,
              decoration: BoxDecoration(
                color: colors.background,
                borderRadius: BorderRadius.circular(10),
              ),
              child: Icon(icon, size: 18, color: colors.foreground),
            ),
            const SizedBox(width: 10),
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(label, style: TextStyle(fontSize: 11, color: muted)),
                  const SizedBox(height: 1),
                  Text(
                    value,
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: TextStyle(
                      fontSize: 13,
                      fontWeight: FontWeight.w600,
                      color: filled ? zInk(context) : muted,
                      fontFeatures: const [FontFeature.tabularFigures()],
                    ),
                  ),
                ],
              ),
            ),
            const SizedBox(width: 6),
            Icon(Icons.chevron_right_rounded, size: 18, color: muted),
          ],
        ),
      ),
    );
  }
}

class _PreviewCard extends StatelessWidget {
  final FlowSnapshot flow;
  final Map<String, String> sectionNames;
  final List<Map<String, dynamic>> students;
  final VoidCallback onFile;
  final bool filing;
  final ValueChanged<String> onEditStep;
  const _PreviewCard({
    required this.flow,
    required this.sectionNames,
    required this.students,
    required this.onFile,
    required this.filing,
    required this.onEditStep,
  });

  @override
  Widget build(BuildContext context) {
    Map<String, dynamic>? student;
    for (final s in students) {
      if (s['id']?.toString() == flow.studentId) student = s;
    }
    final name = student?['name']?.toString() ?? '';
    final lrn = student?['lrn']?.toString() ?? '';
    final identitySeed = lrn.isNotEmpty
        ? lrn
        : (student == null ? null : student['id']?.toString());
    final section = sectionNames[student?['sectionId']?.toString()] ?? '—';
    final date = flow.observationDate == null
        ? null
        : DateTime.tryParse(flow.observationDate!);
    final time = RegExp(r'^(\d{2}):(\d{2})$').firstMatch(flow.observationTime);
    var obs = '';
    if (flow.observationDate != null) {
      obs = date == null
          ? flow.observationDate!
          : DateFormat('EEE, MMM d, y').format(date);
      if (time != null) {
        obs +=
            ' · ${DateFormat('h:mm a').format(DateTime(2000, 1, 1, int.parse(time.group(1)!), int.parse(time.group(2)!)))}';
      }
    }
    final identityMeta = [
      if (lrn.isNotEmpty) lrn,
      if (section.isNotEmpty) section,
    ].join(' · ');

    final muted = zMutedInk(context);

    Widget editButton(String step) => InkWell(
      borderRadius: BorderRadius.circular(8),
      onTap: () => onEditStep(step),
      child: Padding(
        padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 3),
        child: Row(
          mainAxisSize: MainAxisSize.min,
          children: [
            const Icon(Icons.edit_rounded, size: 12, color: _chatBlue),
            const SizedBox(width: 3),
            const Text(
              'Edit',
              style: TextStyle(
                fontSize: 12,
                fontWeight: FontWeight.w600,
                color: _chatBlue,
              ),
            ),
          ],
        ),
      ),
    );

    Widget row(String label, String value, {String? editStep}) => Padding(
      padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 8),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(label, style: TextStyle(fontSize: 11, color: muted)),
                const SizedBox(height: 1),
                Text(
                  value.isEmpty ? '—' : value,
                  style: TextStyle(
                    fontSize: 13,
                    height: 1.4,
                    color: zInk(context),
                  ),
                ),
              ],
            ),
          ),
          if (editStep != null)
            Padding(
              padding: const EdgeInsets.only(left: 8),
              child: editButton(editStep),
            ),
        ],
      ),
    );

    final rows = <Widget>[
      row(
        'Category',
        anecdotalCategoryLabels[flow.category] ?? '',
        editStep: 'category',
      ),
      row(
        'Confidentiality',
        anecdotalTierLabels[flow.tier] ?? '',
        editStep: 'tier',
      ),
      row('Observed', obs, editStep: 'datetime'),
      row('Location', flow.location.isEmpty ? 'Classroom' : flow.location),
      row('Incident', flow.incident),
      if (flow.notes.isNotEmpty) row('Notes', flow.notes),
      if (flow.classPerf.isNotEmpty) row('Class performance', flow.classPerf),
      if (flow.attendance.isNotEmpty) row('Attendance', flow.attendance),
    ];

    return Card(
      margin: const EdgeInsets.only(bottom: 8),
      elevation: 0,
      color: zCard(context),
      clipBehavior: Clip.antiAlias,
      shape: RoundedRectangleBorder(
        borderRadius: BorderRadius.circular(16),
        side: BorderSide(color: zLine(context)),
      ),
      child: Padding(
        padding: const EdgeInsets.all(14),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Row(
              children: [
                Container(
                  width: 38,
                  height: 38,
                  decoration: BoxDecoration(
                    color: _chatBlue.withValues(alpha: 0.12),
                    borderRadius: BorderRadius.circular(12),
                  ),
                  child: const Icon(
                    Icons.fact_check_rounded,
                    size: 20,
                    color: _chatBlue,
                  ),
                ),
                const SizedBox(width: 10),
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(
                        'Review the complete record before filing:',
                        style: TextStyle(
                          fontSize: 14,
                          fontWeight: FontWeight.w700,
                          color: zInk(context),
                        ),
                      ),
                      const SizedBox(height: 1),
                      Text(
                        'Tap Edit to change an answer.',
                        style: TextStyle(fontSize: 12, color: muted),
                      ),
                    ],
                  ),
                ),
              ],
            ),
            const SizedBox(height: 12),
            Container(
              padding: const EdgeInsets.all(10),
              decoration: BoxDecoration(
                color: zSoft(context),
                borderRadius: BorderRadius.circular(12),
                border: Border.all(color: zLine(context)),
              ),
              child: Row(
                children: [
                  ZIdentityTile(name: name, seed: identitySeed, size: 38),
                  const SizedBox(width: 10),
                  Expanded(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Text(
                          name,
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          style: TextStyle(
                            fontSize: 13,
                            fontWeight: FontWeight.w600,
                            color: zInk(context),
                          ),
                        ),
                        const SizedBox(height: 1),
                        Text(
                          identityMeta,
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          style: TextStyle(
                            fontSize: 11,
                            color: muted,
                            fontFeatures: const [FontFeature.tabularFigures()],
                          ),
                        ),
                      ],
                    ),
                  ),
                  const SizedBox(width: 6),
                  editButton('student'),
                ],
              ),
            ),
            const SizedBox(height: 10),
            Container(
              decoration: BoxDecoration(
                borderRadius: BorderRadius.circular(12),
                border: Border.all(color: zLine(context)),
              ),
              clipBehavior: Clip.antiAlias,
              child: Column(
                children: [
                  for (var i = 0; i < rows.length; i++) ...[
                    if (i > 0) Divider(height: 1, color: zLine(context)),
                    rows[i],
                  ],
                ],
              ),
            ),
            const SizedBox(height: 12),
            Text(
              'Filing creates the anecdotal record and autofills GCForm-01.',
              style: TextStyle(fontSize: 11, color: muted),
            ),
            const SizedBox(height: 8),
            FilledButton(
              style: FilledButton.styleFrom(
                backgroundColor: _chatBlue,
                foregroundColor: Colors.white,
              ),
              onPressed: filing ? null : onFile,
              child: Text(filing ? 'Filing…' : 'File record'),
            ),
          ],
        ),
      ),
    );
  }
}

// --- composer ---

class _Composer extends StatelessWidget {
  final TextEditingController draft;
  final BamaConversation active;
  final bool anecMode;
  final bool sending;
  final bool filing;
  final FlowSnapshot? flow;
  final bool canFile;
  final VoidCallback onSend;
  final ValueChanged<String> onChanged;
  const _Composer({
    required this.draft,
    required this.active,
    required this.anecMode,
    required this.sending,
    required this.filing,
    required this.flow,
    required this.canFile,
    required this.onSend,
    required this.onChanged,
  });

  @override
  Widget build(BuildContext context) {
    final f = flow;
    final bool disabled =
        sending || filing || (anecMode && f?.textQuestion == null);
    final String placeholder;
    if (anecMode) {
      final q = f?.textQuestion;
      if (q != null) {
        placeholder = textQuestionPlaceholders[q]!;
      } else if (f != null && f.studentId.isNotEmpty) {
        placeholder = 'Answer the questions above — typing unlocks at each description step';
      } else {
        placeholder = 'Pick a student to begin';
      }
    } else {
      placeholder = 'Type your answer…';
    }
    final bool sendDisabled;
    if (sending || filing) {
      sendDisabled = true;
    } else if (anecMode) {
      sendDisabled = f?.textQuestion != null
          ? draft.text.trim().isEmpty || (f?.studentId.isEmpty ?? true)
          : !canFile;
    } else {
      sendDisabled = draft.text.trim().isEmpty;
    }
    final String sendLabel = (anecMode && f?.textQuestion == null)
        ? 'File record'
        : 'Send message';
    final Color sendInk = sendDisabled ? zMutedInk(context) : Colors.white;
    return Container(
      padding: const EdgeInsets.fromLTRB(12, 8, 12, 10),
      decoration: BoxDecoration(
        color: zCard(context),
        border: Border(top: BorderSide(color: zLine(context))),
      ),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.end,
        children: [
          Expanded(
            child: Container(
              decoration: BoxDecoration(
                color: zSoft(context),
                borderRadius: BorderRadius.circular(24),
                border: Border.all(color: zLine(context)),
              ),
              child: TextField(
                controller: draft,
                enabled: !disabled,
                style: TextStyle(fontSize: 14, color: zInk(context)),
                decoration: InputDecoration(
                  hintText: placeholder,
                  hintStyle: TextStyle(fontSize: 14, color: zMutedInk(context)),
                  isDense: true,
                  filled: false,
                  contentPadding: const EdgeInsets.symmetric(
                    horizontal: 16,
                    vertical: 12,
                  ),
                  border: InputBorder.none,
                  enabledBorder: InputBorder.none,
                  focusedBorder: InputBorder.none,
                  disabledBorder: InputBorder.none,
                ),
                minLines: 1,
                maxLines: 6,
                maxLength: 2000,
                buildCounter: (
                  _, {
                  required currentLength,
                  required isFocused,
                  maxLength,
                }) => null,
                keyboardType: TextInputType.multiline,
                textInputAction: TextInputAction.newline,
                onChanged: onChanged,
              ),
            ),
          ),
          const SizedBox(width: 8),
          Tooltip(
            message: sendLabel,
            child: Material(
              color: sendDisabled ? zSoft(context) : _chatBlue,
              shape: const CircleBorder(),
              child: InkWell(
                customBorder: const CircleBorder(),
                onTap: sendDisabled ? null : onSend,
                child: SizedBox(
                  width: 44,
                  height: 44,
                  child: Icon(
                    (anecMode && f?.textQuestion == null)
                        ? LucideIcons.check
                        : LucideIcons.sendHorizontal,
                    size: 20,
                    color: sendInk,
                  ),
                ),
              ),
            ),
          ),
        ],
      ),
    );
  }
}

// --- ended bar ---

class _EndedBar extends StatelessWidget {
  final VoidCallback onNew;
  const _EndedBar({required this.onNew});

  @override
  Widget build(BuildContext context) => Container(
    padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 10),
    decoration: BoxDecoration(
      color: zCard(context),
      border: Border(top: BorderSide(color: zLine(context))),
    ),
    child: Row(
      children: [
        Expanded(
          child: Text(
            'This chat has ended.',
            style: TextStyle(fontSize: 13, color: zMutedInk(context)),
          ),
        ),
        FilledButton(
          style: FilledButton.styleFrom(
            backgroundColor: _chatBlue,
            foregroundColor: Colors.white,
          ),
          onPressed: onNew,
          child: const Text('Start new chat'),
        ),
      ],
    ),
  );
}

// --- confirm + progress ---

class _ConfirmSheet extends StatelessWidget {
  final FlowSnapshot flow;
  final VoidCallback onKeep;
  final VoidCallback onFile;
  const _ConfirmSheet({
    required this.flow,
    required this.onKeep,
    required this.onFile,
  });

  @override
  Widget build(BuildContext context) => Positioned.fill(
    child: GestureDetector(
      onTap: onKeep,
      child: Container(
        color: Theme.of(context).colorScheme.scrim.withValues(alpha: 0.45),
        child: Center(
          child: Card(
            margin: const EdgeInsets.all(24),
            child: Padding(
              padding: const EdgeInsets.all(16),
              child: Column(
                mainAxisSize: MainAxisSize.min,
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  const Text(
                    'File this record?',
                    style: TextStyle(fontSize: 15, fontWeight: FontWeight.w600),
                  ),
                  const SizedBox(height: 4),
                  Text(
                    'This creates the anecdotal record and autofills GCForm-01.',
                    style: Theme.of(context).textTheme.bodySmall,
                  ),
                  const SizedBox(height: 12),
                  Row(
                    children: [
                      Expanded(
                        child: OutlinedButton(
                          onPressed: onKeep,
                          child: const Text('Keep editing'),
                        ),
                      ),
                      const SizedBox(width: 8),
                      Expanded(
                        child: FilledButton(
                          style: FilledButton.styleFrom(
                            backgroundColor: zLift(
                              context,
                              const Color(0xFF2563EB),
                            ),
                            foregroundColor: Colors.white,
                          ),
                          onPressed: onFile,
                          child: const Text('File record'),
                        ),
                      ),
                    ],
                  ),
                ],
              ),
            ),
          ),
        ),
      ),
    ),
  );
}

class _FilingOverlay extends StatelessWidget {
  final int progress;
  final String stage;
  const _FilingOverlay({required this.progress, required this.stage});

  static const _steps = [
    'Validating answers…',
    'Filing anecdotal record…',
    'Autofilling GCForm-01…',
    'Finishing…',
  ];

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final muted = zMutedInk(context);
    final done = progress >= 100;
    final activeStep = done
        ? _steps.length
        : progress >= 97
        ? 3
        : progress >= 65
        ? 2
        : progress >= 30
        ? 1
        : 0;
    final value = (progress / 100).clamp(0.0, 1.0);

    Widget step(int index) {
      final completed = index < activeStep;
      final active = index == activeStep;
      final Widget indicator;
      if (completed) {
        indicator = Icon(
          Icons.check_circle_rounded,
          size: 16,
          color: zSuccessText(theme),
        );
      } else if (active) {
        indicator = SizedBox(
          width: 14,
          height: 14,
          child: CircularProgressIndicator(
            strokeWidth: 2,
            color: _chatBlue,
            backgroundColor: zSoft(context),
          ),
        );
      } else {
        indicator = Icon(
          Icons.radio_button_unchecked_rounded,
          size: 16,
          color: muted.withValues(alpha: 0.55),
        );
      }
      return Padding(
        padding: const EdgeInsets.symmetric(vertical: 5),
        child: Row(
          children: [
            SizedBox(width: 16, height: 16, child: Center(child: indicator)),
            const SizedBox(width: 10),
            Expanded(
              child: Text(
                _steps[index],
                style: TextStyle(
                  fontSize: 12,
                  fontWeight: active ? FontWeight.w600 : FontWeight.w500,
                  color: completed || active
                      ? zInk(context)
                      : muted.withValues(alpha: 0.7),
                ),
              ),
            ),
          ],
        ),
      );
    }

    return Positioned.fill(
      child: Stack(
        children: [
          ModalBarrier(
            dismissible: false,
            color: theme.colorScheme.scrim.withValues(alpha: 0.5),
          ),
          Positioned.fill(
            child: BackdropFilter(
              filter: ImageFilter.blur(sigmaX: 2, sigmaY: 2),
              child: const SizedBox.shrink(),
            ),
          ),
          Center(
            child: Padding(
              padding: const EdgeInsets.all(28),
              child: ConstrainedBox(
                constraints: const BoxConstraints(maxWidth: 340),
                child: Semantics(
                  label: 'Filing record, ${stage.toLowerCase()}',
                  container: true,
                  child: Container(
                    padding: const EdgeInsets.fromLTRB(20, 22, 20, 18),
                    decoration: BoxDecoration(
                      color: zCard(context),
                      borderRadius: BorderRadius.circular(20),
                      border: Border.all(color: zLine(context)),
                      boxShadow: [
                        BoxShadow(
                          color: Colors.black.withValues(alpha: 0.18),
                          blurRadius: 28,
                          offset: const Offset(0, 12),
                        ),
                      ],
                    ),
                    child: Column(
                      mainAxisSize: MainAxisSize.min,
                      crossAxisAlignment: CrossAxisAlignment.stretch,
                      children: [
                        Center(
                          child: SizedBox(
                            width: 84,
                            height: 84,
                            child: Stack(
                              alignment: Alignment.center,
                              children: [
                                SizedBox.expand(
                                  child: CircularProgressIndicator(
                                    value: value,
                                    strokeWidth: 5,
                                    strokeCap: StrokeCap.round,
                                    backgroundColor: zSoft(context),
                                    color: _chatBlue,
                                  ),
                                ),
                                const BamaMascot(size: 52),
                              ],
                            ),
                          ),
                        ),
                        const SizedBox(height: 14),
                        Text(
                          done ? 'Record filed' : 'Filing your record…',
                          textAlign: TextAlign.center,
                          style: TextStyle(
                            fontSize: 15,
                            fontWeight: FontWeight.w700,
                            color: zInk(context),
                          ),
                        ),
                        const SizedBox(height: 3),
                        Row(
                          mainAxisAlignment: MainAxisAlignment.center,
                          children: [
                            Flexible(
                              child: Text(
                                stage,
                                maxLines: 1,
                                overflow: TextOverflow.ellipsis,
                                style: TextStyle(fontSize: 12, color: muted),
                              ),
                            ),
                            const SizedBox(width: 6),
                            Text(
                              '${progress.clamp(0, 100)}%',
                              style: TextStyle(
                                fontSize: 12,
                                fontWeight: FontWeight.w600,
                                color: muted,
                                fontFeatures: const [
                                  FontFeature.tabularFigures(),
                                ],
                              ),
                            ),
                          ],
                        ),
                        const SizedBox(height: 14),
                        Container(
                          padding: const EdgeInsets.symmetric(
                            horizontal: 12,
                            vertical: 6,
                          ),
                          decoration: BoxDecoration(
                            color: zSoft(context),
                            borderRadius: BorderRadius.circular(12),
                            border: Border.all(color: zLine(context)),
                          ),
                          child: Column(
                            crossAxisAlignment: CrossAxisAlignment.stretch,
                            children: [
                              for (var i = 0; i < _steps.length; i++) step(i),
                            ],
                          ),
                        ),
                        const SizedBox(height: 12),
                        Text(
                          'Please wait — don’t close.',
                          textAlign: TextAlign.center,
                          style: TextStyle(fontSize: 11, color: muted),
                        ),
                      ],
                    ),
                  ),
                ),
              ),
            ),
          ),
        ],
      ),
    );
  }
}
