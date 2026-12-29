extends SceneTree
## لقطتا تحقق بصري: القائمة فوق العالم، ثم داخل اللعبة مع المحرر.

func _init() -> void:
	var main: Node = load("res://scenes/Main.tscn").instantiate()
	root.add_child(main)
	for i in range(20):
		await process_frame
	await RenderingServer.frame_post_draw
	root.get_texture().get_image().save_png("/tmp/zo-menu.png")
	(main.get_node("%PlayButton") as Button).pressed.emit()
	for i in range(20):
		await process_frame
	(main.get_node("%BuildToggleButton") as Button).pressed.emit()
	for i in range(10):
		await process_frame
	await RenderingServer.frame_post_draw
	root.get_texture().get_image().save_png("/tmp/zo-builder.png")
	print("SHOTS_SAVED")
	quit(0)
