import 'dart:convert';
import 'dart:typed_data';
import 'package:budget/main.dart';
import 'package:budget/struct/databaseGlobal.dart';
import 'package:budget/struct/remoteSyncClient.dart';
import 'package:budget/struct/settings.dart';

enum SettingsProfileScope { global, layout, all }

extension SettingsProfileScopeLabel on SettingsProfileScope {
  String get label {
    switch (this) {
      case SettingsProfileScope.global:
        return 'Global';
      case SettingsProfileScope.layout:
        return 'Layout & Input';
      case SettingsProfileScope.all:
        return 'All';
    }
  }

  String get description {
    switch (this) {
      case SettingsProfileScope.global:
        return 'Currency, formatting, colors, theme, budgets & loan rules';
      case SettingsProfileScope.layout:
        return 'Home screen layout, shortcuts, input mode & animations';
      case SettingsProfileScope.all:
        return 'Both global and layout settings (no secrets)';
    }
  }
}

SettingsProfileScope _parseScope(String? raw) {
  switch ((raw ?? '').trim().toLowerCase()) {
    case 'global':
      return SettingsProfileScope.global;
    case 'layout':
      return SettingsProfileScope.layout;
    default:
      return SettingsProfileScope.all;
  }
}

/// Keys that must NEVER be exported to or overwritten by a synced profile.
const Set<String> _excludedSettingsKeys = {
  'remoteSyncUrl',
  'remoteSyncToken',
  'hasSignedIn',
  'hasOnboarded',
  'lastSynced',
  'lastBackup',
  'numLogins',
  'lastLoginVersion',
  'databaseJustImported',
  'selectedWalletPk',
  'appOpenedHour',
  'appOpenedMinute',
  'currentUserEmail',
  'sendTransactionsToServerQueue',
  'cachedCurrencyExchange',
  'searchTransactionsSetFiltersString',
  'allSpendingSetFiltersString',
  'transactionsListPageSetFiltersString',
  'previewDemo',
  'purchaseID',
  'openedStoreRating',
  'dismissedStoreRating',
  'submittedFeedback',
  'premiumPopupAddTransactionCount',
  'premiumPopupAddTransactionLastShown',
  'premiumPopupFreeSeen',
  'enableGoogleLoginFlyIn',
  'autoLoginDisabledOnWebTip',
  'forceAutoLogin',
  'canShowBackupReminderPopup',
  'canShowTransactionActionButtonTip',
  'allSpendingPageTip',
  'AutoTransactions-canReadEmails',
  'EmailAutoTransactions-amountOfEmails',
  'emailScanning',
  'emailScanningPullToRefresh',
  'notificationScanning',
  'notificationScanningDebug',
  'notifications',
  'notificationHour',
  'notificationMinute',
  'notificationsUpcomingTransactions',
  'notificationsReminderType',
  'requireAuth',
  'logging',
};

/// Keys that typically differ between desktop and mobile devices.
const Set<String> _layoutSettingsKeys = {
  'homePageOrder',
  'homePageOrderFullScreen',
  'showWalletSwitcher',
  'showWalletSwitcherFullScreen',
  'showWalletList',
  'showWalletListFullScreen',
  'showPinnedBudgets',
  'showPinnedBudgetsFullScreen',
  'showObjectives',
  'showObjectivesFullScreen',
  'showAllSpendingSummary',
  'showAllSpendingSummaryFullScreen',
  'showNetWorth',
  'showNetWorthFullScreen',
  'showOverdueUpcoming',
  'showOverdueUpcomingFullScreen',
  'showObjectiveLoans',
  'showObjectiveLoansFullScreen',
  'showCreditDebt',
  'showCreditDebtFullScreen',
  'showSpendingGraph',
  'showSpendingGraphFullScreen',
  'showPieChart',
  'showPieChartFullScreen',
  'showHeatMap',
  'showHeatMapFullScreen',
  'showTransactionsList',
  'showTransactionsListFullScreen',
  'showUsernameWelcomeBanner',
  'showUsernameWelcomeBannerFullScreen',
  'enableGreetingMessage',
  'customNavBarShortcut0',
  'customNavBarShortcut1',
  'customNavBarShortcut2',
  'askForTransactionTitle',
  'askForTransactionNoteWithTitle',
  'numberPadFormat',
  'numberPadHapticFeedback',
  'savingHapticFeedback',
  'closeNavigationHapticFeedback',
  'tabNavigationHapticFeedback',
  'extraZerosButton',
  'expandedNavigationSidebar',
  'forceSmallHeader',
  'showAccountLabelTagInTransactionEntry',
  'showTransactionsMonthlySpendingSummary',
  'showTransactionsBalanceTransferTab',
  'showCompressedViewBudgetGraph',
  'restrictAmountOfInitiallyLoadedTransactions',
  'animationSpeed',
  'appAnimations',
  'batterySaver',
  'numberCountUpAnimation',
  'incognitoKeyboard',
  'showBillSplitterShortcut',
  'allSpendingLastPage',
  'loansLastPage',
  'iOSEmulate',
  'iOSAnimatedGoo',
};

class RemoteSettingsProfile {
  final String fileName;
  final String name;
  final SettingsProfileScope scope;
  final DateTime updatedAt;
  final Map<String, dynamic> settings;
  final int size;

  const RemoteSettingsProfile({
    required this.fileName,
    required this.name,
    required this.scope,
    required this.updatedAt,
    required this.settings,
    required this.size,
  });
}

String sanitizeSettingsProfileSlug(String rawName) {
  final String lower = rawName.trim().toLowerCase();
  final String slug = lower
      .replaceAll(RegExp(r'[^a-z0-9_-]+'), '-')
      .replaceAll(RegExp(r'-+'), '-')
      .replaceAll(RegExp(r'^-+|-+$'), '');
  if (slug.isEmpty) return '';
  return slug.length > 48 ? slug.substring(0, 48) : slug;
}

String buildSettingsProfileFileName(String rawName) {
  final String slug = sanitizeSettingsProfileSlug(rawName);
  if (slug.isEmpty) {
    throw Exception('Profile name must include at least one letter or number.');
  }
  return 'settings-$slug.json';
}

bool isSettingsProfileFile(String? fileName) {
  if (fileName == null) return false;
  return fileName.startsWith('settings-') && fileName.endsWith('.json');
}

Map<String, dynamic> filterSettingsForScope(
  Map<String, dynamic> source,
  SettingsProfileScope scope,
) {
  final Map<String, dynamic> filtered = {};
  source.forEach((key, value) {
    if (_excludedSettingsKeys.contains(key)) return;
    final bool isLayoutKey = _layoutSettingsKeys.contains(key);
    if (scope == SettingsProfileScope.layout && !isLayoutKey) return;
    if (scope == SettingsProfileScope.global && isLayoutKey) return;
    filtered[key] = value;
  });
  return filtered;
}

Future<List<RemoteSettingsProfile>> listRemoteSettingsProfiles() async {
  final List<RemoteSyncFile> files = await listRemoteSyncFiles();
  final List<RemoteSyncFile> profileFiles =
      files.where((f) => isSettingsProfileFile(f.name)).toList();

  final List<RemoteSettingsProfile> profiles = [];
  for (final RemoteSyncFile file in profileFiles) {
    try {
      final Uint8List rawBytes = await downloadRemoteSyncFile(file.name);
      final dynamic decoded = jsonDecode(utf8.decode(rawBytes));
      if (decoded is! Map) continue;
      final Map<String, dynamic> map = Map<String, dynamic>.from(decoded);
      final dynamic rawSettings = map['settings'];
      if (rawSettings is! Map) continue;

      final String fallbackName = file.name
          .replaceFirst('settings-', '')
          .replaceFirst('.json', '');
      final String name = (map['name'] ?? fallbackName).toString().trim();
      final DateTime updatedAt =
          DateTime.tryParse((map['updatedAt'] ?? '').toString())?.toUtc() ??
              file.modifiedTime;

      profiles.add(
        RemoteSettingsProfile(
          fileName: file.name,
          name: name.isEmpty ? fallbackName : name,
          scope: _parseScope(map['scope']?.toString()),
          updatedAt: updatedAt,
          settings: Map<String, dynamic>.from(rawSettings),
          size: file.size,
        ),
      );
    } catch (_) {
      // Skip unreadable or malformed profile files gracefully.
    }
  }

  profiles.sort((a, b) => b.updatedAt.compareTo(a.updatedAt));
  return profiles;
}

Future<RemoteSettingsProfile> saveRemoteSettingsProfile({
  required String name,
  required SettingsProfileScope scope,
}) async {
  final String trimmedName = name.trim();
  if (trimmedName.isEmpty) {
    throw Exception('Profile name is required.');
  }
  final String fileName = buildSettingsProfileFileName(trimmedName);
  final Map<String, dynamic> filtered =
      filterSettingsForScope(appStateSettings, scope);
  final DateTime now = DateTime.now().toUtc();
  final Map<String, dynamic> payload = {
    'version': 1,
    'name': trimmedName,
    'scope': scope.name,
    'updatedAt': now.toIso8601String(),
    'settings': filtered,
  };
  final Uint8List bytes =
      Uint8List.fromList(utf8.encode(jsonEncode(payload)));
  await uploadRemoteSyncFile(fileName, bytes);

  return RemoteSettingsProfile(
    fileName: fileName,
    name: trimmedName,
    scope: scope,
    updatedAt: now,
    settings: filtered,
    size: bytes.length,
  );
}

Future<int> applyRemoteSettingsProfile(RemoteSettingsProfile profile) async {
  final Map<String, dynamic> safeSettings =
      filterSettingsForScope(profile.settings, profile.scope);
  safeSettings.forEach((key, value) {
    appStateSettings[key] = value;
  });
  await sharedPreferences.setString(
    'userSettings',
    json.encode(appStateSettings),
  );
  appStateKey.currentState?.refreshAppState();
  return safeSettings.length;
}

Future<void> deleteRemoteSettingsProfile(String fileName) async {
  if (!isSettingsProfileFile(fileName)) {
    throw Exception('Invalid settings profile file name.');
  }
  await deleteRemoteSyncFile(fileName);
}
