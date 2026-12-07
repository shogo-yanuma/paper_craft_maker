extends TestCase


func test_house_is_closed_and_convex() -> void:
	var m := load_sample("house.obj")
	m.rebuild_topology()
	assert_eq(m.edges.size(), 15, "V - E + F = 2")
	assert_true(m.is_closed_manifold())
	var s := m.get_stats()
	assert_eq(s.mountain_edges, 15)
	assert_eq(s.valley_edges, 0)


func test_house_dihedral_angles() -> void:
	var m := load_sample("house.obj")
	m.rebuild_topology()
	# 床と壁の辺は 90°
	assert_almost(m.edges[m.find_edge(0, 1)].dihedral, PI / 2, 1e-5)
	# 棟（ridge）: 両側の屋根面の法線のなす角
	var ridge := m.edges[m.find_edge(8, 9)]
	var expected := Vector3(0, 35, -30).normalized().angle_to(Vector3(0, 35, 30).normalized())
	assert_almost(ridge.dihedral, expected, 1e-5)


func test_l_block_has_one_valley() -> void:
	var m := load_sample("l_block.obj")
	m.rebuild_topology()
	assert_eq(m.edges.size(), 18)
	assert_true(m.is_closed_manifold())
	var s := m.get_stats()
	assert_eq(s.valley_edges, 1)
	assert_eq(s.mountain_edges, 17)
	var valley := m.edges[m.find_edge(3, 9)]
	assert_almost(valley.dihedral, -PI / 2, 1e-5)


func test_mountain_and_valley_sign() -> void:
	for z in [1.0, -1.0]:
		var m := PCMesh.new()
		for p in [Vector3(0, 0, 0), Vector3(1, 0, 0), Vector3(1, 1, 0), Vector3(0, 1, 0), Vector3(2, 0, z), Vector3(2, 1, z)]:
			m.add_vertex(p)
		m.add_face(PackedInt32Array([0, 1, 2, 3]))
		m.add_face(PackedInt32Array([2, 1, 4, 5]))
		m.rebuild_topology()
		var e := m.edges[m.find_edge(1, 2)]
		assert_true(e.consistent)
		assert_almost(absf(e.dihedral), PI / 4, 1e-5)
		if z > 0.0:
			assert_true(e.dihedral < 0.0, "rising face → valley")
		else:
			assert_true(e.dihedral > 0.0, "falling face → mountain")
		assert_eq(m.get_stats().boundary_edges, 6)


func test_inconsistent_orientation_detected() -> void:
	var m := PCMesh.new()
	for p in [Vector3(0, 0, 0), Vector3(1, 0, 0), Vector3(1, 1, 0), Vector3(0, 1, 0)]:
		m.add_vertex(p)
	m.add_face(PackedInt32Array([0, 1, 2]))
	m.add_face(PackedInt32Array([3, 2, 0]))  # 巻き順が逆
	m.rebuild_topology()
	assert_eq(m.get_stats().inconsistent_edges, 1)


func test_concave_face_triangulation() -> void:
	var m := load_sample("l_block.obj")
	m.rebuild_topology()
	var tris := m.triangulate_face(1)  # 上面の L 字（6 角形）
	assert_eq(tris.size(), 12)
	var area := 0.0
	for t in range(0, tris.size(), 3):
		var a := m.vertices[tris[t]]
		var b := m.vertices[tris[t + 1]]
		var c := m.vertices[tris[t + 2]]
		var n := (b - a).cross(c - a)
		assert_true(n.dot(m.faces[1].normal) > 0.0, "triangle winding follows face normal")
		area += n.length() * 0.5
	assert_almost(area, 100.0 * 100.0 - 60.0 * 60.0, 1e-3)
