extends Node3D
## Main.gd — منصة Zo (Godot 4)
##
## حالات الواجهة:
## - القائمة: PanelMenu فقط ظاهرة فوق عالم 3D حي تراه PreviewCamera،
##   وHUD وBuilderPanel مخفيتان تمامًا، ولا لاعب مولّد بعد.
## - داخل اللعبة: HUD ظاهرة، PanelMenu مخفية، والكاميرا تنتقل إلى
##   Player/CameraPivot/SpringArm3D/Camera3D للاعب المحلي.
## الدخول للعبة يكون بـ«العب الآن» (فردي) أو نجاح الاستضافة أو نجاح
## الانضمام فعليًا (connected_to_server) — لا قبل ذلك.

const PORT: int = 24565
const MAX_PLAYERS: int = 16
const DEFAULT_IP: String = "127.0.0.1"
const MAX_NAME_LENGTH: int = 16
const TOTAL_COINS: int = 12

@export var player_scene: PackedScene = preload("res://scenes/Player.tscn")

var _local_player_name: String = "بطل Zo"
var _player_names: Dictionary = {}
var _solo: bool = true
var _in_game: bool = false
var _menu_open: bool = true
var _coins_collected: int = 0
var _coin_nodes: Array[Node3D] = []
var _won: bool = false

@onready var players_root: Node3D = $Players
@onready var spawner: MultiplayerSpawner = $MultiplayerSpawner
@onready var preview_camera: Camera3D = %PreviewCamera
@onready var builder_manager: Node3D = $BuilderManager
@onready var panel_menu: Control = %PanelMenu
@onready var hud: Control = %HUD
@onready var builder_panel: Control = %BuilderPanel
@onready var name_edit: LineEdit = %NameEdit
@onready var ip_edit: LineEdit = %IpEdit
@onready var play_button: Button = %PlayButton
@onready var host_button: Button = %HostButton
@onready var join_button: Button = %JoinButton
@onready var close_menu_button: Button = %CloseMenuButton
@onready var menu_status_label: Label = %MenuStatusLabel
@onready var disconnect_button: Button = %DisconnectButton
@onready var status_label: Label = %StatusLabel
@onready var friends_button: Button = %FriendsButton
@onready var coin_label: Label = %CoinLabel
@onready var goal_label: Label = %GoalLabel


func _ready() -> void:
	add_to_group("zo_main")
	spawner.spawn_function = _spawn_player
	play_button.pressed.connect(_on_play_pressed)
	host_button.pressed.connect(_on_host_pressed)
	join_button.pressed.connect(_on_join_pressed)
	close_menu_button.pressed.connect(_close_menu_overlay)
	disconnect_button.pressed.connect(_on_disconnect_pressed)
	friends_button.pressed.connect(_open_menu_overlay)
	multiplayer.peer_disconnected.connect(_on_peer_disconnected)
	multiplayer.connected_to_server.connect(_on_connected_to_server)
	multiplayer.connection_failed.connect(_on_connection_failed)
	multiplayer.server_disconnected.connect(_on_server_disconnected)
	_build_course()
	_build_decor()
	_build_coins()
	# حالة البداية الصريحة: القائمة فقط فوق العالم الحي.
	_show_main_menu("اختر: العب الآن، أو استضف غرفة، أو انضم لغرفة صديق.")


func _process(delta: float) -> void:
	for coin in _coin_nodes:
		if is_instance_valid(coin) and coin.visible:
			coin.rotate_y(delta * 3.0)
	# دوران بطيء لكاميرا المعاينة حتى يبدو العالم حيًا خلف القائمة.
	if not _in_game and preview_camera.current:
		var orbit := Basis(Vector3.UP, delta * 0.05)
		preview_camera.global_position = orbit * preview_camera.global_position
		preview_camera.look_at(Vector3(0.0, 1.0, -6.0), Vector3.UP)


# ------------------------------------------------------- حالات الواجهة

## القائمة الرئيسية: PanelMenu فقط، بلا HUD وبلا محرر، وكاميرا المعاينة فعّالة.
func _show_main_menu(message: String = "") -> void:
	_in_game = false
	_menu_open = true
	panel_menu.visible = true
	hud.visible = false
	builder_panel.visible = false
	close_menu_button.visible = false
	disconnect_button.visible = false
	play_button.disabled = false
	host_button.disabled = false
	join_button.disabled = false
	if builder_manager.has_method("set_in_game"):
		builder_manager.call("set_in_game", false)
	preview_camera.current = true
	Input.mouse_mode = Input.MOUSE_MODE_VISIBLE
	if not message.is_empty():
		menu_status_label.text = message


## دخول اللعبة فعليًا: HUD ظاهرة والقائمة مخفية والكاميرا للاعب المحلي.
func _enter_game(message: String) -> void:
	_in_game = true
	_menu_open = false
	panel_menu.visible = false
	hud.visible = true
	builder_panel.visible = false
	if builder_manager.has_method("set_in_game"):
		builder_manager.call("set_in_game", true)
	preview_camera.current = false
	_activate_local_camera()
	_set_status(message)


func _activate_local_camera() -> void:
	# قد يصل اللاعب المحلي بعد إطار (عند الانضمام عبر الشبكة).
	for attempt in range(30):
		var local_id := multiplayer.get_unique_id()
		var player := players_root.get_node_or_null(str(local_id))
		if player != null:
			var camera := player.get_node_or_null(
				"CameraPivot/SpringArm3D/Camera3D") as Camera3D
			if camera != null:
				camera.current = true
				return
		await get_tree().process_frame


## فتح القائمة فوق اللعبة الجارية (زر الأصدقاء) دون مغادرتها.
func _open_menu_overlay() -> void:
	if not _in_game:
		return
	_menu_open = true
	panel_menu.visible = true
	close_menu_button.visible = true
	Input.mouse_mode = Input.MOUSE_MODE_VISIBLE


func _close_menu_overlay() -> void:
	if not _in_game:
		return
	_menu_open = false
	panel_menu.visible = false
	if DisplayServer.is_touchscreen_available() == false:
		Input.mouse_mode = Input.MOUSE_MODE_CAPTURED


func is_menu_open() -> bool:
	return _menu_open


func is_in_game() -> bool:
	return _in_game


# ------------------------------------------------------------- اللعب الفردي

func _on_play_pressed() -> void:
	if _in_game and _solo:
		_close_menu_overlay()
		return
	_local_player_name = _sanitize_name(name_edit.text)
	_start_solo()


func _start_solo() -> void:
	_solo = true
	if multiplayer.multiplayer_peer != null \
			and not (multiplayer.multiplayer_peer is OfflineMultiplayerPeer):
		multiplayer.multiplayer_peer.close()
	multiplayer.multiplayer_peer = OfflineMultiplayerPeer.new()
	_clear_players()
	_player_names = {1: _local_player_name}
	var player := _spawn_player({"peer_id": 1, "player_name": _local_player_name})
	players_root.add_child(player)
	disconnect_button.visible = false
	_enter_game("العب الآن! عصا يسار للحركة — اسحب يمينًا للكاميرا — زر قفز أسفل اليمين.")


func _clear_players() -> void:
	for child in players_root.get_children():
		child.queue_free()
	# queue_free مؤجل؛ نزيل فورًا حتى لا يتصادم اسم «1» مع اللاعب الجديد.
	for child in players_root.get_children():
		players_root.remove_child(child)


# ------------------------------------------------------------------- العالم

## مسار قفز (Obby) حقيقي: بداية زرقاء، منصات ملونة، قفز عالٍ، نهاية ذهبية.
func _build_course() -> void:
	var builder := get_node_or_null("BuilderManager")
	if builder == null or not builder.has_method("_create_block"):
		return
	var course: Array = [
		["start", Color(0.2, 0.55, 1.0), Vector3(0, 0.5, 8)],
		["normal", Color(0.35, 0.8, 0.4), Vector3(0, 0.5, 4)],
		["normal", Color(0.95, 0.6, 0.2), Vector3(3, 1.5, 0)],
		["normal", Color(0.6, 0.4, 0.95), Vector3(0, 2.5, -4)],
		["normal", Color(0.2, 0.8, 0.85), Vector3(-4, 3.5, -8)],
		["jump", Color(0.95, 0.55, 0.15), Vector3(-4, 0.5, -13)],
		["normal", Color(0.9, 0.35, 0.55), Vector3(-4, 5.5, -18)],
		["normal", Color(0.35, 0.8, 0.4), Vector3(0, 6.5, -22)],
		["normal", Color(0.95, 0.6, 0.2), Vector3(5, 7.5, -25)],
		["finish", Color(1.0, 0.85, 0.2), Vector3(5, 8.5, -29)],
	]
	var next_id := 100
	for entry in course:
		builder.call("_create_block", next_id, entry[0], entry[1], entry[2])
		next_id += 1
	builder.set("_next_block_id", next_id)


func _mat(color: Color) -> StandardMaterial3D:
	var material := StandardMaterial3D.new()
	material.albedo_color = color
	return material


func _box(parent: Node3D, size: Vector3, pos: Vector3, color: Color) -> MeshInstance3D:
	var mesh_instance := MeshInstance3D.new()
	var mesh := BoxMesh.new()
	mesh.size = size
	mesh.material = _mat(color)
	mesh_instance.mesh = mesh
	mesh_instance.position = pos
	parent.add_child(mesh_instance)
	return mesh_instance


func _build_decor() -> void:
	var decor := Node3D.new()
	decor.name = "Decor"
	add_child(decor)
	# أشجار
	var tree_positions := [
		Vector3(-10, 0, 10), Vector3(11, 0, 9), Vector3(-14, 0, -2),
		Vector3(14, 0, -6), Vector3(-12, 0, -16), Vector3(12, 0, -18),
		Vector3(-18, 0, 6), Vector3(18, 0, 2), Vector3(9, 0, -27),
		Vector3(-9, 0, -26), Vector3(20, 0, -14), Vector3(-20, 0, -10),
	]
	for pos in tree_positions:
		_box(decor, Vector3(0.6, 2.2, 0.6), pos + Vector3(0, 1.1, 0), Color(0.45, 0.3, 0.15))
		var leaves := MeshInstance3D.new()
		var sphere := SphereMesh.new()
		sphere.radius = 1.7
		sphere.height = 3.0
		sphere.material = _mat(Color(0.15, 0.6, 0.25))
		leaves.mesh = sphere
		leaves.position = pos + Vector3(0, 3.6, 0)
		decor.add_child(leaves)
	# بيوت ملونة
	for house in [
		[Vector3(-16, 0, 14), Color(0.95, 0.85, 0.6), Color(0.85, 0.3, 0.25)],
		[Vector3(16, 0, 14), Color(0.75, 0.85, 0.95), Color(0.25, 0.4, 0.85)],
		[Vector3(-22, 0, -20), Color(0.95, 0.75, 0.8), Color(0.6, 0.3, 0.7)],
	]:
		var base: Vector3 = house[0]
		_box(decor, Vector3(5, 3.4, 5), base + Vector3(0, 1.7, 0), house[1])
		var roof := _box(decor, Vector3(5.8, 0.5, 5.8), base + Vector3(0, 3.9, 0), house[2])
		roof.rotation.z = 0.0
		_box(decor, Vector3(1.2, 2.2, 0.2), base + Vector3(0, 1.1, 2.6), Color(0.4, 0.25, 0.12))
	# غيوم
	for cloud_pos in [Vector3(-15, 18, -20), Vector3(10, 21, -30), Vector3(0, 19, 15), Vector3(22, 17, -5)]:
		var cloud := MeshInstance3D.new()
		var sphere := SphereMesh.new()
		sphere.radius = 3.2
		sphere.height = 2.2
		var cloud_mat := _mat(Color(1, 1, 1))
		cloud_mat.shading_mode = BaseMaterial3D.SHADING_MODE_UNSHADED
		sphere.material = cloud_mat
		cloud.mesh = sphere
		cloud.position = cloud_pos
		decor.add_child(cloud)
	# أعلام ملونة حول البداية
	for i in range(6):
		var angle := float(i) / 6.0 * TAU
		var pos := Vector3(cos(angle) * 7.0, 0, 8.0 + sin(angle) * 7.0)
		_box(decor, Vector3(0.15, 3.0, 0.15), pos + Vector3(0, 1.5, 0), Color(0.9, 0.9, 0.9))
		_box(decor, Vector3(1.1, 0.7, 0.08), pos + Vector3(0.55, 2.6, 0),
			Color.from_hsv(float(i) / 6.0, 0.85, 0.95))


func _build_coins() -> void:
	var coin_positions := [
		Vector3(2, 1.2, 8), Vector3(-2, 1.2, 6), Vector3(0, 1.7, 4),
		Vector3(3, 2.7, 0), Vector3(0, 3.7, -4), Vector3(-4, 4.7, -8),
		Vector3(-4, 2.0, -13), Vector3(-4, 6.7, -18), Vector3(0, 7.7, -22),
		Vector3(5, 8.7, -25), Vector3(7, 1.2, 2), Vector3(-7, 1.2, -2),
	]
	for pos in coin_positions:
		var area := Area3D.new()
		area.position = pos
		var shape := CollisionShape3D.new()
		var sphere := SphereShape3D.new()
		sphere.radius = 0.9
		shape.shape = sphere
		area.add_child(shape)
		var mesh_instance := MeshInstance3D.new()
		var cylinder := CylinderMesh.new()
		cylinder.top_radius = 0.45
		cylinder.bottom_radius = 0.45
		cylinder.height = 0.12
		var gold := _mat(Color(1.0, 0.8, 0.15))
		gold.emission_enabled = true
		gold.emission = Color(1.0, 0.75, 0.1)
		gold.emission_energy_multiplier = 0.6
		cylinder.material = gold
		mesh_instance.mesh = cylinder
		mesh_instance.rotation.x = PI / 2.0
		area.add_child(mesh_instance)
		add_child(area)
		_coin_nodes.append(area)
		area.body_entered.connect(_on_coin_body_entered.bind(area))
	_update_coin_label()


func _on_coin_body_entered(body: Node3D, coin: Area3D) -> void:
	if not coin.visible:
		return
	if not (body is CharacterBody3D) or not body.is_multiplayer_authority():
		return
	coin.visible = false
	_coins_collected += 1
	_update_coin_label()
	if _coins_collected >= TOTAL_COINS and not _won:
		_won = true
		goal_label.text = "جمعت كل العملات! أنت بطل Zo!"
		_set_status("مبروك! جمعت العملات الـ12 كلها.")
	else:
		_set_status("عملة! باقي %d" % (TOTAL_COINS - _coins_collected))


func _update_coin_label() -> void:
	coin_label.text = "%d / %d" % [_coins_collected, TOTAL_COINS]


# ---------------------------------------------------------------- الأصدقاء

func _on_host_pressed() -> void:
	_local_player_name = _sanitize_name(name_edit.text)
	var peer := ENetMultiplayerPeer.new()
	var error := peer.create_server(PORT, MAX_PLAYERS)
	if error != OK:
		menu_status_label.text = "تعذّرت الاستضافة (خطأ %d)." % error
		return
	_solo = false
	multiplayer.multiplayer_peer = peer
	_clear_players()
	_player_names = {1: _local_player_name}
	_add_player(1)
	disconnect_button.visible = true
	_enter_game("أنت المضيف — شارك عنوان جهازك مع أصدقائك على نفس الشبكة.")


func _on_join_pressed() -> void:
	_local_player_name = _sanitize_name(name_edit.text)
	var ip := ip_edit.text.strip_edges()
	if ip.is_empty():
		ip = DEFAULT_IP
	var peer := ENetMultiplayerPeer.new()
	var error := peer.create_client(ip, PORT)
	if error != OK:
		menu_status_label.text = "تعذّر بدء الاتصال (خطأ %d)." % error
		return
	_solo = false
	multiplayer.multiplayer_peer = peer
	_clear_players()
	# نبقى في القائمة حتى ينجح الاتصال فعليًا؛ HUD والمحرر لا يظهران قبل ذلك.
	menu_status_label.text = "جارٍ الاتصال بالمضيف..."
	play_button.disabled = true
	host_button.disabled = true
	join_button.disabled = true


func _on_disconnect_pressed() -> void:
	_leave_to_menu("غادرت الغرفة. اختر كيف تلعب من جديد.")


func _on_connected_to_server() -> void:
	_register_player.rpc_id(1, _local_player_name)
	disconnect_button.visible = true
	_enter_game("متصل بالغرفة! العب مع أصدقائك.")


func _on_connection_failed() -> void:
	_leave_to_menu("فشل الاتصال — تأكد من عنوان المضيف وأنه بدأ الاستضافة.")


func _on_server_disconnected() -> void:
	_leave_to_menu("انقطع الاتصال بالمضيف.")


## العودة للقائمة الرئيسية فوق العالم الحي، بلا HUD وبلا محرر.
func _leave_to_menu(message: String) -> void:
	if multiplayer.multiplayer_peer != null \
			and not (multiplayer.multiplayer_peer is OfflineMultiplayerPeer):
		multiplayer.multiplayer_peer.close()
	multiplayer.multiplayer_peer = OfflineMultiplayerPeer.new()
	_solo = true
	_clear_players()
	_player_names = {}
	_show_main_menu(message)


func _on_peer_disconnected(peer_id: int) -> void:
	_player_names.erase(peer_id)
	if _solo or not multiplayer.is_server():
		return
	var player := players_root.get_node_or_null(str(peer_id))
	if player != null:
		player.queue_free()


@rpc("any_peer", "call_remote", "reliable")
func _register_player(requested_name: String) -> void:
	if not multiplayer.is_server():
		return
	var peer_id := multiplayer.get_remote_sender_id()
	_player_names[peer_id] = _sanitize_name(requested_name)
	_add_player(peer_id)


func _add_player(peer_id: int) -> void:
	if not multiplayer.is_server():
		return
	if players_root.has_node(str(peer_id)):
		return
	spawner.spawn({
		"peer_id": peer_id,
		"player_name": str(_player_names.get(peer_id, "لاعب %d" % peer_id)),
	})


func _spawn_player(data: Dictionary) -> Node:
	var peer_id := int(data.get("peer_id", 1))
	var player := player_scene.instantiate() as Node3D
	player.name = str(peer_id)
	player.set("player_name", str(data.get("player_name", "لاعب")))
	player.set_multiplayer_authority(peer_id)
	var slot := players_root.get_child_count()
	var base := Vector3(0.0, 1.6, 8.0)
	var builder := get_node_or_null("BuilderManager")
	if builder != null and builder.has_method("get_respawn_position"):
		base = builder.get_respawn_position(base)
	player.position = base + Vector3(float(slot % 4) * 2.0, 0.0, float(slot / 4) * 2.0)
	return player


func _set_status(message: String) -> void:
	status_label.text = message


func _sanitize_name(raw: String) -> String:
	var cleaned := raw.strip_edges().substr(0, MAX_NAME_LENGTH)
	if cleaned.is_empty():
		cleaned = "بطل Zo"
	return cleaned
