class_name Pattern
extends RefCounted
## 型紙（出力用の 2D 図形）。単位 mm、y 上向き、外側（仕上がり面）から見た図。
## UnfoldState（どこで切るか）から PatternBuilder が作る。印刷・SVG 出力はこれを使う。

enum FoldKind { MOUNTAIN, VALLEY }


class Fold:
	extends RefCounted
	var a: Vector2
	var b: Vector2
	var kind: int = FoldKind.MOUNTAIN
	## 曲げ角（度）
	var angle_deg: float = 0.0
	## のりしろの付け根の折り線か
	var is_tab: bool = false


class TextLabel:
	extends RefCounted
	var pos: Vector2
	## 文字の向き（ラジアン, y 上向き座標）。常に読める向き（-90°〜90°）
	var angle: float = 0.0
	var text: String = ""
	var size_mm: float = 4.0
	## true = パーツ名（大きく表示）
	var is_piece_name: bool = false
	## true = パーツの向きに関わらず常に水平
	var keep_horizontal: bool = false


class Piece:
	extends RefCounted
	var id: int = 0
	var name: String = ""
	var island_id: int = 0
	## 部位（PCMesh.groups のインデックス）
	var group: int = 0
	## 部位の中で何枚目か（0 始まり）
	var index_in_group: int = 0
	## パーツの根の面（最大の面）。板への配置を保存するときの目印
	var root_face: int = -1
	## face_id → 厚み補正後の面の多角形
	var faces: Dictionary = {}
	## 切り取り線（外周）。通常 1 つ
	var outlines: Array[PackedVector2Array] = []
	## 内側の穴（これも切り取り線）
	var holes: Array[PackedVector2Array] = []
	## パーツ内部の切り込み（2 点の線分）
	var slits: Array[PackedVector2Array] = []
	var folds: Array[Fold] = []
	var tabs: Array[PackedVector2Array] = []
	## tabs[i] が付いている辺
	var tab_edges: PackedInt32Array = PackedInt32Array()
	## 留め穴の中心（直径は settings.hole_diameter_mm）
	var holes_tie: PackedVector2Array = PackedVector2Array()
	var labels: Array[TextLabel] = []
	## ローカル → シート座標（mm）
	var transform: Transform2D = Transform2D.IDENTITY
	## 推奨する段目（フルート）の向き（ローカル座標の角度）。折り線と平行にすると筋がきれいに入る
	var flute_angle: float = 0.0
	var has_flute: bool = true

	func local_points() -> PackedVector2Array:
		var pts := PackedVector2Array()
		for o in outlines:
			pts.append_array(o)
		return pts

	func local_bounds() -> Rect2:
		return LayoutUtil.bounds(local_points())

	func sheet_bounds() -> Rect2:
		return LayoutUtil.bounds(transform * local_points())

	## すべての図形に変換を焼き込む
	func bake(xf: Transform2D) -> void:
		for f in faces:
			faces[f] = xf * (faces[f] as PackedVector2Array)
		for i in outlines.size():
			outlines[i] = xf * outlines[i]
		for i in holes.size():
			holes[i] = xf * holes[i]
		for i in slits.size():
			slits[i] = xf * slits[i]
		for i in tabs.size():
			tabs[i] = xf * tabs[i]
		holes_tie = xf * holes_tie
		for fd in folds:
			fd.a = xf * fd.a
			fd.b = xf * fd.b
		var rot := xf.get_rotation()
		flute_angle += rot
		for lb in labels:
			lb.pos = xf * lb.pos
			# パーツ名は常に水平、辺番号は辺に沿って回す
			lb.angle = 0.0 if lb.is_piece_name or lb.keep_horizontal else Pattern.upright(lb.angle + rot)

	func cut_length(hole_diameter := 0.0) -> float:
		var total := PI * hole_diameter * holes_tie.size()
		for o in outlines:
			total += Pattern.perimeter(o)
		for h in holes:
			total += Pattern.perimeter(h)
		for s in slits:
			total += s[0].distance_to(s[1])
		return total

	## 板への配置の目印: 根の面の重心と、その最初の辺の向き（ローカル座標）。
	## 板厚などを変えてパーツの向きそろえが変わっても、手で置いた位置・向きを再現するのに使う
	func anchor() -> Transform2D:
		var poly: PackedVector2Array = faces.get(root_face, PackedVector2Array())
		if poly.size() < 2:
			return Transform2D(0.0, local_bounds().get_center())
		return Transform2D((poly[1] - poly[0]).angle(), Poly2D.centroid(poly))

	func area() -> float:
		var a := 0.0
		for o in outlines:
			a += absf(OverlapChecker.signed_area(o))
		for h in holes:
			a -= absf(OverlapChecker.signed_area(h))
		return a


var settings: PatternSettings
## 元のメッシュ（辺の選択表示に使う）
var mesh: PCMesh
## 部位の名前（メッシュの groups の写し）
var part_names: PackedStringArray = PackedStringArray()
## モデル単位 → mm
var scale: float = 1.0
var pieces: Array[Piece] = []
## 統計・警告
var dropped_tabs: int = 0
## 切る辺 → のりしろを付けた面（担当面）
var joint_owner: Dictionary = {}
## 留め穴の組数（1 組 = のりしろ側 2 穴 + 相手側 2 穴）
var tie_pairs: int = 0
var tab_count: int = 0
var edge_label_count: int = 0
## 切る辺（接合部）→ 型紙に書いた辺番号
var edge_numbers: Dictionary = {}


func sheet_bounds() -> Rect2:
	var r := Rect2()
	for i in pieces.size():
		var b := pieces[i].sheet_bounds()
		r = b if i == 0 else r.merge(b)
	return r


func total_cut_length() -> float:
	var t := 0.0
	for p in pieces:
		t += p.cut_length(settings.hole_diameter_mm if settings != null else 0.0)
	return t


func total_area() -> float:
	var a := 0.0
	for p in pieces:
		a += p.area()
	return a


static func perimeter(poly: PackedVector2Array) -> float:
	var s := 0.0
	for i in poly.size():
		s += poly[i].distance_to(poly[(i + 1) % poly.size()])
	return s


## 文字が逆さまにならない角度（-90°〜90°）に正規化する。
static func upright(angle: float) -> float:
	var a := wrapf(angle, -PI, PI)
	if a > PI / 2 + 1e-6:
		a -= PI
	elif a <= -PI / 2 + 1e-6:
		a += PI
	return a


## 部位ごとの集計 [{name, pieces, area_mm2, weight_g}]（部位の順）
func part_summary() -> Array[Dictionary]:
	var names := PackedStringArray()
	if not pieces.is_empty() and settings != null:
		names = part_names
	var out: Array[Dictionary] = []
	for gi in names.size():
		out.append({"name": names[gi], "pieces": 0, "area_mm2": 0.0, "weight_g": 0.0})
	for p in pieces:
		if p.group >= out.size():
			continue
		var d: Dictionary = out[p.group]
		d.pieces += 1
		d.area_mm2 += p.area()
		d.weight_g += settings.board.weight_g(p.area())
	return out


func total_weight_g() -> float:
	return settings.board.weight_g(total_area()) if settings != null else 0.0


## 印刷に使える ASCII のパーツ名の接頭辞。日本語などの部位名は P1, P2… にする
static func part_prefix(group_name: String, group_index: int) -> String:
	var ok := not group_name.is_empty() and group_name.length() <= 16
	for ch in group_name:
		var c := ch.unicode_at(0)
		if c < 33 or c > 126:
			ok = false
			break
	return group_name if ok else "P%d" % (group_index + 1)


## パーツ名: A, B, …, Z, AA, AB, …
static func piece_name(index: int) -> String:
	var s := ""
	var n := index
	while true:
		s = String.chr(65 + n % 26) + s
		n = n / 26 - 1
		if n < 0:
			break
	return s
