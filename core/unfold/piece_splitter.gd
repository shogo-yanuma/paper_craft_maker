class_name PieceSplitter
extends RefCounted
## 大きすぎるパーツを、折り辺を切って分割する。
##
## パーツの折り辺は全域木なので、1 本切ると必ず 2 つに分かれる。
## 収まらないパーツごとに、切る辺の候補をすべて試して一番よいものを選ぶ:
##   1. 両側とも収まる切り方があれば、その中で大きさの釣り合いが取れていて、曲げ角が大きい（角の）辺
##   2. なければ、収まる側ができるだけ大きくなる辺（大きな塊から順に切り出す）
##   3. それもなければ、大きい側ができるだけ小さくなる辺
## 収まるまで繰り返す。1 枚の面が大きすぎる場合は分割できないので、その面だけを切り離して残す
## （面 1 枚のパーツは「これ以上分けられない」ので収まったものとして扱う）。


## max_size: 収めたい大きさ（モデル単位、向きは問わない）。結果の UnfoldState を返す。
static func split(state: UnfoldState, max_size: Vector2, settings: Unfolder.Settings = null) -> UnfoldState:
	var limit := Vector2(maxf(max_size.x, max_size.y), minf(max_size.x, max_size.y))
	if limit.y <= 0.0:
		return state
	var cuts := state.edge_cut.duplicate()
	var current := state
	# 1 回で 1 本切る。面の数より多くは切れない
	for _iter in state.mesh.faces.size():
		var changed := false
		for isl in current.islands:
			if isl.face_ids.size() < 2 or fits(isl.local_points(), limit):
				continue
			var ei := _best_cut(current, isl, limit)
			if ei < 0:
				continue
			cuts[ei] = 1
			changed = true
		if not changed:
			break
		current = Unfolder.build_from_cuts(state.mesh, cuts, settings)
	return current


## 収まらないパーツ（分割できなかったもの）のパーツ番号
static func oversized(state: UnfoldState, max_size: Vector2) -> PackedInt32Array:
	var limit := Vector2(maxf(max_size.x, max_size.y), minf(max_size.x, max_size.y))
	var out := PackedInt32Array()
	if limit.y <= 0.0:
		return out
	for isl in state.islands:
		if not fits(isl.local_points(), limit):
			out.append(isl.id)
	return out


## 外接矩形が最小になる向きで、limit（x >= y）に収まるか
static func fits(points: PackedVector2Array, limit: Vector2) -> bool:
	var size := oriented_size(points)
	return size.x <= limit.x + 1e-9 and size.y <= limit.y + 1e-9


## 外接矩形が最小になる向きでの大きさ（x >= y）
static func oriented_size(points: PackedVector2Array) -> Vector2:
	if points.size() < 3:
		return Vector2.ZERO
	var s := LayoutUtil.rotated_bounds(points, LayoutUtil.min_area_angle(points)).size
	return Vector2(maxf(s.x, s.y), minf(s.x, s.y))


static func _best_cut(state: UnfoldState, isl: PCIsland, limit: Vector2) -> int:
	var mesh := state.mesh
	# 木構造: 親 → 子
	var children := {}
	for f in isl.face_ids:
		var pe := state.face_parent_edge[f]
		if pe >= 0:
			var parent := mesh.edges[pe].other_face(f)
			if not children.has(parent):
				children[parent] = []
			children[parent].append(f)
	var total_area := 0.0
	for f in isl.face_ids:
		total_area += mesh.faces[f].area

	var best_edge := -1
	var best_score := INF
	for f in isl.face_ids:
		var pe := state.face_parent_edge[f]
		if pe < 0:
			continue
		# f を根とする部分木
		var sub := {}
		var stack: Array = [f]
		var sub_area := 0.0
		while not stack.is_empty():
			var g: int = stack.pop_back()
			sub[g] = true
			sub_area += mesh.faces[g].area
			stack.append_array(children.get(g, []))
		var pa := PackedVector2Array()
		var pb := PackedVector2Array()
		for g in isl.face_ids:
			if sub.has(g):
				pa.append_array(isl.face_2d[g])
			else:
				pb.append_array(isl.face_2d[g])
		var sa := oriented_size(pa)
		var sb := oriented_size(pb)
		# 面 1 枚になる側は、大きくてもこれ以上分けられないので「収まる」とみなす
		var fa := (sa.x <= limit.x and sa.y <= limit.y) or sub.size() == 1
		var fb := (sb.x <= limit.x and sb.y <= limit.y) or sub.size() == isl.face_ids.size() - 1
		var area_a := sub_area / total_area
		var area_b := 1.0 - area_a
		var angle := absf(mesh.edges[pe].dihedral) / PI
		var score: float
		if fa and fb:
			score = absf(area_a - area_b) * 0.5 - angle * 0.3
		elif fa or fb:
			score = 10.0 - (area_a if fa else area_b) - angle * 0.05
		else:
			var ra := maxf(sa.x / limit.x, sa.y / limit.y)
			var rb := maxf(sb.x / limit.x, sb.y / limit.y)
			score = 100.0 + maxf(ra, rb) - angle * 0.05
		if score < best_score:
			best_score = score
			best_edge = pe
	return best_edge
