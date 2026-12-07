class_name Poly2D
extends RefCounted
## 2D 多角形の補助関数（y 上向き、反時計回り = 表）。


## 辺ごとに異なる距離だけ内側へずらした多角形。d[i] は poly[i]→poly[i+1] の辺の移動量（内側へ正）。
## 頂点数と並びは変わらない（辺 i は結果でも辺 i）。
static func offset_sides(poly: PackedVector2Array, d: PackedFloat32Array) -> PackedVector2Array:
	var n := poly.size()
	var out := PackedVector2Array()
	out.resize(n)
	for i in n:
		var j := (i - 1 + n) % n  # 頂点 i の手前の辺
		var uj := (poly[i] - poly[j]).normalized()
		var ui := (poly[(i + 1) % n] - poly[i]).normalized()
		var nj := Vector2(-uj.y, uj.x)  # 内向き法線（進行方向の左）
		var ni := Vector2(-ui.y, ui.x)
		if d[j] == 0.0 and d[i] == 0.0:
			out[i] = poly[i]
			continue
		var pj := poly[j] + nj * d[j]
		var pi := poly[i] + ni * d[i]
		var hit: Variant = null
		if absf(uj.cross(ui)) > 1e-6:
			hit = Geometry2D.line_intersects_line(pj, uj, pi, ui)
		if hit == null:
			# 平行（一直線上の頂点）: 両側の移動量の平均で法線方向に動かす
			out[i] = poly[i] + ni * (d[j] + d[i]) * 0.5
		else:
			out[i] = hit
	return out


## 外向き法線（反時計回りの多角形の辺 a→b）
static func outward_normal(a: Vector2, b: Vector2) -> Vector2:
	var u := (b - a).normalized()
	return Vector2(u.y, -u.x)


## 多角形群の和集合。戻り値 {"outers": Array[PackedVector2Array], "holes": Array[PackedVector2Array]}
## 入力は辺で接するだけでもつながるよう、grow だけ膨らませてから合成する。
static func union_all(polys: Array[PackedVector2Array], grow: float) -> Dictionary:
	var pending: Array[PackedVector2Array] = []
	for p in polys:
		if p.size() < 3:
			continue
		for g in Geometry2D.offset_polygon(p, grow, Geometry2D.JOIN_MITER):
			pending.append(g)
	var outers: Array[PackedVector2Array] = []
	var holes: Array[PackedVector2Array] = []
	if pending.is_empty():
		return {"outers": outers, "holes": holes}

	var outer: PackedVector2Array = pending.pop_front()
	var progress := true
	while progress and not pending.is_empty():
		progress = false
		var rest: Array[PackedVector2Array] = []
		for p in pending:
			var res := Geometry2D.merge_polygons(outer, p)
			var main := _largest(res)
			if res.size() >= 2 and _count_same_sign(res, main) >= 2:
				rest.append(p)  # まだ離れている。後でもう一度
				continue
			progress = true
			# 既存の穴から p を除く
			var new_holes: Array[PackedVector2Array] = []
			for h in holes:
				for c in Geometry2D.clip_polygons(h, p):
					if absf(OverlapChecker.signed_area(c)) > grow * grow:
						new_holes.append(c)
			var main_sign := signf(OverlapChecker.signed_area(main))
			for r in res:
				if r != main and signf(OverlapChecker.signed_area(r)) != main_sign:
					new_holes.append(r)
			holes = new_holes
			outer = main
		pending = rest
	outers.append(outer)
	outers.append_array(pending)  # 最後までつながらなかったもの
	return {"outers": outers, "holes": holes}


static func _largest(polys: Array[PackedVector2Array]) -> PackedVector2Array:
	var best := PackedVector2Array()
	var best_a := -1.0
	for p in polys:
		var a := absf(OverlapChecker.signed_area(p))
		if a > best_a:
			best_a = a
			best = p
	return best


static func _count_same_sign(polys: Array[PackedVector2Array], ref: PackedVector2Array) -> int:
	var s := signf(OverlapChecker.signed_area(ref))
	var n := 0
	for p in polys:
		if signf(OverlapChecker.signed_area(p)) == s:
			n += 1
	return n


## poly から cutters をすべて差し引き、最大の断片を返す。
static func clip_keep_largest(poly: PackedVector2Array, cutters: Array[PackedVector2Array]) -> PackedVector2Array:
	var cur := poly
	for c in cutters:
		if cur.size() < 3:
			break
		if not LayoutUtil.bounds(cur).intersects(LayoutUtil.bounds(c)):
			continue
		var parts := Geometry2D.clip_polygons(cur, c)
		# 穴（向きが逆）は除外して最大の外形を選ぶ
		var s := signf(OverlapChecker.signed_area(cur))
		var best := PackedVector2Array()
		var best_a := 0.0
		for p in parts:
			var a := OverlapChecker.signed_area(p)
			if signf(a) == s and absf(a) > best_a:
				best_a = absf(a)
				best = p
		cur = best
	return cur


static func centroid(poly: PackedVector2Array) -> Vector2:
	var c := Vector2.ZERO
	for p in poly:
		c += p
	return c / maxf(1.0, poly.size())


static func point_in_region(pt: Vector2, outers: Array[PackedVector2Array], holes: Array[PackedVector2Array]) -> bool:
	var inside := false
	for o in outers:
		if Geometry2D.is_point_in_polygon(pt, o):
			inside = true
			break
	if not inside:
		return false
	for h in holes:
		if Geometry2D.is_point_in_polygon(pt, h):
			return false
	return true
