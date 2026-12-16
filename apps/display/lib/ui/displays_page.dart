import 'package:material_ui/material_ui.dart';
import 'package:media_kit_video/media_kit_video.dart';

import 'package:nmos_media/nmos_media.dart';
import 'package:nmos_ui/nmos_ui.dart';

import '../display_controller.dart';
import '../strings.dart';

class DisplaysPage extends StatelessWidget {
  const DisplaysPage({super.key, required this.controller, required this.strings});

  final DisplayController controller;
  final DisplayStrings strings;

  @override
  Widget build(BuildContext context) {
    final receivers = controller.displayReceivers;
    final focusedId = controller.focusedReceiverId;
    final fullscreen = controller.fullscreenReceiver;

    if (fullscreen && focusedId != null) {
      ReceiverInfo? target;
      for (final r in controller.receiverInfos) {
        if (r.id == focusedId) {
          target = r;
          break;
        }
      }
      if (target != null) {
        return _FullscreenView(controller: controller, view: target, strings: strings);
      }
    }

    final wall = Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        SectionPanel(
          title: strings.t('video_wall'),
          subtitle: strings.t('video_wall_help'),
          trailing: Row(
            mainAxisSize: MainAxisSize.min,
            children: [
              for (final n in const [1, 2, 4])
                Padding(
                  padding: const EdgeInsets.only(left: 6),
                  child: ChoiceChip(
                    label: Text('$n'),
                    selected: controller.viewCount == n,
                    onSelected: (_) => controller.setViewCount(n),
                  ),
                ),
            ],
          ),
          child: _WallGrid(
            controller: controller,
            receivers: receivers,
            strings: strings,
          ),
        ),
        const SizedBox(height: 10),
        SectionPanel(
          title: 'Display status',
          child: Column(
            children: [
              for (final r in controller.receiverInfos)
                Padding(
                  padding: const EdgeInsets.only(bottom: 6),
                  child: Row(
                    children: [
                      StatusDot(
                        color: r.playback.status == PlaybackStatus.playing
                            ? NmosColors.ok
                            : r.playback.status == PlaybackStatus.noSignal
                                ? NmosColors.warning
                                : NmosColors.idle,
                        pulse: r.playback.status == PlaybackStatus.playing,
                      ),
                      const SizedBox(width: 8),
                      Expanded(
                        child: Text(
                          '${r.label}  |  ${r.playback.status.name.toUpperCase()}'
                          '${r.stats != null ? '  |  ${r.stats!.bitrateKbps.toStringAsFixed(0)} kbps' : ''}',
                        ),
                      ),
                      StateBadge(
                        label: r.activeEnabled ? 'ACTIVE' : 'IDLE',
                        color: r.activeEnabled ? NmosColors.ok : NmosColors.idle,
                      ),
                    ],
                  ),
                ),
            ],
          ),
        ),
      ],
    );

    return LayoutBuilder(
      builder: (context, constraints) {
        final wide = constraints.maxWidth >= 820;
        if (!wide || receivers.length <= 1) {
          return ListView(padding: const EdgeInsets.all(12), children: [wall]);
        }
        // On wide screens show a 2-column wall for 2/4 receivers.
        return ListView(padding: const EdgeInsets.all(12), children: [wall]);
      },
    );
  }
}

class _WallGrid extends StatelessWidget {
  const _WallGrid({required this.controller, required this.receivers, required this.strings});

  final DisplayController controller;
  final List<ReceiverInfo> receivers;
  final DisplayStrings strings;

  @override
  Widget build(BuildContext context) {
    if (receivers.isEmpty) {
      return const Padding(
        padding: EdgeInsets.all(24),
        child: Center(child: Text('No Receivers')),
      );
    }
    final count = controller.viewCount;
    final cards = [
      for (final r in receivers) _DisplayTile(controller: controller, view: r, strings: strings),
    ];

    if (count == 1 || receivers.length == 1) {
      return cards.first;
    }
    // For 2 views: one column of two 16:9 tiles; for 4 views: 2x2 grid.
    if (count == 4 && receivers.length >= 3) {
      final rows = <Widget>[];
      for (var i = 0; i < cards.length; i += 2) {
        rows.add(
          Row(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Expanded(child: cards[i]),
              const SizedBox(width: 8),
              Expanded(child: i + 1 < cards.length ? cards[i + 1] : const SizedBox.shrink()),
            ],
          ),
        );
        rows.add(const SizedBox(height: 8));
      }
      return Column(children: rows);
    }
    // Two views (or 4 views but only 2 receivers): side by side on wide screens.
    return LayoutBuilder(
      builder: (context, constraints) {
        if (constraints.maxWidth >= 760) {
          return Row(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              for (var i = 0; i < cards.length; i++) ...[
                if (i > 0) const SizedBox(width: 8),
                Expanded(child: cards[i]),
              ],
            ],
          );
        }
        return Column(
          children: [
            for (var i = 0; i < cards.length; i++) ...[
              if (i > 0) const SizedBox(height: 8),
              cards[i],
            ],
          ],
        );
      },
    );
  }
}

class _DisplayTile extends StatelessWidget {
  const _DisplayTile({required this.controller, required this.view, required this.strings});

  final DisplayController controller;
  final ReceiverInfo view;
  final DisplayStrings strings;

  @override
  Widget build(BuildContext context) {
    final engine = controller.mediaEngine;
    final raw = engine?.controllerFor(view.id);
    final videoController = raw is VideoController ? raw : null;
    final focused = controller.focusedReceiverId == view.id;
    final snap = view.playback;
    final statusLabel = switch (snap.status) {
      PlaybackStatus.playing => strings.t('playing'),
      PlaybackStatus.noSignal => strings.t('no_signal'),
      PlaybackStatus.connecting => strings.t('connecting'),
      PlaybackStatus.error => strings.t('error'),
      PlaybackStatus.idle => strings.t('idle'),
    };
    final sender = view.active.senderId;

    return GestureDetector(
      onTap: () => controller.setFocusedReceiver(view.id),
      child: Container(
        decoration: BoxDecoration(
          borderRadius: BorderRadius.circular(10),
          border: Border.all(
            color: focused ? NmosColors.accent : Theme.of(context).dividerColor,
            width: focused ? 1.5 : 1,
          ),
        ),
        padding: const EdgeInsets.all(6),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          mainAxisSize: MainAxisSize.min,
          children: [
            SignalSurface(
              title: view.label,
              subtitle: sender == null
                  ? 'No Sender assigned'
                  : 'Sender ${sender.substring(0, 8)} | H.264',
              playing: snap.status == PlaybackStatus.playing,
              noSignal: snap.status == PlaybackStatus.error || snap.status == PlaybackStatus.noSignal ||
                  (view.activeEnabled && snap.status == PlaybackStatus.connecting),
              statusLabel: statusLabel,
              video: videoController == null
                  ? null
                  : Video(
                      controller: videoController,
                      controls: NoVideoControls,
                      wakelock: false,
                      pauseUponEnteringBackgroundMode: false,
                    ),
            ),
            const SizedBox(height: 6),
            Row(
              children: [
                Expanded(
                  child: Text(
                    view.stats == null
                        ? (view.activeEnabled ? 'Waiting for RTP packets' : 'Not connected')
                        : '${view.stats!.bitrateKbps.toStringAsFixed(0)} kbps | ${view.stats!.pps.toStringAsFixed(0)} pps | ${view.stats!.lostPackets} lost',
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: Theme.of(context).textTheme.bodySmall,
                  ),
                ),
                IconButton(
                  tooltip: strings.t('fullscreen'),
                  visualDensity: VisualDensity.compact,
                  icon: const Icon(Icons.fullscreen, size: 20),
                  onPressed: () {
                    controller.setFocusedReceiver(view.id);
                    controller.setFullscreenReceiver(view.id);
                  },
                ),
                IconButton(
                  tooltip: strings.t('disconnect'),
                  visualDensity: VisualDensity.compact,
                  icon: const Icon(Icons.link_off, size: 18),
                  onPressed: view.activeEnabled ? () => controller.disconnectReceiver(view.id) : null,
                ),
              ],
            ),
          ],
        ),
      ),
    );
  }
}

class _FullscreenView extends StatelessWidget {
  const _FullscreenView({required this.controller, required this.view, required this.strings});

  final DisplayController controller;
  final ReceiverInfo view;
  final DisplayStrings strings;

  @override
  Widget build(BuildContext context) {
    final engine = controller.mediaEngine;
    final raw = engine?.controllerFor(view.id);
    final videoController = raw is VideoController ? raw : null;
    final snap = view.playback;
    return Stack(
      children: [
        Positioned.fill(
          child: SignalSurface(
            title: view.label,
            subtitle: view.active.senderId ?? 'No Sender assigned',
            playing: snap.status == PlaybackStatus.playing,
            noSignal: snap.status != PlaybackStatus.playing,
            video: videoController == null
                ? null
                : Video(
                    controller: videoController,
                    controls: NoVideoControls,
                    wakelock: false,
                    pauseUponEnteringBackgroundMode: false,
                  ),
          ),
        ),
        Positioned(
          top: 8,
          right: 8,
          child: FilledButton.tonalIcon(
            onPressed: () => controller.setFullscreenReceiver(null),
            icon: const Icon(Icons.fullscreen_exit, size: 18),
            label: Text(strings.t('exit_fullscreen')),
          ),
        ),
      ],
    );
  }
}
