extends CharacterBody3D
## Player.gd — شخصية 3D تتحرك وتقفز بكاميرا منظور ثالث (Zo MVP)
##
## - WASD أو الأسهم للحركة، Space للقفز، الماوس لتدوير الكاميرا.
## - على الشاشات اللمسية: عصا افتراضية يسارًا، سحب يمينًا للكاميرا، وزر قفز.
## - اللاعب المالك (Authority) فقط يقرأ الإدخال ويحرّك شخصيته؛
##   بقية النسخ تتحرك بالمزامنة من MultiplayerSynchronizer في Player.tscn.

@export var speed: float = 6.0
@export var jump_velocity: float = 7.5
@export var mouse_sensitivity: float = 0.0025
@export var touch_camera_sensitivity: float = 0.005
@export var min_pitch_degrees: float = -55.0
@export var max_pitch_degrees: float = 65.0

## الاسم فوق الرأس — يضبطه Main.gd قبل دخول المشهد.
var player_name: String = "لاعب":
	set(value):
		player_name = value
		if is_node_ready():
			name_label.text = value

var _gravity: float = ProjectSettings.get_setting("physics/3d/default_gravity", 9.8)
var _joystick_vector: Vector2 = Vector2.ZERO
var _joystick_touch_id: int = -1
var _joystick_origin: Vector2 = Vector2.ZERO
var _camera_touch_id: int = -1
var _touch_jump_queued: bool = false

var _joystick_base: Control
var _joystick_knob: Control

@onready var body: Node3D = $Body
@onready var name_label: Label3D = $NameLabel
@onready var camera_pivot: Node3D = $CameraPivot
@onready var camera: Camera3D = $CameraPivot/SpringArm3D/Camera3D


func _enter_tree() -> void:
	# اسم العقدة هو رقم اللاعب (يضبطه Main.gd)، فالملكية منه مباشرة.
	if name.is_valid_int():
		set_multiplayer_authority(name.to_int())


func _ready() -> void:
	name_label.text = player_name
	var is_local := is_multiplayer_authority()
	camera.current = is_local
	set_physics_process(is_local)
	set_process_unhandled_input(is_local)
	if not is_local:
		return
	Input.mouse_mode = Input.MOUSE_MODE_CAPTURED
	if DisplayServer.is_touchscreen_available():
		_build_touch_controls()


# ------------------------------------------------------------------- الحركة

var _walk_phase: float = 0.0

func _process(delta: float) -> void:
	if not is_multiplayer_authority():
		return
	var horizontal := Vector2(velocity.x, velocity.z).length()
	_walk_phase += delta * horizontal * 1.6
	var swing := sin(_walk_phase) * clampf(horizontal / speed, 0.0, 1.0) * 0.7
	for limb_name in ["ArmL", "LegR"]:
		var limb := body.get_node_or_null(limb_name) as Node3D
		if limb != null:
			limb.rotation.x = swing
	for limb_name in ["ArmR", "LegL"]:
		var limb := body.get_node_or_null(limb_name) as Node3D
		if limb != null:
			limb.rotation.x = -swing

func _menu_open() -> bool:
	var main := get_tree().get_first_node_in_group("zo_main")
	return main != null and main.has_method("is_menu_open") \
		and bool(main.call("is_menu_open"))


func _physics_process(delta: float) -> void:
	if not is_on_floor():
		velocity.y -= _gravity * delta

	var input_dir := Vector2.ZERO
	if not _menu_open():
		input_dir = Input.get_vector(
			"move_left", "move_right", "move_forward", "move_back")
	if not _menu_open() and _joystick_vector.length() > 0.12:
		input_dir = _joystick_vector
	input_dir = input_dir.limit_length(1.0)

	# الحركة بالنسبة لاتجاه الكاميرا الأفقي، لا اتجاه الجسم.
	var direction := (camera_pivot.global_transform.basis
		* Vector3(input_dir.x, 0.0, input_dir.y))
	direction.y = 0.0
	direction = direction.normalized()

	velocity.x = direction.x * speed
	velocity.z = direction.z * speed

	if is_on_floor() and (Input.is_action_just_pressed("jump") or _touch_jump_queued):
		velocity.y = jump_velocity
	_touch_jump_queued = false

	move_and_slide()

	# الجسم يدور بسلاسة نحو اتجاه الحركة (تُزامَن زاويته للآخرين).
	if direction.length() > 0.01:
		var target_yaw := atan2(-direction.x, -direction.z)
		body.rotation.y = lerp_angle(body.rotation.y, target_yaw, delta * 12.0)

	# سقوط خارج الخريطة: عودة لنقطة البداية بدل السقوط للأبد.
	if global_position.y < -20.0:
		var fallback := Vector3(0.0, 2.0, 0.0)
		var builder := get_tree().get_first_node_in_group("builder_manager")
		if builder != null and builder.has_method("get_respawn_position"):
			fallback = builder.get_respawn_position(fallback)
		global_position = fallback
		velocity = Vector3.ZERO


# --------------------------------------------------------- كاميرا وإدخال سطحي

func _unhandled_input(event: InputEvent) -> void:
	# القائمة مفتوحة: النقرات لها والمؤشر حر، لا كاميرا ولا التقاط مؤشر.
	if _menu_open():
		return
	# في وضع البناء المؤشر حر والنقرات للمحرر، لا لاسترجاع الكاميرا.
	var builder := get_tree().get_first_node_in_group("builder_manager")
	if builder != null and builder.has_method("is_build_mode") and builder.is_build_mode():
		return
	if event is InputEventMouseMotion and Input.mouse_mode == Input.MOUSE_MODE_CAPTURED:
		_rotate_camera(event.relative * mouse_sensitivity)
	elif event is InputEventMouseButton and event.pressed:
		if Input.mouse_mode != Input.MOUSE_MODE_CAPTURED:
			Input.mouse_mode = Input.MOUSE_MODE_CAPTURED
	elif event is InputEventKey and event.pressed and event.keycode == KEY_ESCAPE:
		Input.mouse_mode = Input.MOUSE_MODE_VISIBLE
	elif event is InputEventScreenTouch:
		_on_screen_touch(event)
	elif event is InputEventScreenDrag:
		_on_screen_drag(event)


func _rotate_camera(amount: Vector2) -> void:
	camera_pivot.rotation.y -= amount.x
	camera_pivot.rotation.x = clampf(
		camera_pivot.rotation.x - amount.y,
		deg_to_rad(min_pitch_degrees),
		deg_to_rad(max_pitch_degrees))


# ------------------------------------------------------------------ اللمس

func _on_screen_touch(event: InputEventScreenTouch) -> void:
	var viewport_width := get_viewport().get_visible_rect().size.x
	if event.pressed:
		if event.position.x < viewport_width * 0.5 and _joystick_touch_id == -1:
			_joystick_touch_id = event.index
			_joystick_origin = event.position
			_show_joystick(event.position, Vector2.ZERO)
		elif _camera_touch_id == -1:
			_camera_touch_id = event.index
	else:
		if event.index == _joystick_touch_id:
			_joystick_touch_id = -1
			_joystick_vector = Vector2.ZERO
			_hide_joystick()
		if event.index == _camera_touch_id:
			_camera_touch_id = -1


func _on_screen_drag(event: InputEventScreenDrag) -> void:
	if event.index == _joystick_touch_id:
		var offset := event.position - _joystick_origin
		_joystick_vector = (offset / 70.0).limit_length(1.0)
		_show_joystick(_joystick_origin, offset.limit_length(55.0))
	elif event.index == _camera_touch_id:
		_rotate_camera(event.relative * touch_camera_sensitivity)


func _build_touch_controls() -> void:
	var layer := CanvasLayer.new()
	add_child(layer)

	_joystick_base = _make_circle(140.0, Color(1, 1, 1, 0.14))
	_joystick_knob = _make_circle(58.0, Color(1, 1, 1, 0.35))
	_joystick_base.visible = false
	_joystick_knob.visible = false
	layer.add_child(_joystick_base)
	layer.add_child(_joystick_knob)

	var jump_button := Button.new()
	jump_button.text = "قفز"
	jump_button.add_theme_font_size_override("font_size", 22)
	jump_button.custom_minimum_size = Vector2(96, 96)
	jump_button.set_anchors_preset(Control.PRESET_BOTTOM_RIGHT)
	jump_button.position = Vector2(-124, -124)
	jump_button.modulate = Color(1, 1, 1, 0.85)
	jump_button.button_down.connect(func() -> void: _touch_jump_queued = true)
	layer.add_child(jump_button)


func _make_circle(diameter: float, color: Color) -> Control:
	var circle := Panel.new()
	circle.custom_minimum_size = Vector2(diameter, diameter)
	circle.size = Vector2(diameter, diameter)
	circle.mouse_filter = Control.MOUSE_FILTER_IGNORE
	var style := StyleBoxFlat.new()
	style.bg_color = color
	style.corner_radius_top_left = int(diameter / 2.0)
	style.corner_radius_top_right = int(diameter / 2.0)
	style.corner_radius_bottom_left = int(diameter / 2.0)
	style.corner_radius_bottom_right = int(diameter / 2.0)
	circle.add_theme_stylebox_override("panel", style)
	return circle


func _show_joystick(origin: Vector2, knob_offset: Vector2) -> void:
	if _joystick_base == null:
		return
	_joystick_base.visible = true
	_joystick_knob.visible = true
	_joystick_base.position = origin - _joystick_base.size * 0.5
	_joystick_knob.position = origin + knob_offset - _joystick_knob.size * 0.5


func _hide_joystick() -> void:
	if _joystick_base == null:
		return
	_joystick_base.visible = false
	_joystick_knob.visible = false
