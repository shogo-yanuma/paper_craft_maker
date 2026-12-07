class_name UnfoldState
extends RefCounted
## 展開結果。メッシュとは分けて持つので、同じメッシュで複数の展開案を保持できる。

var mesh: PCMesh
## 辺ごと: 1 = 切る、0 = 折る
var edge_cut: PackedByteArray = PackedByteArray()
## 面ごとの所属パーツ（-1 = 未展開）
var face_island: PackedInt32Array = PackedInt32Array()
## 面ごとの親への折り辺（-1 = パーツの根）
var face_parent_edge: PackedInt32Array = PackedInt32Array()
var islands: Array[PCIsland] = []
## 展開できなかった面（法線が求まらないなど）
var skipped_faces: PackedInt32Array = PackedInt32Array()


func is_cut(edge_index: int) -> bool:
	return edge_cut[edge_index] != 0


func fold_edge_count() -> int:
	var n := 0
	for c in edge_cut:
		if c == 0:
			n += 1
	return n


func cut_edge_count() -> int:
	return edge_cut.size() - fold_edge_count()


func island_of_face(face_id: int) -> PCIsland:
	var i := face_island[face_id]
	return islands[i] if i >= 0 else null


## シート全体のバウンディングボックス
func sheet_bounds() -> Rect2:
	var r := Rect2()
	var first := true
	for isl in islands:
		var b := isl.sheet_bounds()
		r = b if first else r.merge(b)
		first = false
	return r
