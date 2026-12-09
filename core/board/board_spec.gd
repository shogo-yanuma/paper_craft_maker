class_name BoardSpec
extends RefCounted
## 段ボール（板材）の仕様と、厚みによる寸法補正の計算。
##
## モデルの表面 = 段ボールの外側の面（仕上がり面）。板厚 t は内側に付く。
## φ = 曲げ角（平らなら 0、立方体の角なら 90°）。

var name: String = "Eフルート"
## 板厚（mm）
var thickness_mm: float = 1.5
## 中立面係数 K（0〜0.5）。曲げたとき長さが変わらない層の位置（内側から K×t）。
## 段ボールは内側が潰れるので 0.3〜0.45 程度。テストピースで校正する（M4）。
var k_factor: float = 0.4
## 坪量（1 m² あたりの重さ, g）。重さの見積もりに使う。実物を量って校正できる
var grammage_gsm: float = 450.0

## 小さな曲げ角では突き合わせより両側の均等補正の方が自然
const SYMMETRIC_BELOW := deg_to_rad(45.0)
## 鋭い角で t / sin φ が発散しないための下限
const MIN_SIN := 0.5


static func make(n: String, t: float, k := 0.4, gsm := 450.0) -> BoardSpec:
	var b := BoardSpec.new()
	b.name = n
	b.thickness_mm = t
	b.k_factor = k
	b.grammage_gsm = gsm
	return b


func duplicate_spec() -> BoardSpec:
	return make(name, thickness_mm, k_factor, grammage_gsm)


## 面積（mm²）→ 重さ（g）
func weight_g(area_mm2: float) -> float:
	return area_mm2 * 1e-6 * grammage_gsm


static func presets() -> Array[BoardSpec]:
	return [
		# 坪量は一般的な目安。実物を量って入力するのが確実
		make("Eフルート（1.5mm）", 1.5, 0.4, 450.0),
		make("Bフルート（3mm）", 3.0, 0.4, 600.0),
		make("Aフルート（5mm）", 5.0, 0.4, 700.0),
		make("厚紙（0.5mm）", 0.5, 0.4, 350.0),
		make("紙（厚み無視）", 0.0, 0.4, 80.0),
	]


## 折り辺の補正量（mm）。正 = 両側の面を近づける（型紙上で重なる）、負 = 離す。
## 板金の曲げ控除と同じ考え方（内側の曲げ半径 0）。
##   山折り: 型紙の線はモデルの外側寸法。外側の角は丸くなるので 2t·tan(φ/2) − φ·K·t だけ短くする
##   谷折り: モデル面が曲げの内側。中立面は φ·K·t 長いので、その分だけ離す
func fold_shift(dihedral: float, t := -1.0) -> float:
	if t < 0.0:
		t = thickness_mm
	var phi := absf(dihedral)
	if t <= 0.0 or phi <= 0.0:
		return 0.0
	if dihedral > 0.0:
		return 2.0 * t * tan(phi * 0.5) - phi * k_factor * t
	return -phi * k_factor * t


## テストピースの実測から K を逆算する（90° の山折り 2 本に挟まれた面の外寸で測る）。
##   型紙上の折り線の間隔 = nominal − δ_used、組み立て後の外寸 = 間隔 + δ_true
##   → δ_true = measured − nominal + δ_used、K = (2t·tan45° − δ_true) / (π/2 · t)
static func k_from_measurement(nominal: float, measured: float, t: float, k_used: float) -> float:
	if t <= 0.0:
		return k_used
	var used := make("", t, k_used).fold_shift(PI / 2)
	var actual := measured - nominal + used
	return clampf((2.0 * t - actual) / (PI / 2 * t), 0.0, 1.0)


## 切る辺（突き合わせ）の補正量（mm, 内側へ正）。Vector2(担当面, 相手の面)。
## 担当面 = のりしろが付く側。
##   山（凸）: 担当面を t / sin φ 短くして相手の板の内側の面で止める（相手は角まで）
##   谷（凹）: 担当面を t / sin φ 延ばして相手の板の下に潜り込ませる
##   φ < 45°: 両側を t·tan(φ/2) ずつ均等に（山は短く、谷は長く）
func cut_offsets(dihedral: float, t := -1.0) -> Vector2:
	if t < 0.0:
		t = thickness_mm
	var phi := absf(dihedral)
	if t <= 0.0 or phi <= 1e-6:
		return Vector2.ZERO
	var sgn := 1.0 if dihedral > 0.0 else -1.0
	if phi < SYMMETRIC_BELOW:
		var s := t * tan(phi * 0.5) * sgn
		return Vector2(s, s)
	return Vector2(sgn * t / maxf(sin(phi), MIN_SIN), 0.0)
