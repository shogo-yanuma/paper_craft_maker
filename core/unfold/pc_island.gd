class_name PCIsland
extends RefCounted
## 展開図の 1 パーツ（折り辺でつながった面の集まり）。
## 2D 座標は y 上向きの数学座標、モデルの単位のまま。外側（仕上がり面）から見た図。

var id: int = 0
var face_ids: PackedInt32Array = PackedInt32Array()
## face_id → PackedVector2Array（パーツ内ローカル座標。並びは PCFace.verts と同じ）
var face_2d: Dictionary = {}
## ローカル → シート座標
var transform: Transform2D = Transform2D.IDENTITY


func local_polygon(face_id: int) -> PackedVector2Array:
	return face_2d[face_id]


func sheet_polygon(face_id: int) -> PackedVector2Array:
	return transform * (face_2d[face_id] as PackedVector2Array)


func local_points() -> PackedVector2Array:
	var pts := PackedVector2Array()
	for f in face_ids:
		pts.append_array(face_2d[f])
	return pts


func local_bounds() -> Rect2:
	var pts := local_points()
	if pts.is_empty():
		return Rect2()
	var r := Rect2(pts[0], Vector2.ZERO)
	for p in pts:
		r = r.expand(p)
	return r


func sheet_bounds() -> Rect2:
	var pts := transform * local_points()
	if pts.is_empty():
		return Rect2()
	var r := Rect2(pts[0], Vector2.ZERO)
	for p in pts:
		r = r.expand(p)
	return r


## ローカル座標そのものに変換を焼き込む（transform は変えない）。
func bake_local(xf: Transform2D) -> void:
	for f in face_ids:
		face_2d[f] = xf * (face_2d[f] as PackedVector2Array)
