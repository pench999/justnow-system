# 複数Uの4分割表示の修正

v1.4.0で2U以上の機器を `f1` / `f2` / `r1` / `r2` に登録すると、
同じ機器のセルが各Uに重複して作られ、ラック図の列がずれる不具合を修正しました。
原因はセル結合の残り行数をU番号入りの位置名で管理していたことです。
残り行数を4つの列ごとに管理し、複数Uを1つのセルで表示します。

DB構造・登録データの変更やマイグレーションは不要です。
既存のv1.4.0タグは付け替えていません。修正はmainに含まれます。

## v1.4.0環境への適用

以下は既存のv1.4.0環境に、2つの描画プラグインと確認スクリプトだけを取得する手順です。
root等、ソースとDockerにアクセスできるユーザーで、プロジェクトディレクトリから実行します。
独自のラック描画変更がある場合は上書きせず差分を統合してください。

```bash
set -e
git diff --exit-code -- lib/yabitz/plugin/rack_standard.rb lib/yabitz/plugin/rack_fairway.rb
git fetch origin main
git show origin/main:lib/yabitz/plugin/rack_standard.rb > lib/yabitz/plugin/rack_standard.rb
git show origin/main:lib/yabitz/plugin/rack_fairway.rb > lib/yabitz/plugin/rack_fairway.rb
mkdir -p scripts/tests
git show origin/main:scripts/tests/rack_multi_unit_render_test.rb > scripts/tests/rack_multi_unit_render_test.rb
docker-compose build app
docker-compose up -d app web
docker-compose exec -T app bundle exec ruby scripts/tests/rack_multi_unit_render_test.rb
```

Compose V2環境では `docker-compose` を `docker compose` に置き換えます。
再ビルド後のコンテナ切替時に短時間の停止があります。
上記は意図的に2つの追跡ファイルを修正するため、適用後の `git status` には差分が残ります。

## 検証

実際の描画テンプレートで196ケースを確認します。DBへの接続・書き込みは行いません。

- 標準42U、標準36U、標準47U、福岡47U。
- 1・2・3・4・6Uの全体、前後2分割、4分割の全区画。
- 異なる高さの隣接機器、同じ列で接した機器、全体占有と分割機器の混在。
- ラック上下端、親子表示、モバイル向けリンク。
- 機器ごとの描画が1回だけであること、rowspanが高さと一致すること。
- 全Uの行が「U番号＋4区画」の5列に収まり、占有位置が登録内容と一致すること。

修正前のコードでは4分割の2Uケースで列数超過を検出して失敗し、修正後は全ケースを通過します。
