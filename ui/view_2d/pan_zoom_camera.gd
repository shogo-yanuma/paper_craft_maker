class_name PanZoomCamera
extends Camera2D
## 2D ビュー用カメラ。ホイール: カーソル位置を中心にズーム、右/中ドラッグ: 移動、F: 全体表示

signal view_changed
## 左クリック（world_pos は表示座標）
signal clicked(world_pos: Vector2, double: bool)
## 左ボタンのドラッグ（板の配置でパーツを動かす）
signal left_pressed(world_pos: Vector2)
signal left_dragged(world_pos: Vector2)
signal left_released(world_pos: Vector2, moved: bool)

const MIN_ZOOM := 0.02
const MAX_ZOOM := 200.0

var _dragging := false
var _left_down := false
var _left_moved := false
var _press_pos := Vector2.INF
var _fit_rect := Rect2(-500, -500, 1000, 1000)


## remember = false なら一時的に寄せるだけ（F の全体表示の範囲は変えない）
func fit(rect: Rect2, remember := true) -> void:
	if remember:
		_fit_rect = rect
	var vp := get_viewport_rect().size
	if rect.size.x <= 0.0 or rect.size.y <= 0.0 or vp.x <= 0.0:
		return
	var z := minf(vp.x / rect.size.x, vp.y / rect.size.y) * 0.9
	zoom = Vector2.ONE * clampf(z, MIN_ZOOM, MAX_ZOOM)
	position = rect.get_center()
	view_changed.emit()


func refit() -> void:
	fit(_fit_rect)


func _unhandled_input(event: InputEvent) -> void:
	if event is InputEventMouseButton:
		var mb := event as InputEventMouseButton
		match mb.button_index:
			MOUSE_BUTTON_WHEEL_UP:
				if mb.pressed:
					_zoom_at(mb.position, 1.15)
			MOUSE_BUTTON_WHEEL_DOWN:
				if mb.pressed:
					_zoom_at(mb.position, 1.0 / 1.15)
			MOUSE_BUTTON_LEFT:
				if mb.pressed and mb.double_click:
					clicked.emit(get_global_mouse_position(), true)
					_press_pos = Vector2.INF
				elif mb.pressed:
					_press_pos = mb.position
					_left_down = true
					_left_moved = false
					left_pressed.emit(get_global_mouse_position())
				else:
					if _left_down:
						_left_down = false
						left_released.emit(get_global_mouse_position(), _left_moved)
					if _press_pos.distance_to(mb.position) < 5.0:
						clicked.emit(get_global_mouse_position(), false)
					_press_pos = Vector2.INF
			MOUSE_BUTTON_RIGHT, MOUSE_BUTTON_MIDDLE:
				_dragging = mb.pressed
	elif event is InputEventMouseMotion and _dragging:
		position -= (event as InputEventMouseMotion).relative / zoom.x
		view_changed.emit()
	elif event is InputEventMouseMotion and _left_down:
		if _press_pos.distance_to((event as InputEventMouseMotion).position) >= 5.0:
			_left_moved = true
		if _left_moved:
			left_dragged.emit(get_global_mouse_position())
	elif event is InputEventPanGesture:
		position += (event as InputEventPanGesture).delta * 20.0 / zoom.x
		view_changed.emit()
	elif event is InputEventMagnifyGesture:
		_zoom_at((event as InputEventMagnifyGesture).position, (event as InputEventMagnifyGesture).factor)
	elif event is InputEventKey:
		var k := event as InputEventKey
		if k.pressed and not k.echo and k.keycode == KEY_F:
			refit()


func _zoom_at(screen_pos: Vector2, factor: float) -> void:
	var half := get_viewport_rect().size * 0.5
	var world := position + (screen_pos - half) / zoom.x
	var z := clampf(zoom.x * factor, MIN_ZOOM, MAX_ZOOM)
	zoom = Vector2.ONE * z
	position = world - (screen_pos - half) / z
	view_changed.emit()
