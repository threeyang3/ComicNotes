import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:integration_test/integration_test.dart';

void stabilizeWindowsPlatformSemantics(
  IntegrationTestWidgetsFlutterBinding binding,
) {
  if (!Platform.isWindows) return;
  setUpAll(() {
    // Windows accessibility queries can enable platform semantics at any time.
    // Count its handle before Flutter records the test's leak baseline.
    binding.platformDispatcher.semanticsEnabledTestValue = true;
  });
  tearDownAll(binding.platformDispatcher.clearSemanticsEnabledTestValue);
}
