class_name BoardLayout
extends RefCounted
## 型紙のパーツを段ボール板（BoardSettings の大きさ）に並べる。
##
##   - 手で置いたパーツ（settings.placements）はその位置・向きのまま
##   - 残りは面積の大きい順に、左下から詰める（外接矩形で判定）
##   - 段目をそろえる設定なら、パーツの段目の向き（折り線と平行）を板の段目に合わせる向きだけを試す
##   - 座標は外側（仕上がり面）から見た図。裏貼りの鏡像は表示・出力のときにかける


class Placement:
	extends RefCounted
	## pattern.pieces の番号
	var piece: int = -1
	## 板の番号（unplaced なら板の数と同じ = 板の外）
	var sheet: int = 0
	## パーツのローカル座標 → 板の座標（mm、板の左下が原点）
	var xf: Transform2D = Transform2D.IDENTITY
	var manual: bool = false
	## 他のパーツと重なっている / 板からはみ出している
	var overlap: bool = false
	var outside: bool = false
	## 段目が板とそろっていない（折り線のあるパーツのみ）
	var flute_off: bool = false


var settings: BoardSettings
var pattern: Pattern
## 使う板の枚数
var sheet_count: int = 0
## 配置（印刷しない部位のパーツは含まない）
var placements: Array[Placement] = []
## どの向きでも板に入らないパーツの番号
var unplaced: PackedInt32Array = PackedInt32Array()


## 手で置いた位置を保存するキー。部位と根の面で決まるので、他のパーツを編集しても変わらない
static func key(pc: Pattern.Piece) -> String:
	return "%d:%d" % [pc.group, pc.root_face]


static func build(pat: Pattern, s: BoardSettings, excluded_groups := {}) -> BoardLayout:
	var lay := BoardLayout.new()
	lay.settings = s
	lay.pattern = pat
	var sheet := s.sheet_size()
	var area := Rect2(Vector2(s.margin_mm, s.margin_mm), sheet - Vector2(2.0 * s.margin_mm, 2.0 * s.margin_mm))
	var used: Array = []  # 板ごとの Array[Rect2]（間隔込み）

	# 手で置いたパーツ
	var auto: Array[int] = []
	for pi in pat.pieces.size():
		var pc := pat.pieces[pi]
		if excluded_groups.has(pc.group):
			continue
		var saved: Array = s.placements.get(key(pc), [])
		if saved.size() < 4:
			auto.append(pi)
			continue
		var pl := Placement.new()
		pl.piece = pi
		pl.manual = true
		pl.sheet = maxi(0, int(saved[0]))
		pl.xf = transform_for_anchor(pc, Vector2(saved[1], saved[2]), float(saved[3]))
		lay.placements.append(pl)
		while used.size() <= pl.sheet:
			used.append([])
		used[pl.sheet].append(LayoutUtil.bounds(pl.xf * pc.local_points()).grow(s.gap_mm * 0.5))
		lay.sheet_count = maxi(lay.sheet_count, pl.sheet + 1)

	# 残り: 面積の大きい順
	auto.sort_custom(func(a: int, b: int) -> bool:
		return pat.pieces[a].local_bounds().get_area() > pat.pieces[b].local_bounds().get_area())
	for pi in auto:
		var pc := pat.pieces[pi]
		var pts := pc.local_points()
		var best: Dictionary = {}
		for sh in used.size() + 1:
			var rects: Array = used[sh] if sh < used.size() else []
			for rot in rotations(pc, s):
				var rx := Transform2D(rot, Vector2.ZERO)
				var b := LayoutUtil.bounds(rx * pts)
				var pos: Variant = _find_spot(b.size, rects, area, s.gap_mm)
				if pos == null:
					continue
				var p: Vector2 = pos
				if best.is_empty() or p.y < best.pos.y - 1e-6 or (absf(p.y - best.pos.y) <= 1e-6 and p.x < best.pos.x - 1e-6):
					best = {"pos": p, "xf": Transform2D(0.0, p - b.position) * rx, "size": b.size}
			if not best.is_empty():
				best["sheet"] = sh
				break
		var pl := Placement.new()
		pl.piece = pi
		if best.is_empty():
			lay.unplaced.append(pi)
			lay.placements.append(pl)  # 位置は後で（板の外）
			continue
		pl.sheet = best.sheet
		pl.xf = best.xf
		lay.placements.append(pl)
		while used.size() <= pl.sheet:
			used.append([])
		used[pl.sheet].append(Rect2(best.pos, best.size).grow(s.gap_mm * 0.5))
		lay.sheet_count = maxi(lay.sheet_count, pl.sheet + 1)

	# 入らないパーツは、最後の板の次（空き板の位置）に並べる
	var x := s.margin_mm
	for pl in lay.placements:
		if not lay.unplaced.has(pl.piece):
			continue
		var pc := pat.pieces[pl.piece]
		var b := pc.local_bounds()
		pl.sheet = lay.sheet_count
		pl.xf = Transform2D(0.0, Vector2(x, s.margin_mm) - b.position)
		x += b.size.x + s.gap_mm
	lay.update_flags()
	return lay


## 試す回転角。段目をそろえるなら、段目の向き（180° 周期）を板に合わせる 2 通り
static func rotations(pc: Pattern.Piece, s: BoardSettings) -> Array[float]:
	if s.align_flute and has_folds(pc):
		var r := s.flute_angle() - pc.flute_angle
		return [r, r + PI]
	return [0.0, PI / 2, PI, PI * 1.5]


static func has_folds(pc: Pattern.Piece) -> bool:
	for fd in pc.folds:
		if not fd.is_tab:
			return true
	return false


## 目印（Piece.anchor）が板の上で pos・angle になる変換
static func transform_for_anchor(pc: Pattern.Piece, pos: Vector2, angle: float) -> Transform2D:
	var a := pc.anchor()
	var rot := angle - a.get_rotation()
	var xf := Transform2D(rot, Vector2.ZERO)
	return Transform2D(rot, pos - xf.basis_xform(a.origin))


## 保存用: [板, 目印の x, 目印の y, 目印の角度]
static func anchor_entry(pc: Pattern.Piece, sheet: int, xf: Transform2D) -> Array:
	var a := xf * pc.anchor()
	return [sheet, a.origin.x, a.origin.y, a.get_rotation()]


## 左下から順に空いている位置を探す（候補点 = 余白の角と、置いた矩形の右・上）
static func _find_spot(size: Vector2, rects: Array, area: Rect2, gap: float) -> Variant:
	if size.x > area.size.x + 1e-6 or size.y > area.size.y + 1e-6:
		return null
	var cands: Array[Vector2] = [area.position]
	for r: Rect2 in rects:
		cands.append(Vector2(r.end.x + gap * 0.5, maxf(area.position.y, r.position.y + gap * 0.5)))
		cands.append(Vector2(maxf(area.position.x, r.position.x + gap * 0.5), r.end.y + gap * 0.5))
		cands.append(Vector2(area.position.x, r.end.y + gap * 0.5))
		cands.append(Vector2(r.end.x + gap * 0.5, area.position.y))
	cands.sort_custom(func(a: Vector2, b: Vector2) -> bool: return a.y < b.y or (a.y == b.y and a.x < b.x))
	for c in cands:
		var rect := Rect2(c, size)
		if rect.end.x > area.end.x + 1e-6 or rect.end.y > area.end.y + 1e-6:
			continue
		var hit := false
		var grown := rect.grow(gap * 0.5 - 1e-6)
		for r: Rect2 in rects:
			if grown.intersects(r):
				hit = true
				break
		if not hit:
			return c
	return null


## 重なり・はみ出し・段目のずれを調べ直す（手で動かした後にも呼ぶ）
func update_flags() -> void:
	var sheet_rect := Rect2(Vector2.ZERO, settings.sheet_size())
	var outlines := []
	var boxes: Array[Rect2] = []
	for pl in placements:
		var pc := pattern.pieces[pl.piece]
		var polys: Array[PackedVector2Array] = []
		for o in pc.outlines:
			polys.append(pl.xf * o)
		outlines.append(polys)
		var b := LayoutUtil.bounds(pl.xf * pc.local_points())
		boxes.append(b)
		pl.overlap = false
		pl.outside = pl.sheet >= sheet_count or not _inside(sheet_rect, b)
		pl.flute_off = false
		if settings.align_flute and BoardLayout.has_folds(pc):
			var d := pl.xf.basis_xform(Vector2.from_angle(pc.flute_angle))
			var diff := absf(wrapf(d.angle() - settings.flute_angle(), -PI / 2, PI / 2))
			pl.flute_off = diff > deg_to_rad(10.0)
	for i in placements.size():
		for j in range(i + 1, placements.size()):
			if placements[i].sheet != placements[j].sheet or not boxes[i].intersects(boxes[j]):
				continue
			if _polys_overlap(outlines[i], outlines[j]):
				placements[i].overlap = true
				placements[j].overlap = true


static func _inside(r: Rect2, b: Rect2) -> bool:
	return b.position.x >= r.position.x - 0.01 and b.position.y >= r.position.y - 0.01 \
		and b.end.x <= r.end.x + 0.01 and b.end.y <= r.end.y + 0.01


static func _polys_overlap(a: Array, b: Array) -> bool:
	for pa in a:
		for pb in b:
			for part in Geometry2D.intersect_polygons(pa, pb):
				if absf(OverlapChecker.signed_area(part)) > 0.5:
					return true
	return false


func placement_of(piece_index: int) -> Placement:
	for pl in placements:
		if pl.piece == piece_index:
			return pl
	return null


## 板の使用率（使う板の面積に対するパーツの面積）
func usage() -> float:
	if sheet_count == 0:
		return 0.0
	var a := 0.0
	for pl in placements:
		if pl.sheet < sheet_count:
			a += pattern.pieces[pl.piece].area()
	return a / (sheet_count * settings.sheet_w_mm * settings.sheet_h_mm)


## 問題のある配置の数 {overlap, outside, flute_off}
func problem_counts() -> Dictionary:
	var d := {"overlap": 0, "outside": 0, "flute_off": 0}
	for pl in placements:
		if pl.overlap:
			d.overlap += 1
		if pl.outside:
			d.outside += 1
		if pl.flute_off:
			d.flute_off += 1
	return d


## 板ごとに 1 ページの PrintLayout（画面表示・SVG 出力用）。mirrored なら板ごとに左右反転する
func to_print_layout(ps: PrintSettings, title := "", include_spare := false) -> PrintLayout:
	var lay := PrintLayout.new()
	lay.settings = ps
	lay.pattern = pattern
	lay.mirrored = ps.mirrored()
	lay.title = title
	var size := settings.sheet_size()
	var count := sheet_count + (1 if include_spare else 0)
	for sh in count:
		var page := PrintLayout.Page.new()
		page.size_mm = size
		page.decorations = false
		lay.pages.append(page)
	for pl in placements:
		if pl.sheet >= count:
			continue
		var item := PrintLayout.Item.new()
		item.piece = pattern.pieces[pl.piece]
		item.xf = sheet_to_page(lay.mirrored) * pl.xf
		item.clip = Rect2(Vector2(-1e5, -1e5), Vector2(2e5, 2e5))
		lay.pages[pl.sheet].items.append(item)
	return lay


## 板の座標 → 表示・出力の座標（裏貼りなら左右反転）
func sheet_to_page(mirror: bool) -> Transform2D:
	if not mirror:
		return Transform2D.IDENTITY
	return Transform2D(0.0, Vector2(settings.sheet_w_mm, 0.0)) * PrintLayout.mirror_transform()
