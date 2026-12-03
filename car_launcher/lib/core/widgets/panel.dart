import 'package:flutter/material.dart';

import '../theme.dart';

/// Glass card: translucent fill with a soft top highlight and a 1 px light border.
/// No BackdropFilter: over a smooth gradient it looks the same and costs nothing on the GPU.
class Panel extends StatelessWidget {
  const Panel({
    super.key,
    required this.child,
    this.padding = const EdgeInsets.all(24),
    this.glow,
  });

  static const radius = 28.0;

  final Widget child;
  final EdgeInsets padding;

  /// Optional colored outer glow (warnings).
  final Color? glow;

  @override
  Widget build(BuildContext context) {
    return Container(
      padding: padding,
      decoration: BoxDecoration(
        borderRadius: BorderRadius.circular(radius),
        border: Border.all(color: glow?.withValues(alpha: 0.6) ?? AppColors.glassBorder),
        gradient: const LinearGradient(
          begin: Alignment.topLeft,
          end: Alignment.bottomRight,
          colors: [AppColors.glassHighlight, AppColors.glass],
        ),
        boxShadow: [
          if (glow != null) BoxShadow(color: glow!.withValues(alpha: 0.35), blurRadius: 32),
        ],
      ),
      child: child,
    );
  }
}
