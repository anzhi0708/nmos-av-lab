import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_localizations/flutter_localizations.dart'
    hide GlobalMaterialLocalizations, GlobalCupertinoLocalizations;
import 'package:material_ui/material_ui.dart';
import 'package:media_kit/media_kit.dart';

import 'package:nmos_core/nmos_core.dart' show RegistrationState;
import 'package:nmos_ui/nmos_ui.dart';

import 'display_controller.dart';
import 'strings.dart';
import 'ui/diagnostics_page.dart';
import 'ui/displays_page.dart';
import 'ui/logs_page.dart';
import 'ui/network_page.dart';
import 'ui/receivers_page.dart';
import 'ui/settings_page.dart';

final displayControllerProvider = Provider<DisplayController>((ref) {
  final controller = DisplayController();
  ref.onDispose(controller.dispose);
  return controller;
});

void main() {
  WidgetsFlutterBinding.ensureInitialized();
  MediaKit.ensureInitialized();
  runApp(const ProviderScope(child: DisplayApp()));
}

class DisplayApp extends ConsumerStatefulWidget {
  const DisplayApp({super.key});

  @override
  ConsumerState<DisplayApp> createState() => _DisplayAppState();
}

class _DisplayAppState extends ConsumerState<DisplayApp> {
  @override
  void initState() {
    super.initState();
    Future.microtask(() {
      ref.read(displayControllerProvider).init();
    });
  }

  @override
  Widget build(BuildContext context) {
    final controller = ref.watch(displayControllerProvider);
    return ListenableBuilder(
      listenable: controller,
      builder: (context, _) {
        final strings = DisplayStrings(controller.locale);
        return MaterialApp(
          title: 'NMOS AV Lab Display',
          debugShowCheckedModeBanner: false,
          theme: buildNmosTheme(Brightness.light),
          darkTheme: buildNmosTheme(Brightness.dark),
          themeMode: controller.themeMode == 'light' ? ThemeMode.light : ThemeMode.dark,
          locale: Locale(controller.locale),
          supportedLocales: const [Locale('en'), Locale('zh'), Locale('ko')],
          localizationsDelegates: const [
            GlobalMaterialLocalizations.delegate,
            GlobalWidgetsLocalizations.delegate,
          ],
          home: DisplayShell(controller: controller, strings: strings),
        );
      },
    );
  }
}

class DisplayShell extends StatefulWidget {
  const DisplayShell({super.key, required this.controller, required this.strings});

  final DisplayController controller;
  final DisplayStrings strings;

  @override
  State<DisplayShell> createState() => _DisplayShellState();
}

class _DisplayShellState extends State<DisplayShell> {
  int _index = 0;

  @override
  Widget build(BuildContext context) {
    final controller = widget.controller;
    final strings = widget.strings;
    final theme = Theme.of(context);

    if (!controller.initialized) {
      return Scaffold(
        body: Center(
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              const SizedBox(width: 32, height: 32, child: CircularProgressIndicator()),
              const SizedBox(height: 16),
              Text('Starting NMOS Display...', style: theme.textTheme.titleMedium),
              const SizedBox(height: 6),
              const Text('Initializing MulticastLock, Node APIs and Receivers'),
            ],
          ),
        ),
      );
    }

    final pages = [
      DisplaysPage(controller: controller, strings: strings),
      ReceiversPage(controller: controller, strings: strings),
      NetworkPage(controller: controller, strings: strings),
      DiagnosticsPage(controller: controller, strings: strings),
      LogsPage(controller: controller, strings: strings),
      SettingsPage(controller: controller, strings: strings),
    ];

    final connected = controller.registrationState == RegistrationState.registered;

    return Scaffold(
      appBar: AppBar(
        toolbarHeight: 56,
        titleSpacing: 14,
        title: Row(
          children: [
            const Icon(Icons.cast_connected_outlined, color: NmosColors.accent, size: 22),
            const SizedBox(width: 8),
            Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              mainAxisSize: MainAxisSize.min,
              children: [
                Text(
                  controller.nodeLabel,
                  style: theme.textTheme.titleSmall?.copyWith(fontWeight: FontWeight.w700),
                ),
                Row(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    StatusDot(
                      color: connected ? NmosColors.ok : NmosColors.warning,
                      size: 7,
                      pulse: connected,
                    ),
                    const SizedBox(width: 5),
                    Text(
                      connected ? strings.t('online') : strings.t('offline'),
                      style: theme.textTheme.labelSmall?.copyWith(
                        color: connected ? NmosColors.ok : NmosColors.warning,
                        letterSpacing: 0.8,
                        fontWeight: FontWeight.w700,
                      ),
                    ),
                    const SizedBox(width: 8),
                    Text(
                      controller.advertisedIp.isEmpty ? '-' : controller.advertisedIp,
                      style: theme.textTheme.labelSmall,
                    ),
                  ],
                ),
              ],
            ),
          ],
        ),
        actions: [
          Padding(
            padding: const EdgeInsets.only(right: 12),
            child: Center(
              child: StateBadge(
                label: 'IS-04 / IS-05',
                color: NmosColors.accent,
              ),
            ),
          ),
        ],
      ),
      body: pages[_index],
      bottomNavigationBar: NavigationBar(
        selectedIndex: _index,
        onDestinationSelected: (i) => setState(() => _index = i),
        height: 64,
        labelBehavior: NavigationDestinationLabelBehavior.alwaysShow,
        destinations: [
          NavigationDestination(
            icon: const Icon(Icons.grid_view_outlined),
            selectedIcon: const Icon(Icons.grid_view),
            label: strings.t('tab_displays'),
          ),
          NavigationDestination(
            icon: const Icon(Icons.tv_outlined),
            selectedIcon: const Icon(Icons.tv),
            label: strings.t('tab_receivers'),
          ),
          NavigationDestination(
            icon: const Icon(Icons.wifi_outlined),
            selectedIcon: const Icon(Icons.wifi),
            label: strings.t('tab_network'),
          ),
          NavigationDestination(
            icon: const Icon(Icons.monitor_heart_outlined),
            selectedIcon: const Icon(Icons.monitor_heart),
            label: strings.t('tab_diagnostics'),
          ),
          NavigationDestination(
            icon: const Icon(Icons.article_outlined),
            selectedIcon: const Icon(Icons.article),
            label: strings.t('tab_logs'),
          ),
          NavigationDestination(
            icon: const Icon(Icons.settings_outlined),
            selectedIcon: const Icon(Icons.settings),
            label: strings.t('tab_settings'),
          ),
        ],
      ),
    );
  }
}
