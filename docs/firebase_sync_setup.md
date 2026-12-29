# Firebase クラウド同期セットアップガイド（Language Quest v1.4.0）

Language Quest は **ローカルファースト設計** のため、Firebase 未設定の状態でもすべての学習・復習・分析機能を端末内で利用できます。
PC（Web）と Android 間で自動同期を有効にする場合は、以下の手順を **ユーザーご自身のアカウント** で実施してください。

> [!IMPORTANT]
> **Spark プラン（無料枠）の維持**
> 決済情報の登録や Blaze（従量課金）プランへの変更は不要です。本アプリの同期設計は Spark プラン内で個人利用を月額 0 円で運用することを前提としています。

---

## 1. Firestore 無料枠（Spark プラン・2026年時点公式仕様）

- 読み込み: **50,000 回 / 日**
- 書き込み: **20,000 回 / 日**
- 削除: **20,000 回 / 日**
- 保存容量: **1 GiB**（メタデータ・インデックス含む）
- データ転送量: **10 GiB / 月**
- 無料データベース上限: プロジェクトあたり 1 基

---

## 2. Firebase プロジェクト作成

1. [Firebase Console](https://console.firebase.google.com/) を開き、新しいプロジェクトを作成します（例：`language-quest-sync`）。
2. プランは **Spark（無料）** のまま維持します。
3. **Authentication** →「始める」→ ログイン方法で **Google** を有効化します。
4. **Firestore Database** →「データベースの作成」→ 本番環境モードを選択します。
   - ロケーションは **`asia-northeast1`（東京）** を推奨します（日本からの低遅延アクセス）。

---

## 3. Android アプリの登録

- **Android パッケージ名（applicationId）**: `com.example.language_quest`（既存維持）
- **既存 APK 署名のフィンガープリント**（上書き更新を維持するため必須）:
  - **SHA-1**: `42:f5:c3:96:a5:15:fb:20:6b:45:db:fd:6b:6e:d5:16:a2:cc:88:38`
  - **SHA-256**: `c5:4b:09:41:0d:a7:c8:f3:44:d3:6e:46:1f:13:02:8f:f2:60:d1:46:f8:c6:51:9e:b6:68:f4:c0:ae:a2:80:df`
- ダウンロードした `google-services.json` は `android/app/google-services.json` へ配置します（`.gitignore` で Git 管理から除外済み）。

> [!NOTE]
> `android/app/build.gradle.kts` は `google-services.json` が存在する場合のみ `com.google.gms.google-services` プラグインを適用する条件付き構成になっています。

---

## 4. Web アプリの登録と承認済みドメイン

1. Firebase Console で Web アプリを追加し、クライアント設定値（`apiKey`, `appId`, `messagingSenderId`, `projectId`, `authDomain`）を控えます。
2. **Authentication → 設定 → 承認済みドメイン** に、実際の配信元ドメイン（例：`localhost`）が含まれていることを確認します。
   - 既存 Web 起動ポート `8080` / `8081` / `8090` はそのまま使用できます。

---

## 5. Firestore Security Rules / インデックスのデプロイ

Node.js / Firebase CLI を使用して本リポジトリ同梱のルールとインデックスを適用します。

```powershell
npm install -g firebase-tools
firebase login
firebase use <あなたのFirebaseプロジェクトID>
firebase deploy --only firestore:rules,firestore:indexes
```

静的ルールポリシーの事前検証は次のコマンドで実行できます：

```powershell
node tool/verify_firestore_rules.mjs
```

---

## 6. クライアント設定を渡してビルド / 実行

秘密鍵（サービスアカウント JSON や管理者トークン）は絶対にアプリや GitHub に含めないでください。
Firebase の公開クライアント設定は `--dart-define` で渡します。

### Web 実行例

```powershell
flutter run -d chrome --web-port 8080 `
  --dart-define=FIREBASE_API_KEY=... `
  --dart-define=FIREBASE_WEB_APP_ID=... `
  --dart-define=FIREBASE_MESSAGING_SENDER_ID=... `
  --dart-define=FIREBASE_PROJECT_ID=... `
  --dart-define=FIREBASE_AUTH_DOMAIN=<project-id>.firebaseapp.com
```

### Android APK ビルド例

```powershell
flutter build apk --release `
  --dart-define=FIREBASE_API_KEY=... `
  --dart-define=FIREBASE_ANDROID_APP_ID=... `
  --dart-define=FIREBASE_MESSAGING_SENDER_ID=... `
  --dart-define=FIREBASE_PROJECT_ID=... `
  --dart-define=FIREBASE_AUTH_DOMAIN=<project-id>.firebaseapp.com
```

---

## 7. 初回データ統合とバックアップ・復元手順

1. 初回ログイン時またはアカウント切替時は、自動で **「既存データの統合方法」** ダイアログが表示されます。
2. 統合を実行する前に、端末内データは既存 JSON 形式で自動バックアップ（`pre_restore_backup`）され、クラウド既存データも退避されます。
3. 推奨選択肢は **「安全に統合する（推奨）」** です。
   - 片方のみ存在する学習データはすべて保持されます。
   - 明確な前後関係がない競合や異なる学習途中セッションは推測で合成せず保留・退避されます。
4. 万が一元に戻したい場合は、ホーム画面の **「バックアップ / 復元」** から JSON ファイルを復元してください。

---

## 8. クラウド同期のデータ構造と容量試算（参考値）

教材データ（550語・1,617形態・2,061固定問題）は Firestore へ保存せず、学習進捗のみをチャンク分割保存します。

- `users/{uid}/meta/profile` — メタ情報・リビジョン・レベル解放・除外・直近履歴
- `users/{uid}/chunks/f_00..f_63` — 形態別 SRS（64チャンク分割）
- `users/{uid}/chunks/w_00..w_31` — 親単語 SRS（32チャンク分割）
- `users/{uid}/chunks/q_00..q_31` — 問題履歴・文章記録（32チャンク分割）
- `users/{uid}/learningSessions/{sessionId}` — 学習途中セッション
- `users/{uid}/syncOperations/{operationId}` — 冪等性管理ログ（更新不可）
- `users/{uid}/dailyStats/{YYYY-MM-DD}` — 学習分析の日別集計
- `users/{uid}/eventBuckets/{bucketId}` — 学習イベント分割保存

---

## 9. 注意事項・制限

- サービスアカウント秘密鍵（`*adminsdk*.json` / `service-account*.json`）・`google-services.json`・`lib/firebase_options.dart` は `.gitignore` で除外されています。
- Android バックグラウンド中は OS の省電力制限により即時同期されない場合があります（次回起動・復帰時に差分同期します）。
- 無料枠上限エラー（`resource-exhausted`）が発生した場合は同期を自動一時停止し、端末内で学習を継続できます。
