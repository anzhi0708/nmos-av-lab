import 'package:file_picker/file_picker.dart';
import 'package:material_ui/material_ui.dart';

import 'package:nmos_ui/nmos_ui.dart';

import '../studio_controller.dart';

class SendersPage extends StatelessWidget {
  const SendersPage({super.key, required this.controller});

  final StudioController controller;

  @override
  Widget build(BuildContext context) {
    return ListenableBuilder(
      listenable: controller,
      builder: (context, _) {
        final senders = controller.senderViews;
        return ListView(
          padding: const EdgeInsets.all(20),
          children: [
            Row(
              children: [
                Text('Senders', style: Theme.of(context).textTheme.titleLarge?.copyWith(fontWeight: FontWeight.w700)),
                const Spacer(),
                FilledButton.icon(
                  onPressed: controller.addSender,
                  icon: const Icon(Icons.add, size: 18),
                  label: const Text('Add Sender'),
                ),
              ],
            ),
            const SizedBox(height: 14),
            if (senders.isEmpty)
              const SectionPanel(title: 'No Senders', child: Text('Add a sender to start transmitting H.264 RTP video.'))
            else
              for (final s in senders) ...[
                _SenderCard(controller: controller, view: s),
                const SizedBox(height: 12),
              ],
          ],
        );
      },
    );
  }
}

class _SenderCard extends StatefulWidget {
  const _SenderCard({required this.controller, required this.view});

  final StudioController controller;
  final SenderView view;

  @override
  State<_SenderCard> createState() => _SenderCardState();
}

class _SenderCardState extends State<_SenderCard> {
  bool _expanded = false;
  late TextEditingController _label;
  late TextEditingController _destIp;
  late TextEditingController _destPort;
  late TextEditingController _srcPort;
  late TextEditingController _width;
  late TextEditingController _height;
  late TextEditingController _fps;
  late TextEditingController _bitrate;
  late TextEditingController _gop;
  late TextEditingController _ttl;
  late String _pattern;
  String? _localVideoPath;
  late bool _multicast;

  @override
  void initState() {
    super.initState();
    _syncFromConfig();
  }

  void _syncFromConfig() {
    final c = widget.view.config;
    _label = TextEditingController(text: c.label);
    _destIp = TextEditingController(text: c.destinationIp);
    _destPort = TextEditingController(text: '${c.destinationPort}');
    _srcPort = TextEditingController(text: '${c.sourcePort}');
    _width = TextEditingController(text: '${c.width}');
    _height = TextEditingController(text: '${c.height}');
    _fps = TextEditingController(text: '${c.frameRate}');
    _bitrate = TextEditingController(text: c.bitrate);
    _gop = TextEditingController(text: '${c.gop}');
    _ttl = TextEditingController(text: '${c.ttl}');
    _pattern = c.pattern;
    _localVideoPath = c.localVideoPath;
    _multicast = c.multicast;
  }

  @override
  void dispose() {
    _label.dispose();
    _destIp.dispose();
    _destPort.dispose();
    _srcPort.dispose();
    _width.dispose();
    _height.dispose();
    _fps.dispose();
    _bitrate.dispose();
    _gop.dispose();
    _ttl.dispose();
    super.dispose();
  }

  Future<void> _pickVideo() async {
    final files = await FilePicker.pickFiles(
      type: FileType.custom,
      allowedExtensions: const ['mp4', 'mov', 'mkv', 'ts', 'm4v'],
    );
    if (files.isNotEmpty && files.first.path != null) {
      setState(() => _localVideoPath = files.first.path);
    }
  }

  Future<void> _apply() async {
    final c = widget.view.config;
    final updated = SenderConfig(
      id: c.id,
      sourceId: c.sourceId,
      flowId: c.flowId,
      label: _label.text.trim().isEmpty ? c.label : _label.text.trim(),
      pattern: _pattern,
      localVideoPath: _localVideoPath,
      width: int.tryParse(_width.text) ?? c.width,
      height: int.tryParse(_height.text) ?? c.height,
      frameRate: int.tryParse(_fps.text) ?? c.frameRate,
      bitrate: _bitrate.text.trim().isEmpty ? c.bitrate : _bitrate.text.trim(),
      gop: int.tryParse(_gop.text) ?? c.gop,
      ttl: int.tryParse(_ttl.text) ?? c.ttl,
      sourcePort: int.tryParse(_srcPort.text) ?? c.sourcePort,
      destinationPort: int.tryParse(_destPort.text) ?? c.destinationPort,
      destinationIp: _destIp.text.trim().isEmpty ? c.destinationIp : _destIp.text.trim(),
      multicast: _multicast,
      autoStart: c.autoStart,
    );
    await widget.controller.updateSenderConfig(updated);
    if (mounted) {
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(content: Text('${updated.label} configuration applied')),
      );
    }
  }

  @override
  Widget build(BuildContext context) {
    final s = widget.view;
    final c = s.config;
    final theme = Theme.of(context);
    return SectionPanel(
      title: s.config.label,
      subtitle: '${c.multicast ? 'Multicast' : 'Unicast'} | destination ${c.destinationIp}:${c.destinationPort} | source port ${c.sourcePort}',
      trailing: Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          StateBadge(
            label: s.sending ? 'SENDING' : 'STOPPED',
            color: s.sending ? NmosColors.ok : NmosColors.idle,
            icon: s.sending ? Icons.sensors : Icons.sensors_off,
          ),
          const SizedBox(width: 8),
          FilledButton.icon(
            onPressed: s.sending
                ? () => widget.controller.stopSender(c.id)
                : () => widget.controller.startSender(c.id),
            icon: Icon(s.sending ? Icons.stop : Icons.play_arrow, size: 16),
            label: Text(s.sending ? 'Stop' : 'Start'),
          ),
          const SizedBox(width: 6),
          OutlinedButton(
            onPressed: () => setState(() => _expanded = !_expanded),
            child: Text(_expanded ? 'Hide' : 'Configure'),
          ),
          const SizedBox(width: 6),
          IconButton(
            tooltip: 'Remove sender',
            onPressed: () => widget.controller.removeSender(c.id),
            icon: const Icon(Icons.delete_outline, size: 18),
          ),
        ],
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Wrap(
            spacing: 18,
            runSpacing: 6,
            children: [
              _meta(theme, 'ID', c.id),
              _meta(theme, 'Flow', c.flowId),
              if (s.ffmpegRunning && s.pid != null) _meta(theme, 'FFmpeg PID', '${s.pid}'),
              if (s.error != null)
                Text(s.error!, style: const TextStyle(color: NmosColors.error, fontSize: 12)),
            ],
          ),
          if (s.sdp != null) ...[
            const SizedBox(height: 10),
            ExpansionTile(
              tilePadding: EdgeInsets.zero,
              title: Text('Generated SDP (${s.sdp!.length} bytes)', style: theme.textTheme.bodySmall),
              children: [
                Container(
                  width: double.infinity,
                  padding: const EdgeInsets.all(10),
                  decoration: BoxDecoration(
                    color: theme.colorScheme.surfaceContainerHighest.withValues(alpha: 0.4),
                    borderRadius: BorderRadius.circular(6),
                  ),
                  child: SelectableText(
                    s.sdp!,
                    style: const TextStyle(fontFamily: 'Consolas', fontSize: 11),
                  ),
                ),
              ],
            ),
          ],
          if (_expanded) ...[
            const SizedBox(height: 12),
            const Divider(),
            const SizedBox(height: 10),
            Wrap(
              spacing: 12,
              runSpacing: 12,
              children: [
                _field('Label', _label, width: 180),
                _field('Destination IP', _destIp, width: 160),
                _field('Destination Port', _destPort, width: 110),
                _field('Source Port', _srcPort, width: 110),
                _field('Width', _width, width: 90),
                _field('Height', _height, width: 90),
                _field('Frame rate', _fps, width: 90),
                _field('Bitrate', _bitrate, width: 100),
                _field('GOP', _gop, width: 80),
                _field('RTP TTL', _ttl, width: 80),
              ],
            ),
            const SizedBox(height: 12),
            Wrap(
              spacing: 12,
              runSpacing: 12,
              crossAxisAlignment: WrapCrossAlignment.center,
              children: [
                SizedBox(
                  width: 200,
                  child: DropdownButtonFormField<String>(
                    initialValue: _pattern,
                    decoration: const InputDecoration(labelText: 'Test pattern'),
                    items: const [
                      DropdownMenuItem(value: 'testsrc2', child: Text('testsrc2')),
                      DropdownMenuItem(value: 'testsrc', child: Text('testsrc')),
                      DropdownMenuItem(value: 'smptebars', child: Text('smptebars')),
                      DropdownMenuItem(value: 'color', child: Text('color')),
                    ],
                    onChanged: _localVideoPath != null
                        ? null
                        : (v) => setState(() => _pattern = v ?? _pattern),
                  ),
                ),
                OutlinedButton.icon(
                  onPressed: _pickVideo,
                  icon: const Icon(Icons.video_file_outlined, size: 16),
                  label: Text(_localVideoPath == null ? 'Local video (loop)' : 'Change local video'),
                ),
                if (_localVideoPath != null)
                  Chip(
                    label: Text(_localVideoPath!, overflow: TextOverflow.ellipsis),
                    onDeleted: () => setState(() => _localVideoPath = null),
                  ),
                SwitchListTile(
                  contentPadding: EdgeInsets.zero,
                  title: const Text('Multicast sender'),
                  value: _multicast,
                  onChanged: (v) => setState(() => _multicast = v),
                ),
                FilledButton.icon(
                  onPressed: _apply,
                  icon: const Icon(Icons.save_outlined, size: 16),
                  label: const Text('Apply & Restart if Running'),
                ),
              ],
            ),
          ],
        ],
      ),
    );
  }

  Widget _meta(ThemeData theme, String key, String value) => Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          Text('$key: ', style: theme.textTheme.bodySmall?.copyWith(color: theme.colorScheme.onSurface.withValues(alpha: 0.55))),
          Text(value, style: theme.textTheme.bodySmall?.copyWith(fontFamily: 'Consolas')),
        ],
      );

  Widget _field(String label, TextEditingController controller, {double width = 140}) => SizedBox(
        width: width,
        child: TextField(
          controller: controller,
          decoration: InputDecoration(labelText: label),
        ),
      );
}
