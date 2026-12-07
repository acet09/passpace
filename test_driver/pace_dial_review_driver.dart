import 'dart:convert';
import 'dart:io';

import 'package:integration_test/integration_test_driver_extended.dart';

Future<void> main() async {
  final output = Directory(
    Platform.environment['PASS_PACE_TIMER_REVIEW_OUTPUT'] ??
        '../../output/passpace-pace-dial-20261205',
  );
  final screenshots = await Directory('${output.path}/screenshots')
      .create(recursive: true);
  await integrationDriver(
    onScreenshot: (name, bytes, [args]) async {
      if (!RegExp(r'^pace-[a-z0-9-]+$').hasMatch(name)) return false;
      await File('${screenshots.path}/$name.png').writeAsBytes(bytes);
      return true;
    },
    responseDataCallback: (data) async {
      final summary = Map<String, dynamic>.of(data ?? {})
        ..remove('screenshots');
      await File('${output.path}/runtime/android-review.json')
          .writeAsString(const JsonEncoder.withIndent('  ').convert(summary));
    },
  );
}
