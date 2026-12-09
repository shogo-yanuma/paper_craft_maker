extends TestCase


func test_weld_unwelded_cube() -> void:
	var raw := load_sample("cube_tri_unwelded.obj")
	assert_eq(raw.vertices.size(), 24)
	var m := MeshWelder.weld(raw, 1e-3)
	m.rebuild_topology()
	assert_eq(m.vertices.size(), 8)
	assert_eq(m.faces.size(), 12)
	assert_eq(m.edges.size(), 18)
	assert_true(m.is_closed_manifold())


func test_weld_removes_degenerate_and_duplicate_faces() -> void:
	var raw := PCMesh.new()
	for p in [Vector3(0, 0, 0), Vector3(1, 0, 0), Vector3(0, 1, 0), Vector3(1e-7, 0, 0)]:
		raw.add_vertex(p)
	raw.add_face(PackedInt32Array([0, 1, 2]))
	raw.add_face(PackedInt32Array([1, 2, 0]))  # 重複
	raw.add_face(PackedInt32Array([0, 3, 2]))  # 統合後に退化
	var m := MeshWelder.weld(raw, 1e-5)
	assert_eq(m.faces.size(), 1)
	assert_eq(m.notes.removed_duplicate_faces, 1)
	assert_eq(m.notes.removed_degenerate_faces, 1)


func test_pipeline_merges_cube_into_quads() -> void:
	var m := MeshPipeline.process(load_sample("cube_tri_unwelded.obj"))
	assert_eq(m.vertices.size(), 8)
	assert_eq(m.faces.size(), 6)
	assert_eq(m.edges.size(), 12)
	assert_true(m.is_closed_manifold())
	for f in m.faces:
		assert_eq(f.verts.size(), 4)
		assert_eq(f.source_faces.size(), 2)
		assert_almost(f.area, 10000.0, 1e-3)
	assert_eq(m.get_stats().mountain_edges, 12)


func test_pipeline_keeps_icosahedron() -> void:
	var m := MeshPipeline.process(load_sample("icosahedron.obj"))
	assert_eq(m.faces.size(), 20)
	assert_eq(m.edges.size(), 30)
	assert_true(m.is_closed_manifold())
	assert_eq(m.get_stats().mountain_edges, 30, "all faces outward → all convex")


func test_pipeline_keeps_l_block_valley() -> void:
	var m := MeshPipeline.process(load_sample("l_block.obj"))
	assert_eq(m.faces.size(), 8)
	assert_eq(m.get_stats().valley_edges, 1)


func test_flat_grid_merges_into_one_polygon() -> void:
	# 2x2 の四角形グリッド（中央頂点は内部 → 消える、辺の中点は外周に残る）
	var raw := PCMesh.new()
	for y in 3:
		for x in 3:
			raw.add_vertex(Vector3(x, y, 0))
	for y in 2:
		for x in 2:
			var i := y * 3 + x
			raw.add_face(PackedInt32Array([i, i + 1, i + 4, i + 3]))
	var m := MeshPipeline.process(raw)
	assert_eq(m.faces.size(), 1)
	assert_eq(m.faces[0].verts.size(), 8)
	assert_eq(m.vertices.size(), 8, "interior vertex compacted away")
	assert_almost(m.faces[0].area, 4.0, 1e-6)
	assert_almost(m.faces[0].normal.z, 1.0, 1e-6)


func test_ring_with_hole_is_not_merged() -> void:
	# 3x3 グリッドの中央を抜いたリング → 穴あきなので統合しない
	var raw := PCMesh.new()
	for y in 4:
		for x in 4:
			raw.add_vertex(Vector3(x, y, 0))
	for y in 3:
		for x in 3:
			if x == 1 and y == 1:
				continue
			var i := y * 4 + x
			raw.add_face(PackedInt32Array([i, i + 1, i + 5, i + 4]))
	var m := MeshPipeline.process(raw)
	assert_eq(m.faces.size(), 8)
	assert_eq(m.notes.merge_failed_groups, 1)


func test_merge_disabled() -> void:
	var s := MeshPipeline.Settings.new()
	s.merge_coplanar = false
	var m := MeshPipeline.process(load_sample("cube_tri_unwelded.obj"), s)
	assert_eq(m.faces.size(), 12)
	assert_eq(m.get_stats().flat_edges, 6)


func test_parts_from_objects() -> void:
	var raw := load_sample("robot_boxes.obj")
	assert_eq(raw.groups, PackedStringArray(["Body", "Head", "ArmL", "ArmR", "LegL", "LegR"]))
	var m := MeshPipeline.process(raw)
	assert_eq(m.groups.size(), 6)
	assert_eq(m.faces.size(), 36)
	assert_true(m.is_closed_manifold(), "each box closed")
	var counts := {}
	for f in m.faces:
		counts[f.group] = counts.get(f.group, 0) + 1
	for g in 6:
		assert_eq(counts[g], 6, "6 faces per part")


func test_o_preferred_over_g() -> void:
	var text := "o Arm\nv 0 0 0\nv 1 0 0\nv 0 1 0\ng mat1\nf 1 2 3\no Leg\ng mat1\nv 0 0 1\nf 1 2 4\n"
	var m := ObjImporter.parse(text)
	assert_eq(m.groups, PackedStringArray(["Arm", "Leg"]))
	var g_only := ObjImporter.parse("g A\nv 0 0 0\nv 1 0 0\nv 0 1 0\nf 1 2 3\ng B\nf 1 3 2\n")
	assert_eq(g_only.groups, PackedStringArray(["A", "B"]))


func test_no_welding_across_parts() -> void:
	# 面で接する 2 つの立方体。別部位なら頂点は共有されない（16 頂点・閉じた 2 つの箱）
	var text := ""
	for k in 2:
		text += "o C%d\n" % k
		for v in [[0,0,0],[1,0,0],[1,1,0],[0,1,0],[0,0,1],[1,0,1],[1,1,1],[0,1,1]]:
			text += "v %d %d %d\n" % [v[0] + k, v[1], v[2]]
		var b := k * 8
		for q in [[1,4,3,2],[5,6,7,8],[1,2,6,5],[2,3,7,6],[3,4,8,7],[4,1,5,8]]:
			text += "f %d %d %d %d\n" % [q[0] + b, q[1] + b, q[2] + b, q[3] + b]
	var m := MeshPipeline.process(ObjImporter.parse(text))
	assert_eq(m.vertices.size(), 16)
	assert_true(m.is_closed_manifold())
