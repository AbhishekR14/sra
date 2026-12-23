import 'package:flutter/foundation.dart';
import 'package:material_ui/material_ui.dart';
import 'package:permission_handler/permission_handler.dart';
import 'package:provider/provider.dart';

import 'api.dart';
import 'l10n.dart';
import 'push.dart';
import 'store.dart';
import 'theme.dart';
import 'widgets.dart';

/// Turns notifications on, and says how it went. Call it directly from a tap.
Future<void> allowPush(BuildContext context) async {
  try {
    await Push.turnOn(context.read<Store>());
    if (context.mounted && Push.state.value == PushState.on) showMessage(context, tr('Notifications are on'));
  } on ApiError catch (e) {
    if (context.mounted) showMessage(context, e.message);
  }
}

/// Asks to allow notifications, right after registering.
Future<void> askForPush(BuildContext context) async {
  if (Push.state.value != PushState.off) return;
  await showDialog<void>(
    context: context,
    builder: (dialog) => AlertDialog(
      icon: Icon(Icons.notifications_active_outlined, size: 36, color: context.accent),
      title: Text(tr('Allow notifications')),
      content: Text(tr('Get updates about events and notices, even when the app is closed.'), textAlign: TextAlign.center),
      actions: [
        TextButton(onPressed: () => Navigator.pop(dialog), child: Text(tr('Not now'))),
        FilledButton(
          style: FilledButton.styleFrom(minimumSize: const Size(96, 44)),
          onPressed: () {
            Navigator.pop(dialog);
            // Without waiting for anything first: browsers ask only directly after a tap.
            allowPush(context);
          },
          child: Text(tr('Allow')),
        ),
      ],
    ),
  );
}

/// Stays above the events until notifications are allowed. Closing it hides it until the app is opened again.
class PushBanner extends StatelessWidget {
  const PushBanner({super.key});

  @override
  Widget build(BuildContext context) {
    final store = context.watch<Store>();
    if (store.pushBannerClosed) return const SizedBox();
    return ValueListenableBuilder(
      valueListenable: Push.state,
      builder: (context, state, _) {
        final (text, action, onAction) = switch (state) {
          PushState.off => (tr('Allow notifications to get updates about events and notices.'), tr('Allow'), () => allowPush(context)),
          PushState.needsInstall => (tr(iphoneHint), null, null),
          PushState.blocked when kIsWeb =>
            (tr(blockedHint), null, null),
          PushState.blocked => (tr('Notifications are blocked. Allow them in your phone settings.'), tr('Open settings'), openAppSettings),
          PushState.on || PushState.unavailable => (null, null, null),
        };
        if (text == null) return const SizedBox();
        return InfoBar(
          icon: Icons.notifications_active_outlined,
          text: text,
          action: action,
          onAction: onAction,
          onClose: () => store.closePushBanner(true),
        );
      },
    );
  }
}
