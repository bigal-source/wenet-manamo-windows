import 'dart:async';
import 'dart:io';
import 'dart:ui' show PlatformDispatcher;
import 'package:archive/archive.dart';
import 'package:fluent_ui/fluent_ui.dart' hide Page;
import 'package:flutter/foundation.dart';
import 'package:flutter/gestures.dart';
import 'package:flutter/services.dart';
import 'package:flutter_acrylic/flutter_acrylic.dart' as flutter_acrylic;
import 'package:get_storage/get_storage.dart';
import 'package:provider/provider.dart';
import 'package:shelf_static/shelf_static.dart';
import 'package:system_theme/system_theme.dart';
import 'package:window_manager/window_manager.dart';
import 'package:get/get.dart';
import 'app/config/theme.dart';
import 'app/router/router.dart';
import 'app/services/authen_service.dart';
import 'app/utils/constants/strings.dart';
import 'app/utils/dependency.dart';
import 'app/utils/setting.dart';
import 'package:shelf/shelf_io.dart' as io;
import 'data/datasources/local/db_help.dart';
import 'package:sqflite_common_ffi/sqflite_ffi.dart';
import 'package:path_provider_windows/path_provider_windows.dart';
import 'package:win32_registry/win32_registry.dart';
import 'package:flutter/material.dart' as material;
import 'package:windows_ime_manager/windows_ime_manager.dart';
import 'package:device_info_plus/device_info_plus.dart';

/// Checks if the current environment is a desktop environment.
bool get isDesktop {
  if (kIsWeb) return false;
  return [
    TargetPlatform.windows,
    TargetPlatform.linux,
    TargetPlatform.macOS,
  ].contains(defaultTargetPlatform);
}

class MyHttpOverrides extends HttpOverrides {
  @override
  HttpClient createHttpClient(SecurityContext? context) {
    return super.createHttpClient(context)
      ..badCertificateCallback =
          (X509Certificate cert, String host, int port) => true;
  }
}

void main() {
  runZonedGuarded(() async {
    WidgetsFlutterBinding.ensureInitialized();

    FlutterError.onError = (details) {
      FlutterError.presentError(details);
      _writeStartupLog(
        'Flutter framework error: ${details.exception}',
        details.stack,
      );
    };
    PlatformDispatcher.instance.onError = (error, stack) {
      _writeStartupLog('Platform error: $error', stack);
      return false;
    };

    _writeStartupLog('Startup started');
    await windowManager.ensureInitialized();
    _writeStartupLog('Window manager initialized');

    HttpOverrides.global = MyHttpOverrides();
    dir = (await PathProviderWindows().getApplicationSupportPath())!;
    _writeStartupLog('Application support path: $dir');
    GetStorage('info', dir);
    await GetStorage.init('info');
    _writeStartupLog('GetStorage initialized');

    if (!kIsWeb &&
        [
          TargetPlatform.windows,
          TargetPlatform.android,
        ].contains(defaultTargetPlatform)) {
      SystemTheme.accentColor.load();
    }
    if (isDesktop) {
      await flutter_acrylic.Window.initialize();
      await flutter_acrylic.Window.hideWindowControls();
      const windowOptions = WindowOptions(
        center: true,
        skipTaskbar: false,
        minimumSize: Size(900, 700),
        windowButtonVisibility: false,
        titleBarStyle: TitleBarStyle.hidden,
      );
      await windowManager.waitUntilReadyToShow(windowOptions, () async {
        await windowManager.show();
        await windowManager.setPreventClose(true);
      });
    }
    _writeStartupLog('Window configuration complete');

    if (Platform.isWindows) {
      await register('manamoapp');
      sqfliteFfiInit();
      _writeStartupLog('sqflite FFI initialized');
      SQLHelper();
      _writeStartupLog('SQL helper initialized');
    }
    await setLanguageIme(LanguageIme.japaneseHiraganaIme);
    _writeStartupLog('Windows setup complete');

    try {
      udid = await getUUID();
      _writeStartupLog('Machine UUID acquired');
    } catch (error, stack) {
      // UUID is sent to the service but must not prevent the app and local
      // viewer server from starting if PowerShell is unavailable in MSIX.
      udid = '';
      _writeStartupLog('Could not acquire machine UUID; continuing without it: $error', stack);
    }

    final deviceInfo = await DeviceInfoPlugin().windowsInfo;
    deviceName = 'Windows ${deviceInfo.computerName}';
    _writeStartupLog('Device info loaded: $deviceName');

    await Future.delayed(const Duration(milliseconds: 100));
    await DependencyCreator.init();
    _writeStartupLog('Dependencies initialized');
    await initServices();
    _writeStartupLog('Services initialized; starting Flutter UI');
    runApp(const MyApp());
  }, (error, stack) {
    _writeStartupLog('Uncaught startup error: $error', stack);
  });
}

void _writeStartupLog(String message, [StackTrace? stack]) {
  try {
    final logFile = File(
      '${Directory.systemTemp.path}${Platform.pathSeparator}manamo_startup.log',
    );
    logFile.writeAsStringSync(
      '${DateTime.now().toIso8601String()} $message'
      '${stack == null ? '' : '\n$stack'}\n',
      mode: FileMode.append,
      flush: true,
    );
  } catch (_) {
    // Logging must not interrupt app startup.
  }
}

Future<String> getUUID() async {
  final result = await Process.run(
    'powershell.exe',
    [
      '-Command',
      'Get-CimInstance Win32_ComputerSystemProduct | Select -ExpandProperty UUID'
    ],
  );
  if (result.exitCode != 0) {
    throw ProcessException(
      'powershell.exe',
      const ['-Command', 'Get-CimInstance Win32_ComputerSystemProduct'],
      result.stderr.toString(),
      result.exitCode,
    );
  }
  return result.stdout.toString().replaceAll('UUID = ', '').trim();
}

  Future<void> setLanguageIme(LanguageIme languageIme) async {
  final windowsImeManagerPlugin = WindowsImeManager();
  try {
    await windowsImeManagerPlugin.setLanguageIme(languageIme);
    debugPrint('SET IME.');
  } on PlatformException {
    debugPrint('Failed to set language IME.');
  }
}

initServices() async {
  if (kDebugMode) {
    print('starting services ...');
  }
  await Get.putAsync(() => AuthenService().init());
  _writeStartupLog('Authentication service initialized');
  await initServer();
  if (kDebugMode) {
    print('All services started...');
  }
}

Future<void> register(String scheme) async {
  String appPath = Platform.resolvedExecutable;

  String protocolRegKey = 'Software\\Classes\\$scheme';
  RegistryValue protocolRegValue = const RegistryValue(
    'URL Protocol',
    RegistryValueType.string,
    '',
  );
  String protocolCmdRegKey = 'shell\\open\\command';
  RegistryValue protocolCmdRegValue = RegistryValue(
    '',
    RegistryValueType.string,
    '"$appPath" "%1"',
  );

  final regKey = Registry.currentUser.createKey(protocolRegKey);
  regKey.createValue(protocolRegValue);
  regKey.createKey(protocolCmdRegKey).createValue(protocolCmdRegValue);
}

Future<void> initServer() async {
  String path = "$dir/web";
  _writeStartupLog('Preparing local viewer server at $path');
  //todo: file folder
  var zipPath = "$dir/viewer.zip";
  bool directoryExists = await Directory(path).exists();
  var box = GetStorage('info', dir);

  if (!directoryExists) {
    //todo: check override web folder
    var resp = await exactFile(path, zipPath);
    box.write('updateViewerFolder', updateViewerFolder);
    if (resp) {
      if (kDebugMode) {
        print("exact Resp $resp");
      }
    }
  } else {
    List<String> listFolderName = ["v2_lib.zip", "v2_viewhtml.zip", "v2_images.zip", "v2_css.zip"];
    if (!box.hasData('updateViewerFolder')) {
      box.write('updateViewerFolder', updateViewerFolder);
      await updateFolderForViewer(box, path, listFolderName);
      await moveFileFromAssetsToApp('index.html', 'update_files/', '');
    } else {
      if (box.read('updateViewerFolder') < updateViewerFolder) {
        await updateFolderForViewer(box, path, listFolderName);
        await moveFileFromAssetsToApp('index.html', 'update_files/', '');
        box.write('updateViewerFolder', updateViewerFolder);
      }
    }
  }

  //todo: start server
  var handler = createStaticHandler(path, defaultDocument: 'index.html');
  final server = await io.serve(handler, InternetAddress.loopbackIPv4, 8088);
  final serverUrl = 'http://${server.address.host}:${server.port}';
  _writeStartupLog('Local viewer server listening at $serverUrl');
  if (kDebugMode) {
    print("Server Start");
    print("${InternetAddress.loopbackIPv4}");
    print('Serving at $serverUrl');
  }
}

Future<void> updateFolderForViewer(GetStorage box, String path, List<String> listFolderName) async {
  for (String file in listFolderName) {
    Directory folder = Directory('$path/${file.replaceAll('.zip', '')}');
    if (folder.existsSync()) {
      print("DELETE FOLDER: $folder");
      await folder.delete(recursive: true);
    }
    // Always extract: PCs newly installed with 1.1.3.0 have no v2_* folders at all.
    await moveFolderFromAssetsToAppDirectory(path, file);
  }
}
Future<void> moveFolderFromAssetsToAppDirectory(String appPath, String folderName) async {
  ByteData assetsFolder = await rootBundle.load("assets/$folderName");
  await writeToFile(assetsFolder, "$appPath/$folderName").then((value) {
    if (value.existsSync()) {
      var newFolder = value.readAsBytesSync();
      var archive = ZipDecoder().decodeBytes(newFolder);
      for (final file in archive) {
        final filename = file.name;
        if (file.isFile) {
          final data = file.content as List<int>;
          File('$appPath/${folderName.replaceAll('.zip', '')}/$filename')..createSync(recursive: true)..writeAsBytesSync(data);
        } else {
          Directory('$appPath/${folderName.replaceAll('.zip', '')}/$filename').create(recursive: true);
        }
      }
      value.delete();
    }
  });
}

Future<bool> moveFileFromAssetsToApp(String fileName, String fromPath, String toPath) async {
  String appDocumentPath = dir;
  bool isDone = false;
  ByteData data = await rootBundle.load("assets/$fromPath$fileName");
  if (await checkExistFile("$appDocumentPath/web/$toPath$fileName")) {
    print('old file exist ($fileName) -> delete file');
    await deleteFile("$appDocumentPath/web/$toPath$fileName");
    print('delete ($fileName) done -> move new file');
  }
  await writeToFile(data, "$appDocumentPath/web/$toPath$fileName").then((value) async {
    isDone = await checkExistFile(value.path);
    print('move ($fileName) done');
  });
  return isDone;
}
Future<bool> checkExistFile(String path) async {
  return File(path).exists();
}
Future<void> deleteFile(String path) async {
  try {
    await File(path).delete();
  } catch (e) {
    rethrow;
  }
}

Future<bool> exactFile(String webPath, String zipPath) async {
  bool result = true;
  if (FileSystemEntity.typeSync(webPath) == FileSystemEntityType.notFound) {
    ByteData data = await rootBundle.load("assets/viewer.zip");
    final File zip = await writeToFile(data, zipPath);
    try {
      final bytes = zip.readAsBytesSync();
      final archive = ZipDecoder().decodeBytes(bytes);
      //exact
      for (final file in archive) {
        final filename = file.name;
        if (file.isFile) {
          final data = file.content as List<int>;
          File('$webPath/$filename')
            ..createSync(recursive: true)
            ..writeAsBytesSync(data);
        } else {
          Directory('$webPath/$filename').create(recursive: true);
        }
      }
      if (zip.existsSync()) {
        zip.delete();
      }
    } catch (e) {
      _writeStartupLog('Viewer archive extraction failed: $e', StackTrace.current);
      if (kDebugMode) {
        print("exact error");
      }
      return false;
    }
  }
  return result;
}

Future<File> writeToFile(ByteData data, String path) {
  final buffer = data.buffer;
  return File(path)
      .writeAsBytes(buffer.asUint8List(data.offsetInBytes, data.lengthInBytes));
}

Future<bool> moveFile() async {
  //todo: check db
  var bookAppIds = await SQLHelper.getAllBookAppId();
  if (kDebugMode) {}
  for (int i = 0; i < bookAppIds.length; i++) {
    String dirPath = "$dir/${bookAppIds[i]}";
    bool directoryExists = await Directory(dirPath).exists();
    if (directoryExists) {
      // has directory
      String newDesBookPath = "$dir/web/${bookAppIds[i]}";
      String zipFilePath = "$dir/${bookAppIds[i]}";
      final sourceDir = Directory(zipFilePath);
      if (kDebugMode) {}
      sourceDir.renameSync(newDesBookPath);
    } else {
      if (kDebugMode) {}
    }
  }
  if (kDebugMode) {}
  return true;
}

Future<bool> moveFileOut() async {
  //todo: check db
  var bookAppIds = await SQLHelper.getAllBookAppId();
  if (kDebugMode) {}
  for (int i = 0; i < bookAppIds.length; i++) {
    // zip
    String dirPath = "$dir/web/${bookAppIds[i]}";
    bool directoryExists = await Directory(dirPath).exists();
    if (directoryExists) {
      // has directory
      String newDesBookPath = "$dir/${bookAppIds[i]}";
      String zipFilePath = "$dir/web/${bookAppIds[i]}";
      final sourceDir = Directory(zipFilePath);
      sourceDir.renameSync(newDesBookPath);
    } else {
      if (kDebugMode) {}
    }
  }
  return true;
}

class MyApp extends StatelessWidget {
  const MyApp({super.key});

  @override
  Widget build(BuildContext context) {
    SystemNavigator.pop();
    return ChangeNotifierProvider(
      create: (_) => AppTheme(),
      builder: (context, _) {
        final appTheme = context.watch<AppTheme>();
        return FluentApp.router(
          scrollBehavior: MyCustomScrollBehavior(),
          title: appTitle,
          themeMode: ThemeMode.light,
          debugShowCheckedModeBanner: false,
          color: appTheme.color,
          // darkTheme: FluentThemeData(
          //   brightness: Brightness.dark,
          //   accentColor: appTheme.color,
          //   visualDensity: VisualDensity.standard,
          //   focusTheme: FocusThemeData(
          //     glowFactor: is10footScreen(context) ? 2.0 : 0.0,
          //   ),
          // ),
          theme: FluentThemeData(
            accentColor: appTheme.color,
            visualDensity: VisualDensity.standard,
            focusTheme: FocusThemeData(
              glowFactor: is10footScreen(context) ? 2.0 : 0.0,
            ),
          ),
          locale: appTheme.locale,
          builder: (context, child) {
            return Directionality(
              textDirection: appTheme.textDirection,
              child: NavigationPaneTheme(
                data: NavigationPaneThemeData(
                  backgroundColor: appTheme.windowEffect !=
                      flutter_acrylic.WindowEffect.disabled
                      ? Colors.transparent
                      : null,
                ),
                child: child!,
              ),
            );
          },
          routeInformationParser: router.routeInformationParser,
          routerDelegate: router.routerDelegate,
          routeInformationProvider: router.routeInformationProvider,
        );
      },
    );
  }
}

class WindowButtons extends StatelessWidget {
  const WindowButtons({super.key});

  @override
  Widget build(BuildContext context) {
    final FluentThemeData theme = FluentTheme.of(context);

    return SizedBox(
      width: 138,
      height: 50,
      child: WindowCaption(
        brightness: theme.brightness,
        backgroundColor: Colors.transparent,
      ),
    );
  }
}

class MyCustomScrollBehavior extends material.MaterialScrollBehavior {
  @override
  Set<PointerDeviceKind> get dragDevices => {
    PointerDeviceKind.touch,
    PointerDeviceKind.mouse,
  };
}
