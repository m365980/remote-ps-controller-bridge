import 'package:flutter/material.dart';

import '../theme/ps_theme.dart';

/// Atmospheric PlayStation 5 cosmic scaffold with dual radial nebula glows,
/// subtle micro-grid & sacred symbol (`△ ○ × □`) vector backdrop, and centered
/// responsive content constraint.
class PsAmbientScaffold extends StatelessWidget {
  const PsAmbientScaffold({
    super.key,
    this.appBar,
    required this.body,
    this.bottomNavigationBar,
    this.accentGlow = PsColors.cobalt,
    this.maxContentWidth = 1040,
  });

  final PreferredSizeWidget? appBar;
  final Widget body;
  final Widget? bottomNavigationBar;
  final Color accentGlow;
  final double maxContentWidth;

  @override
  Widget build(BuildContext context) {
    return Stack(
      fit: StackFit.expand,
      children: [
        Positioned.fill(
          child: ColoredBox(
            color: PsColors.bgDeep,
            child: IgnorePointer(
              child: CustomPaint(
                painter: _PsCosmicBackdropPainter(accentGlow: accentGlow),
              ),
            ),
          ),
        ),
        Scaffold(
          backgroundColor: Colors.transparent,
          appBar: appBar,
          bottomNavigationBar: bottomNavigationBar,
          body: Align(
            alignment: Alignment.topCenter,
            child: ConstrainedBox(
              constraints: BoxConstraints(maxWidth: maxContentWidth),
              child: body,
            ),
          ),
        ),
      ],
    );
  }
}

class _PsCosmicBackdropPainter extends CustomPainter {
  const _PsCosmicBackdropPainter({required this.accentGlow});

  final Color accentGlow;

  @override
  void paint(Canvas canvas, Size size) {
    if (size.width <= 0 || size.height <= 0) return;
    final rect = Offset.zero & size;

    // Base cosmic midnight vertical gradient
    canvas.drawRect(
      rect,
      Paint()
        ..shader = const LinearGradient(
          begin: Alignment.topCenter,
          end: Alignment.bottomCenter,
          colors: [PsColors.bgCosmic, PsColors.bgDeep],
          stops: [0.0, 0.72],
        ).createShader(rect),
    );

    // Top-left atmospheric radial glow
    final topLeftRadius = size.shortestSide * 0.85;
    canvas.drawCircle(
      Offset(size.width * 0.12, -size.height * 0.06),
      topLeftRadius,
      Paint()
        ..shader = RadialGradient(
          colors: [
            accentGlow.withValues(alpha: 0.22),
            PsColors.psBlue.withValues(alpha: 0.08),
            Colors.transparent,
          ],
          stops: const [0.0, 0.45, 1.0],
        ).createShader(
          Rect.fromCircle(
            center: Offset(size.width * 0.12, -size.height * 0.06),
            radius: topLeftRadius,
          ),
        ),
    );

    // Top-right secondary cyan/PS-blue glow
    final topRightRadius = size.shortestSide * 0.75;
    canvas.drawCircle(
      Offset(size.width * 0.90, size.height * 0.05),
      topRightRadius,
      Paint()
        ..shader = RadialGradient(
          colors: [
            PsColors.cyan.withValues(alpha: 0.12),
            PsColors.psBlue.withValues(alpha: 0.05),
            Colors.transparent,
          ],
          stops: const [0.0, 0.5, 1.0],
        ).createShader(
          Rect.fromCircle(
            center: Offset(size.width * 0.90, size.height * 0.05),
            radius: topRightRadius,
          ),
        ),
    );

    // Subtle micro-grid lines (0.035 alpha)
    final gridPaint = Paint()
      ..color = Colors.white.withValues(alpha: 0.03)
      ..strokeWidth = 1.0;
    const gridStep = 64.0;
    for (double x = 0; x < size.width; x += gridStep) {
      canvas.drawLine(Offset(x, 0), Offset(x, size.height), gridPaint);
    }
    for (double y = 0; y < size.height; y += gridStep) {
      canvas.drawLine(Offset(0, y), Offset(size.width, y), gridPaint);
    }

    // Low-opacity (0.04) vector PlayStation sacred symbols (△, ○, ×, □)
    final glyphPaint = Paint()
      ..color = Colors.white.withValues(alpha: 0.04)
      ..style = PaintingStyle.stroke
      ..strokeWidth = 1.6
      ..strokeCap = StrokeCap.round
      ..strokeJoin = StrokeJoin.round;

    const tile = 192.0;
    var rowIdx = 0;
    for (double y = 54; y < size.height + 32; y += tile * 0.78) {
      var colIdx = 0;
      final xOffset = (rowIdx.isOdd) ? tile * 0.5 : 0.0;
      for (double x = 48 + xOffset; x < size.width + 32; x += tile) {
        final kind = (rowIdx * 3 + colIdx) % 4;
        final c = Offset(x, y);
        const r = 9.0;
        switch (kind) {
          case 0: // Triangle
            final tri = Path()
              ..moveTo(c.dx, c.dy - r)
              ..lineTo(c.dx + r * 0.92, c.dy + r * 0.72)
              ..lineTo(c.dx - r * 0.92, c.dy + r * 0.72)
              ..close();
            canvas.drawPath(tri, glyphPaint);
          case 1: // Circle
            canvas.drawCircle(c, r * 0.85, glyphPaint);
          case 2: // Cross
            const d = r * 0.72;
            canvas.drawLine(
              Offset(c.dx - d, c.dy - d),
              Offset(c.dx + d, c.dy + d),
              glyphPaint,
            );
            canvas.drawLine(
              Offset(c.dx + d, c.dy - d),
              Offset(c.dx - d, c.dy + d),
              glyphPaint,
            );
          case 3: // Square
            canvas.drawRRect(
              RRect.fromRectAndRadius(
                Rect.fromCenter(center: c, width: r * 1.5, height: r * 1.5),
                const Radius.circular(2),
              ),
              glyphPaint,
            );
        }
        colIdx++;
      }
      rowIdx++;
    }
  }

  @override
  bool shouldRepaint(covariant _PsCosmicBackdropPainter oldDelegate) =>
      oldDelegate.accentGlow != accentGlow;
}

/// Layered obsidian gradient card with crisp specular border and optional tap
/// feedback.
class PsGlassCard extends StatelessWidget {
  const PsGlassCard({
    super.key,
    required this.child,
    this.padding = const EdgeInsets.all(16),
    this.accentColor,
    this.borderRadius = 16,
    this.onTap,
  });

  final Widget child;
  final EdgeInsetsGeometry padding;
  final Color? accentColor;
  final double borderRadius;
  final VoidCallback? onTap;

  @override
  Widget build(BuildContext context) {
    final radius = BorderRadius.circular(borderRadius);
    final borderColor =
        accentColor?.withValues(alpha: 0.45) ?? PsColors.surfaceBorder;

    return Container(
      decoration: BoxDecoration(
        gradient: const LinearGradient(
          begin: Alignment.topLeft,
          end: Alignment.bottomRight,
          colors: [PsColors.surfaceElevated, PsColors.surface],
        ),
        borderRadius: radius,
        border: Border.all(color: borderColor, width: 1.0),
        boxShadow: [
          BoxShadow(
            color: accentColor != null
                ? accentColor!.withValues(alpha: 0.10)
                : Colors.black.withValues(alpha: 0.34),
            blurRadius: 16,
            offset: const Offset(0, 6),
          ),
        ],
      ),
      child: Material(
        color: Colors.transparent,
        borderRadius: radius,
        child: onTap != null
            ? InkWell(
                borderRadius: radius,
                splashColor: (accentColor ?? PsColors.cyan).withValues(alpha: 0.12),
                highlightColor:
                    (accentColor ?? PsColors.cyan).withValues(alpha: 0.06),
                onTap: onTap,
                child: Padding(padding: padding, child: child),
              )
            : Padding(padding: padding, child: child),
      ),
    );
  }
}

/// Connection quality signal bars + crisp monospaced grade pill (`EXCELLENT`,
/// `GOOD`, `FAIR`, `DEGRADED`, or `STANDBY` / `READY` when `pingMs <= 0`).
class PsSignalBars extends StatelessWidget {
  const PsSignalBars({
    super.key,
    required this.pingMs,
    required this.lossPct,
    this.showLabel = true,
    this.connected = false,
  });

  final double pingMs;
  final double lossPct;
  final bool showLabel;
  final bool connected;

  ({String grade, Color color, int activeBars}) _evaluate() {
    if (pingMs <= 0) {
      if (connected) {
        return (grade: 'READY', color: PsColors.cyan, activeBars: 4);
      }
      return (grade: 'STANDBY', color: PsColors.textSecondary, activeBars: 0);
    }
    if (pingMs < 25.0 && lossPct < 0.5) {
      return (grade: 'EXCELLENT', color: PsColors.emerald, activeBars: 4);
    }
    if (pingMs < 55.0 && lossPct < 1.5) {
      return (grade: 'GOOD', color: PsColors.cyan, activeBars: 3);
    }
    if (pingMs < 95.0 && lossPct < 4.0) {
      return (grade: 'FAIR', color: PsColors.amber, activeBars: 2);
    }
    return (grade: 'DEGRADED', color: PsColors.crimson, activeBars: 1);
  }

  @override
  Widget build(BuildContext context) {
    final (:grade, :color, :activeBars) = _evaluate();

    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 5),
      decoration: BoxDecoration(
        color: color.withValues(alpha: 0.12),
        borderRadius: BorderRadius.circular(999),
        border: Border.all(color: color.withValues(alpha: 0.42)),
      ),
      child: Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          Row(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.end,
            children: List.generate(4, (i) {
              final lit = i < activeBars;
              final h = 5.0 + i * 3.0;
              return Container(
                width: 3.2,
                height: h,
                margin: EdgeInsets.only(right: i == 3 ? 0 : 2.2),
                decoration: BoxDecoration(
                  color: lit ? color : PsColors.surfaceBorder,
                  borderRadius: BorderRadius.circular(1.5),
                  boxShadow: lit
                      ? [
                          BoxShadow(
                            color: color.withValues(alpha: 0.55),
                            blurRadius: 4,
                          ),
                        ]
                      : null,
                ),
              );
            }),
          ),
          if (showLabel) ...[
            const SizedBox(width: 7),
            Flexible(
              child: Text(
                grade,
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                style: PsTextStyles.monoLabel.copyWith(
                  color: color,
                  fontWeight: FontWeight.w800,
                  fontSize: 10.5,
                  letterSpacing: 0.7,
                ),
              ),
            ),
          ],
        ],
      ),
    );
  }
}

/// Sleek participant card for the Dual-Peer Esports topology header.
class PsPeerNodeCard extends StatelessWidget {
  const PsPeerNodeCard({
    super.key,
    required this.roleLabel,
    required this.title,
    required this.subtitle,
    required this.icon,
    required this.accent,
    required this.connected,
    this.badgeText,
  });

  final String roleLabel;
  final String title;
  final String subtitle;
  final IconData icon;
  final Color accent;
  final bool connected;
  final String? badgeText;

  @override
  Widget build(BuildContext context) {
    final statusColor = connected ? PsColors.emerald : PsColors.textMuted;

    return Container(
      padding: const EdgeInsets.all(13),
      decoration: BoxDecoration(
        gradient: const LinearGradient(
          begin: Alignment.topLeft,
          end: Alignment.bottomRight,
          colors: [PsColors.surfaceElevated, PsColors.surface],
        ),
        borderRadius: BorderRadius.circular(14),
        border: Border.all(
          color: connected
              ? accent.withValues(alpha: 0.48)
              : PsColors.surfaceBorder,
        ),
        boxShadow: [
          BoxShadow(
            color: connected
                ? accent.withValues(alpha: 0.10)
                : Colors.black.withValues(alpha: 0.25),
            blurRadius: 12,
            offset: const Offset(0, 4),
          ),
        ],
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        mainAxisSize: MainAxisSize.min,
        children: [
          Row(
            children: [
              Container(
                width: 7,
                height: 7,
                decoration: BoxDecoration(
                  color: statusColor,
                  shape: BoxShape.circle,
                  boxShadow: connected
                      ? [
                          BoxShadow(
                            color: statusColor.withValues(alpha: 0.75),
                            blurRadius: 6,
                          ),
                        ]
                      : null,
                ),
              ),
              const SizedBox(width: 6),
              Expanded(
                child: Text(
                  roleLabel.toUpperCase(),
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: PsTextStyles.monoLabel.copyWith(
                    color: accent,
                    fontWeight: FontWeight.w800,
                    fontSize: 10.5,
                  ),
                ),
              ),
              if (badgeText != null) ...[
                const SizedBox(width: 6),
                Flexible(
                  child: Container(
                    padding: const EdgeInsets.symmetric(
                      horizontal: 7,
                      vertical: 2.5,
                    ),
                    decoration: BoxDecoration(
                      color: accent.withValues(alpha: 0.14),
                      borderRadius: BorderRadius.circular(999),
                      border: Border.all(color: accent.withValues(alpha: 0.38)),
                    ),
                    child: Text(
                      badgeText!,
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: TextStyle(
                        fontSize: 10,
                        fontWeight: FontWeight.w700,
                        color: accent,
                      ),
                    ),
                  ),
                ),
              ],
            ],
          ),
          const SizedBox(height: 10),
          Row(
            children: [
              Container(
                width: 38,
                height: 38,
                decoration: BoxDecoration(
                  gradient: RadialGradient(
                    colors: [
                      accent.withValues(alpha: 0.28),
                      accent.withValues(alpha: 0.10),
                    ],
                  ),
                  borderRadius: BorderRadius.circular(11),
                  border: Border.all(color: accent.withValues(alpha: 0.45)),
                ),
                child: Icon(icon, size: 20, color: accent),
              ),
              const SizedBox(width: 10),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    Text(
                      title,
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: const TextStyle(
                        fontSize: 13.5,
                        fontWeight: FontWeight.w800,
                        color: PsColors.textPrimary,
                      ),
                    ),
                    const SizedBox(height: 2),
                    Text(
                      subtitle,
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: const TextStyle(
                        fontSize: 11.5,
                        color: PsColors.textSecondary,
                      ),
                    ),
                  ],
                ),
              ),
            ],
          ),
        ],
      ),
    );
  }
}

/// High-craft PlayStation gradient CTA button with soft neon glow shadow,
/// optional leading icon, destructive crimson variant, and loading spinner.
class PsPrimaryButton extends StatelessWidget {
  const PsPrimaryButton({
    super.key,
    required this.label,
    this.icon,
    required this.onPressed,
    this.gradientColors,
    this.isDestructive = false,
    this.isLoading = false,
  });

  final String label;
  final IconData? icon;
  final VoidCallback? onPressed;
  final List<Color>? gradientColors;
  final bool isDestructive;
  final bool isLoading;

  @override
  Widget build(BuildContext context) {
    final enabled = onPressed != null && !isLoading;
    final colors = gradientColors ??
        (isDestructive
            ? const [Color(0xFFD91E48), PsColors.crimson]
            : const [PsColors.psBlue, PsColors.cyan]);
    final radius = BorderRadius.circular(12);

    return AnimatedOpacity(
      duration: const Duration(milliseconds: 140),
      opacity: enabled || isLoading ? 1.0 : 0.52,
      child: Container(
        constraints: const BoxConstraints(minHeight: 46),
        decoration: BoxDecoration(
          gradient: LinearGradient(
            begin: Alignment.centerLeft,
            end: Alignment.centerRight,
            colors: enabled || isLoading
                ? colors
                : const [PsColors.surfaceElevated, PsColors.surfaceElevated],
          ),
          borderRadius: radius,
          border: Border.all(
            color: enabled || isLoading
                ? Colors.white.withValues(alpha: 0.22)
                : PsColors.surfaceBorder,
          ),
          boxShadow: enabled
              ? [
                  BoxShadow(
                    color: colors.last.withValues(alpha: 0.30),
                    blurRadius: 14,
                    offset: const Offset(0, 4),
                  ),
                ]
              : null,
        ),
        child: Material(
          color: Colors.transparent,
          borderRadius: radius,
          child: InkWell(
            borderRadius: radius,
            onTap: enabled ? onPressed : null,
            child: Padding(
              padding: const EdgeInsets.symmetric(horizontal: 18, vertical: 12),
              child: Row(
                mainAxisSize: MainAxisSize.min,
                mainAxisAlignment: MainAxisAlignment.center,
                children: [
                  if (isLoading) ...[
                    const SizedBox(
                      width: 16,
                      height: 16,
                      child: CircularProgressIndicator(
                        strokeWidth: 2.2,
                        valueColor: AlwaysStoppedAnimation<Color>(Colors.white),
                      ),
                    ),
                    const SizedBox(width: 10),
                  ] else if (icon != null) ...[
                    Icon(icon, size: 18, color: Colors.white),
                    const SizedBox(width: 8),
                  ],
                  Flexible(
                    child: Text(
                      label,
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: const TextStyle(
                        color: Colors.white,
                        fontSize: 13.5,
                        fontWeight: FontWeight.w800,
                        letterSpacing: 0.3,
                      ),
                    ),
                  ),
                ],
              ),
            ),
          ),
        ),
      ),
    );
  }
}

/// Displays a 6-character Crockford Base32 session invite code as 6 glowing
/// monospaced keycap tiles with `-` placeholders and an optional Copy button.
class PsCodeDisplay extends StatelessWidget {
  const PsCodeDisplay({
    super.key,
    required this.code,
    this.onCopy,
    this.label = 'PRIVATE SESSION INVITE CODE',
  });

  final String code;
  final VoidCallback? onCopy;
  final String label;

  @override
  Widget build(BuildContext context) {
    final normalized = code.trim().toUpperCase();
    final hasCode = normalized.isNotEmpty;

    return Container(
      padding: const EdgeInsets.all(14),
      decoration: BoxDecoration(
        color: PsColors.bgDeep.withValues(alpha: 0.72),
        borderRadius: BorderRadius.circular(14),
        border: Border.all(
          color: hasCode
              ? PsColors.cyan.withValues(alpha: 0.42)
              : PsColors.surfaceBorder,
        ),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        mainAxisSize: MainAxisSize.min,
        children: [
          Row(
            children: [
              const Icon(Icons.vpn_key_rounded, size: 14, color: PsColors.cyan),
              const SizedBox(width: 6),
              Expanded(
                child: Text(
                  label,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: PsTextStyles.monoLabel.copyWith(
                    color: PsColors.textSecondary,
                    fontWeight: FontWeight.w700,
                  ),
                ),
              ),
              if (onCopy != null) ...[
                const SizedBox(width: 8),
                InkWell(
                  borderRadius: BorderRadius.circular(8),
                  onTap: hasCode ? onCopy : null,
                  child: Container(
                    padding: const EdgeInsets.symmetric(
                      horizontal: 9,
                      vertical: 4,
                    ),
                    decoration: BoxDecoration(
                      color: hasCode
                          ? PsColors.psBlue.withValues(alpha: 0.28)
                          : PsColors.surfaceElevated,
                      borderRadius: BorderRadius.circular(8),
                      border: Border.all(
                        color: hasCode
                            ? PsColors.cyan.withValues(alpha: 0.48)
                            : PsColors.surfaceBorder,
                      ),
                    ),
                    child: Row(
                      mainAxisSize: MainAxisSize.min,
                      children: [
                        Icon(
                          Icons.copy_rounded,
                          size: 13,
                          color: hasCode ? PsColors.psGlow : PsColors.textMuted,
                        ),
                        const SizedBox(width: 4),
                        Text(
                          'COPY',
                          style: PsTextStyles.monoLabel.copyWith(
                            fontSize: 10.5,
                            fontWeight: FontWeight.w800,
                            color:
                                hasCode ? PsColors.psGlow : PsColors.textMuted,
                          ),
                        ),
                      ],
                    ),
                  ),
                ),
              ],
            ],
          ),
          const SizedBox(height: 12),
          FittedBox(
            fit: BoxFit.scaleDown,
            alignment: Alignment.centerLeft,
            child: Row(
              mainAxisSize: MainAxisSize.min,
              children: List.generate(6, (index) {
                final filled = index < normalized.length;
                final ch = filled ? normalized[index] : '-';
                return Container(
                  width: 44,
                  height: 52,
                  margin: EdgeInsets.only(right: index == 5 ? 0 : 8),
                  alignment: Alignment.center,
                  decoration: BoxDecoration(
                    gradient: LinearGradient(
                      begin: Alignment.topCenter,
                      end: Alignment.bottomCenter,
                      colors: filled
                          ? [
                              PsColors.surfaceElevated,
                              PsColors.bgCosmic,
                            ]
                          : [
                              PsColors.surface,
                              PsColors.bgDeep,
                            ],
                    ),
                    borderRadius: BorderRadius.circular(11),
                    border: Border.all(
                      color: filled
                          ? PsColors.cyan.withValues(alpha: 0.65)
                          : PsColors.surfaceBorder,
                      width: filled ? 1.4 : 1.0,
                    ),
                    boxShadow: filled
                        ? [
                            BoxShadow(
                              color: PsColors.cyan.withValues(alpha: 0.18),
                              blurRadius: 10,
                              offset: const Offset(0, 3),
                            ),
                          ]
                        : null,
                  ),
                  child: Text(
                    ch,
                    style: PsTextStyles.hudCode.copyWith(
                      fontSize: 22,
                      letterSpacing: 0,
                      color: filled ? PsColors.psGlow : PsColors.textMuted,
                    ),
                  ),
                );
              }),
            ),
          ),
        ],
      ),
    );
  }
}

/// Clean responsive horizontal `Wrap` of numbered step pills (`01`, `02`, `03`)
/// highlighting completed and active steps.
class PsStepPillBar extends StatelessWidget {
  const PsStepPillBar({
    super.key,
    required this.steps,
    required this.currentIndex,
  });

  final List<String> steps;
  final int currentIndex;

  @override
  Widget build(BuildContext context) {
    return Wrap(
      spacing: 8,
      runSpacing: 8,
      children: List.generate(steps.length, (i) {
        final isCompleted = i < currentIndex;
        final isActive = i == currentIndex;
        final numStr = (i + 1).toString().padLeft(2, '0');

        final accent = isCompleted
            ? PsColors.emerald
            : (isActive ? PsColors.cyan : PsColors.textMuted);

        return Container(
          padding: const EdgeInsets.symmetric(horizontal: 11, vertical: 7),
          decoration: BoxDecoration(
            gradient: isActive
                ? LinearGradient(
                    colors: [
                      PsColors.psBlue.withValues(alpha: 0.36),
                      PsColors.cyan.withValues(alpha: 0.14),
                    ],
                  )
                : null,
            color: isActive
                ? null
                : (isCompleted
                    ? PsColors.emerald.withValues(alpha: 0.10)
                    : PsColors.surface),
            borderRadius: BorderRadius.circular(999),
            border: Border.all(
              color: isActive
                  ? PsColors.cyan.withValues(alpha: 0.72)
                  : (isCompleted
                      ? PsColors.emerald.withValues(alpha: 0.45)
                      : PsColors.surfaceBorder),
              width: isActive ? 1.3 : 1.0,
            ),
            boxShadow: isActive
                ? [
                    BoxShadow(
                      color: PsColors.cyan.withValues(alpha: 0.18),
                      blurRadius: 10,
                    ),
                  ]
                : null,
          ),
          child: Row(
            mainAxisSize: MainAxisSize.min,
            children: [
              Container(
                padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 2),
                decoration: BoxDecoration(
                  color: accent.withValues(alpha: 0.18),
                  borderRadius: BorderRadius.circular(999),
                ),
                child: isCompleted
                    ? Icon(Icons.check_rounded, size: 12, color: accent)
                    : Text(
                        numStr,
                        style: PsTextStyles.monoLabel.copyWith(
                          fontSize: 10,
                          fontWeight: FontWeight.w800,
                          color: accent,
                        ),
                      ),
              ),
              const SizedBox(width: 7),
              Flexible(
                child: Text(
                  steps[i],
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: TextStyle(
                    fontSize: 12,
                    fontWeight: isActive ? FontWeight.w800 : FontWeight.w600,
                    color: isActive
                        ? PsColors.textPrimary
                        : (isCompleted
                            ? PsColors.emerald
                            : PsColors.textSecondary),
                  ),
                ),
              ),
            ],
          ),
        );
      }),
    );
  }
}
