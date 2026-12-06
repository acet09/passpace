// Design system: text pieces - headings, page titles, help/alert text, status tags, exam icon, step header.

import 'package:flutter/material.dart';

import 'colors.dart';

class Heading extends StatelessWidget {
  final String text;
  Heading(this.text, {super.key});
  @override
  Widget build(BuildContext context) => Padding(
    padding: EdgeInsets.only(top: 20, bottom: 10),
    child: Semantics(
      header: true,
      child: Text(
        text,
        style: TextStyle(
          fontSize: 17,
          fontWeight: FontWeight.w800,
          letterSpacing: -.7,
        ),
      ),
    ),
  );
}

class PageTitle extends StatelessWidget {
  final String title;
  final String? eyebrow, description;

  /// [12-02] 머리말 앞에 붙는 작은 아이콘 (AI 가 짠 계획 표시 등).
  final IconData? eyebrowIcon;

  PageTitle(
    this.title, {
    super.key,
    this.eyebrow,
    this.description,
    this.eyebrowIcon,
  });

  @override
  Widget build(BuildContext context) => Column(
    crossAxisAlignment: CrossAxisAlignment.start,
    children: [
      if (eyebrow != null) ...[
        Row(
          mainAxisSize: MainAxisSize.min,
          children: [
            if (eyebrowIcon != null) ...[
              Icon(eyebrowIcon, size: 15, color: blue),
              SizedBox(width: 5),
            ],
            Flexible(
              child: Text(
                eyebrow!,
                style: TextStyle(
                  color: blue,
                  fontSize: 13,
                  fontWeight: FontWeight.w700,
                ),
              ),
            ),
          ],
        ),
        SizedBox(height: 6),
      ],
      Semantics(
        header: true,
        child: Text(
          title,
          style: TextStyle(
            fontSize: 25,
            fontWeight: FontWeight.w800,
            height: 1.3,
            letterSpacing: -1.3,
          ),
        ),
      ),
      if (description != null) ...[SizedBox(height: 8), HelpText(description!)],
    ],
  );
}

class SectionRow extends StatelessWidget {
  final String title;
  final String? action;
  final VoidCallback? onTap;
  SectionRow(this.title, {super.key, this.action, this.onTap});
  @override
  Widget build(BuildContext context) => Padding(
    padding: EdgeInsets.only(top: 16, bottom: 8),
    child: Row(
      children: [
        Expanded(
          child: Text(
            title,
            style: TextStyle(
              fontSize: 17,
              fontWeight: FontWeight.w800,
              letterSpacing: -.7,
            ),
          ),
        ),
        if (action != null && onTap == null)
          Text(action!, style: TextStyle(fontSize: 12, color: muted)),
        if (action != null && onTap != null)
          TextButton(
            onPressed: onTap,
            child: Text(action!, style: TextStyle(fontSize: 13)),
          ),
      ],
    ),
  );
}

class HelpText extends StatelessWidget {
  final String text;
  HelpText(this.text, {super.key});
  @override
  Widget build(BuildContext context) =>
      Text(text, style: TextStyle(color: muted, fontSize: 13, height: 1.5));
}

class StatusTag extends StatelessWidget {
  final String label;
  final Color? color, background;
  StatusTag(this.label, {super.key, this.color, this.background});
  @override
  Widget build(BuildContext context) => Container(
    padding: const EdgeInsets.symmetric(horizontal: 9, vertical: 5),
    decoration: BoxDecoration(
      color: background ?? pale,
      borderRadius: BorderRadius.circular(99),
    ),
    child: Text(
      label,
      style: TextStyle(
        color: color ?? blue,
        fontWeight: FontWeight.w700,
        fontSize: 12,
      ),
    ),
  );
}

class ExamIcon extends StatelessWidget {
  final String name;
  final double size;
  const ExamIcon(this.name, {super.key, this.size = 42});
  @override
  Widget build(BuildContext context) {
    final sql = name.toUpperCase().contains('SQL');
    final color = sql ? blue : const Color(0xff526780);
    return Container(
      width: size,
      height: size,
      decoration: BoxDecoration(
        color: color.withValues(alpha: .09),
        borderRadius: BorderRadius.circular(size * .29),
      ),
      child: Icon(
        sql ? Icons.storage_rounded : Icons.menu_book_rounded,
        color: color,
        size: size * .47,
      ),
    );
  }
}

class AlertText extends StatelessWidget {
  final String text;
  const AlertText(this.text, {super.key});
  @override
  Widget build(BuildContext context) => Semantics(
    liveRegion: true,
    child: Container(
      width: double.infinity,
      padding: const EdgeInsets.all(14),
      margin: const EdgeInsets.symmetric(vertical: 8),
      decoration: BoxDecoration(
        color: pal.warm,
        borderRadius: BorderRadius.circular(14),
      ),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Icon(Icons.info_outline_rounded, color: amber, size: 18),
          const SizedBox(width: 9),
          Expanded(
            child: Text(
              text,
              style: TextStyle(color: amber, fontSize: 13, height: 1.5),
            ),
          ),
        ],
      ),
    ),
  );
}

class StepHeader extends StatelessWidget {
  final int current;
  final List<String> labels;
  const StepHeader({super.key, required this.current, required this.labels});
  @override
  Widget build(BuildContext context) => Column(
    crossAxisAlignment: CrossAxisAlignment.stretch,
    children: [
      Row(
        children: List.generate(
          labels.length,
          (i) => Expanded(
            child: Padding(
              padding: EdgeInsets.only(right: i == labels.length - 1 ? 0 : 6),
              child: Container(
                height: 4,
                decoration: BoxDecoration(
                  color: i <= current ? blue : line,
                  borderRadius: BorderRadius.circular(4),
                ),
              ),
            ),
          ),
        ),
      ),
      const SizedBox(height: 12),
      Text(
        '${current + 1} / ${labels.length}  ·  ${labels[current]}',
        style: TextStyle(
          color: blue,
          fontWeight: FontWeight.w700,
          fontSize: 13,
        ),
      ),
    ],
  );
}
