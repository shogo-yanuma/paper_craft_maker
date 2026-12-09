class_name PCMesh
extends RefCounted
## 多角形面を保持するメッシュ。
## 表面は「段ボールの外側の面（仕上がり面）」として扱う。
## 面・頂点を変更したら rebuild_topology() を呼ぶこと。

const EPS := 1e-12

var vertices: PackedVector3Array = PackedVector3Array()
var faces: Array[PCFace] = []
var edges: Array[PCEdge] = []
## face_edges[f][i] は faces[f].verts[i] → verts[i+1] の辺インデックス
var face_edges: Array[PackedInt32Array] = []
## 処理過程のメモ（統合数など）。UI 表示用。
var notes: Dictionary = {}
## 部位の名前（OBJ の o / g）。PCFace.group がインデックス
var groups: PackedStringArray = PackedStringArray(["Part"])

var _edge_lookup: Dictionary = {}


func add_vertex(p: Vector3) -> int:
	vertices.append(p)
	return vertices.size() - 1


func add_face(verts: PackedInt32Array, uvs := PackedVector2Array(), source := PackedInt32Array(), group := 0) -> int:
	var f := PCFace.new()
	f.verts = verts
	f.uvs = uvs
	f.source_faces = source
	f.group = group
	faces.append(f)
	return faces.size() - 1


func face_points(face_index: int) -> PackedVector3Array:
	var f := faces[face_index]
	var pts := PackedVector3Array()
	pts.resize(f.verts.size())
	for i in f.verts.size():
		pts[i] = vertices[f.verts[i]]
	return pts


func face_centroid(face_index: int) -> Vector3:
	var pts := face_points(face_index)
	var c := Vector3.ZERO
	for p in pts:
		c += p
	return c / maxf(1.0, pts.size())


func find_edge(a: int, b: int) -> int:
	return _edge_lookup.get(Vector2i(mini(a, b), maxi(a, b)), -1)


func edge_length(edge_index: int) -> float:
	var e := edges[edge_index]
	return vertices[e.v0].distance_to(vertices[e.v1])


func get_aabb() -> AABB:
	if vertices.is_empty():
		return AABB()
	var box := AABB(vertices[0], Vector3.ZERO)
	for p in vertices:
		box = box.expand(p)
	return box


## 法線・面積・辺・曲げ角を再計算する。
func rebuild_topology() -> void:
	edges.clear()
	face_edges.clear()
	_edge_lookup.clear()

	for fi in faces.size():
		var f := faces[fi]
		var raw_n := PolygonUtil.newell_normal(face_points(fi))
		f.area = raw_n.length() * 0.5
		f.normal = raw_n.normalized() if raw_n.length() > EPS else Vector3.ZERO

		var n := f.verts.size()
		var fe := PackedInt32Array()
		fe.resize(n)
		for i in n:
			var a := f.verts[i]
			var b := f.verts[(i + 1) % n]
			var key := Vector2i(mini(a, b), maxi(a, b))
			var ei: int = _edge_lookup.get(key, -1)
			if ei < 0:
				var ne := PCEdge.new()
				ne.v0 = key.x
				ne.v1 = key.y
				edges.append(ne)
				ei = edges.size() - 1
				_edge_lookup[key] = ei
			var e := edges[ei]
			e.faces.append(fi)
			e.face_dirs.append(1 if a == e.v0 else -1)
			fe[i] = ei
		face_edges.append(fe)

	for e in edges:
		_compute_edge_props(e)


func _compute_edge_props(e: PCEdge) -> void:
	e.dihedral = 0.0
	e.consistent = true
	if e.faces.size() != 2:
		return
	e.consistent = e.face_dirs[0] != e.face_dirs[1]
	var fa := faces[e.faces[0]]
	var fb := faces[e.faces[1]]
	if fa.normal == Vector3.ZERO or fb.normal == Vector3.ZERO:
		return
	var angle := fa.normal.angle_to(fb.normal)
	# 面 B の内側方向（辺に垂直で B の内部を向く）。CCW 多角形では進行方向の左側が内部。
	var dir_b := vertices[e.v1] - vertices[e.v0]
	if e.face_dirs[1] < 0:
		dir_b = -dir_b
	var inward_b := fb.normal.cross(dir_b.normalized())
	# B が A の表側に立ち上がっていれば谷折り（凹）
	var side := fa.normal.dot(inward_b)
	e.dihedral = -angle if side > 0.0 else angle


## どの面からも参照されていない頂点を取り除く。呼び出し後に rebuild_topology() が必要。
func compact_vertices() -> void:
	var used := PackedInt32Array()
	used.resize(vertices.size())
	used.fill(-1)
	var new_verts := PackedVector3Array()
	for f in faces:
		for i in f.verts.size():
			var old := f.verts[i]
			if used[old] < 0:
				used[old] = new_verts.size()
				new_verts.append(vertices[old])
			f.verts[i] = used[old]
	vertices = new_verts


func triangle_count() -> int:
	var n := 0
	for f in faces:
		n += maxi(0, f.verts.size() - 2)
	return n


## 面を三角形分割した、メッシュ頂点インデックスの列（3 個ずつ）。
func triangulate_face(face_index: int) -> PackedInt32Array:
	var f := faces[face_index]
	var local := PolygonUtil.triangulate(face_points(face_index), f.normal)
	if local.is_empty():
		local = PolygonUtil.fan(f.verts.size())
	var out := PackedInt32Array()
	out.resize(local.size())
	for i in local.size():
		out[i] = f.verts[local[i]]
	return out


## メッシュの健全性と構成の統計。
func get_stats(fold_threshold_deg := 0.5) -> Dictionary:
	var thr := deg_to_rad(fold_threshold_deg)
	var s := {
		"vertices": vertices.size(),
		"faces": faces.size(),
		"triangles": triangle_count(),
		"edges": edges.size(),
		"boundary_edges": 0,
		"non_manifold_edges": 0,
		"inconsistent_edges": 0,
		"mountain_edges": 0,
		"valley_edges": 0,
		"flat_edges": 0,
		"degenerate_faces": 0,
		"max_face_vertices": 0,
		"total_area": 0.0,
	}
	for f in faces:
		s.max_face_vertices = maxi(s.max_face_vertices, f.verts.size())
		s.total_area += f.area
		if f.normal == Vector3.ZERO:
			s.degenerate_faces += 1
	for e in edges:
		if e.is_boundary():
			s.boundary_edges += 1
		elif e.is_non_manifold():
			s.non_manifold_edges += 1
		else:
			if not e.consistent:
				s.inconsistent_edges += 1
			if e.is_mountain(thr):
				s.mountain_edges += 1
			elif e.is_valley(thr):
				s.valley_edges += 1
			else:
				s.flat_edges += 1
	return s


## 閉じていて、向きが揃った 2 多様体か。
func is_closed_manifold() -> bool:
	for e in edges:
		if not e.is_manifold() or not e.consistent:
			return false
	return not edges.is_empty()
