import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../providers/app_providers.dart';
import '../theme/ps_theme.dart';
import '../widgets/controller_painter.dart';
import '../widgets/ps_chrome.dart';
import '../widgets/status_badges.dart';

class NetworkDashboardScreen extends ConsumerWidget {
  const NetworkDashboardScreen({super.key});

  Future<void> _showExportModal(
    BuildContext context, {
    required String jsonReport,
  }) async {
    await Clipboard.setData(ClipboardData(text: jsonReport));
    if (!context.mounted) return;
    await showModalBottomSheet<void>(
      context: context,
      isScrollControlled: true,
      backgroundColor: PsColors.surface,
      shape: const RoundedRectangleBorder(
        borderRadius: BorderRadius.vertical(top: Radius.circular(20)),
      ),
      builder: (ctx) => SafeArea(
        child: Padding(
          padding: const EdgeInsets.all(18),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              Row(
                children: [
                  const Icon(
                    Icons.data_object_rounded,
                    color: PsColors.cyan,
                    size: 22,
                  ),
                  const SizedBox(width: 10),
                  const Expanded(
                    child: Text(
                      'Telemetry JSON Diagnostic Report',
                      style: TextStyle(
                        fontSize: 16,
                        fontWeight: FontWeight.w700,
                      ),
                    ),
                  ),
                  PsStatusBadge(
                    label: 'Copied',
                    color: PsColors.emerald,
                    icon: Icons.check_rounded,
                  ),
                ],
              ),
              const SizedBox(height: 12),
              Container(
                constraints: const BoxConstraints(maxHeight: 280),
                padding: const EdgeInsets.all(12),
                decoration: BoxDecoration(
                  color: PsColors.bgDeep,
                  borderRadius: BorderRadius.circular(12),
                  border: Border.all(color: PsColors.surfaceBorder),
                ),
                child: SingleChildScrollView(
                  child: SelectableText(
                    jsonReport,
                    style: PsTextStyles.monoLabel.copyWith(
                      color: PsColors.textPrimary,
                      fontSize: 11.5,
                      height: 1.4,
                    ),
                  ),
                ),
              ),
              const SizedBox(height: 14),
              Row(
                children: [
                  Expanded(
                    child: OutlinedButton(
                      onPressed: () => Navigator.of(ctx).pop(),
                      child: const Text('Close'),
                    ),
                  ),
                  const SizedBox(width: 10),
                  Expanded(
                    child: ElevatedButton.icon(
                      onPressed: () {
                        Clipboard.setData(ClipboardData(text: jsonReport));
                        Navigator.of(ctx).pop();
                        ScaffoldMessenger.of(context).showSnackBar(
                          const SnackBar(
                            content: Text(
                              'Diagnostic JSON report copied to clipboard',
                            ),
                          ),
                        );
                      },
                      icon: const Icon(Icons.copy_rounded, size: 17),
                      label: const Text('Copy JSON'),
                    ),
                  ),
                ],
              ),
            ],
          ),
        ),
      ),
    );
  }

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final telemetry = ref.watch(telemetrySnapshotProvider).valueOrNull ??
        ref.read(telemetryCollectorProvider).current;
    final sessionState = ref.watch(activeSessionStateProvider).valueOrNull ??
        ref.read(sessionCoordinatorProvider).state;
    final collector = ref.read(telemetryCollectorProvider);
    final sessionId = sessionState.session?.id;

    final rttValues = telemetry.history
        .map((s) => s.pingMs)
        .toList(growable: false);
    final avgValues = telemetry.history
        .map((s) => s.avgLatencyMs)
        .toList(growable: false);
    final jitterValues = telemetry.history
        .map((s) => s.jitterMs)
        .toList(growable: false);
    final lossValues = telemetry.history
        .map((s) => s.packetLossPct)
        .toList(growable: false);

    return PsAmbientScaffold(
      accentGlow: PsColors.cyan,
      appBar: AppBar(
        title: const Text('Network Performance'),
        actions: [
          IconButton(
            tooltip: 'Export JSON report',
            onPressed: () {
              final json = collector.exportReportJson(sessionId: sessionId);
              _showExportModal(context, jsonReport: json);
            },
            icon: const Icon(Icons.download_rounded),
          ),
        ],
      ),
      body: ListView(
        padding: const EdgeInsets.fromLTRB(16, 8, 16, 28),
        children: [
          // 1. Top Connection Health Summary Banner
          PsGlassCard(
            accentColor: PsColors.psBlue,
            padding: const EdgeInsets.all(16),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Wrap(
                  spacing: 12,
                  runSpacing: 10,
                  alignment: WrapAlignment.spaceBetween,
                  crossAxisAlignment: WrapCrossAlignment.center,
                  children: [
                    Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        const Text(
                          'REAL-TIME TRANSPORT & AEAD TELEMETRY',
                          style: PsTextStyles.monoLabel,
                        ),
                        const SizedBox(height: 4),
                        Text(
                          '${telemetry.wireKbps.toStringAsFixed(1)} kbps • ${telemetry.txPackets + telemetry.rxPackets} total frames',
                          style: PsTextStyles.monoMetric.copyWith(fontSize: 16),
                        ),
                      ],
                    ),
                    PsSignalBars(
                      pingMs: telemetry.pingMs,
                      lossPct: telemetry.packetLossPct,
                    ),
                  ],
                ),
                const SizedBox(height: 12),
                Wrap(
                  spacing: 8,
                  runSpacing: 8,
                  children: [
                    PsStatusBadge(
                      label: telemetry.activeTransport,
                      color: PsColors.cyan,
                      icon: Icons.swap_horiz_rounded,
                    ),
                    PsStatusBadge(
                      label: 'ICE: ${telemetry.icePairKind.label}',
                      color: PsColors.violet,
                      icon: Icons.hub_rounded,
                    ),
                    PsStatusBadge(
                      label: telemetry.cipherSuite,
                      color: PsColors.emerald,
                      icon: Icons.lock_rounded,
                    ),
                    PsStatusBadge(
                      label: sessionState.sasCode != null
                          ? 'SAS ${sessionState.sasCode}'
                          : 'SAS Standby',
                      color: sessionState.sasCode != null
                          ? PsColors.emerald
                          : PsColors.textSecondary,
                      icon: Icons.verified_user_rounded,
                    ),
                  ],
                ),
              ],
            ),
          ),
          const SizedBox(height: 14),

          // 2. Responsive 2x2 Grid (wide) / Stacked Cards (mobile) for 4 Live Sparklines
          LayoutBuilder(
            builder: (context, constraints) {
              final twoCol = constraints.maxWidth >= 700;
              final cardWidth = twoCol
                  ? (constraints.maxWidth - 12) / 2
                  : constraints.maxWidth;

              final charts = [
                _SparklineCard(
                  title: 'Ping RTT',
                  subtitle: '250 ms keepalive echo • 40 ms P2P target',
                  value: '${telemetry.pingMs.toStringAsFixed(1)} ms',
                  unitSuffix: 'ms',
                  values: rttValues,
                  color: PsColors.cyan,
                  thresholdValue: 40.0,
                ),
                _SparklineCard(
                  title: 'EWMA Average Latency',
                  subtitle: 'Smoothed RTT trend (α = 0.125)',
                  value: '${telemetry.avgLatencyMs.toStringAsFixed(1)} ms',
                  unitSuffix: 'ms',
                  values: avgValues,
                  color: PsColors.emerald,
                  thresholdValue: 40.0,
                ),
                _SparklineCard(
                  title: 'RFC 3550 Jitter',
                  subtitle: 'Inter-arrival variance estimator',
                  value: '${telemetry.jitterMs.toStringAsFixed(2)} ms',
                  unitSuffix: 'ms',
                  values: jitterValues,
                  color: PsColors.amber,
                  thresholdValue: 10.0,
                ),
                _SparklineCard(
                  title: 'Rolling Packet Loss (256-seq)',
                  subtitle: 'Sequence gap tracker • 1.0% threshold',
                  value: '${telemetry.packetLossPct.toStringAsFixed(2)} %',
                  unitSuffix: '%',
                  values: lossValues,
                  color: PsColors.crimson,
                  maxValue: 100.0,
                  thresholdValue: 1.0,
                ),
              ];

              return Wrap(
                spacing: 12,
                runSpacing: 12,
                children: [
                  for (final chart in charts)
                    SizedBox(width: cardWidth, child: chart),
                ],
              );
            },
          ),
          const SizedBox(height: 14),

          // 3. Security & Watchdog Pipeline Counters Grid
          PsSectionCard(
            title: 'Security & Watchdog Pipeline Counters',
            subtitle:
                'AEAD anti-replay 64-packet window, monotonic ordering & 120 ms dead-man neutralizer',
            icon: Icons.security_rounded,
            accent: PsColors.emerald,
            child: LayoutBuilder(
              builder: (context, constraints) {
                final cols = constraints.maxWidth >= 720 ? 3 : 2;
                final itemWidth =
                    (constraints.maxWidth - (cols - 1) * 10) / cols;

                final counters = [
                  PsMetricCard(
                    label: 'Tx Packets',
                    value: '${telemetry.txPackets}',
                    icon: Icons.north_east_rounded,
                    accent: PsColors.cyan,
                    subtitle: '${telemetry.txPps.toStringAsFixed(0)} pps',
                  ),
                  PsMetricCard(
                    label: 'Rx Packets',
                    value: '${telemetry.rxPackets}',
                    icon: Icons.south_west_rounded,
                    accent: PsColors.emerald,
                    subtitle: '${telemetry.rxPps.toStringAsFixed(0)} pps',
                  ),
                  PsMetricCard(
                    label: 'Wire Bitrate',
                    value: telemetry.wireKbps.toStringAsFixed(1),
                    unit: 'kbps',
                    icon: Icons.speed_rounded,
                    accent: PsColors.violet,
                    subtitle: '80-byte AEAD frames',
                  ),
                  PsMetricCard(
                    label: 'Out-of-Order Drops',
                    value: '${telemetry.outOfOrderDrops}',
                    icon: Icons.low_priority_rounded,
                    accent: telemetry.outOfOrderDrops == 0
                        ? PsColors.emerald
                        : PsColors.amber,
                    subtitle: 'Stale seq rejected',
                  ),
                  PsMetricCard(
                    label: 'Anti-Replay Rejects',
                    value: '${telemetry.antiReplayDrops}',
                    icon: Icons.gpp_good_rounded,
                    accent: telemetry.antiReplayDrops == 0
                        ? PsColors.emerald
                        : PsColors.crimson,
                    subtitle: '64-pkt bitmap guard',
                  ),
                  PsMetricCard(
                    label: '120ms Watchdog Trips',
                    value: '${telemetry.watchdogTrips}',
                    icon: Icons.timer_off_rounded,
                    accent: telemetry.watchdogTrips == 0
                        ? PsColors.cyan
                        : PsColors.amber,
                    subtitle: 'Auto-neutralize triggers',
                  ),
                ];

                return Wrap(
                  spacing: 10,
                  runSpacing: 10,
                  children: [
                    for (final card in counters)
                      SizedBox(width: itemWidth, child: card),
                  ],
                );
              },
            ),
          ),
          const SizedBox(height: 16),

          // 4. Export JSON Diagnostic Report Button
          PsPrimaryButton(
            label: 'Export JSON Diagnostic Report',
            icon: Icons.copy_all_rounded,
            onPressed: () {
              final json = collector.exportReportJson(sessionId: sessionId);
              _showExportModal(context, jsonReport: json);
            },
          ),
        ],
      ),
    );
  }
}

class _SparklineCard extends StatelessWidget {
  const _SparklineCard({
    required this.title,
    required this.subtitle,
    required this.value,
    required this.unitSuffix,
    required this.values,
    required this.color,
    this.maxValue,
    this.thresholdValue,
  });

  final String title;
  final String subtitle;
  final String value;
  final String unitSuffix;
  final List<double> values;
  final Color color;
  final double? maxValue;
  final double? thresholdValue;

  @override
  Widget build(BuildContext context) {
    final minStat = values.isEmpty
        ? 0.0
        : values.reduce((a, b) => a < b ? a : b);
    final peakStat = values.isEmpty
        ? 0.0
        : values.reduce((a, b) => a > b ? a : b);

    return PsSectionCard(
      title: title,
      subtitle: subtitle,
      accent: color,
      trailing: Text(
        value,
        style: PsTextStyles.monoMetric.copyWith(fontSize: 16, color: color),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Container(
            height: 82,
            padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 6),
            decoration: BoxDecoration(
              color: PsColors.bgDeep.withValues(alpha: 0.72),
              borderRadius: BorderRadius.circular(10),
              border: Border.all(color: PsColors.surfaceBorder),
            ),
            child: CustomPaint(
              painter: SparklinePainter(
                values: values,
                color: color,
                maxValue: maxValue,
                thresholdValue: thresholdValue,
              ),
              size: Size.infinite,
            ),
          ),
          const SizedBox(height: 8),
          Wrap(
            spacing: 12,
            runSpacing: 4,
            alignment: WrapAlignment.spaceBetween,
            children: [
              Text(
                'MIN ${minStat.toStringAsFixed(1)} $unitSuffix',
                style: PsTextStyles.monoLabel,
              ),
              Text(
                'PEAK ${peakStat.toStringAsFixed(1)} $unitSuffix',
                style: PsTextStyles.monoLabel,
              ),
              Text('${values.length} SAMPLES', style: PsTextStyles.monoLabel),
            ],
          ),
        ],
      ),
    );
  }
}
