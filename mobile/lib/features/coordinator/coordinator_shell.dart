// ADM coordinator workspace shell.
//
// Reuses the adviser desk chrome: white search/avatar header, the same
// floating pill bottom navigation and the same account panel. The header,
// search results and pill use the adviser Overview's light palette on every
// desk. Navigation lives in the bottom bar; Settings opens from the account
// panel.

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';
import 'package:lucide_icons_flutter/lucide_icons.dart';

import '../../core/save_tasks.dart';
import '../../core/session.dart';
import '../../core/sync_outbox.dart';
import '../../design/adviser_navigation.dart';
import '../../design/brand.dart';
import '../../design/desk_back_guard.dart';
import '../../design/desk_backdrop.dart';
import '../../design/drawer_chrome.dart';
import '../../design/overview_theme.dart';
import '../../design/screen_search.dart';
import '../../design/shell.dart' show staffNavigationHiddenProvider;
import '../../design/staff_profile.dart';
import '../../shared/offline_notice.dart';
import '../../shared/save_task_panel.dart';
import '../../shared/widgets.dart';
import 'coordinator_data.dart';
import 'coordinator_forms.dart';
import 'coordinator_notifications.dart';
import 'coordinator_saves.dart';
import 'coordinator_widgets.dart';
import '../../design/desk_theme.dart';

/// Searchable desks. Settings is deliberately absent: it lives in the account
/// panel opened from the header avatar.
const coordinatorDestinations = [
  ScreenSearchDestination(
    'Overview',
    '/coordinator/overview',
    Icons.dashboard_outlined,
  ),
  ScreenSearchDestination(
    'ADM Cases',
    '/coordinator/referrals',
    Icons.folder_shared_outlined,
  ),
  ScreenSearchDestination(
    'Enrolled',
    '/coordinator/enrolled',
    Icons.school_outlined,
  ),
  ScreenSearchDestination(
    'Files',
    '/coordinator/files',
    Icons.folder_open_outlined,
  ),
  ScreenSearchDestination(
    'Devices',
    '/coordinator/devices',
    Icons.devices_outlined,
  ),
];

class CoordinatorShell extends ConsumerStatefulWidget {
  const CoordinatorShell({super.key, required this.path, required this.child});
  final String path;
  final Widget child;
  @override
  ConsumerState<CoordinatorShell> createState() => _CoordinatorShellState();
}

class _CoordinatorShellState extends ConsumerState<CoordinatorShell>
    with WidgetsBindingObserver, CoordinatorRefresh<CoordinatorShell> {
  final _search = ScreenSearchController();
  final _text = TextEditingController();
  final _focus = FocusNode();
  // Restored interrupted returns are re-armed once per task.
  final _resumedReturns = <String>{};
  @override
  Future<void> reload() async =>
      ref.refresh(coordinatorInboxProvider.future).then((_) {});

  @override
  void initState() {
    super.initState();
    _search.addListener(_onSearchChanged);
    // SaveTasks restores the history asynchronously after this shell mounts.
    // A device return killed mid-request comes back as "Needs review"; the
    // return is idempotent, so replay it as soon as the task list is ready.
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted) return;
      _resumeInterruptedReturns(ref.read(saveTasksProvider).tasks);
    });
  }

  void _onSearchChanged() {
    if (mounted) setState(() {});
  }

  /// Replays device-return tasks that were interrupted when the app closed.
  /// The action closure is not serializable, so it is rebuilt from the saved
  /// `deviceId`; meetings and device issuance stay "Needs review" because their
  /// recovery data cannot prove a blind retry would not duplicate a write
  /// (device issue is replay-safe server-side, but it has no closure to rebuild
  /// from here — a queued offline issue is already durable in the outbox).
  void _resumeInterruptedReturns(List<SaveTask> tasks) {
    final auth = ref.read(authProvider);
    if (!auth.loggedIn || auth.role != 'adm_coordinator') return;
    for (final task in tasks) {
      final deviceId = task.recovery['deviceId']?.toString();
      if (!task.interrupted ||
          deviceId == null ||
          deviceId.isEmpty ||
          !_resumedReturns.add(task.id)) {
        continue;
      }
      try {
        final repository = ref.read(coordinatorRepositoryProvider);
        final outbox = ref.read(outboxProvider);
        final saveTasks = ref.read(saveTasksProvider);
        saveTasks.rearm(
          task,
          () => runCoordinatorReturnDevice(
            repository: repository,
            deviceId: deviceId,
            outbox: outbox,
            onQueued: (id, count) => saveTasks.trackQueued(task, id, count),
          ),
        );
      } catch (_) {
        // The auth/repository was not ready yet; allow a later task update to
        // try again instead of silently dropping the saved return.
        _resumedReturns.remove(task.id);
      }
    }
  }

  @override
  void didUpdateWidget(CoordinatorShell oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.path != widget.path) {
      _clearSearch();
    }
  }

  void _clearSearch() {
    _text.clear();
    _search.resetSilently();
    _focus.unfocus();
  }

  /// System back while the shell search is active clears it instead of
  /// leaving the coordinator desk.
  bool _consumeSystemBack() {
    if (_text.text.isEmpty && _search.query.isEmpty && !_focus.hasFocus) {
      return false;
    }
    _clearSearch();
    return true;
  }

  @override
  void dispose() {
    _search.removeListener(_onSearchChanged);
    _text.dispose();
    _focus.dispose();
    _search.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    // Rebuild the whole desk on an account hand-off; no previous session data.
    final auth = ref.watch(authProvider);
    if (!auth.loggedIn || auth.role != 'adm_coordinator') {
      return const Scaffold(
        body: Center(child: Text('ADM coordinator access required.')),
      );
    }
    final spec = screenSearchSpecFor(widget.path);
    final profile = ref.watch(coordinatorProfileProvider).asData?.value;
    final name = profile?['fullName']?.toString() ?? 'ADM Coordinator';
    // The header is always the adviser desk's white tool bar, scoped here so
    // the dark coordinator content keeps its own palette.
    // The header is light on every desk, so build it from the same light
    // palette the adviser Overview uses. Deriving it from the dark login
    // workspace left icon buttons, hover fills and the search cursor dark.
    final headerBase = overviewScreenTheme(Theme.of(context));
    final headerDark = headerBase.brightness == Brightness.dark;
    final headerTheme = headerBase.copyWith(
      appBarTheme: AppBarTheme(
        backgroundColor: headerDark
            ? headerBase.colorScheme.surface
            : Colors.white,
        foregroundColor: headerDark
            ? headerBase.colorScheme.onSurface
            : zInk(context),
        surfaceTintColor: Colors.transparent,
        elevation: 0,
        scrolledUnderElevation: 0,
        toolbarHeight: 72,
      ),
    );
    final query = _search.query.trim().toLowerCase();
    final isSettings = widget.path == '/coordinator/settings';
    // Routed records (parent-meeting book/reschedule) keep the adviser Grade
    // Record pattern: their own white Back header, the shell's floating bar.
    final isRecord = widget.path.endsWith('/meeting');
    final isOverview = widget.path == '/coordinator/overview';
    final showBottomBar =
        !isSettings && !isRecord && !ref.watch(staffNavigationHiddenProvider);
    // A meeting booking handed to the app-wide save queue settles here:
    // refresh the desks so the new meeting shows without waiting for the poll.
    ref.listen(saveTasksProvider, (previous, next) {
      _resumeInterruptedReturns(next.tasks);
      if (previous == null) return;
      final before = <String, SaveTaskStatus>{
        for (final task in previous.tasks) task.id: task.status,
      };
      final settled = next.tasks.any(
        (task) =>
            task.status != SaveTaskStatus.running &&
            before[task.id] == SaveTaskStatus.running,
      );
      if (settled) invalidateCoordinator(ref);
    });
    // A queued device issue/return drains through the outbox behind the desk:
    // reload the boards when a flush actually acknowledged work (a queued task
    // never transitions through "running", so the listener above cannot see it).
    ref.listen(saveTasksProvider.select((tasks) => tasks.syncRevision), (
      previous,
      next,
    ) {
      if (previous == next || !mounted) return;
      invalidateCoordinator(ref);
    });
    final showingPages =
        spec.mode == ScreenSearchMode.pages && query.isNotEmpty;
    final destinations = showingPages
        ? [
            for (final d in coordinatorDestinations)
              if (d.label.toLowerCase().contains(query) ||
                  d.path.toLowerCase().contains(query))
                d,
          ]
        : const <ScreenSearchDestination>[];

    return Theme(
      // The Overview desk shares the adviser overview's light palette,
      // including the floating bottom navigation; other desks stay dark.
      // Use a light base explicitly: the coordinator root is always wrapped in
      // the dark workspace theme, so deriving from it painted the overview
      // canvas black even when the app appearance was light.
      data: isOverview
          ? overviewScreenTheme(Theme.of(context))
          : Theme.of(context),
      child: ScreenSearchScope(
        controller: _search,
        child: DeskBackGuard(
          location: widget.path,
          homePath: '/coordinator/overview',
          backTarget: coordinatorBackTarget,
          onBackConsumed: _consumeSystemBack,
          child: Scaffold(
            // The adviser desk floats its pill navigation over the scroll
            // content; keep the same overlay behavior here (pages keep bottom
            // clearance). Half-height detail sheets hide it, like referrals.
            extendBody: showBottomBar,
            appBar: isSettings || isRecord
                ? null
                : PreferredSize(
                    preferredSize: const Size.fromHeight(73),
                    child: Theme(
                      data: headerTheme,
                      child: AppBar(
                        titleSpacing: 0,
                        leadingWidth: 64,
                        flexibleSpace: ZHeaderBackdrop(dark: headerDark),
                        leading: const Center(
                          child: ZLogo(
                            key: ValueKey('coordinator-logo'),
                            size: 34,
                            radius: 9,
                          ),
                        ),
                        title: _searchField(context, spec),
                        actions: [_CoordinatorProfileButton(name: name)],
                        bottom: PreferredSize(
                          preferredSize: const Size.fromHeight(1),
                          child: ZHeaderRule(
                            dark: headerDark,
                            outline: headerBase.colorScheme.outline,
                          ),
                        ),
                      ),
                    ),
                  ),
            drawer: isSettings || isRecord
                ? null
                : _CoordinatorDrawer(name: name),
            bottomNavigationBar: showBottomBar
                ? CoordinatorBottomNavigation(selectedPath: widget.path)
                : null,
            body: SaveTaskHost(
              // Same rule as the adviser shell: the pill lives with the floating
              // navigation, so full-screen records hide it while the queue runs.
              enabled: showBottomBar,
              child: Stack(
                children: [
                  const Positioned.fill(
                    child: ZDeskBackdrop(child: SizedBox.expand()),
                  ),
                  Positioned.fill(
                    child: ListenableBuilder(
                      listenable: _search,
                      builder: (context, _) {
                        if (showingPages) {
                          return _CoordinatorPageResults(
                            destinations: destinations,
                            onOpen: (path) {
                              _clearSearch();
                              context.go(path);
                            },
                          );
                        }
                        return widget.child;
                      },
                    ),
                  ),
                  // Same offline pill as the adviser workspace, floating under the
                  // shell header while the desk shows its content. Display-only:
                  // desks keep their cached payload and writes keep queuing.
                  if (showBottomBar)
                    Positioned(
                      left: 0,
                      right: 0,
                      top: 8,
                      child: const IgnorePointer(
                        child: Center(child: OfflineNotice()),
                      ),
                    ),
                ],
              ),
            ),
          ),
        ),
      ),
    );
  }

  Widget _searchField(BuildContext context, ScreenSearchSpec spec) {
    final theme = overviewScreenTheme(Theme.of(context));
    final dark = theme.brightness == Brightness.dark;
    final border = OutlineInputBorder(
      borderRadius: BorderRadius.circular(999),
      borderSide: BorderSide(
        color: dark
            ? ZBrand.azure.withValues(alpha: 0.24)
            : const Color(0xFFD7E6F7),
      ),
    );
    return Padding(
      padding: const EdgeInsets.only(right: 12),
      child: SizedBox(
        height: 44,
        child: TextField(
          key: const ValueKey('screen-search-field'),
          textAlign: TextAlign.start,
          textAlignVertical: TextAlignVertical.center,
          controller: _text,
          focusNode: _focus,
          textInputAction: TextInputAction.search,
          onChanged: _search.setQuery,
          style: theme.textTheme.bodyMedium,
          decoration: InputDecoration(
            prefixIcon: const Icon(Icons.search, size: 20),
            hintText: spec.hint,
            hintStyle: TextStyle(
              color: dark
                  ? theme.colorScheme.onSurfaceVariant
                  : zMutedInk(context),
              fontSize: 14,
            ),
            prefixIconColor: dark
                ? theme.colorScheme.onSurfaceVariant
                : zInk(context),
            isDense: true,
            filled: true,
            fillColor: dark
                ? theme.colorScheme.surface.withValues(alpha: 0.72)
                : Colors.white.withValues(alpha: 0.88),
            constraints: const BoxConstraints(minHeight: 40),
            contentPadding: const EdgeInsets.symmetric(
              vertical: 8,
              horizontal: 16,
            ),
            suffixIcon: _text.text.isEmpty
                ? null
                : IconButton(
                    key: const ValueKey('screen-search-clear'),
                    icon: const Icon(Icons.close, size: 16),
                    tooltip: 'Clear search',
                    onPressed: () {
                      _clearSearch();
                      _focus.requestFocus();
                    },
                  ),
            suffixIconConstraints: const BoxConstraints(
              minWidth: 36,
              minHeight: 36,
            ),
            border: border,
            enabledBorder: border,
            focusedBorder: border.copyWith(
              borderSide: BorderSide(color: theme.colorScheme.primary),
            ),
          ),
        ),
      ),
    );
  }
}

class _CoordinatorPageResults extends StatelessWidget {
  const _CoordinatorPageResults({
    required this.destinations,
    required this.onOpen,
  });

  final List<ScreenSearchDestination> destinations;
  final ValueChanged<String> onOpen;

  @override
  Widget build(BuildContext context) {
    final theme = overviewScreenTheme(Theme.of(context));
    return Theme(
      data: theme,
      child: ColoredBox(
        color: theme.colorScheme.surface,
        child: destinations.isEmpty
            ? Center(
                child: Padding(
                  padding: const EdgeInsets.all(24),
                  child: ZEmpty(
                    icon: Icons.search_off,
                    title: 'No pages match',
                    subtitle:
                        'Try a menu name such as Cases, Enrolled, or Devices.',
                  ),
                ),
              )
            : ListView(
                key: const ValueKey('screen-search-results'),
                padding: const EdgeInsets.fromLTRB(16, 16, 16, 112),
                children: [
                  Text(
                    'PAGES',
                    style: theme.textTheme.labelSmall?.copyWith(
                      letterSpacing: 0.6,
                      color: theme.colorScheme.onSurfaceVariant,
                    ),
                  ),
                  const SizedBox(height: 8),
                  for (final d in destinations)
                    Padding(
                      padding: const EdgeInsets.only(bottom: 8),
                      child: ZCard(
                        padding: EdgeInsets.zero,
                        onTap: () => onOpen(d.path),
                        child: ListTile(
                          leading: Icon(d.icon, size: 20),
                          title: Text(
                            d.label,
                            style: const TextStyle(
                              fontSize: 13,
                              fontWeight: FontWeight.w600,
                            ),
                          ),
                          trailing: const Icon(Icons.chevron_right, size: 18),
                        ),
                      ),
                    ),
                ],
              ),
      ),
    );
  }
}

class _CoordinatorDrawer extends StatelessWidget {
  const _CoordinatorDrawer({required this.name});

  final String name;

  @override
  Widget build(BuildContext context) {
    final base = Theme.of(context);
    final dark = base.brightness == Brightness.dark;
    final surface = dark ? const Color(0xFF0B1411) : const Color(0xFFFAFAF9);
    final ink = dark ? const Color(0xFFF3F7F5) : zInk(context);
    final muted = dark ? const Color(0xFF99AAA3) : zMutedInk(context);
    final border = dark ? const Color(0xFF2A3530) : zLine(context);
    final soft = dark ? const Color(0xFF101D18) : zSoft(context);
    final blue = dark
        ? const Color(0xFF7EB2FF)
        : zLift(context, const Color(0xFF2563EB));
    final drawerTheme = base.copyWith(
      brightness: dark ? Brightness.dark : Brightness.light,
      colorScheme: ColorScheme(
        brightness: dark ? Brightness.dark : Brightness.light,
        primary: dark ? blue : zLift(context, const Color(0xFFB45309)),
        onPrimary: dark ? const Color(0xFF06101F) : Colors.white,
        secondary: blue,
        onSecondary: dark ? const Color(0xFF06101F) : Colors.white,
        error: const Color(0xFFFF6467),
        onError: const Color(0xFF2A0507),
        surface: surface,
        onSurface: ink,
        onSurfaceVariant: muted,
        outline: border,
        outlineVariant: border,
        surfaceContainerLow: soft,
      ),
      textTheme: base.textTheme.apply(bodyColor: ink, displayColor: ink),
    );
    return Theme(
      data: drawerTheme,
      child: Drawer(
        backgroundColor: surface,
        surfaceTintColor: Colors.transparent,
        clipBehavior: Clip.antiAlias,
        shape: const RoundedRectangleBorder(
          borderRadius: BorderRadius.horizontal(right: Radius.circular(20)),
        ),
        child: DecoratedBox(
          decoration: BoxDecoration(
            gradient: LinearGradient(
              begin: Alignment.topCenter,
              end: Alignment.bottomCenter,
              colors: dark
                  ? const [Color(0x000B1411), Color(0xFF08131C)]
                  : const [Color(0x00FAFAF9), Color(0xFFF3F9FF)],
              stops: const [0.4, 1],
            ),
          ),
          child: SafeArea(
            child: Column(
              children: [
                Expanded(
                  child: ListView(
                    padding: const EdgeInsets.fromLTRB(12, 0, 12, 12),
                    children: [
                      const ZDrawerBrand(subtitle: 'Coordinator workspace'),
                      ListTile(
                        contentPadding: const EdgeInsets.symmetric(
                          horizontal: 8,
                          vertical: 4,
                        ),
                        leading: ZAvatarRing(
                          background: surface,
                          ring: 2,
                          gap: 0,
                          child: CircleAvatar(
                            radius: 21,
                            backgroundColor: dark
                                ? blue.withValues(alpha: 0.18)
                                : zWash(context, const Color(0xFFDBEAFE)),
                            child: Icon(
                              LucideIcons.userRound,
                              size: 20,
                              color: blue,
                            ),
                          ),
                        ),
                        title: Text(
                          name,
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          style: TextStyle(
                            color: ink,
                            fontSize: 14,
                            fontWeight: FontWeight.w600,
                          ),
                        ),
                        subtitle: Text(
                          'ADM Coordinator',
                          style: TextStyle(color: muted, fontSize: 12),
                        ),
                      ),
                      const SizedBox(height: 4),
                      Container(
                        margin: const EdgeInsets.symmetric(horizontal: 8),
                        padding: const EdgeInsets.all(12),
                        decoration: BoxDecoration(
                          color: soft,
                          borderRadius: BorderRadius.circular(12),
                          border: Border.all(color: border),
                        ),
                        child: Row(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            Icon(
                              Icons.lock_clock_outlined,
                              size: 18,
                              color: muted,
                            ),
                            const SizedBox(width: 8),
                            Expanded(
                              child: Text(
                                'School-managed scope. The active term is resolved by the server; case and device records may span terms.',
                                style: TextStyle(
                                  fontSize: 12,
                                  height: 1.4,
                                  color: muted,
                                ),
                              ),
                            ),
                          ],
                        ),
                      ),
                    ],
                  ),
                ),
                Padding(
                  padding: const EdgeInsets.fromLTRB(16, 8, 16, 16),
                  child: Column(
                    children: [
                      Divider(color: border),
                      const ZDrawerWorkspacePill(
                        icon: LucideIcons.briefcaseBusiness,
                        label: 'ADM workspace',
                      ),
                    ],
                  ),
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }
}

class _CoordinatorProfileButton extends ConsumerWidget {
  const _CoordinatorProfileButton({required this.name});

  final String name;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final unread = ref
        .watch(coordinatorInboxProvider)
        .maybeWhen(
          data: (items) => items.where((n) => !n.isRead).length,
          orElse: () => 0,
        );
    final photoUrl = ref
        .watch(coordinatorProfileProvider)
        .maybeWhen(data: (p) => p['photoUrl']?.toString(), orElse: () => null);
    return Padding(
      padding: const EdgeInsets.only(right: 12),
      child: Tooltip(
        message: 'Profile',
        child: InkWell(
          key: const ValueKey('profile-avatar'),
          borderRadius: BorderRadius.circular(999),
          onTap: () => showCoordinatorProfile(context),
          child: Badge(
            backgroundColor: zLift(context, const Color(0xFF2442A8)),
            textColor: Theme.of(context).brightness == Brightness.dark
                ? const Color(0xFF06101F)
                : Colors.white,
            isLabelVisible: unread > 0,
            label: Text(unread > 99 ? '99+' : '$unread'),
            child: ZAvatarRing(
              background: Theme.of(context).colorScheme.surface,
              ring: 2,
              gap: 4,
              child: TeacherAvatar(photoUrl: photoUrl, radius: 16),
            ),
          ),
        ),
      ),
    );
  }
}

/// Full-screen account panel matching the adviser desk: identity, updates,
/// appearance, Settings and Logout.
void showCoordinatorProfile(BuildContext context) {
  Navigator.of(context, rootNavigator: true).push<void>(
    MaterialPageRoute(
      fullscreenDialog: true,
      builder: (_) => const _CoordinatorProfileScreen(),
    ),
  );
}

class _CoordinatorProfileScreen extends ConsumerWidget {
  const _CoordinatorProfileScreen();

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final profile = ref.watch(coordinatorProfileProvider);
    return StaffProfileScreen(
      branded: true,
      data: StaffProfileData(
        name: profile.maybeWhen(
          data: (p) => p['fullName']?.toString() ?? 'ADM Coordinator',
          orElse: () => 'ADM Coordinator',
        ),
        photoUrl: profile.maybeWhen(
          data: (p) => p['photoUrl']?.toString(),
          orElse: () => null,
        ),
        roleLabel: 'ADM Coordinator',
        inbox: ref.watch(coordinatorInboxProvider),
        onSeeAll: (ctx) {
          final router = GoRouter.maybeOf(ctx);
          Navigator.of(ctx).pop();
          router?.push('/coordinator/notifications');
        },
        settingsPath: '/coordinator/settings',
        notificationTitle: coordinatorNotificationTitle,
        notificationTarget: coordinatorNotificationTarget,
        emptySubtitle: 'Case updates, meetings and device notices appear here.',
      ),
    );
  }
}
