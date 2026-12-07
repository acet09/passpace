import 'dart:math';

import 'package:flutter/material.dart';

import '../data/study_models.dart';
import 'design.dart';
import 'pace_colors.dart';

typedef StudySubjectColor = Color? Function(StudyTaskChoice task);

class SubjectColorDot extends StatelessWidget {
  final Color color;
  final Key? markerKey;
  final String? label;

  final double size;
  SubjectColorDot(
    this.color, {
    super.key,
    this.markerKey,
    this.label,
    this.size = 9,
  });

  @override
  Widget build(BuildContext context) {
    final colors = PaceColors.maybeOf(context);
    final outline = colors?.graphicOutline(color, colors.surface);
    return Semantics(
      label: label,
      child: SizedBox.square(
        dimension: size,
        child: DecoratedBox(
          key: markerKey,
          decoration: BoxDecoration(
            color: color,
            shape: BoxShape.circle,
            border: outline == null ? null : Border.all(color: outline),
          ),
        ),
      ),
    );
  }
}

enum SubjectColorChoice {
  standard(null, null),
  blue('파랑', Color(0xff3972dc)),
  teal('청록', Color(0xff17846f)),
  purple('보라', Color(0xff8868d5)),
  orange('주황', Color(0xffc66a2c)),
  rose('분홍', Color(0xffc2577e)),
  grey('회색', Color(0xff708299));

  final String? label;
  final Color? color;
  SubjectColorChoice(this.label, this.color);

  static SubjectColorChoice fromName(String? value) =>
      values.where((choice) => choice.name == value).firstOrNull ?? standard;

  String labelFor(Color automatic) {
    if (label case final name?) return name;
    for (final choice in values) {
      if (choice.color == automatic) return choice.label!;
    }
    final hsl = HSLColor.fromColor(automatic);
    if (hsl.saturation < .15) return '회색 계열';
    final hueName = switch (hsl.hue) {
      < 15 || >= 345 => '빨강',
      < 45 => '주황',
      < 70 => '노랑',
      < 155 => '초록',
      < 195 => '청록',
      < 250 => '파랑',
      < 300 => '보라',
      _ => '분홍',
    };
    return '${hsl.lightness >= .5 ? '연한' : '진한'} $hueName';
  }
}

// 어두운 화면에서는 카드 위에서도 보이도록 막대 바탕(rail)에 섞는다.
Color subjectColorTrack(Color color, {Palette? palette}) {
  final p = palette ?? pal;
  return p.dark
      ? Color.alphaBlend(color.withValues(alpha: .22), p.rail)
      : Color.alphaBlend(color.withValues(alpha: .12), p.paper);
}

Map<String, Color> automaticSubjectColors(
  Iterable<String> subjectKeys,
  String accountKey,
) {
  final subjects = subjectKeys.toSet().toList()..sort();
  // Use a stable seed so reordering dates or reopening the app keeps the
  // same colors. Allocate slots independently of manual overrides.
  final seed = accountKey.codeUnits.fold(0, (hash, code) {
    return (hash * 31 + code) & 0x7fffffff;
  });
  final random = Random(seed);
  final palette = [
    for (final choice in SubjectColorChoice.values) ?choice.color,
  ]..shuffle(random);
  final used = palette.map((color) => color.toARGB32()).toSet();

  while (palette.length < subjects.length) {
    final color = HSLColor.fromAHSL(
      1,
      random.nextDouble() * 360,
      .55 + random.nextDouble() * .25,
      .42 + random.nextDouble() * .18,
    ).toColor();
    final luminance = color.computeLuminance();
    // 색 배정은 테마와 무관하다. 표시할 때만 각 표면에 맞춰 대비를 보완한다.
    final trackLuminance = subjectColorTrack(
      color,
      palette: lightPalette,
    ).computeLuminance();
    if (luminance >= .17 &&
        (trackLuminance + .05) / (luminance + .05) >= 3 &&
        used.add(color.toARGB32())) {
      palette.add(color);
    }
  }
  return {
    for (var index = 0; index < subjects.length; index++)
      subjects[index]: palette[index],
  };
}

Future<SubjectColorChoice?> showSubjectColorPicker(
  BuildContext context, {
  required String subject,
  required SubjectColorChoice selected,
  required Color automatic,
}) {
  final currentColor = selected.color ?? automatic;
  final colors = PaceColors.of(context);
  final automaticIsNamed = SubjectColorChoice.values.any(
    (choice) => choice.color == automatic,
  );
  final choices = SubjectColorChoice.values.where(
    (choice) => choice.color != null || !automaticIsNamed,
  );
  return showModalBottomSheet<SubjectColorChoice>(
    context: context,
    backgroundColor: surface,
    isScrollControlled: true,
    showDragHandle: true,
    builder: (sheetContext) => SafeArea(
      child: SingleChildScrollView(
        padding: EdgeInsets.fromLTRB(20, 0, 20, 16),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            PageTitle('과목 색상'),
            const SizedBox(height: 4),
            HelpText(subject),
            const SizedBox(height: 12),
            Builder(
              builder: (context) {
                final colors = PaceColors.of(context);
                final tint = Color.alphaBlend(
                  currentColor.withValues(alpha: .16),
                  colors.surfaceSecondary,
                );
                return Pane(
                  padding: 12,
                  color: colors.surfaceSecondary,
                  child: Row(
                    children: [
                      SizedBox.square(
                        dimension: 32,
                        child: DecoratedBox(
                          decoration: BoxDecoration(
                            color: tint,
                            shape: BoxShape.circle,
                          ),
                          child: Icon(
                            Icons.auto_stories_outlined,
                            size: 16,
                            color:
                                colors.graphicOutline(currentColor, tint) ??
                                currentColor,
                          ),
                        ),
                      ),
                      const SizedBox(width: 10),
                      Expanded(
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.stretch,
                          children: [
                            HelpText('현재 적용 색상'),
                            const SizedBox(height: 6),
                            Container(
                              height: 5,
                              decoration: BoxDecoration(
                                color: currentColor,
                                borderRadius: BorderRadius.circular(3),
                              ),
                            ),
                          ],
                        ),
                      ),
                    ],
                  ),
                );
              },
            ),
            const SizedBox(height: 8),
            for (final choice in choices)
              ListTile(
                contentPadding: const EdgeInsets.symmetric(horizontal: 4),
                leading: SizedBox.square(
                  dimension: 36,
                  child: Center(
                    child: SubjectColorDot(choice.color ?? automatic, size: 17),
                  ),
                ),
                selectedColor: colors.actionText,
                textColor: colors.text,
                selectedTileColor: Color.alphaBlend(
                  colors.brand.withValues(alpha: .22),
                  colors.surface,
                ),
                shape: RoundedRectangleBorder(
                  borderRadius: BorderRadius.circular(10),
                ),
                title: Text(choice.labelFor(automatic)),
                selected: (choice.color ?? automatic) == currentColor,
                trailing: (choice.color ?? automatic) == currentColor
                    ? Icon(Icons.check_rounded, color: colors.actionText)
                    : null,
                onTap: () => Navigator.pop(
                  sheetContext,
                  choice.color == automatic
                      ? SubjectColorChoice.standard
                      : choice,
                ),
              ),
          ],
        ),
      ),
    ),
  );
}
