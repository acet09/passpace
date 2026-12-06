// Design system: empty/loading/error states (EmptyPanel, LoadingPanel, LoadBox) and toast messages.

import 'package:flutter/material.dart';

import '../../data/api.dart';
import 'buttons.dart';
import 'colors.dart';
import 'layout.dart';

class EmptyPanel extends StatelessWidget {
  final IconData icon;
  final String title, body;
  final String? action;
  final VoidCallback? onTap;
  const EmptyPanel(
    this.icon,
    this.title,
    this.body, {
    super.key,
    this.action,
    this.onTap,
  });
  @override
  Widget build(BuildContext context) => Pane(
    padding: 24,
    child: Column(
      children: [
        Container(
          width: 52,
          height: 52,
          decoration: BoxDecoration(
            color: pale,
            borderRadius: BorderRadius.circular(17),
          ),
          child: Icon(icon, color: blue, size: 25),
        ),
        const SizedBox(height: 16),
        Text(
          title,
          textAlign: TextAlign.center,
          style: const TextStyle(fontSize: 17, fontWeight: FontWeight.w700),
        ),
        const SizedBox(height: 7),
        Text(
          body,
          textAlign: TextAlign.center,
          style: TextStyle(color: muted, fontSize: 13, height: 1.6),
        ),
        if (action != null) ...[
          const SizedBox(height: 18),
          PrimaryAction(action!, onTap),
        ],
      ],
    ),
  );
}

class LoadingPanel extends StatelessWidget {
  const LoadingPanel({super.key});
  @override
  Widget build(BuildContext context) => ScrollBody(
    children: [
      const SizedBox(height: 8),
      const LinearProgressIndicator(
        minHeight: 2,
        semanticsLabel: '학습 정보를 불러오는 중',
      ),
      const SizedBox(height: 20),
      for (final h in [130.0, 84.0, 84.0])
        Padding(
          padding: const EdgeInsets.only(bottom: 12),
          child: Container(
            height: h,
            decoration: BoxDecoration(
              color: line.withValues(alpha: .6),
              borderRadius: BorderRadius.circular(18),
            ),
          ),
        ),
    ],
  );
}

class LoadBox<T> extends StatefulWidget {
  final Future<T> Function() load;
  final Widget Function(T) content;
  const LoadBox({super.key, required this.load, required this.content});
  @override
  State<LoadBox<T>> createState() => _LoadBoxState<T>();
}

class _LoadBoxState<T> extends State<LoadBox<T>> {
  late Future<T> value = widget.load();
  @override
  Widget build(BuildContext context) => FutureBuilder<T>(
    future: value,
    builder: (context, snap) {
      if (snap.connectionState != ConnectionState.done) {
        return const LoadingPanel();
      }
      if (snap.hasError) {
        return ScrollBody(
          children: [
            EmptyPanel(
              Icons.cloud_off_outlined,
              '불러오지 못했어요',
              friendly(snap.error!),
              action: '다시 시도',
              onTap: () {
                final next = widget.load();
                setState(() {
                  value = next;
                });
              },
            ),
          ],
        );
      }
      return widget.content(snap.data as T);
    },
  );
}

void toast(BuildContext context, String text) => ScaffoldMessenger.of(context)
  ..hideCurrentSnackBar()
  ..showSnackBar(SnackBar(content: Text(text)));
