import 'package:budget/colors.dart';
import 'package:budget/functions.dart';
import 'package:budget/main.dart';
import 'package:budget/pages/addTransactionPage.dart';
import 'package:budget/struct/databaseGlobal.dart';
import 'package:budget/struct/remoteSyncClient.dart';
import 'package:budget/struct/settings.dart';
import 'package:budget/struct/syncClient.dart';
import 'package:budget/widgets/accountAndBackup.dart';
import 'package:budget/widgets/exportDB.dart';
import 'package:budget/widgets/globalSnackbar.dart';
import 'package:budget/widgets/importDB.dart';
import 'package:budget/widgets/openSnackbar.dart';
import 'package:budget/widgets/animatedExpanded.dart';
import 'package:budget/widgets/button.dart';
import 'package:budget/widgets/dropdownSelect.dart';
import 'package:budget/widgets/fadeIn.dart';
import 'package:budget/widgets/iconButtonScaled.dart';
import 'package:budget/widgets/moreIcons.dart';
import 'package:budget/widgets/navigationFramework.dart';
import 'package:budget/widgets/navigationSidebar.dart';
import 'package:budget/widgets/openBottomSheet.dart';
import 'package:budget/widgets/remoteSyncPairing.dart';
import 'package:budget/widgets/settingsProfilesDialog.dart';
import 'package:budget/widgets/framework/pageFramework.dart';
import 'package:budget/widgets/openPopup.dart';
import 'package:budget/widgets/settingsContainers.dart';
import 'package:budget/widgets/tappable.dart';
import 'package:budget/widgets/textWidgets.dart';
import 'package:easy_localization/easy_localization.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:transparent_image/transparent_image.dart';
import 'package:budget/widgets/extraInfoBoxes.dart';
import 'package:budget/widgets/outlinedButtonStacked.dart';

class AccountsPage extends StatefulWidget {
  const AccountsPage({Key? key}) : super(key: key);

  @override
  State<AccountsPage> createState() => AccountsPageState();
}

class AccountsPageState extends State<AccountsPage> {
  bool currentlyExporting = false;
  bool currentlyCustomSyncing = false;

  void refreshState() {
    setState(() {});
  }

  Future<void> _openCustomSyncDialog() async {
    final TextEditingController urlCtrl =
        TextEditingController(text: getRemoteSyncUrl());
    final TextEditingController tokenCtrl =
        TextEditingController(text: getRemoteSyncToken());
    bool testing = false;
    String? errorMsg;

    await showDialog(
      context: context,
      builder: (dialogCtx) => StatefulBuilder(
        builder: (dialogCtx, setDialogState) {
          return AlertDialog(
            title: Text("Custom Sync Server"),
            content: SingleChildScrollView(
              child: Column(
                mainAxisSize: MainAxisSize.min,
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(
                    "Vendor-agnostic 3-endpoint SQLite sync (Cloudflare D1 or any portable server).",
                    style: TextStyle(fontSize: 13),
                  ),
                  SizedBox(height: 12),
                  TextField(
                    controller: urlCtrl,
                    keyboardType: TextInputType.url,
                    decoration: InputDecoration(
                      labelText: "Server URL",
                      hintText: "https://cashew-sync-api.example.workers.dev",
                      border: OutlineInputBorder(),
                    ),
                  ),
                  SizedBox(height: 12),
                  TextField(
                    controller: tokenCtrl,
                    obscureText: true,
                    decoration: InputDecoration(
                      labelText: "Bearer Token",
                      border: OutlineInputBorder(),
                    ),
                  ),
                  if (errorMsg != null) ...[
                    SizedBox(height: 10),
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
              if (isCustomSyncConfigured())
                TextButton(
                  onPressed: testing
                      ? null
                      : () async {
                          await updateSettings("remoteSyncUrl", "",
                              updateGlobalState: false);
                          await updateSettings("remoteSyncToken", "",
                              updateGlobalState: false);
                          await updateSettings("hasSignedIn", false,
                              updateGlobalState: false);
                          refreshUIAfterLoginChange();
                          if (mounted) setState(() {});
                          Navigator.of(dialogCtx).pop();
                        },
                  child: Text("Disconnect"),
                ),
              TextButton(
                onPressed:
                    testing ? null : () => Navigator.of(dialogCtx).pop(),
                child: Text("cancel".tr()),
              ),
              ElevatedButton(
                onPressed: testing
                    ? null
                    : () async {
                        final String cleanedUrl =
                            normalizeRemoteSyncUrl(urlCtrl.text);
                        final String cleanedToken = tokenCtrl.text.trim();
                        if (!cleanedUrl.startsWith("https://") &&
                            !cleanedUrl.startsWith("http://")) {
                          setDialogState(() {
                            errorMsg = "URL must start with https:// or http://";
                          });
                          return;
                        }
                        if (cleanedToken.isEmpty) {
                          setDialogState(() {
                            errorMsg = "Bearer token is required";
                          });
                          return;
                        }
                        setDialogState(() {
                          testing = true;
                          errorMsg = null;
                        });
                        try {
                          await testRemoteSyncConnection(
                            baseUrl: cleanedUrl,
                            token: cleanedToken,
                          );
                          await updateSettings("remoteSyncUrl", cleanedUrl,
                              updateGlobalState: false);
                          await updateSettings("remoteSyncToken", cleanedToken,
                              updateGlobalState: false);
                          await updateSettings("backupSync", true,
                              updateGlobalState: false);
                          await updateSettings("hasSignedIn", true,
                              updateGlobalState: false);
                          refreshUIAfterLoginChange();
                          Navigator.of(dialogCtx).pop();
                          if (mounted) {
                            setState(() {
                              currentlyCustomSyncing = true;
                            });
                          }
                          final bool ok = await syncData(context);
                          if (mounted) {
                            setState(() {
                              currentlyCustomSyncing = false;
                            });
                          }
                          openSnackbar(SnackbarMessage(
                            title: ok
                                ? "Custom Sync connected & synced"
                                : "Connected, sync skipped",
                            icon: Icons.cloud_done_rounded,
                          ));
                        } catch (e) {
                          setDialogState(() {
                            testing = false;
                            errorMsg = e.toString();
                          });
                        }
                      },
                child: Text(testing ? "Testing..." : "Save & Sync"),
              ),
            ],
          );
        },
      ),
    );
    urlCtrl.dispose();
    tokenCtrl.dispose();
  }

  Widget _buildCustomSyncCard() {
    final DateTime? lastSynced = getTimeLastSynced();
    return Column(
      mainAxisAlignment: MainAxisAlignment.center,
      children: [
        SizedBox(height: 30),
        Container(
          padding: EdgeInsetsDirectional.all(20),
          decoration: BoxDecoration(
            color: Theme.of(context).colorScheme.primary,
            shape: BoxShape.circle,
          ),
          child: Icon(
            Icons.cloud_sync_rounded,
            size: 50,
            color: Theme.of(context).colorScheme.onPrimary,
          ),
        ),
        SizedBox(height: 12),
        TextFont(
          text: "Custom Sync Server",
          fontSize: 22,
          fontWeight: FontWeight.bold,
          textAlign: TextAlign.center,
        ),
        SizedBox(height: 4),
        TextFont(
          text: getRemoteSyncUrl(),
          fontSize: 13,
          textAlign: TextAlign.center,
          textColor: getColor(context, "textLight"),
        ),
        SizedBox(height: 4),
        TextFont(
          text: "synced".tr().capitalizeFirst +
              " " +
              (lastSynced == null ? "never".tr() : getTimeAgo(lastSynced)),
          fontSize: 13,
          textAlign: TextAlign.center,
          textColor: getColor(context, "textLight"),
        ),
        SizedBox(height: 20),
        Wrap(
          spacing: 10,
          runSpacing: 10,
          alignment: WrapAlignment.center,
          children: [
            Button(
              label: currentlyCustomSyncing ? "Syncing..." : "Sync Now",
              onTap: () async {
                if (currentlyCustomSyncing) return;
                setState(() {
                  currentlyCustomSyncing = true;
                });
                try {
                  final bool ok = await syncData(context);
                  openSnackbar(SnackbarMessage(
                    title: ok ? "Sync complete" : "Sync skipped",
                    icon: Icons.cloud_done_rounded,
                  ));
                } catch (e) {
                  openSnackbar(SnackbarMessage(
                    title: "Sync error: " + e.toString(),
                    icon: Icons.error_rounded,
                  ));
                }
                if (mounted) {
                  setState(() {
                    currentlyCustomSyncing = false;
                  });
                }
              },
              padding: EdgeInsetsDirectional.symmetric(
                  horizontal: 17, vertical: 12),
              fontSize: 15,
            ),
            Button(
              label: "Server Settings",
              onTap: _openCustomSyncDialog,
              padding: EdgeInsetsDirectional.symmetric(
                  horizontal: 17, vertical: 12),
              fontSize: 15,
            ),
            Button(
              label: "Pair Device (QR)",
              onTap: () => showRemoteSyncPairingQrDialog(context),
              padding: EdgeInsetsDirectional.symmetric(
                  horizontal: 17, vertical: 12),
              fontSize: 15,
            ),
            Button(
              label: "Settings Profiles",
              onTap: () => showSettingsProfilesDialog(context),
              padding: EdgeInsetsDirectional.symmetric(
                  horizontal: 17, vertical: 12),
              fontSize: 15,
            ),
          ],
        ),
        SizedBox(height: 16),
        Padding(
          padding: const EdgeInsetsDirectional.symmetric(horizontal: 24),
          child: TextButton(
            onPressed: () async {
              try {
                final int count = await deleteAllRemoteSyncFiles();
                await sharedPreferences.setString(
                    "dateOfLastSyncedWithClient", "{}");
                openSnackbar(SnackbarMessage(
                  title: "Cleared $count remote sync file(s)",
                  icon: Icons.delete_sweep_rounded,
                ));
              } catch (e) {
                openSnackbar(SnackbarMessage(
                  title: "Reset failed: " + e.toString(),
                  icon: Icons.error_rounded,
                ));
              }
            },
            child: Text("Reset remote sync files"),
          ),
        ),
        SizedBox(height: 40),
      ],
    );
  }

  @override
  Widget build(BuildContext context) {
    return PageFramework(
      horizontalPaddingConstrained: true,
      dragDownToDismiss: true,
      expandedHeight: 56,
      title: "Sync & Backup",
      appBarBackgroundColor: getPlatform() == PlatformOS.isIOS
          ? null
          : Theme.of(context).colorScheme.secondaryContainer,
      appBarBackgroundColorStart: getPlatform() == PlatformOS.isIOS
          ? null
          : Theme.of(context).colorScheme.secondaryContainer,
      bottomPadding: false,
      slivers: [
        SliverFillRemaining(
          hasScrollBody: false,
          child: Center(
            child: isCustomSyncConfigured()
                ? Column(
                    mainAxisAlignment: MainAxisAlignment.center,
                    children: [
                      _buildCustomSyncCard(),
                      Padding(
                        padding: const EdgeInsetsDirectional.symmetric(
                            horizontal: 18),
                        child: Column(
                          children: [
                            ExportDB(),
                            ImportDB(),
                          ],
                        ),
                      ),
                      SizedBox(height: 30),
                    ],
                  )
                : Padding(
                    padding: const EdgeInsetsDirectional.symmetric(
                        horizontal: 24, vertical: 24),
                    child: Column(
                      mainAxisAlignment: MainAxisAlignment.center,
                      children: [
                        Icon(
                          Icons.cloud_sync_rounded,
                          size: 56,
                          color: Theme.of(context).colorScheme.primary,
                        ),
                        SizedBox(height: 14),
                        TextFont(
                          text: "Self-Hosted Sync & Manual Backups",
                          fontSize: 21,
                          fontWeight: FontWeight.bold,
                          textAlign: TextAlign.center,
                        ),
                        SizedBox(height: 8),
                        TextFont(
                          text:
                              "Your data stays locally on this device. Connect a self-hosted sync server (or export a backup file to save wherever you like).",
                          fontSize: 13,
                          textAlign: TextAlign.center,
                          maxLines: 5,
                          textColor: getColor(context, "textLight"),
                        ),
                        SizedBox(height: 20),
                        SettingsContainerOutlined(
                          title: "Connect Sync Server",
                          icon: Icons.cloud_sync_rounded,
                          isExpanded: false,
                          onTap: _openCustomSyncDialog,
                        ),
                        SizedBox(height: 24),
                        ExportDB(),
                        ImportDB(),
                      ],
                    ),
                  ),
          ),
        ),
      ],
    );
  }
}

class SyncCloudBackupButton extends StatelessWidget {
  const SyncCloudBackupButton({super.key, required this.onTap});
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    return OutlinedButtonStacked(
      text: getPlatform() == PlatformOS.isIOS
          ? "devices".tr().capitalizeFirst
          : "sync".tr(),
      iconData: getPlatform() == PlatformOS.isIOS
          ? appStateSettings["outlinedIcons"]
              ? Icons.devices_outlined
              : Icons.devices_rounded
          : appStateSettings["outlinedIcons"]
              ? Icons.cloud_sync_outlined
              : Icons.cloud_sync_rounded,
      onTap: onTap,
    );
  }
}

class BackupsCloudBackupButton extends StatelessWidget {
  const BackupsCloudBackupButton({super.key, required this.onTap});

  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    return OutlinedButtonStacked(
      text: "backups".tr(),
      iconData: appStateSettings["outlinedIcons"]
          ? Icons.folder_outlined
          : Icons.folder_rounded,
      onTap: onTap,
    );
  }
}

class EnableSignInWithGoogleFlyIn extends StatelessWidget {
  const EnableSignInWithGoogleFlyIn({super.key});

  @override
  Widget build(BuildContext context) {
    return const SizedBox.shrink();
  }
}

class SignInWithGoogleFlyIn extends StatefulWidget {
  const SignInWithGoogleFlyIn({super.key});

  @override
  State<SignInWithGoogleFlyIn> createState() => _SignInWithGoogleFlyInState();
}

class _SignInWithGoogleFlyInState extends State<SignInWithGoogleFlyIn> {
  bool hide = true;

  @override
  void initState() {
    checkCloudFunctionsStatus();
    super.initState();
  }

  void checkCloudFunctionsStatus() {
    Future.delayed(Duration(seconds: 1), () {
      if (!runningCloudFunctions && entireAppLoaded) {
        setState(() {
          hide = false;
        });
      } else {
        checkCloudFunctionsStatus();
      }
    });
  }

  bool get shouldExpand => !hide && googleUser == null;

  @override
  Widget build(BuildContext context) {
    return Padding(
      padding: const EdgeInsetsDirectional.symmetric(horizontal: 22),
      child: SlideFadeTransition(
        animate: true,
        animationDuration: Duration(milliseconds: 1700),
        curve: ElasticOutCurve(0.8),
        delayStart: Duration(milliseconds: 1900),
        offset: -0.5,
        child: AnimatedExpanded(
          expand: shouldExpand,
          child: SafeArea(
            child: Padding(
              padding: const EdgeInsets.only(top: 16),
              child: Align(
                alignment: AlignmentDirectional.topEnd,
                child: ConstrainedBox(
                  constraints: BoxConstraints(maxWidth: 400),
                  child: Container(
                    decoration: BoxDecoration(
                      borderRadius:
                          BorderRadiusDirectional.all(Radius.circular(13)),
                      color: getColor(context, "lightDarkAccentHeavyLight"),
                      boxShadow: boxShadowCheck(boxShadowSharp(context)),
                    ),
                    child: Tappable(
                      onTap: () async {
                        await signInGoogle();
                        setState(() {
                          hide = true;
                        });
                      },
                      borderRadius: 13,
                      color: dynamicPastel(
                        context,
                        Theme.of(context).colorScheme.secondaryContainer,
                        amount: 0.6,
                      ),
                      child: Column(
                        mainAxisSize: MainAxisSize.min,
                        children: [
                          Flexible(
                            child: Padding(
                              padding: const EdgeInsetsDirectional.only(
                                start: 25,
                                end: 15,
                                top: 15,
                                bottom: 15,
                              ),
                              child: Row(
                                mainAxisAlignment:
                                    MainAxisAlignment.spaceBetween,
                                children: [
                                  Row(
                                    children: [
                                      Icon(
                                        MoreIcons.google,
                                        size: 25,
                                      ),
                                      SizedBox(width: 10),
                                      TextFont(
                                        text: "sign-in-with-google".tr(),
                                        fontWeight: FontWeight.bold,
                                        fontSize: 18,
                                      ),
                                    ],
                                  ),
                                  Padding(
                                    padding: const EdgeInsetsDirectional.only(
                                        start: 18.0),
                                    child: IconButtonScaled(
                                      iconData:
                                          appStateSettings["outlinedIcons"]
                                              ? Icons.close_outlined
                                              : Icons.close_rounded,
                                      iconSize: 18,
                                      scale: 1.5,
                                      onTap: () async {
                                        setState(() {
                                          hide = true;
                                        });
                                      },
                                    ),
                                  ),
                                ],
                              ),
                            ),
                          ),
                          HorizontalBreak(
                            padding: EdgeInsetsDirectional.zero,
                            color: dynamicPastel(
                              context,
                              Theme.of(context).colorScheme.secondaryContainer,
                              amount: 0.1,
                              inverse: true,
                            ),
                          ),
                          Padding(
                            padding: const EdgeInsetsDirectional.symmetric(
                                horizontal: 22, vertical: 12),
                            child: Button(
                              label: "Continue with Google",
                              onTap: () async {
                                await signInGoogle();
                                setState(() {
                                  hide = true;
                                });
                              },
                              color: Theme.of(context).colorScheme.primary,
                              textColor:
                                  Theme.of(context).colorScheme.onPrimary,
                              borderRadius: 5,
                            ),
                          ),
                          Padding(
                            padding: const EdgeInsetsDirectional.only(
                                start: 22, end: 22, bottom: 22),
                            child: TextFont(
                              text: "onboarding-info-3".tr(),
                              maxLines: 10,
                              fontSize: 15,
                            ),
                          ),
                        ],
                      ),
                    ),
                  ),
                ),
              ),
            ),
          ),
        ),
      ),
    );
  }
}
