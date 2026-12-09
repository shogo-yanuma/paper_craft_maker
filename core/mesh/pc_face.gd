class_name PCFace
extends RefCounted
## 多角形面。頂点は外側から見て反時計回り（OBJ と同じ）。

## PCMesh.vertices へのインデックス列
var verts: PackedInt32Array = PackedInt32Array()
## 頂点ごとの UV（verts と同じ長さ、UV なしなら空）
var uvs: PackedVector2Array = PackedVector2Array()
## 単位法線（rebuild_topology で計算）
var normal: Vector3 = Vector3.ZERO
## 面積（rebuild_topology で計算）
var area: float = 0.0
## 元ファイルでの面インデックス（統合された場合は複数）
var source_faces: PackedInt32Array = PackedInt32Array()
## 所属する部位（PCMesh.groups のインデックス）。OBJ のオブジェクト / グループ
var group: int = 0


func vertex_count() -> int:
	return verts.size()


func has_uvs() -> bool:
	return uvs.size() == verts.size() and not uvs.is_empty()
