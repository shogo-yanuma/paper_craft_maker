extends TestCase


func _pattern(name: String, size: float, t := 1.5) -> Pattern:
	var s := PatternSettings.new()
	s.board = BoardSpec.make("t", t, 0.4)
	s.target_size_mm = size
	return PatternBuilder.build(Unfolder.unfold(MeshPipeline.process(load_sample(name))), s)


## 記録するだけのキャンバス
class RecordingCanvas:
	extends PrintCanvas
	var pages := 0
	var strokes: Array[PackedVector2Array] = []
	var texts: PackedStringArray = PackedStringArray()
	var page_size := Vector2.ZERO
	func begin_page(size_mm: Vector2) -> void:
		pages += 1
		page_size = size_mm
	func stroke(pts: PackedVector2Array, _closed: bool, _color: Color, _width: float, _dash := PackedFloat32Array()) -> void:
		strokes.append(pts)
	func text(_pos: Vector2, _angle: float, _size: float, t: String, _color: Color) -> void:
		texts.append(t)


func test_small_pieces_fit_on_one_page() -> void:
	var p := _pattern("house.obj", 50.0)
	var lay := PrintLayout.build(p, PrintSettings.new())
	assert_eq(lay.pages.size(), 1)
	var c := lay.settings.content_rect()
	for item in lay.pages[0].items:
		for pt in item.xf * item.piece.local_points():
			assert_true(c.grow(0.01).has_point(pt), "piece inside printable area")


func test_large_piece_is_tiled_and_fully_covered() -> void:
	var p := _pattern("cube_tri_unwelded.obj", 150.0)  # 展開図は 600mm 以上 → A4 に入らない
	var s := PrintSettings.new()
	var lay := PrintLayout.build(p, s)
	assert_true(lay.pages.size() > 1, "tiled into %d pages" % lay.pages.size())
	var piece := p.pieces[0]
	# 外周の全頂点が、いずれかのページの印刷範囲に入る
	for pt in piece.local_points():
		var covered := false
		for page in lay.pages:
			for item in page.items:
				if item.piece == piece and item.clip.grow(0.01).has_point(item.xf * pt):
					covered = true
		assert_true(covered, "point %s covered" % str(pt))
	# 分割ページには位置合わせマークがある
	var marks := 0
	for page in lay.pages:
		assert_true(page.tiled)
		for item in page.items:
			marks += item.marks.size()
	assert_true(marks > 0, "registration marks")


func test_registration_marks_match_across_tiles() -> void:
	var p := _pattern("cube_tri_unwelded.obj", 150.0)
	var lay := PrintLayout.build(p, PrintSettings.new())
	# 各マークをパーツ座標に戻すと、別のページにも同じ位置のマークがある
	var all := []
	for page in lay.pages:
		for item in page.items:
			var inv := item.xf.affine_inverse()
			for m in item.marks:
				all.append(inv * m)
	for m in all:
		var n := 0
		for o in all:
			if (m as Vector2).distance_to(o) < 0.01:
				n += 1
		assert_true(n >= 2, "mark %s appears on at least two tiles" % str(m))


func test_back_side_is_mirrored() -> void:
	var p := _pattern("house.obj", 50.0)
	var s := PrintSettings.new()
	s.side = PrintSettings.Side.BACK
	var back := PrintLayout.build(p, s)
	assert_true(back.pages[0].items[0].xf.determinant() < 0.0, "mirrored")
	s.side = PrintSettings.Side.FRONT
	var front := PrintLayout.build(p, s)
	assert_true(front.pages[0].items[0].xf.determinant() > 0.0, "not mirrored")


func test_renderer_draws_every_page_and_scale_bar() -> void:
	var p := _pattern("cube_tri_unwelded.obj", 150.0)
	var lay := PrintLayout.build(p, PrintSettings.new(), "cube")
	var canvas := RecordingCanvas.new()
	PageRenderer.render_all(lay, canvas)
	assert_eq(canvas.pages, lay.pages.size())
	assert_true(canvas.texts.has("100 mm"), "scale bar label")
	assert_true(canvas.texts.has("A"), "piece name")


func test_pdf_structure() -> void:
	var p := _pattern("house.obj", 50.0)
	var lay := PrintLayout.build(p, PrintSettings.new(), "house (テスト)")
	var pdf := PdfCanvas.new()
	PageRenderer.render_all(lay, pdf)
	var text := pdf.to_bytes().get_string_from_ascii()
	assert_true(text.begins_with("%PDF-1.4"))
	assert_true(text.strip_edges().ends_with("%%EOF"))
	assert_true(text.contains("/MediaBox [0 0 595.276 841.89]"), "A4 in points")
	assert_false(text.contains("テスト"), "non-ASCII replaced")
	# xref の各オフセットが "N 0 obj" を指している
	var xref := text.substr(text.find("xref\n"))
	var lines := xref.split("\n")
	var count := lines[1].split(" ")[1].to_int()
	for i in range(1, count):
		var off := lines[2 + i].substr(0, 10).to_int()
		assert_true(text.substr(off).begins_with("%d 0 obj" % i), "xref entry %d" % i)
	# startxref
	var sx := text.substr(text.find("startxref\n") + 10).split("\n")[0].to_int()
	assert_true(text.substr(sx).begins_with("xref"))


func test_pdf_escape() -> void:
	assert_eq(PdfCanvas.escape("a(b)c\\d"), "a\\(b\\)c\\\\d")
	assert_eq(PdfCanvas.escape("段ボール A"), "???? A")


func test_svg_single_sheet() -> void:
	var p := _pattern("house.obj", 100.0)
	var lay := PrintLayout.build_single_sheet(p, PrintSettings.new())
	assert_eq(lay.pages.size(), 1)
	var svg := SvgCanvas.new()
	PageRenderer.render_all(lay, svg)
	var text := svg.to_string_svg()
	assert_true(text.contains("<svg"))
	assert_true(text.contains('width="%smm"' % PdfCanvas._n(lay.pages[0].size_mm.x)))
	assert_true(text.contains("<polygon"))


func test_k_from_measurement_roundtrip() -> void:
	assert_almost(BoardSpec.k_from_measurement(50.0, 50.0, 1.5, 0.4), 0.4, 1e-6, "exact → unchanged")
	var bigger := BoardSpec.k_from_measurement(50.0, 50.5, 1.5, 0.4)
	assert_true(bigger < 0.4, "box came out too big → folds consumed less → smaller K")
	# 逆算した K で作り直すと、同じ実測なら誤差 0 になる
	var used := BoardSpec.make("", 1.5, 0.4).fold_shift(PI / 2)
	var fixed := BoardSpec.make("", 1.5, bigger).fold_shift(PI / 2)
	assert_almost(fixed - used, 0.5, 1e-5, "shift grows by the measured error")


func test_test_piece() -> void:
	var s := PatternSettings.new()
	var pat := TestPiece.build_pattern(s)
	assert_eq(pat.pieces.size(), 1)
	var pc := pat.pieces[0]
	var folds := 0
	var w_labels := 0
	for fd in pc.folds:
		if not fd.is_tab:
			folds += 1
	for lb in pc.labels:
		if lb.text == "W":
			w_labels += 1
	assert_eq(folds, 3)
	assert_eq(pat.tab_count, 1)
	assert_eq(w_labels, 2, "two faces sit between two folds")
	var lay := TestPiece.build_layout(s, PrintSettings.new())
	assert_eq(lay.pages.size(), 1)
	assert_true(lay.notes.size() >= 3)


func test_flute_parallel_to_folds() -> void:
	var p := _pattern("test_model1.obj", 100.0)  # 八角柱: 側面の折り線はすべて平行
	var pc := p.pieces[0]
	var main := Vector2.from_angle(pc.flute_angle)
	var parallel := 0
	for fd in pc.folds:
		if not fd.is_tab and absf((fd.b - fd.a).normalized().cross(main)) < 0.05:
			parallel += 1
	assert_true(parallel >= 7, "flute follows the side folds (%d parallel)" % parallel)


func test_no_empty_tiles() -> void:
	var p := _pattern("cube_tri_unwelded.obj", 150.0)
	var lay := PrintLayout.build(p, PrintSettings.new())
	for page in lay.pages:
		for item in page.items:
			var hit := false
			for o in item.piece.outlines:
				if not Geometry2D.intersect_polygons(item.xf * o, PageRenderer._rect_poly(item.clip)).is_empty():
					hit = true
			assert_true(hit, "every tile shows part of the piece")
