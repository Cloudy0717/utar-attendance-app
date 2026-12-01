import 'package:flutter/material.dart';

import '../models/user_session.dart';
import '../services/attendance_service.dart';
import '../services/auth_service.dart';
import 'history_tab.dart';
import 'offline_queue_tab.dart';
import 'scanner_tab.dart';
import 'webplugin_screen.dart';

class HomeShell extends StatefulWidget {
  const HomeShell({
    super.key,
    required this.session,
    required this.onSessionUpdated,
    required this.onLoggedOut,
  });

  final UserSession session;
  final ValueChanged<UserSession> onSessionUpdated;
  final VoidCallback onLoggedOut;

  @override
  State<HomeShell> createState() => _HomeShellState();
}

class _HomeShellState extends State<HomeShell> {
  int _tabIndex = 0;
  bool _attendanceTabOpened = false;

  @override
  void initState() {
    super.initState();
    AttendanceService.instance.addListener(_onServiceChanged);
    AttendanceService.instance.syncOfflineQueue();
  }

  @override
  void dispose() {
    AttendanceService.instance.removeListener(_onServiceChanged);
    super.dispose();
  }

  void _onServiceChanged() {
    if (mounted) setState(() {});
  }

  Future<void> _openWebPluginPortal() async {
    await Navigator.of(context).push(
      MaterialPageRoute(
        builder: (_) => WebPlugInScreen(session: widget.session),
      ),
    );
  }

  Future<void> _showBindUtarEmailDialog() async {
    final emailCtrl = TextEditingController(text: widget.session.email);
    String? infoMsg;
    var loading = false;

    await showDialog<void>(
      context: context,
      builder: (ctx) => StatefulBuilder(
        builder: (ctx, setDialogState) => AlertDialog(
          title: const Text('Verify UTAR Community (ID 78)'),
          content: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text(
                'Current Community: ${widget.session.communityTitle} (ID ${widget.session.communityId}). '
                'If your account isn\'t bound to UTAR yet, send an onboarding verification to your @1utar.my email.',
                style: const TextStyle(fontSize: 13),
              ),
              const SizedBox(height: 12),
              TextField(
                controller: emailCtrl,
                keyboardType: TextInputType.emailAddress,
                decoration: const InputDecoration(
                  labelText: '@1utar.my Email',
                  border: OutlineInputBorder(),
                ),
              ),
              if (infoMsg != null) ...[
                const SizedBox(height: 10),
                Text(infoMsg!, style: const TextStyle(fontSize: 12.5)),
              ],
            ],
          ),
          actions: [
            TextButton(
              onPressed: loading ? null : () => Navigator.of(ctx).pop(),
              child: const Text('Close'),
            ),
            OutlinedButton(
              onPressed: loading
                  ? null
                  : () async {
                      setDialogState(() {
                        loading = true;
                        infoMsg = null;
                      });
                      try {
                        final msg = await AuthService.instance.onboardUtarEmail(
                          utarEmail: emailCtrl.text.trim(),
                          verify: false,
                        );
                        setDialogState(() => infoMsg = msg);
                      } catch (e) {
                        setDialogState(() => infoMsg = e.toString());
                      } finally {
                        setDialogState(() => loading = false);
                      }
                    },
              child: const Text('Send Code'),
            ),
            FilledButton(
              onPressed: loading
                  ? null
                  : () async {
                      setDialogState(() {
                        loading = true;
                        infoMsg = null;
                      });
                      try {
                        final msg = await AuthService.instance.onboardUtarEmail(
                          utarEmail: emailCtrl.text.trim(),
                          verify: true,
                        );
                        final refreshed = AuthService.instance.currentSession;
                        if (refreshed != null) {
                          widget.onSessionUpdated(refreshed);
                        }
                        setDialogState(() => infoMsg = msg);
                      } catch (e) {
                        setDialogState(() => infoMsg = e.toString());
                      } finally {
                        setDialogState(() => loading = false);
                      }
                    },
              child: const Text('Confirm Verify'),
            ),
          ],
        ),
      ),
    );
    emailCtrl.dispose();
  }

  Future<void> _confirmLogout() async {
    final yes = await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: const Text('Sign Out?'),
        content: Text(
          'Signed in as ${widget.session.email}.\nLocal attendance receipts stay on device unless cleared.',
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.of(ctx).pop(false),
            child: const Text('Cancel'),
          ),
          FilledButton(
            onPressed: () => Navigator.of(ctx).pop(true),
            child: const Text('Sign Out'),
          ),
        ],
      ),
    );
    if (yes == true) {
      await AuthService.instance.logout();
      widget.onLoggedOut();
    }
  }

  @override
  Widget build(BuildContext context) {
    final pendingCount = AttendanceService.instance.pendingCount;
    final modeLabel = widget.session.isScanHiveBeta ? 'ScanHive' : 'WebPlugIn';

    return Scaffold(
      appBar: AppBar(
        titleSpacing: 16,
        title: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            const Text(
              'UTAR Attendance',
              style: TextStyle(fontSize: 18, fontWeight: FontWeight.w700),
            ),
            Text(
              '${widget.session.displayName} · $modeLabel (ID ${widget.session.communityId})',
              style: TextStyle(
                fontSize: 11.5,
                color: Theme.of(context).colorScheme.onSurfaceVariant,
              ),
            ),
          ],
        ),
        actions: [
          IconButton(
            onPressed: _openWebPluginPortal,
            icon: const Icon(Icons.language_rounded),
            tooltip: 'WebPlugIn Attendance Portal',
          ),
          PopupMenuButton<String>(
            onSelected: (value) {
              if (value == 'bind_utar') {
                _showBindUtarEmailDialog();
              } else if (value == 'webplugin') {
                _openWebPluginPortal();
              } else if (value == 'logout') {
                _confirmLogout();
              }
            },
            itemBuilder: (_) => [
              const PopupMenuItem(
                value: 'webplugin',
                child: ListTile(
                  dense: true,
                  contentPadding: EdgeInsets.zero,
                  leading: Icon(Icons.language_rounded),
                  title: Text('Open WebPlugIn Portal'),
                ),
              ),
              const PopupMenuItem(
                value: 'bind_utar',
                child: ListTile(
                  dense: true,
                  contentPadding: EdgeInsets.zero,
                  leading: Icon(Icons.verified_user_outlined),
                  title: Text('Verify @1utar.my Binding'),
                ),
              ),
              const PopupMenuDivider(),
              const PopupMenuItem(
                value: 'logout',
                child: ListTile(
                  dense: true,
                  contentPadding: EdgeInsets.zero,
                  leading: Icon(Icons.logout_rounded),
                  title: Text('Sign Out'),
                ),
              ),
            ],
          ),
        ],
      ),
      body: IndexedStack(
        index: _tabIndex,
        children: [
          const ScannerTab(),
          const OfflineQueueTab(),
          const HistoryTab(),
          if (_attendanceTabOpened)
            WebPlugInPortalView(
              session: widget.session,
              autoOpenQrRecord: true,
            )
          else
            const SizedBox.shrink(),
        ],
      ),
      bottomNavigationBar: NavigationBar(
        selectedIndex: _tabIndex,
        onDestinationSelected: (i) => setState(() {
          _tabIndex = i;
          if (i == 3) _attendanceTabOpened = true;
        }),
        destinations: [
          const NavigationDestination(
            icon: Icon(Icons.qr_code_scanner_outlined),
            selectedIcon: Icon(Icons.qr_code_scanner_rounded),
            label: 'Scan',
          ),
          NavigationDestination(
            icon: Badge.count(
              count: pendingCount,
              isLabelVisible: pendingCount > 0,
              child: const Icon(Icons.cloud_upload_outlined),
            ),
            selectedIcon: Badge.count(
              count: pendingCount,
              isLabelVisible: pendingCount > 0,
              child: const Icon(Icons.cloud_upload_rounded),
            ),
            label: 'Offline',
          ),
          const NavigationDestination(
            icon: Icon(Icons.history_outlined),
            selectedIcon: Icon(Icons.history_rounded),
            label: 'History',
          ),
          const NavigationDestination(
            icon: Icon(Icons.fact_check_outlined),
            selectedIcon: Icon(Icons.fact_check_rounded),
            label: 'Attendance',
          ),
        ],
      ),
    );
  }
}
