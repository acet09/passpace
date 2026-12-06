// Design system: layout containers - card Pane, width limit, scroll body, horizontal choices, entrance animation.

import 'dart:math' as math;

import 'package:flutter/material.dart';

import 'colors.dart';

class Pane extends StatelessWidget {
  final Widget child;
  final double padding;

  /// 지정하지 않으면 카드 바탕색. 바탕색 카드는 밝은 화면에서 옅은 그림자, 어두운 화면에서 테두리로 구분한다.
  final Color? color;
  Pane({super.key, required this.child, this.padding = 16, this.color});
  @override
  Widget build(BuildContext context) {
    final p = pal;
    final plain = color == null;
    final radius = BorderRadius.circular(18);
    return SizedBox(
      width: double.infinity,
      child: DecoratedBox(
        decoration: BoxDecoration(
          borderRadius: radius,
          boxShadow: plain
              ? [
                  BoxShadow(
                    color: p.shadow,
                    blurRadius: 16,
                    offset: Offset(0, 5),
                  ),
                ]
              : null,
        ),
        child: Material(
          color: color ?? p.surface,
          shape: RoundedRectangleBorder(
            borderRadius: radius,
            side: BorderSide(color: plain ? p.cardBorder : Colors.transparent),
          ),
          clipBehavior: Clip.antiAlias,
          child: Padding(padding: EdgeInsets.all(padding), child: child),
        ),
      ),
    );
  }
}

class WidthLimit extends StatelessWidget {
  final Widget child;
  WidthLimit({super.key, required this.child});
  @override
  Widget build(BuildContext context) => Align(
    alignment: Alignment.topCenter,
    child: ConstrainedBox(
      constraints: BoxConstraints(maxWidth: 640),
      child: child,
    ),
  );
}

class ScrollBody extends StatelessWidget {
  final List<Widget> children;
  final Future<void> Function()? refresh;
  final ScrollController? controller;
  ScrollBody({
    super.key,
    required this.children,
    this.refresh,
    this.controller,
  });
  @override
  Widget build(BuildContext context) {
    final body = SingleChildScrollView(
      controller: controller,
      keyboardDismissBehavior: ScrollViewKeyboardDismissBehavior.onDrag,
      padding: EdgeInsets.fromLTRB(20, 12, 20, 28),
      physics: AlwaysScrollableScrollPhysics(),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: children,
      ),
    );
    return WidthLimit(
      child: refresh == null
          ? body
          : RefreshIndicator(onRefresh: refresh!, child: body),
    );
  }
}

class HorizontalChoices extends StatefulWidget {
  final int selectedIndex;
  final List<Widget> children;
  HorizontalChoices({
    super.key,
    required this.selectedIndex,
    required this.children,
  });
  @override
  State<HorizontalChoices> createState() => _HorizontalChoicesState();
}

class _HorizontalChoicesState extends State<HorizontalChoices> {
  final controller = ScrollController();
  double previousWidth = -1;
  bool reveal = true;
  @override
  void didUpdateWidget(HorizontalChoices old) {
    super.didUpdateWidget(old);
    if (old.selectedIndex != widget.selectedIndex) reveal = true;
  }

  @override
  void dispose() {
    controller.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => LayoutBuilder(
    builder: (context, box) {
      final width = math.max(52.0, box.maxWidth / widget.children.length);
      if (previousWidth != box.maxWidth) {
        previousWidth = box.maxWidth;
        reveal = true;
      }
      if (reveal) {
        reveal = false;
        WidgetsBinding.instance.addPostFrameCallback((_) {
          if (!mounted || !controller.hasClients) return;
          final left = width * widget.selectedIndex;
          final right = left + width;
          final position = controller.position;
          final offset = left < position.pixels
              ? left
              : right > position.pixels + box.maxWidth
              ? right - box.maxWidth
              : position.pixels;
          controller.jumpTo(offset.clamp(0.0, position.maxScrollExtent));
        });
      }
      return SingleChildScrollView(
        controller: controller,
        scrollDirection: Axis.horizontal,
        child: Row(
          children: [
            for (final child in widget.children)
              SizedBox(width: width, child: child),
          ],
        ),
      );
    },
  );
}

class Entrance extends StatelessWidget {
  final Widget child;
  const Entrance({super.key, required this.child});
  @override
  Widget build(BuildContext context) => TweenAnimationBuilder<double>(
    tween: Tween(begin: 0, end: 1),
    duration: MediaQuery.disableAnimationsOf(context)
        ? Duration.zero
        : const Duration(milliseconds: 180),
    curve: Curves.easeOutCubic,
    builder: (_, v, child) => Opacity(
      opacity: v,
      child: Transform.translate(offset: Offset(0, 10 * (1 - v)), child: child),
    ),
    child: child,
  );
}
