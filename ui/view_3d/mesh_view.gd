class_name MeshView
extends Node3D
## PCMesh の 3D 表示。面は 1 枚ずつ色分けし、辺は種類ごとに色分けする。
## 裏面（法線の向きが逆の面）は赤く表示される。

const COLOR_MOUNTAIN := Color(0.10, 0.10, 0.12)
const COLOR_VALLEY := Color(0.05, 0.25, 1.00)
const COLOR_FLAT := Color(0.65, 0.65, 0.65)
const COLOR_BOUNDARY := Color(0.95, 0.15, 0.15)
const COLOR_NON_MANIFOLD := Color(0.90, 0.10, 0.90)
const COLOR_INCONSISTENT := Color(1.00, 0.55, 0.00)
## 展開で切る辺
const COLOR_CUT := Color(1.00, 0.85, 0.10)

const FACE_SHADER := """
shader_type spatial;
render_mode cull_disabled;
uniform vec3 back_color : source_color = vec3(0.85, 0.25, 0.25);
uniform bool tint_back = true;
void fragment() {
	ALBEDO = FRONT_FACING ? COLOR.rgb : (tint_back ? back_color : COLOR.rgb * 0.55);
	ROUGHNESS = 0.9;
	SPECULAR = 0.1;
}
"""

var fold_threshold_deg: float = 0.5
var show_edges: bool = true:
	set(v):
		show_edges = v
		if _edges_mi:
			_edges_mi.visible = v

var _state: UnfoldState
var _mesh: PCMesh
var _faces_mi: MeshInstance3D
var _sel_edge_mi: MeshInstance3D
var _sel_edge := -1
var _sel_island := -1
## パーツ → 部位の中で何枚目か（色分け用）
var _island_index_in_group := PackedInt32Array()
## 当たり判定用の三角形 [a, b, c, face]
var _tris: Array = []
var _edges_mi: MeshInstance3D
## 組み立て手順の表示: 組んだパーツ（島番号 → true）と、今貼るパーツ。無効なら _step_active = false
var _step_active := false
var _step_done := {}
var _step_current := -1
const COLOR_STEP := Color(1.0, 0.62, 0.2)


func _ready() -> void:
	_faces_mi = MeshInstance3D.new()
	var shader := Shader.new()
	shader.code = FACE_SHADER
	var fmat := ShaderMaterial.new()
	fmat.shader = shader
	_faces_mi.material_override = fmat
	add_child(_faces_mi)

	_edges_mi = MeshInstance3D.new()
	var emat := StandardMaterial3D.new()
	emat.shading_mode = BaseMaterial3D.SHADING_MODE_UNSHADED
	emat.vertex_color_use_as_albedo = true
	_edges_mi.material_override = emat
	_edges_mi.visible = show_edges
	add_child(_edges_mi)

	_sel_edge_mi = MeshInstance3D.new()
	var smat := StandardMaterial3D.new()
	smat.shading_mode = BaseMaterial3D.SHADING_MODE_UNSHADED
	smat.albedo_color = Color(1.0, 0.45, 0.05)
	smat.no_depth_test = true
	smat.render_priority = 1
	_sel_edge_mi.material_override = smat
	_sel_edge_mi.visible = false
	add_child(_sel_edge_mi)


static func face_color(index: int) -> Color:
	return Color.from_hsv(fmod(index * 0.618034, 1.0), 0.22, 0.80)


## 展開済みならパーツの色（2D ビューと同じ）、未展開なら面ごとの色。
func _face_color(fi: int) -> Color:
	var col := face_color(fi)
	if _state != null and _state.face_island[fi] >= 0:
		var isl := _state.face_island[fi]
		col = PatternView.part_color(_mesh.faces[fi].group, _island_index_in_group[isl]).lightened(0.15 * float(fi % 3)).darkened(0.12)
		if _state.face_island[fi] == _sel_island:
			col = col.lerp(Color(1.0, 0.55, 0.15), 0.45)
		if _step_active and isl == _step_current:
			col = COLOR_STEP.lightened(0.1 * float(fi % 3))
	return col


## 組み立て手順の表示（まだ組まないパーツは辺だけ表示する）
func set_step_view(done: Dictionary, current: int) -> void:
	_step_active = true
	_step_done = done
	_step_current = current
	# 組み途中は内側（裏面）が見えるのが普通なので、赤くせずに暗くする
	(_faces_mi.material_override as ShaderMaterial).set_shader_parameter("tint_back", false)
	if _mesh != null:
		_faces_mi.mesh = _build_faces(_mesh)


func clear_step_view() -> void:
	if not _step_active:
		return
	_step_active = false
	(_faces_mi.material_override as ShaderMaterial).set_shader_parameter("tint_back", true)
	if _mesh != null:
		_faces_mi.mesh = _build_faces(_mesh)


func edge_color(e: PCEdge, edge_index := -1) -> Color:
	if e.is_boundary():
		return COLOR_BOUNDARY
	if e.is_non_manifold():
		return COLOR_NON_MANIFOLD
	if not e.consistent:
		return COLOR_INCONSISTENT
	if _state != null and edge_index >= 0 and _state.is_cut(edge_index):
		return COLOR_CUT
	var thr := deg_to_rad(fold_threshold_deg)
	if e.is_mountain(thr):
		return COLOR_MOUNTAIN
	if e.is_valley(thr):
		return COLOR_VALLEY
	return COLOR_FLAT


## state を渡すと、面をパーツごとに色分けし、切る辺を強調する。
func set_mesh(mesh: PCMesh, state: UnfoldState = null) -> void:
	_state = state
	_mesh = mesh
	_island_index_in_group = PackedInt32Array()
	if state != null:
		var per_group := {}
		for isl in state.islands:
			var g := mesh.faces[isl.face_ids[0]].group
			var n: int = per_group.get(g, 0)
			per_group[g] = n + 1
			_island_index_in_group.append(n)
	_faces_mi.mesh = _build_faces(mesh)
	_edges_mi.mesh = _build_edges(mesh)
	_tris.clear()
	for fi in mesh.faces.size():
		var t := mesh.triangulate_face(fi)
		for k in range(0, t.size(), 3):
			_tris.append([mesh.vertices[t[k]], mesh.vertices[t[k + 1]], mesh.vertices[t[k + 2]], fi])
	_update_edge_marker()


## 選択の強調表示（-1 で解除）
func set_selection(edge: int, island: int) -> void:
	var refresh_faces := island != _sel_island
	_sel_edge = edge
	_sel_island = island
	if _mesh == null:
		return
	if refresh_faces:
		_faces_mi.mesh = _build_faces(_mesh)
	_update_edge_marker()


func _update_edge_marker() -> void:
	if _mesh == null or _sel_edge < 0 or _sel_edge >= _mesh.edges.size():
		_sel_edge_mi.visible = false
		return
	var e := _mesh.edges[_sel_edge]
	var a := _mesh.vertices[e.v0]
	var b := _mesh.vertices[e.v1]
	var cyl := CylinderMesh.new()
	var r := _mesh.get_aabb().size.length() * 0.004
	cyl.top_radius = r
	cyl.bottom_radius = r
	cyl.height = a.distance_to(b)
	cyl.radial_segments = 8
	_sel_edge_mi.mesh = cyl
	var dir := (b - a).normalized()
	var basis := Basis(Quaternion(Vector3.UP, dir)) if absf(dir.dot(Vector3.UP)) < 0.9999 else (Basis() if dir.y > 0.0 else Basis(Vector3.RIGHT, PI))
	_sel_edge_mi.transform = Transform3D(basis, (a + b) * 0.5)
	_sel_edge_mi.visible = true


## 画面の点から面と、近くの辺を探す。{"face": int, "edge": int}（なければ -1）
func pick(camera: Camera3D, screen_pos: Vector2, edge_px := 10.0) -> Dictionary:
	var from := camera.project_ray_origin(screen_pos)
	var dir := camera.project_ray_normal(screen_pos)
	var best_t := INF
	var face := -1
	for t in _tris:
		var hit: Variant = Geometry3D.ray_intersects_triangle(from, dir, t[0], t[1], t[2])
		if hit != null:
			var d := from.distance_to(hit)
			if d < best_t:
				best_t = d
				face = t[3]
	if face < 0:
		return {"face": -1, "edge": -1}
	var edge := -1
	var best_px := edge_px
	for ei in _mesh.face_edges[face]:
		var e := _mesh.edges[ei]
		var a := camera.unproject_position(_mesh.vertices[e.v0])
		var b := camera.unproject_position(_mesh.vertices[e.v1])
		var d := Geometry2D.get_closest_point_to_segment(screen_pos, a, b).distance_to(screen_pos)
		if d < best_px:
			best_px = d
			edge = ei
	return {"face": face, "edge": edge}


func clear() -> void:
	_faces_mi.mesh = null
	_edges_mi.mesh = null


func _build_faces(mesh: PCMesh) -> ArrayMesh:
	var verts := PackedVector3Array()
	var normals := PackedVector3Array()
	var colors := PackedColorArray()
	for fi in mesh.faces.size():
		var f := mesh.faces[fi]
		if _step_active and _state != null:
			var isl := _state.face_island[fi]
			if isl != _step_current and not _step_done.has(isl):
				continue
		var col := _face_color(fi)
		var tris := mesh.triangulate_face(fi)
		for t in range(0, tris.size(), 3):
			# Godot は時計回りが表面なので、反時計回り（OBJ）を反転して積む
			for k in [0, 2, 1]:
				verts.append(mesh.vertices[tris[t + k]])
				normals.append(f.normal)
				colors.append(col)
	if verts.is_empty():
		return null
	var arrays := []
	arrays.resize(Mesh.ARRAY_MAX)
	arrays[Mesh.ARRAY_VERTEX] = verts
	arrays[Mesh.ARRAY_NORMAL] = normals
	arrays[Mesh.ARRAY_COLOR] = colors
	var am := ArrayMesh.new()
	am.add_surface_from_arrays(Mesh.PRIMITIVE_TRIANGLES, arrays)
	return am


func _build_edges(mesh: PCMesh) -> ArrayMesh:
	var verts := PackedVector3Array()
	var colors := PackedColorArray()
	# 面とのZファイティングを避けるため、隣接面の法線方向へわずかに浮かせる
	var lift := mesh.get_aabb().size.length() * 0.0008
	for ei in mesh.edges.size():
		var e := mesh.edges[ei]
		var n := Vector3.ZERO
		for fi in e.faces:
			n += mesh.faces[fi].normal
		var off := n.normalized() * lift if n.length() > 1e-9 else Vector3.ZERO
		var col := edge_color(e, ei)
		verts.append(mesh.vertices[e.v0] + off)
		verts.append(mesh.vertices[e.v1] + off)
		colors.append(col)
		colors.append(col)
	if verts.is_empty():
		return null
	var arrays := []
	arrays.resize(Mesh.ARRAY_MAX)
	arrays[Mesh.ARRAY_VERTEX] = verts
	arrays[Mesh.ARRAY_COLOR] = colors
	var am := ArrayMesh.new()
	am.add_surface_from_arrays(Mesh.PRIMITIVE_LINES, arrays)
	return am
