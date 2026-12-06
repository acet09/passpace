// Design system: light/dark color palettes, the dark-mode switch and color shortcuts.

import 'package:flutter/material.dart';

/// [12-02] 화면 색. 밝은 화면과 어두운 화면의 색을 따로 정해 두고, 설정에 따라 골라 쓴다.
/// (예전에는 색이 상수 하나씩이라 다크 모드를 만들 수 없었다.)
class Palette {
  final bool dark;

  /// 글자, 흐린 글자, 포인트(버튼·링크), 포인트의 옅은 배경
  final Color ink, muted, blue, pale;

  /// 화면 바탕, 카드 바탕, 구분선, 입력칸·버튼 테두리
  final Color paper, surface, line, outline;

  /// 강조 배경, 긍정, 주의
  final Color acid, green, amber;

  /// 주의 상자 바탕, 포인트 버튼 위의 글자
  final Color warm, onBlue;

  /// [12-03] 진행 막대·선택 바의 바탕, 과목 진행 색, 카드 테두리, 카드 그림자
  final Color rail, purple, cardBorder, shadow;
  Palette({
    required this.dark,
    required this.ink,
    required this.muted,
    required this.blue,
    required this.pale,
    required this.paper,
    required this.surface,
    required this.line,
    required this.outline,
    required this.acid,
    required this.green,
    required this.amber,
    required this.warm,
    required this.onBlue,
    required this.rail,
    required this.purple,
    required this.cardBorder,
    required this.shadow,
  });
}

// [12-03] 디자인 시안(PASS_PACE_전체_앱.html)의 색을 그대로 옮겼다.
final lightPalette = Palette(
  dark: false,
  ink: Color(0xff182134),
  muted: Color(0xff69768a),
  blue: Color(0xff5145ee),
  pale: Color(0xffefedff),
  paper: Color(0xfff3f5f9),
  surface: Color(0xffffffff),
  line: Color(0xffe7eaf1),
  outline: Color(0xffcfd5e2),
  acid: Color(0xffc7d2fe),
  green: Color(0xff258d78),
  amber: Color(0xffb45309),
  warm: Color(0xfffff4e5),
  onBlue: Color(0xffffffff),
  rail: Color(0xffececf4),
  purple: Color(0xff8965d6),
  cardBorder: Color(0x70dbe1eb),
  shadow: Color(0x0c22304e),
);

final darkPalette = Palette(
  dark: true,
  ink: Color(0xfff2f3fa),
  muted: Color(0xffa6afc2),
  blue: Color(0xffa295ff),
  pale: Color(0xff393353),
  paper: Color(0xff151923),
  surface: Color(0xff202632),
  line: Color(0xff343b4b),
  outline: Color(0xff4a5266),
  acid: Color(0xff3730a3),
  green: Color(0xff69cbb1),
  amber: Color(0xfffbbf24),
  warm: Color(0xff2a2114),
  onBlue: Color(0xff171328),
  rail: Color(0xff363d4d),
  purple: Color(0xffb69aee),
  cardBorder: Color(0xff343b4b),
  shadow: Color(0x22000000),
);

/// 다크 모드 설정 (기기에 저장한다 → main.dart 의 setDarkMode).
final darkMode = ValueNotifier<bool>(false);

Palette get pal => darkMode.value ? darkPalette : lightPalette;
Color get ink => pal.ink;
Color get muted => pal.muted;
Color get blue => pal.blue;
Color get pale => pal.pale;
Color get paper => pal.paper;
Color get surface => pal.surface;
Color get line => pal.line;
Color get acid => pal.acid;
Color get green => pal.green;
Color get amber => pal.amber;
Color get rail => pal.rail;
Color get purple => pal.purple;
