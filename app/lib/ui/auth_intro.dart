import 'package:flutter/material.dart';

class AuthIntro extends StatelessWidget {
  const AuthIntro({super.key, required this.color});

  final Color color;

  @override
  Widget build(BuildContext context) => Text(
    '나만의 속도로, 목표까지.',
    textAlign: TextAlign.center,
    style: TextStyle(color: color, fontSize: 14, height: 1.5),
  );
}
