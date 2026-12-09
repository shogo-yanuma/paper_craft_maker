extends TestCase
## M6: 自動分割・警告・組み立て順・板への配置


func _state(name: String) -> UnfoldState:
	return Unfolder.unfold(MeshPipeline.process(load_sample(name)))


func _pattern_of(state: UnfoldState, size: float, t := 1.5) -> Pattern:
	var s := PatternSettings.new()
	s.board = BoardSpec.make("t", t, 0.4, 500.0)
	s.target_size_mm = size
	return PatternBuilder.build(state, s)


# ---------------------------------------------------------------- 自動分割

func test_split_makes_every_piece_fit() -> void:
	var state := _state("house.obj")
	var s := PatternSettings.new()
	# 100×80×70 の家を 4 倍に。一番大きい面は 400×280 mm
	s.target_size_mm = 400.0
	s.max_piece_w_mm = 450.0
	s.max_piece_h_mm = 320.0
	var before := state.islands.size()
	var split := PieceSplitter.split(state, s.split_limit(state.mesh))
	assert_true(split.islands.size() > before, "should split: %d -> %d" % [before, split.islands.size()])
	assert_eq(PieceSplitter.oversized(split, s.split_limit(state.mesh)).size(), 0)
	# 全部の面がどこかのパーツに入っている
	for f in split.mesh.faces.size():
		assert_true(split.face_island[f] >= 0, "face %d unassigned" % f)
	# 型紙（のりしろ込み）も最大サイズに収まる
	var pat := PatternBuilder.build(split, s)
	for pc in pat.pieces:
		assert_true(s.piece_fits(pc.local_bounds().size), "%s %s" % [pc.name, str(pc.local_bounds().size)])
	var warnings := PatternChecker.check(pat)
	for w in warnings:
		assert_true(w.kind != PatternChecker.LARGE, w.text)


func test_split_noop_when_already_fits() -> void:
	var state := _state("house.obj")
	var s := PatternSettings.new()
	s.target_size_mm = 100.0
	s.max_piece_w_mm = 900.0
	s.max_piece_h_mm = 600.0
	var split := PieceSplitter.split(state, s.split_limit(state.mesh))
	assert_eq(split.edge_cut, state.edge_cut)
	assert_eq(s.split_limit(state.mesh).length() > 0.0, true)
	s.max_piece_w_mm = 0.0
	assert_eq(s.split_limit(state.mesh), Vector2.ZERO)


func test_oversized_single_face_is_reported() -> void:
	var state := _state("cube_tri_unwelded.obj")
	var s := PatternSettings.new()
	s.target_size_mm = 300.0
	s.max_piece_w_mm = 100.0
	s.max_piece_h_mm = 100.0
	var split := PieceSplitter.split(state, s.split_limit(state.mesh))
	# 1 面が 300mm 角なので分割しきれない → 警告が出る
	assert_true(PieceSplitter.oversized(split, s.split_limit(state.mesh)).size() > 0)
	var pat := PatternBuilder.build(split, s)
	var large := 0
	for w in PatternChecker.check(pat):
		if w.kind == PatternChecker.LARGE:
			large += 1
	assert_true(large > 0)


# ---------------------------------------------------------------- 警告

func test_min_width() -> void:
	assert_almost(PatternChecker.min_width(PackedVector2Array([Vector2(0, 0), Vector2(50, 0), Vector2(50, 4), Vector2(0, 4)])), 4.0, 1e-4)
	assert_almost(PatternChecker.min_width(PackedVector2Array([Vector2(0, 0), Vector2(10, 0), Vector2(10, 10), Vector2(0, 10)])), 10.0, 1e-4)


func test_tiny_and_narrow_warnings() -> void:
	var pat := _pattern_of(_state("house.obj"), 5.0, 1.5)
	var kinds := {}
	for w in PatternChecker.check(pat):
		kinds[w.kind] = true
		assert_true(w.piece >= 0 and w.piece < pat.pieces.size())
	assert_true(kinds.has(PatternChecker.TINY), str(kinds))
	assert_true(kinds.has(PatternChecker.NARROW), str(kinds))
	# 普通の大きさなら小さい・細いの警告は出ない
	var ok := _pattern_of(_state("house.obj"), 200.0, 1.5)
	for w in PatternChecker.check(ok):
		assert_true(w.kind != PatternChecker.TINY and w.kind != PatternChecker.NARROW, w.text)


# ---------------------------------------------------------------- 組み立て順

func test_assembly_covers_every_piece_and_edge_once() -> void:
	for name in ["robot_boxes.obj", "house.obj", "l_block.obj"]:
		var state := _state(name)
		# 分けて複数パーツにする
		var s := PatternSettings.new()
		s.target_size_mm = 400.0
		s.max_piece_w_mm = 200.0
		s.max_piece_h_mm = 200.0
		state = PieceSplitter.split(state, s.split_limit(state.mesh))
		var pat := PatternBuilder.build(state, s)
		var steps := AssemblyPlanner.plan(pat)
		assert_eq(steps.size(), pat.pieces.size(), name)
		var seen_piece := {}
		var seen_edge := {}
		var group := -1
		for st in steps:
			assert_false(seen_piece.has(st.piece), "%s piece twice" % name)
			seen_piece[st.piece] = true
			if st.group != group:
				assert_true(st.first, "%s: group starts with a base piece" % name)
				group = st.group
			for d in st.joins:
				assert_true(seen_piece.has(d), "%s: partner must already be built" % name)
				assert_eq(pat.pieces[d].group, st.group)
				for n in st.joins[d]:
					assert_false(seen_edge.has(n), "%s edge %d twice" % [name, n])
					seen_edge[n] = true
			for n in st.self_edges:
				assert_false(seen_edge.has(n), "%s edge %d twice" % [name, n])
				seen_edge[n] = true
		assert_eq(seen_edge.size(), pat.edge_label_count, name)
		assert_false(AssemblyPlanner.step_text_ascii(pat, 0, steps[0]).is_empty())


# ---------------------------------------------------------------- 板への配置

func _split_pattern(name: String, size: float, max_mm: float) -> Pattern:
	var state := _state(name)
	var s := PatternSettings.new()
	s.target_size_mm = size
	s.max_piece_w_mm = max_mm
	s.max_piece_h_mm = max_mm
	return PatternBuilder.build(PieceSplitter.split(state, s.split_limit(state.mesh)), s)


func test_board_layout_places_without_overlap() -> void:
	var pat := _split_pattern("robot_boxes.obj", 500.0, 250.0)
	var bs := BoardSettings.new()
	bs.sheet_w_mm = 450.0
	bs.sheet_h_mm = 320.0
	var lay := BoardLayout.build(pat, bs)
	assert_eq(lay.placements.size(), pat.pieces.size())
	assert_eq(lay.unplaced.size(), 0)
	assert_true(lay.sheet_count >= 2, "sheets %d" % lay.sheet_count)
	var pc := lay.problem_counts()
	assert_eq(pc.overlap, 0, "overlap")
	assert_eq(pc.outside, 0, "outside")
	assert_eq(pc.flute_off, 0, "flute")
	assert_true(lay.usage() > 0.1 and lay.usage() <= 1.0, str(lay.usage()))
	# 余白の内側
	for pl in lay.placements:
		var b := LayoutUtil.bounds(pl.xf * pat.pieces[pl.piece].local_points())
		assert_true(b.position.x >= bs.margin_mm - 0.01 and b.position.y >= bs.margin_mm - 0.01, str(b))


func test_board_layout_excludes_groups_and_reports_too_large() -> void:
	var pat := _split_pattern("robot_boxes.obj", 500.0, 0.0)
	var bs := BoardSettings.new()
	bs.sheet_w_mm = 120.0
	bs.sheet_h_mm = 100.0
	var lay := BoardLayout.build(pat, bs, {0: true})
	for pl in lay.placements:
		assert_true(pat.pieces[pl.piece].group != 0)
	assert_true(lay.unplaced.size() > 0)
	for pi in lay.unplaced:
		assert_true(lay.placement_of(pi).outside)


func test_manual_placement_survives_rebuild_with_other_thickness() -> void:
	var state := _state("robot_boxes.obj")
	var pat := _pattern_of(state, 300.0, 1.5)
	var bs := BoardSettings.new()
	var pc := pat.pieces[2]
	var xf := Transform2D(0.7, Vector2(400, 300))
	bs.placements[BoardLayout.key(pc)] = BoardLayout.anchor_entry(pc, 1, xf)
	var lay := BoardLayout.build(pat, bs)
	var pl := lay.placement_of(2)
	assert_true(pl.manual)
	assert_eq(pl.sheet, 1)
	assert_true(pl.xf.is_equal_approx(xf), "%s vs %s" % [str(pl.xf), str(xf)])
	assert_true(lay.sheet_count >= 2)
	# 板厚を変えて作り直しても、目印（根の面）の位置と向きは同じ
	var pat2 := _pattern_of(state, 300.0, 5.0)
	var lay2 := BoardLayout.build(pat2, bs)
	var a1 := lay.placement_of(2).xf * pat.pieces[2].anchor()
	var a2 := lay2.placement_of(2).xf * pat2.pieces[2].anchor()
	assert_true(a1.origin.distance_to(a2.origin) < 1.0, "%s vs %s" % [str(a1.origin), str(a2.origin)])
	assert_almost(wrapf(a1.get_rotation() - a2.get_rotation(), -PI, PI), 0.0, 1e-3)
	# 自動で置くパーツは手で置いたパーツと重ならない
	assert_eq(lay.problem_counts().overlap, 0)


func test_flute_alignment_rotations() -> void:
	var pat := _pattern_of(_state("house.obj"), 150.0)
	var bs := BoardSettings.new()
	for vertical in [true, false]:
		bs.flute_vertical = vertical
		var lay := BoardLayout.build(pat, bs)
		for pl in lay.placements:
			var pc := pat.pieces[pl.piece]
			if not BoardLayout.has_folds(pc):
				continue
			var d := pl.xf.basis_xform(Vector2.from_angle(pc.flute_angle))
			assert_almost(absf(wrapf(d.angle() - bs.flute_angle(), -PI / 2, PI / 2)), 0.0, 1e-3)


func test_print_extra_pages() -> void:
	var pat := _split_pattern("robot_boxes.obj", 500.0, 250.0)
	var ps := PrintSettings.new()
	var lay := PrintLayout.build(pat, ps, "t")
	var n := lay.pages.size()
	var board := BoardLayout.build(pat, BoardSettings.new())
	lay.add_board_pages(board)
	lay.add_assembly_pages(pat, AssemblyPlanner.plan(pat))
	assert_true(lay.pages.size() >= n + 2)
	var pdf := PdfCanvas.new()
	PageRenderer.render_all(lay, pdf)
	var bytes := pdf.to_bytes()
	assert_true(bytes.size() > 1000)
	var text := bytes.get_string_from_ascii()
	assert_true(text.contains("ASSEMBLY ORDER"))
	assert_true(text.contains("BOARD 1"))
	# 板ごとの SVG（裏貼りは鏡像）
	var bl := board.to_print_layout(ps, "t")
	assert_eq(bl.pages.size(), board.sheet_count)
	assert_true(bl.mirrored)
