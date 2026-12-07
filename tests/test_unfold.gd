extends TestCase


## 展開結果の不変条件をまとめて検証する。
func validate(state: UnfoldState, label: String) -> void:
	var m := state.mesh
	var eps := m.get_aabb().size.length() * 1e-5

	# すべての面がちょうど 1 つのパーツに属する
	var seen := {}
	for isl in state.islands:
		for f in isl.face_ids:
			assert_false(seen.has(f), "%s: face %d in two islands" % [label, f])
			seen[f] = true
			assert_eq(state.face_island[f], isl.id, label)
	assert_eq(seen.size() + state.skipped_faces.size(), m.faces.size(), "%s: all faces placed" % label)

	# 折り辺はパーツごとの全域木: 折り辺数 = 面数 - パーツ数
	assert_eq(state.fold_edge_count(), seen.size() - state.islands.size(), "%s: spanning forest" % label)

	for isl in state.islands:
		for f in isl.face_ids:
			var poly := isl.local_polygon(f)
			var pts3 := m.face_points(f)
			# 等長（辺の長さが 3D と一致）
			for i in poly.size():
				var j := (i + 1) % poly.size()
				assert_almost(poly[i].distance_to(poly[j]), pts3[i].distance_to(pts3[j]), eps, "%s: isometry f%d" % [label, f])
			# 鏡像になっていない（外側から見て反時計回り）・面積一致
			assert_almost(OverlapChecker.signed_area(poly), m.faces[f].area, eps * 10.0, "%s: area/orientation f%d" % [label, f])

		# パーツ内で面が重ならない
		var work := Transform2D().scaled(Vector2.ONE * Unfolder.WORK_SIZE / m.get_aabb().size.length())
		for a in isl.face_ids.size():
			for b in range(a + 1, isl.face_ids.size()):
				var pa := work * isl.local_polygon(isl.face_ids[a])
				var pb := work * isl.local_polygon(isl.face_ids[b])
				assert_false(OverlapChecker.overlaps(pa, pb, Unfolder.WORK_EPS), "%s: overlap in island %d" % [label, isl.id])

	# 折り辺の両側で、共有頂点の 2D 位置が一致する
	for ei in m.edges.size():
		if state.is_cut(ei):
			continue
		var e := m.edges[ei]
		var fa := e.faces[0]
		var fb := e.faces[1]
		assert_eq(state.face_island[fa], state.face_island[fb], label)
		var isl := state.island_of_face(fa)
		for v in [e.v0, e.v1]:
			var p := isl.local_polygon(fa)[m.faces[fa].verts.find(v)]
			var q := isl.local_polygon(fb)[m.faces[fb].verts.find(v)]
			assert_true(p.distance_to(q) < eps, "%s: fold edge %d vertex mismatch" % [label, ei])

	# パーツ同士がシート上で重ならない
	for a in state.islands.size():
		for b in range(a + 1, state.islands.size()):
			assert_false(state.islands[a].sheet_bounds().intersects(state.islands[b].sheet_bounds()), "%s: islands overlap on sheet" % label)


func _unfold_sample(name: String) -> UnfoldState:
	var m := MeshPipeline.process(load_sample(name))
	return Unfolder.unfold(m)


func test_cube_unfolds_into_one_piece() -> void:
	var s := _unfold_sample("cube_tri_unwelded.obj")
	validate(s, "cube")
	assert_eq(s.islands.size(), 1)
	assert_eq(s.fold_edge_count(), 5)
	assert_eq(s.cut_edge_count(), 7)


func test_all_samples_valid() -> void:
	for name in ["house.obj", "l_block.obj", "icosahedron.obj", "test_model1.obj"]:
		var s := _unfold_sample(name)
		validate(s, name)
		assert_true(s.islands.size() >= 1, name)


func test_convex_samples_unfold_into_one_piece() -> void:
	for name in ["house.obj", "icosahedron.obj", "test_model1.obj"]:
		assert_eq(_unfold_sample(name).islands.size(), 1, name)


func test_max_fold_angle_forces_cuts() -> void:
	var m := MeshPipeline.process(load_sample("cube_tri_unwelded.obj"))
	var st := Unfolder.Settings.new()
	st.max_fold_angle_deg = 80.0  # 立方体の 90° の折り目はすべて切る
	var s := Unfolder.unfold(m, st)
	validate(s, "cube80")
	assert_eq(s.islands.size(), 6)
	assert_eq(s.fold_edge_count(), 0)


func test_saddle_vertex_needs_split() -> void:
	# 中心の頂点まわりの角度の合計が 360° を超える鞍点 → 1 枚には展開できない
	var m := PCMesh.new()
	m.add_vertex(Vector3.ZERO)
	for k in 8:
		var a := k * TAU / 8.0
		m.add_vertex(Vector3(cos(a), sin(a), 0.5 if k % 2 == 0 else -0.5))
	for k in 8:
		m.add_face(PackedInt32Array([0, 1 + k, 1 + (k + 1) % 8]))
	m.rebuild_topology()
	var st := Unfolder.Settings.new()
	st.max_fold_angle_deg = 179.0
	var s := Unfolder.unfold(m, st)
	validate(s, "saddle")
	assert_true(s.islands.size() >= 2, "overlap detection split the fan (got %d islands)" % s.islands.size())


func test_overlap_checker() -> void:
	var sq := PackedVector2Array([Vector2(0, 0), Vector2(10, 0), Vector2(10, 10), Vector2(0, 10)])
	var touching := PackedVector2Array([Vector2(10, 0), Vector2(20, 0), Vector2(20, 10), Vector2(10, 10)])
	var corner := PackedVector2Array([Vector2(10, 10), Vector2(20, 10), Vector2(20, 20)])
	var overlapping := PackedVector2Array([Vector2(5, 5), Vector2(15, 5), Vector2(15, 15), Vector2(5, 15)])
	var apart := PackedVector2Array([Vector2(30, 0), Vector2(40, 0), Vector2(40, 10)])
	assert_false(OverlapChecker.overlaps(touching, sq, 0.01), "edge contact")
	assert_false(OverlapChecker.overlaps(corner, sq, 0.01), "vertex contact")
	assert_true(OverlapChecker.overlaps(overlapping, sq, 0.01), "overlap")
	assert_false(OverlapChecker.overlaps(apart, sq, 0.01), "apart")
	assert_almost(OverlapChecker.signed_area(sq), 100.0)


## 緯度経度球（slices × stacks）。両極は三角形、それ以外は四角形。
func _uv_sphere(slices: int, stacks: int, r: float) -> PCMesh:
	var m := PCMesh.new()
	m.add_vertex(Vector3(0, r, 0))
	for i in range(1, stacks):
		var phi := PI * i / stacks
		for j in slices:
			var th := TAU * j / slices
			m.add_vertex(Vector3(r * sin(phi) * cos(th), r * cos(phi), r * sin(phi) * sin(th)))
	var south := m.add_vertex(Vector3(0, -r, 0))
	var ring := func(i: int, j: int) -> int: return 1 + (i - 1) * slices + (j % slices)
	for j in slices:
		m.add_face(PackedInt32Array([0, ring.call(1, j + 1), ring.call(1, j)]))
		m.add_face(PackedInt32Array([south, ring.call(stacks - 1, j), ring.call(stacks - 1, j + 1)]))
	for i in range(1, stacks - 1):
		for j in slices:
			m.add_face(PackedInt32Array([ring.call(i, j), ring.call(i, j + 1), ring.call(i + 1, j + 1), ring.call(i + 1, j)]))
	return m


func test_sphere_unfold_valid_and_fast() -> void:
	var m := MeshPipeline.process(_uv_sphere(24, 14, 100.0))
	assert_true(m.is_closed_manifold(), "sphere is closed and outward")
	assert_eq(m.get_stats().mountain_edges, m.edges.size(), "sphere is convex")
	var t0 := Time.get_ticks_msec()
	var s := Unfolder.unfold(m)
	var ms := Time.get_ticks_msec() - t0
	print("        sphere: %d faces → %d islands in %d ms" % [m.faces.size(), s.islands.size(), ms])
	validate(s, "sphere")
	assert_true(ms < 5000, "unfold took %d ms" % ms)
