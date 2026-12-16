/// Shared components: status indicators, section panels, log viewer, signal
/// surface with NO SIGNAL overlay and channel labels.
library;

import 'dart:async';

import 'package:material_ui/material_ui.dart';

import 'package:nmos_core/nmos_core.dart' show LogEntry, LogLevel;

import 'theme.dart';

class StatusDot extends StatelessWidget {
  const StatusDot({super.key, required this.color, this.size = 8, this.pulse = false});

  final Color color;
  final double size;
  final bool pulse;

  @override
  Widget build(BuildContext context) {
    return Container(
      width: size,
      height: size,
      decoration: BoxDecoration(
        color: color,
        shape: BoxShape.circle,
        boxShadow: pulse
            ? [BoxShadow(color: color.withValues(alpha: 0.6), blurRadius: 6, spreadRadius: 1)]
            : null,
      ),
    );
  }
}

class StateBadge extends StatelessWidget {
  const StateBadge({
    super.key,
    required this.label,
    required this.color,
    this.icon,
  });

  final String label;
  final Color color;
  final IconData? icon;

  @override
  Widget build(BuildContext context) {
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 3),
      decoration: BoxDecoration(
        color: color.withValues(alpha: 0.14),
        borderRadius: BorderRadius.circular(6),
        border: Border.all(color: color.withValues(alpha: 0.5)),
      ),
      child: Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          if (icon != null) ...[
            Icon(icon, size: 12, color: color),
            const SizedBox(width: 4),
          ],
          Text(
            label,
            style: TextStyle(
              color: color,
              fontSize: 11,
              fontWeight: FontWeight.w600,
              letterSpacing: 0.4,
            ),
          ),
        ],
      ),
    );
  }
}

class SectionPanel extends StatelessWidget {
  const SectionPanel({
    super.key,
    required this.title,
    required this.child,
    this.subtitle,
    this.trailing,
    this.padding = const EdgeInsets.all(14),
  });

  final String title;
  final String? subtitle;
  final Widget? trailing;
  final Widget child;
  final EdgeInsetsGeometry padding;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    return Card(
      child: Padding(
        padding: padding,
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Row(
              children: [
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(
                        title,
                        style: theme.textTheme.titleSmall
                            ?.copyWith(fontWeight: FontWeight.w700),
                      ),
                      if (subtitle != null)
                        Padding(
                          padding: const EdgeInsets.only(top: 2),
                          child: Text(
                            subtitle!,
                            style: theme.textTheme.bodySmall?.copyWith(
                              color: theme.colorScheme.onSurface.withValues(alpha: 0.6),
                            ),
                          ),
                        ),
                    ],
                  ),
                ),
                ?trailing,
              ],
            ),
            const SizedBox(height: 12),
            child,
          ],
        ),
      ),
    );
  }
}

/// Video surface used for each Receiver. Always occupies its slot; when there is
/// no signal it shows NO SIGNAL instead of hiding the video area.
class SignalSurface extends StatelessWidget {
  const SignalSurface({
    super.key,
    required this.title,
    required this.subtitle,
    required this.playing,
    required this.noSignal,
    this.video,
    this.statusLabel,
    this.onTap,
    this.maxHeight,
    this.compact = false,
  });

  final String title;
  final String subtitle;
  final bool playing;
  final bool noSignal;
  final Widget? video;
  final String? statusLabel;
  final VoidCallback? onTap;
  final double? maxHeight;
  final bool compact;

  @override
  Widget build(BuildContext context) {
    Widget content = ClipRRect(
      borderRadius: BorderRadius.circular(8),
      child: Container(
        color: Colors.black,
        child: Stack(
          fit: StackFit.expand,
          children: [
            if (video != null)
              // Keep the video surface mounted even while NO SIGNAL / IDLE so
              // libmpv's render surface is not torn down and recreated on each
              // state change (which causes green/black flashes on Android).
              Opacity(
                opacity: playing ? 1 : 0,
                child: IgnorePointer(ignoring: !playing, child: video!),
              ),
            if (noSignal || !playing)
              Center(
                child: Column(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    Icon(
                      noSignal ? Icons.sensors_off : Icons.videocam_off_outlined,
                      color: Colors.white54,
                      size: compact ? 28 : 42,
                    ),
                    SizedBox(height: compact ? 4 : 8),
                    Text(
                      noSignal ? 'NO SIGNAL' : 'IDLE',
                      style: TextStyle(
                        color: noSignal ? NmosColors.warning : Colors.white54,
                        fontWeight: FontWeight.w700,
                        letterSpacing: 1.5,
                        fontSize: compact ? 11 : 14,
                      ),
                    ),
                  ],
                ),
              ),
            // Top gradient with title
            Positioned(
              left: 0,
              right: 0,
              top: 0,
              child: Container(
                padding: EdgeInsets.symmetric(horizontal: compact ? 6 : 10, vertical: compact ? 4 : 8),
                decoration: const BoxDecoration(
                  gradient: LinearGradient(
                    begin: Alignment.topCenter,
                    end: Alignment.bottomCenter,
                    colors: [Color(0xCC000000), Color(0x00000000)],
                  ),
                ),
                child: Row(
                  children: [
                    Expanded(
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        mainAxisSize: MainAxisSize.min,
                        children: [
                          Text(
                            title,
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                            style: TextStyle(
                              color: Colors.white,
                              fontSize: compact ? 11 : 14,
                              fontWeight: FontWeight.w600,
                            ),
                          ),
                          if (!compact)
                            Text(
                              subtitle,
                              maxLines: 1,
                              overflow: TextOverflow.ellipsis,
                              style: const TextStyle(color: Colors.white60, fontSize: 11),
                            ),
                        ],
                      ),
                    ),
                    StatusDot(
                      color: playing
                          ? NmosColors.ok
                          : noSignal
                              ? NmosColors.warning
                              : NmosColors.idle,
                      pulse: playing,
                    ),
                  ],
                ),
              ),
            ),
            if (statusLabel != null)
              Positioned(
                right: 8,
                bottom: 8,
                child: StateBadge(
                  label: statusLabel!,
                  color: playing ? NmosColors.ok : noSignal ? NmosColors.warning : NmosColors.idle,
                ),
              ),
          ],
        ),
      ),
    );

    if (onTap != null) {
      content = InkWell(onTap: onTap, child: content);
    }

    if (maxHeight != null) {
      content = ConstrainedBox(
        constraints: BoxConstraints(maxHeight: maxHeight!),
        child: AspectRatio(aspectRatio: 16 / 9, child: content),
      );
    }
    if (content is! AspectRatio && maxHeight == null) {
      content = AspectRatio(aspectRatio: 16 / 9, child: content);
    }
    return content;
  }
}

class LogListView extends StatefulWidget {
  const LogListView({
    super.key,
    required this.entries,
    required this.stream,
    this.compact = false,
  });

  final List<LogEntry> entries;
  final Stream<LogEntry> stream;
  final bool compact;

  @override
  State<LogListView> createState() => _LogListViewState();
}

class _LogListViewState extends State<LogListView> {
  final ScrollController _controller = ScrollController();
  StreamSubscription<LogEntry>? _sub;
  int _lastCount = 0;

  @override
  void initState() {
    super.initState();
    _sub = widget.stream.listen((_) => _scheduleScroll());
  }

  @override
  void didUpdateWidget(covariant LogListView oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.stream != widget.stream) {
      _sub?.cancel();
      _sub = widget.stream.listen((_) => _scheduleScroll());
    }
  }

  void _scheduleScroll() {
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted || !_controller.hasClients) return;
      if (widget.entries.length != _lastCount) {
        _lastCount = widget.entries.length;
      }
      _controller.jumpTo(_controller.position.maxScrollExtent);
    });
  }

  Color _colorFor(LogLevel level, ThemeData theme) => switch (level) {
        LogLevel.error => NmosColors.error,
        LogLevel.warning => NmosColors.warning,
        LogLevel.info => NmosColors.accent,
        LogLevel.debug => theme.colorScheme.onSurface.withValues(alpha: 0.55),
      };

  @override
  void dispose() {
    _sub?.cancel();
    _controller.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final entries = widget.entries;
    if (entries.isEmpty) {
      return const Center(child: Text('No log entries yet'));
    }
    return ListView.builder(
      controller: _controller,
      itemCount: entries.length,
      itemBuilder: (context, index) {
        final e = entries[index];
        final ts = '${e.time.hour.toString().padLeft(2, '0')}:'
            '${e.time.minute.toString().padLeft(2, '0')}:'
            '${e.time.second.toString().padLeft(2, '0')}';
        return Padding(
          padding: EdgeInsets.symmetric(vertical: widget.compact ? 1 : 2),
          child: SelectableText.rich(
            TextSpan(
              style: TextStyle(
                fontFamily: 'Consolas',
                fontSize: widget.compact ? 10 : 12,
                color: theme.colorScheme.onSurface.withValues(alpha: 0.85),
              ),
              children: [
                TextSpan(
                  text: '$ts ',
                  style: TextStyle(color: theme.colorScheme.onSurface.withValues(alpha: 0.45)),
                ),
                TextSpan(
                  text: '[${e.category}] ',
                  style: TextStyle(color: _colorFor(e.level, theme), fontWeight: FontWeight.w600),
                ),
                TextSpan(text: e.message),
              ],
            ),
          ),
        );
      },
    );
  }
}

/// Small key/value row used in overview and diagnostics panels.
class InfoRow extends StatelessWidget {
  const InfoRow({super.key, required this.label, required this.value, this.selectable = false});

  final String label;
  final String value;
  final bool selectable;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final valueWidget = selectable
        ? SelectableText(
            value,
            style: theme.textTheme.bodyMedium?.copyWith(fontWeight: FontWeight.w500),
          )
        : Text(
            value,
            style: theme.textTheme.bodyMedium?.copyWith(fontWeight: FontWeight.w500),
            overflow: TextOverflow.ellipsis,
          );
    return Padding(
      padding: const EdgeInsets.symmetric(vertical: 3),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          SizedBox(
            width: 150,
            child: Text(
              label,
              style: theme.textTheme.bodySmall?.copyWith(
                color: theme.colorScheme.onSurface.withValues(alpha: 0.6),
              ),
            ),
          ),
          Expanded(child: valueWidget),
        ],
      ),
    );
  }
}
