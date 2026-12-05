import 'package:flutter/material.dart';

import 'models/user_session.dart';
import 'screens/home_shell.dart';
import 'screens/login_screen.dart';
import 'services/api_client.dart';
import 'services/auth_service.dart';
import 'services/location_service.dart';

void main() {
  WidgetsFlutterBinding.ensureInitialized();
  runApp(const UtarAttendanceApp());
}

class UtarAttendanceApp extends StatefulWidget {
  const UtarAttendanceApp({super.key});

  @override
  State<UtarAttendanceApp> createState() => _UtarAttendanceAppState();
}

class _UtarAttendanceAppState extends State<UtarAttendanceApp> {
  UserSession? _session;
  bool _initializing = true;

  @override
  void initState() {
    super.initState();
    _bootstrap();
  }

  Future<void> _bootstrap() async {
    await ApiClient.instance.init();
    await LocationService.instance.ensureLoaded();
    final saved = await AuthService.instance.restoreSession();
    if (!mounted) return;
    setState(() {
      _session = saved;
      _initializing = false;
    });
  }

  @override
  Widget build(BuildContext context) {
    return MaterialApp(
      title: 'UTAR Attendance',
      debugShowCheckedModeBanner: false,
      theme: ThemeData(
        useMaterial3: true,
        colorScheme: ColorScheme.fromSeed(
          seedColor: const Color(0xFF1E3A5F),
          secondary: const Color(0xFFD99B00),
        ),
      ),
      home: _initializing
          ? const Scaffold(
              body: Center(child: CircularProgressIndicator()),
            )
          : _session == null
              ? LoginScreen(
                  onLoggedIn: (session) {
                    setState(() => _session = session);
                  },
                )
              : HomeShell(
                  session: _session!,
                  onSessionUpdated: (updated) {
                    setState(() => _session = updated);
                  },
                  onLoggedOut: () {
                    setState(() => _session = null);
                  },
                ),
    );
  }
}
