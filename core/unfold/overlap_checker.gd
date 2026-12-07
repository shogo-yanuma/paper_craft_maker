class_name OverlapChecker
extends RefCounted
## 2D 多角形の重なり判定。辺や頂点で接しているだけの場合は重なりとみなさない。


## a を eps だけ内側に縮めてから b との交差面積を調べる。
static func overlaps(a: PackedVector2Array, b: PackedVector2Array, eps: float) -> bool:
	if not _bounds(a).intersects(_bounds(b), true):
		return false
	var min_area := eps * eps
	for shrunk in Geometry2D.offset_polygon(a, -eps, Geometry2D.JOIN_MITER):
		for r in Geometry2D.intersect_polygons(shrunk, b):
			if absf(signed_area(r)) > min_area:
				return true
	return false


## 符号付き面積（反時計回りが正、y 上向き座標）
static func signed_area(poly: PackedVector2Array) -> float:
	var s := 0.0
	var n := poly.size()
	for i in n:
		var p := poly[i]
		var q := poly[(i + 1) % n]
		s += p.x * q.y - q.x * p.y
	return s * 0.5


static func _bounds(poly: PackedVector2Array) -> Rect2:
	var r := Rect2(poly[0], Vector2.ZERO)
	for p in poly:
		r = r.expand(p)
	return r
