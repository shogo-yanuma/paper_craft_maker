extends TestCase


func test_roundtrip_keeps_model_settings_and_edits() -> void:
	var raw := load_sample("robot_boxes.obj")
	var p := ProjectIO.Project.new()
	p.raw = raw
	p.source_name = "robot_boxes.obj"
	p.mesh_settings.coplanar_angle_deg = 2.5
	p.unfold_settings.max_fold_angle_deg = 100.0
	p.pattern_settings.board = BoardSpec.make("カスタム", 2.7, 0.33, 520.0)
	p.pattern_settings.target_size_mm = 333.0
	p.pattern_settings.joint = PatternSettings.Joint.BUTT
	p.pattern_settings.tie_holes = true
	p.print_settings.paper_name = "A3"
	p.print_settings.landscape = true
	p.print_settings.side = PrintSettings.Side.FRONT
	p.print_settings.excluded_groups = {2: true, 4: true}
	p.print_settings.assembly_page = false
	p.pattern_settings.max_piece_w_mm = 420.0
	p.pattern_settings.max_piece_h_mm = 297.0
	p.board_settings.sheet_w_mm = 800.0
	p.board_settings.flute_vertical = false
	p.board_settings.align_flute = false
	p.board_settings.placements = {"1:5": [1, 120.5, 80.25, 0.5]}

	var mesh := MeshPipeline.process(raw, p.mesh_settings)
	var state := Unfolder.unfold(mesh, p.unfold_settings)
	# 折る辺を 1 本切った編集状態
	for ei in state.edge_cut.size():
		if not state.is_cut(ei):
			state = UnfoldEditor.cut(state, ei, p.unfold_settings).state
			break
	p.edge_cut = state.edge_cut
	p.edge_count = mesh.edges.size()
	p.pattern_settings.owner_override = {7: mesh.edges[7].faces[0]}

	var path := "user://test_roundtrip.pcm"
	assert_eq(ProjectIO.save_file(path, p), OK)
	var q := ProjectIO.load_file(path)
	assert_not_null(q, ProjectIO.last_error)
	if q == null:
		return
	assert_eq(q.source_name, "robot_boxes.obj")
	assert_eq(q.raw.vertices.size(), raw.vertices.size())
	assert_eq(q.raw.faces.size(), raw.faces.size())
	assert_eq(q.raw.groups, raw.groups)
	assert_almost(q.mesh_settings.coplanar_angle_deg, 2.5)
	assert_almost(q.unfold_settings.max_fold_angle_deg, 100.0)
	assert_eq(q.pattern_settings.board.name, "カスタム")
	assert_almost(q.pattern_settings.board.thickness_mm, 2.7)
	assert_almost(q.pattern_settings.board.k_factor, 0.33)
	assert_almost(q.pattern_settings.board.grammage_gsm, 520.0)
	assert_almost(q.pattern_settings.target_size_mm, 333.0)
	assert_eq(q.pattern_settings.joint, PatternSettings.Joint.BUTT)
	assert_true(q.pattern_settings.tie_holes)
	assert_eq(q.print_settings.paper_name, "A3")
	assert_true(q.print_settings.landscape)
	assert_eq(q.print_settings.side, PrintSettings.Side.FRONT)
	assert_true(q.print_settings.excluded_groups.has(2) and q.print_settings.excluded_groups.has(4))
	assert_eq(q.pattern_settings.owner_override.get(7, -1), mesh.edges[7].faces[0])
	assert_false(q.print_settings.assembly_page)
	assert_almost(q.pattern_settings.max_piece_w_mm, 420.0)
	assert_almost(q.pattern_settings.max_piece_h_mm, 297.0)
	assert_almost(q.board_settings.sheet_w_mm, 800.0)
	assert_false(q.board_settings.flute_vertical)
	assert_false(q.board_settings.align_flute)
	assert_eq(q.board_settings.placements.get("1:5", []), [1, 120.5, 80.25, 0.5])

	# 同じ前処理で辺の番号が再現され、編集状態が戻る
	var mesh2 := MeshPipeline.process(q.raw, q.mesh_settings)
	assert_eq(mesh2.edges.size(), q.edge_count)
	var state2 := Unfolder.build_from_cuts(mesh2, q.edge_cut, q.unfold_settings)
	assert_eq(state2.edge_cut, state.edge_cut)
	assert_eq(state2.islands.size(), state.islands.size())
	DirAccess.remove_absolute(ProjectSettings.globalize_path(path))


func test_rejects_other_json() -> void:
	var path := "user://not_a_project.pcm"
	var f := FileAccess.open(path, FileAccess.WRITE)
	f.store_string("{\"hello\": 1}")
	f.close()
	assert_true(ProjectIO.load_file(path) == null)
	assert_false(ProjectIO.last_error.is_empty())
	DirAccess.remove_absolute(ProjectSettings.globalize_path(path))
