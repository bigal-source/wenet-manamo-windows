import 'package:dio/dio.dart';
import 'package:flutter/material.dart';
import 'package:manamo/app/utils/server.dart';
import 'package:webview_windows/webview_windows.dart';

/// WB8-782 While this app is in maintenance, show the server's maintenance page
/// (/maintenance?p=windows, set at /config/maintenance) over the login screen.
class MaintenanceGate extends StatefulWidget {
  const MaintenanceGate({Key? key, required this.child}) : super(key: key);

  final Widget child;

  @override
  State<MaintenanceGate> createState() => _MaintenanceGateState();
}

class _MaintenanceGateState extends State<MaintenanceGate> with WidgetsBindingObserver {
  static const _platform = 'windows';

  final _web = WebviewController();
  bool _on = false;

  String get _url => '${host}maintenance?p=$_platform';

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
    _check();
  }

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    _web.dispose();
    super.dispose();
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    if (state == AppLifecycleState.resumed) _check();
  }

  // 503 = maintenance, anything else = show the login screen
  Future<void> _check() async {
    try {
      final res = await Dio(BaseOptions(
        connectTimeout: const Duration(seconds: 10),
        receiveTimeout: const Duration(seconds: 10),
        validateStatus: (_) => true,
      )).get(_url);
      final on = res.statusCode == 503;
      if (on) {
        if (!_web.value.isInitialized) await _web.initialize();
        await _web.loadUrl(_url);
      }
      if (mounted) setState(() => _on = on);
    } catch (_) {
      // network error: keep the login screen, the login itself reports the connection error
    }
  }

  @override
  Widget build(BuildContext context) {
    if (!_on) return widget.child;
    return Material(
      child: Stack(children: [
        Positioned.fill(child: Webview(_web)),
        Positioned(
          right: 24,
          bottom: 24,
          child: ElevatedButton(onPressed: _check, child: const Text('再確認')),
        ),
      ]),
    );
  }
}
