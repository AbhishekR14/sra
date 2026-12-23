import 'dart:async';

import 'package:flutter/foundation.dart';
import 'package:material_ui/material_ui.dart';
import 'package:package_info_plus/package_info_plus.dart';
import 'package:provider/provider.dart';
import 'package:url_launcher/url_launcher.dart';

import '../api.dart';
import '../l10n.dart';
import '../models.dart';
import '../push.dart';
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
    final toApprove = store.registrations.length +
        store.members.where((m) => m.requestedTag != null).length +
        (me.isMainAdmin ? store.members.where((m) => m.proposedBy != null && m.proposedBy != me.id).length : 0);
    final tabs = [
      (label: tr('Events'), icon: Icons.event_outlined, badge: 0, screen: const EventsTab()),
      if (me.isAdmin) (label: tr('Members'), icon: Icons.groups_outlined, badge: toApprove, screen: const MembersTab()),
      (label: tr('Notices'), icon: Icons.notifications_outlined, badge: store.unreadNotices, screen: const NoticesTab()),
      if (me.isAdmin) (label: tr('Reports'), icon: Icons.bar_chart, badge: 0, screen: const ReportsTab()),
      (label: tr('Profile'), icon: Icons.person_outline, badge: 0, screen: const ProfileTab()),
    ];
    final index = _index.clamp(0, tabs.length - 1);
    Widget icon(int i) =>
        Badge(isLabelVisible: tabs[i].badge > 0, label: Text('${tabs[i].badge}'), child: Icon(tabs[i].icon));
    void select(int i) => setState(() => _index = i);

    final content = Column(children: [
      if (store.offline)
        InfoBar(
          icon: Icons.cloud_off,
          color: context.caution,
          text: store.waitingToSend > 0
              ? tr('No internet. {0} attendance marks are saved and will be sent later.', [store.waitingToSend])
              : tr('No internet. Showing the last saved information.'),
          action: tr('Retry'),
          onAction: store.refresh,
        ),
      if (me.pending)
        InfoBar(
          icon: Icons.hourglass_top,
          text: tr('Waiting for an admin to approve you. Until then you can look around and complete your profile.'),
          action: tr('Check'),
          onAction: () async {
            await store.refresh();
            if (context.mounted && (store.me?.pending ?? false)) showMessage(context, tr('Not approved yet. Please try again later.'));
          },
        ),
      if (_version != null && isNewer(store.latestVersion, _version!))
        InfoBar(
          icon: Icons.system_update,
          text: tr('A new version ({0}) of the app is ready.', [store.latestVersion!]),
          action: tr('Update'),
          onAction: () => launchUrl(Uri.parse(store.apkUrl!), mode: LaunchMode.externalApplication),
        ),
      if (kIsWeb && !me.pending && store.suggestPush)
        ValueListenableBuilder(
          valueListenable: Push.browser,
          builder: (context, state, _) => switch (state) {
            BrowserPush.off => InfoBar(
                icon: Icons.notifications_active_outlined,
                text: tr('Get a notification for events and notices, even when this website is closed.'),
                action: tr('Turn on'),
                onAction: () async {
                  try {
                    await Push.turnOnBrowser(store);
                    if (context.mounted && Push.browser.value == BrowserPush.on) showMessage(context, tr('Notifications are on'));
                  } on ApiError catch (e) {
                    if (context.mounted) showMessage(context, e.message);
                  }
                },
                onClose: store.pushSuggested,
              ),
            BrowserPush.needsInstall =>
              InfoBar(icon: Icons.notifications_active_outlined, text: tr(iphoneHint), onClose: store.pushSuggested),
            _ => const SizedBox(),
          },
        ),
      if (store.warning != null)
        InfoBar(icon: Icons.warning_amber, color: context.danger, text: store.warning!, action: tr('OK'), onAction: store.clearWarning),
      Expanded(child: tabs[index].screen),
    ]);

    if (MediaQuery.sizeOf(context).width >= 900) {
      return Scaffold(
        appBar: const HomeBar(),
        body: Row(children: [
          NavigationRail(
            backgroundColor: context.surface,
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
        backgroundColor: context.surface,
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
          IconButton(tooltip: tr('Refresh'), onPressed: context.read<Store>().refresh, icon: const Icon(Icons.refresh)),
        ],
      );
}
