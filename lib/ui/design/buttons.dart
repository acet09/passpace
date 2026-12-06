// Design system: main action buttons - PrimaryAction and the bottom StickyActions bar.

import 'package:flutter/material.dart';

import 'colors.dart';
import 'labels.dart';
import 'layout.dart';

class PrimaryAction extends StatelessWidget {
  final String label;
  final VoidCallback? onTap;
  final bool busy;
  const PrimaryAction(this.label, this.onTap, {super.key, this.busy = false});
  @override
  Widget build(BuildContext context) => SizedBox(
    width: double.infinity,
    child: FilledButton(
      onPressed: busy ? null : onTap,
      child: busy
          ? SizedBox.square(
              dimension: 22,
              child: CircularProgressIndicator(
                strokeWidth: 2,
                semanticsLabel: '처리 중',
                color: blue,
              ),
            )
          : Text(label, textAlign: TextAlign.center),
    ),
  );
}

class StickyActions extends StatelessWidget {
  final String label;
  final VoidCallback? onTap, onBack;
  final bool busy;
  final String? error, summary;
  const StickyActions(
    this.label,
    this.onTap, {
    super.key,
    this.onBack,
    this.busy = false,
    this.error,
    this.summary,
  });
  @override
  Widget build(BuildContext context) {
    final media = MediaQuery.of(context);
    final available =
        (media.size.height -
                media.viewInsets.bottom -
                media.padding.vertical -
                kToolbarHeight)
            .clamp(160.0, double.infinity);
    Widget message(Widget child, double height) => ConstrainedBox(
      constraints: BoxConstraints(maxHeight: height),
      child: SingleChildScrollView(primary: false, child: child),
    );
    return DecoratedBox(
      decoration: BoxDecoration(
        color: surface,
        border: Border(top: BorderSide(color: line)),
      ),
      child: SafeArea(
        top: false,
        child: WidthLimit(
          child: Padding(
            padding: const EdgeInsets.fromLTRB(20, 12, 20, 12),
            child: Column(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                if (error != null)
                  message(
                    AlertText(error!),
                    (available * .22).clamp(48.0, 128.0),
                  ),
                if (summary != null)
                  Padding(
                    padding: const EdgeInsets.only(bottom: 10),
                    child: message(
                      HelpText(summary!),
                      (available * .15).clamp(28.0, 80.0),
                    ),
                  ),
                LayoutBuilder(
                  builder: (context, b) {
                    final back = onBack == null
                        ? null
                        : OutlinedButton(
                            onPressed: busy ? null : onBack,
                            child: const Text('이전'),
                          );
                    final primary = PrimaryAction(label, onTap, busy: busy);
                    if (back != null &&
                        (b.maxWidth < 260 || media.textScaler.scale(16) > 21)) {
                      return Column(
                        crossAxisAlignment: CrossAxisAlignment.stretch,
                        children: [back, const SizedBox(height: 8), primary],
                      );
                    }
                    return Row(
                      children: [
                        if (back != null) ...[back, const SizedBox(width: 10)],
                        Expanded(child: primary),
                      ],
                    );
                  },
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }
}
