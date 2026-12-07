extends Control
## メイン画面。OBJ 読み込み → 前処理 → 自動展開 → 3D / 2D 表示。
##
## コマンドライン（開発用、`--` の後ろに指定）:
##   --open=<path>        起動時にモデルを開く
##   --screenshot=<path>  数フレーム後に画面を PNG 保存して終了

const SAMPLES := [
	["立方体（三角形・頂点未統合）", "res://samples/cube_tri_unwelded.obj"],
	["家（五角形の妻壁）", "res://samples/house.obj"],
	["L字ブロック（谷折りあり）", "res://samples/l_block.obj"],
	["正二十面体", "res://samples/icosahedron.obj"],
	["八角柱（Blender 書き出し）", "res://samples/test_model1.obj"],
]
const MENU_OPEN := 0
const MENU_RELOAD := 1
const MENU_QUIT := 99

var _settings := MeshPipeline.Settings.new()
var _raw: PCMesh
var _mesh: PCMesh
var _unfold_settings := Unfolder.Settings.new()
var _unfold: UnfoldState
var _current_path := ""

var _mesh_view: MeshView
var _camera: OrbitCamera
var _stats: RichTextLabel
var _status: Label
var _file_dialog: FileDialog
var _merge_check: CheckBox
var _angle_spin: SpinBox
var _unfold_view: UnfoldView
var _camera_2d: PanZoomCamera
var _unfold_stats: RichTextLabel


func _ready() -> void:
	_build_ui()
	get_window().files_dropped.connect(_on_files_dropped)

	var open_path: String = SAMPLES[0][1]
	var screenshot := ""
	for arg in OS.get_cmdline_user_args():
		if arg.begins_with("--open="):
			open_path = arg.trim_prefix("--open=")
		elif arg.begins_with("--screenshot="):
			screenshot = arg.trim_prefix("--screenshot=")
	load_model(open_path)
	if not screenshot.is_empty():
		_take_screenshot_and_quit(screenshot)


# ---------------------------------------------------------------- UI 構築

func _build_ui() -> void:
	var root := VBoxContainer.new()
	root.set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)
	root.add_theme_constant_override("separation", 0)
	add_child(root)

	root.add_child(_build_menu())

	var body := HBoxContainer.new()
	body.size_flags_vertical = Control.SIZE_EXPAND_FILL
	body.add_theme_constant_override("separation", 0)
	root.add_child(body)
	var split := HSplitContainer.new()
	split.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	body.add_child(split)
	split.add_child(_build_3d_view())
	split.add_child(_build_2d_view())
	body.add_child(_build_side_panel())

	var status_bar := PanelContainer.new()
	_status = Label.new()
	_status.text = "準備完了"
	status_bar.add_child(_status)
	root.add_child(status_bar)

	_file_dialog = FileDialog.new()
	_file_dialog.file_mode = FileDialog.FILE_MODE_OPEN_FILE
	_file_dialog.access = FileDialog.ACCESS_FILESYSTEM
	_file_dialog.use_native_dialog = true
	_file_dialog.filters = PackedStringArray(["*.obj ; Wavefront OBJ"])
	_file_dialog.file_selected.connect(load_model)
	add_child(_file_dialog)


func _build_menu() -> MenuBar:
	var bar := MenuBar.new()
	var file_menu := PopupMenu.new()
	file_menu.name = "ファイル"
	bar.add_child(file_menu)
	file_menu.add_item("OBJ を開く...", MENU_OPEN, KEY_MASK_CMD_OR_CTRL | KEY_O)
	file_menu.add_item("再読み込み", MENU_RELOAD, KEY_F5)

	var sample_menu := PopupMenu.new()
	for i in SAMPLES.size():
		sample_menu.add_item(SAMPLES[i][0], i)
	sample_menu.id_pressed.connect(func(id: int) -> void: load_model(SAMPLES[id][1]))
	file_menu.add_submenu_node_item("サンプル", sample_menu)

	file_menu.add_separator()
	file_menu.add_item("終了", MENU_QUIT, KEY_MASK_CMD_OR_CTRL | KEY_Q)
	file_menu.id_pressed.connect(_on_file_menu)

	var view_menu := PopupMenu.new()
	view_menu.name = "表示"
	bar.add_child(view_menu)
	view_menu.add_item("全体を表示 (F)", 0)
	view_menu.add_check_item("辺を表示", 1)
	view_menu.set_item_checked(1, true)
	view_menu.id_pressed.connect(func(id: int) -> void:
		match id:
			0:
				_camera.refit()
				_camera_2d.refit()
			1:
				var checked := not view_menu.is_item_checked(1)
				view_menu.set_item_checked(1, checked)
				_mesh_view.show_edges = checked
	)
	return bar


func _build_3d_view() -> Control:
	var container := SubViewportContainer.new()
	container.stretch = true
	container.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	container.mouse_filter = Control.MOUSE_FILTER_STOP

	var vp := SubViewport.new()
	vp.own_world_3d = true
	vp.msaa_3d = Viewport.MSAA_4X
	container.add_child(vp)

	var env := Environment.new()
	env.background_mode = Environment.BG_COLOR
	env.background_color = Color(0.20, 0.21, 0.24)
	env.ambient_light_source = Environment.AMBIENT_SOURCE_COLOR
	env.ambient_light_color = Color(1, 1, 1)
	env.ambient_light_energy = 0.3
	var we := WorldEnvironment.new()
	we.environment = env
	vp.add_child(we)

	var light := DirectionalLight3D.new()
	light.rotation = Vector3(deg_to_rad(-50), deg_to_rad(35), 0)
	light.light_energy = 1.1
	vp.add_child(light)
	var fill := DirectionalLight3D.new()
	fill.rotation = Vector3(deg_to_rad(30), deg_to_rad(-140), 0)
	fill.light_energy = 0.25
	vp.add_child(fill)

	_camera = OrbitCamera.new()
	vp.add_child(_camera)

	_mesh_view = MeshView.new()
	vp.add_child(_mesh_view)
	return container


func _build_2d_view() -> Control:
	var container := SubViewportContainer.new()
	container.stretch = true
	container.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	container.mouse_filter = Control.MOUSE_FILTER_STOP

	var vp := SubViewport.new()
	vp.disable_3d = true
	vp.msaa_2d = Viewport.MSAA_4X
	vp.transparent_bg = false
	container.add_child(vp)

	var bg := CanvasLayer.new()  # カメラに追従しない背景
	bg.layer = -1
	var bg_rect := ColorRect.new()
	bg_rect.color = Color(0.20, 0.21, 0.24)
	bg_rect.set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)
	bg_rect.mouse_filter = Control.MOUSE_FILTER_IGNORE
	bg.add_child(bg_rect)
	vp.add_child(bg)

	_unfold_view = UnfoldView.new()
	vp.add_child(_unfold_view)
	_camera_2d = PanZoomCamera.new()
	vp.add_child(_camera_2d)
	_camera_2d.view_changed.connect(func() -> void: _unfold_view.set_zoom(_camera_2d.zoom.x))
	return container


func _build_side_panel() -> Control:
	var panel := PanelContainer.new()
	panel.custom_minimum_size = Vector2(340, 0)
	var scroll := ScrollContainer.new()
	scroll.horizontal_scroll_mode = ScrollContainer.SCROLL_MODE_DISABLED
	panel.add_child(scroll)
	var box := VBoxContainer.new()
	box.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	box.add_theme_constant_override("separation", 8)
	scroll.add_child(box)

	box.add_child(_heading("前処理"))
	_merge_check = CheckBox.new()
	_merge_check.text = "同一平面の面を 1 枚にまとめる"
	_merge_check.button_pressed = _settings.merge_coplanar
	_merge_check.toggled.connect(func(on: bool) -> void:
		_settings.merge_coplanar = on
		_angle_spin.editable = on
		_reprocess()
	)
	box.add_child(_merge_check)

	var row := HBoxContainer.new()
	var lbl := Label.new()
	lbl.text = "同一平面とみなす角度"
	lbl.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	row.add_child(lbl)
	_angle_spin = SpinBox.new()
	_angle_spin.min_value = 0.0
	_angle_spin.max_value = 20.0
	_angle_spin.step = 0.1
	_angle_spin.value = _settings.coplanar_angle_deg
	_angle_spin.suffix = "°"
	_angle_spin.value_changed.connect(func(v: float) -> void:
		_settings.coplanar_angle_deg = v
		_reprocess()
	)
	row.add_child(_angle_spin)
	box.add_child(row)

	box.add_child(HSeparator.new())
	box.add_child(_heading("展開"))
	var row2 := HBoxContainer.new()
	var lbl2 := Label.new()
	lbl2.text = "これより急な折り目は切る"
	lbl2.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	lbl2.tooltip_text = "曲げ角（平らなら 0°）。段ボールは鋭角に折れないため、この角度を超える辺は折らずに切り離します。"
	lbl2.mouse_filter = Control.MOUSE_FILTER_PASS
	row2.add_child(lbl2)
	var fold_spin := SpinBox.new()
	fold_spin.min_value = 0.0
	fold_spin.max_value = 179.0
	fold_spin.step = 1.0
	fold_spin.value = _unfold_settings.max_fold_angle_deg
	fold_spin.suffix = "°"
	fold_spin.value_changed.connect(func(v: float) -> void:
		_unfold_settings.max_fold_angle_deg = v
		_run_unfold()
	)
	row2.add_child(fold_spin)
	box.add_child(row2)
	_unfold_stats = RichTextLabel.new()
	_unfold_stats.bbcode_enabled = true
	_unfold_stats.fit_content = true
	_unfold_stats.scroll_active = false
	box.add_child(_unfold_stats)

	box.add_child(HSeparator.new())
	box.add_child(_heading("メッシュ情報"))
	_stats = RichTextLabel.new()
	_stats.bbcode_enabled = true
	_stats.fit_content = true
	_stats.scroll_active = false
	_stats.selection_enabled = true
	box.add_child(_stats)

	box.add_child(HSeparator.new())
	box.add_child(_heading("凡例（3D）"))
	var legend := RichTextLabel.new()
	legend.bbcode_enabled = true
	legend.fit_content = true
	legend.scroll_active = false
	legend.text = "\n".join([
		_swatch(MeshView.COLOR_CUT, "切る辺（展開後）"),
		_swatch(MeshView.COLOR_MOUNTAIN.lightened(0.5), "山折り（凸）"),
		_swatch(MeshView.COLOR_VALLEY, "谷折り（凹）"),
		_swatch(MeshView.COLOR_FLAT, "平ら（折り目なし）"),
		_swatch(MeshView.COLOR_BOUNDARY, "境界辺（穴が開いている）"),
		_swatch(MeshView.COLOR_NON_MANIFOLD, "非多様体辺（3 面以上が接続）"),
		_swatch(MeshView.COLOR_INCONSISTENT, "面の向きが不揃い"),
		"[color=#d94040]■[/color] 赤い面 = 裏面が見えている",
	])
	box.add_child(legend)

	box.add_child(_heading("凡例（展開図）"))
	var legend2 := RichTextLabel.new()
	legend2.bbcode_enabled = true
	legend2.fit_content = true
	legend2.scroll_active = false
	legend2.text = "\n".join([
		_swatch(Color(0.85, 0.85, 0.85), "切り取り線（実線）"),
		"[color=#%s]━ ・ ━[/color] 山折り（一点鎖線）" % UnfoldView.COLOR_MOUNTAIN.lightened(0.2).to_html(false),
		"[color=#%s]━ ━ ━[/color] 谷折り（破線）" % UnfoldView.COLOR_VALLEY.lightened(0.3).to_html(false),
		"数字 = パーツ番号（3D と同じ色）",
	])
	box.add_child(legend2)

	box.add_child(HSeparator.new())
	var help := Label.new()
	help.text = "3D: 右/中ドラッグで回転、Shift + ドラッグで移動\n2D: 右/中ドラッグで移動\nホイール: ズーム　F: 全体表示\nOBJ ファイルのドラッグ＆ドロップで開けます"
	help.add_theme_color_override("font_color", Color(0.7, 0.7, 0.7))
	box.add_child(help)
	return panel


func _heading(text: String) -> Label:
	var l := Label.new()
	l.text = text
	l.add_theme_font_size_override("font_size", 17)
	return l


func _swatch(c: Color, text: String) -> String:
	return "[color=#%s]━━[/color] %s" % [c.to_html(false), text]


# ---------------------------------------------------------------- 処理

func load_model(path: String) -> void:
	var raw := ObjImporter.load_file(path)
	if raw == null:
		_set_status("読み込み失敗: " + ObjImporter.last_error, true)
		return
	_raw = raw
	_current_path = path
	_reprocess()
	_camera.fit(_mesh.get_aabb())
	_set_status("読み込みました: " + path)
	await get_tree().process_frame  # 2D ビューの大きさが決まってからフィット
	_camera_2d.fit(_unfold_view.content_rect())


func _reprocess() -> void:
	if _raw == null:
		return
	var t0 := Time.get_ticks_msec()
	_mesh = MeshPipeline.process(_raw, _settings)
	_update_stats(Time.get_ticks_msec() - t0)
	_run_unfold()


func _run_unfold() -> void:
	if _mesh == null:
		return
	var t0 := Time.get_ticks_msec()
	_unfold = Unfolder.unfold(_mesh, _unfold_settings)
	var elapsed := Time.get_ticks_msec() - t0
	_mesh_view.set_mesh(_mesh, _unfold)
	_unfold_view.set_state(_unfold)
	_unfold_view.set_zoom(_camera_2d.zoom.x)
	var lines: PackedStringArray = [
		"パーツ数: [b]%d[/b]" % _unfold.islands.size(),
		"折る辺 %d / 切る辺 %d" % [_unfold.fold_edge_count(), _unfold.cut_edge_count()],
	]
	if not _unfold.skipped_faces.is_empty():
		lines.append("[color=#ffb347]▲ 展開できなかった面: %d[/color]" % _unfold.skipped_faces.size())
	lines.append("[color=#999999]展開時間 %d ms[/color]" % elapsed)
	_unfold_stats.text = "\n".join(lines)


func _update_stats(elapsed_ms: int) -> void:
	var s := _mesh.get_stats()
	var n := _mesh.notes
	var size := _mesh.get_aabb().size
	var lines: PackedStringArray = [
		"[b]%s[/b]" % _current_path.get_file(),
		"寸法: %.1f × %.1f × %.1f" % [size.x, size.y, size.z],
		"",
		"元データ: 頂点 %d / 面 %d" % [n.get("source_vertices", 0), n.get("source_faces", 0)],
		"前処理後: 頂点 %d / 面 %d / 辺 %d" % [s.vertices, s.faces, s.edges],
		"　三角形換算 %d、最大 %d 角形" % [s.triangles, s.max_face_vertices],
		"　統合した頂点 %d、まとめた面グループ %d" % [n.get("welded_vertices", 0), n.get("merged_groups", 0)],
		"",
		"折り目: 山 %d / 谷 %d / 平ら %d" % [s.mountain_edges, s.valley_edges, s.flat_edges],
		"表面積: %.1f" % s.total_area,
		"",
		_check_line("境界辺（穴）", s.boundary_edges),
		_check_line("非多様体辺", s.non_manifold_edges),
		_check_line("向きが不揃いな辺", s.inconsistent_edges),
		_check_line("退化した面", s.degenerate_faces + n.get("removed_degenerate_faces", 0)),
		_check_line("重複面（除去済み）", n.get("removed_duplicate_faces", 0)),
		_check_line("統合できなかった面グループ", n.get("merge_failed_groups", 0)),
		"",
		"[color=#999999]処理時間 %d ms[/color]" % elapsed_ms,
	]
	if s.faces > 300:
		lines.append("[color=#ffb347]▲ 面が多すぎます。段ボール工作には 300 面以下を推奨します[/color]")
	_stats.text = "\n".join(lines)


func _check_line(label: String, count: int) -> String:
	if count == 0:
		return "[color=#7ccf7c]●[/color] %s: 0" % label
	return "[color=#ffb347]▲ %s: %d[/color]" % [label, count]


func _set_status(text: String, error := false) -> void:
	_status.text = text
	_status.add_theme_color_override("font_color", Color(1, 0.5, 0.5) if error else Color(0.85, 0.85, 0.85))
	if error:
		push_warning(text)


func _on_file_menu(id: int) -> void:
	match id:
		MENU_OPEN:
			_file_dialog.popup_centered_ratio(0.6)
		MENU_RELOAD:
			if not _current_path.is_empty():
				load_model(_current_path)
		MENU_QUIT:
			get_tree().quit()


func _on_files_dropped(files: PackedStringArray) -> void:
	for f in files:
		if f.get_extension().to_lower() == "obj":
			load_model(f)
			return
	_set_status("OBJ ファイルをドロップしてください", true)


func _take_screenshot_and_quit(path: String) -> void:
	for i in 10:
		await get_tree().process_frame
	await RenderingServer.frame_post_draw
	get_viewport().get_texture().get_image().save_png(path)
	print("screenshot saved: ", path)
	get_tree().quit()
