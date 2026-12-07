class_name PCEdge
extends RefCounted
## 無向辺。v0 < v1 で正規化して保持する。

var v0: int = -1
var v1: int = -1
## この辺に接する面インデックス
var faces: PackedInt32Array = PackedInt32Array()
## faces[i] がこの辺を v0→v1 方向に辿るなら +1、逆なら -1
var face_dirs: PackedInt32Array = PackedInt32Array()
## 符号付きの曲げ角（ラジアン）。0 = 平ら、正 = 山折り（凸）、負 = 谷折り（凹）
var dihedral: float = 0.0
## 2 面の向き（巻き順）が揃っているか
var consistent: bool = true


func is_boundary() -> bool:
	return faces.size() == 1


func is_manifold() -> bool:
	return faces.size() == 2


func is_non_manifold() -> bool:
	return faces.size() > 2


## face_index の反対側の面。多様体辺でなければ -1。
func other_face(face_index: int) -> int:
	if faces.size() != 2:
		return -1
	if faces[0] == face_index:
		return faces[1]
	if faces[1] == face_index:
		return faces[0]
	return -1


func is_mountain(threshold_rad: float) -> bool:
	return dihedral > threshold_rad


func is_valley(threshold_rad: float) -> bool:
	return dihedral < -threshold_rad
