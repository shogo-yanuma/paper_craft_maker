class_name PageRenderer
extends RefCounted
## PrintLayout の 1 ページを PrintCanvas に描く。PDF・SVG・画面プレビューで共通。

const BLACK := Color(0, 0, 0)
const MOUNTAIN_COLOR := Color(0.85, 0.10, 0.10)
const VALLEY_COLOR := Color(0.10, 0.30, 0.90)
const TAB_FILL := Color(0.88, 0.88, 0.88)
const LABEL_COLOR := Color(0.30, 0.30, 0.30)
const GUIDE_COLOR := Color(0.55, 0.55, 0.55)
## 線種（mm）: 山折り = 一点鎖線、谷折り = 破線
const MOUNTAIN_DASH := [6.0, 1.5, 0.8, 1.5]
const VALLEY_DASH := [3.0, 2.0]


static func render_all(layout: PrintLayout, canvas: PrintCanvas) -> void:
	for i in layout.pages.size():
		render_page(layout, i, canvas)


static func render_page(layout: PrintLayout, index: int, canvas: PrintCanvas) -> void:
	var page := layout.pages[index]
	var s := layout.settings
	canvas.begin_page(page.size_mm)
	if page.tiled:
		var c := s.content_rect()
		canvas.stroke(_rect_poly(c), true, GUIDE_COLOR, 0.15, PackedFloat32Array([1.0, 1.0]))
	for item in page.items:
		_render_item(layout, item, canvas)
	if not page.text_lines.is_empty():
		_render_text_page(layout, page, canvas)
	if not page.overview_sheets.is_empty():
		_render_overview(layout, page, canvas)
	if page.decorations:
		_render_decorations(layout, index, canvas)
	canvas.end_page()


static func _fold_style(layout: PrintLayout, fold: Pattern.Fold) -> Array:
	var kind := fold.kind
	if layout.mirrored:  # 裏から見ると山と谷が入れ替わる
		kind = Pattern.FoldKind.VALLEY if kind == Pattern.FoldKind.MOUNTAIN else Pattern.FoldKind.MOUNTAIN
	var color := layout.settings.color
	if kind == Pattern.FoldKind.MOUNTAIN:
		return [MOUNTAIN_COLOR if color else BLACK, PackedFloat32Array(MOUNTAIN_DASH)]
	return [VALLEY_COLOR if color else BLACK, PackedFloat32Array(VALLEY_DASH)]


static func _render_item(layout: PrintLayout, item: PrintLayout.Item, canvas: PrintCanvas) -> void:
	var s := layout.settings
	var pc := item.piece
	var xf := item.xf
	var clip := _rect_poly(item.clip)
	var whole := _contains(item.clip, xf * pc.local_points())

	for tab in pc.tabs:
		_fill_clipped(canvas, xf * tab, TAB_FILL, clip, whole)
	for fd in pc.folds:
		var st := _fold_style(layout, fd)
		_stroke_clipped(canvas, PackedVector2Array([xf * fd.a, xf * fd.b]), false, st[0], s.fold_width_mm, st[1], clip, whole)
	for o in pc.outlines:
		_stroke_clipped(canvas, xf * o, true, BLACK, s.cut_width_mm, PackedFloat32Array(), clip, whole)
	for h in pc.holes:
		_stroke_clipped(canvas, xf * h, true, BLACK, s.cut_width_mm, PackedFloat32Array(), clip, whole)
	for sl in pc.slits:
		_stroke_clipped(canvas, xf * sl, false, BLACK, s.cut_width_mm, PackedFloat32Array(), clip, whole)

	var hr := layout.pattern.settings.hole_diameter_mm * 0.5
	for h in pc.holes_tie:
		var c := xf * h
		if item.clip.has_point(c):
			_hole(canvas, c, hr, s.cut_width_mm)

	for lb in pc.labels:
		var pos := xf * lb.pos
		if not item.clip.has_point(pos):
			continue
		var angle := 0.0
		if not lb.is_piece_name and not lb.keep_horizontal:
			var dir := xf.basis_xform(Vector2.from_angle(lb.angle))
			angle = Pattern.upright(dir.angle())
		canvas.text(PrintCanvas.centered_origin(pos, angle, lb.size_mm, lb.text), angle, lb.size_mm, lb.text, LABEL_COLOR)
		if lb.is_piece_name and pc.has_flute and item.clip.has_point(pos):
			var fdir := xf.basis_xform(Vector2.from_angle(pc.flute_angle)).normalized()
			var half := clampf(lb.size_mm * 1.2, 6.0, 14.0)
			# 矢印が縦向きでもパーツ名に重ならないよう、矢印の半分の高さぶん下げる
			_flute_arrow(canvas, pos - Vector2(0, lb.size_mm * 0.6 + absf(fdir.y) * half + 2.0), fdir, lb.size_mm)

	for m in item.marks:
		_registration_mark(canvas, m)
	if not item.tile_label.is_empty():
		var c := item.clip
		canvas.text(c.position + Vector2(2, 2), 0.0, 3.0, item.tile_label, GUIDE_COLOR)


static func _render_text_page(layout: PrintLayout, page: PrintLayout.Page, canvas: PrintCanvas) -> void:
	var c := layout.settings.content_rect()
	for i in page.text_lines.size():
		var size := 4.2 if i == 0 else 3.2
		canvas.text(Vector2(c.position.x, c.end.y - 5.0 - i * PrintLayout.TEXT_LINE_MM), 0.0, size, page.text_lines[i], BLACK)


## 板の配置図: 板の枠、段目の向き、パーツの外形と名前
static func _render_overview(layout: PrintLayout, page: PrintLayout.Page, canvas: PrintCanvas) -> void:
	var b := layout.board
	var c := layout.settings.content_rect()
	var k := page.overview_scale
	var size := b.settings.sheet_size() * k
	var top := c.end.y
	var to_page := b.sheet_to_page(layout.mirrored)
	for sh in page.overview_sheets:
		var origin := Vector2(c.position.x, top - PrintLayout.OVERVIEW_TITLE_MM - size.y)
		var title := "BOARD %d / %d   %.0f x %.0f mm   flute: %s%s" % [sh + 1, b.sheet_count,
			b.settings.sheet_w_mm, b.settings.sheet_h_mm, "vertical" if b.settings.flute_vertical else "horizontal",
			"   (seen from the back)" if layout.mirrored else ""]
		canvas.text(Vector2(origin.x, top - 5.0), 0.0, 3.4, title, BLACK)
		var place := Transform2D(0.0, origin) * Transform2D().scaled(Vector2(k, k))
		canvas.stroke(_rect_poly(Rect2(origin, size)), true, BLACK, 0.3)
		# 段目の向き（薄い線）
		var step := 25.0
		if b.settings.flute_vertical:
			var x := step
			while x < b.settings.sheet_w_mm:
				canvas.stroke(PackedVector2Array([place * Vector2(x, 0), place * Vector2(x, b.settings.sheet_h_mm)]), false, Color(0.85, 0.85, 0.85), 0.1)
				x += step
		else:
			var y := step
			while y < b.settings.sheet_h_mm:
				canvas.stroke(PackedVector2Array([place * Vector2(0, y), place * Vector2(b.settings.sheet_w_mm, y)]), false, Color(0.85, 0.85, 0.85), 0.1)
				y += step
		for pl in b.placements:
			if pl.sheet != sh:
				continue
			var pc := b.pattern.pieces[pl.piece]
			var xf := place * to_page * pl.xf
			for tab in pc.tabs:
				canvas.fill(xf * tab, TAB_FILL)
			for o in pc.outlines:
				canvas.stroke(xf * o, true, BLACK, 0.2)
			var center := LayoutUtil.bounds(xf * pc.local_points()).get_center()
			var ts := clampf(minf(LayoutUtil.bounds(xf * pc.local_points()).size.x, LayoutUtil.bounds(xf * pc.local_points()).size.y) * 0.3, 1.8, 4.0)
			canvas.text(PrintCanvas.centered_origin(center, 0.0, ts, pc.name), 0.0, ts, pc.name, BLACK)
		top = origin.y - 4.0


## 段目（フルート）の向き: 折り線と平行にすると筋がきれいに入る
static func _flute_arrow(canvas: PrintCanvas, center: Vector2, dir: Vector2, name_size: float) -> void:
	var half := clampf(name_size * 1.2, 6.0, 14.0)
	var a := center - dir * half
	var b := center + dir * half
	canvas.stroke(PackedVector2Array([a, b]), false, LABEL_COLOR, 0.25)
	var n := Vector2(-dir.y, dir.x)
	for tip_dir in [[b, dir], [a, -dir]]:
		var tip: Vector2 = tip_dir[0]
		var d: Vector2 = tip_dir[1]
		canvas.stroke(PackedVector2Array([tip - d * 2.0 + n * 1.2, tip, tip - d * 2.0 - n * 1.2]), false, LABEL_COLOR, 0.25)
	# 矢印の横（右側優先）に文字を置く
	var side := n if n.x >= 0.0 else -n
	var label_pos := center + side * (PrintCanvas.text_width("FLUTE", 2.0) * 0.5 * absf(side.x) + 2.5)
	canvas.text(PrintCanvas.centered_origin(label_pos, 0.0, 2.0, "FLUTE"), 0.0, 2.0, "FLUTE", LABEL_COLOR)


## 留め穴: 切り取る円 + 目打ち用の中心の十字
static func _hole(canvas: PrintCanvas, c: Vector2, r: float, width: float) -> void:
	var circle := PackedVector2Array()
	for i in 24:
		circle.append(c + Vector2.from_angle(TAU * i / 24.0) * r)
	canvas.stroke(circle, true, BLACK, width)
	var k := r * 0.5
	canvas.stroke(PackedVector2Array([c - Vector2(k, 0), c + Vector2(k, 0)]), false, BLACK, 0.12)
	canvas.stroke(PackedVector2Array([c - Vector2(0, k), c + Vector2(0, k)]), false, BLACK, 0.12)


static func _registration_mark(canvas: PrintCanvas, p: Vector2) -> void:
	var r := 3.0
	canvas.stroke(PackedVector2Array([p - Vector2(r * 1.6, 0), p + Vector2(r * 1.6, 0)]), false, BLACK, 0.15)
	canvas.stroke(PackedVector2Array([p - Vector2(0, r * 1.6), p + Vector2(0, r * 1.6)]), false, BLACK, 0.15)
	var circle := PackedVector2Array()
	for i in 24:
		circle.append(p + Vector2.from_angle(TAU * i / 24.0) * r)
	canvas.stroke(circle, true, BLACK, 0.15)


static func _render_decorations(layout: PrintLayout, index: int, canvas: PrintCanvas) -> void:
	var s := layout.settings
	var ps := s.page_size()
	var m := s.margin_mm
	var pat := layout.pattern

	# 見出し
	var side := "BACK SIDE (mirrored) - glue to the inside of the board" if layout.mirrored else "FRONT SIDE"
	var head := "%s   |   board %.1f mm  K %.2f   |   %s   |   page %d / %d" % [
		layout.title, pat.settings.board.thickness_mm, pat.settings.board.k_factor, side, index + 1, layout.pages.size()]
	canvas.text(Vector2(m, ps.y - m - 4.5), 0.0, 3.0, head, LABEL_COLOR)
	if index == 0:
		for i in layout.notes.size():
			canvas.text(Vector2(m, ps.y - m - 10.0 - i * 4.5), 0.0, 3.0, layout.notes[i], BLACK)

	# 100 mm の目盛り（倍率確認）
	var bar := 100.0 if ps.x - 2.0 * m >= 180.0 else 50.0
	var y := m + 6.0
	var x0 := m
	canvas.stroke(PackedVector2Array([Vector2(x0, y), Vector2(x0 + bar, y)]), false, BLACK, 0.3)
	var ticks := int(bar / 10.0)
	for i in ticks + 1:
		var tx := x0 + i * 10.0
		var h := 3.0 if i % 5 == 0 else 1.6
		canvas.stroke(PackedVector2Array([Vector2(tx, y), Vector2(tx, y + h)]), false, BLACK, 0.2)
	canvas.text(Vector2(x0, y - 4.0), 0.0, 2.6, "0", BLACK)
	var bar_label := "%d mm" % int(bar)
	canvas.text(Vector2(x0 + bar - PrintCanvas.text_width(bar_label, 2.6), y - 4.0), 0.0, 2.6, bar_label, BLACK)
	canvas.text(Vector2(x0, y + 4.5), 0.0, 2.4, "Print at 100%% (actual size). This bar must measure exactly %d mm." % int(bar), LABEL_COLOR)

	# 凡例
	var lx := x0 + bar + 12.0
	var ly := y + 4.0
	var entries := [
		["CUT", BLACK, PackedFloat32Array()],
		["MOUNTAIN", MOUNTAIN_COLOR if s.color else BLACK, PackedFloat32Array(MOUNTAIN_DASH)],
		["VALLEY", VALLEY_COLOR if s.color else BLACK, PackedFloat32Array(VALLEY_DASH)],
	]
	for i in entries.size():
		var e: Array = entries[i]
		var ey := ly - i * 4.0
		if lx + 40.0 > ps.x - m:
			break
		canvas.stroke(PackedVector2Array([Vector2(lx, ey), Vector2(lx + 12.0, ey)]), false, e[1], 0.3, e[2])
		canvas.text(Vector2(lx + 14.0, ey - 1.0), 0.0, 2.4, e[0], LABEL_COLOR)
	canvas.fill(_rect_poly(Rect2(lx + 40.0, ly - 1.5, 8.0, 3.0)), TAB_FILL)
	canvas.text(Vector2(lx + 50.0, ly - 1.0), 0.0, 2.4, "GLUE TAB", LABEL_COLOR)
	canvas.text(Vector2(lx + 40.0, ly - 5.0), 0.0, 2.4, "A, B.. = piece   1, 2.. = matching edges", LABEL_COLOR)


# ---------------------------------------------------------------- クリップ

static func _rect_poly(r: Rect2) -> PackedVector2Array:
	return PackedVector2Array([r.position, Vector2(r.end.x, r.position.y), r.end, Vector2(r.position.x, r.end.y)])


static func _contains(r: Rect2, pts: PackedVector2Array) -> bool:
	for p in pts:
		if not r.has_point(p) and not r.end.is_equal_approx(p):
			return false
	return true


static func _stroke_clipped(canvas: PrintCanvas, pts: PackedVector2Array, closed: bool, color: Color, width: float,
		dash: PackedFloat32Array, clip: PackedVector2Array, whole: bool) -> void:
	if whole:
		canvas.stroke(pts, closed, color, width, dash)
		return
	var line := pts.duplicate()
	if closed and pts.size() > 2:
		line.append(pts[0])
	for part in Geometry2D.intersect_polyline_with_polygon(line, clip):
		canvas.stroke(part, false, color, width, dash)


static func _fill_clipped(canvas: PrintCanvas, poly: PackedVector2Array, color: Color, clip: PackedVector2Array, whole: bool) -> void:
	if whole:
		canvas.fill(poly, color)
		return
	for part in Geometry2D.intersect_polygons(poly, clip):
		canvas.fill(part, color)
