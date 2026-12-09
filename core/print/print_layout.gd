class_name PrintLayout
extends RefCounted
## 型紙をページに割り付ける。
##   - 1 ページに収まるパーツは（必要なら 90° 回して）段積みでページに詰める
##   - 収まらないパーツは重ね代付きで複数ページに分割し、位置合わせマークを付ける
##   - 裏貼り（BACK）なら全体を鏡像にする

const MARK_INTERVAL := 60.0
## パーツの外周からこの距離以内の位置合わせマークだけ残す
const MARK_REACH := 12.0


class Item:
	extends RefCounted
	var piece: Pattern.Piece
	## パーツのローカル座標 → ページ座標（mm）
	var xf: Transform2D
	## この範囲だけ描く（分割したパーツ用）
	var clip: Rect2
	## 分割したパーツの位置表示（例 "A  row 1/2  col 2/3"）
	var tile_label: String = ""
	## 位置合わせマーク（ページ座標）
	var marks: PackedVector2Array = PackedVector2Array()


class Page:
	extends RefCounted
	var size_mm: Vector2
	var items: Array[Item] = []
	## 分割したパーツのページ（貼り合わせ用の枠を描く）
	var tiled: bool = false
	## 見出し・目盛り・凡例を描くか（SVG の 1 枚出力では描かない）
	var decorations: bool = true
	## 文字だけのページ（組み立て順など）の本文
	var text_lines: PackedStringArray = PackedStringArray()
	## 板の配置図のページ: 描く板の番号（空なら配置図ではない）
	var overview_sheets: PackedInt32Array = PackedInt32Array()
	var overview_scale: float = 1.0


var settings: PrintSettings
var pattern: Pattern
var pages: Array[Page] = []
var mirrored: bool = false
var title: String = ""
## 1 ページ目の見出しの下に書く説明（テストピースの手順など）。settings.header_mm を広げておくこと
var notes: PackedStringArray = PackedStringArray()
## 板の配置図のページで使う配置
var board: BoardLayout


static func mirror_transform() -> Transform2D:
	return Transform2D(Vector2(-1, 0), Vector2(0, 1), Vector2.ZERO)


## 鏡像（必要なら）と 90° 回転を適用し、左下を原点に寄せた変換
static func _base_transform(piece: Pattern.Piece, mirror: bool, rotate: bool) -> Transform2D:
	var xf := Transform2D.IDENTITY
	if mirror:
		xf = mirror_transform()
	if rotate:
		xf = Transform2D(PI / 2, Vector2.ZERO) * xf
	var b := LayoutUtil.bounds(xf * piece.local_points())
	return Transform2D(0.0, -b.position) * xf


static func build(pat: Pattern, s: PrintSettings, page_title := "") -> PrintLayout:
	var lay := PrintLayout.new()
	lay.settings = s
	lay.pattern = pat
	lay.mirrored = s.mirrored()
	lay.title = page_title
	var c := s.content_rect()

	var small: Array[Dictionary] = []
	var large: Array[Dictionary] = []
	for pc in pat.pieces:
		if s.excluded_groups.has(pc.group):
			continue
		var size := pc.local_bounds().size
		if size.x <= c.size.x and size.y <= c.size.y:
			small.append({"piece": pc, "rotate": false, "size": size})
		elif size.y <= c.size.x and size.x <= c.size.y:
			small.append({"piece": pc, "rotate": true, "size": Vector2(size.y, size.x)})
		else:
			# 分割: ページ数が少なくなる向きにする
			var rotate := lay._tile_count(Vector2(size.y, size.x)) < lay._tile_count(size)
			large.append({"piece": pc, "rotate": rotate, "size": Vector2(size.y, size.x) if rotate else size})

	# 小さいパーツ: 高さ順に段積み
	small.sort_custom(func(a: Dictionary, b: Dictionary) -> bool: return a.size.y > b.size.y)
	var page: Page = null
	var x := 0.0
	var y_top := 0.0
	var row_h := 0.0
	for it in small:
		var size: Vector2 = it.size
		if page != null and x + size.x > c.end.x + 1e-6:
			x = c.position.x
			y_top -= row_h + s.gap_mm
			row_h = 0.0
		if page == null or y_top - size.y < c.position.y - 1e-6:
			page = lay._new_page(false)
			x = c.position.x
			y_top = c.end.y
			row_h = 0.0
		var item := Item.new()
		item.piece = it.piece
		item.xf = Transform2D(0.0, Vector2(x, y_top - size.y)) * _base_transform(it.piece, lay.mirrored, it.rotate)
		item.clip = Rect2(Vector2.ZERO, s.page_size())
		page.items.append(item)
		x += size.x + s.gap_mm
		row_h = maxf(row_h, size.y)

	# 大きいパーツ: 重ね代付きで分割
	for it in large:
		lay._add_tiles(it.piece, _base_transform(it.piece, lay.mirrored, it.rotate), it.size)
	return lay


func _new_page(tiled: bool) -> Page:
	var p := Page.new()
	p.size_mm = settings.page_size()
	p.tiled = tiled
	pages.append(p)
	return p


func _grid(size: Vector2) -> Dictionary:
	var c := settings.content_rect()
	var ov := minf(settings.overlap_mm, minf(c.size.x, c.size.y) * 0.4)
	var step := c.size - Vector2(ov, ov)
	return {
		"ov": ov, "step": step,
		"cols": maxi(1, ceili((size.x - ov) / step.x - 1e-6)),
		"rows": maxi(1, ceili((size.y - ov) / step.y - 1e-6)),
	}


func _tile_count(size: Vector2) -> int:
	var g := _grid(size)
	return g.cols * g.rows


func _add_tiles(piece: Pattern.Piece, base: Transform2D, size: Vector2) -> void:
	var c := settings.content_rect()
	var g := _grid(size)
	var ov: float = g.ov
	var step: Vector2 = g.step
	var cols: int = g.cols
	var rows: int = g.rows
	var outlines: Array[PackedVector2Array] = []
	for o in piece.outlines:
		outlines.append(base * o)
	# 余りを両側に振り分けて、グリッドをパーツの中央に置く
	var x_start := -(cols * step.x + ov - size.x) * 0.5
	var y_start := -(rows * step.y + ov - size.y) * 0.5

	# 位置合わせマーク（パーツ座標）: 重ね代の帯の中心線上に一定間隔で
	var marks := PackedVector2Array()
	var candidates := PackedVector2Array()
	for ci in range(cols - 1):
		var mx := x_start + (ci + 1) * step.x + ov * 0.5
		var my := MARK_INTERVAL * 0.5
		while my < size.y:
			candidates.append(Vector2(mx, my))
			my += MARK_INTERVAL
	for ri in range(rows - 1):
		var my := size.y - (y_start + (ri + 1) * step.y + ov * 0.5)
		var mx := MARK_INTERVAL * 0.5
		while mx < size.x:
			candidates.append(Vector2(mx, my))
			mx += MARK_INTERVAL
	for m in candidates:
		if _near_outline(m, outlines):
			marks.append(m)

	for r in rows:
		for ci in cols:
			var x0 := x_start + ci * step.x
			var y_top := size.y - y_start - r * step.y
			# パーツが掛からないページは作らない
			var region := PageRenderer._rect_poly(Rect2(x0, y_top - c.size.y, c.size.x, c.size.y))
			var used := false
			for o in outlines:
				if not Geometry2D.intersect_polygons(o, region).is_empty():
					used = true
					break
			if not used:
				continue
			var page := _new_page(true)
			var item := Item.new()
			item.piece = piece
			var place := Transform2D(0.0, c.position - Vector2(x0, y_top - c.size.y))
			item.xf = place * base
			item.clip = c
			item.tile_label = "%s   row %d/%d  col %d/%d" % [piece.name, r + 1, rows, ci + 1, cols]
			for m in marks:
				var pm := place * m
				if c.grow(-2.0).has_point(pm):
					item.marks.append(pm)
			page.items.append(item)


static func _near_outline(p: Vector2, outlines: Array[PackedVector2Array]) -> bool:
	for o in outlines:
		if Geometry2D.is_point_in_polygon(p, o):
			return true
		for i in o.size():
			var q := Geometry2D.get_closest_point_to_segment(p, o[i], o[(i + 1) % o.size()])
			if q.distance_to(p) < MARK_REACH:
				return true
	return false


## 組み立て順のページを足す
func add_assembly_pages(pat: Pattern, steps: Array) -> void:
	if steps.is_empty():
		return
	var lines := PackedStringArray()
	var group := -1
	for i in steps.size():
		var st: AssemblyPlanner.Step = steps[i]
		if st.group != group:
			group = st.group
			if not lines.is_empty():
				lines.append("")
			lines.append("[%s]" % Pattern.part_prefix(pat.part_names[group], group))
		lines.append("  " + AssemblyPlanner.step_text_ascii(pat, i, st))
	var per_page := maxi(1, int((settings.content_rect().size.y - 12.0) / TEXT_LINE_MM))
	var head := ["ASSEMBLY ORDER", "Glue each piece to the pieces already built. Numbers are the matching edge numbers.", ""]
	var i := 0
	while i < lines.size():
		var page := _new_page(false)
		page.text_lines = PackedStringArray(head)
		var n := mini(per_page - head.size(), lines.size() - i)
		page.text_lines.append_array(lines.slice(i, i + n))
		i += n


const TEXT_LINE_MM := 4.6
const OVERVIEW_TITLE_MM := 9.0


## 板の配置図のページを足す（縮小図。どの板にどのパーツを置くか、段目の向き）
func add_board_pages(b: BoardLayout) -> void:
	if b == null or b.sheet_count == 0:
		return
	board = b
	var c := settings.content_rect()
	var size := b.settings.sheet_size()
	var k := minf(1.0, c.size.x / size.x)
	k = minf(k, (c.size.y - OVERVIEW_TITLE_MM) / size.y)
	var per_page := maxi(1, int(c.size.y / (size.y * k + OVERVIEW_TITLE_MM + 4.0)))
	var sh := 0
	while sh < b.sheet_count:
		var page := _new_page(false)
		page.overview_scale = k
		for j in mini(per_page, b.sheet_count - sh):
			page.overview_sheets.append(sh + j)
		sh += per_page


## 分割が必要なパーツを 1 ページに収めるための縮小率（1 以上なら分割不要）
func fit_factor() -> float:
	var c := settings.content_rect()
	var f := INF
	for pc in pattern.pieces:
		var size := pc.local_bounds().size
		var direct := minf(c.size.x / size.x, c.size.y / size.y)
		var rotated := minf(c.size.x / size.y, c.size.y / size.x)
		f = minf(f, maxf(direct, rotated))
	return f


## ページ分割せず、全パーツを型紙の配置のまま 1 枚に描く（SVG 用）。
static func build_single_sheet(pat: Pattern, s: PrintSettings, page_title := "") -> PrintLayout:
	var lay := PrintLayout.new()
	lay.settings = s
	lay.pattern = pat
	lay.mirrored = s.mirrored()
	lay.title = page_title
	var b := pat.sheet_bounds()
	var m := s.margin_mm
	var page := Page.new()
	page.size_mm = b.size + Vector2(2.0 * m, 2.0 * m)
	page.decorations = false
	lay.pages.append(page)
	var to_page := Transform2D(0.0, Vector2(m, m) - b.position)
	if lay.mirrored:
		to_page = Transform2D(0.0, Vector2(page.size_mm.x, 0.0)) * mirror_transform() * to_page
	for pc in pat.pieces:
		if s.excluded_groups.has(pc.group):
			continue
		var item := Item.new()
		item.piece = pc
		item.xf = to_page * pc.transform
		item.clip = Rect2(Vector2.ZERO, page.size_mm)
		page.items.append(item)
	return lay
