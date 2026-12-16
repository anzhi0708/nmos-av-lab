import 'dart:async';

import 'package:material_ui/material_ui.dart';
import 'package:media_kit_video/media_kit_video.dart';

import 'package:nmos_media/nmos_media.dart';
import 'package:nmos_ui/nmos_ui.dart';

import '../studio_controller.dart';

class ReceiversPage extends StatefulWidget {
  const ReceiversPage({super.key, required this.controller});

  final StudioController controller;

  @override
  State<ReceiversPage> createState() => _ReceiversPageState();
}

class _ReceiversPageState extends State<ReceiversPage> {
  Timer? _ticker;

  @override
  void initState() {
    super.initState();
    _ticker = Timer.periodic(const Duration(seconds: 1), (_) {
      if (mounted) setState(() {});
    });
  }

  @override
  void dispose() {
    _ticker?.cancel();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    return ListenableBuilder(
      listenable: widget.controller,
      builder: (context, _) {
        final receivers = widget.controller.receiverViews;
        return ListView(
          padding: const EdgeInsets.all(20),
          children: [
            Row(
              children: [
                Text('Local Receivers', style: Theme.of(context).textTheme.titleLarge?.copyWith(fontWeight: FontWeight.w700)),
                const Spacer(),
                FilledButton.icon(
                  onPressed: widget.controller.addLocalReceiver,
                  icon: const Icon(Icons.add, size: 18),
                  label: const Text('Add Receiver'),
                ),
              ],
            ),
            const SizedBox(height: 14),
            if (receivers.isEmpty)
              const SectionPanel(title: 'No Receivers', child: Text('Add a local receiver to play a routed stream.'))
            else
              Wrap(
                spacing: 16,
                runSpacing: 16,
                children: [
                  for (final r in receivers)
                    SizedBox(width: 430, child: _ReceiverCard(controller: widget.controller, view: r)),
                ],
              ),
          ],
        );
      },
    );
  }
}

class _ReceiverCard extends StatelessWidget {
  const _ReceiverCard({required this.controller, required this.view});

  final StudioController controller;
  final ReceiverView view;

  @override
  Widget build(BuildContext context) {
    final engine = controller.mediaEngine;
    final controllerObj = engine?.controllerFor(view.receiver.id);
    final videoController = controllerObj is VideoController ? controllerObj : null;
    final snapshot = view.playback;
    final stats = view.stats;
    final theme = Theme.of(context);

    return SectionPanel(
      title: view.receiver.label,
      subtitle: view.receiver.id,
      trailing: Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          IconButton(
            tooltip: 'Rename',
            icon: const Icon(Icons.edit_outlined, size: 18),
            onPressed: () async {
              final controllerText = TextEditingController(text: view.receiver.label);
              final label = await showDialog<String>(
                context: context,
                builder: (ctx) => AlertDialog(
                  title: const Text('Rename Receiver'),
                  content: TextField(controller: controllerText, autofocus: true),
                  actions: [
                    TextButton(onPressed: () => Navigator.pop(ctx), child: const Text('Cancel')),
                    FilledButton(onPressed: () => Navigator.pop(ctx, controllerText.text.trim()), child: const Text('Save')),
                  ],
                ),
              );
              if (label != null && label.isNotEmpty) {
                await controller.renameLocalReceiver(view.receiver.id, label);
              }
            },
          ),
          IconButton(
            tooltip: 'Remove receiver',
            icon: const Icon(Icons.delete_outline, size: 18),
            onPressed: () => controller.removeLocalReceiver(view.receiver.id),
          ),
        ],
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          SignalSurface(
            title: view.receiver.label,
            subtitle: 'active: ${view.activeEnabled ? 'master ${view.active.masterEnable} / rtp ${view.active.transportParams.isNotEmpty ? view.active.transportParams.first.rtpEnabled : false}' : 'idle'}',
            playing: snapshot.status == PlaybackStatus.playing,
            noSignal: !snapshot.isPlaying && view.activeEnabled,
            statusLabel: switch (snapshot.status) {
              PlaybackStatus.playing => 'PLAYING',
              PlaybackStatus.noSignal => 'NO SIGNAL',
              PlaybackStatus.connecting => 'CONNECTING',
              PlaybackStatus.error => 'ERROR',
              PlaybackStatus.idle => 'IDLE',
            },
            video: videoController == null
                ? null
                : Video(
                    controller: videoController,
                    controls: NoVideoControls,
                    wakelock: false,
                    pauseUponEnteringBackgroundMode: false,
                  ),
          ),
          const SizedBox(height: 10),
          InfoRow(label: 'Staged master_enable', value: '${view.staged.masterEnable}'),
          InfoRow(label: 'Active sender_id', value: view.active.senderId ?? '-', selectable: true),
          InfoRow(
            label: 'Active transport',
            value: view.active.transportParams.isEmpty
                ? '-'
                : 'iface ${view.active.transportParams.first.interfaceIp} | '
                    'dst ${view.active.transportParams.first.multicastIp ?? 'unicast'} : ${view.active.transportParams.first.destinationPort} | '
                    'rtp ${view.active.transportParams.first.rtpEnabled}',
          ),
          if (snapshot.detail != null)
            InfoRow(label: 'Playback detail', value: snapshot.detail!),
          if (stats != null)
            InfoRow(
              label: 'RTP stats',
              value: '${stats.packets} pkts | ${stats.bitrateKbps.toStringAsFixed(0)} kbps | '
                  '${stats.pps.toStringAsFixed(0)} pps | lost~${stats.lostPackets}',
            ),
          const SizedBox(height: 8),
          Row(
            children: [
              Expanded(
                child: OutlinedButton.icon(
                  onPressed: view.activeEnabled ? () => controller.disconnectReceiver(view.receiver.id) : null,
                  icon: const Icon(Icons.link_off, size: 16),
                  label: const Text('Disconnect'),
                ),
              ),
              const SizedBox(width: 8),
              Expanded(
                child: OutlinedButton.icon(
                  onPressed: () => controller.refreshDirectory(),
                  icon: const Icon(Icons.refresh, size: 16),
                  label: const Text('Refresh directory'),
                ),
              ),
            ],
          ),
          if (view.activeEnabled)
            Padding(
              padding: const EdgeInsets.only(top: 6),
              child: Text(
                'Use Routing Matrix to assign a Sender, or PATCH the staged endpoint directly.',
                style: theme.textTheme.bodySmall?.copyWith(
                  color: theme.colorScheme.onSurface.withValues(alpha: 0.55),
                ),
              ),
            ),
        ],
      ),
    );
  }
}
