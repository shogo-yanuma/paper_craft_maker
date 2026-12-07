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
void fragment() {
	ALBEDO = FRONT_FACING ? COLOR.rgb : back_color;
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
var _faces_mi: MeshInstance3D
var _edges_mi: MeshInstance3D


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


static func face_color(index: int) -> Color:
	return Color.from_hsv(fmod(index * 0.618034, 1.0), 0.22, 0.80)


## 展開済みならパーツの色（2D ビューと同じ）、未展開なら面ごとの色。
func _face_color(fi: int) -> Color:
	if _state != null and _state.face_island[fi] >= 0:
		return PatternView.island_color(_state.face_island[fi]).lightened(0.15 * float(fi % 3)).darkened(0.12)
	return face_color(fi)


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
	_faces_mi.mesh = _build_faces(mesh)
	_edges_mi.mesh = _build_edges(mesh)


func clear() -> void:
	_faces_mi.mesh = null
	_edges_mi.mesh = null


func _build_faces(mesh: PCMesh) -> ArrayMesh:
	var verts := PackedVector3Array()
	var normals := PackedVector3Array()
	var colors := PackedColorArray()
	for fi in mesh.faces.size():
		var f := mesh.faces[fi]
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
