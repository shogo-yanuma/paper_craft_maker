# Cardboard Craft Maker

3D ポリゴンモデルを段ボール工作用の型紙に変換するツール（Godot 4.7 / GDScript）。
設計は [docs/DESIGN.md](docs/DESIGN.md) を参照。

## 現在の状態: M2

- OBJ 読み込み（多角形面・UV・負のインデックス対応）
- 前処理: 頂点統合 → 同一平面の面の統合 → 未使用頂点の除去
- 辺の分類: 山折り / 谷折り / 平ら / 境界 / 非多様体 / 向き不揃い
- **自動展開**: 貪欲な島成長法（曲げ角が小さく長い辺を優先して折る）、重なり検出でパーツ分割、
  急すぎる折り目（既定 120° 超）は切る
- **3D / 2D ビュー**: パーツごとに同じ色で表示、切る辺を 3D で強調、2D は切り取り線・山折り・谷折りを線種で区別

## 実行

Godot 4.7 で `project.godot` を開いて F5。

コマンドラインから（`G` は Godot の console 版実行ファイル）:

```sh
# 初回、またはクラス追加後（class_name のキャッシュ更新）
$G --headless --path . --import

# テスト
$G --headless --path . -s res://tests/run_tests.gd

# モデルを指定して起動 / スクリーンショットを撮って終了
$G --path . -- --open=res://samples/house.obj
$G --path . -- --open=res://samples/house.obj --screenshot=out.png
```

## 構成

```
core/mesh/    PCMesh（多角形メッシュ）, 頂点統合, 同一平面統合, 前処理パイプライン
core/unfold/  自動展開（Unfolder）, 展開結果（UnfoldState / PCIsland）, 重なり判定
io/import/    OBJ 読み込み
ui/           メイン画面, 3D ビュー（オービットカメラ, メッシュ表示）, 2D 展開図ビュー
samples/      テスト用モデル（.gdignore で Godot のインポート対象外）
tests/        最小テストランナー（test_*.gd の test_* メソッドを実行）
```
