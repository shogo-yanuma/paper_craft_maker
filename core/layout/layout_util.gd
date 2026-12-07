class_name LayoutUtil
extends RefCounted
## パーツの向きそろえと簡易配置（y 上向き座標）。本格的な配置は M6。


## 外接矩形の面積が最小、かつ横長になる回転角。
static func min_area_angle(points: PackedVector2Array) -> float:
	if points.size() < 3:
		return 0.0
	var hull := Geometry2D.convex_hull(points)
	var best_angle := 0.0
	var best_area := INF
	for i in hull.size():
		var d := hull[(i + 1) % hull.size()] - hull[i]
		if d.length_squared() < 1e-18:
			continue
		var a := -d.angle()
		var area := rotated_bounds(hull, a).get_area()
		if area < best_area - 1e-9:
			best_area = area
			best_angle = a
	var rb := rotated_bounds(hull, best_angle)
	if rb.size.y > rb.size.x:
		best_angle += PI / 2
	return best_angle


static func rotated_bounds(pts: PackedVector2Array, angle: float) -> Rect2:
	var r := Rect2(pts[0].rotated(angle), Vector2.ZERO)
	for p in pts:
		r = r.expand(p.rotated(angle))
	return r


static func bounds(pts: PackedVector2Array) -> Rect2:
	if pts.is_empty():
		return Rect2()
	var r := Rect2(pts[0], Vector2.ZERO)
	for p in pts:
		r = r.expand(p)
	return r


## 回転して原点（左下）に寄せる変換。
static func normalize_transform(points: PackedVector2Array) -> Transform2D:
	var rot := Transform2D(min_area_angle(points), Vector2.ZERO)
	var b := bounds(rot * points)
	return Transform2D(0.0, -b.position) * rot


## 高さ順に左から並べ、幅を超えたら下の段へ。各矩形の左下の位置を返す（入力順）。
static func shelf_positions(sizes: Array[Vector2], spacing: float) -> PackedVector2Array:
	var total_area := 0.0
	var max_w := 0.0
	for s in sizes:
		total_area += s.x * s.y
		max_w = maxf(max_w, s.x)
	var row_width := maxf(max_w, sqrt(total_area) * 1.6)

	var order := range(sizes.size())
	order.sort_custom(func(a: int, b: int) -> bool: return sizes[a].y > sizes[b].y)
	var out := PackedVector2Array()
	out.resize(sizes.size())
	var x := 0.0
	var y := 0.0
	var row_h := 0.0
	for i in order:
		var size := sizes[i]
		if x > 0.0 and x + size.x > row_width:
			x = 0.0
			y -= row_h + spacing
			row_h = 0.0
		out[i] = Vector2(x, y - size.y)
		x += size.x + spacing
		row_h = maxf(row_h, size.y)
	return out
