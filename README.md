# Cardboard Craft Maker

3D ポリゴンモデルを段ボール工作用の型紙に変換するツール（Godot 4.7 / GDScript）。
設計は [docs/DESIGN.md](docs/DESIGN.md) を参照。

## 現在の状態: M5

- OBJ 読み込み（多角形面・UV・負のインデックス対応）
- 前処理: 頂点統合 → 同一平面の面の統合 → 未使用頂点の除去
- 辺の分類: 山折り / 谷折り / 平ら / 境界 / 非多様体 / 向き不揃い
- **自動展開**: 貪欲な島成長法（曲げ角が小さく長い辺を優先して折る）、重なり検出でパーツ分割、
  急すぎる折り目（既定 120° 超）は切る
- **3D / 2D ビュー**: パーツごとに同じ色で表示、切る辺を 3D で強調、2D は切り取り線・山折り・谷折りを線種で区別
- **段ボール型紙（mm）**: 段ボールの種類・完成サイズ指定、板厚補正（突き合わせ・折り代）、
  のりしろ / 突き合わせ、貼り合わせ辺の番号、パーツ名、切る長さ・面積の集計（補正式は DESIGN.md 3.3）
- **印刷**: 実寸 PDF（A4/A3/B4/Letter、縦横）、用紙に収まらないパーツは重ね代と位置合わせマーク付きで分割、
  100mm の目盛り、段目（FLUTE）の向き、裏貼り（鏡像・山谷入れ替え）が既定、アプリ内の印刷プレビュー、SVG（1 枚）
- **校正**: 50mm 角の筒のテストピースを印刷 → 実測した外寸から中立面係数 K を計算して適用
- **留め穴**: のりしろと相手の面の重なる位置に、結束バンド用の穴（2 つ 1 組）
- **部位**: OBJ のオブジェクトごとに別パーツ（「Body-A」など）、部位ごとの重さの見積もり、印刷する部位の選択
- **編集**: 3D / 型紙で辺・パーツをクリックして選択（両方のビューで強調）、ダブルクリック / Space で
  切る⇔つなぐ、T でのりしろを反対側へ、Ctrl+Z / Ctrl+Y で元に戻す / やり直す
- **プロジェクト**: .pcm に保存（元のモデル・全設定・編集内容を含む）

## 使い方（印刷して作る）

1. OBJ を開き、段ボールの種類と完成サイズを決める（ロボットなどは Blender で部位ごとに別オブジェクトにしておく）
2. （初回）「テストピースを PDF で書き出す」→ 組み立てて W の面の外寸を測り、「K を計算して適用」
3. 必要なら辺をクリックして切る / つなぐを調整し、プロジェクトを保存（Ctrl+S）
4. 「印刷プレビュー」タブで確認し、「型紙を PDF で書き出す」
5. PDF は **実際のサイズ（100%）** で印刷し、目盛りが 100mm あるか定規で確認
6. 型紙を段ボールの **裏（内側）** に貼って切り出す。切り取り線は実線、折り線は破線/一点鎖線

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
$G --path . -- --open=res://samples/l_block.obj --board=1 --zoom-piece --screenshot=out.png
$G --path . -- --open=res://samples/house.obj --size=70 --preview --screenshot=out.png
$G --path . -- --open=res://samples/house.obj --export-pdf=house.pdf
```

## 構成

```
core/mesh/    PCMesh（多角形メッシュ）, 頂点統合, 同一平面統合, 前処理パイプライン
core/unfold/  自動展開（Unfolder）, 切る辺からの再構築, 手動編集（UnfoldEditor）, 重なり判定
core/board/   段ボール仕様と板厚補正の計算（BoardSpec）
core/pattern/ 型紙（Pattern）の生成: 厚み補正, のりしろ, 外周, 辺番号
core/layout/  パーツの向きそろえと簡易配置
core/print/   ページ割り付け（PrintLayout）, 描画（PageRenderer）, PDF / SVG 出力, テストピース
core/project/ プロジェクトファイル（.pcm）の読み書き
io/import/    OBJ 読み込み
ui/           メイン画面, 3D ビュー（オービットカメラ, メッシュ表示）, 2D 型紙ビュー, 印刷プレビュー
samples/      テスト用モデル（.gdignore で Godot のインポート対象外）
tests/        最小テストランナー（test_*.gd の test_* メソッドを実行）
```
