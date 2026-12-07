class_name UnfoldView
extends Node2D
## 展開図の 2D 表示。
## コアの座標は y 上向き・モデル単位。表示時に display_scale 倍して y を反転する。

const COLOR_SHEET := Color(0.97, 0.96, 0.93)
const COLOR_CUT := Color(0.08, 0.08, 0.08)
const COLOR_MOUNTAIN := Color(0.80, 0.15, 0.10)
const COLOR_VALLEY := Color(0.10, 0.30, 0.90)
const COLOR_LABEL := Color(0.25, 0.25, 0.25)

var line_px: float = 1.5
var fold_threshold_deg: float = 0.5

var _state: UnfoldState
var _scale: float = 1.0  # モデル単位 → 表示単位
var _zoom: float = 1.0


## 表示単位でのシート範囲（カメラのフィット用）
func content_rect() -> Rect2:
	if _state == null or _state.islands.is_empty():
		return Rect2(-500, -500, 1000, 1000)
	var b := _state.sheet_bounds()
	var r := Rect2(_to_view(Vector2(b.position.x, b.end.y)), b.size * _scale)
	return r.grow(r.size.length() * 0.03)


func set_state(state: UnfoldState) -> void:
	_state = state
	if state != null:
		var diag := maxf(state.mesh.get_aabb().size.length(), 1e-9)
		_scale = 1000.0 / diag  # モデルの大きさに関わらず約 1000 表示単位にそろえる
	queue_redraw()


func set_zoom(z: float) -> void:
	_zoom = z
	queue_redraw()


func _to_view(p: Vector2) -> Vector2:
	return Vector2(p.x, -p.y) * _scale


func _to_view_poly(poly: PackedVector2Array) -> PackedVector2Array:
	var out := PackedVector2Array()
	out.resize(poly.size())
	for i in poly.size():
		out[i] = _to_view(poly[i])
	return out


func _draw() -> void:
	if _state == null:
		return
	var mesh := _state.mesh
	var w := line_px / _zoom
	var thr := deg_to_rad(fold_threshold_deg)

	# 用紙に見立てた背景
	var sheet := content_rect()
	draw_rect(sheet, COLOR_SHEET)

	for isl in _state.islands:
		var base := island_color(isl.id)
		for f in isl.face_ids:
			var poly := _to_view_poly(isl.sheet_polygon(f))
			var col := base.lightened(0.15 * float(f % 3))
			draw_colored_polygon(poly, col)

	for isl in _state.islands:
		for f in isl.face_ids:
			var poly := _to_view_poly(isl.sheet_polygon(f))
			var n := poly.size()
			for i in n:
				var a := poly[i]
				var b := poly[(i + 1) % n]
				var ei := mesh.face_edges[f][i]
				var e := mesh.edges[ei]
				if _state.is_cut(ei):
					draw_line(a, b, COLOR_CUT, w, true)
				elif f == e.faces[0]:  # 折り辺は片側の面からだけ描く
					if e.is_mountain(thr):
						_draw_dash_dot(a, b, COLOR_MOUNTAIN, w)
					elif e.is_valley(thr):
						draw_dashed_line(a, b, COLOR_VALLEY, w, 8.0 / _zoom, true, true)

	# パーツ番号
	var font := ThemeDB.fallback_font
	var font_size := maxi(1, int(18.0 / _zoom))
	for isl in _state.islands:
		var c := _to_view(_label_position(isl))
		var text := str(isl.id + 1)
		var ts := font.get_string_size(text, HORIZONTAL_ALIGNMENT_LEFT, -1, font_size)
		draw_circle(c, maxf(ts.x, ts.y) * 0.62, Color(1, 1, 1, 0.85))
		draw_string(font, c + Vector2(-ts.x * 0.5, font.get_ascent(font_size) * 0.5 - font.get_descent(font_size) * 0.3), text, HORIZONTAL_ALIGNMENT_LEFT, -1, font_size, COLOR_LABEL)


## パーツ番号の位置: 最大の面の重心（外接矩形の中心だとパーツの外に出ることがある）
func _label_position(isl: PCIsland) -> Vector2:
	var best := isl.face_ids[0]
	for f in isl.face_ids:
		if _state.mesh.faces[f].area > _state.mesh.faces[best].area:
			best = f
	var poly := isl.sheet_polygon(best)
	var c := Vector2.ZERO
	for p in poly:
		c += p
	return c / poly.size()


func _draw_dash_dot(a: Vector2, b: Vector2, col: Color, w: float) -> void:
	var length := a.distance_to(b)
	if length <= 0.0:
		return
	var dir := (b - a) / length
	var pattern := [12.0, 4.0, 2.0, 4.0]  # 線・間・点・間（画面ピクセル）
	var t := 0.0
	var k := 0
	while t < length:
		var seg: float = pattern[k % 4] / _zoom
		if k % 2 == 0:
			draw_line(a + dir * t, a + dir * minf(t + seg, length), col, w, true)
		t += seg
		k += 1


static func island_color(id: int) -> Color:
	return Color.from_hsv(fmod(id * 0.618034 + 0.1, 1.0), 0.30, 0.92)
