class_name PrintPreviewView
extends Node2D
## 印刷レイアウトの画面プレビュー。PDF と同じ PageRenderer の描画命令を記録して再生する。
## ページは左から右へ並べる。1 表示単位 = 1 mm。

const PAGE_GAP := 20.0
const FONT_RASTER := 48


## 描画命令を記録するキャンバス
class RecordingCanvas:
	extends PrintCanvas
	var commands: Array = []
	var page_offsets: PackedVector2Array = PackedVector2Array()
	var page_sizes: PackedVector2Array = PackedVector2Array()
	var page_gap: float = PAGE_GAP
	## 1 段に並べるページ数（0 = 1 段に全部）。段は下へ増やす
	var page_columns: int = 0
	var _offset := Vector2.ZERO
	var _cursor_x := 0.0
	var _cursor_y := 0.0
	var _row_h := 0.0

	func begin_page(size_mm: Vector2) -> void:
		var idx := page_sizes.size()
		if page_columns > 0 and idx > 0 and idx % page_columns == 0:
			_cursor_x = 0.0
			_cursor_y -= _row_h + page_gap
			_row_h = 0.0
		_row_h = maxf(_row_h, size_mm.y)
		_offset = Vector2(_cursor_x, _cursor_y)
		page_offsets.append(_offset)
		page_sizes.append(size_mm)
		_cursor_x += size_mm.x + page_gap

	func stroke(pts: PackedVector2Array, closed: bool, color: Color, width: float, dash := PackedFloat32Array()) -> void:
		commands.append(["stroke", _shift(pts), closed, color, width, dash])

	func fill(pts: PackedVector2Array, color: Color) -> void:
		commands.append(["fill", _shift(pts), color])

	func text(pos: Vector2, angle: float, size: float, t: String, color: Color) -> void:
		commands.append(["text", pos + _offset, angle, size, t, color])

	func _shift(pts: PackedVector2Array) -> PackedVector2Array:
		return Transform2D(0.0, _offset) * pts


var _canvas: RecordingCanvas
var _zoom := 1.0
## ページ（板）の色と間隔
var page_color := Color.WHITE
var page_gap := PAGE_GAP
var page_columns := 0


func set_layout(layout: PrintLayout) -> void:
	_canvas = RecordingCanvas.new()
	_canvas.page_gap = page_gap
	_canvas.page_columns = page_columns
	if layout != null:
		PageRenderer.render_all(layout, _canvas)
	queue_redraw()


func set_zoom(z: float) -> void:
	_zoom = z
	queue_redraw()


func page_count() -> int:
	return 0 if _canvas == null else _canvas.page_sizes.size()


func content_rect() -> Rect2:
	if _canvas == null or _canvas.page_sizes.is_empty():
		return Rect2(-100, -100, 200, 200)
	var last := _canvas.page_sizes.size() - 1
	var w := _canvas.page_offsets[last].x + _canvas.page_sizes[last].x
	var h := 0.0
	for s in _canvas.page_sizes:
		h = maxf(h, s.y)
	return Rect2(Vector2(0, -h), Vector2(w, h)).grow(10.0)


static func _v(p: Vector2) -> Vector2:
	return Vector2(p.x, -p.y)


func _draw() -> void:
	if _canvas == null:
		return
	var min_w := 1.0 / _zoom  # 細い線も最低 1px
	for i in _canvas.page_sizes.size():
		var o := _canvas.page_offsets[i]
		var s := _canvas.page_sizes[i]
		var r := Rect2(_v(o + Vector2(0, s.y)), s)
		draw_rect(Rect2(r.position + Vector2(3, 3) / _zoom, r.size), Color(0, 0, 0, 0.35))  # 影
		draw_rect(r, page_color)
	var font := ThemeDB.fallback_font
	for c in _canvas.commands:
		match c[0]:
			"fill":
				var pts := PackedVector2Array()
				for p in c[1]:
					pts.append(_v(p))
				if pts.size() >= 3:
					draw_colored_polygon(pts, c[2])
			"stroke":
				var pts := PackedVector2Array()
				for p in c[1]:
					pts.append(_v(p))
				if c[2] and pts.size() > 2:
					pts.append(pts[0])
				var w := maxf(c[4], min_w)
				var dash: PackedFloat32Array = c[5]
				if dash.is_empty():
					draw_polyline(pts, c[3], w, true)
				else:
					_dashed_polyline(pts, c[3], w, dash)
			"text":
				var k: float = c[3] / float(FONT_RASTER)
				draw_set_transform(_v(c[1]), -c[2], Vector2(k, k))
				draw_string(font, Vector2.ZERO, c[4], HORIZONTAL_ALIGNMENT_LEFT, -1, FONT_RASTER, c[5])
				draw_set_transform(Vector2.ZERO, 0.0, Vector2.ONE)


func _dashed_polyline(pts: PackedVector2Array, color: Color, w: float, dash: PackedFloat32Array) -> void:
	var k := 0
	var remain: float = dash[0]
	var on := true
	for i in range(pts.size() - 1):
		var a := pts[i]
		var b := pts[i + 1]
		var seg := a.distance_to(b)
		var dir := (b - a) / maxf(seg, 1e-9)
		var t := 0.0
		while t < seg:
			var step := minf(remain, seg - t)
			if on:
				draw_line(a + dir * t, a + dir * (t + step), color, w, true)
			t += step
			remain -= step
			if remain <= 1e-9:
				k = (k + 1) % dash.size()
				remain = dash[k]
				on = k % 2 == 0
