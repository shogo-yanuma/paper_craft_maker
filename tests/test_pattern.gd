extends TestCase

const T := 3.0
const K := 0.4


func _settings(t := T, joint := PatternSettings.Joint.BUTT, size := 100.0) -> PatternSettings:
	var s := PatternSettings.new()
	s.board = BoardSpec.make("test", t, K)
	s.joint = joint
	s.target_size_mm = size
	return s


## 100mm の正方形 2 枚を 90° でつないだ開いたメッシュ。rise=true で谷（B が A の表側へ立ち上がる）
func _two_squares(rise: bool) -> PCMesh:
	var m := PCMesh.new()
	var z := 100.0 if rise else -100.0
	for p in [Vector3(0, 0, 0), Vector3(100, 0, 0), Vector3(100, 100, 0), Vector3(0, 100, 0), Vector3(100, 0, z), Vector3(100, 100, z)]:
		m.add_vertex(p)
	m.add_face(PackedInt32Array([0, 1, 2, 3]))
	m.add_face(PackedInt32Array([2, 1, 4, 5]))
	m.rebuild_topology()
	return m


func _build(m: PCMesh, s: PatternSettings, max_fold := 120.0) -> Pattern:
	var us := Unfolder.Settings.new()
	us.max_fold_angle_deg = max_fold
	return PatternBuilder.build(Unfolder.unfold(m, us), s)


# ---------------------------------------------------------------- BoardSpec

func test_fold_shift_values() -> void:
	var b := BoardSpec.make("t", T, K)
	assert_almost(b.fold_shift(PI / 2), 2.0 * T - PI / 2 * K * T, 1e-5, "mountain 90°")
	assert_almost(b.fold_shift(-PI / 2), -PI / 2 * K * T, 1e-5, "valley 90°")
	assert_almost(b.fold_shift(PI / 2, 0.0), 0.0, 1e-9, "paper")


func test_cut_offsets_values() -> void:
	var b := BoardSpec.make("t", T, K)
	assert_eq(b.cut_offsets(PI / 2), Vector2(T, 0), "mountain butt")
	assert_eq(b.cut_offsets(-PI / 2), Vector2(-T, 0), "valley extends")
	var s := T * tan(deg_to_rad(15.0))
	assert_true(b.cut_offsets(deg_to_rad(30.0)).is_equal_approx(Vector2(s, s)), "small angle symmetric")
	assert_almost(b.cut_offsets(deg_to_rad(150.0)).x, T / 0.5, 1e-5, "sharp: sin clamped")
	assert_eq(b.cut_offsets(PI / 2, 0.0), Vector2.ZERO)


func test_offset_sides() -> void:
	var sq := PackedVector2Array([Vector2(0, 0), Vector2(100, 0), Vector2(100, 100), Vector2(0, 100)])
	var r := Poly2D.offset_sides(sq, PackedFloat32Array([3, 0, 0, 0]))
	assert_true(r[0].is_equal_approx(Vector2(0, 3)) and r[1].is_equal_approx(Vector2(100, 3)), str(r))
	assert_almost(OverlapChecker.signed_area(r), 9700.0, 1e-3)
	var e := Poly2D.offset_sides(sq, PackedFloat32Array([0, -2, 0, 0]))
	assert_almost(OverlapChecker.signed_area(e), 10200.0, 1e-3, "negative = extend")


func test_piece_names() -> void:
	assert_eq(Pattern.piece_name(0), "A")
	assert_eq(Pattern.piece_name(25), "Z")
	assert_eq(Pattern.piece_name(26), "AA")
	assert_eq(Pattern.piece_name(27), "AB")


# ---------------------------------------------------------------- 厚み補正（解析解と比較）

func test_mountain_fold_overlaps_by_bend_deduction() -> void:
	var p := _build(_two_squares(false), _settings())
	assert_eq(p.pieces.size(), 1)
	var shift := 2.0 * T - PI / 2 * K * T
	assert_almost(p.total_area(), 20000.0 - 100.0 * shift, 25.0)
	assert_eq(p.pieces[0].folds.size(), 1)
	assert_eq(p.pieces[0].folds[0].kind, Pattern.FoldKind.MOUNTAIN)


func test_valley_fold_gap_is_bridged() -> void:
	var p := _build(_two_squares(true), _settings())
	assert_eq(p.pieces.size(), 1)
	assert_eq(p.pieces[0].outlines.size(), 1, "gap bridged into one outline")
	assert_almost(p.total_area(), 20000.0 + 100.0 * PI / 2 * K * T, 25.0)
	assert_eq(p.pieces[0].folds[0].kind, Pattern.FoldKind.VALLEY)


func test_mountain_cut_shortens_owner() -> void:
	var p := _build(_two_squares(false), _settings(), 80.0)  # 90° を切らせる
	assert_eq(p.pieces.size(), 2)
	var areas := [p.pieces[0].area(), p.pieces[1].area()]
	areas.sort()
	assert_almost(areas[0], 10000.0 - 100.0 * T, 15.0, "owner shortened by t")
	assert_almost(areas[1], 10000.0, 15.0, "other untouched")


func test_valley_cut_extends_owner() -> void:
	var p := _build(_two_squares(true), _settings(), 80.0)
	var areas := [p.pieces[0].area(), p.pieces[1].area()]
	areas.sort()
	assert_almost(areas[0], 10000.0, 15.0)
	assert_almost(areas[1], 10000.0 + 100.0 * T, 15.0, "owner extended by t")


func test_paper_has_no_compensation() -> void:
	var p := _build(_two_squares(false), _settings(0.0))
	assert_almost(p.total_area(), 20000.0, 25.0)


func test_tab_on_owner_side() -> void:
	var p := _build(_two_squares(false), _settings(T, PatternSettings.Joint.GLUE_TAB), 80.0)
	assert_eq(p.tab_count, 1)
	var owner: Pattern.Piece = p.pieces[0] if not p.pieces[0].tabs.is_empty() else p.pieces[1]
	var face_area := 0.0
	for f in owner.faces:
		face_area += absf(OverlapChecker.signed_area(owner.faces[f]))
	assert_almost(face_area, 10000.0 - 100.0 * T, 1.0, "tab goes on the shortened face")
	var tab_fold: Pattern.Fold = owner.folds[0]
	assert_true(tab_fold.is_tab)
	assert_eq(tab_fold.kind, Pattern.FoldKind.MOUNTAIN)


# ---------------------------------------------------------------- 実モデル

func _sample_pattern(name: String, s: PatternSettings) -> Pattern:
	return PatternBuilder.build(Unfolder.unfold(MeshPipeline.process(load_sample(name))), s)


func test_cube_paper_net() -> void:
	var p := _sample_pattern("cube_tri_unwelded.obj", _settings(0.0))
	assert_eq(p.pieces.size(), 1)
	var pc := p.pieces[0]
	assert_eq(pc.outlines.size(), 1)
	assert_eq(pc.holes.size(), 0)
	assert_eq(pc.folds.size(), 5)
	assert_almost(pc.area(), 60000.0, 40.0)
	assert_almost(pc.cut_length(), 1400.0, 2.0, "14 cut sides of 100mm")


func test_scale_to_target_size() -> void:
	var p := _sample_pattern("house.obj", _settings(0.0, PatternSettings.Joint.BUTT, 200.0))
	assert_almost(p.scale, 2.0, 1e-6)
	var m := MeshPipeline.process(load_sample("house.obj"))
	assert_almost(p.total_area(), m.get_stats().total_area * 4.0, 60.0)


func test_all_samples_with_tabs() -> void:
	for name in ["cube_tri_unwelded.obj", "house.obj", "l_block.obj", "icosahedron.obj", "test_model1.obj"]:
		var s := _settings(1.5, PatternSettings.Joint.GLUE_TAB, 150.0)
		var p := _sample_pattern(name, s)
		var joints := p.edge_label_count
		assert_eq(p.tab_count + p.dropped_tabs, joints, "%s: one tab per joint" % name)

		# 各辺番号はちょうど 2 回（両側）
		var counts := {}
		for pc in p.pieces:
			assert_eq(pc.outlines.size(), 1, "%s: piece %s single outline" % [name, pc.name])
			for lb in pc.labels:
				if not lb.is_piece_name:
					counts[lb.text] = counts.get(lb.text, 0) + 1
			# のりしろは面と重ならない
			for tab in pc.tabs:
				for f in pc.faces:
					assert_false(OverlapChecker.overlaps(tab, pc.faces[f], 0.05), "%s: tab overlaps face" % name)
		assert_eq(counts.size(), joints, name)
		for k in counts:
			assert_eq(counts[k], 2, "%s: edge %s labeled twice" % [name, k])

		# パーツ同士が重ならない
		for a in p.pieces.size():
			for b in range(a + 1, p.pieces.size()):
				assert_false(p.pieces[a].sheet_bounds().intersects(p.pieces[b].sheet_bounds()), "%s: pieces overlap" % name)


func test_piece_name_stays_horizontal_and_edge_labels_follow_edges() -> void:
	var p := _sample_pattern("l_block.obj", _settings(1.5, PatternSettings.Joint.GLUE_TAB, 150.0))
	for pc in p.pieces:
		for lb in pc.labels:
			if lb.is_piece_name:
				assert_eq(lb.angle, 0.0, "piece name horizontal")
			else:
				assert_true(lb.angle > -PI / 2 - 1e-5 and lb.angle <= PI / 2 + 1e-5, "edge label upright")


# ---------------------------------------------------------------- 留め穴

func _tie_settings(t := T) -> PatternSettings:
	var s := _settings(t, PatternSettings.Joint.GLUE_TAB)
	s.tie_holes = true
	return s


func test_tie_holes_line_up_across_the_joint() -> void:
	for rise in [false, true]:
		var p := _build(_two_squares(rise), _tie_settings(), 80.0)
		assert_eq(p.pieces.size(), 2)
		var owner: Pattern.Piece = p.pieces[0] if not p.pieces[0].tabs.is_empty() else p.pieces[1]
		var other: Pattern.Piece = p.pieces[1] if owner == p.pieces[0] else p.pieces[0]
		assert_true(p.tie_pairs >= 1, "at least one pair")
		assert_eq(owner.holes_tie.size(), p.tie_pairs * 2)
		assert_eq(other.holes_tie.size(), p.tie_pairs * 2)
		# のりしろ側の穴はのりしろの中
		for h in owner.holes_tie:
			assert_true(Geometry2D.is_point_in_polygon(h, owner.tabs[0]), "hole inside tab")
		# 相手側の穴は、辺からのりしろ幅の半分（90° なので cos φ = 0）
		var face: PackedVector2Array = other.faces[other.faces.keys()[0]]
		for h in other.holes_tie:
			var d := INF
			for k in face.size():
				var c := Geometry2D.get_closest_point_to_segment(h, face[k], face[(k + 1) % face.size()])
				d = minf(d, c.distance_to(h))
			assert_almost(d, 6.0, 0.01, "rise=%s: hole depth on mating face" % rise)
		# 辺に沿った位置が両側で一致する（2 穴の間隔が同じ）
		assert_almost(owner.holes_tie[0].distance_to(owner.holes_tie[1]), 8.0, 1e-4)
		assert_almost(other.holes_tie[0].distance_to(other.holes_tie[1]), 8.0, 1e-4)


func test_tie_holes_on_samples() -> void:
	for name in ["cube_tri_unwelded.obj", "house.obj", "l_block.obj", "test_model1.obj"]:
		var s := _settings(3.0, PatternSettings.Joint.GLUE_TAB, 150.0)
		s.tie_holes = true
		var p := _sample_pattern(name, s)
		var total := 0
		for pc in p.pieces:
			total += pc.holes_tie.size()
			# 穴は外周の内側
			for h in pc.holes_tie:
				assert_true(Poly2D.point_in_region(h, pc.outlines, pc.holes), "%s: hole inside piece" % name)
		assert_eq(total, p.tie_pairs * 4, name)
		assert_true(p.tie_pairs >= p.tab_count, "%s: every tab gets at least one pair (%d pairs, %d tabs)" % [name, p.tie_pairs, p.tab_count])


func test_no_tie_holes_by_default() -> void:
	var p := _sample_pattern("cube_tri_unwelded.obj", _settings(3.0, PatternSettings.Joint.GLUE_TAB, 150.0))
	assert_eq(p.tie_pairs, 0)


func test_parts_naming_and_weight() -> void:
	var s := _settings(3.0, PatternSettings.Joint.GLUE_TAB, 140.0)
	s.board.grammage_gsm = 600.0
	var p := _sample_pattern("robot_boxes.obj", s)
	assert_eq(p.pieces.size(), 6, "one piece per box")
	var names := {}
	for pc in p.pieces:
		names[pc.name] = true
		assert_true(pc.name.begins_with(p.part_names[pc.group] + "-"), pc.name)
	assert_true(names.has("Body-A") and names.has("LegR-A"), str(names.keys()))
	var summary := p.part_summary()
	assert_eq(summary.size(), 6)
	var total := 0.0
	for d in summary:
		assert_eq(d.pieces, 1)
		total += d.weight_g
	assert_almost(total, p.total_weight_g(), 1e-6)
	assert_almost(p.total_weight_g(), p.total_area() * 1e-6 * 600.0, 1e-6)


func test_part_prefix_ascii() -> void:
	assert_eq(Pattern.part_prefix("ArmL", 2), "ArmL")
	assert_eq(Pattern.part_prefix("円柱", 0), "P1")
	assert_eq(Pattern.part_prefix("has space", 4), "P5")
