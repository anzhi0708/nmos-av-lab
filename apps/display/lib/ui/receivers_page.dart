import 'package:material_ui/material_ui.dart';

import 'package:nmos_media/nmos_media.dart';
import 'package:nmos_ui/nmos_ui.dart';

import '../display_controller.dart';
import '../strings.dart';

class ReceiversPage extends StatelessWidget {
  const ReceiversPage({super.key, required this.controller, required this.strings});

  final DisplayController controller;
  final DisplayStrings strings;

  @override
  Widget build(BuildContext context) {
    final receivers = controller.receiverInfos;
    return ListView(
      padding: const EdgeInsets.all(12),
      children: [
        Row(
          children: [
            Expanded(
              child: Text(
                strings.t('tab_receivers'),
                style: Theme.of(context).textTheme.titleLarge?.copyWith(fontWeight: FontWeight.w700),
              ),
            ),
            FilledButton.icon(
              onPressed: controller.addReceiver,
              icon: const Icon(Icons.add, size: 18),
              label: Text(strings.t('add_receiver')),
            ),
          ],
        ),
        const SizedBox(height: 10),
        for (final r in receivers) ...[
          _ReceiverCard(controller: controller, view: r, strings: strings),
          const SizedBox(height: 10),
        ],
      ],
    );
  }
}

class _ReceiverCard extends StatelessWidget {
  const _ReceiverCard({required this.controller, required this.view, required this.strings});

  final DisplayController controller;
  final ReceiverInfo view;
  final DisplayStrings strings;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    return SectionPanel(
      title: view.label,
      subtitle: view.id,
      trailing: Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          IconButton(
            tooltip: strings.t('rename'),
            icon: const Icon(Icons.edit_outlined, size: 18),
            onPressed: () async {
              final text = TextEditingController(text: view.label);
              final label = await showDialog<String>(
                context: context,
                builder: (ctx) => AlertDialog(
                  title: Text(strings.t('rename')),
                  content: TextField(controller: text, autofocus: true),
                  actions: [
                    TextButton(onPressed: () => Navigator.pop(ctx), child: const Text('Cancel')),
                    FilledButton(
                      onPressed: () => Navigator.pop(ctx, text.text.trim()),
                      child: const Text('Save'),
                    ),
                  ],
                ),
              );
              if (label != null && label.isNotEmpty) {
                await controller.renameReceiver(view.id, label);
              }
            },
          ),
          IconButton(
            tooltip: strings.t('remove'),
            icon: const Icon(Icons.delete_outline, size: 18),
            onPressed: () => controller.removeReceiver(view.id),
          ),
        ],
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Wrap(
            spacing: 8,
            runSpacing: 6,
            children: [
              StateBadge(
                label: view.activeEnabled ? 'ACTIVE' : 'IDLE',
                color: view.activeEnabled ? NmosColors.ok : NmosColors.idle,
              ),
              StateBadge(
                label: view.playback.status.name.toUpperCase(),
                color: switch (view.playback.status) {
                  PlaybackStatus.playing => NmosColors.ok,
                  PlaybackStatus.noSignal => NmosColors.warning,
                  PlaybackStatus.error => NmosColors.error,
                  _ => NmosColors.idle,
                },
              ),
            ],
          ),
          const SizedBox(height: 8),
          InfoRow(label: 'Sender ID', value: view.active.senderId ?? '-', selectable: true),
          InfoRow(label: 'Active transport', value: view.activeTransportSummary),
          InfoRow(
            label: 'Staged master_enable',
            value: '${view.staged.masterEnable}',
          ),
          InfoRow(label: 'Instance UUID', value: view.id, selectable: true),
          if (view.playback.detail != null)
            InfoRow(label: 'Playback detail', value: view.playback.detail!),
          if (view.activeEnabled)
            Padding(
              padding: const EdgeInsets.only(top: 8),
              child: OutlinedButton.icon(
                onPressed: () => controller.disconnectReceiver(view.id),
                icon: const Icon(Icons.link_off, size: 16),
                label: Text(strings.t('disconnect')),
              ),
            ),
          const SizedBox(height: 6),
          Text(
            'Receivers are routed by an NMOS Controller (Riedel Explorer or Studio Routing Matrix) via IS-05 PATCH.',
            style: theme.textTheme.bodySmall?.copyWith(
              color: theme.colorScheme.onSurface.withValues(alpha: 0.55),
            ),
          ),
        ],
      ),
    );
  }
}
