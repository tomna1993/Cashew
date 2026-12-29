import 'package:budget/functions.dart';
import 'package:budget/struct/remoteSyncClient.dart';
import 'package:budget/struct/settings.dart';
import 'package:budget/struct/syncClient.dart';
import 'package:budget/widgets/accountAndBackup.dart';
import 'package:budget/widgets/globalSnackbar.dart';
import 'package:budget/widgets/navigationFramework.dart';
import 'package:budget/widgets/openSnackbar.dart';
import 'package:flutter/material.dart';
import 'package:qr_flutter/qr_flutter.dart';

bool _isPairingDialogOpen = false;
bool _isFirstRunSetupOpen = false;
bool _firstRunSetupDismissedThisSession = false;

class _PairingQrBox extends StatelessWidget {
  final String qrData;
  final String serverUrl;

  const _PairingQrBox({
    required this.qrData,
    required this.serverUrl,
  });

  @override
  Widget build(BuildContext context) {
    return Column(
      mainAxisSize: MainAxisSize.min,
      children: [
        Container(
          padding: const EdgeInsets.all(14),
          decoration: BoxDecoration(
            color: Colors.white,
            borderRadius: BorderRadius.circular(16),
          ),
          child: SizedBox(
            width: 232,
            height: 232,
            child: QrImageView(
              data: qrData,
              version: QrVersions.auto,
              size: 232,
              backgroundColor: Colors.white,
              errorCorrectionLevel: QrErrorCorrectLevel.M,
              gapless: true,
              eyeStyle: const QrEyeStyle(
                eyeShape: QrEyeShape.square,
                color: Colors.black,
              ),
              dataModuleStyle: const QrDataModuleStyle(
                dataModuleShape: QrDataModuleShape.square,
                color: Colors.black,
              ),
            ),
          ),
        ),
        const SizedBox(height: 12),
        SelectableText(
          serverUrl,
          style: const TextStyle(fontSize: 11),
          textAlign: TextAlign.center,
        ),
        const SizedBox(height: 8),
        const Text(
          'Anyone with this QR code or link can access your sync server. Keep it private.',
          style: TextStyle(fontSize: 12),
          textAlign: TextAlign.center,
        ),
      ],
    );
  }
}

Future<void> showRemoteSyncPairingQrDialog(BuildContext context) async {
  final String? pairingUrl = buildRemoteSyncPairingUrl();
  final String? pairingCode = encodeRemoteSyncPairing(
    getRemoteSyncUrl(),
    getRemoteSyncToken(),
  );
  if (pairingUrl == null && pairingCode == null) return;

  final String qrData = pairingUrl ?? '#sync=$pairingCode';
  final String serverUrl = getRemoteSyncUrl();

  await showDialog(
    context: context,
    builder: (dialogCtx) {
      return AlertDialog(
        title: const Text('Pair Another Device'),
        content: SingleChildScrollView(
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              const Text(
                'Scan this QR code with your phone camera to connect automatically — no typing required.',
                style: TextStyle(fontSize: 13),
                textAlign: TextAlign.center,
              ),
              const SizedBox(height: 16),
              _PairingQrBox(qrData: qrData, serverUrl: serverUrl),
            ],
          ),
        ),
        actions: [
          TextButton.icon(
            onPressed: () {
              copyToClipboard(
                qrData,
                customSnackbarDescription: 'Keep this pairing link private!',
              );
            },
            icon: const Icon(Icons.copy_rounded, size: 18),
            label: const Text('Copy Link'),
          ),
          ElevatedButton(
            onPressed: () => Navigator.of(dialogCtx).pop(),
            child: const Text('Done'),
          ),
        ],
      );
    },
  );
}

Future<void> maybePromptFirstRunSyncSetup(
  BuildContext context, {
  bool completeOnboarding = false,
}) async {
  if (_isFirstRunSetupOpen ||
      _isPairingDialogOpen ||
      _firstRunSetupDismissedThisSession ||
      isCustomSyncConfigured() ||
      pendingRemoteSyncPairing != null ||
      !context.mounted) {
    return;
  }

  final bool available = await checkSameOriginSetupAvailable();
  if (!available ||
      !context.mounted ||
      _isFirstRunSetupOpen ||
      _isPairingDialogOpen ||
      isCustomSyncConfigured() ||
      pendingRemoteSyncPairing != null) {
    return;
  }

  final String? serverUrl = getSameOriginSyncUrl();
  if (serverUrl == null || serverUrl.isEmpty) return;

  _isFirstRunSetupOpen = true;
  String generatedToken = generateSecureSyncToken();
  bool savedConfirmed = false;
  bool activating = false;
  bool activated = false;
  String? errorMsg;

  try {
    await showDialog(
      context: context,
      barrierDismissible: false,
      builder: (dialogCtx) => StatefulBuilder(
        builder: (dialogCtx, setDialogState) {
          final String pairingUrl = buildRemoteSyncPairingUrl(
                baseUrl: serverUrl,
                token: generatedToken,
              ) ??
              '#sync=${encodeRemoteSyncPairing(serverUrl, generatedToken) ?? ''}';

          if (activated) {
            return AlertDialog(
              title: const Text('Sync Activated!'),
              content: SingleChildScrollView(
                child: Column(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    const Text(
                      'Scan this QR code with your phone camera (or copy the link) to connect another device immediately.',
                      style: TextStyle(fontSize: 13),
                      textAlign: TextAlign.center,
                    ),
                    const SizedBox(height: 16),
                    _PairingQrBox(qrData: pairingUrl, serverUrl: serverUrl),
                  ],
                ),
              ),
              actions: [
                TextButton.icon(
                  onPressed: () {
                    copyToClipboard(
                      pairingUrl,
                      customSnackbarDescription:
                          'Keep this pairing link private!',
                    );
                  },
                  icon: const Icon(Icons.copy_rounded, size: 18),
                  label: const Text('Copy Link'),
                ),
                ElevatedButton(
                  onPressed: () => Navigator.of(dialogCtx).pop(),
                  child: const Text('Done'),
                ),
              ],
            );
          }

          return AlertDialog(
            title: const Text('Set Up Cloud Sync'),
            content: SizedBox(
              width: 360,
              child: SingleChildScrollView(
                child: Column(
                  mainAxisSize: MainAxisSize.min,
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                  const Text(
                    'A fresh sync database is ready. Save these credentials in your password manager before activating — this setup screen is only shown once.',
                    style: TextStyle(fontSize: 13),
                  ),
                  const SizedBox(height: 14),
                  const Text(
                    'Server URL',
                    style: TextStyle(fontSize: 11, fontWeight: FontWeight.bold),
                  ),
                  const SizedBox(height: 4),
                  Container(
                    padding: const EdgeInsets.symmetric(
                      horizontal: 10,
                      vertical: 6,
                    ),
                    decoration: BoxDecoration(
                      border: Border.all(
                        color: Theme.of(dialogCtx).dividerColor,
                      ),
                      borderRadius: BorderRadius.circular(8),
                    ),
                    child: Row(
                      children: [
                        Expanded(
                          child: SelectableText(
                            serverUrl,
                            style: const TextStyle(fontSize: 12),
                          ),
                        ),
                        IconButton(
                          tooltip: 'Copy Server URL',
                          icon: const Icon(Icons.copy_rounded, size: 18),
                          onPressed: () => copyToClipboard(serverUrl),
                        ),
                      ],
                    ),
                  ),
                  const SizedBox(height: 10),
                  const Text(
                    'Sync Token',
                    style: TextStyle(fontSize: 11, fontWeight: FontWeight.bold),
                  ),
                  const SizedBox(height: 4),
                  Container(
                    padding: const EdgeInsets.symmetric(
                      horizontal: 10,
                      vertical: 6,
                    ),
                    decoration: BoxDecoration(
                      border: Border.all(
                        color: Theme.of(dialogCtx).dividerColor,
                      ),
                      borderRadius: BorderRadius.circular(8),
                    ),
                    child: Row(
                      children: [
                        Expanded(
                          child: SelectableText(
                            generatedToken,
                            style: const TextStyle(
                              fontSize: 12,
                              fontWeight: FontWeight.w600,
                            ),
                          ),
                        ),
                        IconButton(
                          tooltip: 'Regenerate Token',
                          icon: const Icon(Icons.refresh_rounded, size: 18),
                          onPressed: activating
                              ? null
                              : () {
                                  setDialogState(() {
                                    generatedToken = generateSecureSyncToken();
                                    savedConfirmed = false;
                                  });
                                },
                        ),
                        IconButton(
                          tooltip: 'Copy Token',
                          icon: const Icon(Icons.copy_rounded, size: 18),
                          onPressed: () => copyToClipboard(
                            generatedToken,
                            customSnackbarDescription:
                                'Save this token in your password manager.',
                          ),
                        ),
                      ],
                    ),
                  ),
                  const SizedBox(height: 6),
                  Align(
                    alignment: Alignment.centerLeft,
                    child: TextButton.icon(
                      onPressed: () {
                        copyToClipboard(
                          'Server URL: $serverUrl\nSync Token: $generatedToken\nPairing Link: $pairingUrl',
                          customSnackbarDescription:
                              'Copied URL, token, and pairing link. Keep them private!',
                        );
                      },
                      icon: const Icon(Icons.copy_all_rounded, size: 18),
                      label: const Text('Copy All for Password Manager'),
                    ),
                  ),
                  CheckboxListTile(
                    contentPadding: EdgeInsets.zero,
                    controlAffinity: ListTileControlAffinity.leading,
                    value: savedConfirmed,
                    onChanged: activating
                        ? null
                        : (val) {
                            setDialogState(() {
                              savedConfirmed = val ?? false;
                            });
                          },
                    title: const Text(
                      'I saved my Server URL and Sync Token',
                      style: TextStyle(fontSize: 13),
                    ),
                  ),
                    if (errorMsg != null) ...[
                      const SizedBox(height: 6),
                      Text(
                        errorMsg!,
                        style: TextStyle(
                          color: Theme.of(dialogCtx).colorScheme.error,
                          fontSize: 12,
                        ),
                      ),
                    ],
                  ],
                ),
              ),
            ),
            actions: [
              TextButton(
                onPressed: activating
                    ? null
                    : () {
                        _firstRunSetupDismissedThisSession = true;
                        Navigator.of(dialogCtx).pop();
                      },
                child: const Text('Later'),
              ),
              ElevatedButton(
                onPressed: (!savedConfirmed || activating)
                    ? null
                    : () async {
                        setDialogState(() {
                          activating = true;
                          errorMsg = null;
                        });
                        try {
                          await initializeRemoteSyncServer(
                            baseUrl: serverUrl,
                            token: generatedToken,
                          );
                          await updateSettings('remoteSyncUrl', serverUrl,
                              updateGlobalState: false);
                          await updateSettings('remoteSyncToken', generatedToken,
                              updateGlobalState: false);
                          await updateSettings('backupSync', true,
                              updateGlobalState: false);
                          await updateSettings('hasSignedIn', true,
                              updateGlobalState: false);
                          if (dialogCtx.mounted) {
                            setDialogState(() {
                              activating = false;
                              activated = true;
                            });
                          }
                        } catch (e) {
                          if (dialogCtx.mounted) {
                            setDialogState(() {
                              activating = false;
                              errorMsg = e.toString();
                            });
                          }
                        }
                      },
                child: Text(activating ? 'Activating...' : 'Activate Sync'),
              ),
            ],
          );
        },
      ),
    );

    if (activated && context.mounted) {
      if (completeOnboarding) {
        await updateSettings(
          'hasOnboarded',
          true,
          pagesNeedingRefresh: [],
          updateGlobalState: true,
        );
      } else {
        refreshUIAfterLoginChange();
        accountsPageStateKey.currentState?.refreshState();
        final bool ok = await syncData(context);
        accountsPageStateKey.currentState?.refreshState();
        openSnackbar(SnackbarMessage(
          title: ok
              ? 'Cloud Sync activated & synced'
              : 'Cloud Sync activated',
          icon: Icons.cloud_done_rounded,
        ));
      }
    }
  } finally {
    _isFirstRunSetupOpen = false;
  }
}

Future<void> maybePromptPendingRemoteSyncPairing(
  BuildContext context, {
  bool completeOnboarding = false,
}) async {
  final RemoteSyncPairingConfig? config = pendingRemoteSyncPairing;
  if (_isPairingDialogOpen || config == null || !context.mounted) return;

  _isPairingDialogOpen = true;
  bool connecting = false;
  String? errorMsg;

  try {
    await showDialog(
      context: context,
      barrierDismissible: false,
      builder: (dialogCtx) => StatefulBuilder(
        builder: (dialogCtx, setDialogState) {
          final bool replacingExisting = isCustomSyncConfigured();
          return AlertDialog(
            title: const Text('Connect Sync Server?'),
            content: SingleChildScrollView(
              child: Column(
                mainAxisSize: MainAxisSize.min,
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  const Text(
                    'A pairing link wants to connect this device to:',
                    style: TextStyle(fontSize: 13),
                  ),
                  const SizedBox(height: 8),
                  SelectableText(
                    config.url,
                    style: const TextStyle(
                      fontSize: 13,
                      fontWeight: FontWeight.bold,
                    ),
                  ),
                  if (replacingExisting) ...[
                    const SizedBox(height: 10),
                    const Text(
                      'This will replace your currently configured sync server on this device.',
                      style: TextStyle(fontSize: 12),
                    ),
                  ],
                  if (errorMsg != null) ...[
                    const SizedBox(height: 10),
                    Text(
                      errorMsg!,
                      style: TextStyle(
                        color: Theme.of(dialogCtx).colorScheme.error,
                        fontSize: 12,
                      ),
                    ),
                  ],
                ],
              ),
            ),
            actions: [
              TextButton(
                onPressed: connecting
                    ? null
                    : () {
                        pendingRemoteSyncPairing = null;
                        Navigator.of(dialogCtx).pop();
                      },
                child: const Text('Cancel'),
              ),
              ElevatedButton(
                onPressed: connecting
                    ? null
                    : () async {
                        setDialogState(() {
                          connecting = true;
                          errorMsg = null;
                        });
                        try {
                          await testRemoteSyncConnection(
                            baseUrl: config.url,
                            token: config.token,
                          );
                          pendingRemoteSyncPairing = null;
                          await updateSettings('remoteSyncUrl', config.url,
                              updateGlobalState: false);
                          await updateSettings('remoteSyncToken', config.token,
                              updateGlobalState: false);
                          await updateSettings('backupSync', true,
                              updateGlobalState: false);
                          await updateSettings('hasSignedIn', true,
                              updateGlobalState: false);
                          if (dialogCtx.mounted) {
                            Navigator.of(dialogCtx).pop();
                          }

                          if (completeOnboarding) {
                            await updateSettings(
                              'hasOnboarded',
                              true,
                              pagesNeedingRefresh: [],
                              updateGlobalState: true,
                            );
                          } else {
                            refreshUIAfterLoginChange();
                            accountsPageStateKey.currentState?.refreshState();
                            if (!context.mounted) return;
                            final bool ok = await syncData(context);
                            accountsPageStateKey.currentState?.refreshState();
                            openSnackbar(SnackbarMessage(
                              title: ok
                                  ? 'Custom Sync connected & synced'
                                  : 'Connected, sync skipped',
                              icon: Icons.cloud_done_rounded,
                            ));
                          }
                        } catch (e) {
                          if (dialogCtx.mounted) {
                            setDialogState(() {
                              connecting = false;
                              errorMsg = e.toString();
                            });
                          }
                        }
                      },
                child: Text(connecting ? 'Connecting...' : 'Connect & Sync'),
              ),
            ],
          );
        },
      ),
    );
  } finally {
    _isPairingDialogOpen = false;
  }
}
