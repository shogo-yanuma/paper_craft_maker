class_name TestPiece
extends RefCounted
## 板厚・中立面係数 K を校正するためのテストピース。
## 一辺 SIZE mm の四角い筒（上下は開いている）。組み立てて、折り線 2 本に挟まれた面「W」の外寸を測る。

const SIZE := 50.0
const HEIGHT := 40.0


static func build_mesh() -> PCMesh:
	var m := PCMesh.new()
	var h := SIZE * 0.5
	var corners := [Vector2(-h, -h), Vector2(h, -h), Vector2(h, h), Vector2(-h, h)]
	for c in corners:
		m.add_vertex(Vector3(c.x, 0.0, c.y))
	for c in corners:
		m.add_vertex(Vector3(c.x, HEIGHT, c.y))
	# 側面 4 枚（外向き）
	for i in 4:
		var j := (i + 1) % 4
		m.add_face(PackedInt32Array([i, 4 + i, 4 + j, j]))
	m.rebuild_topology()
	return m


## 現在の段ボール設定でテストピースの型紙を作る。測る面に "W" を付ける。
static func build_pattern(base: PatternSettings) -> Pattern:
	var s := PatternSettings.new()
	s.board = base.board
	s.compensate_thickness = base.compensate_thickness
	s.joint = PatternSettings.Joint.GLUE_TAB
	s.tab_width_mm = base.tab_width_mm
	s.label_size_mm = base.label_size_mm
	var mesh := build_mesh()
	s.target_size_mm = maxf(SIZE, HEIGHT)
	var state := Unfolder.unfold(mesh)
	var pat := PatternBuilder.build(state, s)
	for pc in pat.pieces:
		for f in pc.faces:
			# 左右とも折り辺の面 = 外寸がちょうど折り代 2 つ分の影響を受ける面
			var folds := 0
			for ei in mesh.face_edges[f]:
				var e := mesh.edges[ei]
				if e.is_manifold() and not state.is_cut(ei):
					folds += 1
			if folds == 2:
				var lb := Pattern.TextLabel.new()
				lb.text = "W"
				lb.size_mm = 8.0
				lb.keep_horizontal = true
				lb.pos = Poly2D.centroid(pc.faces[f])
				pc.labels.append(lb)
			elif folds == 1:
				# パーツ名は W のない面へ移す
				for lb in pc.labels:
					if lb.is_piece_name:
						lb.pos = Poly2D.centroid(pc.faces[f])
	return pat


## テストピースの印刷レイアウト（説明付き）
static func build_layout(base: PatternSettings, print_base: PrintSettings) -> PrintLayout:
	var ps := PrintSettings.new()
	ps.paper_name = print_base.paper_name
	ps.landscape = print_base.landscape
	ps.margin_mm = print_base.margin_mm
	ps.side = print_base.side
	ps.color = print_base.color
	var lines := instructions(base.board)
	ps.header_mm = 10.0 + lines.size() * 4.5
	var lay := PrintLayout.build(build_pattern(base), ps, "Calibration test piece")
	lay.notes = lines
	return lay


static func instructions(board: BoardSpec) -> PackedStringArray:
	return PackedStringArray([
		"TEST PIECE  -  board %.1f mm, K %.2f, nominal outer width %.0f mm" % [board.thickness_mm, board.k_factor, SIZE],
		"1. Cut out, crease the fold lines, fold into a square tube and glue the tab.",
		"2. Measure the OUTER width across a face marked W (from outer surface to outer surface).",
		"3. Enter the measured value in the app (Calibration) to compute K.",
	])
