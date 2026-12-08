// Zentra app shell — teacher bottom navigation + advisory drawer.
// Header mirrors the Drive app: [logo] · rounded search field · profile avatar.
// The drawer is the advisory menu only; Overview, Class, Gradebook and
// Attendance live in the bottom navigation for both teacher roles.
// Search is contextual: desks with a filterable list consume the shared
// query (hiding their inline field), every other desk opens a page finder.

import 'package:flutter/material.dart';
import 'package:lucide_icons_flutter/lucide_icons.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';

import '../core/notifications.dart';
import '../core/session.dart';
import '../core/sync_outbox.dart';
import '../features/adviser/adm_cases_page.dart' show admCasesProvider;
import '../features/adviser/advisory_list_page.dart'
    show advisoryProvider, archivedAdvisoryProvider;
import '../features/home/role_home.dart' show AdviserRoute, WorkspaceRoute;
import '../features/settings/settings_data.dart' show teacherProfileProvider;
import '../shared/models.dart' show Term;
import '../shared/widgets.dart';
import '../shared/save_task_panel.dart';
import '../shared/offline_notice.dart';
import '../shared/user_messages.dart';
import 'brand.dart';
import 'adviser_navigation.dart';
import 'desk_back_guard.dart';
import 'desk_backdrop.dart';
import 'drawer_chrome.dart';
import 'overview_theme.dart';
import 'screen_search.dart'
    show
        ScreenSearchController,
        ScreenSearchMode,
        ScreenSearchSpec,
        ScreenSearchDestination,
        ScreenSearchScope,
        screenSearchCatalog,
        screenSearchSpecFor;
import 'settings_theme.dart';
import 'staff_profile.dart';

final staffNavigationHiddenProvider = StateProvider<bool>((ref) => false);

class ZentraShell extends ConsumerStatefulWidget {
  final Widget child;
  final String selectedPath;

  /// Test/preview override; production resolves from the matched route.
  final ScreenSearchSpec? spec;

  const ZentraShell({
    super.key,
    required this.child,
    required this.selectedPath,
    this.spec,
  });

  @override
  ConsumerState<ZentraShell> createState() => _ZentraShellState();
}

class _ZentraShellState extends ConsumerState<ZentraShell> {
  final _text = TextEditingController();
  final _focus = FocusNode();
  final _search = ScreenSearchController();
  String _location = '';

  @override
  void initState() {
    super.initState();
    // The shell itself is outside the scope, so listen directly for query
    // changes that must swap the body (page finder, clear button).
    _search.addListener(_onSearchChanged);
  }

  void _onSearchChanged() {
    if (mounted) setState(() {});
  }

  @override
  void dispose() {
    _search.removeListener(_onSearchChanged);
    _text.dispose();
    _focus.dispose();
    _search.dispose();
    super.dispose();
  }

  /// One query per desk: moving away clears search without notifying
  /// listeners in the middle of a build.
  void _syncLocation(String location) {
    if (_location == location) return;
    _location = location;
    _text.clear();
    _search.resetSilently();
    if (_focus.hasFocus) {
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (mounted) _focus.unfocus();
      });
    }
  }

  void _clearQuery() {
    _text.clear();
    _search.clear();
    _focus.requestFocus();
  }

  /// System back while the shell search is active clears it instead of
  /// leaving the desk.
  bool _consumeSystemBack() {
    if (_text.text.isEmpty && _search.query.isEmpty && !_focus.hasFocus) {
      return false;
    }
    _text.clear();
    _search.resetSilently();
    _focus.unfocus();
    return true;
  }

  void _openDestination(String path) {
    _text.clear();
    _search.clear();
    _focus.unfocus();
    context.go(path);
  }

  @override
  Widget build(BuildContext context) {
    final base = Theme.of(context);
    // Every staff shell destination shares the main desks' header. Keep its
    // palette scoped here so secondary bodies/navigation retain their themes.
    // The header follows the app Appearance mode like the desk content.
    final headerBase = overviewScreenTheme(base);
    final headerDark = headerBase.brightness == Brightness.dark;
    final headerTheme = headerBase.copyWith(
      appBarTheme: AppBarTheme(
        backgroundColor: headerDark
            ? headerBase.colorScheme.surface
            : Colors.white,
        foregroundColor: headerDark
            ? headerBase.colorScheme.onSurface
            : const Color(0xFF242B42),
        surfaceTintColor: Colors.transparent,
        elevation: 0,
        scrolledUnderElevation: 0,
        toolbarHeight: 72,
      ),
    );
    final theme =
        widget.selectedPath == '/workspace/overview' ||
            staffRecordDestination(widget.selectedPath) != null
        ? overviewScreenTheme(Theme.of(context))
        : widget.selectedPath == '/teacher/more'
        ? settingsScreenTheme(Theme.of(context))
        : Theme.of(context);
    final router = GoRouter.maybeOf(context);
    final routeState = router == null ? null : GoRouterState.of(context);
    // The shell builder supplies the active leaf, including pushes within its
    // nested navigator. GoRouterState.of here can describe the page beneath it.
    final location = widget.selectedPath;
    final recordDestination = staffRecordDestination(location);
    _syncLocation(location);
    final spec = widget.spec ?? screenSearchSpecFor(location, routeState?.uri);
    final auth = ref.watch(authProvider);
    final isAdviser = ref
        .watch(overviewProvider)
        .maybeWhen(
          data: (d) => d['isAdviser'] == true,
          orElse: () => auth.role == 'adviser',
        );
    final isStudent = auth.role == 'student';
    final isParent = auth.role == 'parent';
    // Both teacher roles share the four-desk bottom navigation (and its save
    // pill); the drawer is reserved for advisory desks.
    final isTeacher = isAdviser || auth.role == 'subject_teacher';
    final query = _search.query.trim().toLowerCase();
    final showingPages =
        spec.mode == ScreenSearchMode.pages && query.isNotEmpty;
    final destinations = showingPages
        ? [
            for (final d in screenSearchCatalog(isAdviser: isAdviser))
              if (d.label.toLowerCase().contains(query) ||
                  d.path.toLowerCase().contains(query))
                d,
          ]
        : const <ScreenSearchDestination>[];

    final showBottomNavigation =
        (isTeacher || isStudent || isParent) &&
        location != '/teacher/more' &&
        !ref.watch(staffNavigationHiddenProvider);
    // Record pages draw their own AppBar inside this body, so the notice has
    // to clear that header. Other desks sit below the shell header already.
    final offlineTop = recordDestination == null
        ? 8.0
        : MediaQuery.paddingOf(context).top +
              (theme.appBarTheme.toolbarHeight ?? kToolbarHeight) +
              1 + // record AppBar hairline
              8;
    return Theme(
      data: theme,
      child: ScreenSearchScope(
        controller: _search,
        child: DeskBackGuard(
          location: location,
          homePath: '/workspace/overview',
          backTarget: staffBackTarget,
          onBackConsumed: _consumeSystemBack,
          child: Scaffold(
            extendBody: showBottomNavigation,
            // Record pages retain their own title/Back header. Only their body
            // changes inside this shell; the bottom navigation stays mounted.
            appBar: recordDestination != null || location == '/teacher/more'
                ? null
                : PreferredSize(
                    preferredSize: Size.fromHeight(
                      (headerTheme.appBarTheme.toolbarHeight ??
                              kToolbarHeight) +
                          1,
                    ),
                    child: Theme(
                      data: headerTheme,
                      child: AppBar(
                        titleSpacing: 0,
                        leadingWidth: 64,
                        flexibleSpace: ZHeaderBackdrop(dark: headerDark),
                        leading: Builder(
                          builder: (ctx) => Center(
                            child: ZHeaderMenuButton(
                              dark: headerDark,
                              onPressed: () => Scaffold.of(ctx).openDrawer(),
                            ),
                          ),
                        ),
                        // Drive-style header: the search field owns the middle lane.
                        title: _searchField(
                          context,
                          spec,
                          referenceHeader: true,
                        ),
                        actions: [const _ProfileButton(referenceHeader: true)],
                        bottom: PreferredSize(
                          preferredSize: const Size.fromHeight(1),
                          child: ZHeaderRule(
                            dark: headerDark,
                            outline: headerTheme.colorScheme.outline,
                          ),
                        ),
                      ),
                    ),
                  ),
            drawer: recordDestination != null || location == '/teacher/more'
                ? null
                : ZentraDrawer(selectedPath: widget.selectedPath),
            bottomNavigationBar: showBottomNavigation
                ? (isStudent
                      ? StudentBottomNavigation(
                          selectedPath: recordDestination ?? location,
                          rerouteOnSelect: recordDestination != null,
                        )
                      : isParent
                      ? ParentBottomNavigation(
                          selectedPath: recordDestination ?? location,
                          rerouteOnSelect: recordDestination != null,
                        )
                      : AdviserBottomNavigation(
                          selectedPath: recordDestination ?? location,
                          rerouteOnSelect: recordDestination != null,
                          isAdviser: isAdviser,
                        ))
                : null,
            body: SaveTaskHost(
              enabled: showBottomNavigation && isTeacher,
              child: AdviserBamaAccess(
                enabled: isAdviser && !location.startsWith('/adviser/bama'),
                child: Stack(
                  children: [
                    const Positioned.fill(
                      child: ZDeskBackdrop(child: SizedBox.expand()),
                    ),
                    Positioned.fill(
                      child: ExcludeFocus(
                        excluding: showingPages,
                        child: widget.child,
                      ),
                    ),
                    if (showingPages)
                      Positioned.fill(
                        child: _PageSearchResults(
                          destinations: destinations,
                          onOpen: _openDestination,
                        ),
                      ),
                    // Offline is display-only; the pages keep their cached data.
                    // It floats just under the desk header, and under the record
                    // page's own AppBar on Grade Record / Attendance Record.
                    if (showBottomNavigation)
                      Positioned(
                        left: 0,
                        right: 0,
                        top: offlineTop,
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
      ),
    );
  }

  Widget _searchField(
    BuildContext context,
    ScreenSearchSpec spec, {
    bool referenceHeader = false,
  }) {
    final theme = referenceHeader
        ? overviewScreenTheme(Theme.of(context))
        : widget.selectedPath == '/teacher/more'
        ? settingsScreenTheme(Theme.of(context))
        : Theme.of(context);
    final dark = theme.brightness == Brightness.dark;
    final border = OutlineInputBorder(
      borderRadius: BorderRadius.circular(999),
      borderSide: BorderSide(
        color: referenceHeader
            ? (dark
                  ? ZBrand.azure.withValues(alpha: 0.24)
                  : const Color(0xFFD7E6F7))
            : theme.colorScheme.outlineVariant,
      ),
    );
    return Padding(
      padding: const EdgeInsets.only(right: 12),
      child: SizedBox(
        height: referenceHeader ? 44 : 40,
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
            hintStyle: referenceHeader
                ? TextStyle(
                    color: dark
                        ? theme.colorScheme.onSurfaceVariant
                        : const Color(0xFF626B82),
                    fontSize: 14,
                  )
                : null,
            prefixIconColor: referenceHeader
                ? (dark
                      ? theme.colorScheme.onSurfaceVariant
                      : const Color(0xFF242B42))
                : null,
            isDense: true,
            filled: true,
            fillColor: referenceHeader
                ? (dark
                      ? theme.colorScheme.surface.withValues(alpha: 0.72)
                      : Colors.white.withValues(alpha: 0.88))
                : theme.colorScheme.surfaceContainerLow,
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
                    onPressed: _clearQuery,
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

class _PageSearchResults extends StatelessWidget {
  const _PageSearchResults({required this.destinations, required this.onOpen});

  final List<ScreenSearchDestination> destinations;
  final ValueChanged<String> onOpen;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    return ColoredBox(
      color: theme.colorScheme.surface,
      child: destinations.isEmpty
          ? Center(
              child: Padding(
                padding: const EdgeInsets.all(24),
                child: const ZEmpty(
                  icon: Icons.search_off,
                  title: 'No pages match',
                  subtitle: 'Try a menu name such as Academic, Attendance, or Referrals.',
                ),
              ),
            )
          : ListView(
              key: const ValueKey('screen-search-results'),
              padding: const EdgeInsets.fromLTRB(16, 16, 16, 32),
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
    );
  }
}

class ZentraDrawer extends ConsumerWidget {
  final String selectedPath;
  const ZentraDrawer({super.key, required this.selectedPath});

  bool _selected(String path) =>
      selectedPath == path || selectedPath.startsWith('$path/');

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final overview = ref.watch(overviewProvider);
    final isAdviser = overview.maybeWhen(
      data: (d) => d['isAdviser'] == true,
      orElse: () => ref.read(authProvider).role == 'adviser',
    );
    final profile = ref.watch(teacherProfileProvider);
    final base = Theme.of(context);
    final dark = base.brightness == Brightness.dark;
    final drawerSurface = dark
        ? const Color(0xFF0B1411)
        : const Color(0xFFFAFAF9);
    final drawerInk = dark ? const Color(0xFFF3F7F5) : const Color(0xFF181B19);
    final drawerMuted = dark
        ? const Color(0xFF99AAA3)
        : const Color(0xFF707572);
    final drawerBorder = dark
        ? const Color(0xFF2A3530)
        : const Color(0xFFDDE0DD);
    final drawerSoft = dark ? const Color(0xFF101D18) : const Color(0xFFF0F1EF);
    final drawerBlue = dark ? const Color(0xFF7EB2FF) : const Color(0xFF2563EB);
    final drawerTheme = base.copyWith(
      brightness: dark ? Brightness.dark : Brightness.light,
      colorScheme: ColorScheme(
        brightness: dark ? Brightness.dark : Brightness.light,
        primary: dark ? drawerBlue : const Color(0xFFB45309),
        onPrimary: dark ? const Color(0xFF06101F) : Colors.white,
        secondary: drawerBlue,
        onSecondary: dark ? const Color(0xFF06101F) : Colors.white,
        error: const Color(0xFFFF6467),
        onError: const Color(0xFF2A0507),
        surface: drawerSurface,
        onSurface: drawerInk,
        onSurfaceVariant: drawerMuted,
        outline: drawerBorder,
        outlineVariant: drawerBorder,
        surfaceContainerLow: drawerSoft,
      ),
      textTheme: base.textTheme.apply(
        bodyColor: drawerInk,
        displayColor: drawerInk,
      ),
    );
    return Theme(
      data: drawerTheme,
      child: Drawer(
        backgroundColor: drawerSurface,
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
                      const ZDrawerBrand(subtitle: 'MSAT workspace'),
                      const SizedBox(height: 8),
                      const ZTermSwitcher(),
                      const SizedBox(height: 4),
                      if (isAdviser) ...[
                        const ZDrawerSection('Advisory'),
                        _item(
                          context,
                          LucideIcons.heart,
                          'Interventions',
                          '/adviser/interventions',
                          _selected('/adviser/interventions'),
                        ),
                        _item(
                          context,
                          LucideIcons.users,
                          'Advisory list',
                          '/adviser/advisory',
                          _selected('/adviser/advisory') &&
                              !_selected('/adviser/advisory/attendance'),
                        ),
                        _item(
                          context,
                          LucideIcons.folderHeart,
                          'ADM cases',
                          '/adviser/adm-cases',
                          _selected('/adviser/adm-cases'),
                        ),
                        _item(
                          context,
                          LucideIcons.bookOpen,
                          'Self Reflection',
                          '/adviser/self-reflections',
                          _selected('/adviser/self-reflections'),
                        ),
                        _item(
                          context,
                          LucideIcons.notebookPen,
                          'Anecdotal',
                          '/adviser/anecdotal',
                          _selected('/adviser/anecdotal'),
                        ),
                        _item(
                          context,
                          LucideIcons.send,
                          'Referrals',
                          '/adviser/referrals',
                          _selected('/adviser/referrals'),
                        ),
                      ],
                    ],
                  ),
                ),
                Padding(
                  padding: const EdgeInsets.fromLTRB(16, 8, 16, 16),
                  child: Column(
                    children: [
                      Divider(color: drawerBorder),
                      ListTile(
                        contentPadding: const EdgeInsets.symmetric(
                          horizontal: 8,
                          vertical: 4,
                        ),
                        leading: ZAvatarRing(
                          background: drawerSurface,
                          ring: 2,
                          gap: 0,
                          child: TeacherAvatar(
                            photoUrl: profile.maybeWhen(
                              data: (p) => p.photoUrl,
                              orElse: () => null,
                            ),
                            radius: 21,
                          ),
                        ),
                        title: Text(
                          profile.maybeWhen(
                            data: (p) => p.fullName,
                            orElse: () => 'Account',
                          ),
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          style: Theme.of(context).textTheme.bodyMedium
                              ?.copyWith(
                                color: drawerInk,
                                fontSize: 14,
                                fontWeight: FontWeight.w600,
                              ),
                        ),
                        subtitle: Text(
                          isAdviser ? 'Adviser' : 'Subject teacher',
                          style: Theme.of(context).textTheme.bodySmall
                              ?.copyWith(color: drawerMuted, fontSize: 12),
                        ),
                      ),
                      const ZDrawerWorkspacePill(
                        icon: LucideIcons.briefcaseBusiness,
                        label: 'Staff workspace',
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

  static Widget _item(
    BuildContext context,
    IconData icon,
    String label,
    String path,
    bool selected,
  ) => ZDrawerNavTile(
    icon: icon,
    label: label,
    selected: selected,
    onTap: () {
      Navigator.pop(context);
      context.go(path);
    },
  );
}

/// Active school year and term; opens the shared sign-in term selection screen.
class ZTermSwitcher extends ConsumerWidget {
  const ZTermSwitcher({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final theme = Theme.of(context);
    final dark = theme.brightness == Brightness.dark;
    final term = ref.watch(termProvider);
    final pending = ref.watch(outboxProvider).pendingCount;
    final label = term == null
        ? 'Select term'
        : '${term.schoolYearName} · Term ${term.termNumber}${pending > 0 ? ' · $pending queued' : ''}';
    final accent = dark ? const Color(0xFF9CC8FF) : const Color(0xFF0068C9);
    return Card(
      margin: EdgeInsets.zero,
      color: dark ? const Color(0xFF0E1A22) : Colors.white,
      elevation: 0,
      shape: StadiumBorder(
        side: BorderSide(
          color: dark ? const Color(0xFF263B46) : const Color(0xFFDCE7F5),
        ),
      ),
      child: InkWell(
        borderRadius: BorderRadius.circular(40),
        onTap: () {
          Scaffold.maybeOf(context)?.closeDrawer();
          context.push('/term');
        },
        child: Padding(
          padding: const EdgeInsets.fromLTRB(10, 8, 14, 8),
          child: Row(
            children: [
              Container(
                width: 30,
                height: 30,
                decoration: BoxDecoration(
                  color: ZBrand.azure.withValues(alpha: dark ? 0.18 : 0.10),
                  borderRadius: BorderRadius.circular(10),
                ),
                child: Icon(LucideIcons.calendarDays, size: 17, color: accent),
              ),
              const SizedBox(width: 10),
              Expanded(
                child: Text(
                  label,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: TextStyle(
                    fontSize: 13,
                    fontWeight: FontWeight.w600,
                    color: theme.colorScheme.onSurface,
                  ),
                ),
              ),
              Icon(
                LucideIcons.chevronRight,
                size: 19,
                color: theme.colorScheme.onSurfaceVariant,
              ),
            ],
          ),
        ),
      ),
    );
  }
}

void showZTermPicker(BuildContext context, WidgetRef ref) {
  showModalBottomSheet(
    context: context,
    isScrollControlled: true,
    showDragHandle: true,
    shape: const RoundedRectangleBorder(
      borderRadius: BorderRadius.vertical(top: Radius.circular(6)),
    ),
    builder: (ctx) => DraggableScrollableSheet(
      expand: false,
      initialChildSize: 0.7,
      builder: (_, scroll) {
        final years = ref.watch(schoolYearsProvider);
        final current = ref.watch(termProvider);
        return Padding(
          padding: const EdgeInsets.all(16),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              const Text(
                'Select term',
                style: TextStyle(fontSize: 15, fontWeight: FontWeight.w600),
              ),
              const SizedBox(height: 2),
              Text(
                'Choose which term your workspace will display.',
                style: Theme.of(ctx).textTheme.bodySmall,
              ),
              const SizedBox(height: 12),
              Expanded(
                child: years.when(
                  loading: () => const ScreenSkeleton(
                    layout: SkeletonLayout.form,
                    label: 'Loading terms',
                  ),
                  error: (e, _) => Center(child: Text(userMessage(e))),
                  data: (list) {
                    if (list.isEmpty) {
                      return const Center(
                        child: ZEmpty(
                          icon: Icons.calendar_month_outlined,
                          title: 'No school years found.',
                          subtitle: 'Ask the Principal to create one.',
                        ),
                      );
                    }
                    return ListView.builder(
                      controller: scroll,
                      itemCount: list
                          .expand((sy) => sy.terms.map((t) => (sy, t)))
                          .length,
                      itemBuilder: (context, i) {
                        final pairs = list
                            .expand((sy) => sy.terms.map((t) => (sy, t)))
                            .toList();
                        final (sy, t) = pairs[i];
                        final isCurrent = current?.id == t.id;
                        final isDefault = sy.isActive && t.termNumber == 1;
                        return Card(
                          margin: const EdgeInsets.only(bottom: 8),
                          child: ListTile(
                            dense: true,
                            title: Text(
                              '${sy.name} — Term ${t.termNumber}',
                              style: const TextStyle(
                                fontSize: 13,
                                fontWeight: FontWeight.w600,
                              ),
                            ),
                            subtitle: sy.isActive
                                ? const Text(
                                    'Active school year',
                                    style: TextStyle(fontSize: 12),
                                  )
                                : null,
                            trailing: Row(
                              mainAxisSize: MainAxisSize.min,
                              children: [
                                if (isDefault) const Icon(Icons.star, size: 16),
                                if (isCurrent)
                                  const Icon(Icons.check, size: 18),
                              ],
                            ),
                            onTap: () async {
                              await ref
                                  .read(termProvider.notifier)
                                  .select(
                                    Term(
                                      id: t.id,
                                      schoolYearId: sy.id,
                                      schoolYearName: sy.name,
                                      termNumber: t.termNumber,
                                    ),
                                  );
                              ref.invalidate(overviewProvider);
                              ref.invalidate(advisoryProvider);
                              ref.invalidate(archivedAdvisoryProvider);
                              ref.invalidate(admCasesProvider);
                              if (ctx.mounted) Navigator.pop(ctx);
                            },
                          ),
                        );
                      },
                    );
                  },
                ),
              ),
            ],
          ),
        );
      },
    ),
  );
}

// Route-location helpers so shells/drawer highlight without prop drilling.
extension AdviserRouteLocation on AdviserRoute {
  String get path => switch (this) {
    AdviserRoute.interventions => '/adviser/interventions',
    AdviserRoute.advisory => '/adviser/advisory',
    AdviserRoute.advisoryAttendance => '/adviser/advisory/attendance',
    AdviserRoute.academic => '/adviser/academic',
    AdviserRoute.admCases => '/adviser/adm-cases',
    AdviserRoute.selfReflections => '/adviser/self-reflections',
    AdviserRoute.anecdotal => '/adviser/anecdotal',
    AdviserRoute.schedule => '/adviser/schedule',
    AdviserRoute.bama => '/adviser/bama',
    AdviserRoute.referrals => '/adviser/referrals',
  };
}

extension WorkspaceRouteLocation on WorkspaceRoute {
  String get path => switch (this) {
    WorkspaceRoute.overview => '/workspace/overview',
    WorkspaceRoute.classes => '/workspace/classes',
    WorkspaceRoute.gradebook => '/workspace/gradebook',
    WorkspaceRoute.attendance => '/workspace/attendance',
    WorkspaceRoute.schedule => '/workspace/schedule',
    WorkspaceRoute.more => '/teacher/more',
  };
}

Future<void> showZNotifications(BuildContext context, WidgetRef ref) async {
  final navigation = ref.read(staffNavigationHiddenProvider.notifier);
  navigation.state = true;
  try {
    await Navigator.of(context, rootNavigator: true).push<void>(
      MaterialPageRoute<void>(
        settings: const RouteSettings(name: '/workspace/notifications'),
        builder: (ctx) => Theme(
          data: overviewScreenTheme(Theme.of(ctx)),
          child: Consumer(
            builder: (sheetContext, ref, _) {
              final theme = Theme.of(sheetContext);
              final dark = theme.brightness == Brightness.dark;
              final ink = theme.colorScheme.onSurface;
              final muted = theme.colorScheme.onSurfaceVariant;
              final surface = theme.colorScheme.surface;
              final border = theme.colorScheme.outline;
              final accent = theme.colorScheme.secondary;
              final inbox = ref.watch(notificationsProvider);
              final overview = ref.watch(overviewProvider);
              final isAdviser = overview.maybeWhen(
                data: (d) => d['isAdviser'] == true,
                orElse: () => ref.read(authProvider).role == 'adviser',
              );
              return Scaffold(
                appBar: AppBar(
                  backgroundColor: theme.scaffoldBackgroundColor,
                  surfaceTintColor: Colors.transparent,
                  scrolledUnderElevation: 0,
                  flexibleSpace: ZHeaderBackdrop(dark: dark),
                  leadingWidth: 64,
                  leading: ZBackButton(
                    branded: true,
                    onPressed: () => Navigator.pop(ctx),
                  ),
                  title: const Text('Notifications'),
                  centerTitle: true,
                  bottom: PreferredSize(
                    preferredSize: const Size.fromHeight(1),
                    child: ZHeaderRule(dark: dark, outline: border),
                  ),
                  actionsPadding: const EdgeInsets.only(right: 12),
                  actions: [
                    PopupMenuButton<String>(
                      tooltip: 'Actions',
                      style: IconButton.styleFrom(
                        side: BorderSide(color: border),
                        minimumSize: const Size(42, 42),
                        shape: const CircleBorder(),
                      ),
                      icon: const Icon(Icons.more_vert, size: 22),
                      itemBuilder: (_) => const [
                        PopupMenuItem(
                          value: 'mark-all-read',
                          child: Text('Mark all read'),
                        ),
                      ],
                      onSelected: (_) async {
                        try {
                          await markAllNotificationsRead(ref);
                        } catch (e) {
                          if (ctx.mounted) {
                            ScaffoldMessenger.of(ctx).showSnackBar(
                              SnackBar(content: Text(userMessage(e))),
                            );
                          }
                        }
                      },
                    ),
                  ],
                ),
                body: ZDeskBackdrop(
                  child: Padding(
                    padding: const EdgeInsets.fromLTRB(12, 16, 12, 24),
                    child: inbox.when(
                      loading: () => const ZSkeletonList(),
                      error: (e, _) => ErrorView(
                        message: e,
                        onRetry: () => ref.invalidate(notificationsProvider),
                      ),
                      data: (items) {
                        if (items.isEmpty) {
                          return ZEmptyPage(
                            icon: Icons.notifications_outlined,
                            title: 'No notifications yet',
                            subtitle: 'Referral updates, absent alerts, and meeting reminders appear here.',
                            onRefresh: () async {
                              await ref
                                  .refresh(notificationsProvider.future)
                                  .then<void>((_) {});
                            },
                          );
                        }
                        return RefreshIndicator(
                          onRefresh: () async {
                            await ref
                                .refresh(notificationsProvider.future)
                                .then<void>((_) {});
                          },
                          child: ListView.separated(
                            physics: const AlwaysScrollableScrollPhysics(),
                            itemCount: items.length,
                            separatorBuilder: (context, _) =>
                                const SizedBox(height: 8),
                            itemBuilder: (itemContext, i) {
                              final n = items[i];
                              return Material(
                                color: n.isRead
                                    ? surface
                                    : (dark
                                          ? accent.withValues(alpha: 0.10)
                                          : const Color(0xFFF3F9FF)),
                                shape: RoundedRectangleBorder(
                                  borderRadius: BorderRadius.circular(14),
                                  side: BorderSide(
                                    color: n.isRead
                                        ? border
                                        : (dark
                                              ? accent.withValues(alpha: 0.45)
                                              : const Color(0xFFBFDBFE)),
                                  ),
                                ),
                                clipBehavior: Clip.antiAlias,
                                child: InkWell(
                                  onTap: () async {
                                    if (!n.isRead) {
                                      try {
                                        await markNotificationRead(ref, n.id);
                                      } catch (_) {}
                                    }
                                    final target = teacherNotificationTarget(
                                      n,
                                      isAdviser: isAdviser,
                                    );
                                    // No mobile destination: stay on this
                                    // dedicated notifications screen.
                                    if (target == null) return;
                                    if (ctx.mounted) Navigator.pop(ctx);
                                    if (context.mounted) context.go(target);
                                  },
                                  child: Padding(
                                    padding: const EdgeInsets.all(12),
                                    child: Row(
                                      children: [
                                        if (!n.isRead)
                                          Container(
                                            width: 8,
                                            height: 8,
                                            margin: const EdgeInsets.only(
                                              right: 8,
                                            ),
                                            decoration: BoxDecoration(
                                              shape: BoxShape.circle,
                                              color: dark
                                                  ? const Color(0xFF7EB2FF)
                                                  : const Color(0xFF2563EB),
                                            ),
                                          ),
                                        Expanded(
                                          child: Column(
                                            crossAxisAlignment:
                                                CrossAxisAlignment.start,
                                            children: [
                                              Text(
                                                teacherNotificationTitle(n),
                                                style: TextStyle(
                                                  fontSize: 13,
                                                  fontWeight: FontWeight.w600,
                                                  color: ink,
                                                ),
                                              ),
                                              const SizedBox(height: 2),
                                              Text(
                                                n.message,
                                                style: TextStyle(
                                                  fontSize: 12,
                                                  height: 1.45,
                                                  color: muted,
                                                ),
                                              ),
                                              const SizedBox(height: 2),
                                              Text(
                                                formatBellDate(n.createdAt),
                                                style: TextStyle(
                                                  fontSize: 12,
                                                  color: muted,
                                                  fontFeatures: const [
                                                    FontFeature.tabularFigures(),
                                                  ],
                                                ),
                                              ),
                                            ],
                                          ),
                                        ),
                                      ],
                                    ),
                                  ),
                                ),
                              );
                            },
                          ),
                        );
                      },
                    ),
                  ),
                ),
              );
            },
          ),
        ),
      ),
    );
  } finally {
    navigation.state = false;
  }
}

/// Header avatar — opens the full-screen account panel. The unread badge
/// keeps the inbox visible now that notifications live inside that panel.
class _ProfileButton extends ConsumerWidget {
  const _ProfileButton({this.referenceHeader = false});

  final bool referenceHeader;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final headerTheme = Theme.of(context);
    final headerDark = headerTheme.brightness == Brightness.dark;
    final unread = ref
        .watch(notificationsProvider)
        .maybeWhen(
          data: (items) => items.where((n) => !n.isRead).length,
          orElse: () => 0,
        );
    return Padding(
      padding: const EdgeInsets.only(right: 12),
      child: Tooltip(
        message: 'Profile',
        child: InkWell(
          key: const ValueKey('profile-avatar'),
          borderRadius: BorderRadius.circular(999),
          onTap: () => showZProfile(context, ref),
          child: Badge(
            backgroundColor: referenceHeader
                ? (headerDark
                      ? const Color(0xFF7EB2FF)
                      : const Color(0xFF2442A8))
                : null,
            textColor: referenceHeader
                ? (headerDark ? const Color(0xFF06101F) : Colors.white)
                : null,
            isLabelVisible: unread > 0,
            label: Text(unread > 99 ? '99+' : '$unread'),
            child: referenceHeader
                ? ZAvatarRing(
                    background: headerDark
                        ? headerTheme.colorScheme.surface
                        : Colors.white,
                    ring: 2,
                    gap: 4,
                    child: TeacherAvatar(
                      photoUrl: ref
                          .watch(teacherProfileProvider)
                          .maybeWhen(
                            data: (p) => p.photoUrl,
                            orElse: () => null,
                          ),
                      radius: 16,
                    ),
                  )
                : TeacherAvatar(
                    photoUrl: ref
                        .watch(teacherProfileProvider)
                        .maybeWhen(data: (p) => p.photoUrl, orElse: () => null),
                    radius: 16,
                  ),
          ),
        ),
      ),
    );
  }
}

/// Full-screen account panel (Drive-style): Profile header, notifications
/// with See all, appearance, settings and logout. Close sits top-right.
void showZProfile(BuildContext context, WidgetRef ref) {
  Navigator.of(context, rootNavigator: true).push<void>(
    MaterialPageRoute(
      fullscreenDialog: true,
      builder: (_) => const _ProfileScreen(),
    ),
  );
}

class _ProfileScreen extends ConsumerWidget {
  const _ProfileScreen();

  static String _roleLabel(String role) => switch (role) {
    'adviser' => 'Adviser',
    'subject_teacher' => 'Subject Teacher',
    'adm_coordinator' => 'ADM Coordinator',
    'guidance_counselor' => 'Guidance Counselor',
    'record_keeper' => 'Record Keeper',
    'registrar' => 'Registrar',
    'principal' => 'Principal',
    'nurse' => 'Nurse',
    _ => 'Staff',
  };

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final profile = ref.watch(teacherProfileProvider);
    final role = ref.watch(authProvider).role;
    final isAdviser = ref
        .watch(overviewProvider)
        .maybeWhen(
          data: (d) => d['isAdviser'] == true,
          orElse: () => role == 'adviser',
        );
    return StaffProfileScreen(
      branded: true,
      data: StaffProfileData(
        name: profile.maybeWhen(
          data: (p) => p.fullName,
          orElse: () => 'Account',
        ),
        photoUrl: profile.maybeWhen(
          data: (p) => p.photoUrl,
          orElse: () => null,
        ),
        roleLabel: _roleLabel(role ?? ''),
        inbox: ref.watch(notificationsProvider),
        onSeeAll: (ctx) => showZNotifications(ctx, ref),
        settingsPath: '/teacher/more',
        notificationTitle: teacherNotificationTitle,
        notificationTarget: (n) =>
            teacherNotificationTarget(n, isAdviser: isAdviser),
        emptySubtitle: 'Referral updates, absent alerts, and meeting reminders appear here.',
      ),
    );
  }
}
