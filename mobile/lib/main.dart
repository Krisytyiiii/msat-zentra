// Zentra mobile entry — Adviser + Subject Teacher app.
// Reuses the SAME Express + Prisma API as the Next.js web app.
// Run: flutter run --dart-define=API_BASE_URL=http://10.0.2.2:4000

import 'dart:async';
import 'dart:io';

import 'package:firebase_messaging/firebase_messaging.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:hive_flutter/hive_flutter.dart';
import 'package:path_provider/path_provider.dart';

import 'core/api_client.dart';
import 'core/auto_sync.dart';
import 'core/cache/cache_warmup.dart';
import 'core/cache/document_cache.dart';
import 'core/cache/query_cache.dart';
import 'core/config.dart';
import 'core/notifications.dart' show notificationsProvider;
import 'core/push_service.dart';
import 'core/session.dart' show authProvider, termProvider;
import 'core/sync_outbox.dart';
import 'design/theme.dart';
import 'design/splash_screen.dart';
import 'design/theme_mode.dart'
    show openThemeSettingsBox, themeSettingsProvider;
import 'dev_preview/device_preview_host.dart';
import 'features/app_router.dart';

Future<void> main() async {
  WidgetsFlutterBinding.ensureInitialized();
  await Hive.initFlutter();
  await Hive.openBox(AppConfig.termScopeBox);
  await Hive.openBox(AppConfig.portalBox);
  await Hive.openBox(AppConfig.outboxBox);
  await Hive.openBox(AppConfig.cacheBox);
  await Hive.openBox(AppConfig.bamaBox);
  await Hive.openBox(AppConfig.saveHistoryBox);
  await Hive.openBox(AppConfig.queryCacheBox);
  await Hive.openBox(AppConfig.documentCacheBox);
  await openThemeSettingsBox();
  // Read cache: installed before runApp so every ApiClient built later adds
  // the interceptor. A cold start can then paint the landing screen from disk.
  final readCache = QueryCache(
    box: Hive.box(AppConfig.queryCacheBox),
    portalBox: Hive.box(AppConfig.portalBox),
    termBox: Hive.box(AppConfig.termScopeBox),
    schema: AppConfig.queryCacheSchema,
  );
  if (AppConfig.queryCacheEnabled) {
    await readCache.pruneOnBoot();
    QueryCache.install(readCache);
    await _installDocumentCache();
  }
  // Must be registered before runApp; the OS may deliver a background frame
  // as soon as the process starts.
  FirebaseMessaging.onBackgroundMessage(zentraPushBackgroundHandler);
  runApp(const ProviderScope(child: ZentraApp()));
}

/// Opens the offline PDF store. A missing support directory or a filesystem
/// failure leaves documents online-only instead of blocking startup.
Future<void> _installDocumentCache() async {
  try {
    final support = await getApplicationSupportDirectory();
    final directory = Directory(
      '${support.path}${Platform.pathSeparator}zentra-docs',
    );
    final documents = DocumentCache(
      indexBox: Hive.box(AppConfig.documentCacheBox),
      portalBox: Hive.box(AppConfig.portalBox),
      directory: directory,
      schema: AppConfig.documentCacheSchema,
    );
    await documents.prune();
    DocumentCache.install(documents);
  } catch (_) {
    DocumentCache.install(null);
  }
}

class ZentraApp extends ConsumerStatefulWidget {
  const ZentraApp({super.key});

  @override
  ConsumerState<ZentraApp> createState() => _ZentraAppState();
}

class _ZentraAppState extends ConsumerState<ZentraApp>
    with WidgetsBindingObserver {
  Timer? _warmTimer;
  DateTime? _pausedAt;

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
    WidgetsBinding.instance.addPostFrameCallback((_) {
      _bootPush();
      _scheduleWarmup();
    });
  }

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    _warmTimer?.cancel();
    super.dispose();
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    if (state == AppLifecycleState.paused) {
      _pausedAt = DateTime.now();
      return;
    }
    if (state != AppLifecycleState.resumed) return;
    final pausedAt = _pausedAt;
    _pausedAt = null;
    // A quick app switch should not throw away a screen that was just loaded.
    // After a real pause, every entry revalidates when it is next read.
    if (pausedAt == null ||
        DateTime.now().difference(pausedAt) > const Duration(seconds: 15)) {
      QueryCache.active?.markResumed();
      // The inbox is the one read that can change while the app is closed;
      // refresh the badge even when no push was delivered.
      ref.invalidate(notificationsProvider);
    }
    _scheduleWarmup();
  }

  /// Debounced so a login + term selection + lazy role restore only warms the
  /// final scope once.
  void _scheduleWarmup() {
    _warmTimer?.cancel();
    _warmTimer = Timer(const Duration(milliseconds: 900), () {
      if (mounted) unawaited(_warmCache());
    });
  }

  Future<void> _warmCache() async {
    final auth = ref.read(authProvider);
    if (!auth.loggedIn) return;
    final portal = auth.portal ?? 'staff';
    final term = portal == 'staff' ? ref.read(termProvider) : null;
    if (portal == 'staff' && auth.role != 'adm_coordinator' && term == null) {
      return;
    }
    final box = Hive.box(AppConfig.portalBox);
    await CacheWarmup.run(
      api: ref.read(apiClientProvider),
      userId: QueryCache.active?.userId,
      role: auth.role,
      portal: portal,
      termId: portal == 'staff' ? term?.id : box.get('termId')?.toString(),
      childId: box.get('childId')?.toString(),
    );
  }

  /// Boots FCM after the router exists, then replays a tap that cold-started
  /// the app (deep link into the exact screen the notification points at).
  Future<void> _bootPush() async {
    PushService.instance.attach(
      api: ref.read(apiClientProvider),
      navigate: (route) => ref.read(routerProvider).go(route),
      onNotification: (_) {
        // The push payload invalidated the read cache; drop the mounted inbox
        // query too so the unread badge updates without waiting for a refetch.
        if (!mounted) return;
        ref.invalidate(notificationsProvider);
      },
    );
    await PushService.instance.start();
    final initial = await PushService.instance.takeInitialRoute();
    if (initial != null && mounted) {
      ref.read(routerProvider).go(initial);
    }
  }

  @override
  Widget build(BuildContext context) {
    // Signing in (or restoring a session) registers this device for pushes.
    ref.listen(authProvider, (previous, next) {
      if (next.loggedIn && next.role != null) {
        PushService.instance.register();
      }
      if (next.loggedIn) _scheduleWarmup();
    });
    ref.listen(termProvider, (previous, next) {
      if (next != null) _scheduleWarmup();
    });
    final router = ref.watch(routerProvider);
    final mode = ref.watch(themeSettingsProvider.select((s) => s.mode));
    final pending = Hive.box(AppConfig.outboxBox).listenable();
    return ValueListenableBuilder(
      valueListenable: pending,
      builder: (context, _, _) => MaterialApp.router(
        title: 'Zentra',
        debugShowCheckedModeBanner: false,
        // Web palette in both modes; the dark desk keeps the teacher shell
        // canvas (#050807) the web uses behind every staff board.
        theme: zLightTheme(),
        darkTheme: zDarkTheme(deskCanvas: true),
        themeMode: mode,
        routerConfig: router,
        builder: (context, child) {
          // The notice must live inside the app frame (and inside device
          // preview), otherwise it is positioned against the window and
          // spills past the screen edges, over the bottom navigation.
          final app = child ?? const SizedBox.shrink();
          // App-wide save queue: writes keep running while the user moves on,
          // and the Drive-style notice survives every screen change.
          final framed = devicePreviewEnabled
              ? DevicePreviewHost(child: app)
              : app;
          // Facebook-style opening: the mark settles in while the first frame
          // is built underneath, then dissolves into the app. AutoSync drains
          // queued offline work as soon as the connection returns.
          return SplashGate(child: AutoSync(child: framed));
        },
      ),
    );
  }
}

// Sync banner host — call Outbox.flush() on reconnect from a connectivity
// listener in Phase 5 (connectivity_plus). Kept here so Phase 0 compiles.
Future<int> flushPending(WidgetRef ref) => ref.read(outboxProvider).flush();
