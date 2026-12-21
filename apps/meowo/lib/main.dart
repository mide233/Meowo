import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:path_provider/path_provider.dart';

import 'app/meowo_app.dart';
import 'app/workspace_controller.dart';
import 'core/meowo_core.dart';
import 'data/repository.dart';
import 'startup_error_app.dart';

Future<void> main() async {
  WidgetsFlutterBinding.ensureInitialized();
  if (Platform.isAndroid) {
    await SystemChrome.setEnabledSystemUIMode(SystemUiMode.edgeToEdge);
  }
  try {
    final override = Platform.environment['MEOWO_LIBRARY'];
    final String libraryPath;
    if (override != null && override.trim().isNotEmpty) {
      libraryPath = override.trim();
    } else {
      final support = await getApplicationSupportDirectory();
      libraryPath = '${support.path}${Platform.pathSeparator}library';
    }
    final library = Directory(libraryPath);
    await library.create(recursive: true);
    final core = await MeowoCore.open(library.path);
    final repository = MeowoRepository(core: core, libraryRoot: library.path);
    final workspace = WorkspaceController(repository: repository);
    await workspace.initialize();
    runApp(MeowoApp(workspace: workspace));
  } catch (error, stack) {
    runApp(StartupErrorApp(error: error, stack: stack));
  }
}
