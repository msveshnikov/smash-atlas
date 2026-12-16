extends SceneTree
## Pose test: one sheet of a player body in every pose the animator makes: idle, the
## head with cap and sunglasses, the pistol aimed ahead and up, the bazooka, the M4A1,
## the bat at rest and through a swing, walking, running, backpedalling, strafing,
## in the air. Writes screenshots/poses/<body>.png.
##   godot --path . -s tools/pose_test.gd -- [--body=female]
var model: Node3D
var body: CharacterBody3D
var camera: Camera3D
var shots: Array[Image] = []
var labels: Array[String] = []
func _initialize():
	Engine.max_fps = 30
	_go.call_deferred()
func _wait(n: int):
	for k in n: await process_frame
func _snap(label: String, eye: Vector3, at: Vector3):
	camera.look_at_from_position(eye, at)
	await _wait(2)
	var img := root.get_texture().get_image()
	img.resize(img.get_width() / 4, img.get_height() / 4)
	shots.append(img)
	labels.append(label)
func _go():
	var kind := "male"
	for a in OS.get_cmdline_user_args():
		if a.begins_with("--body="): kind = a.trim_prefix("--body=")
	var world := Node3D.new()
	root.add_child(world)
	var env := Environment.new()
	env.background_mode = Environment.BG_COLOR
	env.background_color = Color(0.75, 0.78, 0.82)
	env.ambient_light_source = Environment.AMBIENT_SOURCE_COLOR
	env.ambient_light_color = Color(0.8, 0.8, 0.85)
	var we := WorldEnvironment.new(); we.environment = env; world.add_child(we)
	var sun := DirectionalLight3D.new(); sun.rotation = Vector3(deg_to_rad(-40), deg_to_rad(140), 0); world.add_child(sun)
	body = (load("res://preview_body.gd") as Script).new() as CharacterBody3D
	world.add_child(body)
	model = (load("res://main_player.glb") as PackedScene).instantiate() as Node3D
	model.set_script(load("res://player_model_animator.gd"))
	model.transform = Transform3D(Basis(Vector3.UP, PI), Vector3.ZERO)
	body.add_child(model)
	camera = Camera3D.new(); camera.fov = 40; world.add_child(camera); camera.make_current()
	await _wait(2)
	model.call("apply_look", {"body": kind, "shirt": "black", "pants": "blue", "hat": "red", "glasses": "dark"})
	var side := Vector3(4.0, 1.1, 0.0)
	var mid := Vector3(0, 0.95, 0)
	await _wait(10)
	await _snap("idle front", Vector3(0, 1.2, -4.0), mid)
	await _snap("head", Vector3(0.4, 1.7, -0.9), Vector3(0, 1.6 if kind == "female" else 1.75, 0))
	model.call("set_weapon", "pistol")
	model.set("has_aim_point", true)
	model.set("aim_point", Vector3(0, 1.4, -20))
	model.call("raise_gun"); await _wait(8)
	await _snap("aim side", side, mid)
	model.set("aim_point", Vector3(-6, 6, -10))
	model.call("raise_gun"); await _wait(10)
	await _snap("aim up-left", Vector3(2.5, 1.5, -3.0), mid)
	model.set("aim_point", Vector3(0, 1.4, -20))
	model.call("set_weapon", "bazooka"); await _wait(12)
	await _snap("bazooka", Vector3(3.0, 1.5, -2.0), Vector3(0, 1.2, 0))
	model.call("set_weapon", "m4a1"); model.call("raise_gun"); await _wait(8)
	await _snap("m4a1", side, mid)
	model.call("set_weapon", "bat"); await _wait(10)
	await _snap("bat rest", side, mid)
	for t in [5, 6, 6]:
		if t == 5:
			Engine.time_scale = 0.15
			model.call("swing")
		await _wait(t)
		await _snap("swing", side, Vector3(0, 1.1, 0))
	Engine.time_scale = 1.0
	model.call("set_weapon", "pistol"); await _wait(20)
	body.velocity = Vector3(0, 0, -1.5)
	await _wait(20); await _snap("walk 1.5", side, mid)
	body.velocity = Vector3(0, 0, -4.5)
	await _wait(20); await _snap("run 4.5", side, mid)
	body.velocity = Vector3(0, 0, 4.5)
	await _wait(20); await _snap("back 4.5", side, mid)
	body.velocity = Vector3(4.5, 0, 0)
	await _wait(20); await _snap("strafe", Vector3(0, 1.2, -4.0), mid)
	body.velocity = Vector3(0, 0, -7.5)
	body.set_script(null) # stops net_grounded: is_on_floor false -> airborne
	await _wait(8); await _snap("air", side, mid)
	var w := shots[0].get_width(); var h := shots[0].get_height()
	var cols := 6
	var rows := (shots.size() + cols - 1) / cols
	var out := Image.create(w * cols, h * rows, false, shots[0].get_format())
	for i in shots.size():
		out.blit_rect(shots[i], Rect2i(0, 0, w, h), Vector2i((i % cols) * w, (i / cols) * h))
	DirAccess.make_dir_recursive_absolute(ProjectSettings.globalize_path("res://screenshots/poses"))
	out.save_png(ProjectSettings.globalize_path("res://screenshots/poses/%s.png" % kind))
	print("saved ", kind, " ", labels)
	quit()
