extends Control
## メイン画面。OBJ 読み込み → 前処理 → 自動展開 → 型紙生成 → 3D / 2D 表示 → 印刷（PDF / SVG）。
##
## コマンドライン（開発用、`--` の後ろに指定）:
##   --open=<path>        起動時にモデル（.obj）かプロジェクト（.pcm）を開く
##   --save-project=<path> 読み込んだ後にプロジェクトとして保存して終了（動作確認用）
##   --tab=pattern|board|print  表示するタブ
##   --max-piece=WxH / --sheet=WxH / --split  パーツの最大サイズ・板の大きさ・分割の実行
##   --step=<n>           組み立て手順 n（0 始まり）を 3D に表示
##   --panel-scroll=<px>  右の設定欄をスクロール
##   --screenshot=<path>  数フレーム後に画面を PNG 保存して終了
##   --zoom-piece         （スクリーンショット用）2D ビューを最初のパーツに寄せる
##   --board=<n>          段ボールの種類（プリセットの番号）
##   --preview            2D ビューを印刷プレビューにする
##   --size=<mm>          完成サイズ（最大辺）
##   --export-pdf=<path>  型紙 PDF を書き出して終了（動作確認用）
##   --select-edge=<n>    辺 n を選ぶ（--toggle で 切る⇔つなぐ）
##   --select-face=<n>    面 n のパーツを選ぶ

const SAMPLES := [
	["立方体（三角形・頂点未統合）", "res://samples/cube_tri_unwelded.obj"],
	["家（五角形の妻壁）", "res://samples/house.obj"],
	["L字ブロック（谷折りあり）", "res://samples/l_block.obj"],
	["正二十面体", "res://samples/icosahedron.obj"],
	["八角柱（Blender 書き出し）", "res://samples/test_model1.obj"],
	["箱ロボット（6 部位）", "res://samples/robot_boxes.obj"],
	["箱ロボット 500mm・3mm 板（プロジェクト: 分割・板の配置済み）", "res://samples/robot_boxes_500mm.pcm"],
]
const MENU_OPEN := 0
const MENU_RELOAD := 1
const MENU_EXPORT_PDF := 2
const MENU_EXPORT_SVG := 3
const MENU_EXPORT_TEST := 4
const MENU_SAVE := 5
const MENU_SAVE_AS := 6
const MENU_EXPORT_BOARD_SVG := 7
const TAB_PATTERN := 0
const TAB_BOARD := 1
const TAB_PRINT := 2
const MENU_QUIT := 99

var _mesh_settings := MeshPipeline.Settings.new()
var _unfold_settings := Unfolder.Settings.new()
var _pattern_settings := PatternSettings.new()
var _print_settings := PrintSettings.new()
var _board_settings := BoardSettings.new()
var _boards := BoardSpec.presets()

var _raw: PCMesh
var _mesh: PCMesh
var _unfold: UnfoldState
var _pattern: Pattern
var _print_layout: PrintLayout
var _board_layout: BoardLayout
## 組み立て順（AssemblyPlanner.Step）と、3D で表示中の手順（-1 = 表示しない）
var _steps: Array = []
var _step_index := -1
var _current_path := ""
## 保存先のプロジェクトファイル（未保存なら空）
var _project_path := ""
var _dirty := false
var _side_panel: Control
var _body: HBoxContainer

var _mesh_view: MeshView
var _camera: OrbitCamera
var _pattern_view: PatternView
var _camera_2d: PanZoomCamera
var _preview_view: PrintPreviewView
var _board_view: BoardView
var _checks_label: RichTextLabel
var _assembly_label: RichTextLabel
var _step_label: Label
var _board_stats: RichTextLabel
var _max_w_spin: SpinBox
var _max_h_spin: SpinBox
# 板の配置のドラッグ
var _drag_piece := -1
var _drag_start: Array = []
var _drag_from_xf := Transform2D.IDENTITY
var _view_tabs: TabBar
var _save_dialog: FileDialog
var _save_kind := MENU_EXPORT_PDF
var _print_stats: RichTextLabel
var _calib_result: Label

# 選択と編集
var _sel_edge := -1
var _sel_island := -1
var _sel_label: RichTextLabel
var _edit_message: Label
var _undo := UndoRedo.new()
var _status: Label
var _file_dialog: FileDialog

var _board_option: OptionButton
var _thickness_spin: SpinBox
var _k_spin: SpinBox
var _size_spin: SpinBox
var _size_note: Label
var _tab_spin: SpinBox
var _pattern_stats: RichTextLabel
var _parts_box: VBoxContainer
var _gsm_spin: SpinBox
var _mesh_stats: RichTextLabel


func _ready() -> void:
	_build_ui()
	get_window().files_dropped.connect(_on_files_dropped)

	var open_file: String = SAMPLES[0][1]
	var screenshot := ""
	var zoom_piece := false
	var export_pdf := ""
	var size_override := 0.0
	var select_edge := -1
	var select_face := -1
	var toggle := false
	var tab := -1
	var step := -1
	for arg in OS.get_cmdline_user_args():
		if arg.begins_with("--open="):
			open_file = arg.trim_prefix("--open=")
		elif arg.begins_with("--screenshot="):
			screenshot = arg.trim_prefix("--screenshot=")
		elif arg == "--zoom-piece":
			zoom_piece = true
		elif arg.begins_with("--size="):
			size_override = arg.trim_prefix("--size=").to_float()
		elif arg.begins_with("--select-edge="):
			select_edge = arg.trim_prefix("--select-edge=").to_int()
		elif arg.begins_with("--select-face="):
			select_face = arg.trim_prefix("--select-face=").to_int()
		elif arg == "--toggle":
			toggle = true
		elif arg == "--preview":
			tab = TAB_PRINT
		elif arg.begins_with("--tab="):
			tab = {"pattern": TAB_PATTERN, "board": TAB_BOARD, "print": TAB_PRINT}.get(arg.trim_prefix("--tab="), TAB_PATTERN)
		elif arg.begins_with("--max-piece="):
			var wh := arg.trim_prefix("--max-piece=").split("x")
			_pattern_settings.max_piece_w_mm = wh[0].to_float()
			_pattern_settings.max_piece_h_mm = wh[1].to_float()
			_max_w_spin.set_value_no_signal(_pattern_settings.max_piece_w_mm)
			_max_h_spin.set_value_no_signal(_pattern_settings.max_piece_h_mm)
		elif arg.begins_with("--sheet="):
			var wh := arg.trim_prefix("--sheet=").split("x")
			_board_settings.sheet_w_mm = wh[0].to_float()
			_board_settings.sheet_h_mm = wh[1].to_float()
		elif arg.begins_with("--step="):
			step = arg.trim_prefix("--step=").to_int()
		elif arg.begins_with("--export-pdf="):
			export_pdf = arg.trim_prefix("--export-pdf=")
		elif arg.begins_with("--board="):
			var bi := clampi(arg.trim_prefix("--board=").to_int(), 0, _boards.size() - 1)
			_board_option.select(bi)
			_on_board_selected(bi)
	await open_path(open_file)
	if size_override > 0.0:
		_size_spin.value = size_override
		await get_tree().process_frame
		_fit_2d()
	if "--split" in OS.get_cmdline_user_args():
		_split_action()
	for arg in OS.get_cmdline_user_args():
		if arg.begins_with("--drag-piece="):
			# 動作確認用: パーツ n の中心を押して (dx, dy) mm ドラッグし、R で回す
			var v := arg.trim_prefix("--drag-piece=").split(",")
			_view_tabs.current_tab = TAB_BOARD
			var pi := v[0].to_int()
			var pl := _board_layout.placement_of(pi)
			var c := LayoutUtil.bounds(pl.xf * _pattern.pieces[pi].faces[_pattern.pieces[pi].root_face]).get_center()
			var world := _board_view.sheet_to_world(pl.sheet, c)
			_on_board_pressed(world)
			_on_board_dragged(world + Vector2(v[1].to_float(), v[2].to_float()))
			_on_board_released(world + Vector2(v[1].to_float(), v[2].to_float()), true)
		elif arg.begins_with("--dblclick-piece="):
			# 動作確認用: 板の配置でパーツ n をダブルクリック
			var pi := arg.trim_prefix("--dblclick-piece=").to_int()
			_view_tabs.current_tab = TAB_BOARD
			var pl := _board_layout.placement_of(pi)
			var c := LayoutUtil.bounds(pl.xf * _pattern.pieces[pi].faces[_pattern.pieces[pi].root_face]).get_center()
			await get_tree().process_frame
			_on_2d_clicked(_board_view.sheet_to_world(pl.sheet, c), true)
		elif arg == "--rotate":
			_rotate_selected_piece()
	for arg in OS.get_cmdline_user_args():
		if arg.begins_with("--save-project="):
			if select_edge >= 0:
				_handle_pick(select_edge, -1, toggle)
			save_project(arg.trim_prefix("--save-project="))
			get_tree().quit()
			return
	if not export_pdf.is_empty():
		_save_kind = MENU_EXPORT_PDF
		_on_save_path(export_pdf)
		get_tree().quit()
		return
	if tab >= 0:
		_view_tabs.current_tab = tab
	for arg in OS.get_cmdline_user_args():
		if arg.begins_with("--panel-scroll="):
			await get_tree().process_frame
			(_side_panel.get_child(0) as ScrollContainer).scroll_vertical = arg.trim_prefix("--panel-scroll=").to_int()
	if step >= 0:
		_show_step(step)
	if select_edge >= 0:
		_handle_pick(select_edge, -1, toggle)
	elif select_face >= 0:
		_handle_pick(-1, select_face, false)
	if zoom_piece and _pattern != null and not _pattern.pieces.is_empty():
		var b := _pattern.pieces[0].sheet_bounds()
		_camera_2d.fit(Rect2(Vector2(b.position.x, -b.end.y), b.size * Vector2(0.55, 0.55)))
	if not screenshot.is_empty():
		_take_screenshot_and_quit(screenshot)


func _exit_tree() -> void:
	_undo.free()  # UndoRedo は RefCounted ではないので明示的に解放する


# ================================================================ UI 構築

func _build_ui() -> void:
	var root := VBoxContainer.new()
	root.set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)
	root.add_theme_constant_override("separation", 0)
	add_child(root)
	root.add_child(_build_menu())

	_body = HBoxContainer.new()
	_body.size_flags_vertical = Control.SIZE_EXPAND_FILL
	_body.add_theme_constant_override("separation", 0)
	root.add_child(_body)
	var split := HSplitContainer.new()
	split.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	_body.add_child(split)
	split.add_child(_build_3d_view())
	split.add_child(_build_2d_view())
	_side_panel = _build_side_panel()
	_body.add_child(_side_panel)

	var status_bar := PanelContainer.new()
	_status = Label.new()
	_status.text = "準備完了"
	status_bar.add_child(_status)
	root.add_child(status_bar)

	_file_dialog = FileDialog.new()
	_file_dialog.file_mode = FileDialog.FILE_MODE_OPEN_FILE
	_file_dialog.access = FileDialog.ACCESS_FILESYSTEM
	_file_dialog.use_native_dialog = true
	_file_dialog.filters = PackedStringArray(["*.obj, *.pcm ; OBJ / プロジェクト", "*.obj ; Wavefront OBJ", "*.pcm ; プロジェクト"])
	_file_dialog.file_selected.connect(open_path)
	add_child(_file_dialog)

	_save_dialog = FileDialog.new()
	_save_dialog.file_mode = FileDialog.FILE_MODE_SAVE_FILE
	_save_dialog.access = FileDialog.ACCESS_FILESYSTEM
	_save_dialog.use_native_dialog = true
	_save_dialog.file_selected.connect(_on_save_path)
	add_child(_save_dialog)


func _build_menu() -> MenuBar:
	var bar := MenuBar.new()
	var file_menu := PopupMenu.new()
	file_menu.name = "ファイル"
	bar.add_child(file_menu)
	file_menu.add_item("開く（OBJ / プロジェクト）...", MENU_OPEN, KEY_MASK_CMD_OR_CTRL | KEY_O)
	file_menu.add_item("プロジェクトを保存", MENU_SAVE, KEY_MASK_CMD_OR_CTRL | KEY_S)
	file_menu.add_item("名前を付けて保存...", MENU_SAVE_AS, KEY_MASK_CMD_OR_CTRL | KEY_MASK_SHIFT | KEY_S)
	file_menu.add_item("OBJ を再読み込み", MENU_RELOAD, KEY_F5)
	var sample_menu := PopupMenu.new()
	for i in SAMPLES.size():
		sample_menu.add_item(SAMPLES[i][0], i)
	sample_menu.id_pressed.connect(func(id: int) -> void: open_path(SAMPLES[id][1]))
	file_menu.add_submenu_node_item("サンプル", sample_menu)
	file_menu.add_separator()
	file_menu.add_item("型紙を PDF で書き出す...", MENU_EXPORT_PDF, KEY_MASK_CMD_OR_CTRL | KEY_P)
	file_menu.add_item("型紙を SVG で書き出す（1 枚）...", MENU_EXPORT_SVG)
	file_menu.add_item("板ごとに SVG で書き出す...", MENU_EXPORT_BOARD_SVG)
	file_menu.add_item("テストピースを PDF で書き出す...", MENU_EXPORT_TEST)
	file_menu.add_separator()
	file_menu.add_item("終了", MENU_QUIT, KEY_MASK_CMD_OR_CTRL | KEY_Q)
	file_menu.id_pressed.connect(_on_file_menu)

	var edit_menu := PopupMenu.new()
	edit_menu.name = "編集"
	bar.add_child(edit_menu)
	edit_menu.add_item("元に戻す", 0, KEY_MASK_CMD_OR_CTRL | KEY_Z)
	edit_menu.add_item("やり直す", 1, KEY_MASK_CMD_OR_CTRL | KEY_Y)
	edit_menu.add_separator()
	edit_menu.add_item("選んだ辺を 切る / つなぐ", 2, KEY_SPACE)
	edit_menu.add_item("のりしろを反対側へ", 3, KEY_T)
	edit_menu.add_item("自動展開をやり直す", 4)
	edit_menu.add_item("選択を解除", 5, KEY_ESCAPE)
	edit_menu.add_separator()
	edit_menu.add_item("大きいパーツを分割する", 7)
	edit_menu.add_item("選んだパーツを 90° 回す・右回り（板の配置）", 6, KEY_R)
	edit_menu.add_item("選んだパーツを 90° 回す・左回り（板の配置）", 9, KEY_MASK_SHIFT | KEY_R)
	edit_menu.add_item("板の配置を自動で並べ直す", 8)
	edit_menu.id_pressed.connect(func(id: int) -> void:
		match id:
			0: _do_undo()
			1: _do_redo()
			2: _toggle_selected_edge()
			3: _flip_selected_tab()
			4: _auto_unfold_action()
			5: _select(-1, -1)
			6: _rotate_selected_piece(-PI / 2)
			9: _rotate_selected_piece(PI / 2)
			7: _split_action()
			8: _reset_placements()
	)

	var view_menu := PopupMenu.new()
	view_menu.name = "表示"
	bar.add_child(view_menu)
	view_menu.add_item("全体を表示 (F)", 0)
	view_menu.add_check_item("3D の辺を表示", 1)
	view_menu.set_item_checked(1, true)
	view_menu.add_check_item("型紙の文字を表示", 2)
	view_menu.set_item_checked(2, true)
	view_menu.id_pressed.connect(func(id: int) -> void:
		match id:
			0:
				_camera.refit()
				_fit_2d()
			1, 2:
				var on := not view_menu.is_item_checked(id)
				view_menu.set_item_checked(id, on)
				if id == 1:
					_mesh_view.show_edges = on
				else:
					_pattern_view.show_labels = on
					_pattern_view.queue_redraw()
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
	_camera.clicked.connect(_on_3d_clicked)
	_mesh_view = MeshView.new()
	vp.add_child(_mesh_view)
	return container


func _build_2d_view() -> Control:
	var wrap := VBoxContainer.new()
	wrap.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	wrap.add_theme_constant_override("separation", 0)
	_view_tabs = TabBar.new()
	_view_tabs.add_tab("型紙")
	_view_tabs.add_tab("板の配置")
	_view_tabs.add_tab("印刷プレビュー")
	_view_tabs.tab_changed.connect(func(i: int) -> void:
		_pattern_view.visible = i == TAB_PATTERN
		_board_view.visible = i == TAB_BOARD
		_preview_view.visible = i == TAB_PRINT
		_fit_2d()
	)
	wrap.add_child(_view_tabs)

	var container := SubViewportContainer.new()
	container.stretch = true
	container.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	container.size_flags_vertical = Control.SIZE_EXPAND_FILL
	container.mouse_filter = Control.MOUSE_FILTER_STOP
	wrap.add_child(container)
	var vp := SubViewport.new()
	vp.disable_3d = true
	vp.msaa_2d = Viewport.MSAA_4X
	container.add_child(vp)

	var bg := CanvasLayer.new()  # カメラに追従しない背景
	bg.layer = -1
	var bg_rect := ColorRect.new()
	bg_rect.color = Color(0.20, 0.21, 0.24)
	bg_rect.set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)
	bg_rect.mouse_filter = Control.MOUSE_FILTER_IGNORE
	bg.add_child(bg_rect)
	vp.add_child(bg)

	_pattern_view = PatternView.new()
	vp.add_child(_pattern_view)
	_preview_view = PrintPreviewView.new()
	_preview_view.visible = false
	vp.add_child(_preview_view)
	_board_view = BoardView.new()
	_board_view.visible = false
	vp.add_child(_board_view)
	_camera_2d = PanZoomCamera.new()
	vp.add_child(_camera_2d)
	_camera_2d.clicked.connect(_on_2d_clicked)
	_camera_2d.left_pressed.connect(_on_board_pressed)
	_camera_2d.left_dragged.connect(_on_board_dragged)
	_camera_2d.left_released.connect(_on_board_released)
	_camera_2d.view_changed.connect(func() -> void:
		_pattern_view.set_zoom(_camera_2d.zoom.x)
		_preview_view.set_zoom(_camera_2d.zoom.x)
		_board_view.set_zoom(_camera_2d.zoom.x)
	)
	return wrap


func _fit_2d() -> void:
	if _view_tabs.current_tab == TAB_PRINT:
		_camera_2d.fit(_preview_view.content_rect())
	elif _view_tabs.current_tab == TAB_BOARD:
		_camera_2d.fit(_board_view.board_rect())
	else:
		_camera_2d.fit(_pattern_view.content_rect())


func _build_side_panel() -> Control:
	var panel := PanelContainer.new()
	panel.custom_minimum_size = Vector2(360, 0)
	var scroll := ScrollContainer.new()
	scroll.horizontal_scroll_mode = ScrollContainer.SCROLL_MODE_DISABLED
	panel.add_child(scroll)
	var box := VBoxContainer.new()
	box.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	box.add_theme_constant_override("separation", 6)
	scroll.add_child(box)

	# ---- 選択と編集
	box.add_child(_heading("選択と編集"))
	_sel_label = _rich()
	_sel_label.text = "[color=#999999]3D か型紙の辺・面をクリックして選びます[/color]"
	box.add_child(_sel_label)
	var edit_row := HBoxContainer.new()
	var toggle_btn := Button.new()
	toggle_btn.text = "切る / つなぐ"
	toggle_btn.tooltip_text = "選んだ辺を切る、またはつなぐ（Space / ダブルクリック）"
	toggle_btn.focus_mode = Control.FOCUS_NONE
	toggle_btn.pressed.connect(_toggle_selected_edge)
	edit_row.add_child(toggle_btn)
	var flip_btn := Button.new()
	flip_btn.text = "のりしろを反対側へ"
	flip_btn.tooltip_text = "選んだ切る辺の、のりしろを付ける面を入れ替える（T）"
	flip_btn.focus_mode = Control.FOCUS_NONE
	flip_btn.pressed.connect(_flip_selected_tab)
	edit_row.add_child(flip_btn)
	box.add_child(edit_row)
	var undo_row := HBoxContainer.new()
	for item in [["元に戻す", _do_undo, "Ctrl+Z"], ["やり直す", _do_redo, "Ctrl+Y"], ["自動展開をやり直す", _auto_unfold_action, "手動の編集を捨てて自動で展開し直す"]]:
		var b := Button.new()
		b.text = item[0]
		b.tooltip_text = item[2]
		b.focus_mode = Control.FOCUS_NONE
		b.pressed.connect(item[1])
		undo_row.add_child(b)
	box.add_child(undo_row)
	_edit_message = _note("")
	_edit_message.add_theme_color_override("font_color", Color(1.0, 0.7, 0.4))
	box.add_child(_edit_message)
	box.add_child(_note("クリック: 選択　ダブルクリック / Space: 切る⇔つなぐ　T: のりしろを反対側へ　Esc: 解除"))

	# ---- 段ボールとサイズ
	box.add_child(HSeparator.new())
	box.add_child(_heading("段ボールとサイズ"))
	_board_option = OptionButton.new()
	for b in _boards:
		_board_option.add_item(b.name)
	_board_option.add_item("カスタム")
	_board_option.select(_boards.size())
	for i in _boards.size():
		var b := _boards[i]
		var cur := _pattern_settings.board
		if b.name == cur.name and is_equal_approx(b.thickness_mm, cur.thickness_mm) \
				and is_equal_approx(b.k_factor, cur.k_factor) and is_equal_approx(b.grammage_gsm, cur.grammage_gsm):
			_board_option.select(i)
	_board_option.item_selected.connect(_on_board_selected)
	box.add_child(_row("段ボールの種類", _board_option))

	_thickness_spin = _spin(0.0, 15.0, 0.1, _pattern_settings.board.thickness_mm, " mm")
	_thickness_spin.value_changed.connect(func(v: float) -> void:
		_custom_board().thickness_mm = v
		_rebuild_pattern()
	)
	box.add_child(_row("板厚", _thickness_spin, "段ボールの厚み。ノギスで測るのが確実です。"))

	_k_spin = _spin(0.0, 1.0, 0.01, _pattern_settings.board.k_factor, "")
	_k_spin.value_changed.connect(func(v: float) -> void:
		_custom_board().k_factor = v
		_rebuild_pattern()
	)
	_gsm_spin = _spin(10.0, 3000.0, 10.0, _pattern_settings.board.grammage_gsm, " g/m²")
	_gsm_spin.value_changed.connect(func(v: float) -> void:
		_custom_board().grammage_gsm = v
		_rebuild_pattern()
	)
	box.add_child(_row("坪量（重さ）", _gsm_spin,
		"1 m² あたりの重さ。重さの見積もりに使います。\nA4 の大きさに切った段ボールを量り、その重さ(g) × 16 が目安です。"))
	box.add_child(_row("中立面係数 K", _k_spin,
		"折り代補正の係数。曲げても長さが変わらない層の位置（内側から K×板厚）。\nM4 のテストピースで実測して合わせます。"))

	var comp := CheckBox.new()
	comp.text = "板厚を補正する（突き合わせ・折り代）"
	comp.button_pressed = _pattern_settings.compensate_thickness
	comp.toggled.connect(func(on: bool) -> void:
		_pattern_settings.compensate_thickness = on
		_rebuild_pattern()
	)
	box.add_child(comp)

	_size_spin = _spin(10.0, 3000.0, 1.0, _pattern_settings.target_size_mm, " mm")
	_size_spin.value_changed.connect(func(v: float) -> void:
		_pattern_settings.target_size_mm = v
		_rebuild_pattern()
	)
	box.add_child(_row("完成サイズ（最大辺）", _size_spin))
	_size_note = _note("")
	box.add_child(_size_note)

	# ---- 接合
	box.add_child(HSeparator.new())
	box.add_child(_heading("接合"))
	var joint := OptionButton.new()
	joint.add_item("のりしろ（タブ）", PatternSettings.Joint.GLUE_TAB)
	joint.add_item("突き合わせ（ホットボンド）", PatternSettings.Joint.BUTT)
	joint.select(joint.get_item_index(_pattern_settings.joint))
	joint.item_selected.connect(func(i: int) -> void:
		_pattern_settings.joint = joint.get_item_id(i)
		_tab_spin.editable = _pattern_settings.joint == PatternSettings.Joint.GLUE_TAB
		_rebuild_pattern()
	)
	box.add_child(_row("接合方法", joint))
	_tab_spin = _spin(3.0, 50.0, 1.0, _pattern_settings.tab_width_mm, " mm")
	_tab_spin.editable = _pattern_settings.joint == PatternSettings.Joint.GLUE_TAB
	_tab_spin.value_changed.connect(func(v: float) -> void:
		_pattern_settings.tab_width_mm = v
		_rebuild_pattern()
	)
	box.add_child(_row("のりしろの幅", _tab_spin))
	var tie := CheckBox.new()
	tie.text = "結束バンド用の留め穴を開ける"
	tie.tooltip_text = "のりしろと相手の面の重なる位置に、2 つ 1 組の穴を開けます。
接着剤なしで組めて、分解もできます。"
	tie.button_pressed = _pattern_settings.tie_holes
	var hole_spin := _spin(1.0, 10.0, 0.1, _pattern_settings.hole_diameter_mm, " mm")
	var spacing_spin := _spin(20.0, 200.0, 5.0, _pattern_settings.hole_spacing_mm, " mm")
	hole_spin.editable = tie.button_pressed
	spacing_spin.editable = tie.button_pressed
	tie.toggled.connect(func(on: bool) -> void:
		_pattern_settings.tie_holes = on
		hole_spin.editable = on
		spacing_spin.editable = on
		_rebuild_pattern()
	)
	hole_spin.value_changed.connect(func(v: float) -> void:
		_pattern_settings.hole_diameter_mm = v
		_rebuild_pattern()
	)
	spacing_spin.value_changed.connect(func(v: float) -> void:
		_pattern_settings.hole_spacing_mm = v
		_rebuild_pattern()
	)
	box.add_child(tie)
	box.add_child(_row("穴の直径", hole_spin, "2.5mm 幅の結束バンドなら 3.5mm。目打ちやドリルで開けます。"))
	box.add_child(_row("留め穴の間隔の目安", spacing_spin, "1 辺にこの間隔で 2 つ 1 組の穴を並べます（最低 1 組）。"))
	var label_spin := _spin(1.5, 20.0, 0.5, _pattern_settings.label_size_mm, " mm")
	label_spin.value_changed.connect(func(v: float) -> void:
		_pattern_settings.label_size_mm = v
		_rebuild_pattern()
	)
	box.add_child(_row("辺番号の文字の高さ", label_spin))

	# ---- 展開
	box.add_child(HSeparator.new())
	box.add_child(_heading("展開"))
	var fold_spin := _spin(0.0, 179.0, 1.0, _unfold_settings.max_fold_angle_deg, "°")
	fold_spin.value_changed.connect(func(v: float) -> void:
		_unfold_settings.max_fold_angle_deg = v
		_auto_unfold_action()
	)
	box.add_child(_row("これより急な折り目は切る", fold_spin,
		"曲げ角（平らなら 0°）。段ボールは鋭角に折れないため、この角度を超える辺は折らずに切り離します。"))
	_max_w_spin = _spin(0.0, 3000.0, 1.0, _pattern_settings.max_piece_w_mm, "")
	_max_h_spin = _spin(0.0, 3000.0, 1.0, _pattern_settings.max_piece_h_mm, " mm")
	_max_w_spin.value_changed.connect(func(v: float) -> void:
		_pattern_settings.max_piece_w_mm = v
		_update_checks()
	)
	_max_h_spin.value_changed.connect(func(v: float) -> void:
		_pattern_settings.max_piece_h_mm = v
		_update_checks()
	)
	var max_row := _row("パーツの最大サイズ", _max_w_spin,
		"これより大きいパーツは辺を切って分けます（のりしろ込み、向きは問いません）。0 なら分けません。\n自動展開のときと「大きいパーツを分割」で使います。")
	var x_label := Label.new()
	x_label.text = "×"
	max_row.add_child(x_label)
	max_row.add_child(_max_h_spin)
	box.add_child(max_row)
	var max_btns := HBoxContainer.new()
	for item in [["板の大きさ", func() -> void: _set_max_piece(_board_settings.sheet_w_mm - 2.0 * _board_settings.margin_mm, _board_settings.sheet_h_mm - 2.0 * _board_settings.margin_mm)],
			["用紙の印刷範囲", func() -> void: _set_max_piece(_print_settings.content_rect().size.x, _print_settings.content_rect().size.y)],
			["なし", func() -> void: _set_max_piece(0.0, 0.0)]]:
		var b := Button.new()
		b.text = item[0]
		b.focus_mode = Control.FOCUS_NONE
		b.pressed.connect(item[1])
		max_btns.add_child(b)
	box.add_child(max_btns)
	var split_btn := Button.new()
	split_btn.text = "大きいパーツを分割する"
	split_btn.tooltip_text = "今の展開（手で編集した状態）のまま、最大サイズを超えるパーツだけを分けます。"
	split_btn.focus_mode = Control.FOCUS_NONE
	split_btn.pressed.connect(_split_action)
	box.add_child(split_btn)

	# ---- 型紙の情報
	box.add_child(HSeparator.new())
	box.add_child(_heading("型紙"))
	_pattern_stats = _rich()
	box.add_child(_pattern_stats)

	# ---- 確認
	box.add_child(HSeparator.new())
	box.add_child(_heading("確認"))
	_checks_label = _rich()
	_checks_label.meta_clicked.connect(func(meta: Variant) -> void:
		var pi := int(str(meta))
		if _pattern != null and pi >= 0 and pi < _pattern.pieces.size():
			_select(-1, _pattern.pieces[pi].island_id)
	)
	box.add_child(_checks_label)

	# ---- 組み立て順
	box.add_child(HSeparator.new())
	box.add_child(_heading("組み立て順"))
	box.add_child(_note("クリックすると 3D でその手順を表示します（オレンジ = 今貼るパーツ、辺だけ = まだ）"))
	var step_row := HBoxContainer.new()
	for item in [["◀ 前", func() -> void: _show_step(maxi(0, _step_index - 1))],
			["次 ▶", func() -> void: _show_step(_step_index + 1)],
			["表示をやめる", func() -> void: _show_step(-1)]]:
		var b := Button.new()
		b.text = item[0]
		b.focus_mode = Control.FOCUS_NONE
		b.pressed.connect(item[1])
		step_row.add_child(b)
	box.add_child(step_row)
	_step_label = _note("")
	_step_label.add_theme_color_override("font_color", Color(1.0, 0.75, 0.45))
	box.add_child(_step_label)
	_assembly_label = _rich()
	_assembly_label.meta_clicked.connect(func(meta: Variant) -> void: _show_step(int(str(meta))))
	box.add_child(_assembly_label)

	# ---- 部位
	box.add_child(HSeparator.new())
	box.add_child(_heading("部位と重さ"))
	_parts_box = VBoxContainer.new()
	box.add_child(_parts_box)

	# ---- 板への配置
	box.add_child(HSeparator.new())
	box.add_child(_heading("板への配置"))
	var sheet_w := _spin(100.0, 3000.0, 10.0, _board_settings.sheet_w_mm, "")
	var sheet_h := _spin(100.0, 3000.0, 10.0, _board_settings.sheet_h_mm, " mm")
	sheet_w.value_changed.connect(func(v: float) -> void:
		_board_settings.sheet_w_mm = v
		_on_board_settings_changed()
	)
	sheet_h.value_changed.connect(func(v: float) -> void:
		_board_settings.sheet_h_mm = v
		_on_board_settings_changed()
	)
	var sheet_row := _row("板の大きさ", sheet_w, "手持ちの段ボール板（箱を切り開いた板など）の大きさ。")
	var sx := Label.new()
	sx.text = "×"
	sheet_row.add_child(sx)
	sheet_row.add_child(sheet_h)
	box.add_child(sheet_row)
	var flute_dir := OptionButton.new()
	flute_dir.add_item("縦（板の高さ方向）")
	flute_dir.add_item("横（板の幅方向）")
	flute_dir.select(0 if _board_settings.flute_vertical else 1)
	flute_dir.item_selected.connect(func(i: int) -> void:
		_board_settings.flute_vertical = i == 0
		_on_board_settings_changed()
	)
	box.add_child(_row("板の段目の向き", flute_dir, "段ボールの断面の波（中芯）が通っている向き。板の端を見ると分かります。"))
	var align := CheckBox.new()
	align.text = "パーツの段目を板にそろえる（折り線と段目を平行に）"
	align.tooltip_text = "段目と平行な折り線はきれいに折れます。オフにすると向きを気にせず詰めます。"
	align.button_pressed = _board_settings.align_flute
	align.toggled.connect(func(on: bool) -> void:
		_board_settings.align_flute = on
		_on_board_settings_changed()
	)
	box.add_child(align)
	var gap := _spin(0.0, 30.0, 0.5, _board_settings.gap_mm, " mm")
	gap.value_changed.connect(func(v: float) -> void:
		_board_settings.gap_mm = v
		_on_board_settings_changed()
	)
	box.add_child(_row("パーツの間隔", gap, "カッターを入れる余裕。"))
	_board_stats = _rich()
	box.add_child(_board_stats)
	var board_btns := HBoxContainer.new()
	var reset_btn := Button.new()
	reset_btn.text = "自動で並べ直す"
	reset_btn.tooltip_text = "手で動かした配置を捨てて、自動で並べ直します（元に戻せます）。"
	reset_btn.focus_mode = Control.FOCUS_NONE
	reset_btn.pressed.connect(_reset_placements)
	board_btns.add_child(reset_btn)
	var bsvg := Button.new()
	bsvg.text = "板ごとに SVG..."
	bsvg.tooltip_text = "板 1 枚ごとの SVG を書き出します（レーザーカッターや大判印刷用）。"
	bsvg.focus_mode = Control.FOCUS_NONE
	bsvg.pressed.connect(func() -> void: _on_file_menu(MENU_EXPORT_BOARD_SVG))
	board_btns.add_child(bsvg)
	box.add_child(board_btns)
	box.add_child(_note("「板の配置」タブでパーツをドラッグして動かせます。\nR: 90° 右回り　Shift+R: 90° 左回り（2 回で 180°、段目の向きはそのまま）\n動かすと、全部のパーツがその位置に固定されます。"))

	# ---- 印刷
	box.add_child(HSeparator.new())
	box.add_child(_heading("印刷"))
	var paper := OptionButton.new()
	for k in PrintSettings.PAPERS:
		paper.add_item(k)
		if k == _print_settings.paper_name:
			paper.select(paper.item_count - 1)
	paper.item_selected.connect(func(i: int) -> void:
		_print_settings.paper_name = paper.get_item_text(i)
		_rebuild_print_layout()
	)
	var orient := OptionButton.new()
	orient.add_item("縦")
	orient.add_item("横")
	orient.select(1 if _print_settings.landscape else 0)
	orient.item_selected.connect(func(i: int) -> void:
		_print_settings.landscape = i == 1
		_rebuild_print_layout()
	)
	var paper_row := _row("用紙", paper)
	paper_row.add_child(orient)
	box.add_child(paper_row)
	var side := OptionButton.new()
	side.add_item("裏（内側）に貼る・鏡像", PrintSettings.Side.BACK)
	side.add_item("表（外側）に貼る", PrintSettings.Side.FRONT)
	side.select(side.get_item_index(_print_settings.side))
	side.item_selected.connect(func(i: int) -> void:
		_print_settings.side = side.get_item_id(i)
		_rebuild_print_layout()
	)
	box.add_child(_row("型紙を貼る面", side,
		"裏に貼ると辺番号などが完成品の表に出ません。鏡像で印刷され、山折り⇔谷折りの線種も入れ替わります。"))
	var overlap := _spin(5.0, 40.0, 1.0, _print_settings.overlap_mm, " mm")
	overlap.value_changed.connect(func(v: float) -> void:
		_print_settings.overlap_mm = v
		_rebuild_print_layout()
	)
	box.add_child(_row("分割時の重ね代", overlap, "用紙に収まらないパーツは複数ページに分け、この幅だけ重ねて印刷します。"))
	var margin := _spin(3.0, 25.0, 0.5, _print_settings.margin_mm, " mm")
	margin.value_changed.connect(func(v: float) -> void:
		_print_settings.margin_mm = v
		_rebuild_print_layout()
	)
	box.add_child(_row("用紙の余白", margin, "プリンタが印刷できない余白。"))
	var color := CheckBox.new()
	color.text = "カラーで印刷（オフでモノクロ・線種のみ）"
	color.button_pressed = _print_settings.color
	color.toggled.connect(func(on: bool) -> void:
		_print_settings.color = on
		_rebuild_print_layout()
	)
	box.add_child(color)
	var asm_check := CheckBox.new()
	asm_check.text = "組み立て順のページを付ける"
	asm_check.button_pressed = _print_settings.assembly_page
	asm_check.toggled.connect(func(on: bool) -> void:
		_print_settings.assembly_page = on
		_rebuild_print_layout()
	)
	box.add_child(asm_check)
	var ov_check := CheckBox.new()
	ov_check.text = "板の配置図のページを付ける"
	ov_check.button_pressed = _print_settings.board_overview
	ov_check.toggled.connect(func(on: bool) -> void:
		_print_settings.board_overview = on
		_rebuild_print_layout()
	)
	box.add_child(ov_check)
	_print_stats = _rich()
	box.add_child(_print_stats)
	var pdf_btn := Button.new()
	pdf_btn.text = "型紙を PDF で書き出す..."
	pdf_btn.pressed.connect(func() -> void: _on_file_menu(MENU_EXPORT_PDF))
	box.add_child(pdf_btn)

	# ---- 校正
	box.add_child(HSeparator.new())
	box.add_child(_heading("校正（テストピース）"))
	box.add_child(_note("50mm 角の筒を印刷して組み立て、W の面の外寸を測ると、折り代の係数 K を求められます。"))
	var test_btn := Button.new()
	test_btn.text = "テストピースを PDF で書き出す..."
	test_btn.pressed.connect(func() -> void: _on_file_menu(MENU_EXPORT_TEST))
	box.add_child(test_btn)
	var measured := _spin(30.0, 70.0, 0.1, TestPiece.SIZE, " mm")
	box.add_child(_row("実測した外寸 W", measured))
	var calib_btn := Button.new()
	calib_btn.text = "K を計算して適用"
	calib_btn.pressed.connect(func() -> void: _apply_calibration(measured.value))
	box.add_child(calib_btn)
	_calib_result = _note("")
	box.add_child(_calib_result)

	# ---- 前処理
	box.add_child(HSeparator.new())
	box.add_child(_heading("前処理"))
	var merge := CheckBox.new()
	merge.text = "同一平面の面を 1 枚にまとめる"
	merge.button_pressed = _mesh_settings.merge_coplanar
	var angle_spin := _spin(0.0, 20.0, 0.1, _mesh_settings.coplanar_angle_deg, "°")
	merge.toggled.connect(func(on: bool) -> void:
		_mesh_settings.merge_coplanar = on
		angle_spin.editable = on
		_reprocess()
	)
	angle_spin.value_changed.connect(func(v: float) -> void:
		_mesh_settings.coplanar_angle_deg = v
		_reprocess()
	)
	box.add_child(merge)
	box.add_child(_row("同一平面とみなす角度", angle_spin))
	_mesh_stats = _rich()
	box.add_child(_mesh_stats)

	# ---- 凡例
	box.add_child(HSeparator.new())
	box.add_child(_heading("凡例"))
	var legend := _rich()
	legend.text = "\n".join([
		"[b]型紙[/b]",
		_swatch(Color(0.9, 0.9, 0.9), "切り取り線（実線）"),
		"[color=#%s]━ ・ ━[/color] 山折り（一点鎖線）" % PatternView.COLOR_MOUNTAIN.lightened(0.2).to_html(false),
		"[color=#%s]━ ━ ━[/color] 谷折り（破線）" % PatternView.COLOR_VALLEY.lightened(0.3).to_html(false),
		"[color=#%s]■[/color] のりしろ" % PatternView.COLOR_TAB.to_html(false),
		"A, B… = パーツ名　1, 2… = 貼り合わせる辺の番号",
		"[b]3D[/b]",
		_swatch(MeshView.COLOR_CUT, "切る辺"),
		_swatch(MeshView.COLOR_MOUNTAIN.lightened(0.5), "山折り（凸）"),
		_swatch(MeshView.COLOR_VALLEY, "谷折り（凹）"),
		_swatch(MeshView.COLOR_BOUNDARY, "境界辺（穴）"),
		_swatch(MeshView.COLOR_NON_MANIFOLD, "非多様体辺（3 面以上）"),
		_swatch(MeshView.COLOR_INCONSISTENT, "面の向きが不揃い"),
		"[color=#d94040]■[/color] 赤い面 = 裏面が見えている",
	])
	box.add_child(legend)
	box.add_child(_note("3D: 右/中ドラッグで回転、Shift + ドラッグで移動\n2D: 右/中ドラッグで移動\nホイール: ズーム　F: 全体表示\nOBJ ファイルのドラッグ＆ドロップで開けます"))
	return panel


func _heading(text: String) -> Label:
	var l := Label.new()
	l.text = text
	l.add_theme_font_size_override("font_size", 17)
	return l


func _note(text: String) -> Label:
	var l := Label.new()
	l.text = text
	l.add_theme_color_override("font_color", Color(0.65, 0.65, 0.65))
	l.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	return l


func _rich() -> RichTextLabel:
	var r := RichTextLabel.new()
	r.bbcode_enabled = true
	r.fit_content = true
	r.scroll_active = false
	r.selection_enabled = true
	return r


func _spin(lo: float, hi: float, step: float, value: float, suffix: String) -> SpinBox:
	var s := SpinBox.new()
	s.min_value = lo
	s.max_value = hi
	s.step = step
	s.value = value
	s.suffix = suffix
	s.custom_minimum_size.x = 110
	return s


func _row(text: String, control: Control, tooltip := "") -> HBoxContainer:
	var row := HBoxContainer.new()
	var l := Label.new()
	l.text = text
	l.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	if not tooltip.is_empty():
		l.text += " ⓘ"
		l.tooltip_text = tooltip
		l.mouse_filter = Control.MOUSE_FILTER_PASS
		control.tooltip_text = tooltip
	row.add_child(l)
	row.add_child(control)
	return row


func _swatch(c: Color, text: String) -> String:
	return "[color=#%s]━━[/color] %s" % [c.to_html(false), text]


# ================================================================ 段ボール設定

func _on_board_selected(index: int) -> void:
	if index < _boards.size():
		var b := _boards[index]
		_pattern_settings.board = b.duplicate_spec()
		_thickness_spin.set_value_no_signal(b.thickness_mm)
		_k_spin.set_value_no_signal(b.k_factor)
		_gsm_spin.set_value_no_signal(b.grammage_gsm)
	_rebuild_pattern()


## 値を手で変えたら「カスタム」に切り替える
func _custom_board() -> BoardSpec:
	var custom_index := _boards.size()
	if _board_option.selected != custom_index:
		_board_option.select(custom_index)
		var b := _pattern_settings.board.duplicate_spec()
		b.name = "カスタム"
		_pattern_settings.board = b
	return _pattern_settings.board


# ================================================================ 処理

## 拡張子で OBJ かプロジェクトかを判断して開く
func open_path(path: String) -> void:
	if path.get_extension().to_lower() == ProjectIO.EXTENSION:
		await load_project(path)
	else:
		await load_model(path)


func load_project(path: String) -> void:
	var p := ProjectIO.load_file(path)
	if p == null:
		_set_status("プロジェクトを開けません: " + ProjectIO.last_error, true)
		return
	_mesh_settings = p.mesh_settings
	_unfold_settings = p.unfold_settings
	_pattern_settings = p.pattern_settings
	_print_settings = p.print_settings
	_board_settings = p.board_settings
	_raw = p.raw
	_current_path = p.source_name
	_project_path = path
	# 設定欄を作り直して、読み込んだ値を表示する
	var old := _side_panel
	_side_panel = _build_side_panel()
	_body.add_child(_side_panel)
	old.queue_free()
	var saved_overrides := p.pattern_settings.owner_override.duplicate()
	var saved_placements := p.board_settings.placements.duplicate(true)
	_reprocess()  # 前処理と自動展開（履歴・指定はここで消える）
	if p.edge_cut.size() == _mesh.edges.size() and p.edge_count == _mesh.edges.size():
		_pattern_settings.owner_override = saved_overrides
		_board_settings.placements = saved_placements
		_set_unfold(Unfolder.build_from_cuts(_mesh, p.edge_cut, _unfold_settings))
		_set_status("プロジェクトを開きました: " + path)
	else:
		_set_status("プロジェクトを開きました（モデルの辺の数が保存時と違うため、展開は自動でやり直しました）: " + path, true)
	_camera.fit(_mesh.get_aabb())
	_set_dirty(false)
	await get_tree().process_frame
	_fit_2d()


func save_project(path: String) -> void:
	if path.get_extension().to_lower() != ProjectIO.EXTENSION:
		path += "." + ProjectIO.EXTENSION
	var p := ProjectIO.Project.new()
	p.raw = _raw
	p.source_name = _current_path.get_file()
	p.mesh_settings = _mesh_settings
	p.unfold_settings = _unfold_settings
	p.pattern_settings = _pattern_settings
	p.print_settings = _print_settings
	p.board_settings = _board_settings
	p.edge_cut = _unfold.edge_cut
	p.edge_count = _mesh.edges.size()
	var err := ProjectIO.save_file(path, p)
	if err != OK:
		_set_status("保存に失敗しました（%s）: %s" % [error_string(err), path], true)
		return
	_project_path = path
	_set_dirty(false)
	_set_status("保存しました: " + path)


func _set_dirty(on: bool) -> void:
	_dirty = on
	var name := _project_path.get_file() if not _project_path.is_empty() else (_current_path.get_file() + "（未保存）")
	get_window().title = "%s%s - Cardboard Craft Maker" % ["* " if on else "", name]


func load_model(path: String) -> void:
	var raw := ObjImporter.load_file(path)
	if raw == null:
		_set_status("読み込み失敗: " + ObjImporter.last_error, true)
		return
	_raw = raw
	_current_path = path
	_pattern_settings.target_size_mm = PatternSettings.guess_target_size(raw)
	_size_spin.set_value_no_signal(_pattern_settings.target_size_mm)
	_reprocess()
	_camera.fit(_mesh.get_aabb())
	_set_status("読み込みました: " + path)
	_project_path = ""
	_set_dirty(false)
	await get_tree().process_frame  # 2D ビューの大きさが決まってからフィット
	_fit_2d()


func _reprocess() -> void:
	if _raw == null:
		return
	_mesh = MeshPipeline.process(_raw, _mesh_settings)
	_update_mesh_stats()
	# メッシュが変わると辺の番号が変わるので、編集履歴・選択・のりしろの指定は捨てる
	_undo.clear_history()
	_pattern_settings.owner_override.clear()
	_board_settings.placements.clear()
	_sel_edge = -1
	_sel_island = -1
	_run_unfold()


func _run_unfold() -> void:
	if _mesh == null:
		return
	_set_unfold(_auto_state())


## 自動展開（最大サイズの指定があれば、大きいパーツを分割する）
func _auto_state() -> UnfoldState:
	var st := Unfolder.unfold(_mesh, _unfold_settings)
	var lim := _pattern_settings.split_limit(_mesh)
	if lim != Vector2.ZERO:
		st = PieceSplitter.split(st, lim, _unfold_settings)
	return st


func _set_unfold(state: UnfoldState) -> void:
	_unfold = state
	# パーツ番号が変わることがあるので、選択中のパーツは面から引き直す
	_mesh_view.set_mesh(_mesh, _unfold)
	_rebuild_pattern()
	_refresh_selection()


func _rebuild_pattern() -> void:
	if _unfold == null:
		return
	var t0 := Time.get_ticks_msec()
	_pattern = PatternBuilder.build(_unfold, _pattern_settings)
	_set_dirty(true)
	var ms := Time.get_ticks_msec() - t0
	_pattern_view.set_pattern(_pattern)
	_pattern_view.set_zoom(_camera_2d.zoom.x)

	var size := _mesh.get_aabb().size * _pattern.scale
	_size_note.text = "完成寸法: %.0f × %.0f × %.0f mm（モデル単位の %s 倍）" % [size.x, size.y, size.z, str(snappedf(_pattern.scale, 0.001))]

	var sheet := _pattern.sheet_bounds().size
	var lines: PackedStringArray = [
		"パーツ [b]%d[/b] 枚、貼り合わせ辺 %d 組" % [_pattern.pieces.size(), _pattern.edge_label_count],
		"折る辺 %d / 切る辺 %d" % [_unfold.fold_edge_count(), _unfold.cut_edge_count()],
	]
	if _pattern_settings.joint == PatternSettings.Joint.GLUE_TAB:
		lines.append("のりしろ %d 枚" % _pattern.tab_count)
		if _pattern_settings.tie_holes:
			lines.append("留め穴 %d 組（結束バンド %d 本、穴 %d 個）" % [_pattern.tie_pairs, _pattern.tie_pairs, _pattern.tie_pairs * 4])
		if _pattern.dropped_tabs > 0:
			lines.append("[color=#ffb347]▲ のりしろを付けられなかった辺: %d（突き合わせで接着）[/color]" % _pattern.dropped_tabs)
	lines.append("切る長さの合計: %.2f m" % (_pattern.total_cut_length() / 1000.0))
	lines.append("段ボールの面積: %.0f cm²（並べた範囲 %.0f × %.0f mm）" % [_pattern.total_area() / 100.0, sheet.x, sheet.y])
	if not _unfold.skipped_faces.is_empty():
		lines.append("[color=#ffb347]▲ 展開できなかった面: %d[/color]" % _unfold.skipped_faces.size())
	lines.append("[color=#999999]型紙の生成 %d ms[/color]" % ms)
	_pattern_stats.text = "\n".join(lines)
	_update_parts()
	_update_assembly()
	_rebuild_board_layout()
	_rebuild_print_layout()
	_update_checks()


## 部位ごとの枚数・重さと、印刷に含めるかのチェック
func _update_parts() -> void:
	for c in _parts_box.get_children():
		c.queue_free()
	var summary := _pattern.part_summary()
	for gi in summary.size():
		var d: Dictionary = summary[gi]
		var row := HBoxContainer.new()
		var check := CheckBox.new()
		check.button_pressed = not _print_settings.excluded_groups.has(gi)
		check.tooltip_text = "印刷・書き出しに含める"
		check.toggled.connect(func(on: bool) -> void:
			if on:
				_print_settings.excluded_groups.erase(gi)
			else:
				_print_settings.excluded_groups[gi] = true
			_rebuild_board_layout()
			_rebuild_print_layout()
			_update_checks()
		)
		row.add_child(check)
		var name_label := Label.new()
		name_label.text = d.name
		name_label.size_flags_horizontal = Control.SIZE_EXPAND_FILL
		name_label.clip_text = true
		row.add_child(name_label)
		var info := Label.new()
		info.text = "%d 枚  %.0f g" % [d.pieces, d.weight_g]
		info.add_theme_color_override("font_color", Color(0.8, 0.8, 0.8))
		row.add_child(info)
		_parts_box.add_child(row)
	_parts_box.add_child(_note("合計 %.0f g（段ボールのみ。接着剤・結束バンド・サーボは含みません）" % _pattern.total_weight_g()))


func _rebuild_print_layout() -> void:
	if _pattern == null:
		return
	_print_layout = PrintLayout.build(_pattern, _print_settings, _current_path.get_file())
	if _print_settings.board_overview:
		_print_layout.add_board_pages(_board_layout)
	if _print_settings.assembly_page:
		var printed: Array = []
		for st in _steps:
			if not _print_settings.excluded_groups.has(st.group):
				printed.append(st)
		_print_layout.add_assembly_pages(_pattern, printed)
	_preview_view.set_layout(_print_layout)
	var tiled := 0
	for pg in _print_layout.pages:
		if pg.tiled:
			tiled += 1
	var c := _print_settings.content_rect()
	var t := "%s %s: [b]%d[/b] ページ" % [_print_settings.paper_name, "横" if _print_settings.landscape else "縦", _print_layout.pages.size()]
	if tiled > 0:
		t += "（うち %d ページは大きなパーツの分割）" % tiled
	if tiled > 0:
		# のりしろ幅などは縮まないので少し余裕をみる
		var fit := floorf(_pattern_settings.target_size_mm * _print_layout.fit_factor() * 0.97)
		t += "\n[color=#ffb347]▲ 完成サイズを %.0f mm 以下にすると分割せずに印刷できます[/color]" % fit
	t += "\n[color=#999999]印刷範囲 %.0f × %.0f mm[/color]" % [c.size.x, c.size.y]
	_print_stats.text = t


# ================================================================ 板への配置・確認・組み立て順

func _rebuild_board_layout() -> void:
	if _pattern == null:
		return
	_board_layout = BoardLayout.build(_pattern, _board_settings, _print_settings.excluded_groups)
	_board_view.set_board(_board_layout, _print_settings, _current_path.get_file())
	_board_view.set_zoom(_camera_2d.zoom.x)
	_board_view.set_selected_piece(_sel_island)
	var pc := _board_layout.problem_counts()
	var t := "%.0f × %.0f mm の板 [b]%d[/b] 枚（使用率 %.0f%%）" % [_board_settings.sheet_w_mm, _board_settings.sheet_h_mm,
		_board_layout.sheet_count, _board_layout.usage() * 100.0]
	if not _board_layout.unplaced.is_empty():
		t += "\n[color=#ffb347]▲ 板に入らないパーツ: %d[/color]" % _board_layout.unplaced.size()
	if pc.overlap > 0:
		t += "\n[color=#ffb347]▲ 重なっているパーツ: %d[/color]" % pc.overlap
	if pc.flute_off > 0:
		t += "\n[color=#ffb347]▲ 段目が板とそろっていないパーツ: %d[/color]" % pc.flute_off
	if not _board_settings.placements.is_empty():
		t += "\n[color=#999999]手で置いた配置を使っています[/color]"
	_board_stats.text = t


func _on_board_settings_changed() -> void:
	_rebuild_board_layout()
	_rebuild_print_layout()
	_update_checks()
	_set_dirty(true)


func _update_checks() -> void:
	if _pattern == null:
		return
	var lines := PackedStringArray()
	for w in PatternChecker.check(_pattern):
		lines.append("[color=#ffb347]▲[/color] [url=%d]%s[/url]" % [w.piece, w.text])
	if _board_layout != null:
		for pl in _board_layout.placements:
			var name := _pattern.pieces[pl.piece].name
			if _board_layout.unplaced.has(pl.piece):
				lines.append("[color=#ffb347]▲[/color] [url=%d]%s: 板に入りません（板を大きくするか、最大サイズを決めて分割）[/url]" % [pl.piece, name])
			elif pl.outside:
				lines.append("[color=#ffb347]▲[/color] [url=%d]%s: 板からはみ出しています[/url]" % [pl.piece, name])
			if pl.overlap:
				lines.append("[color=#ffb347]▲[/color] [url=%d]%s: 板の上で他のパーツと重なっています[/url]" % [pl.piece, name])
			if pl.flute_off:
				lines.append("[color=#ffb347]▲[/color] [url=%d]%s: 段目の向きが板とそろっていません[/url]" % [pl.piece, name])
	if lines.is_empty():
		lines.append("[color=#7ccf7c]●[/color] 気になる所は見つかりませんでした")
	else:
		lines.append("[color=#999999]クリックでそのパーツを選びます[/color]")
	_checks_label.text = "\n".join(lines)


func _update_assembly() -> void:
	_steps = AssemblyPlanner.plan(_pattern)
	var lines := PackedStringArray()
	var group := -1
	for i in _steps.size():
		var st: AssemblyPlanner.Step = _steps[i]
		if st.group != group:
			group = st.group
			lines.append("[b]%s[/b]" % _pattern.part_names[group])
		var text := AssemblyPlanner.step_text(_pattern, i, st)
		if i == _step_index:
			text = "[color=#ffb060]%s[/color]" % text
		lines.append("[url=%d]%s[/url]" % [i, text])
	_assembly_label.text = "\n".join(lines)
	# パーツが変わったら手順の表示はやめる
	if _step_index >= _steps.size():
		_step_index = -1
	if _step_index >= 0:
		_apply_step_view()
	else:
		_mesh_view.clear_step_view()
		_step_label.text = ""


func _show_step(i: int) -> void:
	if i < 0 or i >= _steps.size():
		_step_index = -1
		_mesh_view.clear_step_view()
		_step_label.text = ""
	else:
		_step_index = i
		_apply_step_view()
	_update_assembly()


func _apply_step_view() -> void:
	var cur: AssemblyPlanner.Step = _steps[_step_index]
	var done := {}
	for j in _step_index:
		var st: AssemblyPlanner.Step = _steps[j]
		if st.group == cur.group:
			done[_pattern.pieces[st.piece].island_id] = true
	_mesh_view.set_step_view(done, _pattern.pieces[cur.piece].island_id)
	_step_label.text = "手順 %d / %d: %s" % [_step_index + 1, _steps.size(), AssemblyPlanner.step_text(_pattern, _step_index, cur)]


# ---- 板の上でパーツを動かす

func _on_board_pressed(world: Vector2) -> void:
	if _view_tabs.current_tab != TAB_BOARD or _board_layout == null:
		return
	var pi := _board_view.pick_piece(world)
	_drag_piece = -1
	if pi < 0:
		_select(-1, -1)
		return
	_select(-1, _pattern.pieces[pi].island_id)
	_drag_piece = pi
	_drag_start = _board_view.world_to_sheet(world)
	_drag_from_xf = _board_layout.placement_of(pi).xf


func _drag_target(world: Vector2) -> Array:
	var cur: Array = _board_view.world_to_sheet(world)
	var delta: Vector2 = (cur[1] as Vector2) - (_drag_start[1] as Vector2)
	return [cur[0], Transform2D(0.0, delta) * _drag_from_xf]


func _on_board_dragged(world: Vector2) -> void:
	if _drag_piece < 0:
		return
	var t := _drag_target(world)
	_board_view.set_drag(_drag_piece, t[0], t[1])


func _on_board_released(world: Vector2, moved: bool) -> void:
	if _drag_piece < 0:
		return
	var pi := _drag_piece
	_drag_piece = -1
	_board_view.clear_drag()
	if not moved:
		return
	var t := _drag_target(world)
	_commit_placement(pi, t[0], t[1], "パーツを動かしました")


## 選んだパーツを回す（angle: 板の座標でのラジアン、負 = 右回り）。
## 90° 回すと段目が板とずれるので、段目をそろえる設定なら黄色の枠と「確認」の警告で知らせる
func _rotate_selected_piece(angle := -PI / 2) -> void:
	if _board_layout == null or _sel_island < 0:
		_edit_message.text = "回すパーツを選んでください"
		return
	var pl := _board_layout.placement_of(_sel_island)
	if pl == null:
		return
	var pc := _pattern.pieces[pl.piece]
	if _print_settings.mirrored():
		angle = -angle  # 裏から見た図（鏡像）でも、画面上で同じ向きに回るように
	var c := LayoutUtil.bounds(pl.xf * pc.local_points()).get_center()
	var xf := Transform2D(0.0, c) * Transform2D(angle, Vector2.ZERO) * Transform2D(0.0, -c) * pl.xf
	_commit_placement(pl.piece, pl.sheet, xf, "パーツを回しました")


## 1 つのパーツを動かす。他のパーツも今の位置に固定する（自動配置で動いてしまわないように）
func _commit_placement(piece: int, sheet: int, xf: Transform2D, label: String) -> void:
	var pls := {}
	for pl in _board_layout.placements:
		if _board_layout.unplaced.has(pl.piece) and pl.piece != piece:
			continue
		var pc := _pattern.pieces[pl.piece]
		pls[BoardLayout.key(pc)] = BoardLayout.anchor_entry(pc, pl.sheet, pl.xf)
	var moved := _pattern.pieces[piece]
	pls[BoardLayout.key(moved)] = BoardLayout.anchor_entry(moved, sheet, xf)
	_commit_placements(label, pls)


func _reset_placements() -> void:
	if _board_settings.placements.is_empty():
		_rebuild_board_layout()
		return
	_commit_placements("板の配置を自動で並べ直しました", {})


func _commit_placements(label: String, pls: Dictionary) -> void:
	var old := _board_settings.placements.duplicate(true)
	_undo.create_action(label)
	_undo.add_do_method(_apply_placements.bind(pls.duplicate(true)))
	_undo.add_undo_method(_apply_placements.bind(old))
	_undo.commit_action()
	_set_status(label)


func _apply_placements(pls: Dictionary) -> void:
	_board_settings.placements = pls.duplicate(true)
	_on_board_settings_changed()


func _apply_calibration(measured: float) -> void:
	var b := _pattern_settings.board
	if b.thickness_mm <= 0.0:
		_calib_result.text = "板厚が 0 のため校正できません"
		return
	var k := BoardSpec.k_from_measurement(TestPiece.SIZE, measured, b.thickness_mm, b.k_factor)
	var old := b.k_factor
	_k_spin.value = k  # → カスタムに切り替わり、型紙を作り直す
	_calib_result.text = "K = %.2f → %.2f（実測 %.1f mm / 設計 %.0f mm）" % [old, k, measured, TestPiece.SIZE]
	if k <= 0.0 or k >= 1.0:
		_calib_result.text += "\n▲ 範囲外です。板厚や測り方を確認してください"


func _update_mesh_stats() -> void:
	var s := _mesh.get_stats()
	var n := _mesh.notes
	var lines: PackedStringArray = [
		"[b]%s[/b]" % _current_path.get_file(),
		"元データ: 頂点 %d / 面 %d" % [n.get("source_vertices", 0), n.get("source_faces", 0)],
		"前処理後: 頂点 %d / 面 %d / 辺 %d（最大 %d 角形）" % [s.vertices, s.faces, s.edges, s.max_face_vertices],
		"折り目: 山 %d / 谷 %d / 平ら %d" % [s.mountain_edges, s.valley_edges, s.flat_edges],
		_check_line("境界辺（穴）", s.boundary_edges),
		_check_line("非多様体辺", s.non_manifold_edges),
		_check_line("向きが不揃いな辺", s.inconsistent_edges),
		_check_line("退化した面", s.degenerate_faces + n.get("removed_degenerate_faces", 0)),
		_check_line("統合できなかった面グループ", n.get("merge_failed_groups", 0)),
	]
	if s.faces > 300:
		lines.append("[color=#ffb347]▲ 面が多すぎます。段ボール工作には 300 面以下を推奨します[/color]")
	_mesh_stats.text = "\n".join(lines)


func _check_line(label: String, count: int) -> String:
	if count == 0:
		return "[color=#7ccf7c]●[/color] %s: 0" % label
	return "[color=#ffb347]▲ %s: %d[/color]" % [label, count]


func _set_status(text: String, error := false) -> void:
	_status.text = text
	_status.add_theme_color_override("font_color", Color(1, 0.5, 0.5) if error else Color(0.85, 0.85, 0.85))
	if error:
		push_warning(text)


# ================================================================ 選択と編集

func _on_3d_clicked(pos: Vector2, double: bool) -> void:
	if _mesh == null:
		return
	var hit := _mesh_view.pick(_camera, pos)
	_handle_pick(hit.edge, hit.face, double)


func _on_2d_clicked(world: Vector2, double: bool) -> void:
	if _pattern == null:
		return
	if _view_tabs.current_tab == TAB_BOARD:
		if double:
			_open_piece_in_pattern(_board_view.pick_piece(world))
		return
	if _view_tabs.current_tab != TAB_PATTERN:
		return
	var hit := _pattern_view.pick(world)
	_handle_pick(hit.edge, hit.face, double)


## 板の配置でダブルクリックしたパーツを、選んだまま型紙タブで大きく表示する
func _open_piece_in_pattern(piece: int) -> void:
	if piece < 0 or piece >= _pattern.pieces.size():
		return
	_drag_piece = -1
	_board_view.clear_drag()
	_select(-1, _pattern.pieces[piece].island_id)
	_view_tabs.current_tab = TAB_PATTERN  # → 全体表示になるので、その後でパーツに寄せる
	var b := _pattern.pieces[piece].sheet_bounds()
	var r := Rect2(Vector2(b.position.x, -b.end.y), b.size)
	_camera_2d.fit(r.grow(maxf(10.0, r.size.length() * 0.1)), false)


func _handle_pick(edge: int, face: int, double: bool) -> void:
	_edit_message.text = ""
	if edge >= 0:
		_select(edge, -1)
		if double:
			_toggle_selected_edge()
	elif face >= 0:
		_select(-1, _unfold.face_island[face])
	else:
		_select(-1, -1)


func _select(edge: int, island: int) -> void:
	_sel_edge = edge
	_sel_island = island
	_refresh_selection()


func _refresh_selection() -> void:
	if _mesh == null:
		return
	if _sel_edge >= _mesh.edges.size():
		_sel_edge = -1
	if _sel_island >= _unfold.islands.size():
		_sel_island = -1
	_mesh_view.set_selection(_sel_edge, _sel_island)
	_pattern_view.set_selection(_sel_edge, _sel_island)
	_board_view.set_selected_piece(_sel_island)
	_sel_label.text = _selection_text()


func _selection_text() -> String:
	if _sel_edge >= 0:
		var e := _mesh.edges[_sel_edge]
		var kind := "山折り" if e.dihedral > 0.0 else "谷折り"
		if absf(e.dihedral) < deg_to_rad(0.5):
			kind = "平ら"
		var t := "[b]辺[/b]  %s %.0f°  長さ %.0f mm" % [kind, rad_to_deg(absf(e.dihedral)), _mesh.edge_length(_sel_edge) * _pattern.scale]
		if not e.is_manifold():
			t += "\n[color=#ffb347]穴の縁・非多様体の辺（つなげません）[/color]"
		elif _unfold.is_cut(_sel_edge):
			t += "\n状態: [b]切る[/b]（貼り合わせ）"
			var owner: int = _pattern.joint_owner.get(_sel_edge, -1)
			if owner >= 0:
				var pc := _pattern.pieces[_unfold.face_island[owner]]
				t += "　のりしろ: %s 側" % pc.name
		else:
			t += "\n状態: [b]折る[/b]"
		return t
	if _sel_island >= 0 and _sel_island < _pattern.pieces.size():
		var pc := _pattern.pieces[_sel_island]
		var isl := _unfold.islands[_sel_island]
		return "[b]パーツ %s[/b]（部位 %s）\n面 %d 枚、%.0f × %.0f mm、%.0f g" % [
			pc.name, _pattern.part_names[pc.group], isl.face_ids.size(),
			pc.local_bounds().size.x, pc.local_bounds().size.y, _pattern_settings.board.weight_g(pc.area())]
	return "[color=#999999]3D か型紙の辺・面をクリックして選びます[/color]"


## 編集前後の状態（切る辺 + のりしろの指定）を記録して適用する
func _commit_edit(label: String, cuts: PackedByteArray, overrides: Dictionary) -> void:
	var old_cuts := _unfold.edge_cut.duplicate()
	var old_over := _pattern_settings.owner_override.duplicate()
	_undo.create_action(label)
	_undo.add_do_method(_apply_edit.bind(cuts, overrides.duplicate()))
	_undo.add_undo_method(_apply_edit.bind(old_cuts, old_over))
	_undo.commit_action()
	_set_status(label)


func _apply_edit(cuts: PackedByteArray, overrides: Dictionary) -> void:
	_pattern_settings.owner_override = overrides.duplicate()
	_set_unfold(Unfolder.build_from_cuts(_mesh, cuts, _unfold_settings))


func _toggle_selected_edge() -> void:
	if _sel_edge < 0 or _unfold == null:
		_edit_message.text = "辺を選んでください"
		return
	var was_cut := _unfold.is_cut(_sel_edge)
	var r := UnfoldEditor.toggle(_unfold, _sel_edge, _unfold_settings)
	if r.state == null:
		_edit_message.text = r.error
		return
	_edit_message.text = ""
	var overrides := _pattern_settings.owner_override.duplicate()
	overrides.erase(_sel_edge)
	_commit_edit("辺をつなぎました" if was_cut else "辺を切りました", (r.state as UnfoldState).edge_cut, overrides)


func _flip_selected_tab() -> void:
	if _sel_edge < 0 or not _pattern.joint_owner.has(_sel_edge):
		_edit_message.text = "のりしろの付いた切る辺を選んでください"
		return
	var e := _mesh.edges[_sel_edge]
	var current: int = _pattern.joint_owner[_sel_edge]
	var overrides := _pattern_settings.owner_override.duplicate()
	overrides[_sel_edge] = e.other_face(current)
	_edit_message.text = ""
	_commit_edit("のりしろを反対側へ移しました", _unfold.edge_cut.duplicate(), overrides)


func _auto_unfold_action() -> void:
	if _mesh == null:
		return
	var auto := _auto_state()
	_commit_edit("自動展開しました", auto.edge_cut, {})


func _set_max_piece(w: float, h: float) -> void:
	_pattern_settings.max_piece_w_mm = w
	_pattern_settings.max_piece_h_mm = h
	_max_w_spin.set_value_no_signal(w)
	_max_h_spin.set_value_no_signal(h)
	_update_checks()


## 今の展開のまま、最大サイズを超えるパーツを分ける
func _split_action() -> void:
	if _unfold == null:
		return
	var lim := _pattern_settings.split_limit(_mesh)
	if lim == Vector2.ZERO:
		_edit_message.text = "パーツの最大サイズを指定してください"
		return
	var st := PieceSplitter.split(_unfold, lim, _unfold_settings)
	if st.edge_cut == _unfold.edge_cut:
		var left := PieceSplitter.oversized(_unfold, lim).size()
		_edit_message.text = "分割の必要はありません" if left == 0 else "これ以上分けられません（1 枚の面が最大サイズより大きい）"
		return
	_edit_message.text = ""
	var left := PieceSplitter.oversized(st, lim).size()
	_commit_edit("大きいパーツを分割しました（%d → %d 枚）" % [_unfold.islands.size(), st.islands.size()], st.edge_cut, _pattern_settings.owner_override)
	if left > 0:
		_edit_message.text = "%d 枚は 1 枚の面が大きすぎて、最大サイズに収まりません" % left


func _do_undo() -> void:
	if _undo.has_undo():
		var name := _undo.get_current_action_name()
		_undo.undo()
		_set_status("元に戻しました: " + name)


func _do_redo() -> void:
	if _undo.has_redo():
		_undo.redo()
		_set_status("やり直しました: " + _undo.get_current_action_name())


func _on_file_menu(id: int) -> void:
	match id:
		MENU_OPEN:
			_file_dialog.popup_centered_ratio(0.6)
		MENU_RELOAD:
			if not _current_path.is_empty():
				load_model(_current_path)
		MENU_SAVE:
			if _pattern == null:
				return
			if _project_path.is_empty():
				_on_file_menu(MENU_SAVE_AS)
			else:
				save_project(_project_path)
		MENU_SAVE_AS:
			if _pattern == null:
				return
			_save_kind = MENU_SAVE_AS
			_save_dialog.filters = PackedStringArray(["*.pcm ; プロジェクト"])
			_save_dialog.current_file = (_project_path.get_file() if not _project_path.is_empty() else _current_path.get_file().get_basename() + ".pcm")
			_save_dialog.popup_centered_ratio(0.6)
		MENU_EXPORT_PDF, MENU_EXPORT_SVG, MENU_EXPORT_TEST, MENU_EXPORT_BOARD_SVG:
			if _pattern == null:
				return
			_save_kind = id
			var base := _current_path.get_file().get_basename()
			match id:
				MENU_EXPORT_PDF:
					_save_dialog.filters = PackedStringArray(["*.pdf ; PDF"])
					_save_dialog.current_file = base + "_pattern.pdf"
				MENU_EXPORT_SVG:
					_save_dialog.filters = PackedStringArray(["*.svg ; SVG"])
					_save_dialog.current_file = base + "_pattern.svg"
				MENU_EXPORT_BOARD_SVG:
					_save_dialog.filters = PackedStringArray(["*.svg ; SVG"])
					_save_dialog.current_file = base + "_board.svg"
				MENU_EXPORT_TEST:
					_save_dialog.filters = PackedStringArray(["*.pdf ; PDF"])
					_save_dialog.current_file = "test_piece_%.1fmm.pdf" % _pattern_settings.board.thickness_mm
			_save_dialog.popup_centered_ratio(0.6)
		MENU_QUIT:
			get_tree().quit()


func _on_save_path(path: String) -> void:
	var err := OK
	if _save_kind == MENU_SAVE_AS:
		save_project(path)
		return
	match _save_kind:
		MENU_EXPORT_PDF, MENU_EXPORT_TEST:
			if path.get_extension().to_lower() != "pdf":
				path += ".pdf"
			var lay := _print_layout if _save_kind == MENU_EXPORT_PDF else TestPiece.build_layout(_pattern_settings, _print_settings)
			var pdf := PdfCanvas.new()
			PageRenderer.render_all(lay, pdf)
			err = pdf.save(path)
		MENU_EXPORT_SVG:
			if path.get_extension().to_lower() != "svg":
				path += ".svg"
			var svg := SvgCanvas.new()
			PageRenderer.render_all(PrintLayout.build_single_sheet(_pattern, _print_settings, _current_path.get_file()), svg)
			err = svg.save(path)
		MENU_EXPORT_BOARD_SVG:
			# name.svg → name_1.svg, name_2.svg, …（板ごと）
			var base_path := path.get_basename() if path.get_extension().to_lower() == "svg" else path
			var lay := _board_layout.to_print_layout(_print_settings, _current_path.get_file())
			for i in lay.pages.size():
				var svg := SvgCanvas.new()
				PageRenderer.render_page(lay, i, svg)
				err = svg.save("%s_%d.svg" % [base_path, i + 1])
				if err != OK:
					break
			path = "%s_1.svg（%d 枚）" % [base_path, lay.pages.size()]
			if err == OK:
				_set_status("書き出しました: " + path)
			return
	if err != OK:
		_set_status("書き出しに失敗しました（%s）: %s" % [error_string(err), path], true)
		return
	_set_status("書き出しました: " + path)
	if DisplayServer.get_name() != "headless":
		OS.shell_open(path)


func _on_files_dropped(files: PackedStringArray) -> void:
	for f in files:
		var ext := f.get_extension().to_lower()
		if ext == "obj" or ext == ProjectIO.EXTENSION:
			open_path(f)
			return
	_set_status("OBJ かプロジェクト（.pcm）をドロップしてください", true)


func _take_screenshot_and_quit(path: String) -> void:
	for i in 10:
		await get_tree().process_frame
	await RenderingServer.frame_post_draw
	get_viewport().get_texture().get_image().save_png(path)
	print("screenshot saved: ", path)
	get_tree().quit()
