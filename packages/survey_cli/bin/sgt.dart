import 'dart:io';

import 'package:survey_cli/src/cli.dart';

Future<void> main(List<String> args) async {
  exitCode = await runSurveyCli(args);
}
