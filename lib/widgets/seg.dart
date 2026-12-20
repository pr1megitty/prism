import 'dart:math' as math;

import 'package:flutter/material.dart';

import '../theme.dart';

/// A small "pick one" control: a row of options in a rounded pill.
class Seg<T> extends StatelessWidget {
  final T value;
  final List<(T, Widget)> options;
  final ValueChanged<T> onChanged;
  const Seg({super.key, required this.value, required this.options, required this.onChanged});

  @override
  Widget build(BuildContext context) {
    return Container(
      padding: const EdgeInsets.all(3),
      decoration: BoxDecoration(
        color: Colors.white.withValues(alpha: 0.08),
        borderRadius: BorderRadius.circular(kRadiusControl),
      ),
      child: Wrap(
        spacing: 2,
        runSpacing: 2,
        children: [
          for (final (v, child) in options)
            GestureDetector(
              behavior: HitTestBehavior.opaque,
              onTap: () => onChanged(v),
              child: MouseRegion(
                cursor: SystemMouseCursors.click,
                child: AnimatedContainer(
                  duration: Motion.micro,
                  constraints: const BoxConstraints(minWidth: 44),
                  padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 8),
                  alignment: Alignment.center,
                  decoration: BoxDecoration(
                    color: v == value ? Colors.white.withValues(alpha: 0.16) : Colors.transparent,
                    borderRadius: BorderRadius.circular(math.max(0, kRadiusControl - 3)),
                  ),
                  child: DefaultTextStyle.merge(
                    style: TextStyle(
                      fontWeight: FontWeight.w600,
                      color: v == value ? kText1 : kText2,
                    ),
                    child: child,
                  ),
                ),
              ),
            ),
        ],
      ),
    );
  }
}
