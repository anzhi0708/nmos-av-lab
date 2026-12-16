import 'package:material_ui/material_ui.dart';

import 'package:nmos_ui/nmos_ui.dart';

import '../studio_controller.dart';

class RoutingPage extends StatelessWidget {
  const RoutingPage({super.key, required this.controller});

  final StudioController controller;

  @override
  Widget build(BuildContext context) {
    return ListenableBuilder(
      listenable: controller,
      builder: (context, _) {
        final senders = controller.remoteSenders;
        final receivers = controller.remoteReceivers;
        final theme = Theme.of(context);
        return ListView(
          padding: const EdgeInsets.all(20),
          children: [
            Row(
              children: [
                Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text('Routing Matrix', style: theme.textTheme.titleLarge?.copyWith(fontWeight: FontWeight.w700)),
                    const SizedBox(height: 2),
                    Text(
                      'Select an intersection to route a Sender to a Receiver via IS-05 PATCH (immediate activation)',
                      style: theme.textTheme.bodySmall,
                    ),
                  ],
                ),
                const Spacer(),
                OutlinedButton.icon(
                  onPressed: controller.refreshDirectory,
                  icon: const Icon(Icons.refresh, size: 16),
                  label: const Text('Query Registry'),
                ),
              ],
            ),
            const SizedBox(height: 14),
            if (controller.routingError != null) ...[
              Container(
                padding: const EdgeInsets.all(10),
                decoration: BoxDecoration(
                  color: NmosColors.warning.withValues(alpha: 0.12),
                  borderRadius: BorderRadius.circular(8),
                  border: Border.all(color: NmosColors.warning.withValues(alpha: 0.5)),
                ),
                child: Text(controller.routingError!),
              ),
              const SizedBox(height: 12),
            ],
            if (controller.routingStatus != null) ...[
              Padding(
                padding: const EdgeInsets.only(bottom: 10),
                child: Text(controller.routingStatus!, style: const TextStyle(color: NmosColors.accent)),
              ),
            ],
            if (senders.isEmpty || receivers.isEmpty)
              SectionPanel(
                title: 'No directory data yet',
                subtitle: 'Connect to a Registry, then press "Query Registry" to list all Senders and Receivers.',
                child: Text(
                  'Remote Senders: ${senders.length} | Remote Receivers: ${receivers.length}',
                ),
              )
            else
              SectionPanel(
                title: 'Routing Matrix',
                subtitle: '${senders.length} Senders | ${receivers.length} Receivers',
                padding: const EdgeInsets.all(10),
                child: SingleChildScrollView(
                  scrollDirection: Axis.horizontal,
                  child: DataTable(
                    headingRowHeight: 64,
                    columnSpacing: 18,
                    columns: [
                      const DataColumn(label: Text('Sender \\ Receiver')),
                      for (final r in receivers)
                        DataColumn(
                          label: SizedBox(
                            width: 130,
                            child: Column(
                              mainAxisAlignment: MainAxisAlignment.center,
                              crossAxisAlignment: CrossAxisAlignment.start,
                              children: [
                                Text(r.label, maxLines: 1, overflow: TextOverflow.ellipsis, style: const TextStyle(fontWeight: FontWeight.w600)),
                                Text(
                                  r.active ? 'active' : 'idle',
                                  style: TextStyle(
                                    fontSize: 11,
                                    color: r.active ? NmosColors.ok : NmosColors.idle,
                                  ),
                                ),
                              ],
                            ),
                          ),
                        ),
                    ],
                    rows: [
                      for (final s in senders)
                        DataRow(
                          cells: [
                            DataCell(
                              SizedBox(
                                width: 170,
                                child: Column(
                                  mainAxisAlignment: MainAxisAlignment.center,
                                  crossAxisAlignment: CrossAxisAlignment.start,
                                  children: [
                                    Text(s.label, maxLines: 1, overflow: TextOverflow.ellipsis, style: const TextStyle(fontWeight: FontWeight.w600)),
                                    Text(
                                      s.transport.replaceFirst('urn:x-nmos:transport:', ''),
                                      style: const TextStyle(fontSize: 11, color: NmosColors.idle),
                                    ),
                                  ],
                                ),
                              ),
                            ),
                            for (final r in receivers)
                              DataCell(
                                _Crosspoint(
                                  connected: r.active && r.senderId == s.id,
                                  busyOther: r.active && r.senderId != null && r.senderId != s.id,
                                  onTap: () {
                                    if (r.active && r.senderId == s.id) {
                                      controller.disconnectRemote(r);
                                    } else {
                                      controller.connectRemote(receiver: r, sender: s);
                                    }
                                  },
                                ),
                              ),
                          ],
                        ),
                    ],
                  ),
                ),
              ),
          ],
        );
      },
    );
  }
}

class _Crosspoint extends StatelessWidget {
  const _Crosspoint({required this.connected, required this.busyOther, required this.onTap});

  final bool connected;
  final bool busyOther;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    return Tooltip(
      message: connected ? 'Click to disconnect' : 'Click to route',
      child: InkWell(
        onTap: onTap,
        borderRadius: BorderRadius.circular(6),
        child: Container(
          width: 36,
          height: 36,
          decoration: BoxDecoration(
            color: connected
                ? NmosColors.ok.withValues(alpha: 0.25)
                : busyOther
                    ? NmosColors.warning.withValues(alpha: 0.12)
                    : Colors.transparent,
            border: Border.all(
              color: connected
                  ? NmosColors.ok
                  : busyOther
                      ? NmosColors.warning.withValues(alpha: 0.5)
                      : Theme.of(context).dividerColor,
            ),
            borderRadius: BorderRadius.circular(6),
          ),
          child: Icon(
            connected ? Icons.check : (busyOther ? Icons.swap_horiz : null),
            size: 18,
            color: connected ? NmosColors.ok : NmosColors.warning,
          ),
        ),
      ),
    );
  }
}
