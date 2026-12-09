class_name PatternChecker
extends RefCounted
## 型紙の作りにくい所を探す（警告）。
##   - 最大サイズを超えるパーツ（分割できなかった）
##   - 小さすぎるパーツ（切りにくい・折れない）
##   - 細い面（段ボールは板厚の数倍より細いと折り目が潰れる）
##   - 短い折り線

const LARGE := "large"
const TINY := "tiny"
const NARROW := "narrow"
const SHORT_FOLD := "short_fold"


## [{kind, piece (pieces の番号), face (-1 = パーツ全体), value (mm), text}]
static func check(pat: Pattern) -> Array[Dictionary]:
	var s := pat.settings
	var t := s.thickness()
	var tiny_mm := maxf(12.0, 5.0 * t)
	var narrow_mm := maxf(3.0, 3.0 * t)
	var short_mm := maxf(5.0, 3.0 * t)
	var out: Array[Dictionary] = []
	for pi in pat.pieces.size():
		var pc := pat.pieces[pi]
		var size := pc.local_bounds().size
		if not s.piece_fits(size):
			out.append(_w(LARGE, pi, -1, maxf(size.x, size.y),
				"%s: 最大サイズを超えています（%.0f × %.0f mm）。辺を切って分けてください" % [pc.name, size.x, size.y]))
		if minf(size.x, size.y) < tiny_mm:
			out.append(_w(TINY, pi, -1, minf(size.x, size.y),
				"%s: 小さいパーツです（%.0f × %.0f mm）。切り出しにくいので注意" % [pc.name, size.x, size.y]))
		if t <= 0.0:
			continue
		for f in pc.faces:
			var poly: PackedVector2Array = pc.faces[f]
			if pc.faces.size() < 2:
				break  # 折らない 1 枚もののパーツは細くても問題ない
			var w := min_width(poly)
			if w < narrow_mm:
				out.append(_w(NARROW, pi, f, w, "%s: 細い面があります（幅 %.1f mm）。板厚 %.1f mm では折りにくい" % [pc.name, w, t]))
		for fd in pc.folds:
			if fd.is_tab:
				continue
			var length := fd.a.distance_to(fd.b)
			if length < short_mm:
				out.append(_w(SHORT_FOLD, pi, -1, length, "%s: 短い折り線があります（%.1f mm）" % [pc.name, length]))
				break
	return out


static func _w(kind: String, piece: int, face: int, value: float, text: String) -> Dictionary:
	return {"kind": kind, "piece": piece, "face": face, "value": value, "text": text}


## 多角形の最小幅（凸包の各辺に垂直な方向の厚みの最小値）
static func min_width(poly: PackedVector2Array) -> float:
	var hull := Geometry2D.convex_hull(poly)
	if hull.size() < 3:
		return 0.0
	var best := INF
	for i in hull.size():
		var a := hull[i]
		var b := hull[(i + 1) % hull.size()]
		var d := b - a
		if d.length_squared() < 1e-12:
			continue
		var n := Vector2(-d.y, d.x).normalized()
		var far := 0.0
		for p in hull:
			far = maxf(far, absf((p - a).dot(n)))
		best = minf(best, far)
	return best
