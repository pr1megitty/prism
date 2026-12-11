import 'package:flutter/material.dart';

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
        color: Colors.white10,
        borderRadius: BorderRadius.circular(12),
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
                  duration: const Duration(milliseconds: 120),
                  constraints: const BoxConstraints(minWidth: 44),
                  padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 8),
                  alignment: Alignment.center,
                  decoration: BoxDecoration(
                    color: v == value ? Colors.white24 : Colors.transparent,
                    borderRadius: BorderRadius.circular(9),
                  ),
                  child: DefaultTextStyle.merge(
                    style: TextStyle(
                      fontWeight: FontWeight.w600,
                      color: v == value ? Colors.white : Colors.white70,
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
