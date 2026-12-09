class_name Unfolder
extends RefCounted
## 自動展開。
##
## 貪欲な島成長法:
##   1. まだ展開していない面のうち最大のものを種にしてパーツを作る
##   2. パーツの外周にある「折れる辺」のうち、コストが最小の辺の先の面を共有辺まわりに倒して配置
##   3. パーツ内の既存の面と重なるなら、その辺は切る（候補から外す）
##   4. 候補がなくなったら次のパーツへ
## 折り辺はパーツごとに全域木になる。コストは「曲げ角が小さく、辺が長い」ほど低い。


class Settings:
	extends RefCounted
	## これより急な折り目（曲げ角）は折らずに切る。段ボールは鋭角に折れないため。
	var max_fold_angle_deg: float = 120.0
	## コストの重み: 曲げ角（0〜π を 0〜1 に正規化）
	var angle_weight: float = 1.0
	## コストの重み: 辺の長さ（最長辺を 1 に正規化、長いほど優先）
	var length_weight: float = 0.5
	## パーツ同士の間隔（バウンディングボックス対角線長に対する比）
	var spacing_ratio: float = 0.04


## 重なり判定の作業スケール。対角線長をこの値に正規化して判定する（Clipper の精度対策）。
const WORK_SIZE := 1000.0
const WORK_EPS := 0.01


static func unfold(mesh: PCMesh, settings: Settings = null) -> UnfoldState:
	if settings == null:
		settings = Settings.new()
	var state := UnfoldState.new()
	state.mesh = mesh
	var nf := mesh.faces.size()
	var ne := mesh.edges.size()
	state.edge_cut.resize(ne)
	state.edge_cut.fill(1)
	state.face_island.resize(nf)
	state.face_island.fill(-1)
	state.face_parent_edge.resize(nf)
	state.face_parent_edge.fill(-1)

	var diag := maxf(mesh.get_aabb().size.length(), 1e-9)
	var work_scale := WORK_SIZE / diag
	var costs := _edge_costs(mesh, settings)

	# 大きい面から順に種にする
	var order := range(nf)
	order.sort_custom(func(a: int, b: int) -> bool: return mesh.faces[a].area > mesh.faces[b].area)

	for seed in order:
		if state.face_island[seed] >= 0:
			continue
		if mesh.faces[seed].normal == Vector3.ZERO:
			continue
		_grow_island(state, seed, costs, work_scale)

	# どこで切るかだけを結果とし、配置は build_from_cuts で作り直す（編集時と同じ結果にするため）
	return build_from_cuts(mesh, state.edge_cut, settings)


## 「どの辺を切るか」から展開結果を作る。折る辺でつながった面の集まりがパーツになる。
## 折る辺が輪を作っていたら、輪を閉じる辺は切る。パーツ内の重なりは調べない（island_overlaps で確認）。
static func build_from_cuts(mesh: PCMesh, edge_cut: PackedByteArray, settings: Settings = null) -> UnfoldState:
	if settings == null:
		settings = Settings.new()
	var state := UnfoldState.new()
	state.mesh = mesh
	var nf := mesh.faces.size()
	state.edge_cut = edge_cut.duplicate()
	state.face_island.resize(nf)
	state.face_island.fill(-1)
	state.face_parent_edge.resize(nf)
	state.face_parent_edge.fill(-1)
	# 折れない辺（境界・非多様体・向き不揃い・展開できない面）は必ず切る
	for ei in mesh.edges.size():
		var e := mesh.edges[ei]
		if not e.is_manifold() or not e.consistent \
				or mesh.faces[e.faces[0]].normal == Vector3.ZERO or mesh.faces[e.faces[1]].normal == Vector3.ZERO:
			state.edge_cut[ei] = 1

	# 折る辺でつながった成分を、小さい面番号から順に見つける（パーツの順番を安定させる）
	var comp := PackedInt32Array()
	comp.resize(nf)
	comp.fill(-1)
	var components: Array[PackedInt32Array] = []
	for f0 in nf:
		if comp[f0] >= 0:
			continue
		if mesh.faces[f0].normal == Vector3.ZERO:
			state.skipped_faces.append(f0)
			continue
		var members := PackedInt32Array([f0])
		comp[f0] = components.size()
		var head := 0
		while head < members.size():
			var f := members[head]
			head += 1
			for ei in mesh.face_edges[f]:
				if state.edge_cut[ei]:
					continue
				var o := mesh.edges[ei].other_face(f)
				if o >= 0 and comp[o] < 0:
					comp[o] = components.size()
					members.append(o)
		components.append(members)
	# 部位 → 最小の面番号 の順
	var order := range(components.size())
	order.sort_custom(func(a: int, b: int) -> bool:
		var ga := mesh.faces[components[a][0]].group
		var gb := mesh.faces[components[b][0]].group
		return ga < gb if ga != gb else components[a][0] < components[b][0])

	for ci in order:
		var members: PackedInt32Array = components[ci]
		var isl := PCIsland.new()
		isl.id = state.islands.size()
		state.islands.append(isl)
		# 根: 最大の面
		var root := members[0]
		for f in members:
			if mesh.faces[f].area > mesh.faces[root].area + 1e-9:
				root = f
		isl.face_ids.append(root)
		isl.face_2d[root] = local_coords(mesh, root)
		state.face_island[root] = isl.id
		var queue := PackedInt32Array([root])
		var head := 0
		while head < queue.size():
			var f := queue[head]
			head += 1
			for ei in mesh.face_edges[f]:
				if state.edge_cut[ei]:
					continue
				var o := mesh.edges[ei].other_face(f)
				if o < 0:
					continue
				if state.face_island[o] >= 0:
					if state.face_parent_edge[f] != ei:
						state.edge_cut[ei] = 1  # 輪を閉じる辺
					continue
				isl.face_ids.append(o)
				isl.face_2d[o] = place_child(mesh, o, ei, f, isl.face_2d[f])
				state.face_island[o] = isl.id
				state.face_parent_edge[o] = ei
				queue.append(o)

	var diag := maxf(mesh.get_aabb().size.length(), 1e-9)
	for isl in state.islands:
		_orient_island(isl)
	_shelf_layout(state, diag * settings.spacing_ratio)
	return state


## パーツ内で面が重なっているか
static func island_overlaps(state: UnfoldState, isl: PCIsland) -> bool:
	var diag := maxf(state.mesh.get_aabb().size.length(), 1e-9)
	var work := Transform2D().scaled(Vector2.ONE * WORK_SIZE / diag)
	var polys: Array[PackedVector2Array] = []
	var boxes: Array[Rect2] = []
	for f in isl.face_ids:
		var p := work * isl.local_polygon(f)
		polys.append(p)
		boxes.append(LayoutUtil.bounds(p))
	for a in polys.size():
		for b in range(a + 1, polys.size()):
			if boxes[a].intersects(boxes[b]) and OverlapChecker.overlaps(polys[a], polys[b], WORK_EPS):
				return true
	return false


## 折れない辺は INF。
static func _edge_costs(mesh: PCMesh, s: Settings) -> PackedFloat32Array:
	var max_angle := deg_to_rad(s.max_fold_angle_deg)
	var max_len := 1e-9
	for i in mesh.edges.size():
		max_len = maxf(max_len, mesh.edge_length(i))
	var costs := PackedFloat32Array()
	costs.resize(mesh.edges.size())
	for i in mesh.edges.size():
		var e := mesh.edges[i]
		if not e.is_manifold() or not e.consistent or absf(e.dihedral) > max_angle:
			costs[i] = INF
			continue
		costs[i] = s.angle_weight * absf(e.dihedral) / PI - s.length_weight * mesh.edge_length(i) / max_len
	return costs


static func _grow_island(state: UnfoldState, seed: int, costs: PackedFloat32Array, work_scale: float) -> void:
	var mesh := state.mesh
	var isl := PCIsland.new()
	isl.id = state.islands.size()
	state.islands.append(isl)

	var work_xf := Transform2D().scaled(Vector2(work_scale, work_scale))
	var work_polys: Array[PackedVector2Array] = []

	var add_face := func(f: int, poly: PackedVector2Array) -> void:
		isl.face_ids.append(f)
		isl.face_2d[f] = poly
		state.face_island[f] = isl.id
		work_polys.append(work_xf * poly)

	add_face.call(seed, local_coords(mesh, seed))

	# 候補: Vector2i(辺, 配置済みの面)
	var frontier: Array[Vector2i] = []
	var push_frontier := func(f: int) -> void:
		for ei in mesh.face_edges[f]:
			if costs[ei] == INF:
				continue
			var other := mesh.edges[ei].other_face(f)
			if other >= 0 and state.face_island[other] < 0:
				frontier.append(Vector2i(ei, f))
	push_frontier.call(seed)

	while not frontier.is_empty():
		# 最小コストの候補を取り出す（面数は数百程度なので線形探索で十分）
		var best := -1
		for i in frontier.size():
			if best < 0 or costs[frontier[i].x] < costs[frontier[best].x]:
				best = i
		var cand := frontier[best]
		frontier.remove_at(best)
		var ei := cand.x
		var parent := cand.y
		var child := mesh.edges[ei].other_face(parent)
		if state.face_island[child] >= 0:
			continue

		var poly := place_child(mesh, child, ei, parent, isl.face_2d[parent])
		var work_poly := work_xf * poly
		var hit := false
		for wp in work_polys:
			if OverlapChecker.overlaps(work_poly, wp, WORK_EPS):
				hit = true
				break
		if hit:
			continue  # この辺は切ったまま。child は別の辺から、または別パーツとして配置される

		add_face.call(child, poly)
		state.edge_cut[ei] = 0
		state.face_parent_edge[child] = ei
		push_frontier.call(child)


## 面をその平面上の 2D 座標（等長）に写す。外側から見て反時計回りのまま。
static func local_coords(mesh: PCMesh, face_id: int, scale := 1.0) -> PackedVector2Array:
	var pts := PolygonUtil.project_to_plane(mesh.face_points(face_id), mesh.faces[face_id].normal)
	if scale != 1.0:
		pts = Transform2D().scaled(Vector2(scale, scale)) * pts
	return pts


## child を、親と共有する辺 edge_index に沿って親の 2D 座標系に配置する。
static func place_child(mesh: PCMesh, child: int, edge_index: int, parent: int, parent_poly: PackedVector2Array, scale := 1.0) -> PackedVector2Array:
	var e := mesh.edges[edge_index]
	var pverts := mesh.faces[parent].verts
	var cverts := mesh.faces[child].verts
	var pa := parent_poly[pverts.find(e.v0)]
	var pb := parent_poly[pverts.find(e.v1)]
	var local := local_coords(mesh, child, scale)
	var la := local[cverts.find(e.v0)]
	var lb := local[cverts.find(e.v1)]
	var rot := (pb - pa).angle() - (lb - la).angle()
	var xf := Transform2D(rot, pa - la.rotated(rot))
	return xf * local


## 外接矩形が最小になる向きに回転し、横長にして原点に寄せる。
static func _orient_island(isl: PCIsland) -> void:
	isl.bake_local(LayoutUtil.normalize_transform(isl.local_points()))


## 簡易配置（本格的な配置は M6）
static func _shelf_layout(state: UnfoldState, spacing: float) -> void:
	var sizes: Array[Vector2] = []
	for isl in state.islands:
		sizes.append(isl.local_bounds().size)
	var pos := LayoutUtil.shelf_positions(sizes, spacing)
	for i in state.islands.size():
		state.islands[i].transform = Transform2D(0.0, pos[i])
