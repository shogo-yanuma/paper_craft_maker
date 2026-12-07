class_name PolygonUtil
extends RefCounted
## 3D 多角形の幾何ユーティリティ。


## Newell 法による（正規化前の）法線。長さ = 面積 × 2。
static func newell_normal(points: PackedVector3Array) -> Vector3:
	var n := Vector3.ZERO
	var c := points.size()
	for i in c:
		var a := points[i]
		var b := points[(i + 1) % c]
		n.x += (a.y - b.y) * (a.z + b.z)
		n.y += (a.z - b.z) * (a.x + b.x)
		n.z += (a.x - b.x) * (a.y + b.y)
	return n


## 法線に垂直な 2D 基底 [u, v]。u × v = normal となる右手系。
static func plane_basis(normal: Vector3) -> Array[Vector3]:
	var ref := Vector3.UP if absf(normal.dot(Vector3.UP)) < 0.9 else Vector3.RIGHT
	var u := ref.cross(normal).normalized()
	var v := normal.cross(u).normalized()
	return [u, v]


## 3D 多角形を、その平面上の 2D 座標に投影する。
static func project_to_plane(points: PackedVector3Array, normal: Vector3) -> PackedVector2Array:
	var basis := plane_basis(normal)
	var out := PackedVector2Array()
	out.resize(points.size())
	for i in points.size():
		out[i] = Vector2(points[i].dot(basis[0]), points[i].dot(basis[1]))
	return out


## 多角形を三角形分割する。戻り値は points へのローカルインデックス（3 個ずつ、法線に対して反時計回り）。
## 失敗した場合は空配列。
static func triangulate(points: PackedVector3Array, normal: Vector3) -> PackedInt32Array:
	var c := points.size()
	if c < 3:
		return PackedInt32Array()
	if c == 3:
		return PackedInt32Array([0, 1, 2])
	var pts2d := project_to_plane(points, normal)
	var idx := Geometry2D.triangulate_polygon(pts2d)
	if idx.is_empty():
		return PackedInt32Array()
	# 法線と同じ向きに揃える
	for t in range(0, idx.size(), 3):
		var a := points[idx[t]]
		var b := points[idx[t + 1]]
		var d := points[idx[t + 2]]
		if (b - a).cross(d - a).dot(normal) < 0.0:
			var tmp := idx[t + 1]
			idx[t + 1] = idx[t + 2]
			idx[t + 2] = tmp
	return idx


## 扇形分割（triangulate が失敗した場合のフォールバック）。
static func fan(count: int) -> PackedInt32Array:
	var idx := PackedInt32Array()
	for i in range(1, count - 1):
		idx.append_array([0, i, i + 1])
	return idx
