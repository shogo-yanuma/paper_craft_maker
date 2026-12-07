class_name PatternBuilder
extends RefCounted
## UnfoldState（どこで切って、どう並べるか）から、段ボール用の型紙（mm）を作る。
##
##   1. パーツごとに面を mm で並べ直す。折り辺では折り代補正だけ子の面をずらす
##   2. 切る辺ごとに「担当面」（のりしろが付き、厚み補正を受ける側）を決める
##   3. 面の多角形を、切る辺だけ厚み補正量ずらす
##   4. のりしろを付け、他の面と重なる部分を削る
##   5. 面・折り代の隙間・のりしろを合成して外周の切り取り線を作る
##   6. 折り線・辺番号・パーツ名を付け、向きをそろえて並べる

## 面同士を確実につなげるための膨らませ量（mm）
const UNION_GROW := 0.02


static func build(state: UnfoldState, s: PatternSettings) -> Pattern:
	var mesh := state.mesh
	var pat := Pattern.new()
	pat.settings = s
	pat.scale = s.scale_for(mesh)
	var t := s.thickness()

	# 1. mm で再配置（折り代補正込み）
	var raw := {}  # face → 補正前の多角形（パーツ内座標）
	for isl in state.islands:
		_place_island(state, isl, pat.scale, s, t, raw)

	# 2. 切る辺の担当面
	var owner := {}  # edge → face
	for ei in mesh.edges.size():
		if _is_joint(state, ei, raw):
			owner[ei] = _choose_owner(state, ei, raw, s)

	# 3. 厚み補正
	var comp := {}  # face → 補正後の多角形
	for f in raw:
		var fe := mesh.face_edges[f]
		var d := PackedFloat32Array()
		d.resize(fe.size())
		for i in fe.size():
			var ei := fe[i]
			if owner.has(ei):
				var offs := s.board.cut_offsets(mesh.edges[ei].dihedral, t)
				d[i] = offs.x if owner[ei] == f else offs.y
		comp[f] = Poly2D.offset_sides(raw[f], d)

	# 辺番号（パーツ順 → 辺順）
	var edge_number := {}
	for isl in state.islands:
		for f in isl.face_ids:
			for ei in mesh.face_edges[f]:
				if owner.has(ei) and not edge_number.has(ei):
					edge_number[ei] = edge_number.size() + 1
	pat.edge_label_count = edge_number.size()

	# 4〜6. パーツごとに組み立て
	for isl in state.islands:
		pat.pieces.append(_build_piece(state, isl, s, comp, owner, edge_number, pat))

	# 向きをそろえて並べる
	var sizes: Array[Vector2] = []
	for p in pat.pieces:
		var has_folds := false
		for fd in p.folds:
			has_folds = has_folds or not fd.is_tab
		p.bake(LayoutUtil.normalize_transform(p.local_points()))
		if not has_folds:
			p.flute_angle = 0.0  # 折り線がなければ長辺方向
		sizes.append(p.local_bounds().size)
	var pos := LayoutUtil.shelf_positions(sizes, s.spacing_mm)
	for i in pat.pieces.size():
		pat.pieces[i].transform = Transform2D(0.0, pos[i])
	return pat


## 2 面の間で、両側とも展開済みの切る辺（= 接合部）か
static func _is_joint(state: UnfoldState, ei: int, raw: Dictionary) -> bool:
	var e := state.mesh.edges[ei]
	return state.is_cut(ei) and e.is_manifold() and e.consistent \
		and raw.has(e.faces[0]) and raw.has(e.faces[1])


static func _place_island(state: UnfoldState, isl: PCIsland, scale: float, s: PatternSettings, t: float, raw: Dictionary) -> void:
	var mesh := state.mesh
	var thr := deg_to_rad(s.fold_threshold_deg)
	var children := {}
	var root := -1
	for f in isl.face_ids:
		var pe := state.face_parent_edge[f]
		if pe < 0:
			root = f
		else:
			var parent := mesh.edges[pe].other_face(f)
			if not children.has(parent):
				children[parent] = []
			children[parent].append(f)

	raw[root] = Unfolder.local_coords(mesh, root, scale)
	var queue: Array[int] = [root]
	var head := 0
	while head < queue.size():
		var p: int = queue[head]
		head += 1
		for c in children.get(p, []):
			var pe := state.face_parent_edge[c]
			var poly := Unfolder.place_child(mesh, c, pe, p, raw[p], scale)
			var dihedral := mesh.edges[pe].dihedral
			if absf(dihedral) > thr:
				var shift := s.board.fold_shift(dihedral, t)
				if shift != 0.0:
					var side := mesh.face_edges[p].find(pe)
					var pp: PackedVector2Array = raw[p]
					var a := pp[side]
					var b := pp[(side + 1) % pp.size()]
					# 親の内側へ shift だけ寄せる（正 = 重なる）
					poly = Transform2D(0.0, -Poly2D.outward_normal(a, b) * shift) * poly
			raw[c] = poly
			queue.append(c)


## のりしろがより多く残る側を担当面にする（同程度なら faces[0]）。
static func _choose_owner(state: UnfoldState, ei: int, raw: Dictionary, s: PatternSettings) -> int:
	var e := state.mesh.edges[ei]
	var best := e.faces[0]
	var best_score := -1.0
	for f in e.faces:
		var poly: PackedVector2Array = raw[f]
		var side := state.mesh.face_edges[f].find(ei)
		var tab := tab_polygon(poly[side], poly[(side + 1) % poly.size()], s)
		if tab.is_empty():
			continue
		var others: Array[PackedVector2Array] = []
		for g in state.islands[state.face_island[f]].face_ids:
			if g != f:
				others.append(raw[g])
		var kept := Poly2D.clip_keep_largest(tab, others)
		var score := absf(OverlapChecker.signed_area(kept)) / absf(OverlapChecker.signed_area(tab))
		if score > best_score + 0.05:
			best_score = score
			best = f
	return best


## 辺 a→b（反時計回りの多角形の辺）の外側に付く台形ののりしろ。短い辺では三角形。
static func tab_polygon(a: Vector2, b: Vector2, s: PatternSettings) -> PackedVector2Array:
	var length := a.distance_to(b)
	if length < 1e-6:
		return PackedVector2Array()
	var u := (b - a) / length
	var n := Poly2D.outward_normal(a, b)
	var h := s.tab_width_mm
	var inset := h / tan(deg_to_rad(clampf(s.tab_angle_deg, 10.0, 89.0)))
	if length - 2.0 * inset > 0.5:
		return PackedVector2Array([a, a + n * h + u * inset, b + n * h - u * inset, b])
	# 三角形（高さは辺の長さに合わせて低くする）
	var hh := minf(h, length * 0.5 * tan(deg_to_rad(s.tab_angle_deg)))
	return PackedVector2Array([a, (a + b) * 0.5 + n * hh, b])


static func _build_piece(state: UnfoldState, isl: PCIsland, s: PatternSettings, comp: Dictionary,
		owner: Dictionary, edge_number: Dictionary, pat: Pattern) -> Pattern.Piece:
	var mesh := state.mesh
	var thr := deg_to_rad(s.fold_threshold_deg)
	var piece := Pattern.Piece.new()
	piece.id = isl.id
	piece.island_id = isl.id
	piece.name = Pattern.piece_name(isl.id)

	var face_polys: Array[PackedVector2Array] = []
	for f in isl.face_ids:
		piece.faces[f] = comp[f]
		face_polys.append(comp[f])

	# 折り線と、折り代補正でできた隙間・重なりを埋める帯
	var bridges: Array[PackedVector2Array] = []
	for f in isl.face_ids:
		var pe := state.face_parent_edge[f]
		if pe < 0:
			continue
		var parent := mesh.edges[pe].other_face(f)
		var e := mesh.edges[pe]
		var pa := _vertex_pos(mesh, parent, e.v0, comp)
		var pb := _vertex_pos(mesh, parent, e.v1, comp)
		var ca := _vertex_pos(mesh, f, e.v0, comp)
		var cb := _vertex_pos(mesh, f, e.v1, comp)
		if pa.distance_to(ca) > 1e-4 or pb.distance_to(cb) > 1e-4:
			bridges.append(PackedVector2Array([pa, pb, cb, ca]))
		if absf(e.dihedral) > thr:
			var fd := Pattern.Fold.new()
			fd.a = (pa + ca) * 0.5
			fd.b = (pb + cb) * 0.5
			fd.kind = Pattern.FoldKind.MOUNTAIN if e.dihedral > 0.0 else Pattern.FoldKind.VALLEY
			fd.angle_deg = rad_to_deg(absf(e.dihedral))
			piece.folds.append(fd)

	# 段目の向き: 折り線の方向の長さ加重平均（向きは 180° 周期なので角度を 2 倍して平均）
	var sum := Vector2.ZERO
	for fd in piece.folds:
		var d := fd.b - fd.a
		sum += Vector2.from_angle(2.0 * d.angle()) * d.length()
	piece.flute_angle = 0.5 * sum.angle() if sum.length() > 1e-6 else 0.0

	# のりしろ
	var tab_sides := {}  # Vector2i(face, side) → true（のりしろの付け根）
	if s.joint == PatternSettings.Joint.GLUE_TAB:
		for f in isl.face_ids:
			var fe := mesh.face_edges[f]
			var poly: PackedVector2Array = comp[f]
			for i in fe.size():
				var ei := fe[i]
				if not owner.has(ei) or owner[ei] != f:
					continue
				var a := poly[i]
				var b := poly[(i + 1) % poly.size()]
				var tab := tab_polygon(a, b, s)
				if tab.is_empty():
					continue
				var blockers: Array[PackedVector2Array] = []
				blockers.append_array(face_polys)
				blockers.append_array(piece.tabs)
				var kept := Poly2D.clip_keep_largest(tab, blockers)
				if absf(OverlapChecker.signed_area(kept)) < s.tab_min_keep * absf(OverlapChecker.signed_area(tab)):
					pat.dropped_tabs += 1
					continue
				piece.tabs.append(kept)
				pat.tab_count += 1
				tab_sides[Vector2i(f, i)] = true
				var fd := Pattern.Fold.new()
				fd.a = a
				fd.b = b
				var dh := mesh.edges[ei].dihedral
				fd.kind = Pattern.FoldKind.MOUNTAIN if dh >= 0.0 else Pattern.FoldKind.VALLEY
				fd.angle_deg = rad_to_deg(absf(dh))
				fd.is_tab = true
				piece.folds.append(fd)

	# 外周
	var all_polys: Array[PackedVector2Array] = []
	all_polys.append_array(face_polys)
	all_polys.append_array(bridges)
	all_polys.append_array(piece.tabs)
	var u := Poly2D.union_all(all_polys, UNION_GROW)
	piece.outlines = u.outers
	piece.holes = u.holes

	# パーツ内部に埋もれた切る辺 = 切り込み
	for f in isl.face_ids:
		var fe := mesh.face_edges[f]
		var poly: PackedVector2Array = comp[f]
		for i in fe.size():
			var ei := fe[i]
			if not state.is_cut(ei) or tab_sides.has(Vector2i(f, i)):
				continue
			var a := poly[i]
			var b := poly[(i + 1) % poly.size()]
			var probe := (a + b) * 0.5 + Poly2D.outward_normal(a, b) * 0.2
			if Poly2D.point_in_region(probe, piece.outlines, piece.holes) and not _has_segment(piece.slits, a, b):
				piece.slits.append(PackedVector2Array([a, b]))

	# 辺番号（面の内側、辺に沿って）
	for f in isl.face_ids:
		var fe := mesh.face_edges[f]
		var poly: PackedVector2Array = comp[f]
		for i in fe.size():
			var ei := fe[i]
			if not edge_number.has(ei):
				continue
			var a := poly[i]
			var b := poly[(i + 1) % poly.size()]
			var lb := Pattern.TextLabel.new()
			lb.text = str(edge_number[ei])
			lb.size_mm = s.label_size_mm
			lb.pos = (a + b) * 0.5 - Poly2D.outward_normal(a, b) * (s.label_size_mm * 0.9 + 1.0)
			lb.angle = Pattern.upright((b - a).angle())
			piece.labels.append(lb)

	# パーツ名（最大の面の中央）
	var big := isl.face_ids[0]
	for f in isl.face_ids:
		if mesh.faces[f].area > mesh.faces[big].area:
			big = f
	var name_lb := Pattern.TextLabel.new()
	name_lb.text = piece.name
	name_lb.is_piece_name = true
	var fb := LayoutUtil.bounds(comp[big])
	name_lb.size_mm = clampf(minf(fb.size.x, fb.size.y) * 0.25, 5.0, 20.0)
	name_lb.pos = Poly2D.centroid(comp[big])
	piece.labels.append(name_lb)
	return piece


## 同じ線分（向き問わず）がすでにあるか。両側の面から同じ切り込みが見つかるため。
static func _has_segment(segs: Array[PackedVector2Array], a: Vector2, b: Vector2) -> bool:
	for sg in segs:
		if (sg[0].distance_to(a) < 0.05 and sg[1].distance_to(b) < 0.05) 				or (sg[0].distance_to(b) < 0.05 and sg[1].distance_to(a) < 0.05):
			return true
	return false


static func _vertex_pos(mesh: PCMesh, face: int, vertex: int, polys: Dictionary) -> Vector2:
	return (polys[face] as PackedVector2Array)[mesh.faces[face].verts.find(vertex)]
