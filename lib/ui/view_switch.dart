import 'package:flutter/material.dart';

import 'pace_colors.dart';

class ViewSwitchOption {
  final String label;
  final Key key;
  final VoidCallback? onSelected;
  const ViewSwitchOption(this.label, this.key, this.onSelected);
}

/// Keeps the records views in one place without replacing their owning state.
class ViewSwitch extends StatelessWidget {
  final int selected;
  final List<ViewSwitchOption> options;
  final Color? selectedForeground, indicatorColor;
  const ViewSwitch({
    super.key,
    required this.selected,
    required this.options,
    this.selectedForeground,
    this.indicatorColor,
  });

  @override
  Widget build(BuildContext context) {
    final colors = Theme.of(context).brightness == Brightness.dark
        ? PaceColors.dark
        : PaceColors.homeLight;
    final alignment = options.length == 1
        ? Alignment.bottomCenter
        : Alignment(-1 + 2 * selected / (options.length - 1), 1);
    return Stack(
      children: [
        Positioned.fill(
          child: IgnorePointer(
            child: AnimatedAlign(
              duration: MediaQuery.disableAnimationsOf(context)
                  ? Duration.zero
                  : const Duration(milliseconds: 180),
              curve: Curves.easeOut,
              alignment: alignment,
              child: FractionallySizedBox(
                widthFactor: 1 / options.length,
                child: Padding(
                  padding: const EdgeInsets.only(bottom: 3),
                  child: Center(
                    heightFactor: 1,
                    child: DecoratedBox(
                      decoration: BoxDecoration(
                        color: indicatorColor ?? colors.brand,
                        borderRadius: BorderRadius.circular(1),
                      ),
                      child: const SizedBox(width: 24, height: 2),
                    ),
                  ),
                ),
              ),
            ),
          ),
        ),
        Row(
          crossAxisAlignment: CrossAxisAlignment.center,
          children: [
            for (var i = 0; i < options.length; i++)
              Expanded(
                child: Semantics(
                  selected: selected == i,
                  inMutuallyExclusiveGroup: true,
                  child: TextButton(
                    key: options[i].key,
                    onPressed: options[i].onSelected == null
                        ? null
                        : selected == i
                        ? () {}
                        : options[i].onSelected,
                    style: TextButton.styleFrom(
                      minimumSize: const Size(48, 48),
                      padding: const EdgeInsets.symmetric(
                        horizontal: 6,
                        vertical: 8,
                      ),
                      foregroundColor: selected == i
                          ? selectedForeground ?? colors.text
                          : colors.textSecondary,
                      textStyle: TextStyle(
                        fontSize: 13,
                        fontWeight: selected == i
                            ? FontWeight.w800
                            : FontWeight.w600,
                      ),
                    ),
                    child: Text(options[i].label, textAlign: TextAlign.center),
                  ),
                ),
              ),
          ],
        ),
      ],
    );
  }
}
