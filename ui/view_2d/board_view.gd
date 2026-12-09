class_name BoardView
extends PrintPreviewView
## 段ボール板への配置の表示と、パーツのドラッグ移動。
## 板を左から右へ並べ、最後に空の板（新しい板）を 1 枚置く。そこへ動かすと板が増える。
## 裏貼りの設定なら、板の裏から見た図（鏡像）で表示する。

const SHEET_GAP := 60.0
const COLOR_BOARD := Color(0.86, 0.74, 0.56)
const COLOR_SELECT := Color(1.0, 0.45, 0.05)
const COLOR_PROBLEM := Color(0.95, 0.15, 0.15)
const COLOR_FLUTE_OFF := Color(0.95, 0.75, 0.05)

var _board: BoardLayout
var _mirror := false
var _sel_piece := -1
## ドラッグ中のパーツと、移動先の変換（板の座標）・板
var _drag_piece := -1
var _drag_xf := Transform2D.IDENTITY
var _drag_sheet := 0


func _init() -> void:
	page_color = COLOR_BOARD
	page_gap = SHEET_GAP


func set_board(board: BoardLayout, ps: PrintSettings, title := "") -> void:
	_board = board
	_mirror = ps.mirrored()
	_drag_piece = -1
	if board != null:
		# 板が多いときは何段かに折り返して並べる
		var n := board.sheet_count + 1
		page_columns = maxi(1, ceili(sqrt(n * board.settings.sheet_h_mm / board.settings.sheet_w_mm * 1.3)))
	set_layout(board.to_print_layout(ps, title, true) if board != null else null)


func set_selected_piece(piece: int) -> void:
	_sel_piece = piece
	queue_redraw()


## 表示座標 → [板, 板の座標]（板は範囲外でも番号を返す）
func world_to_sheet(world: Vector2) -> Array:
	var size := _board.settings.sheet_size()
	var p := Vector2(world.x, -world.y)
	var col := clampi(floori(p.x / (size.x + SHEET_GAP)), 0, page_columns - 1)
	var row := maxi(0, floori((size.y - p.y) / (size.y + SHEET_GAP)))
	var sh := clampi(row * page_columns + col, 0, _board.sheet_count)
	var local := p - _sheet_origin(sh)
	return [sh, _board.sheet_to_page(_mirror).affine_inverse() * local]


## 板の座標 → 表示座標
func sheet_to_world(sheet: int, p: Vector2) -> Vector2:
	return _v(_sheet_origin(sheet) + _board.sheet_to_page(_mirror) * p)


func _sheet_origin(sh: int) -> Vector2:
	var col := sh % page_columns
	var row := sh / page_columns
	return Vector2(col * (_board.settings.sheet_w_mm + SHEET_GAP), -row * (_board.settings.sheet_h_mm + SHEET_GAP))


## 表示座標の点にあるパーツ（pattern.pieces の番号、なければ -1）
func pick_piece(world: Vector2) -> int:
	if _board == null:
		return -1
	var hit: Array = world_to_sheet(world)
	for pl in _board.placements:
		if pl.sheet != hit[0]:
			continue
		var lp: Vector2 = pl.xf.affine_inverse() * (hit[1] as Vector2)
		var pc := _board.pattern.pieces[pl.piece]
		for o in pc.outlines:
			if Geometry2D.is_point_in_polygon(lp, o):
				return pl.piece
	return -1


## ドラッグ中の見た目（確定は呼び出し側）
func set_drag(piece: int, sheet: int, xf: Transform2D) -> void:
	_drag_piece = piece
	_drag_sheet = sheet
	_drag_xf = xf
	queue_redraw()


func clear_drag() -> void:
	_drag_piece = -1
	queue_redraw()


func _draw() -> void:
	super._draw()
	if _board == null:
		return
	var s := _board.settings
	var size := s.sheet_size()
	var font := ThemeDB.fallback_font
	var w := 1.5 / _zoom
	for sh in _board.sheet_count + 1:
		var o := _sheet_origin(sh)
		var r := Rect2(_v(o + Vector2(0, size.y)), size)
		# 段目の向き（薄い線）
		var step := 25.0
		var col := Color(0, 0, 0, 0.07)
		if s.flute_vertical:
			var x := step
			while x < size.x:
				draw_line(_v(o + Vector2(x, 0)), _v(o + Vector2(x, size.y)), col, w)
				x += step
		else:
			var y := step
			while y < size.y:
				draw_line(_v(o + Vector2(0, y)), _v(o + Vector2(size.x, y)), col, w)
				y += step
		var title := "板 %d" % (sh + 1)
		if sh == _board.sheet_count:
			draw_rect(r, Color(0.2, 0.21, 0.24, 0.55))
			title = "新しい板（ここへ動かすと板が増えます）"
		draw_string(font, r.position + Vector2(0, -12.0), title, HORIZONTAL_ALIGNMENT_LEFT, -1, 28, Color(0.9, 0.9, 0.9))

	var to_page := _board.sheet_to_page(_mirror)
	for pl in _board.placements:
		var col := Color.TRANSPARENT
		var width := 0.0
		if pl.overlap or pl.outside:
			col = COLOR_PROBLEM
			width = 3.0
		elif pl.flute_off:
			col = COLOR_FLUTE_OFF
			width = 2.5
		if pl.piece == _sel_piece:
			col = COLOR_SELECT
			width = 3.5
		if width > 0.0:
			_draw_piece_outline(pl.piece, Transform2D(0.0, _sheet_origin(pl.sheet)) * to_page * pl.xf, col, width / _zoom)
	if _drag_piece >= 0:
		_draw_piece_outline(_drag_piece, Transform2D(0.0, _sheet_origin(_drag_sheet)) * to_page * _drag_xf, COLOR_SELECT, 2.0 / _zoom, true)


func _draw_piece_outline(piece: int, xf: Transform2D, col: Color, w: float, fill := false) -> void:
	var pc := _board.pattern.pieces[piece]
	for o in pc.outlines:
		var pts := PackedVector2Array()
		for p in o:
			pts.append(_v(xf * p))
		if fill and pts.size() >= 3:
			draw_colored_polygon(pts, Color(col, 0.25))
		pts.append(pts[0])
		draw_polyline(pts, col, w, true)


## 表示座標でのシート範囲（カメラのフィット用）
func board_rect() -> Rect2:
	if _board == null:
		return Rect2(-100, -100, 200, 200)
	var size := _board.settings.sheet_size()
	var n := _board.sheet_count + 1
	var cols := mini(n, page_columns)
	var rows := ceili(float(n) / page_columns)
	var w := cols * size.x + (cols - 1) * SHEET_GAP
	var h := rows * size.y + (rows - 1) * SHEET_GAP
	return Rect2(Vector2(0, -size.y - 40.0), Vector2(w, h + 40.0)).grow(20.0)
