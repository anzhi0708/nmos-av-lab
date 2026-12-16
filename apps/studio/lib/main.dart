// ignore_for_file: deprecated_member_use
import 'dart:async';

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_localizations/flutter_localizations.dart'
    hide GlobalMaterialLocalizations, GlobalCupertinoLocalizations;
import 'package:material_ui/material_ui.dart';
import 'package:media_kit/media_kit.dart';
import 'package:window_manager/legacy.dart';

import 'package:nmos_core/nmos_core.dart' show RegistrationState;
import 'package:nmos_ui/nmos_ui.dart';

import 'studio_controller.dart';
import 'ui/logs_page.dart';
import 'ui/network_page.dart';
import 'ui/overview_page.dart';
import 'ui/receivers_page.dart';
import 'ui/routing_page.dart';
import 'ui/senders_page.dart';
import 'ui/settings_page.dart';

final studioControllerProvider = Provider<StudioController>((ref) {
  final controller = StudioController();
  ref.onDispose(controller.dispose);
  return controller;
});

Future<void> main() async {
  WidgetsFlutterBinding.ensureInitialized();
  MediaKit.ensureInitialized();
  try {
    await windowManager.ensureInitialized();
    const options = WindowOptions(
      size: Size(1360, 860),
      minimumSize: Size(1080, 700),
      center: true,
      title: 'NMOS AV Lab Studio',
      titleBarStyle: TitleBarStyle.normal,
    );
    await windowManager.waitUntilReadyToShow(options, () async {
      await windowManager.show();
      await windowManager.focus();
    });
  } on Object catch (e) {
    debugPrint('window_manager unavailable: $e');
  }
  runApp(const ProviderScope(child: StudioApp()));
}

class StudioApp extends ConsumerStatefulWidget {
  const StudioApp({super.key});

  @override
  ConsumerState<StudioApp> createState() => _StudioAppState();
}

class _StudioAppState extends ConsumerState<StudioApp> with WindowListener {
  bool _closing = false;

  @override
  void onWindowClose() async {
    if (_closing) return;
    _closing = true;
    try {
      await ref.read(studioControllerProvider).shutdown();
    } finally {
      await windowManager.destroy();
    }
  }

  @override
  void dispose() {
    windowManager.removeListener(this);
    super.dispose();
  }

  @override
  void initState() {
    super.initState();
    windowManager.addListener(this);
    unawaited(windowManager.setPreventClose(true));
    Future.microtask(() {
      ref.read(studioControllerProvider).init();
    });
  }

  @override
  Widget build(BuildContext context) {
    final controller = ref.watch(studioControllerProvider);
    return ListenableBuilder(
      listenable: controller,
      builder: (context, _) {
        final themeMode = controller.themeMode == 'light' ? ThemeMode.light : ThemeMode.dark;
        return MaterialApp(
          title: 'NMOS AV Lab Studio',
          debugShowCheckedModeBanner: false,
          theme: buildNmosTheme(Brightness.light),
          darkTheme: buildNmosTheme(Brightness.dark),
          themeMode: themeMode,
          locale: const Locale('en'),
          supportedLocales: const [Locale('en'), Locale('zh'), Locale('ko')],
          localizationsDelegates: const [
            GlobalMaterialLocalizations.delegate,
            GlobalWidgetsLocalizations.delegate,
          ],
          home: StudioShell(controller: controller),
        );
      },
    );
  }
}

class StudioShell extends StatefulWidget {
  const StudioShell({super.key, required this.controller});

  final StudioController controller;

  @override
  State<StudioShell> createState() => _StudioShellState();
}

class _StudioShellState extends State<StudioShell> {
  int _index = 0;

  static const _destinations = [
    NavigationRailDestination(icon: Icon(Icons.dashboard_outlined), selectedIcon: Icon(Icons.dashboard), label: Text('Overview')),
    NavigationRailDestination(icon: Icon(Icons.sensors_outlined), selectedIcon: Icon(Icons.sensors), label: Text('Senders')),
    NavigationRailDestination(icon: Icon(Icons.tv_outlined), selectedIcon: Icon(Icons.tv), label: Text('Receivers')),
    NavigationRailDestination(icon: Icon(Icons.grid_on_outlined), selectedIcon: Icon(Icons.grid_on), label: Text('Routing')),
    NavigationRailDestination(icon: Icon(Icons.lan_outlined), selectedIcon: Icon(Icons.lan), label: Text('Network')),
    NavigationRailDestination(icon: Icon(Icons.article_outlined), selectedIcon: Icon(Icons.article), label: Text('Logs')),
    NavigationRailDestination(icon: Icon(Icons.settings_outlined), selectedIcon: Icon(Icons.settings), label: Text('Settings')),
  ];

  @override
  Widget build(BuildContext context) {
    final controller = widget.controller;
    final theme = Theme.of(context);
    if (!controller.initialized) {
      return Scaffold(
        body: Center(
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              const SizedBox(width: 32, height: 32, child: CircularProgressIndicator()),
              const SizedBox(height: 16),
              Text('Starting NMOS AV Lab Studio...', style: theme.textTheme.titleMedium),
              const SizedBox(height: 6),
              const Text('Initializing interfaces, FFmpeg probe and embedded Node APIs'),
            ],
          ),
        ),
      );
    }
    final page = switch (_index) {
      0 => OverviewPage(controller: controller),
      1 => SendersPage(controller: controller),
      2 => ReceiversPage(controller: controller),
      3 => RoutingPage(controller: controller),
      4 => NetworkPage(controller: controller),
      5 => LogsPage(controller: controller),
      _ => SettingsPage(controller: controller),
    };
    return Scaffold(
      body: Row(
        children: [
          NavigationRail(
            destinations: _destinations,
            selectedIndex: _index,
            onDestinationSelected: (i) => setState(() => _index = i),
            labelType: NavigationRailLabelType.all,
            leading: Padding(
              padding: const EdgeInsets.only(top: 12, bottom: 8),
              child: Column(
                children: [
                  const Icon(Icons.hub_outlined, color: NmosColors.accent, size: 28),
                  const SizedBox(height: 4),
                  Text('NMOS', style: theme.textTheme.labelSmall?.copyWith(fontWeight: FontWeight.w800, letterSpacing: 1.2)),
                ],
              ),
            ),
            trailing: Expanded(
              child: Align(
                alignment: Alignment.bottomCenter,
                child: Padding(
                  padding: const EdgeInsets.only(bottom: 12),
                  child: Column(
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      StatusDot(
                        color: controller.registrationState == RegistrationState.registered
                            ? NmosColors.ok
                            : NmosColors.warning,
                        pulse: controller.registrationState == RegistrationState.registered,
                      ),
                      const SizedBox(height: 4),
                      Text('IS-04', style: theme.textTheme.labelSmall),
                      Text('IS-05', style: theme.textTheme.labelSmall),
                    ],
                  ),
                ),
              ),
            ),
          ),
          VerticalDivider(width: 1, color: theme.dividerColor),
          Expanded(
            child: Column(
              children: [
                _TopBar(controller: controller),
                Expanded(child: page),
              ],
            ),
          ),
        ],
      ),
    );
  }
}

class _TopBar extends StatelessWidget {
  const _TopBar({required this.controller});

  final StudioController controller;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final connected = controller.registrationState == RegistrationState.registered;
    return Container(
      height: 48,
      padding: const EdgeInsets.symmetric(horizontal: 18),
      decoration: BoxDecoration(
        color: theme.colorScheme.surface,
        border: Border(bottom: BorderSide(color: theme.dividerColor)),
      ),
      child: Row(
        children: [
          Text('NMOS AV Lab Studio', style: theme.textTheme.titleSmall?.copyWith(fontWeight: FontWeight.w700)),
          const SizedBox(width: 16),
          StatusDot(color: connected ? NmosColors.ok : NmosColors.warning, pulse: connected),
          const SizedBox(width: 8),
          Expanded(
            child: Text(
              connected
                  ? 'Registry connected | ${controller.registryUrl}'
                  : controller.registryStateLabel,
              overflow: TextOverflow.ellipsis,
              style: theme.textTheme.bodySmall,
            ),
          ),
          StateBadge(label: 'WIN/LINUX', color: NmosColors.accent),
          const SizedBox(width: 8),
          StateBadge(label: 'IS-04 v1.3', color: NmosColors.idle),
          const SizedBox(width: 8),
          StateBadge(label: 'IS-05 v1.1', color: NmosColors.idle),
          const SizedBox(width: 8),
          StateBadge(label: 'RTP Multicast', color: NmosColors.idle),
        ],
      ),
    );
  }
}
