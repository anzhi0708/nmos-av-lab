
import 'package:material_ui/material_ui.dart';

import 'package:nmos_core/nmos_core.dart';
import 'package:nmos_ui/nmos_ui.dart';

import '../studio_controller.dart';

class OverviewPage extends StatelessWidget {
  const OverviewPage({super.key, required this.controller});

  final StudioController controller;

  @override
  Widget build(BuildContext context) {
    return ListenableBuilder(
      listenable: controller,
      builder: (context, _) {
        final node = controller.nodeState;
        final senders = controller.senderViews;
        final receivers = controller.receiverViews;
        final activeSenders = senders.where((s) => s.sending).length;
        final activeReceivers = receivers.where((r) => r.activeEnabled).length;
        return ListView(
          padding: const EdgeInsets.all(20),
          children: [
            Wrap(
              spacing: 12,
              runSpacing: 12,
              children: [
                _StatCard(
                  title: 'REGISTRY',
                  value: switch (controller.registrationState) {
                    RegistrationState.registered => 'Connected',
                    RegistrationState.registering => 'Registering...',
                    RegistrationState.reconnecting => 'Reconnecting...',
                    RegistrationState.rejected => 'Rejected',
                    RegistrationState.idle => 'Idle',
                  },
                  detail: controller.registryUrl.isEmpty ? 'No Registry selected' : controller.registryUrl,
                  color: switch (controller.registrationState) {
                    RegistrationState.registered => NmosColors.ok,
                    RegistrationState.rejected => NmosColors.error,
                    RegistrationState.idle => NmosColors.idle,
                    _ => NmosColors.warning,
                  },
                ),
                _StatCard(
                  title: 'SENDERS',
                  value: '$activeSenders / ${senders.length} sending',
                  detail: 'FFmpeg: ${controller.ffmpegVersion ?? 'not found'}',
                  color: activeSenders > 0 ? NmosColors.ok : NmosColors.idle,
                ),
                _StatCard(
                  title: 'RECEIVERS',
                  value: '$activeReceivers / ${receivers.length} active',
                  detail: '${receivers.where((r) => r.playback.isPlaying).length} playing',
                  color: activeReceivers > 0 ? NmosColors.ok : NmosColors.idle,
                ),
                _StatCard(
                  title: 'NODE',
                  value: controller.advertisedIp.isEmpty ? '-' : controller.advertisedIp,
                  detail: '${controller.ifaceName} | HTTP ${controller.httpPort}',
                  color: NmosColors.accent,
                ),
              ],
            ),
            const SizedBox(height: 16),
            if (controller.lastError != null) ...[
              _ErrorBanner(message: controller.lastError!),
              const SizedBox(height: 12),
            ],
            SectionPanel(
              title: 'Active Senders',
              subtitle: 'Each sender is an independent FFmpeg process generating a real SDP.',
              child: senders.isEmpty
                  ? const Text('No senders configured')
                  : Column(
                      children: [
                        for (final s in senders)
                          Padding(
                            padding: const EdgeInsets.only(bottom: 8),
                            child: Row(
                              children: [
                                StatusDot(color: s.sending ? NmosColors.ok : NmosColors.idle, pulse: s.sending),
                                const SizedBox(width: 10),
                                Expanded(
                                  child: Column(
                                    crossAxisAlignment: CrossAxisAlignment.start,
                                    children: [
                                      Text(s.config.label, style: const TextStyle(fontWeight: FontWeight.w600)),
                                      Text(
                                        '${s.config.multicast ? 'Multicast' : 'Unicast'} ${s.channelLabel} | ${s.config.width}x${s.config.height}@${s.config.frameRate} | ${s.config.bitrate}',
                                        style: Theme.of(context).textTheme.bodySmall,
                                      ),
                                    ],
                                  ),
                                ),
                                StateBadge(
                                  label: s.sending ? 'SENDING' : (s.ffmpegRunning ? 'STARTING' : 'STOPPED'),
                                  color: s.sending ? NmosColors.ok : NmosColors.idle,
                                ),
                              ],
                            ),
                          ),
                      ],
                    ),
            ),
            const SizedBox(height: 12),
            SectionPanel(
              title: 'Node APIs',
              subtitle: 'Embedded IS-04 Node API and IS-05 Connection API',
              child: Column(
                children: [
                  InfoRow(label: 'Node API', value: controller.nodeApiBase, selectable: true),
                  InfoRow(label: 'Connection API', value: controller.connectionApiBase, selectable: true),
                  InfoRow(label: 'Node UUID', value: node?.node.id ?? '-', selectable: true),
                  InfoRow(label: 'Device UUID', value: node?.device.id ?? '-', selectable: true),
                  InfoRow(label: 'Resources', value:
                      '${node?.senders.length ?? 0} senders | ${node?.receivers.length ?? 0} receivers | ${node?.sources.length ?? 0} sources | ${node?.flows.length ?? 0} flows'),
                ],
              ),
            ),
          ],
        );
      },
    );
  }
}

class _ErrorBanner extends StatelessWidget {
  const _ErrorBanner({required this.message});

  final String message;

  @override
  Widget build(BuildContext context) {
    return Container(
      padding: const EdgeInsets.all(12),
      decoration: BoxDecoration(
        color: NmosColors.error.withValues(alpha: 0.12),
        borderRadius: BorderRadius.circular(8),
        border: Border.all(color: NmosColors.error.withValues(alpha: 0.5)),
      ),
      child: Row(
        children: [
          const Icon(Icons.error_outline, color: NmosColors.error, size: 18),
          const SizedBox(width: 8),
          Expanded(child: SelectableText(message)),
        ],
      ),
    );
  }
}

class _StatCard extends StatelessWidget {
  const _StatCard({
    required this.title,
    required this.value,
    required this.detail,
    required this.color,
  });

  final String title;
  final String value;
  final String detail;
  final Color color;

  @override
  Widget build(BuildContext context) {
    return SizedBox(
      width: 260,
      height: 118,
      child: Card(
        child: Padding(
          padding: const EdgeInsets.all(14),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Row(
                children: [
                  StatusDot(color: color, size: 9, pulse: color == NmosColors.ok),
                  const SizedBox(width: 8),
                  Text(
                    title,
                    style: Theme.of(context).textTheme.labelSmall?.copyWith(letterSpacing: 1.2),
                  ),
                ],
              ),
              const Spacer(),
              Text(value, style: Theme.of(context).textTheme.titleMedium?.copyWith(fontWeight: FontWeight.w700)),
              const SizedBox(height: 4),
              Text(
                detail,
                maxLines: 2,
                overflow: TextOverflow.ellipsis,
                style: Theme.of(context).textTheme.bodySmall?.copyWith(
                      color: Theme.of(context).colorScheme.onSurface.withValues(alpha: 0.6),
                    ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}
