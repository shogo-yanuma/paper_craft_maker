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
	pat.part_names = mesh.groups.duplicate()
	pat.mesh = mesh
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
			var forced: int = s.owner_override.get(ei, -1)
			owner[ei] = forced if mesh.edges[ei].faces.has(forced) else _choose_owner(state, ei, raw, s)
	pat.joint_owner = owner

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
	pat.edge_numbers = edge_number

	# 4〜6. パーツごとに組み立て
	var joint_tabs := {}  # edge → のりしろの多角形（担当面のパーツ座標）
	var per_group := {}   # 部位 → その部位で何枚目か
	var multi := mesh.groups.size() > 1
	for isl in state.islands:
		var piece := _build_piece(state, isl, s, comp, owner, edge_number, pat, joint_tabs)
		var g := mesh.faces[isl.face_ids[0]].group
		piece.group = g
		var n: int = per_group.get(g, 0)
		per_group[g] = n + 1
		piece.index_in_group = n
		if multi:
			piece.name = "%s-%s" % [Pattern.part_prefix(mesh.groups[g], g), Pattern.piece_name(n)]
			for lb in piece.labels:
				if lb.is_piece_name:
					lb.text = piece.name
		pat.pieces.append(piece)

	# 留め穴（相手の面が別パーツのこともあるので、全パーツができてから）
	if s.tie_holes and s.joint == PatternSettings.Joint.GLUE_TAB:
		for ei in joint_tabs:
			_add_tie_holes(state, ei, owner[ei], s, raw, comp, joint_tabs[ei], pat)

	# 向きをそろえて並べる
	var sizes: Array[Vector2] = []
	for p in pat.pieces:
		var has_folds := false
		for fd in p.folds:
			has_folds = has_folds or not fd.is_tab
		p.bake(LayoutUtil.normalize_transform(p.local_points()))
		_fit_name_label(p)
		if not has_folds:
			p.flute_angle = 0.0  # 折り線がなければ長辺方向
		sizes.append(p.local_bounds().size)
	var pos := LayoutUtil.shelf_positions(sizes, s.spacing_mm)
	for i in pat.pieces.size():
		pat.pieces[i].transform = Transform2D(0.0, pos[i])
	return pat


## パーツ名が根の面（最大の面）の幅に収まるよう、文字を小さくする（名前は水平に書く）
static func _fit_name_label(p: Pattern.Piece) -> void:
	var poly: PackedVector2Array = p.faces.get(p.root_face, PackedVector2Array())
	if poly.is_empty():
		return
	var w := LayoutUtil.bounds(poly).size.x
	for lb in p.labels:
		if lb.is_piece_name:
			var per_mm := PrintCanvas.text_width(lb.text, 1.0)
			if per_mm > 0.0:
				lb.size_mm = maxf(3.0, minf(lb.size_mm, w * 0.6 / per_mm))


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
		owner: Dictionary, edge_number: Dictionary, pat: Pattern, joint_tabs: Dictionary) -> Pattern.Piece:
	var mesh := state.mesh
	var thr := deg_to_rad(s.fold_threshold_deg)
	var piece := Pattern.Piece.new()
	piece.id = isl.id
	piece.island_id = isl.id
	piece.name = Pattern.piece_name(isl.id)
	piece.root_face = isl.face_ids[0]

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
				piece.tab_edges.append(ei)
				joint_tabs[ei] = kept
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
			var label_depth := s.label_size_mm * 0.9 + 1.0
			if s.tie_holes and s.joint == PatternSettings.Joint.GLUE_TAB:
				# 留め穴（辺から のりしろ幅/2 付近）より奥に置く
				label_depth = s.tab_width_mm * 0.5 + s.hole_diameter_mm * 0.5 + s.label_size_mm * 0.7 + 1.5
			lb.pos = (a + b) * 0.5 - Poly2D.outward_normal(a, b) * label_depth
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


## 結束バンド用の穴を、のりしろと相手の面の重なる位置に開ける。
## 断面で考える（辺に垂直な面）: 担当面 A の付け根は辺から A の内側へ sA（= 厚み補正量）の位置。
## のりしろは φ 折られて相手 B の内面に沿うので、付け根から q の点は B 上で辺から q − sA·cos φ の位置に来る。
static func _add_tie_holes(state: UnfoldState, ei: int, f: int, s: PatternSettings, raw: Dictionary,
		comp: Dictionary, tab: PackedVector2Array, pat: Pattern) -> void:
	var mesh := state.mesh
	var e := mesh.edges[ei]
	var g := e.other_face(f)
	var sa := s.board.cut_offsets(e.dihedral, s.thickness()).x
	var cos_phi := cos(absf(e.dihedral))
	var r := s.hole_diameter_mm * 0.5

	# 担当面の辺（補正前）: verts[i] → verts[i+1]
	var i := mesh.face_edges[f].find(ei)
	var rf: PackedVector2Array = raw[f]
	var fa := rf[i]
	var fb := rf[(i + 1) % rf.size()]
	var length := fa.distance_to(fb)
	var u := (fb - fa) / length
	var n_out := Poly2D.outward_normal(fa, fb)
	# 相手の面の同じ辺（向きは逆）。担当面の verts[i] は相手の辺の終点側
	var j := mesh.face_edges[g].find(ei)
	var rg: PackedVector2Array = raw[g]
	var ga := rg[j]
	var gb := rg[(j + 1) % rg.size()]
	var start_g := gb if mesh.faces[g].verts[(j + 1) % rg.size()] == mesh.faces[f].verts[i] else ga
	var ug := ((ga if start_g == gb else gb) - start_g) / length
	var n_in_g := -Poly2D.outward_normal(ga, gb)

	# のりしろの奥行きの中央。三角形のりしろでは実際の高さに合わせる
	var depth := 0.0
	for p in tab:
		depth = maxf(depth, (p - fa).dot(n_out) + sa)
	var q := depth * 0.5
	var inset := s.tab_width_mm / tan(deg_to_rad(clampf(s.tab_angle_deg, 10.0, 89.0)))
	var margin := maxf(inset, r + 2.0) + s.hole_pair_gap_mm * 0.5
	var usable := length - 2.0 * margin
	if usable < 0.0:
		if length < s.hole_pair_gap_mm + 2.0 * (r + 1.0):
			return
		usable = 0.0
		margin = length * 0.5
	var count := maxi(1, roundi(usable / s.hole_spacing_mm) + 1) if usable > 0.0 else 1
	var tab_shrunk := Geometry2D.offset_polygon(tab, -(r + 0.5))
	var other_shrunk := Geometry2D.offset_polygon(comp[g], -(r + 0.5))
	var owner_piece := pat.pieces[state.face_island[f]]
	var other_piece := pat.pieces[state.face_island[g]]

	for k in count:
		var sc := margin + (usable * k / float(count - 1) if count > 1 else usable * 0.5)
		var pair_a := PackedVector2Array()
		var pair_b := PackedVector2Array()
		for dsg in [-0.5, 0.5]:
			var sp: float = sc + dsg * s.hole_pair_gap_mm
			pair_a.append(fa + u * sp + n_out * (q - sa))
			pair_b.append(start_g + ug * sp + n_in_g * (q - sa * cos_phi))
		if not (_all_inside(pair_a, tab_shrunk) and _all_inside(pair_b, other_shrunk)):
			continue
		owner_piece.holes_tie.append_array(pair_a)
		other_piece.holes_tie.append_array(pair_b)
		pat.tie_pairs += 1


static func _all_inside(pts: PackedVector2Array, polys: Array[PackedVector2Array]) -> bool:
	for p in pts:
		var ok := false
		for poly in polys:
			if Geometry2D.is_point_in_polygon(p, poly):
				ok = true
				break
		if not ok:
			return false
	return true


## 同じ線分（向き問わず）がすでにあるか。両側の面から同じ切り込みが見つかるため。
static func _has_segment(segs: Array[PackedVector2Array], a: Vector2, b: Vector2) -> bool:
	for sg in segs:
		if (sg[0].distance_to(a) < 0.05 and sg[1].distance_to(b) < 0.05) 				or (sg[0].distance_to(b) < 0.05 and sg[1].distance_to(a) < 0.05):
			return true
	return false


static func _vertex_pos(mesh: PCMesh, face: int, vertex: int, polys: Dictionary) -> Vector2:
	return (polys[face] as PackedVector2Array)[mesh.faces[face].verts.find(vertex)]
