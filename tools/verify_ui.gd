extends SceneTree
## فحص آلي لحالات الواجهة الأربع — يُشغَّل بـ godot --headless -s tools/verify_ui.gd

func _init() -> void:
	var scene: PackedScene = load("res://scenes/Main.tscn")
	assert(scene != null, "Main.tscn failed to load")
	var main: Node = scene.instantiate()
	root.add_child(main)
	await process_frame
	await process_frame

	var panel_menu: Control = main.get_node("%PanelMenu")
	var hud: Control = main.get_node("%HUD")
	var builder_panel: Control = main.get_node("%BuilderPanel")
	var build_toggle: Button = main.get_node("%BuildToggleButton")
	var preview: Camera3D = main.get_node("%PreviewCamera")
	var players: Node = main.get_node("Players")

	# 1) البداية: قائمة فقط فوق عالم حي، بلا HUD/محرر/لاعب، كاميرا معاينة فعّالة.
	assert(panel_menu.visible, "PanelMenu must be visible at start")
	assert(not hud.visible, "HUD must be hidden at start")
	assert(not builder_panel.visible, "BuilderPanel must be hidden at start")
	assert(not build_toggle.is_visible_in_tree(), "Build button must be hidden at start")
	assert(preview.current, "PreviewCamera must be current at start")
	assert(root.get_camera_3d() == preview, "Viewport camera must be PreviewCamera")
	assert(players.get_child_count() == 0, "No player before entering game")
	assert(main.get_node("WorldEnvironment") != null, "WorldEnvironment missing")
	assert(main.get_node("Sun") != null, "DirectionalLight missing")
	assert(panel_menu.layout_direction == Control.LAYOUT_DIRECTION_RTL, "PanelMenu not RTL")
	print("CHECK1 menu-over-live-world OK")

	# 2) العب الآن: HUD تظهر، القائمة تختفي، الكاميرا للاعب، المحرر ما زال مخفيًا.
	(main.get_node("%PlayButton") as Button).pressed.emit()
	await process_frame
	await process_frame
	assert(not panel_menu.visible, "PanelMenu must hide in game")
	assert(hud.visible, "HUD must show in game")
	assert(not builder_panel.visible, "BuilderPanel hidden until build mode")
	assert(build_toggle.is_visible_in_tree(), "Build button visible in game")
	assert(players.get_child_count() == 1, "Solo player must spawn")
	var player: Node = players.get_child(0)
	var player_cam: Camera3D = player.get_node("CameraPivot/SpringArm3D/Camera3D")
	assert(player_cam.current, "Player camera must be current in game")
	assert(not preview.current, "PreviewCamera must release in game")
	print("CHECK2 enter-game camera transfer OK")

	# 3) زر بناء يفتح المحرر، وإغلاقه يعيد زر البناء.
	build_toggle.pressed.emit()
	await process_frame
	assert(builder_panel.visible, "BuilderPanel must open in build mode")
	(main.get_node("%CloseBuilderButton") as Button).pressed.emit()
	await process_frame
	assert(not builder_panel.visible, "BuilderPanel must close")
	print("CHECK3 builder toggle OK")

	# 4) الأصدقاء يفتح القائمة فوق اللعبة، والإغلاق يعود للعب.
	(main.get_node("%FriendsButton") as Button).pressed.emit()
	await process_frame
	assert(panel_menu.visible and hud.visible, "Menu overlay over game")
	(main.get_node("%CloseMenuButton") as Button).pressed.emit()
	await process_frame
	assert(not panel_menu.visible and hud.visible, "Back to game after overlay")
	print("CHECK4 friends overlay OK")

	# 5) الاستضافة تدخل اللعبة والمغادرة تعيد القائمة وكاميرا المعاينة.
	(main.get_node("%FriendsButton") as Button).pressed.emit()
	await process_frame
	(main.get_node("%HostButton") as Button).pressed.emit()
	await process_frame
	await process_frame
	assert(hud.visible and not panel_menu.visible, "Host enters game")
	assert((main.get_node("%DisconnectButton") as Button).visible, "Disconnect visible as host")
	(main.get_node("%DisconnectButton") as Button).pressed.emit()
	await process_frame
	await process_frame
	assert(panel_menu.visible, "Menu back after leaving")
	assert(not hud.visible, "HUD hidden after leaving")
	assert(not builder_panel.visible, "Builder hidden after leaving")
	assert(preview.current, "PreviewCamera current again after leaving")
	assert(players.get_child_count() == 0, "Players cleared after leaving")
	print("CHECK5 host/leave cycle OK")

	print("ALL_UI_CHECKS_PASSED")
	quit(0)
