extends TestCase

var _unfold_test := preload("res://tests/test_unfold.gd").new()


func _validate(state: UnfoldState, label: String) -> void:
	_unfold_test.failures = PackedStringArray()
	_unfold_test.current_test = label
	_unfold_test.validate(state, label)
	for f in _unfold_test.failures:
		_fail(f)


func _cube() -> PCMesh:
	return MeshPipeline.process(load_sample("cube_tri_unwelded.obj"))


func test_rebuild_from_cuts_is_stable() -> void:
	var s := Unfolder.unfold(_cube())
	var r := Unfolder.build_from_cuts(s.mesh, s.edge_cut)
	assert_eq(r.edge_cut, s.edge_cut)
	assert_eq(r.islands.size(), s.islands.size())
	_validate(r, "rebuild")


func test_cut_then_join_back() -> void:
	var s := Unfolder.unfold(_cube())
	var fold := -1
	for ei in s.edge_cut.size():
		if not s.is_cut(ei):
			fold = ei
			break
	var c := UnfoldEditor.cut(s, fold)
	assert_eq(c.error, "")
	var cs: UnfoldState = c.state
	assert_eq(cs.islands.size(), 2, "cutting a fold splits the piece")
	_validate(cs, "after cut")
	var j := UnfoldEditor.join(cs, fold)
	assert_eq(j.error, "")
	assert_eq((j.state as UnfoldState).islands.size(), 1)
	_validate(j.state, "after join")


func test_join_inside_same_island_is_refused() -> void:
	var s := Unfolder.unfold(_cube())
	for ei in s.edge_cut.size():
		if s.is_cut(ei):
			var r := UnfoldEditor.join(s, ei)
			assert_true(r.state == null)
			assert_true(r.error.contains("同じパーツ"), r.error)
			return


func test_join_that_overlaps_is_refused() -> void:
	# 鞍点: 1 枚にすると重なる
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
	var refused := 0
	for ei in m.edges.size():
		var e := m.edges[ei]
		if s.is_cut(ei) and e.is_manifold() and s.face_island[e.faces[0]] != s.face_island[e.faces[1]]:
			var r := UnfoldEditor.join(s, ei, st)
			if r.state == null and r.error.contains("重なる"):
				refused += 1
			elif r.state != null:
				_validate(r.state, "saddle join")
	assert_true(refused >= 1, "some join refused for overlap")


func test_cut_everything_then_names_stable() -> void:
	var m := _cube()
	var cuts := PackedByteArray()
	cuts.resize(m.edges.size())
	cuts.fill(1)
	var s := Unfolder.build_from_cuts(m, cuts)
	assert_eq(s.islands.size(), 6)
	for i in 6:
		assert_eq(s.islands[i].face_ids[0], i, "islands ordered by face id")


func test_owner_override_moves_tab() -> void:
	var m := PCMesh.new()
	for p in [Vector3(0, 0, 0), Vector3(100, 0, 0), Vector3(100, 100, 0), Vector3(0, 100, 0), Vector3(100, 0, -100), Vector3(100, 100, -100)]:
		m.add_vertex(p)
	m.add_face(PackedInt32Array([0, 1, 2, 3]))
	m.add_face(PackedInt32Array([2, 1, 4, 5]))
	m.rebuild_topology()
	var us := Unfolder.Settings.new()
	us.max_fold_angle_deg = 80.0
	var state := Unfolder.unfold(m, us)
	var s := PatternSettings.new()
	s.target_size_mm = 100.0
	var p1 := PatternBuilder.build(state, s)
	var ei := m.find_edge(1, 2)
	var first: int = p1.joint_owner[ei]
	s.owner_override[ei] = m.edges[ei].other_face(first)
	var p2 := PatternBuilder.build(state, s)
	assert_eq(p2.joint_owner[ei], m.edges[ei].other_face(first))
	var tab_piece_1 := 0 if not p1.pieces[0].tabs.is_empty() else 1
	var tab_piece_2 := 0 if not p2.pieces[0].tabs.is_empty() else 1
	assert_true(tab_piece_1 != tab_piece_2, "tab moved to the other piece")


func test_pattern_view_pick() -> void:
	var state := Unfolder.unfold(_cube())
	var s := PatternSettings.new()
	s.target_size_mm = 100.0
	var pat := PatternBuilder.build(state, s)
	var view := PatternView.new()
	view.set_pattern(pat)
	view.set_zoom(1.0)
	var pc := pat.pieces[0]
	var f: int = pc.faces.keys()[0]
	var poly: PackedVector2Array = pc.faces[f]
	# 面の中心 → パーツ
	var c := pc.transform * Poly2D.centroid(poly)
	var hit := view.pick(Vector2(c.x, -c.y))
	assert_eq(hit.face, f)
	assert_eq(hit.edge, -1)
	# 辺の中点 → その辺
	var m := pc.transform * ((poly[0] + poly[1]) * 0.5)
	hit = view.pick(Vector2(m.x, -m.y))
	assert_eq(hit.edge, state.mesh.face_edges[f][0])
	# のりしろの上 → のりしろの辺
	if not pc.tabs.is_empty():
		var tc := pc.transform * Poly2D.centroid(pc.tabs[0])
		hit = view.pick(Vector2(tc.x, -tc.y), 1.0)
		assert_eq(hit.edge, pc.tab_edges[0])
	view.free()
