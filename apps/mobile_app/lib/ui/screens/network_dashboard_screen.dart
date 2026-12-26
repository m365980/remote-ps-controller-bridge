import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../providers/app_providers.dart';
import '../theme/ps_theme.dart';
import '../widgets/controller_painter.dart';
import '../widgets/status_badges.dart';

class NetworkDashboardScreen extends ConsumerWidget {
  const NetworkDashboardScreen({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final telemetry = ref.watch(telemetrySnapshotProvider).valueOrNull ??
        ref.read(telemetryCollectorProvider).current;
    final collector = ref.read(telemetryCollectorProvider);
    final sessionId = ref.read(sessionCoordinatorProvider).state.session?.id;

    final rttValues = telemetry.history.map((s) => s.pingMs).toList(growable: false);
    final avgValues = telemetry.history.map((s) => s.avgLatencyMs).toList(growable: false);
    final jitterValues = telemetry.history.map((s) => s.jitterMs).toList(growable: false);
    final lossValues = telemetry.history.map((s) => s.packetLossPct).toList(growable: false);

    return Scaffold(
      appBar: AppBar(
        title: const Text('Network Performance'),
        actions: [
          IconButton(
            tooltip: 'Export JSON report',
            onPressed: () {
              final json = collector.exportReportJson(sessionId: sessionId);
              Clipboard.setData(ClipboardData(text: json));
              ScaffoldMessenger.of(context).showSnackBar(
                const SnackBar(content: Text('Diagnostic JSON report copied to clipboard')),
              );
            },
            icon: const Icon(Icons.download_rounded),
          ),
        ],
      ),
      body: ListView(
        padding: const EdgeInsets.all(16),
        children: [
          Wrap(
            spacing: 8,
            runSpacing: 8,
            children: [
              PsStatusBadge(label: telemetry.activeTransport, color: PsColors.cyan),
              PsStatusBadge(
                label: 'ICE: ${telemetry.icePairKind.label}',
                color: PsColors.violet,
              ),
              PsStatusBadge(
                label: telemetry.cipherSuite,
                color: PsColors.emerald,
                icon: Icons.lock_rounded,
              ),
            ],
          ),
          const SizedBox(height: 14),
          _SparklineCard(
            title: 'Ping RTT',
            value: '${telemetry.pingMs.toStringAsFixed(1)} ms',
            values: rttValues,
            color: PsColors.cyan,
          ),
          const SizedBox(height: 10),
          _SparklineCard(
            title: 'EWMA Average Latency',
            value: '${telemetry.avgLatencyMs.toStringAsFixed(1)} ms',
            values: avgValues,
            color: PsColors.emerald,
          ),
          const SizedBox(height: 10),
          _SparklineCard(
            title: 'RFC 3550 Jitter',
            value: '${telemetry.jitterMs.toStringAsFixed(2)} ms',
            values: jitterValues,
            color: PsColors.amber,
          ),
          const SizedBox(height: 10),
          _SparklineCard(
            title: 'Rolling Packet Loss (256-seq)',
            value: '${telemetry.packetLossPct.toStringAsFixed(2)} %',
            values: lossValues,
            color: PsColors.crimson,
            maxValue: 100.0,
          ),
          const SizedBox(height: 14),
          Row(
            children: [
              Expanded(
                child: PsMetricCard(
                  label: 'Tx Packets',
                  value: '${telemetry.txPackets}',
                  subtitle: '${telemetry.txPps.toStringAsFixed(0)} pps',
                ),
              ),
              const SizedBox(width: 8),
              Expanded(
                child: PsMetricCard(
                  label: 'Rx Packets',
                  value: '${telemetry.rxPackets}',
                  subtitle: '${telemetry.rxPps.toStringAsFixed(0)} pps',
                  accent: PsColors.emerald,
                ),
              ),
            ],
          ),
          const SizedBox(height: 8),
          Row(
            children: [
              Expanded(
                child: PsMetricCard(
                  label: 'Wire Bitrate',
                  value: telemetry.wireKbps.toStringAsFixed(1),
                  unit: 'kbps',
                  accent: PsColors.violet,
                ),
              ),
              const SizedBox(width: 8),
              Expanded(
                child: PsMetricCard(
                  label: 'Safety Drops',
                  value: '${telemetry.outOfOrderDrops + telemetry.antiReplayDrops}',
                  subtitle: 'Watchdog trips: ${telemetry.watchdogTrips}',
                  accent: PsColors.amber,
                ),
              ),
            ],
          ),
          const SizedBox(height: 14),
          OutlinedButton.icon(
            onPressed: () {
              final json = collector.exportReportJson(sessionId: sessionId);
              Clipboard.setData(ClipboardData(text: json));
              ScaffoldMessenger.of(context).showSnackBar(
                const SnackBar(content: Text('Exported JSON diagnostic report to clipboard')),
              );
            },
            icon: const Icon(Icons.copy_all_rounded),
            label: const Text('Export JSON Diagnostic Report'),
          ),
        ],
      ),
    );
  }
}

class _SparklineCard extends StatelessWidget {
  const _SparklineCard({
    required this.title,
    required this.value,
    required this.values,
    required this.color,
    this.maxValue,
  });

  final String title;
  final String value;
  final List<double> values;
  final Color color;
  final double? maxValue;

  @override
  Widget build(BuildContext context) {
    return PsSectionCard(
      title: title,
      trailing: Text(
        value,
        style: PsTextStyles.monoMetric.copyWith(fontSize: 15, color: color),
      ),
      child: SizedBox(
        height: 68,
        width: double.infinity,
        child: CustomPaint(
          painter: SparklinePainter(
            values: values,
            color: color,
            maxValue: maxValue,
          ),
        ),
      ),
    );
  }
}
