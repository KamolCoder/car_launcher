import 'package:flutter/material.dart';

/// Lays tiles out in two balanced columns on wide screens, one column otherwise.
class TwoColumns extends StatelessWidget {
  const TwoColumns({super.key, required this.wide, required this.children, this.gap = 10, this.runGap});

  final bool wide;
  final List<Widget> children;
  /// Horizontal gap between the columns.
  final double gap;

  /// Vertical gap between tiles; defaults to [gap].
  final double? runGap;

  @override
  Widget build(BuildContext context) {
    Widget column(List<Widget> items) => Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            for (var i = 0; i < items.length; i++) ...[
              if (i > 0 && (runGap ?? gap) > 0) SizedBox(height: runGap ?? gap),
              items[i],
            ],
          ],
        );
    if (!wide) return column(children);
    final left = <Widget>[];
    final right = <Widget>[];
    for (var i = 0; i < children.length; i++) {
      (i.isEven ? left : right).add(children[i]);
    }
    return Row(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Expanded(child: column(left)),
        SizedBox(width: gap),
        Expanded(child: column(right)),
      ],
    );
  }
}
