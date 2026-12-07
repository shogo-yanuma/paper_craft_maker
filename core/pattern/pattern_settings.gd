class_name PatternSettings
extends RefCounted
## 型紙生成の設定。

enum Joint { GLUE_TAB, BUTT }

var board: BoardSpec = BoardSpec.presets()[0]
## 完成サイズ: モデルの最大辺を何 mm にするか
var target_size_mm: float = 150.0
## 板厚補正（切る辺の突き合わせ・折り代）を行うか
var compensate_thickness: bool = true
var joint: int = Joint.GLUE_TAB
## のりしろの幅（mm）
var tab_width_mm: float = 12.0
## のりしろ両端の角度（度）。小さいほど先細り
var tab_angle_deg: float = 45.0
## のりしろがこの割合未満しか残らない（他の面と重なる）場合は付けない
var tab_min_keep: float = 0.5
## 辺番号の文字の高さ（mm）
var label_size_mm: float = 4.0
## パーツ同士の間隔（mm）
var spacing_mm: float = 8.0
## これより小さい曲げ角は折り線を描かない（度）
var fold_threshold_deg: float = 0.5


## モデル単位 → mm の倍率
func scale_for(mesh: PCMesh) -> float:
	var size := mesh.get_aabb().size
	var m := maxf(size.x, maxf(size.y, size.z))
	return target_size_mm / m if m > 0.0 else 1.0


## モデルの単位を推測して初期サイズを決める（30〜1000 なら mm とみなす）。
static func guess_target_size(mesh: PCMesh) -> float:
	var size := mesh.get_aabb().size
	var m := maxf(size.x, maxf(size.y, size.z))
	return m if m >= 30.0 and m <= 1000.0 else 150.0


func thickness() -> float:
	return board.thickness_mm if compensate_thickness else 0.0
