extends Node3D
## BuilderManager.gd — محرر خرائط بسيط داخل اللعبة (Zo MVP)
##
## - زر B أو زر الواجهة للتبديل بين وضع اللعب ووضع البناء.
## - في وضع البناء: نقرة يسار لوضع مكعب، نقرة يمين لحذف مكعب،
##   مفاتيح 1..4 لاختيار النوع، وعجلة الماوس أو Q/E لرفع/خفض الموضع.
## - الأنواع: عادي، منصة قفز عالية، نقطة بداية، نقطة نهاية.
## - المضيف (الخادم) هو المرجع: يتحقق من كل طلب بناء ثم يبثّه للجميع،
##   فتتزامن الخريطة لحظيًا بين كل اللاعبين في الغرفة.
## - الحفظ/التحميل JSON محلي في user://zo_map.json (بيانات فقط، بلا كود —
##   وهي النواة الآمنة لمتاجر Apple وGoogle لاحقًا).

const BLOCK_SCENE: PackedScene = preload("res://scenes/Block.tscn")
const SAVE_PATH: String = "user://zo_map.json"
const MAP_FORMAT_VERSION: int = 1
const MAX_BLOCKS: int = 5000
const BLOCK_SIZE: Vector3 = Vector3(2.0, 1.0, 2.0)
const MAP_BOUND_XZ: float = 29.0
const MAP_MIN_Y: float = 0.5
const MAP_MAX_Y: float = 50.0
const BUILD_REQUEST_COOLDOWN_MS: int = 90
const JUMP_PAD_VELOCITY: float = 15.0

const BLOCK_TYPES: Array[String] = ["normal", "jump", "start", "finish"]
const TYPE_LABELS: Dictionary = {
	"normal": "عادي",
	"jump": "قفز عالٍ",
	"start": "نقطة بداية",
	"finish": "نقطة نهاية",
}
const TYPE_COLORS: Dictionary = {
	"normal": Color(0.35, 0.8, 0.4),
	"jump": Color(0.95, 0.55, 0.15),
	"start": Color(0.2, 0.55, 1.0),
	"finish": Color(1.0, 0.85, 0.2),
}

var _build_mode: bool = false
var _erase_mode: bool = false
var _selected_type: String = "normal"
var _selected_color: Color = TYPE_COLORS["normal"]
var _height_offset: float = 0.0
## يضبطها Main.gd فقط عند دخول اللعبة فعليًا (فردي/استضافة/انضمام ناجح).
## قبل ذلك المحرر وزرّه مخفيان تمامًا مهما كانت حالة الشبكة.
var _in_game: bool = false
var _next_block_id: int = 1
var _last_request_ms: Dictionary = {} ## peer_id -> آخر طلب بناء (على الخادم)

var _panel: PanelContainer
var _toggle_button: Button
var _type_buttons: Dictionary = {}
var _color_picker: ColorPickerButton
var _erase_button: Button
var _builder_status: Label
var _ghost: MeshInstance3D
var _ghost_material: StandardMaterial3D
var _ghost_position: Vector3 = Vector3.ZERO
var _ghost_valid: bool = false

@onready var blocks_root: Node3D = $"../Blocks"


func _ready() -> void:
	add_to_group("builder_manager")
	_tag_existing_blocks()
	_build_ghost()
	_bind_ui()
	multiplayer.connected_to_server.connect(_on_connected_to_server)
	multiplayer.connection_failed.connect(_on_connection_ended)
	multiplayer.server_disconnected.connect(_on_connection_ended)
	# البداية دائمًا خارج اللعبة: لا لوحة محرر ولا زر بناء في القائمة.
	_in_game = false
	_set_build_mode(false)
	_refresh_ui_visibility()
	_set_builder_status("اختر نوع المكعب ثم انقر في العالم لوضعه.")


func _process(_delta: float) -> void:
	_refresh_ui_visibility()
	if not _is_in_game() and _build_mode:
		_set_build_mode(false)
	if _build_mode:
		_update_ghost()


## يستدعيها Main.gd عند الدخول للعبة أو العودة للقائمة.
func set_in_game(value: bool) -> void:
	_in_game = value
	if not _in_game:
		_build_mode = false
		if _ghost != null:
			_ghost.visible = false
	_refresh_ui_visibility()


func _refresh_ui_visibility() -> void:
	if _panel != null:
		_panel.visible = _in_game and _build_mode
	if _toggle_button != null:
		_toggle_button.visible = _in_game and not _build_mode


func is_build_mode() -> bool:
	return _build_mode


## نقطة العودة عند السقوط / بداية اللاعبين الجدد إن وُضعت نقطة بداية.
func get_respawn_position(fallback: Vector3) -> Vector3:
	var start_block := _find_block_of_type("start")
	if start_block == null:
		return fallback
	return start_block.global_position + Vector3(0.0, 1.5, 0.0)


# ------------------------------------------------------------------- الإدخال

func _unhandled_input(event: InputEvent) -> void:
	if not _is_in_game():
		return
	if event.is_action_pressed("toggle_builder"):
		_set_build_mode(not _build_mode)
		get_viewport().set_input_as_handled()
		return
	if not _build_mode:
		return

	if event is InputEventKey and event.pressed and not event.echo:
		match event.physical_keycode:
			KEY_1:
				_select_type("normal")
			KEY_2:
				_select_type("jump")
			KEY_3:
				_select_type("start")
			KEY_4:
				_select_type("finish")
			KEY_Q:
				_adjust_height(-0.5)
			KEY_E:
				_adjust_height(0.5)
			KEY_ESCAPE:
				_set_build_mode(false)
			_:
				return
		get_viewport().set_input_as_handled()
	elif event is InputEventMouseButton and event.pressed:
		match event.button_index:
			MOUSE_BUTTON_LEFT:
				if _erase_mode:
					_request_remove_at_cursor(event.position)
				else:
					_request_place_at_cursor(event.position)
			MOUSE_BUTTON_RIGHT:
				_request_remove_at_cursor(event.position)
			MOUSE_BUTTON_WHEEL_UP:
				_adjust_height(0.5)
			MOUSE_BUTTON_WHEEL_DOWN:
				_adjust_height(-0.5)
			_:
				return
		get_viewport().set_input_as_handled()
	elif event is InputEventScreenTouch and event.pressed:
		# اللمس: نقرة لوضع مكعب (أو حذفه إن فُعّل وضع الحذف من الواجهة).
		if _erase_mode:
			_request_remove_at_cursor(event.position)
		else:
			_request_place_at_cursor(event.position)
		get_viewport().set_input_as_handled()


func _set_build_mode(enabled: bool) -> void:
	_build_mode = enabled and _is_in_game()
	if _ghost != null:
		_ghost.visible = false
	if _toggle_button != null:
		_toggle_button.text = "بناء"
	_refresh_ui_visibility()
	if not _is_in_game():
		return
	# البناء يحتاج مؤشرًا حرًا للنقر على العالم، واللعب يعيده للكاميرا،
	# إلا إن كانت قائمة الأصدقاء مفتوحة فوق اللعبة فيبقى المؤشر حرًا.
	var main := get_tree().get_first_node_in_group("zo_main")
	var menu_open: bool = main != null and main.has_method("is_menu_open") \
		and bool(main.call("is_menu_open"))
	if _build_mode or menu_open or DisplayServer.is_touchscreen_available():
		Input.mouse_mode = Input.MOUSE_MODE_VISIBLE
	else:
		Input.mouse_mode = Input.MOUSE_MODE_CAPTURED
	if _build_mode:
		_set_builder_status("نقرة يسار لوضع مكعب، ونقرة يمين لحذفه. الاختصارات أسفل اللوحة.")


func _select_type(block_type: String) -> void:
	if block_type not in BLOCK_TYPES:
		return
	_selected_type = block_type
	_selected_color = TYPE_COLORS[block_type]
	if _color_picker != null:
		_color_picker.color = _selected_color
	for type_name in _type_buttons:
		(_type_buttons[type_name] as Button).button_pressed = type_name == block_type
	_set_builder_status("النوع المختار: %s" % TYPE_LABELS[block_type])


func _adjust_height(step: float) -> void:
	_height_offset = clampf(_height_offset + step, -5.0, 10.0)
	_set_builder_status("إزاحة الارتفاع: %.1f" % _height_offset)


# ------------------------------------------------------------- طلبات البناء

func _request_place_at_cursor(screen_position: Vector2) -> void:
	var target = _placement_position(screen_position)
	if target == null:
		_set_builder_status("وجّه المؤشر نحو الأرض أو مكعب لوضع مكعب جديد.")
		return
	var pos: Vector3 = target
	if _block_at(pos) != null:
		_set_builder_status("يوجد مكعب هنا أصلًا.")
		return
	_request_place.rpc_id(1, _selected_type, _selected_color, pos)


func _request_remove_at_cursor(screen_position: Vector2) -> void:
	var hit := _raycast(screen_position)
	if hit.is_empty():
		return
	var collider := hit.get("collider") as Node
	if collider == null or not collider.has_meta("block_id"):
		_set_builder_status("انقر على مكعب لحذفه (الأرضية لا تُحذف).")
		return
	_request_remove.rpc_id(1, int(collider.get_meta("block_id")))


## طلب وضع مكعب — ينفّذه الخادم فقط بعد التحقق، ثم يبثّه للجميع.
@rpc("any_peer", "call_local", "reliable")
func _request_place(block_type: String, color: Color, pos: Vector3) -> void:
	if not multiplayer.is_server():
		return
	var sender := _sender_id()
	if not _allow_request(sender):
		return
	if block_type not in BLOCK_TYPES or not _is_valid_position(pos):
		return
	if blocks_root.get_child_count() >= MAX_BLOCKS or _block_at(pos) != null:
		return
	# نقطة بداية/نهاية واحدة فقط: القديمة تُستبدل.
	if block_type in ["start", "finish"]:
		var old := _find_block_of_type(block_type)
		if old != null:
			_apply_remove.rpc(int(old.get_meta("block_id")))
	var block_id := _next_block_id
	_next_block_id += 1
	_apply_place.rpc(block_id, block_type, _sanitize_color(color), pos)


@rpc("any_peer", "call_local", "reliable")
func _request_remove(block_id: int) -> void:
	if not multiplayer.is_server():
		return
	if not _allow_request(_sender_id()):
		return
	if _find_block_by_id(block_id) == null:
		return
	_apply_remove.rpc(block_id)


## مسح الخريطة والتحميل من ملف: للمضيف فقط.
@rpc("any_peer", "call_local", "reliable")
func _request_clear() -> void:
	if not multiplayer.is_server() or _sender_id() != 1:
		return
	_apply_map.rpc({"version": MAP_FORMAT_VERSION, "name": "خريطة فارغة", "blocks": []})


@rpc("any_peer", "call_local", "reliable")
func _request_load_map(data: Dictionary) -> void:
	if not multiplayer.is_server() or _sender_id() != 1:
		return
	var clean := _validate_map_data(data)
	if clean.is_empty():
		return
	_apply_map.rpc(clean)


## منضم جديد يطلب الخريطة الحالية من المضيف.
@rpc("any_peer", "call_remote", "reliable")
func _request_map_sync() -> void:
	if not multiplayer.is_server():
		return
	_apply_map.rpc_id(_sender_id(), serialize_map())


# ------------------------------------------------------------ تطبيق البناء

@rpc("authority", "call_local", "reliable")
func _apply_place(block_id: int, block_type: String, color: Color, pos: Vector3) -> void:
	if _find_block_by_id(block_id) != null:
		return
	_create_block(block_id, block_type, color, pos)
	_next_block_id = maxi(_next_block_id, block_id + 1)


@rpc("authority", "call_local", "reliable")
func _apply_remove(block_id: int) -> void:
	var block := _find_block_by_id(block_id)
	if block != null:
		block.queue_free()


@rpc("authority", "call_local", "reliable")
func _apply_map(data: Dictionary) -> void:
	var clean := _validate_map_data(data)
	if clean.is_empty():
		return
	for child in blocks_root.get_children():
		child.queue_free()
	# queue_free مؤجل لنهاية الإطار؛ ننتظر إطارًا حتى لا تتداخل النسخ.
	await get_tree().process_frame
	var highest_id := 0
	for entry in clean["blocks"]:
		var block_id := int(entry["id"])
		highest_id = maxi(highest_id, block_id)
		_create_block(block_id, entry["type"], entry["color"], entry["position"])
	_next_block_id = highest_id + 1
	_set_builder_status("حُمّلت الخريطة «%s» (%d مكعبًا)." % [clean["name"], clean["blocks"].size()])


func _create_block(block_id: int, block_type: String, color: Color, pos: Vector3) -> StaticBody3D:
	var block := BLOCK_SCENE.instantiate() as StaticBody3D
	block.name = "Block_%d" % block_id
	block.position = pos
	block.set_meta("block_id", block_id)
	block.set_meta("block_type", block_type)
	block.set_meta("block_color", color)
	blocks_root.add_child(block)

	var mesh_instance := block.get_node("MeshInstance3D") as MeshInstance3D
	var material := StandardMaterial3D.new()
	material.albedo_color = color
	if block_type in ["jump", "finish"]:
		material.emission_enabled = true
		material.emission = color
		material.emission_energy_multiplier = 0.35
	mesh_instance.material_override = material

	if block_type in ["jump", "finish"]:
		_add_trigger_area(block, block_type)
	return block


## منطقة لمس فوق منصة القفز ونقطة النهاية.
func _add_trigger_area(block: StaticBody3D, block_type: String) -> void:
	var area := Area3D.new()
	area.name = "Trigger"
	var shape := CollisionShape3D.new()
	var box := BoxShape3D.new()
	box.size = Vector3(1.8, 0.5, 1.8)
	shape.shape = box
	shape.position = Vector3(0.0, 0.75, 0.0)
	area.add_child(shape)
	block.add_child(area)
	area.body_entered.connect(_on_trigger_body_entered.bind(block_type))


func _on_trigger_body_entered(body: Node3D, block_type: String) -> void:
	# اللاعب المالك فقط يحرّك شخصيته؛ النسخ المكرّرة تتحرك بالمزامنة.
	if not (body is CharacterBody3D) or not body.is_multiplayer_authority():
		return
	var player := body as CharacterBody3D
	if block_type == "jump" and player.velocity.y <= 1.0:
		player.velocity.y = JUMP_PAD_VELOCITY
	elif block_type == "finish":
		_set_builder_status("وصلت إلى نقطة النهاية! أحسنت.")


# ---------------------------------------------------------- الحفظ والتحميل

## الخريطة الحالية كقاموس جاهز للحفظ JSON أو الإرسال للمنضمين.
func serialize_map(map_name: String = "خريطة Zo") -> Dictionary:
	var entries: Array = []
	for child in blocks_root.get_children():
		if not child.has_meta("block_id"):
			continue
		var pos := (child as Node3D).position
		var color: Color = child.get_meta("block_color", TYPE_COLORS["normal"])
		entries.append({
			"id": int(child.get_meta("block_id")),
			"type": str(child.get_meta("block_type", "normal")),
			"color": [color.r, color.g, color.b],
			"position": [pos.x, pos.y, pos.z],
		})
	return {"version": MAP_FORMAT_VERSION, "name": map_name, "blocks": entries}


func save_map() -> void:
	var file := FileAccess.open(SAVE_PATH, FileAccess.WRITE)
	if file == null:
		_set_builder_status("تعذّر فتح ملف الحفظ (خطأ %d)." % FileAccess.get_open_error())
		return
	file.store_string(JSON.stringify(serialize_map(), "\t"))
	file.close()
	_set_builder_status("حُفظت الخريطة بنجاح.")


func load_map() -> void:
	if not multiplayer.is_server():
		_set_builder_status("المضيف فقط يثبّت خريطة للغرفة كلها؛ يمكنك حفظ نسختك محليًا.")
		return
	if not FileAccess.file_exists(SAVE_PATH):
		_set_builder_status("لا توجد خريطة محفوظة بعد — ابنِ ثم اضغط «حفظ».")
		return
	var file := FileAccess.open(SAVE_PATH, FileAccess.READ)
	if file == null:
		_set_builder_status("تعذّر فتح ملف الخريطة (خطأ %d)." % FileAccess.get_open_error())
		return
	var parsed: Variant = JSON.parse_string(file.get_as_text())
	file.close()
	if not (parsed is Dictionary):
		_set_builder_status("ملف الخريطة تالف أو غير صالح.")
		return
	if _validate_map_data(parsed).is_empty():
		_set_builder_status("بيانات الخريطة غير صالحة أو خارج الحدود المسموحة.")
		return
	_request_load_map.rpc_id(1, parsed)


## يتحقق من بيانات خريطة قادمة من ملف أو شبكة ويعيد نسخة نظيفة أو {}.
func _validate_map_data(data: Dictionary) -> Dictionary:
	var raw_blocks: Variant = data.get("blocks", [])
	if int(data.get("version", 0)) != MAP_FORMAT_VERSION \
			or not (raw_blocks is Array) or raw_blocks.size() > MAX_BLOCKS:
		return {}
	var clean_blocks: Array = []
	var seen_ids: Dictionary = {}
	var seen_positions: Dictionary = {}
	var seen_unique_types: Dictionary = {}
	for raw in raw_blocks:
		var entry := _validate_block_entry(raw)
		if entry.is_empty():
			return {}
		var pos: Vector3 = entry["position"]
		var position_key := "%s,%s,%s" % [pos.x, pos.y, pos.z]
		var unique_type: bool = entry["type"] in ["start", "finish"]
		if seen_ids.has(entry["id"]) or seen_positions.has(position_key) \
				or (unique_type and seen_unique_types.has(entry["type"])):
			return {}
		seen_ids[entry["id"]] = true
		seen_positions[position_key] = true
		if unique_type:
			seen_unique_types[entry["type"]] = true
		clean_blocks.append(entry)
	var map_name := str(data.get("name", "خريطة Zo")).substr(0, 48)
	return {"version": MAP_FORMAT_VERSION, "name": map_name, "blocks": clean_blocks}


## مكعب واحد من بيانات خام: قاموس نظيف أو {} عند أي قيمة غير صالحة.
func _validate_block_entry(raw: Variant) -> Dictionary:
	if not (raw is Dictionary):
		return {}
	var block_id := int(raw.get("id", 0))
	var block_type := str(raw.get("type", ""))
	if block_id <= 0 or block_type not in BLOCK_TYPES:
		return {}
	var pos = _parse_position(raw.get("position"))
	if pos == null or not _is_valid_position(pos):
		return {}
	return {
		"id": block_id,
		"type": block_type,
		"color": _parse_color(raw.get("color"), TYPE_COLORS[block_type]),
		"position": pos,
	}


func _parse_position(raw: Variant) -> Variant:
	if raw is Vector3:
		return raw
	if raw is Array and raw.size() == 3:
		var values: Array[float] = []
		for value in raw:
			if not (value is float or value is int) or not is_finite(float(value)):
				return null
			values.append(float(value))
		return Vector3(values[0], values[1], values[2])
	return null


func _parse_color(raw: Variant, fallback: Color) -> Color:
	if raw is Color:
		return _sanitize_color(raw)
	if raw is Array and raw.size() == 3:
		for value in raw:
			if not (value is float or value is int) or not is_finite(float(value)):
				return fallback
		return _sanitize_color(Color(float(raw[0]), float(raw[1]), float(raw[2])))
	return fallback


# --------------------------------------------------------------- المعاينة

func _build_ghost() -> void:
	_ghost = MeshInstance3D.new()
	var mesh := BoxMesh.new()
	mesh.size = BLOCK_SIZE
	_ghost.mesh = mesh
	_ghost_material = StandardMaterial3D.new()
	_ghost_material.transparency = BaseMaterial3D.TRANSPARENCY_ALPHA
	_ghost_material.shading_mode = BaseMaterial3D.SHADING_MODE_UNSHADED
	_ghost_material.albedo_color = Color(1, 1, 1, 0.4)
	_ghost.material_override = _ghost_material
	_ghost.visible = false
	add_child(_ghost)


func _update_ghost() -> void:
	var target = _placement_position(get_viewport().get_mouse_position())
	if target == null:
		_ghost.visible = false
		_ghost_valid = false
		return
	_ghost_position = target
	_ghost_valid = _block_at(_ghost_position) == null and not _erase_mode
	_ghost.global_position = _ghost_position
	_ghost.visible = not _erase_mode
	var preview := _selected_color
	preview.a = 0.45 if _ghost_valid else 0.2
	if not _ghost_valid:
		preview = Color(1, 0.2, 0.2, 0.35)
	_ghost_material.albedo_color = preview


## موضع المكعب التالي من نقطة شاشة، أو null إن لم يصب الشعاع شيئًا.
func _placement_position(screen_position: Vector2) -> Variant:
	var hit := _raycast(screen_position)
	if hit.is_empty():
		return null
	var hit_position: Vector3 = hit["position"]
	var hit_normal: Vector3 = hit["normal"]
	var half := BLOCK_SIZE * 0.5
	var offset := Vector3(
		absf(hit_normal.x) * half.x,
		absf(hit_normal.y) * half.y,
		absf(hit_normal.z) * half.z) * hit_normal.sign()
	var pos := hit_position + offset
	pos.x = snappedf(clampf(pos.x, -MAP_BOUND_XZ, MAP_BOUND_XZ), 1.0)
	pos.z = snappedf(clampf(pos.z, -MAP_BOUND_XZ, MAP_BOUND_XZ), 1.0)
	pos.y = snappedf(clampf(pos.y + _height_offset, MAP_MIN_Y, MAP_MAX_Y), 0.5)
	return pos


func _raycast(screen_position: Vector2) -> Dictionary:
	var camera := get_viewport().get_camera_3d()
	if camera == null:
		return {}
	var from := camera.project_ray_origin(screen_position)
	var to := from + camera.project_ray_normal(screen_position) * 200.0
	var query := PhysicsRayQueryParameters3D.create(from, to)
	var exclude: Array[RID] = []
	var local_player := _local_player()
	if local_player != null:
		exclude.append(local_player.get_rid())
	query.exclude = exclude
	return get_world_3d().direct_space_state.intersect_ray(query)


func _local_player() -> CharacterBody3D:
	var players_root := get_node_or_null("../Players")
	if players_root == null or multiplayer.multiplayer_peer == null:
		return null
	return players_root.get_node_or_null(str(multiplayer.get_unique_id())) as CharacterBody3D


# ------------------------------------------------------------------- الواجهة
## الواجهة معرّفة كاملة في Main.tscn (BuilderPanel داخل HUD، RTL وخط عربي)،
## وهنا نربط الإشارات فقط — لا بناء واجهة بالكود ولا ظهور في القائمة.

func _bind_ui() -> void:
	_panel = %BuilderPanel
	_toggle_button = %BuildToggleButton
	_color_picker = %ColorPicker
	_erase_button = %EraseButton
	_builder_status = %BuilderStatus
	_toggle_button.pressed.connect(func() -> void: _set_build_mode(not _build_mode))
	(%CloseBuilderButton as Button).pressed.connect(
		func() -> void: _set_build_mode(false))
	var group := ButtonGroup.new()
	var type_nodes := {
		"normal": %TypeNormalButton,
		"jump": %TypeJumpButton,
		"start": %TypeStartButton,
		"finish": %TypeFinishButton,
	}
	for block_type in BLOCK_TYPES:
		var button := type_nodes[block_type] as Button
		button.button_group = group
		button.button_pressed = block_type == _selected_type
		button.pressed.connect(_select_type.bind(block_type))
		_type_buttons[block_type] = button
	_color_picker.color = _selected_color
	_color_picker.color_changed.connect(
		func(color: Color) -> void: _selected_color = _sanitize_color(color))
	_erase_button.toggled.connect(func(on: bool) -> void:
		_erase_mode = on
		_set_builder_status("وضع الحذف مفعّل: انقر مكعبًا لحذفه." if on else "وضع الحذف متوقف."))
	(%SaveMapButton as Button).pressed.connect(save_map)
	(%LoadMapButton as Button).pressed.connect(load_map)
	(%ClearMapButton as Button).pressed.connect(_on_clear_pressed)
	_refresh_ui_visibility()


func _on_clear_pressed() -> void:
	if not multiplayer.is_server():
		_set_builder_status("المضيف فقط يمسح خريطة الغرفة.")
		return
	_request_clear.rpc_id(1)


func _set_builder_status(message: String) -> void:
	if _builder_status != null:
		_builder_status.text = message


# ------------------------------------------------------------------- مساعدات

func _is_in_game() -> bool:
	return _in_game


func _on_connected_to_server() -> void:
	_request_map_sync.rpc_id(1)


func _on_connection_ended() -> void:
	set_in_game(false)


func _sender_id() -> int:
	var sender := multiplayer.get_remote_sender_id()
	return 1 if sender == 0 else sender # 0 = استدعاء محلي من المضيف نفسه.


func _allow_request(peer_id: int) -> bool:
	var now := Time.get_ticks_msec()
	var last := int(_last_request_ms.get(peer_id, -BUILD_REQUEST_COOLDOWN_MS))
	if now - last < BUILD_REQUEST_COOLDOWN_MS:
		return false
	_last_request_ms[peer_id] = now
	return true


func _is_valid_position(pos: Vector3) -> bool:
	return is_finite(pos.x) and is_finite(pos.y) and is_finite(pos.z) \
		and absf(pos.x) <= MAP_BOUND_XZ and absf(pos.z) <= MAP_BOUND_XZ \
		and pos.y >= MAP_MIN_Y and pos.y <= MAP_MAX_Y


func _sanitize_color(color: Color) -> Color:
	return Color(clampf(color.r, 0.0, 1.0), clampf(color.g, 0.0, 1.0), clampf(color.b, 0.0, 1.0), 1.0)


func _tag_existing_blocks() -> void:
	# مكعبات التجربة في Main.tscn تصبح جزءًا من الخريطة القابلة للحفظ.
	for child in blocks_root.get_children():
		if child.has_meta("block_id"):
			continue
		var color: Color = TYPE_COLORS["normal"]
		var mesh_instance := child.get_node_or_null("MeshInstance3D") as MeshInstance3D
		if mesh_instance != null and mesh_instance.mesh != null:
			var material := mesh_instance.mesh.surface_get_material(0) as StandardMaterial3D
			if material != null:
				color = material.albedo_color
		child.set_meta("block_id", _next_block_id)
		child.set_meta("block_type", "normal")
		child.set_meta("block_color", color)
		_next_block_id += 1


func _block_at(pos: Vector3) -> Node:
	for child in blocks_root.get_children():
		if child.has_meta("block_id") and (child as Node3D).position.distance_squared_to(pos) < 0.01:
			return child
	return null


func _find_block_by_id(block_id: int) -> Node:
	for child in blocks_root.get_children():
		if int(child.get_meta("block_id", -1)) == block_id:
			return child
	return null


func _find_block_of_type(block_type: String) -> Node:
	for child in blocks_root.get_children():
		if str(child.get_meta("block_type", "")) == block_type:
			return child
	return null
