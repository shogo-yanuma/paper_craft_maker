class_name ProjectIO
extends RefCounted
## プロジェクトファイル（.pcm, JSON）の読み書き。
## 元のモデル（読み込んだままのメッシュ）を埋め込むので、OBJ が無くても開ける。
## 編集内容は「どの辺を切るか」「のりしろの指定」で保存し、読み込み時に同じ前処理で辺の番号を再現する。

const FORMAT := "cardboard-craft-project"
const VERSION := 1
const EXTENSION := "pcm"

const MESH_PROPS := ["weld_tolerance_ratio", "merge_coplanar", "coplanar_angle_deg"]
const UNFOLD_PROPS := ["max_fold_angle_deg", "angle_weight", "length_weight", "spacing_ratio"]
const PATTERN_PROPS := ["target_size_mm", "compensate_thickness", "joint", "tab_width_mm", "tab_angle_deg",
	"tab_min_keep", "tie_holes", "hole_diameter_mm", "hole_pair_gap_mm", "hole_spacing_mm",
	"label_size_mm", "spacing_mm", "fold_threshold_deg", "max_piece_w_mm", "max_piece_h_mm"]
const BOARD_PROPS := ["name", "thickness_mm", "k_factor", "grammage_gsm"]
const PRINT_PROPS := ["paper_name", "landscape", "margin_mm", "overlap_mm", "gap_mm", "side", "color",
	"cut_width_mm", "fold_width_mm", "assembly_page", "board_overview"]
const BOARD_LAYOUT_PROPS := ["sheet_w_mm", "sheet_h_mm", "flute_vertical", "align_flute", "margin_mm", "gap_mm"]


## 読み込んだ内容。load_file の戻り値
class Project:
	extends RefCounted
	var raw: PCMesh
	var source_name: String = ""
	var mesh_settings := MeshPipeline.Settings.new()
	var unfold_settings := Unfolder.Settings.new()
	var pattern_settings := PatternSettings.new()
	var print_settings := PrintSettings.new()
	var board_settings := BoardSettings.new()
	## 切る辺（空なら自動展開）
	var edge_cut := PackedByteArray()
	## 保存時の辺の数（前処理の再現の確認用）
	var edge_count: int = -1


static func to_dict(p: Project) -> Dictionary:
	var cut_str := ""
	for c in p.edge_cut:
		cut_str += "1" if c else "0"
	var overrides := []
	for ei in p.pattern_settings.owner_override:
		overrides.append([ei, p.pattern_settings.owner_override[ei]])
	return {
		"format": FORMAT,
		"version": VERSION,
		"source_name": p.source_name,
		"model": mesh_to_dict(p.raw),
		"mesh_settings": _props(p.mesh_settings, MESH_PROPS),
		"unfold_settings": _props(p.unfold_settings, UNFOLD_PROPS),
		"pattern_settings": _props(p.pattern_settings, PATTERN_PROPS),
		"board": _props(p.pattern_settings.board, BOARD_PROPS),
		"print_settings": _props(p.print_settings, PRINT_PROPS),
		"excluded_groups": p.print_settings.excluded_groups.keys(),
		"board_layout": _props(p.board_settings, BOARD_LAYOUT_PROPS),
		"placements": p.board_settings.placements,
		"edit": {
			"edge_count": p.edge_count,
			"edge_cut": cut_str,
			"owner_override": overrides,
		},
	}


static func from_dict(d: Dictionary) -> Project:
	if d.get("format", "") != FORMAT:
		return null
	var p := Project.new()
	p.source_name = d.get("source_name", "")
	p.raw = mesh_from_dict(d.get("model", {}))
	if p.raw == null:
		return null
	_apply(p.mesh_settings, d.get("mesh_settings", {}), MESH_PROPS)
	_apply(p.unfold_settings, d.get("unfold_settings", {}), UNFOLD_PROPS)
	_apply(p.pattern_settings, d.get("pattern_settings", {}), PATTERN_PROPS)
	p.pattern_settings.board = BoardSpec.new()
	_apply(p.pattern_settings.board, d.get("board", {}), BOARD_PROPS)
	_apply(p.print_settings, d.get("print_settings", {}), PRINT_PROPS)
	for g in d.get("excluded_groups", []):
		p.print_settings.excluded_groups[int(g)] = true
	_apply(p.board_settings, d.get("board_layout", {}), BOARD_LAYOUT_PROPS)
	var pls: Dictionary = d.get("placements", {})
	for k in pls:
		var v: Array = pls[k]
		if v.size() >= 4:
			p.board_settings.placements[str(k)] = [int(v[0]), float(v[1]), float(v[2]), float(v[3])]
	var edit: Dictionary = d.get("edit", {})
	p.edge_count = int(edit.get("edge_count", -1))
	var cut_str: String = edit.get("edge_cut", "")
	p.edge_cut.resize(cut_str.length())
	for i in cut_str.length():
		p.edge_cut[i] = 1 if cut_str[i] == "1" else 0
	for pair in edit.get("owner_override", []):
		p.pattern_settings.owner_override[int(pair[0])] = int(pair[1])
	return p


static func save_file(path: String, p: Project) -> Error:
	var f := FileAccess.open(path, FileAccess.WRITE)
	if f == null:
		return FileAccess.get_open_error()
	f.store_string(JSON.stringify(to_dict(p), "\t"))
	f.close()
	return OK


static var last_error: String = ""


static func load_file(path: String) -> Project:
	last_error = ""
	if not FileAccess.file_exists(path):
		last_error = "ファイルが見つかりません: %s" % path
		return null
	var data: Variant = JSON.parse_string(FileAccess.get_file_as_string(path))
	if typeof(data) != TYPE_DICTIONARY:
		last_error = "JSON として読めません"
		return null
	var p := from_dict(data)
	if p == null:
		last_error = "プロジェクトファイルの形式が正しくありません"
	return p


# ---------------------------------------------------------------- メッシュ

static func mesh_to_dict(m: PCMesh) -> Dictionary:
	var verts := []
	for v in m.vertices:
		verts.append_array([v.x, v.y, v.z])
	var faces := []
	for f in m.faces:
		var uv := []
		for t in f.uvs:
			uv.append_array([t.x, t.y])
		faces.append([f.group, Array(f.verts), uv])
	return {"groups": Array(m.groups), "vertices": verts, "faces": faces}


static func mesh_from_dict(d: Dictionary) -> PCMesh:
	var m := PCMesh.new()
	var verts: Array = d.get("vertices", [])
	for i in range(0, verts.size() - 2, 3):
		m.add_vertex(Vector3(verts[i], verts[i + 1], verts[i + 2]))
	m.groups = PackedStringArray(d.get("groups", ["Part"]))
	for fd in d.get("faces", []):
		var vi := PackedInt32Array()
		for v in fd[1]:
			vi.append(int(v))
		var uv := PackedVector2Array()
		var flat: Array = fd[2]
		for i in range(0, flat.size() - 1, 2):
			uv.append(Vector2(flat[i], flat[i + 1]))
		m.add_face(vi, uv, PackedInt32Array([m.faces.size()]), int(fd[0]))
	if m.faces.is_empty():
		return null
	return m


# ---------------------------------------------------------------- 設定

static func _props(obj: Object, names: Array) -> Dictionary:
	var d := {}
	for n in names:
		d[n] = obj.get(n)
	return d


## JSON の数値はすべて float なので、元の型に合わせて入れる
static func _apply(obj: Object, d: Dictionary, names: Array) -> void:
	for n in names:
		if not d.has(n):
			continue
		var v: Variant = d[n]
		match typeof(obj.get(n)):
			TYPE_INT:
				obj.set(n, int(v))
			TYPE_FLOAT:
				obj.set(n, float(v))
			TYPE_BOOL:
				obj.set(n, bool(v))
			TYPE_STRING:
				obj.set(n, str(v))
			_:
				obj.set(n, v)
