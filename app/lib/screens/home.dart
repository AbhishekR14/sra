import 'dart:async';

import 'package:flutter/foundation.dart';
import 'package:material_ui/material_ui.dart';
import 'package:package_info_plus/package_info_plus.dart';
import 'package:provider/provider.dart';
import 'package:url_launcher/url_launcher.dart';

import '../models.dart';
import '../store.dart';
import '../theme.dart';
import '../widgets.dart';
import 'events.dart';
import 'members.dart';
import 'notices.dart';
import 'profile.dart';
import 'reports.dart';

class HomeScreen extends StatefulWidget {
  const HomeScreen({super.key});

  @override
  State<HomeScreen> createState() => _HomeScreenState();
}

class _HomeScreenState extends State<HomeScreen> {
  int _index = 0;
  String? _version;

  @override
  void initState() {
    super.initState();
    if (!kIsWeb) {
      unawaited(PackageInfo.fromPlatform().then((p) {
        if (mounted) setState(() => _version = p.version);
      }));
    }
  }

  @override
  Widget build(BuildContext context) {
    final store = context.watch<Store>();
    final me = store.me;
    if (me == null) return const SizedBox();
    final toApprove = store.registrations.length + store.members.where((m) => m.requestedTag != null).length;
    final tabs = [
      (label: 'Events', icon: Icons.event_outlined, badge: 0, screen: const EventsTab()),
      if (me.isAdmin) (label: 'Members', icon: Icons.groups_outlined, badge: toApprove, screen: const MembersTab()),
      (label: 'Notices', icon: Icons.notifications_outlined, badge: store.unreadNotices, screen: const NoticesTab()),
      if (me.isAdmin) (label: 'Reports', icon: Icons.bar_chart, badge: 0, screen: const ReportsTab()),
      (label: 'Profile', icon: Icons.person_outline, badge: 0, screen: const ProfileTab()),
    ];
    final index = _index.clamp(0, tabs.length - 1);
    Widget icon(int i) =>
        Badge(isLabelVisible: tabs[i].badge > 0, label: Text('${tabs[i].badge}'), child: Icon(tabs[i].icon));
    void select(int i) => setState(() => _index = i);

    final content = Column(children: [
      if (store.offline)
        InfoBar(
          icon: Icons.cloud_off,
          color: const Color(0xFF9A5B00),
          text: store.waitingToSend > 0
              ? 'No internet. ${store.waitingToSend} attendance marks are saved and will be sent later.'
              : 'No internet. Showing the last saved information.',
          action: 'Retry',
          onAction: store.refresh,
        ),
      if (me.pending)
        InfoBar(
          icon: Icons.hourglass_top,
          text: 'Waiting for an admin to approve you. Until then you can look around and complete your profile.',
          action: 'Check',
          onAction: () async {
            await store.refresh();
            if (context.mounted && (store.me?.pending ?? false)) showMessage(context, 'Not approved yet. Please try again later.');
          },
        ),
      if (_version != null && isNewer(store.latestVersion, _version!))
        InfoBar(
          icon: Icons.system_update,
          text: 'A new version (${store.latestVersion}) of the app is ready.',
          action: 'Update',
          onAction: () => launchUrl(Uri.parse(store.apkUrl!), mode: LaunchMode.externalApplication),
        ),
      if (store.warning != null)
        InfoBar(icon: Icons.warning_amber, color: signalRed, text: store.warning!, action: 'OK', onAction: store.clearWarning),
      Expanded(child: tabs[index].screen),
    ]);

    if (MediaQuery.sizeOf(context).width >= 900) {
      return Scaffold(
        appBar: const HomeBar(),
        body: Row(children: [
          NavigationRail(
            backgroundColor: Colors.white,
            labelType: NavigationRailLabelType.all,
            minWidth: 96,
            selectedIndex: index,
            onDestinationSelected: select,
            destinations: [
              for (var i = 0; i < tabs.length; i++)
                NavigationRailDestination(icon: icon(i), label: Text(tabs[i].label), padding: const EdgeInsets.symmetric(vertical: 6)),
            ],
          ),
          Expanded(child: content),
        ]),
      );
    }
    return Scaffold(
      appBar: const HomeBar(),
      body: content,
      bottomNavigationBar: NavigationBar(
        backgroundColor: Colors.white,
        selectedIndex: index,
        onDestinationSelected: select,
        destinations: [
          for (var i = 0; i < tabs.length; i++) NavigationDestination(icon: icon(i), label: tabs[i].label),
        ],
      ),
    );
  }
}

class HomeBar extends StatelessWidget implements PreferredSizeWidget {
  const HomeBar({super.key});

  @override
  Size get preferredSize => const Size.fromHeight(64);

  @override
  Widget build(BuildContext context) => AppBar(
        toolbarHeight: 64,
        titleSpacing: 12,
        title: Row(children: [
          const CircleAvatar(radius: 24, backgroundColor: Colors.white, backgroundImage: AssetImage('assets/logo.png')),
          const SizedBox(width: 12),
          const Expanded(
            child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
              Text('Singapura Layout', style: TextStyle(fontSize: 18, fontWeight: FontWeight.w700)),
              Text('Residents Welfare Association', style: TextStyle(fontSize: 13, fontWeight: FontWeight.w400)),
            ]),
          ),
        ]),
        actions: [
          IconButton(tooltip: 'Refresh', onPressed: context.read<Store>().refresh, icon: const Icon(Icons.refresh)),
        ],
      );
}
