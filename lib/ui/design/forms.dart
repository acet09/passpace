// Design system: form helpers - field spacing, date picker dialog and DateField.

import 'package:flutter/material.dart';

import '../../data/models.dart';
import 'colors.dart';

class FieldGap extends SizedBox {
  FieldGap({super.key}) : super(height: 12);
}

Future<DateTime?> selectDate(
  BuildContext context, {
  required DateTime first,
  required DateTime last,
  DateTime? current,
}) {
  final d = current ?? first;
  return showDatePicker(
    context: context,
    firstDate: first,
    lastDate: last,
    initialDate: d.isBefore(first)
        ? first
        : d.isAfter(last)
        ? last
        : d,
    helpText: '목표에 맞는 날짜를 선택하세요',
  );
}

class DateField extends StatelessWidget {
  final String label;
  final DateTime? value;
  final VoidCallback onTap;
  const DateField(this.label, this.value, this.onTap, {super.key});
  @override
  Widget build(BuildContext context) => OutlinedButton(
    onPressed: onTap,
    child: Padding(
      padding: const EdgeInsets.symmetric(vertical: 3),
      child: Row(
        children: [
          Icon(Icons.calendar_today_outlined, size: 18, color: blue),
          const SizedBox(width: 10),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(label, style: TextStyle(color: muted, fontSize: 12)),
                const SizedBox(height: 3),
                Text(
                  value == null ? '날짜 선택' : isoDay(value!),
                  style: const TextStyle(
                    fontSize: 15,
                    fontWeight: FontWeight.w600,
                  ),
                ),
              ],
            ),
          ),
          Icon(Icons.keyboard_arrow_down_rounded, color: muted),
        ],
      ),
    ),
  );
}
