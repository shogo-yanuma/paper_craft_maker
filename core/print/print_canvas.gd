class_name PrintCanvas
extends RefCounted
## ページ描画の出力先（PDF / SVG / 画面プレビュー）の共通インターフェース。
## 座標は mm、ページ左下が原点、y 上向き。クリップは呼び出し側（PageRenderer）で済ませてある。

## Helvetica の文字幅（1/1000 em）。PDF の標準フォントに合わせて文字列の幅を見積もる。
const HELVETICA := {
	" ": 278, "!": 278, "%": 889, "(": 333, ")": 333, "+": 584, ",": 278, "-": 333, ".": 278, "/": 278,
	":": 278, "=": 584, "_": 556, "|": 260, "<": 584, ">": 584, "x": 500,
	"A": 667, "B": 667, "C": 722, "D": 722, "E": 667, "F": 611, "G": 778, "H": 722, "I": 278, "J": 500,
	"K": 667, "L": 556, "M": 833, "N": 722, "O": 778, "P": 667, "Q": 778, "R": 722, "S": 667, "T": 611,
	"U": 722, "V": 667, "W": 944, "X": 667, "Y": 667, "Z": 611,
	"a": 556, "b": 556, "c": 500, "d": 556, "e": 556, "f": 278, "g": 556, "h": 556, "i": 222, "j": 222,
	"k": 500, "l": 222, "m": 833, "n": 556, "o": 556, "p": 556, "q": 556, "r": 333, "s": 500, "t": 278,
	"u": 556, "v": 500, "w": 722, "y": 500, "z": 500,
}


func begin_page(_size_mm: Vector2) -> void:
	pass


func end_page() -> void:
	pass


## 線（closed なら閉じる）。dash は mm 単位の [線, 間, …]、空なら実線。
func stroke(_pts: PackedVector2Array, _closed: bool, _color: Color, _width: float, _dash := PackedFloat32Array()) -> void:
	pass


func fill(_pts: PackedVector2Array, _color: Color) -> void:
	pass


## 文字。pos はベースラインの左端、angle はラジアン（反時計回り）。
func text(_pos: Vector2, _angle: float, _size: float, _text: String, _color: Color) -> void:
	pass


static func text_width(t: String, size: float) -> float:
	var w := 0
	for ch in t:
		w += HELVETICA.get(ch, 556)
	return w * size / 1000.0


## 中心が pos に来る文字のベースライン左端
static func centered_origin(pos: Vector2, angle: float, size: float, t: String) -> Vector2:
	var local := Vector2(-text_width(t, size) * 0.5, -size * 0.35)
	return pos + local.rotated(angle)
