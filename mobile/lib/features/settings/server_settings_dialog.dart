// =============================================================================
// SHE V3 — Server endpoints dialog (shared)
// =============================================================================
// Used from BOTH Settings and the Login screen.
//
// Why the login screen needs it: the router redirects unauthenticated users to
// /login, so a wrong server URL means you cannot sign in — and therefore cannot
// reach Settings to correct it. That is precisely the situation where you need
// this dialog, so it must be reachable without a session.
// =============================================================================

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../core/constants/api_constants.dart';
import '../../core/network/base_url_provider.dart';
import '../../core/network/ws_client.dart';
import '../../core/storage/settings_store.dart';
import '../../l10n/app_localizations.dart';

/// Show the API / WebSocket endpoint editor.
Future<void> showServerSettingsDialog(BuildContext context, WidgetRef ref) {
  final apiController =
      TextEditingController(text: ref.read(apiBaseUrlProvider));
  final wsController =
      TextEditingController(text: ref.read(wsBaseUrlProvider));
  // Local-control PoP (V3-FIRMWARE §7) — enables offline control over Wi-Fi.
  final popController = TextEditingController(text: SettingsStore.localPop);
  // Optional board address, for when mDNS discovery is unavailable.
  final hostController = TextEditingController(text: SettingsStore.localHost);

  return showDialog<void>(
    context: context,
    builder: (dialogContext) {
      String? errorText;

      return StatefulBuilder(
        builder: (context, setState) {
          return AlertDialog(
            title: Text(AppLocalizations.of(context)?.serverEndpoints ?? 'Server endpoints'),
            content: SingleChildScrollView(
              child: Column(
                mainAxisSize: MainAxisSize.min,
                children: [
                  Align(
                    alignment: Alignment.centerLeft,
                    child: Text(
                      AppLocalizations.of(context)?.serverEndpointsHint ??
                          'Change these when the backend moves to a new address, '
                          'instead of rebuilding the app.',
                      style: const TextStyle(fontSize: 12, color: Colors.grey),
                    ),
                  ),
                  const SizedBox(height: 12),
                  TextField(
                    controller: apiController,
                    decoration: InputDecoration(
                      labelText: AppLocalizations.of(context)?.apiBaseUrl ?? 'API base URL',
                      hintText: AppLocalizations.of(context)?.apiBaseUrlHint ??
                          'http://<server-ip>:8080',
                      border: const OutlineInputBorder(),
                    ),
                    keyboardType: TextInputType.url,
                    autocorrect: false,
                  ),
                  const SizedBox(height: 12),
                  TextField(
                    controller: wsController,
                    decoration: InputDecoration(
                      labelText: AppLocalizations.of(context)?.wsBaseUrl ?? 'WebSocket base URL',
                      hintText: AppLocalizations.of(context)?.wsBaseUrlHint ??
                          'ws://<server-ip>:8080',
                      border: const OutlineInputBorder(),
                    ),
                    keyboardType: TextInputType.url,
                    autocorrect: false,
                  ),
                  const SizedBox(height: 12),
                  TextField(
                    controller: popController,
                    decoration: InputDecoration(
                      labelText: AppLocalizations.of(context)?.localPopLabel ??
                          'Local control PoP (9-digit)',
                      hintText: AppLocalizations.of(context)?.popHint ?? '123456789',
                      helperText: AppLocalizations.of(context)?.popHelper ??
                          'On the device label. Lets the app control '
                          'devices over Wi-Fi when the internet is down.',
                      border: const OutlineInputBorder(),
                    ),
                    keyboardType: TextInputType.number,
                    autocorrect: false,
                  ),
                  const SizedBox(height: 12),
                  TextField(
                    controller: hostController,
                    decoration: InputDecoration(
                      labelText: AppLocalizations.of(context)?.boardIpOptional ??
                          'Board IP (optional)',
                      hintText: AppLocalizations.of(context)?.boardIpHint ?? '192.168.1.50',
                      helperText: AppLocalizations.of(context)?.boardIpHelper ??
                          'Only needed if the board is not '
                          'auto-discovered (mDNS). Usually leave blank.',
                      border: const OutlineInputBorder(),
                    ),
                    keyboardType: TextInputType.url,
                    autocorrect: false,
                  ),
                  if (errorText != null) ...[
                    const SizedBox(height: 12),
                    Text(
                      errorText!,
                      style: const TextStyle(color: Colors.red, fontSize: 12),
                    ),
                  ],
                ],
              ),
            ),
            actions: [
              TextButton(
                onPressed: () async {
                  await SettingsStore.resetToDefaults();
                  await SettingsStore.setLocalPop('');
                  await SettingsStore.setLocalHost('');
                  ref.read(apiBaseUrlProvider.notifier).state =
                      SettingsStore.apiBaseUrl;
                  ref.read(wsBaseUrlProvider.notifier).state =
                      SettingsStore.wsBaseUrl;
                  await reconnectWs(ref);
                  if (dialogContext.mounted) Navigator.pop(dialogContext);
                  if (context.mounted) {
                    ScaffoldMessenger.of(context).showSnackBar(
                      SnackBar(
                          content: Text(AppLocalizations.of(context)?.resetToDefaultsMsg ??
                              'Reset to build defaults')),
                    );
                  }
                },
                child: Text(AppLocalizations.of(context)?.reset ?? 'Reset'),
              ),
              FilledButton(
                onPressed: () async {
                  final api = apiController.text.trim();
                  final ws = wsController.text.trim();

                  final apiOk = Uri.tryParse(api)?.hasScheme == true;
                  final wsOk = Uri.tryParse(ws)?.hasScheme == true;
                  if (!apiOk || !wsOk) {
                    setState(() => errorText = AppLocalizations.of(context)?.urlsNeedScheme ??
                        'Both URLs must include a scheme (http:// or ws://)');
                    return;
                  }
                  // MOB-08: a staging/prod build never accepts a cleartext
                  // server override — only dev builds may point at http://.
                  if (!ApiConstants.isDevBuild) {
                    final apiSecure = api.startsWith('https://');
                    final wsSecure = ws.startsWith('wss://');
                    if (!apiSecure || !wsSecure) {
                      setState(() => errorText = AppLocalizations.of(context)?.httpsOnly ??
                          'This build only accepts https:// and wss:// URLs');
                      return;
                    }
                  }

                  await SettingsStore.setApiBaseUrl(api);
                  await SettingsStore.setWsBaseUrl(ws);
                  await SettingsStore.setLocalPop(popController.text.trim());
                  await SettingsStore.setLocalHost(hostController.text.trim());
                  ref.read(apiBaseUrlProvider.notifier).state = api;
                  ref.read(wsBaseUrlProvider.notifier).state = ws;
                  await reconnectWs(ref);

                  if (dialogContext.mounted) Navigator.pop(dialogContext);
                  if (context.mounted) {
                    ScaffoldMessenger.of(context).showSnackBar(
                      SnackBar(content: Text(AppLocalizations.of(context)?.serverUpdated ?? 'Server updated')),
                    );
                  }
                },
                child: Text(
                    AppLocalizations.of(context)?.save ?? 'Save'),
              ),
            ],
          );
        },
      );
    },
  );
}

/// Drop the existing socket so the next connect uses the new WS URL.
///
/// Invalidating disposes the old client (closing its sink — see WsClient.dispose),
/// then we reconnect. Without this the app would keep talking to the old host
/// until restart. Safe to call when not logged in: connect() returns early if
/// there is no access token.
Future<void> reconnectWs(WidgetRef ref) async {
  ref.invalidate(wsClientProvider);
  await ref.read(wsClientProvider).connect();
}
