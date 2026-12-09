class_name PrintSettings
extends RefCounted
## 印刷（型紙出力）の設定。単位 mm。

enum Side {
	BACK,   ## 段ボールの裏（内側）に貼る: 鏡像で印刷し、山折り⇔谷折りを入れ替える（文字が完成品の表に出ない）
	FRONT,  ## 段ボールの表（外側）に貼る: そのまま印刷
}

const PAPERS := {
	"A4": Vector2(210, 297),
	"A3": Vector2(297, 420),
	"B4": Vector2(257, 364),
	"Letter": Vector2(215.9, 279.4),
}

var paper_name: String = "A4"
var landscape: bool = false
## プリンタが印刷できない余白
var margin_mm: float = 10.0
## 複数ページに分けるときの重ね代
var overlap_mm: float = 15.0
## パーツ同士の間隔
var gap_mm: float = 6.0
var side: int = Side.BACK
## false でモノクロ（線種だけで区別）
var color: bool = true
var cut_width_mm: float = 0.35
var fold_width_mm: float = 0.25
## ページ上部の見出し、下部の目盛り・凡例の帯
var header_mm: float = 8.0
var footer_mm: float = 16.0
## 組み立て順のページを付ける
var assembly_page: bool = true
## 板の配置図のページを付ける
var board_overview: bool = true
## 印刷しない部位（部位インデックス → true）
var excluded_groups: Dictionary = {}


func page_size() -> Vector2:
	var s: Vector2 = PAPERS.get(paper_name, PAPERS["A4"])
	return Vector2(s.y, s.x) if landscape else s


## パーツを置ける範囲（ページ座標、左下原点、y 上向き）
func content_rect() -> Rect2:
	var p := page_size()
	return Rect2(margin_mm, margin_mm + footer_mm,
		p.x - 2.0 * margin_mm, p.y - 2.0 * margin_mm - header_mm - footer_mm)


func mirrored() -> bool:
	return side == Side.BACK
