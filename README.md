# Language Quest

日本語の文や単語からスペイン語を思い出し、段階的に長期記憶へ定着させる間隔反復（SRS）型のスペイン語学習アプリです。
外部 API やクラウド同期に依存しない完全オフライン採点・ローカル保存に対応しており、Web ブラウザおよび Android（APK）で動作します。

## セットアップ

このリポジトリには `android/` および `web/` プラットフォーム構成が含まれています。Flutter をインストールした PC で、プロジェクトルートにて依存関係を取得してください。

```bash
flutter pub get
```

プラットフォームファイルを再生成する必要がある場合のみ、次を実行します（既存の `lib/`・`test/`・`pubspec.yaml` は上書きされません）。

```bash
flutter create --platforms=android,web --project-name language_quest .
```

## テスト・解析

```bash
dart format lib test
dart analyze lib test
flutter test
```

Windows では `run-checks.bat` を実行すると、`dart format`・`flutter analyze`・`flutter test` をまとめて実行し、結果を `check-log.txt` に保存します。

## 起動とビルド

### ブラウザで試す（Web）

```bash
flutter run -d chrome --web-port 8080
```

Chrome 以外のブラウザで開く場合は `flutter run -d web-server --web-port 8081` を実行し、表示された URL（`http://localhost:8081`）を開きます。

- 学習データはブラウザの `localStorage` に保存され、タブを閉じても残ります。起動スクリプトごとにポート番号（`start-web.bat` は `8080`、`start-web-server.bat` は `8081`、`LanguageQuest.vbs` は `8090`）が異なるため、別の起動方法や端末間でデータを移したい場合はホーム画面の「バックアップ / 復元」から JSON ファイルで移行してください。
- Windows では `start-web.bat` / `start-web-server.bat` から起動できます。また、`prepare-apps.bat` でリリース版を `build/web/` にビルドしたうえで `LanguageQuest.vbs` からローカル配信・起動できます（停止するときは `stop-web-server.bat` を実行してください）。
- スマートフォン縦向き表示を想定しているため、PC ブラウザでは DevTools のデバイス表示（`Ctrl+Shift+M`）を使うと実機に近い見た目で確認できます。

### Android で動かす・APK を作る

Android 実機（USB デバッグ有効）またはエミュレーターを接続して：

```bash
flutter run
```

リリース APK を作成する場合：

```bash
flutter build apk --release
# ビルド出力: build/app/outputs/flutter-apk/app-release.apk
# 配布用コピー: LanguageQuest.apk
```

Windows では `accept-android-licenses.bat`（初回ライセンス同意）や `build-android.bat`（APK ビルドと `LanguageQuest.apk` へのコピー）も利用できます。`applicationId` と署名設定を維持しているため、既存アプリへの上書きインストールで学習データを引き継げます。

## 主な機能

- **名詞問題の定冠詞付き統一（v1.3.2）**:
  - 学習モード（意味/スペル確認・双方向4択・活用カード・最終入力テスト）、定着モード、長期記憶チャレンジの単語問題、クイック復習、文字選択式、単語詳細画面において、通常名詞（単数・複数・`el agua` / `las vacaciones` 等の例外）を適切な定冠詞付き回答形式へ統一しました。入力式では定冠詞を必須とし、冠詞欠落・冠詞誤りと名詞本体の誤りを区別して判定・解説します。文章問題では文脈に応じた定冠詞・不定冠詞・無冠詞の使い分けを維持し、既存ID・形態ID・総形態数（1,617形態）は不変です。
- **同一原形の連続出題防止（v1.3.1）**:
  - 形態別 SRS の独立した記憶管理を維持しつつ、学習モード・定着モード・長期記憶チャレンジ・クイック復習のすべてにおいて、他に出題可能な親単語（`itemId`）が存在する場合は直前と同じ親単語（動詞の別活用形・名詞の単複・形容詞の性数変化を含む）を一時的に除外して次の問題を選びます。文章問題では冠詞・前置詞・接続詞等の付随語を除いた主要学習対象の重複が少ない文を優先します。残り1語のみになった場合は連続出題を許容し、待機や期限改変は行いません。
- **学習モードと定着モードの分離**:
  - **学習モード（v1.3.0：SRSベース並行学習）**: 未学習単語を 1 回 5 語ずつ（残り 5 語未満はすべて）並行して学習します。各単語内では意味・発音・つづり確認カード（段階 1）→ 双方向 4 択（段階 2・3）→ 例文/活用カード（段階 4）→ 活用/変化/穴埋め確認（段階 5・個別分散）→ 必須の入力式確認（段階 6）の順序を維持しつつ、単語間では学習モード専用の一時記憶状態と重み付きランダム抽選で出題順を変化させます。不正解時も強制やり直しはせず、正解・文法解説を表示して未完了のまま後ほど再出題します。完了単語は定着モードの「初回復習待ち」へ登録され、正式な形態別 SRS は定着モード初回回答まで開始しません。途中中断（旧線形 `schedulingVersion == 1` データ含む）からの安全な再開や経過時間の反映にも対応しています。
  - **スマホ向けコンパクト UI（v1.3.0）**: ボタン内テキストの 1 行表示（横幅不足時は自動縮小）、「覚えてる」「出題しない」の横並び配置（均等幅・高さ 48dp 以上）、回答結果・文法解説・活用形一覧の余白と重複削減、下部固定操作領域、回答確定後の不要なソフトキーボード自動クローズを共通化しています。
  - **定着モード**: 学習完了済み単語を 15 段階 SRS で長期記憶へ定着させます。冠詞ミス優先 → 復習期限到達 → 初回復習待ちの優先順で、確定時点の現在時刻を再判定しながら動的に出題します（未学習・学習途中の単語は出題しません）。出題対象がなくなると「全ての復習単語を終えました！」の完了画面を表示します。
- **動詞の活用形・名詞/形容詞などの変化学習と形態別SRS（v1.2.0）**:
  - 中南米スペイン語（`yo / tú / él・ella・usted / nosotros・nosotras / ellos・ellas・ustedes`、原則 `vosotros` 除外）を基準に、規則動詞（`-ar / -er / -ir` 共通ルール）・不規則/語幹変化/再帰動詞・`gustar` 型・`haber`（`hay`）の現在形を学習・出題します。
  - 名詞（性別・定冠詞/不定冠詞・単数/複数・`el agua` や `las vacaciones` 等の例外）、形容詞（性数4形 / 男女共通2形）、所有形容詞・指示詞などの変化にも対応しています。不変化語には不要な変化形を生成しません。
  - **形態別SRS**: 親単語（`LearningItem`）配下の各形態（`<itemId>::<formTag>`）ごとに独立した 15 段階 SRS を保持します。`tengo` の誤答が `tienes` に影響しないため、苦手な形態を重点的に復習できます。単語一覧は親単語 550 語単位を維持し、各行のタップで形態別詳細シートを表示します。
- **15 段階 SRS・文字選択式・長期記憶チャレンジ**:
  - 初回復習待ちでの初回回答は正誤にかかわらず **段階 1（15秒）** から開始します。
  - **短期定着（段階 1〜4：15秒 → 30秒 → 1分 → 3分）**: 単語 4 択（入力設定時は入力式）。
  - **中期定着（段階 5〜8：10分 → 30分 → 1時間 → 3時間）**: 段階 5・7 は **文字選択式**（1 文字ずつ 4 択・`n`/`ñ` とアクセント記号を厳密判定）、段階 6・8 は文章選択式（回答必須の全形態が段階 5 以上で解放）。
  - **長期記憶チャレンジ（段階 9〜15：8時間 → 1日 → 3日 → 7日 → 14日 → 30日 → 90日）**: ホーム画面上で通常の定着モードから分離した専用カテゴリとして提供。回答必須の全形態が段階 9 以上（または「覚えてる」）の固定文章・ルールベース生成文章を**入力式強制**で出題します（段階 8 以下へ降格した形態は通常定着モードへ戻ります）。
  - 誤答時は段階を 1 つだけ下げて **15 秒後** に再出題します。文章問題では誤答した形態のみ降格し、同じ形態が複数回登場しても 1 回に集約（不正解優先）して更新します。
- **特殊文字入力対応・出題多様化・文法解説**:
  - キーボード入力では `á→a / é→e / í→i / ó→o / ú→u / ü→u / ñ→n` の省略のみを正解扱いとして正式スペルを案内し、別アクセント（例：`enseño` に対する `enseñó`）は不正解とします。`á / é / í / ó / ú / ü / ñ` のコンパクト入力補助バーも備えています。
  - 出題履歴とルールベース文章テンプレート（`tpl_` 接頭辞・AI/外部API不使用）を組み合わせ、直近問題・パターン重複を避けて多様な文脈で復習できます。
  - 回答後（不正解時・特殊文字省略時）に、原形・意味・誤答理由（人称/単複/性/冠詞/スペル等）・活用形/変化形一覧を表示します（判別不能な誤答は推測せず基本情報のみ）。
- **習熟度％の廃止とレベル解放**:
  - 個々の単語の習熟度％表示・判定を廃止し、SRS 定着段階（1〜15）へ一本化しました。
  - 単語難易度 Lv.1〜Lv.5 とプレイヤーレベル解放条件（当該レベルの親単語 80% 以上が段階 10・1 日以上、かつ固定文章 80% 以上習得）は維持されています。
- **オフライン採点・データ保護・バックアップ**:
  - 旧保存データ（v1〜v5）および旧バックアップは、復習期限・学習済み状態を失わず冪等に v6（形態別SRS）へ自動移行され、既存の学習済み単語に再学習を強制しません。

## 構成

```text
assets/data/
  items.json                     学習対象（550語・品詞・難易度 Lv.1〜3・語形・名詞の性/冠詞）
  questions.json                 例文/単語問題（2,061問・文章レベル 1〜4・対象単語・許容別解）
tool/
  build_content.py               問題データの生成スクリプト（--dry-run / --apply 対応）
  content/                       レベル別語彙定義・日常会話例文モジュール（items_lv*.py / sentences_lv*.py）
lib/
  main.dart                      起動処理（問題データと保存データの読み込み）
  app.dart                       MaterialApp・SpeechScope 設定
  models/                        記憶状態（WordLearningStatus・srsStarted）・学習途中状態・v5進捗・バックアップ・活用データモデル・選択式・設定
  backup/                        JSON ファイルでのバックアップ保存・読み込み（Web / Android SAF）
  data/
    content_repository.dart      問題データの読み込みと整合性チェック
    progress_store.dart          ローカル保存（shared_preferences）
    study_settings_store.dart    解答方式等の設定保存（進捗データと分離管理）
    platform_info*.dart          実行環境判定（モバイル／デスクトップ・Web）
    word_question_generator.dart 自動生成単語・活用・変化問題 ID の識別と基本形生成
  logic/
    srs_rules.dart               15段階SRS・誤答時15秒再出題・長期定着入力強制ルール
    morphology_engine.dart       動詞活用（規則/不規則/再帰/gustar型/haber）・名詞/形容詞/決定詞変化エンジン
    learn_session.dart           学習モードの単語選定（5語）・多角ステップ進行・途中保存制御
    answer_checker.dart          入力文のオフライン判定（単語ごと・活用・冠詞の性・文全体）
    distractor_generator.dart    SRS定着段階・品詞・活用形に基づく誤答候補生成
    choice_question_builder.dart 既存問題および活用/変化問題からの選択式問題構築
    choice_evaluator.dart        選択式回答の採点・語ごとの判定と誤答位置表示
    session_builder.dart         定着モードの優先順位・動的出題選択・ホーム集計
    sentence_selector.dart       段階5以上の文章問題解放判定と例文選択ロジック
    level_rules.dart             プレイヤーレベルによる出題制限と80%解放条件
    review_level.dart            定着段階（1〜15）・復習間隔（秒/分/時間/日）・状態サマリー表示
    noun_highlighter.dart        名詞と直前冠詞の性による色分け（表示専用）
    progress_service.dart        学習・定着の採点反映・状態更新・マイグレーション・即時保存
    study_session.dart           定着セッションの進行（固定・動的再判定・自己修正・確定処理）
  speech/
    speech_config.dart           中南米スペイン語優先の音声・認識ロケールと速度設定
    speech_engine.dart           音声読み上げ・音声認識エンジンの抽象インターフェース
    speech_services.dart         アプリ全体で共有する音声機能（SpeechScope）
    tts_controller.dart          読み上げ管理（排他制御・連打防止・停止）
    recognition_controller.dart  音声入力の状態管理（許可・録音中・完了・失敗・言語切替）
    speech_platform.dart         プラットフォーム別音声エンジンの条件付き export
    speech_platform_web.dart     Web Speech API 実装（dart:js_interop）
    speech_platform_native.dart  Android 実装（flutter_tts / speech_to_text）
    speech_platform_stub.dart    非対応プラットフォーム向けスタブ
    speech_native_mapping.dart   Android 音声・エラーコードのマッピング
  screens/
    home_screen.dart             ホーム画面（学習モード・定着モード分離・レベル進捗・回答方式・バックアップ）
    learn_screen.dart            学習モード画面（カード・4択・活用表・穴埋め・必須入力・連続学習）
    study_screen.dart            定着モード画面（段階9+入力強制・選択/入力切替・音声入出力・判定修正）
    result_screen.dart           復習完了／結果画面（「全ての復習単語を終えました！」・段階変化一覧）
    word_list_screen.dart        単語一覧画面（学習状態・段階1〜15・短期/中期/長期・覚えてる/出題しない）
  widgets/
    choice_study_panel.dart      片手操作向け選択式クイズUI（単語4択・文章組み立て・冠詞選択）
    gender_text.dart             名詞の性・冠詞の色分け表示ウィジェット
    speech_widgets.dart          読み上げ・マイクボタン・音声入力案内 UI
test/                            自動テスト（学習モード・活用・15段階SRS・定着モード・データ保護）
```

## 音声機能

- **読み上げ（スピーカーアイコン）**: 正解例・別解・単語・活用形をスペイン語の音声で読み上げます（日本語の問題文や解説は読み上げません）。音声は中南米スペイン語（`es-419` → `es-MX` → `es-US` → `es-CO` → `es-AR` → その他中南米 → `es-ES` 等）を優先して選択します（`lib/speech/speech_config.dart` で変更可能）。
- **音声入力（マイクボタン）**: 中南米スペイン語優先（`es-419` → `es-MX` → `es-US` → `es-ES` の自動フォールバック）で音声入力します。認識結果は入力欄に入るだけで、確認・修正してから「解答を確認」を押すと手入力と同じ判定で採点します。
- **動作環境と制約**:
  - Web 版は `dart:js_interop` 経由で Web Speech API を利用します。音声入力は Chrome・Edge・Safari で利用でき（Firefox は非対応）、`https://` または `http://localhost` でのみ動作します。
  - Android 版は `flutter_tts` と `speech_to_text` を利用します（マイク権限 `RECORD_AUDIO` を使用）。
  - 読み上げ・認識に利用できる音声と言語パックは端末・ブラウザによって異なります。発音の良し悪しの採点は行いません。

## 問題の追加

`tool/build_content.py` の `ITEMS`（学習対象）・`NOUNS`（名詞の性・冠詞）・`SENTENCES`（例文）を編集して、次の手順で JSON を生成します。

```bash
python tool/build_content.py --dry-run   # 既存問題への影響を確認
python tool/build_content.py --apply     # 変更を反映（assets/data/ に出力）
```

例文に含まれる学習対象と語形は正解文から自動で抽出され、各学習対象は自分の難易度以下で出題できる例文が 5 つ以上ないとエラーで知らせます。

## クラウド同期・学習分析（v1.4.0）

- **クラウド同期（任意・Spark プラン対応）**:
  - ローカルファースト設計を維持しており、Firebase 未設定・未ログインでもすべての学習・復習・分析機能を端末内で利用できます。
  - Firebase プロジェクト（Authentication Google ログイン・Cloud Firestore `asia-northeast1`）の設定手順・Security Rules デプロイ・初回統合・バックアップ復元手順は [docs/firebase_sync_setup.md](docs/firebase_sync_setup.md) を参照してください。
  - 既存 Android `applicationId`（`com.example.language_quest`）・APK 署名・Web 起動ポート（`8080` / `8081` / `8090`）はそのまま維持されます。
- **学習分析**:
  - ホーム画面の「学習分析」ボタンから、**概要 / 記憶定着 / 苦手分析 / 学習履歴** の 4 タブで学習状況・15段階分布・復習間隔別正答率（回答前段階・期限前/後分離）・品詞/文法誤答分類・初見文章正答率・学習モード効果を確認できます。
  - 分析専用データの CSV / JSON エクスポート（既存バックアップ JSON とは別形式）に対応しています。
