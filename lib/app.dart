import 'dart:async';

import 'package:flutter/foundation.dart';
import 'package:flutter/physics.dart';
import 'package:flutter/services.dart' show MethodChannel;
import 'package:material_ui/material_ui.dart';
import 'package:provider/provider.dart';

import 'core/usage_tracker.dart';
import 'core/ui/app_ui.dart' show AppHaptics;
import 'core/models/academic_term.dart';
import 'features/schedule/cat_profile.dart';
import 'features/announcements/announcement_ui.dart';
import 'features/update/update_preferences.dart';
import 'core/schedule/sync_window.dart';
import 'core/storage/settings_store.dart';
import 'core/widgets/widget_bridge.dart';
import 'core/widgets/widget_data.dart';
import 'data/electricity_service.dart';
import 'data/academic_service.dart';
import 'data/exam_schedule_service.dart';
import 'data/exam_refresh.dart';
import 'data/schedule_service.dart';
import 'features/aiclass/data/ai_class_store.dart';
import 'features/aiclass/data/ai_reminder_scheduler.dart';
import 'features/aiclass/domain/ai_notice.dart';
import 'features/sports/data/sports_attendance_store.dart';
import 'features/sports/domain/sports_attendance.dart';
import 'features/tasks/task_store.dart';
import 'features/tasks/tasks.dart';
import 'features/schedule/insights.dart';
import 'theme/app_background.dart';
import 'theme/appearance.dart';
import 'features/schedule/schedule_screen.dart';
import 'features/settings/settings_screen.dart';
import 'features/setup/setup_screen.dart';
import 'features/study/study_screen.dart';
import 'theme/app_theme.dart';
import 'theme/liquid_glass.dart';
import 'theme/liquid_navigation.dart';

part 'main_shell.dart';

class NewClassApp extends StatefulWidget {
  const NewClassApp({
    super.key,
    required this.store,
    required this.electricityService,
    required this.scheduleService,
    required this.widgets,
    this.enablePlatformServices = true,
    this.now = DateTime.now,
    this.usage,
    this.aiClass,
    this.sportsAttendance,
  });

  final SettingsStore store;
  final ElectricityService electricityService;
  final ScheduleService scheduleService;
  final WidgetPublisher widgets;
  final bool enablePlatformServices;
  final UsageTracker? usage;
  final DateTime Function() now;
  final AiClassStore? aiClass;
  final SportsAttendanceStore? sportsAttendance;

  @override
  State<NewClassApp> createState() => _NewClassAppState();
}

enum _MainTab { today, week, study, settings }

typedef _Destination = ({_MainTab main});

class _NewClassAppState extends State<NewClassApp> with WidgetsBindingObserver {
  final _destination = ValueNotifier<_Destination>((main: _MainTab.today));
  final GlobalKey<NavigatorState> _navigatorKey = GlobalKey<NavigatorState>();
  StreamSubscription<Uri?>? _widgetClickSubscription;

  final _taskShares = TaskShareReceiver();
  late final AiClassStore _aiClass;
  late final bool _ownsAiClass;
  late final SportsAttendanceStore _sportsAttendance;
  late final bool _ownsSportsAttendance;
  late final _academic = AcademicService(
    store: widget.store,
    clock: widget.now,
  );
  late final _examSchedules = ExamScheduleService(
    store: widget.store,
    clock: widget.now,
  );
  Timer? _morningSync;
  Timer? _aiPeriodic;
  bool _foregroundChecksRunning = false;
  int? _lastRevision;
  bool _aiHomeworkRequested = false;
  bool _aiHomeworkSyncing = false;
  bool _sportsMirrorRequested = false;
  bool _sportsMirrorSyncing = false;

  void _onIdentityChanged() {
    if (_lastRevision == widget.store.revision) return;
    _lastRevision = widget.store.revision;
    _armMorningSync();
    unawaited(syncTasks(widget.store).catchError((_) {}));
  }

  void _refreshPlanner() {
    if (!widget.enablePlatformServices) return;
    _lastRevision = null;
    _onIdentityChanged();
  }

  void _onAiClassChanged() {
    if (!mounted || !_aiClass.isLoaded) return;
    _aiHomeworkRequested = true;
    if (_aiHomeworkSyncing) return;
    unawaited(_drainAiHomework());
  }

  Future<void> _drainAiHomework() async {
    _aiHomeworkSyncing = true;
    try {
      while (mounted && _aiHomeworkRequested) {
        _aiHomeworkRequested = false;
        if (!_aiClass.isLoaded) continue;
        final messages = List<AiNotice>.of(_aiClass.messages);
        if (messages.isEmpty) continue;
        final tasks = TaskStore.of(widget.store);
        final owner = tasks.session;
        if (owner.key.isEmpty) continue;
        try {
          await tasks.importAiHomework(messages, owner: owner);
        } catch (_) {
          // A changed account discards this snapshot; a later store update
          // retries against the current account. Never duplicate a reward.
        }
      }
    } finally {
      _aiHomeworkSyncing = false;
    }
  }

  void _onSportsAttendanceChanged() {
    if (!mounted ||
        !_sportsAttendance.isLoaded ||
        _sportsAttendance.lastSyncAt == null) {
      return;
    }
    _sportsMirrorRequested = true;
    if (_sportsMirrorSyncing) return;
    unawaited(_drainSportsAttendance());
  }

  Future<void> _drainSportsAttendance() async {
    _sportsMirrorSyncing = true;
    try {
      while (mounted && _sportsMirrorRequested) {
        _sportsMirrorRequested = false;
        if (!_sportsAttendance.isLoaded ||
            _sportsAttendance.lastSyncAt == null) {
          continue;
        }
        final tasks = List<SportsAttendanceTask>.of(_sportsAttendance.tasks);
        final store = TaskStore.of(widget.store);
        final owner = store.session;
        if (owner.key.isEmpty) continue;
        try {
          await store.importSportsAttendance(tasks, owner: owner);
        } catch (_) {
          // 账号变化或写入失败时丢弃本次镜像；下一次存储通知会重试。
        }
      }
    } finally {
      _sportsMirrorSyncing = false;
    }
  }

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
    _ownsAiClass = widget.aiClass == null;
    late final AiReminderScheduler aiReminderScheduler;
    late final SportsAttendanceReminderScheduler sportsReminderScheduler;
    if (widget.enablePlatformServices) {
      final local = LocalAiReminderScheduler();
      aiReminderScheduler = local;
      sportsReminderScheduler = local;
    } else {
      const noop = NoopAiReminderScheduler();
      aiReminderScheduler = noop;
      sportsReminderScheduler = noop;
    }
    _aiClass =
        widget.aiClass ??
        AiClassStore(
          settings: widget.store,
          scheduler: aiReminderScheduler,
          now: widget.now,
        );
    _ownsSportsAttendance = widget.sportsAttendance == null;
    _sportsAttendance =
        widget.sportsAttendance ??
        SportsAttendanceStore(
          settings: widget.store,
          scheduler: sportsReminderScheduler,
          now: widget.now,
        );
    _sportsAttendance.addListener(_onSportsAttendanceChanged);
    _aiClass.addListener(_onAiClassChanged);
    if (_aiClass.isLoaded && _aiClass.messages.isNotEmpty) {
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (mounted) _onAiClassChanged();
      });
    }
    if (widget.enablePlatformServices) {
      widget.store.addListener(_onIdentityChanged);
      unawaited(_aiClass.initialize());
      unawaited(_sportsAttendance.initialize());
      if (_mobile) {
        _aiPeriodic = Timer.periodic(AiClassStore.autoSyncInterval, (_) {
          if (mounted &&
              WidgetsBinding.instance.lifecycleState ==
                  AppLifecycleState.resumed) {
            unawaited(_aiClass.refreshIfStale());
            unawaited(_sportsAttendance.refreshIfStale());
          }
        });
      }
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (!mounted) return;
        if (_mobile) {
          unawaited(syncWidgetPalette());
        }
        _refreshPlanner();
        unawaited(_initPlatform());
        _checkForUpdates();
      });
    }
  }

  static const _launch = MethodChannel('newclass/launch');
  bool get _ios => !kIsWeb && defaultTargetPlatform == TargetPlatform.iOS;
  bool get _mobile =>
      _ios || (!kIsWeb && defaultTargetPlatform == TargetPlatform.android);

  Future<void> _initPlatform() async {
    if (!_mobile) return;
    _taskShares.start(_navigatorKey, widget.store);
    try {
      if (_ios) {
        _launch.setMethodCallHandler((call) async {
          if (mounted && call.method == 'open' && call.arguments is String) {
            _applyWidgetUri(Uri.tryParse(call.arguments as String));
          }
        });
        final initial = await _launch.invokeMethod<String>('ready');
        if (mounted && initial != null) _applyWidgetUri(Uri.tryParse(initial));
      } else {
        var receivedClick = false;
        _widgetClickSubscription = widgetClickStream().listen((uri) {
          if (!mounted || uri == null) return;
          receivedClick = true;
          _applyWidgetUri(uri);
        });
        final initial = await initialWidgetLaunch();
        if (!mounted) return;
        if (!receivedClick) _applyWidgetUri(initial);
      }
    } catch (_) {}
    try {
      await widget.store.reloadCaches(publish: true);
    } catch (_) {}
    if (widget.store.isConfigured) {
      _refreshScheduleSilently(reload: false);
    }
  }

  void _checkForUpdates() {
    if (!widget.enablePlatformServices || !_mobile) return;
    final context = _navigatorKey.currentContext;
    if (context == null || !context.mounted) return;
    unawaited(_runForegroundChecks(context));
  }

  Future<void> _runForegroundChecks(BuildContext context) async {
    if (_foregroundChecksRunning) return;
    _foregroundChecksRunning = true;
    try {
      try {
        await checkAutomaticUpdate(context);
      } catch (_) {
        // A failed update check must not block a remote announcement.
      }
      if (mounted && context.mounted) {
        await checkAutomaticAnnouncement(context);
      }
    } finally {
      _foregroundChecksRunning = false;
    }
  }

  void _armMorningSync() {
    _morningSync?.cancel();
    if (!widget.store.isConfigured || !widget.enablePlatformServices) return;
    _morningSync = Timer(ScheduleWindow.untilMorning(widget.now()), () {
      if (!mounted) return;
      if (WidgetsBinding.instance.lifecycleState == AppLifecycleState.resumed) {
        _refreshScheduleSilently();
      }
    });
  }

  void _refreshScheduleSilently({bool reload = true}) {
    if (!widget.enablePlatformServices ||
        !_mobile ||
        !widget.store.isConfigured) {
      return;
    }
    _armMorningSync();
    unawaited(
      (reload ? widget.store.reloadCaches() : Future<void>.value())
          .then((_) => widget.scheduleService.maybeDailySilentSync())
          .catchError((_) => false)
          .then((_) async {
            if (mounted && widget.store.isConfigured) {
              await refreshDailyExams(
                _academic,
                clock: widget.now,
                reload: reload,
              );
            }
            if (mounted && widget.store.isConfigured) {
              await _examSchedules.refreshIfStale(
                term:
                    widget.store.schedule?.semester ??
                    AcademicTerm.current(widget.now()),
              );
            }
          }),
    );
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    if (state == AppLifecycleState.resumed) {
      _refreshPlanner();
      _refreshScheduleSilently();
      unawaited(_aiClass.refreshIfStale());
      unawaited(_sportsAttendance.refreshIfStale());
      _checkForUpdates();
    }
  }

  void _applyWidgetUri(Uri? uri) {
    if (uri?.scheme != 'newclass') return;
    final previous = _destination.value;
    _destination.value = switch (uri!.host) {
      'schedule' || 'cat' => (main: _MainTab.today),
      'study' => (main: _MainTab.study),
      'week' => (main: _MainTab.week),
      'settings' => (main: _MainTab.settings),
      _ => previous,
    };
    if (!widget.store.isConfigured) return;
    if (const {'changes', 'tasks', 'cat'}.contains(uri.host)) {
      unawaited(_openPlanner(uri.host));
    }
  }

  Future<void> _openPlanner(String host) async {
    await widget.store.reloadCaches();
    final navigator = _navigatorKey.currentState;
    if (!mounted || navigator == null || !widget.store.isConfigured) return;
    await navigator.push(
      MaterialPageRoute<void>(
        builder: (_) => switch (host) {
          'changes' => const ChangesPage(),
          'cat' => const CatProfilePage(),
          _ => const TasksPage(),
        },
      ),
    );
  }

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    _morningSync?.cancel();
    _aiPeriodic?.cancel();
    widget.store.removeListener(_onIdentityChanged);
    _aiClass.removeListener(_onAiClassChanged);
    _sportsAttendance.removeListener(_onSportsAttendanceChanged);
    _taskShares.dispose();
    _widgetClickSubscription?.cancel();
    if (_ownsAiClass) _aiClass.dispose();
    if (_ownsSportsAttendance) _sportsAttendance.dispose();
    if (_ios && widget.enablePlatformServices) {
      _launch.setMethodCallHandler(null);
    }
    _academic.dispose();
    _examSchedules.dispose();
    _destination.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    return MultiProvider(
      providers: [
        ChangeNotifierProvider<SettingsStore>.value(value: widget.store),
        ChangeNotifierProvider<AiClassStore>.value(value: _aiClass),
        ChangeNotifierProvider<SportsAttendanceStore>.value(
          value: _sportsAttendance,
        ),
        Provider<ElectricityService>.value(value: widget.electricityService),
        ChangeNotifierProvider<AcademicService>.value(value: _academic),
        ChangeNotifierProvider<ExamScheduleService>.value(
          value: _examSchedules,
        ),
        Provider<ScheduleService>.value(value: widget.scheduleService),
        Provider<WidgetPublisher>.value(value: widget.widgets),
      ],
      child: ValueListenableBuilder<String>(
        valueListenable: appPalette,
        builder: (_, palette, _) => MaterialApp(
          title: '安小信课表',
          debugShowCheckedModeBanner: false,
          navigatorKey: _navigatorKey,
          theme: AppTheme.light(palette),
          darkTheme: AppTheme.dark(palette),
          themeMode: ThemeMode.system,
          locale: const Locale('zh', 'CN'),
          supportedLocales: const [Locale('zh', 'CN'), Locale('en')],
          localizationsDelegates: GlobalMaterialLocalizations.delegates,
          home: _RootGate(destination: _destination, now: widget.now),
        ),
      ),
    );
  }
}

class _RootGate extends StatelessWidget {
  const _RootGate({required this.destination, required this.now});

  final DateTime Function() now;

  final ValueNotifier<_Destination> destination;

  @override
  Widget build(BuildContext context) {
    return Selector<SettingsStore, bool>(
      selector: (_, store) => store.isConfigured,
      builder: (context, configured, _) {
        return AnimatedSwitcher(
          duration: MediaQuery.disableAnimationsOf(context)
              ? Duration.zero
              : const Duration(milliseconds: 350),
          switchInCurve: Curves.easeOutCubic,
          switchOutCurve: Curves.easeInCubic,
          child: configured
              ? _MainShell(
                  key: const ValueKey('main'),
                  destination: destination,
                  now: now,
                )
              : const SetupScreen(key: ValueKey('setup')),
        );
      },
    );
  }
}
