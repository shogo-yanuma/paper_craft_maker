class_name OrbitCamera
extends Camera3D
## 注視点まわりを回るカメラ。
## 右 / 中ドラッグ: 回転、Shift + ドラッグ: 平行移動、ホイール: ズーム、F: 全体表示
## 左クリック: clicked を送る（選択用）

signal clicked(screen_pos: Vector2, double: bool)

var target: Vector3 = Vector3.ZERO
var distance: float = 300.0
var yaw: float = 0.7
var pitch: float = -0.45

var _orbiting := false
var _press_pos := Vector2.INF
var _panning := false
var _fit_box := AABB(Vector3(-50, -50, -50), Vector3(100, 100, 100))


func _ready() -> void:
	_apply()


func fit(box: AABB) -> void:
	_fit_box = box
	target = box.get_center()
	var radius := maxf(box.size.length() * 0.5, 1e-3)
	distance = radius / sin(deg_to_rad(fov) * 0.5) * 1.1
	near = maxf(radius * 0.01, 1e-4)
	far = radius * 100.0
	_apply()


func refit() -> void:
	fit(_fit_box)


func _unhandled_input(event: InputEvent) -> void:
	if event is InputEventMouseButton:
		var mb := event as InputEventMouseButton
		match mb.button_index:
			MOUSE_BUTTON_WHEEL_UP:
				if mb.pressed:
					distance *= 0.9
					_apply()
			MOUSE_BUTTON_WHEEL_DOWN:
				if mb.pressed:
					distance *= 1.1
					_apply()
			MOUSE_BUTTON_LEFT:
				if mb.pressed and mb.double_click:
					clicked.emit(mb.position, true)
					_press_pos = Vector2.INF
				elif mb.pressed:
					_press_pos = mb.position
				elif _press_pos.distance_to(mb.position) < 5.0:
					clicked.emit(mb.position, false)
					_press_pos = Vector2.INF
			MOUSE_BUTTON_RIGHT, MOUSE_BUTTON_MIDDLE:
				if mb.pressed:
					_panning = mb.shift_pressed
					_orbiting = not mb.shift_pressed
				else:
					_panning = false
					_orbiting = false
	elif event is InputEventMouseMotion:
		var mm := event as InputEventMouseMotion
		if _orbiting:
			yaw -= mm.relative.x * 0.008
			pitch = clampf(pitch - mm.relative.y * 0.008, -1.55, 1.55)
			_apply()
		elif _panning:
			var s := distance * 0.0015
			target += (-global_basis.x * mm.relative.x + global_basis.y * mm.relative.y) * s
			_apply()
	elif event is InputEventPanGesture:
		var pg := event as InputEventPanGesture
		yaw -= pg.delta.x * 0.05
		pitch = clampf(pitch - pg.delta.y * 0.05, -1.55, 1.55)
		_apply()
	elif event is InputEventMagnifyGesture:
		distance /= (event as InputEventMagnifyGesture).factor
		_apply()
	elif event is InputEventKey:
		var k := event as InputEventKey
		if k.pressed and not k.echo and k.keycode == KEY_F:
			refit()


func _apply() -> void:
	var offset := Basis(Vector3.UP, yaw) * Basis(Vector3.RIGHT, pitch) * Vector3(0, 0, distance)
	global_position = target + offset
	look_at(target, Vector3.UP)
