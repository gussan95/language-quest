import 'dart:math';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:language_quest/app.dart';
import 'package:language_quest/data/study_settings_store.dart';
import 'package:language_quest/logic/progress_service.dart';
import 'package:language_quest/update/app_update_models.dart';
import 'package:language_quest/update/app_update_service.dart';

import 'fake_speech.dart';
import 'helpers.dart';

class FakeAppUpdateService implements AppUpdateService {
  FakeAppUpdateService({
    this.supported = true,
    this.currentVersion =
        const AppVersion(major: 0, minor: 1, patch: 0, buildNumber: 2),
    this.repository = '',
    UpdateCheckResult Function(String repo, AppVersion current)? onCheck,
    this.downloadResultPath = '/cache/updates/LanguageQuest.apk',
    List<ApkInstallOutcome>? installOutcomes,
  })  : _onCheck = onCheck,
        _installOutcomes = List<ApkInstallOutcome>.from(
          installOutcomes ?? const [ApkInstallOutcome.launched],
        );

  final bool supported;
  AppVersion currentVersion;
  String repository;
  final UpdateCheckResult Function(String repo, AppVersion current)? _onCheck;
  final String? downloadResultPath;
  final List<ApkInstallOutcome> _installOutcomes;

  int checkCount = 0;
  int downloadCount = 0;
  int installCount = 0;
  int openedPermissionSettingsCount = 0;
  final List<String> savedRepositories = [];

  @override
  bool get isSupported => supported;

  @override
  Future<String> loadRepository() async => repository;

  @override
  Future<bool> saveRepository(String repo) async {
    final normalized = AppUpdateService.normalizeRepository(repo);
    if (repo.trim().isNotEmpty && normalized == null) {
      return false;
    }
    repository = normalized ?? '';
    savedRepositories.add(repository);
    return true;
  }

  @override
  Future<AppVersion> getCurrentVersion() async => currentVersion;

  @override
  Future<UpdateCheckResult> checkForUpdate({String? repositoryOverride}) async {
    checkCount++;
    final effective = repositoryOverride ?? repository;
    if (_onCheck != null) {
      return _onCheck(effective, currentVersion);
    }
    if (effective.trim().isEmpty) {
      return UpdateCheckResult(
        status: UpdateCheckStatus.notConfigured,
        currentVersion: currentVersion,
      );
    }
    return UpdateCheckResult(
      status: UpdateCheckStatus.upToDate,
      currentVersion: currentVersion,
    );
  }

  @override
  Future<String?> downloadApk(
    AppReleaseInfo release, {
    DownloadProgressCallback? onProgress,
  }) async {
    downloadCount++;
    final total = release.apkSizeBytes ?? 1024;
    onProgress?.call(total ~/ 2, total);
    onProgress?.call(total, total);
    return downloadResultPath;
  }

  @override
  Future<bool> canRequestPackageInstalls() async =>
      _installOutcomes.isNotEmpty &&
      _installOutcomes.first != ApkInstallOutcome.permissionRequired;

  @override
  Future<bool> openInstallPermissionSettings() async {
    openedPermissionSettingsCount++;
    return true;
  }

  @override
  Future<ApkInstallOutcome> installApk(String filePath) async {
    installCount++;
    if (_installOutcomes.isEmpty) {
      return ApkInstallOutcome.launched;
    }
    if (_installOutcomes.length == 1) {
      return _installOutcomes.first;
    }
    return _installOutcomes.removeAt(0);
  }
}

void main() {
  group('AppVersion / GitHub Release 解析', () {
    test('バージョン文字列のパースと比較が正確に行われる', () {
      final v1 = AppVersion.tryParse('0.1.0+1')!;
      final v2 = AppVersion.tryParse('0.1.0+2')!;
      final v2Tag = AppVersion.tryParse('v0.1.0-b2')!;
      final v2Build = AppVersion.tryParse('v0.1.0-build.5')!;
      final vNextMinor = AppVersion.tryParse('v0.2.0')!;

      expect(v1.displayLabel, 'v0.1.0+1');
      expect(v2, v2Tag);
      expect(v2.isNewerThan(v1), isTrue);
      expect(v1.isNewerThan(v2), isFalse);
      expect(v2Build.buildNumber, 5);
      expect(v2Build.isNewerThan(v2), isTrue);
      expect(vNextMinor.isNewerThan(v2Build), isTrue);

      expect(AppVersion.tryParse(''), isNull);
      expect(AppVersion.tryParse('latest'), isNull);
      expect(AppVersion.tryParse('1.2'), isNull);
    });

    test('GitHub リポジトリ表記と URL を owner/repo に正規化できる', () {
      expect(AppUpdateService.normalizeRepository('user/repo'), 'user/repo');
      expect(
        AppUpdateService.normalizeRepository(
            '  https://github.com/user/repo  '),
        'user/repo',
      );
      expect(
        AppUpdateService.normalizeRepository(
            'https://github.com/user/repo.git'),
        'user/repo',
      );
      expect(
        AppUpdateService.normalizeRepository(
          'https://github.com/user/repo/releases/latest',
        ),
        'user/repo',
      );
      expect(
        AppUpdateService.normalizeRepository('github.com/MyOrg/LanguageQuest'),
        'MyOrg/LanguageQuest',
      );

      expect(AppUpdateService.normalizeRepository(''), isNull);
      expect(AppUpdateService.normalizeRepository('only-owner'), isNull);
      expect(
        AppUpdateService.normalizeRepository('https://example.com/user/repo'),
        isNull,
      );
    });

    test('GitHub releases/latest JSON から LanguageQuest.apk を優先抽出する', () {
      final release = AppUpdateService.parseGitHubLatestRelease({
        'tag_name': 'v0.1.0-b3',
        'name': 'Release v0.1.0+3',
        'body': '修正内容',
        'html_url': 'https://github.com/u/r/releases/tag/v0.1.0-b3',
        'assets': [
          {
            'name': 'other.apk',
            'size': 1000,
            'browser_download_url': 'https://example.com/other.apk',
          },
          {
            'name': 'LanguageQuest.apk',
            'size': 53000000,
            'browser_download_url': 'https://example.com/LanguageQuest.apk',
          },
        ],
      });
      expect(release, isNotNull);
      expect(release!.version,
          const AppVersion(major: 0, minor: 1, patch: 0, buildNumber: 3));
      expect(release.apkFileName, 'LanguageQuest.apk');
      expect(release.apkUrl, 'https://example.com/LanguageQuest.apk');
      expect(release.apkSizeBytes, 53000000);
      expect(release.releaseNotes, '修正内容');

      // http:// の APK は拒否する
      expect(
        AppUpdateService.parseGitHubLatestRelease({
          'tag_name': 'v0.1.0+4',
          'assets': [
            {
              'name': 'LanguageQuest.apk',
              'browser_download_url': 'http://example.com/LanguageQuest.apk',
            },
          ],
        }),
        isNull,
      );

      // タグにビルド番号がなくタイトルに +4 がある場合はタイトルから補完する
      final supplemented = AppUpdateService.parseGitHubLatestRelease({
        'tag_name': 'v0.1.0',
        'name': 'Language Quest v0.1.0+4',
        'assets': [
          {
            'name': 'app-release.apk',
            'browser_download_url': 'https://example.com/app-release.apk',
          },
        ],
      });
      expect(supplemented!.version.buildNumber, 4);

      // 大文字 V 接頭辞と URL エンコードされた '+' (%2B) を含む URL を解析できる
      final encodedTagRelease = AppUpdateService.parseGitHubLatestRelease({
        'tag_name': 'V1.0.1+3',
        'name': 'Language Quest v1.0.1+3',
        'assets': [
          {
            'name': 'LanguageQuest.apk',
            'browser_download_url':
                'https://github.com/gussan95/language-quest/releases/download/v1.0.1%2B3/LanguageQuest.apk',
          },
        ],
      });
      expect(encodedTagRelease, isNotNull);
      expect(
        encodedTagRelease!.version,
        const AppVersion(major: 1, minor: 0, patch: 1, buildNumber: 3),
      );
      expect(
        encodedTagRelease.apkUrl,
        'https://github.com/gussan95/language-quest/releases/download/v1.0.1%2B3/LanguageQuest.apk',
      );
    });

    test('isUpdateAvailable は現在が同じまたはそれ以上のバージョンなら false を返す', () {
      final current = AppVersion.tryParse('1.0.1+3')!;
      expect(
        AppUpdateService.isUpdateAvailable(
          current: current,
          latest: AppVersion.tryParse('v1.0.1+3')!,
        ),
        isFalse,
      );
      expect(
        AppUpdateService.isUpdateAvailable(
          current: AppVersion.tryParse('1.0.2+4')!,
          latest: AppVersion.tryParse('v1.0.1+3')!,
        ),
        isFalse,
      );
      expect(
        AppUpdateService.isUpdateAvailable(
          current: AppVersion.tryParse('1.0.1+4')!,
          latest: AppVersion.tryParse('v1.0.1+3')!,
        ),
        isFalse,
      );
      expect(
        AppUpdateService.isUpdateAvailable(
          current: current,
          latest: AppVersion.tryParse('v1.0.1')!,
        ),
        isFalse,
      );
      expect(
        AppUpdateService.isUpdateAvailable(
          current: current,
          latest: AppVersion.tryParse('v1.0.0')!,
        ),
        isFalse,
      );
      expect(
        AppUpdateService.isUpdateAvailable(
          current: AppVersion.tryParse('1.2.0+9')!,
          latest: AppVersion.tryParse('v1.10.0+10')!,
        ),
        isTrue,
      );
    });
  });

  group('ホーム画面のアプリ内アップデート UI', () {
    Future<void> pumpHome(
      WidgetTester tester, {
      required AppUpdateService updateService,
    }) async {
      tester.view.physicalSize = const Size(390, 844);
      tester.view.devicePixelRatio = 1.0;
      addTearDown(tester.view.reset);

      final content = sampleContent(3);
      final service = await ProgressService.load(
        InMemoryProgressStore(),
        clock: FakeClock(DateTime.utc(2026, 12, 1, 12)).call,
        content: content,
      );

      await tester.pumpWidget(
        LanguageQuestApp(
          content: content,
          progressService: service,
          settingsService: StudySettingsService.inMemory(isMobile: true),
          random: Random(1),
          speech: fakeSpeech(),
          updateService: updateService,
        ),
      );
      await tester.pumpAndSettle();
    }

    testWidgets('非対応プラットフォームではアップデートボタンもバナーも表示されない', (tester) async {
      final updateService = FakeAppUpdateService(supported: false);
      await pumpHome(tester, updateService: updateService);

      expect(find.byKey(const Key('appUpdateButton')), findsNothing);
      expect(find.byKey(const Key('updateAvailableCard')), findsNothing);
      expect(updateService.checkCount, 0);
    });

    testWidgets('起動時自動チェックで新バージョンが見つかり、権限設定誘導後に再ダウンロードせず更新できる', (tester) async {
      const latestRelease = AppReleaseInfo(
        tagName: 'v0.1.0-b5',
        version: AppVersion(major: 0, minor: 1, patch: 0, buildNumber: 5),
        apkUrl: 'https://example.com/LanguageQuest.apk',
        apkFileName: 'LanguageQuest.apk',
        apkSizeBytes: 50 * 1024 * 1024,
        releaseNotes: '新機能を追加しました',
      );
      final updateService = FakeAppUpdateService(
        supported: true,
        repository: 'owner/language-quest',
        installOutcomes: const [
          ApkInstallOutcome.permissionRequired,
          ApkInstallOutcome.launched,
        ],
        onCheck: (repo, current) => UpdateCheckResult(
          status: UpdateCheckStatus.updateAvailable,
          currentVersion: current,
          latestRelease: latestRelease,
        ),
      );

      await pumpHome(tester, updateService: updateService);

      // 起動時自動チェックが1回走り、更新バナーが表示される
      expect(updateService.checkCount, 1);
      expect(find.byKey(const Key('updateAvailableCard')), findsOneWidget);
      expect(find.textContaining('v0.1.0+5'), findsOneWidget);

      // 「今すぐ更新」でダイアログが開き、自動でダウンロード→権限案内へ進む
      await tester.tap(find.byKey(const Key('bannerUpdateButton')));
      await tester.pumpAndSettle();

      expect(updateService.downloadCount, 1);
      expect(updateService.installCount, 1);
      expect(
          find.byKey(const Key('openInstallPermissionButton')), findsOneWidget);
      expect(find.byKey(const Key('retryInstallButton')), findsOneWidget);

      // 設定画面を開き、戻ってから「インストールを実行」すると再ダウンロードせず起動する
      await tester.tap(find.byKey(const Key('openInstallPermissionButton')));
      await tester.pumpAndSettle();
      expect(updateService.openedPermissionSettingsCount, 1);

      await tester.tap(find.byKey(const Key('retryInstallButton')));
      await tester.pumpAndSettle();
      expect(updateService.downloadCount, 1);
      expect(updateService.installCount, 2);
      expect(find.byKey(const Key('updateStatusText')), findsOneWidget);
    });

    testWidgets('ホームのアップデートボタンから GitHub URL を保存して最新確認・エラー表示ができる',
        (tester) async {
      final updateService = FakeAppUpdateService(
        supported: true,
        repository: '',
        onCheck: (repo, current) {
          if (repo == 'missing/repo') {
            return UpdateCheckResult(
              status: UpdateCheckStatus.notFound,
              currentVersion: current,
              errorMessage: 'リポジトリ「missing/repo」が見つかりません',
            );
          }
          return UpdateCheckResult(
            status: UpdateCheckStatus.upToDate,
            currentVersion: current,
          );
        },
      );

      await pumpHome(tester, updateService: updateService);

      // 未設定時は自動チェックでバナーを出さず、「アップデート」ボタンだけある
      expect(find.byKey(const Key('updateAvailableCard')), findsNothing);
      await tester.ensureVisible(find.byKey(const Key('appUpdateButton')));
      await tester.pumpAndSettle();
      await tester.tap(find.byKey(const Key('appUpdateButton')));
      await tester.pumpAndSettle();

      // URL 形式で入力して「保存して確認」すると owner/repo に正規化保存され、最新版が表示される
      await tester.enterText(
        find.byKey(const Key('updateRepoInput')),
        'https://github.com/myuser/language-quest.git',
      );
      await tester.tap(find.byKey(const Key('saveAndCheckUpdateButton')));
      await tester.pumpAndSettle();

      expect(updateService.repository, 'myuser/language-quest');
      expect(find.byKey(const Key('updateUpToDateText')), findsOneWidget);

      // 存在しないリポジトリを指定した場合はエラー表示になる
      await tester.enterText(
        find.byKey(const Key('updateRepoInput')),
        'missing/repo',
      );
      await tester.tap(find.byKey(const Key('saveAndCheckUpdateButton')));
      await tester.pumpAndSettle();
      expect(find.byKey(const Key('updateErrorText')), findsOneWidget);
    });

    testWidgets('フォアグラウンド復帰時に最新版へ更新済みなら更新バナーが消える', (tester) async {
      const latestRelease = AppReleaseInfo(
        tagName: 'v1.0.1+3',
        version: AppVersion(major: 1, minor: 0, patch: 1, buildNumber: 3),
        apkUrl: 'https://example.com/LanguageQuest.apk',
        apkFileName: 'LanguageQuest.apk',
      );
      final updateService = FakeAppUpdateService(
        supported: true,
        currentVersion:
            const AppVersion(major: 1, minor: 0, patch: 0, buildNumber: 2),
        repository: 'owner/language-quest',
        onCheck: (repo, current) {
          if (AppUpdateService.isUpdateAvailable(
            current: current,
            latest: latestRelease.version,
          )) {
            return UpdateCheckResult(
              status: UpdateCheckStatus.updateAvailable,
              currentVersion: current,
              latestRelease: latestRelease,
            );
          }
          return UpdateCheckResult(
            status: UpdateCheckStatus.upToDate,
            currentVersion: current,
            latestRelease: latestRelease,
          );
        },
      );

      await pumpHome(tester, updateService: updateService);
      expect(find.byKey(const Key('updateAvailableCard')), findsOneWidget);

      // バックグラウンドから復帰する前に本体バージョンが最新へ更新された想定
      updateService.currentVersion =
          const AppVersion(major: 1, minor: 0, patch: 1, buildNumber: 3);
      tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.paused);
      tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.resumed);
      await tester.pumpAndSettle();

      expect(updateService.checkCount, 2);
      expect(find.byKey(const Key('updateAvailableCard')), findsNothing);
    });

    testWidgets('フォアグラウンド復帰時に通信エラーでも現在バージョンが追いついていればバナーを消す',
        (tester) async {
      const latestRelease = AppReleaseInfo(
        tagName: 'v1.0.1+3',
        version: AppVersion(major: 1, minor: 0, patch: 1, buildNumber: 3),
        apkUrl: 'https://example.com/LanguageQuest.apk',
        apkFileName: 'LanguageQuest.apk',
      );
      var failNext = false;
      final updateService = FakeAppUpdateService(
        supported: true,
        currentVersion:
            const AppVersion(major: 1, minor: 0, patch: 0, buildNumber: 2),
        repository: 'owner/language-quest',
        onCheck: (repo, current) {
          if (failNext) {
            return UpdateCheckResult(
              status: UpdateCheckStatus.networkError,
              currentVersion: current,
              errorMessage: '通信エラー',
            );
          }
          return UpdateCheckResult(
            status: UpdateCheckStatus.updateAvailable,
            currentVersion: current,
            latestRelease: latestRelease,
          );
        },
      );

      await pumpHome(tester, updateService: updateService);
      expect(find.byKey(const Key('updateAvailableCard')), findsOneWidget);

      updateService.currentVersion =
          const AppVersion(major: 1, minor: 0, patch: 1, buildNumber: 3);
      failNext = true;
      tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.paused);
      tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.resumed);
      await tester.pumpAndSettle();

      expect(find.byKey(const Key('updateAvailableCard')), findsNothing);
    });

    testWidgets('アップデートダイアログを開くと最新再確認が走り、最新ならバナーも消えて最新表示になる',
        (tester) async {
      const latestRelease = AppReleaseInfo(
        tagName: 'v1.0.1+3',
        version: AppVersion(major: 1, minor: 0, patch: 1, buildNumber: 3),
        apkUrl: 'https://example.com/LanguageQuest.apk',
        apkFileName: 'LanguageQuest.apk',
      );
      final updateService = FakeAppUpdateService(
        supported: true,
        currentVersion:
            const AppVersion(major: 1, minor: 0, patch: 0, buildNumber: 2),
        repository: 'owner/language-quest',
        onCheck: (repo, current) {
          if (AppUpdateService.isUpdateAvailable(
            current: current,
            latest: latestRelease.version,
          )) {
            return UpdateCheckResult(
              status: UpdateCheckStatus.updateAvailable,
              currentVersion: current,
              latestRelease: latestRelease,
            );
          }
          return UpdateCheckResult(
            status: UpdateCheckStatus.upToDate,
            currentVersion: current,
            latestRelease: latestRelease,
          );
        },
      );

      await pumpHome(tester, updateService: updateService);
      expect(find.byKey(const Key('updateAvailableCard')), findsOneWidget);

      // ダイアログを開く前に最新版へ置き換わっていたケース
      updateService.currentVersion =
          const AppVersion(major: 1, minor: 0, patch: 1, buildNumber: 3);
      await tester.ensureVisible(find.byKey(const Key('appUpdateButton')));
      await tester.pumpAndSettle();
      await tester.tap(find.byKey(const Key('appUpdateButton')));
      await tester.pumpAndSettle();

      expect(find.byKey(const Key('updateUpToDateText')), findsOneWidget);
      await tester.tap(find.text('閉じる'));
      await tester.pumpAndSettle();
      expect(find.byKey(const Key('updateAvailableCard')), findsNothing);
    });
  });
}
