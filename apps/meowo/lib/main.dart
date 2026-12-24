import 'dart:async';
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
    unawaited(SystemChrome.setEnabledSystemUIMode(SystemUiMode.edgeToEdge));
  }
  await _launchMeowo();
}

Future<void> _launchMeowo() async {
  String? libraryPath;
  MeowoCore? openedCore;
  WorkspaceController? createdWorkspace;
  try {
    final override = Platform.environment['MEOWO_LIBRARY'];
    if (override != null && override.trim().isNotEmpty) {
      libraryPath = override.trim();
    } else {
      final support = await getApplicationSupportDirectory();
      libraryPath = '${support.path}${Platform.pathSeparator}library';
    }
    final library = Directory(libraryPath);
    await library.create(recursive: true);
    final core = await MeowoCore.open(library.path);
    openedCore = core;
    final repository = MeowoRepository(core: core, libraryRoot: library.path);
    final workspace = WorkspaceController(repository: repository);
    createdWorkspace = workspace;
    // Load lightweight workspace info & theme/locale synchronously, then paint
    // Frame 1 immediately while catalog/folders/settings hydrate in a single
    // batched background worker call (zero multi-isolate pre-frame waterfall).
    workspace.prepareSync();
    runApp(MeowoApp(workspace: workspace));
    unawaited(workspace.bootstrapAsync());
  } catch (error, stack) {
    try {
      createdWorkspace?.dispose();
    } catch (_) {}
    try {
      openedCore?.close();
    } catch (_) {}
    runApp(
      StartupErrorApp(
        error: error,
        stack: stack,
        libraryPath: libraryPath,
        onRetryStartup: _launchMeowo,
      ),
    );
  }
}
