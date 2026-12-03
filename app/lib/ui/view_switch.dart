import 'package:flutter/material.dart';

import 'design.dart';

class ViewSwitchOption {
  final String label;
  final Key key;
  final VoidCallback? onSelected;
  const ViewSwitchOption(this.label, this.key, this.onSelected);
}

/// Keeps related views in one place without replacing their owning state.
class ViewSwitch extends StatelessWidget {
  final int selected;
  final List<ViewSwitchOption> options;
  const ViewSwitch({super.key, required this.selected, required this.options});

  @override
  Widget build(BuildContext context) => DecoratedBox(
    decoration: BoxDecoration(
      color: rail,
      borderRadius: BorderRadius.circular(12),
    ),
    child: Padding(
      padding: const EdgeInsets.all(4),
      child: IntrinsicHeight(
        child: Row(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            for (var i = 0; i < options.length; i++)
              Expanded(
                child: Semantics(
                  selected: selected == i,
                  inMutuallyExclusiveGroup: true,
                  child: AnimatedContainer(
                    duration: MediaQuery.disableAnimationsOf(context)
                        ? Duration.zero
                        : const Duration(milliseconds: 160),
                    decoration: BoxDecoration(
                      color: selected == i ? surface : Colors.transparent,
                      borderRadius: BorderRadius.circular(9),
                      boxShadow: selected == i
                          ? const [
                              BoxShadow(
                                color: Color(0x0e182134),
                                blurRadius: 4,
                                offset: Offset(0, 1),
                              ),
                            ]
                          : null,
                    ),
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
                          vertical: 10,
                        ),
                        foregroundColor: selected == i ? blue : muted,
                        textStyle: TextStyle(
                          fontSize: 13,
                          fontWeight: selected == i
                              ? FontWeight.w800
                              : FontWeight.w600,
                        ),
                        shape: RoundedRectangleBorder(
                          borderRadius: BorderRadius.circular(9),
                        ),
                      ),
                      child: Text(
                        options[i].label,
                        textAlign: TextAlign.center,
                      ),
                    ),
                  ),
                ),
              ),
          ],
        ),
      ),
    ),
  );
}
