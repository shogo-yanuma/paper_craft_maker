class_name PatternView
extends Node2D
## 型紙（Pattern）の 2D 表示。1 表示単位 = 1 mm。コアは y 上向きなので表示時に y を反転する。

const COLOR_SHEET := Color(0.97, 0.96, 0.93)
const COLOR_CUT := Color(0.05, 0.05, 0.05)
const COLOR_MOUNTAIN := Color(0.80, 0.15, 0.10)
const COLOR_VALLEY := Color(0.10, 0.30, 0.90)
const COLOR_TAB := Color(0.82, 0.82, 0.80)
const COLOR_LABEL := Color(0.20, 0.20, 0.20)
## 文字はこの大きさでラスタライズして拡大縮小する
const FONT_RASTER := 48

var line_px: float = 1.5
var show_labels: bool = true

var _pattern: Pattern
var _zoom: float = 1.0
var _sel_edge := -1
var _sel_island := -1
const COLOR_SELECT := Color(1.0, 0.45, 0.05)


func set_pattern(p: Pattern) -> void:
	_pattern = p
	queue_redraw()


func set_selection(edge: int, island: int) -> void:
	_sel_edge = edge
	_sel_island = island
	queue_redraw()


## 表示座標の点から {"piece": int, "face": int, "edge": int} を探す（なければ -1）。
## 面の辺から px 以内なら辺、のりしろの上ならその辺、面の中ならパーツ。
func pick(view_pos: Vector2, px := 10.0) -> Dictionary:
	var none := {"piece": -1, "face": -1, "edge": -1}
	if _pattern == null:
		return none
	var p := Vector2(view_pos.x, -view_pos.y)
	var tol := px / _zoom
	var best := none.duplicate()
	var best_d := tol
	var inside := none.duplicate()
	for pi in _pattern.pieces.size():
		var pc := _pattern.pieces[pi]
		if not pc.sheet_bounds().grow(tol).has_point(p):
			continue
		var lp := pc.transform.affine_inverse() * p
		for f in pc.faces:
			var poly: PackedVector2Array = pc.faces[f]
			if Geometry2D.is_point_in_polygon(lp, poly):
				inside = {"piece": pi, "face": f, "edge": -1}
			var fe := _pattern.mesh.face_edges[f]
			for i in poly.size():
				var d := Geometry2D.get_closest_point_to_segment(lp, poly[i], poly[(i + 1) % poly.size()]).distance_to(lp)
				if d < best_d:
					best_d = d
					best = {"piece": pi, "face": f, "edge": fe[i]}
		for ti in pc.tabs.size():
			if inside.piece < 0 and Geometry2D.is_point_in_polygon(lp, pc.tabs[ti]):
				inside = {"piece": pi, "face": -1, "edge": pc.tab_edges[ti]}
	if best.edge >= 0:
		return best
	return inside


func set_zoom(z: float) -> void:
	_zoom = z
	queue_redraw()


## 表示座標でのシート範囲（カメラのフィット用）
func content_rect() -> Rect2:
	if _pattern == null or _pattern.pieces.is_empty():
		return Rect2(-100, -100, 200, 200)
	var b := _pattern.sheet_bounds()
	var r := Rect2(Vector2(b.position.x, -b.end.y), b.size)
	return r.grow(maxf(10.0, r.size.length() * 0.03))


## 色は部位で決め、同じ部位のパーツは濃さを変える（編集でパーツの順番が変わっても色が変わらない）
static func part_color(group: int, index_in_group: int) -> Color:
	var base := Color.from_hsv(fmod(group * 0.618034 + 0.1, 1.0), 0.30, 0.92)
	return base.darkened(0.12 * float(index_in_group % 4))


static func _v(p: Vector2) -> Vector2:
	return Vector2(p.x, -p.y)


static func _vpoly(xf: Transform2D, poly: PackedVector2Array) -> PackedVector2Array:
	var out := PackedVector2Array()
	out.resize(poly.size())
	for i in poly.size():
		out[i] = _v(xf * poly[i])
	return out


func _draw() -> void:
	if _pattern == null:
		return
	var w := line_px / _zoom
	draw_rect(content_rect(), COLOR_SHEET)

	for pc in _pattern.pieces:
		var xf := pc.transform
		var base := part_color(pc.group, pc.index_in_group)
		for tab in pc.tabs:
			draw_colored_polygon(_vpoly(xf, tab), COLOR_TAB)
		for f in pc.faces:
			draw_colored_polygon(_vpoly(xf, pc.faces[f]), base.lightened(0.15 * float(int(f) % 3)))

		for fd in pc.folds:
			var a := _v(xf * fd.a)
			var b := _v(xf * fd.b)
			if fd.kind == Pattern.FoldKind.MOUNTAIN:
				_draw_dash_dot(a, b, COLOR_MOUNTAIN, w)
			else:
				draw_dashed_line(a, b, COLOR_VALLEY, w, 8.0 / _zoom, true, true)

		for o in pc.outlines:
			_draw_closed(_vpoly(xf, o), COLOR_CUT, w)
		for h in pc.holes:
			_draw_closed(_vpoly(xf, h), COLOR_CUT, w)
		for sl in pc.slits:
			draw_line(_v(xf * sl[0]), _v(xf * sl[1]), COLOR_CUT, w, true)
		var hr := _pattern.settings.hole_diameter_mm * 0.5
		for h in pc.holes_tie:
			var c := _v(xf * h)
			draw_circle(c, hr, Color.WHITE)
			draw_arc(c, hr, 0.0, TAU, 24, COLOR_CUT, w, true)

		if show_labels:
			for lb in pc.labels:
				_draw_label(xf, lb)

	_draw_selection(w)


func _draw_selection(w: float) -> void:
	if _sel_island >= 0:
		for pc in _pattern.pieces:
			if pc.island_id == _sel_island:
				for o in pc.outlines:
					_draw_closed(_vpoly(pc.transform, o), COLOR_SELECT, w * 2.5)
	if _sel_edge >= 0 and _pattern.mesh != null:
		for pc in _pattern.pieces:
			for f in pc.faces:
				var i := _pattern.mesh.face_edges[f].find(_sel_edge)
				if i < 0:
					continue
				var poly: PackedVector2Array = pc.faces[f]
				var a := _v(pc.transform * poly[i])
				var b := _v(pc.transform * poly[(i + 1) % poly.size()])
				draw_line(a, b, COLOR_SELECT, w * 3.5, true)
				draw_circle(a, w * 2.5, COLOR_SELECT)
				draw_circle(b, w * 2.5, COLOR_SELECT)


func _draw_closed(poly: PackedVector2Array, col: Color, w: float) -> void:
	if poly.size() < 2:
		return
	var closed := poly.duplicate()
	closed.append(poly[0])
	draw_polyline(closed, col, w, true)


func _draw_label(xf: Transform2D, lb: Pattern.TextLabel) -> void:
	var font := ThemeDB.fallback_font
	var k := lb.size_mm / float(FONT_RASTER)
	var ts := font.get_string_size(lb.text, HORIZONTAL_ALIGNMENT_LEFT, -1, FONT_RASTER)
	var pos := _v(xf * lb.pos)
	var angle := 0.0 if lb.keep_horizontal or lb.is_piece_name else -(lb.angle + xf.get_rotation())  # y 反転で回転の向きも逆
	draw_set_transform(pos, angle, Vector2(k, k))
	if lb.is_piece_name:
		draw_circle(Vector2.ZERO, maxf(ts.x, ts.y) * 0.62, Color(1, 1, 1, 0.85))
	var baseline := Vector2(-ts.x * 0.5, font.get_ascent(FONT_RASTER) * 0.5 - font.get_descent(FONT_RASTER) * 0.3)
	draw_string(font, baseline, lb.text, HORIZONTAL_ALIGNMENT_LEFT, -1, FONT_RASTER, COLOR_LABEL)
	draw_set_transform(Vector2.ZERO, 0.0, Vector2.ONE)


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
