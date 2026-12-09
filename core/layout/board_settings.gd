class_name BoardSettings
extends RefCounted
## 段ボール板への配置の設定。単位 mm。

## 板の大きさ（段ボール箱を切り開いた板や、市販のシート）
var sheet_w_mm: float = 900.0
var sheet_h_mm: float = 600.0
## 段目（フルート）が板の縦方向に通っているか（false = 横方向）
var flute_vertical: bool = true
## パーツの段目の向き（折り線と平行）を板の段目に合わせる
var align_flute: bool = true
## 板の端からの余白
var margin_mm: float = 5.0
## パーツ同士の間隔（カッターを入れる余裕）
var gap_mm: float = 4.0
## 手で置いたパーツ: キー（BoardLayout.key）→ [板, 目印の x, 目印の y, 目印の角度]
var placements: Dictionary = {}


func sheet_size() -> Vector2:
	return Vector2(sheet_w_mm, sheet_h_mm)


## 板の段目の向き（ラジアン）
func flute_angle() -> float:
	return PI / 2 if flute_vertical else 0.0
