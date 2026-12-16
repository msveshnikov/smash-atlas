extends Node3D
## The player's body: Max (main_player.glb, this node's own scene) or Alice
## (female_player.glb, loaded the first time she is picked). Both are skinned models
## made, rigged and animated with Tripo AI and finished by
## blender/scripts/finish_tripo_player.py (blender/tripo/*.json are its measurements).
##
## An AnimationTree plays their clips from the parent CharacterBody3D's velocity:
## idle, then walk, run, jog and sprint blended by speed, kept in step and played at
## the speed the feet need (backwards when backpedalling); the jump pose in the air.
## On top, arm_pose_modifier.gd straightens the right arm to aim the pistol, M4A1 or
## bazooka and to swing the bat; the weapon is put in the hand once the pose is done.

const SKIN_SHADER: Shader = preload("res://player_skin.gdshader")
const ARM_POSE = preload("res://arm_pose_modifier.gd")
const PISTOL_SCENE: PackedScene = preload("res://pistol_model.tscn")
const M4A1_SCENE: PackedScene = preload("res://assets/weapons/m4a1.glb")
const FEMALE_MODEL := "res://female_player.glb"
const MAX_TURN := deg_to_rad(50.0)

## Per body (mesh space: feet at y = 0, front +Z, right hand on -X): where the shop's
## T-shirt and jeans colours start (player_skin.gdshader), and the gait clips:
## [clip, natural speed m/s, metres per stride cycle, cycles in the clip, where in the
## clip (s) the left foot leads]. Measured by finish_tripo_player.py.
const BODIES := {
	"male": {"waist": 0.9504, "neck": 1.6003, "gaits": [
		["walk", 1.133, 1.3221, 2, 0.8333], ["run", 4.099, 2.5616, 2, 0.2083],
		["jog", 5.561, 3.012, 4, 0.0], ["sprint", 8.026, 4.2356, 3, 0.0]]},
	"female": {"waist": 0.954, "neck": 1.4337, "gaits": [
		["walk", 1.18, 1.3769, 2, 0.8333], ["run", 4.268, 2.6677, 2, 0.2083],
		["jog", 5.791, 3.1367, 4, 0.0], ["sprint", 8.358, 4.4109, 3, 0.0]]},
}
## Where the cap and the sunglasses sit on each body (mesh space, rest pose): eye
## height, the front of the face and the back of the head, the head's half width, its
## top; then how far before `front` the lenses sit, their radius (share of the half
## width), how far the brow is behind `front`, how far the cap rises over `top` and
## stands off the sides of the head (over the hair).
const HEADS := {
	"male": {"eyes": 1.751, "front": 0.112, "half_width": 0.099, "top": 1.89, "back": -0.097,
		"lens_z": 0.03, "lens": 0.38, "brow": -0.025, "crown": 0.075, "pad": 0.028},
	"female": {"eyes": 1.588, "front": 0.112, "half_width": 0.084, "top": 1.735, "back": -0.12,
		"lens_z": 0.006, "lens": 0.36, "brow": -0.006, "crown": 0.03, "pad": 0.03},
}
const REST_PITCH := -0.22
const REST_GUN_DOWN := deg_to_rad(62.0) # barrel angle below horizontal while lowered
const MAX_AIM_PITCH := deg_to_rad(70.0)
const PISTOL_SCALE := 0.5
const PISTOL_GRIP := Vector3(0.11, -0.08, 0.0) # where the palm closes on pistol_model.tscn
const PISTOL_MUZZLE := Vector3(-0.33, 0.1, 0.0)
const PALM := 0.08 # from the wrist (the hand bone) to the middle of the fist
const FLASH_TIME := 0.05
const RECOIL_KICK := 0.32 # radians the barrel flips up per shot
const RAISE_SPEED := 11.0 # up in ~0.09 s
const LOWER_SPEED := 3.0
const RAISED_HOLD := 0.9 # seconds the arm stays up after the last shot
const SWING_TIME := 0.55
const BAT_TILT := -1.1 # bat angle forward of the forearm line
const BAT_LENGTH := 0.84
## The bazooka tube: length behind and ahead of the shoulder, radius.
const TUBE_BACK := 0.5
const TUBE_FRONT := 0.72
const TUBE_RADIUS := 0.075
## Where the right wrist goes, in the tube's frame: behind the front grip.
const BAZOOKA_WRIST := Vector3(0.0, -0.16, -0.22)

## World point the gun aims at while raised; set every frame by the owner (camera ray for the
## local player, the shot direction for remote ones). Straight ahead when never set.
var aim_point := Vector3.ZERO
var has_aim_point := false

var _body: CharacterBody3D
## The body in use: {"root", "nodes", "skeleton", "tree", "arm", "material", "head",
## "upper", "fore", "hand", "gaits"}; _rigs holds both once loaded.
var _rig := {}
var _rigs := {}
var _material: ShaderMaterial
var _body_kind := "male"
var _speed := 0.0
var _move_amount := 0.0
var _air_amount := 0.0
var _air_time := 0.0
var _yaw := 0.0
var _base_yaw := 0.0
var _aim_amount := 0.0
var _raise_hold := 0.0
var _swing_t := -1.0 # 0..1 while swinging the bat
var _gun_hand: Node3D
var _muzzle: Marker3D
var _pistol: Node3D
var _m4a1: Node3D
var _m4a1_muzzle: Node3D
var _bat: Node3D
var _bazooka: Node3D
var _bazooka_muzzle: Marker3D
var _warhead: Node3D
var _weapon := "pistol"
var _flash: Node3D
var _flash_light: OmniLight3D
var _flash_time := 0.0
var _recoil := 0.0
var _tint := Color.WHITE
var _accessories: Array[Node3D] = []


func _ready() -> void:
	_body = get_parent() as CharacterBody3D
	if _body == null:
		push_error("Player model animator must be a child of a CharacterBody3D.")
		return
	_base_yaw = rotation.y
	var own: Array[Node] = []
	for child in get_children():
		own.append(child)
	var rig := _make_rig(self, own, "male")
	if rig.is_empty():
		push_error("Player model animator could not find the player's skeleton.")
		return
	_rigs["male"] = rig
	_use_rig("male")
	_build_gun()


## Material, animation tree, arm modifier and head mount for one body. `root` is the
## glb scene's root (the tracks are relative to it), `nodes` what to hide with it.
func _make_rig(root: Node3D, nodes: Array[Node], kind: String) -> Dictionary:
	var skeletons := root.find_children("*", "Skeleton3D", true, false)
	var players := root.find_children("*", "AnimationPlayer", true, false)
	if skeletons.is_empty() or players.is_empty():
		return {}
	var skeleton := skeletons[0] as Skeleton3D
	var player := players[0] as AnimationPlayer
	var body: Dictionary = BODIES[kind]

	var material := ShaderMaterial.new()
	material.shader = SKIN_SHADER
	material.set_shader_parameter("waist_height", body["waist"])
	material.set_shader_parameter("neck_height", body["neck"])
	var base_color := Color.WHITE
	for found in skeleton.find_children("*", "MeshInstance3D", true, false):
		var mesh := found as MeshInstance3D
		var source := mesh.get_active_material(0) as BaseMaterial3D
		if source != null:
			material.set_shader_parameter("albedo_texture", source.albedo_texture)
			base_color = source.albedo_color
		mesh.material_override = material
	material.set_meta("base_color", base_color)
	material.set_shader_parameter("albedo_color", base_color * _tint)

	var tree := AnimationTree.new()
	tree.name = "BodyAnimation"
	tree.tree_root = _build_tree(body["gaits"])
	root.add_child(tree)
	tree.anim_player = tree.get_path_to(player)

	var arm := ARM_POSE.new()
	arm.name = "ArmPose"
	skeleton.add_child(arm)
	arm.setup(skeleton)
	arm.influence = 0.0
	skeleton.skeleton_updated.connect(_on_skeleton_updated.bind(kind))

	# Head mount: children are placed in the body's mesh space as it stands in the
	# rest pose and then ride along with the head bone.
	var head_bone := ARM_POSE.find_bone(skeleton, "Head")
	var mount := BoneAttachment3D.new()
	mount.name = "HeadMount"
	skeleton.add_child(mount)
	mount.bone_idx = head_bone
	var head := Node3D.new()
	head.name = "Headwear"
	var mesh_to_skeleton := skeleton.global_transform.affine_inverse() * global_transform
	head.transform = skeleton.get_bone_global_rest(head_bone).affine_inverse() * mesh_to_skeleton
	mount.add_child(head)

	return {
		"root": root, "nodes": nodes, "skeleton": skeleton, "tree": tree, "arm": arm,
		"material": material, "head": head, "gaits": body["gaits"],
		"upper": ARM_POSE.find_bone(skeleton, "RightArm"),
		"fore": ARM_POSE.find_bone(skeleton, "RightForeArm"),
		"hand": ARM_POSE.find_bone(skeleton, "RightHand"),
	}


## idle <-> gaits (blended by speed, in step, time-scaled) <-> the jump pose.
func _build_tree(gaits: Array) -> AnimationNodeBlendTree:
	var graph := AnimationNodeBlendTree.new()
	var idle := AnimationNodeAnimation.new()
	idle.animation = &"idle"
	idle.use_custom_timeline = true
	idle.timeline_length = 15.333
	idle.loop_mode = Animation.LOOP_LINEAR
	graph.add_node(&"idle", idle)

	# Each gait clip holds whole stride cycles; stretched so one cycle takes one second
	# and started where the left foot leads, every clip is at the same point of its
	# stride at the same time, so they blend without the feet fighting.
	var space := AnimationNodeBlendSpace1D.new()
	space.sync = true
	space.min_space = float(gaits[0][1])
	space.max_space = float(gaits[gaits.size() - 1][1])
	for gait in gaits:
		var clip := AnimationNodeAnimation.new()
		clip.animation = StringName(gait[0])
		clip.use_custom_timeline = true
		clip.timeline_length = float(gait[3])
		clip.stretch_time_scale = true
		clip.loop_mode = Animation.LOOP_LINEAR
		var length := float(BODY_CLIP_LENGTHS.get(gait[0], 1.0))
		clip.start_offset = float(gait[4]) / length * float(gait[3]) # timeline seconds
		space.add_blend_point(clip, float(gait[1]), -1, StringName(gait[0]))
	graph.add_node(&"gait", space)
	graph.add_node(&"cadence", AnimationNodeTimeScale.new())
	graph.connect_node(&"cadence", 0, &"gait")
	graph.add_node(&"move", AnimationNodeBlend2.new())
	graph.connect_node(&"move", 0, &"idle")
	graph.connect_node(&"move", 1, &"cadence")

	var jump := AnimationNodeAnimation.new()
	jump.animation = &"air"
	graph.add_node(&"air_clip", jump)
	graph.add_node(&"air_seek", AnimationNodeTimeSeek.new())
	graph.connect_node(&"air_seek", 0, &"air_clip")
	graph.add_node(&"air", AnimationNodeBlend2.new())
	graph.connect_node(&"air", 0, &"move")
	graph.connect_node(&"air", 1, &"air_seek")
	graph.connect_node(&"output", 0, &"air")
	return graph


## Clip lengths (s) as exported; the same for both bodies (Tripo's motions).
const BODY_CLIP_LENGTHS := {"walk": 2.3333, "run": 1.25, "jog": 2.1667, "sprint": 1.5833}


func _use_rig(kind: String) -> void:
	for other in _rigs:
		var rig: Dictionary = _rigs[other]
		var on: bool = other == kind
		for node in rig["nodes"]:
			if node is Node3D:
				(node as Node3D).visible = on
		(rig["tree"] as AnimationTree).active = on
		(rig["arm"] as SkeletonModifier3D).active = on
	_rig = _rigs[kind]
	_body_kind = kind
	_material = _rig["material"]


## Gun hand -> pistol (barrel along the hand's -Z, palm on the grip) -> muzzle.
func _build_gun() -> void:
	_gun_hand = Node3D.new()
	_gun_hand.name = "GunHand"
	_gun_hand.top_level = true
	add_child(_gun_hand)
	var pistol := PISTOL_SCENE.instantiate() as Node3D
	pistol.name = "HeldPistol"
	pistol.scale = Vector3.ONE * PISTOL_SCALE
	pistol.rotation.y = -PI / 2.0 # model barrel points -X; turn it to -Z
	pistol.position = -(pistol.basis * PISTOL_GRIP)
	_gun_hand.add_child(pistol)
	_muzzle = Marker3D.new()
	_muzzle.name = "GunMuzzle"
	_muzzle.position = PISTOL_MUZZLE
	pistol.add_child(_muzzle)
	_pistol = pistol
	_m4a1 = M4A1_SCENE.instantiate() as Node3D
	_m4a1.name = "HeldM4A1"
	_m4a1_muzzle = _m4a1.get_node("M4A1Muzzle") as Node3D
	_gun_hand.add_child(_m4a1)
	_build_flash()
	_bat = _build_bat()
	_gun_hand.add_child(_bat)
	_bazooka = _build_bazooka()
	_bazooka.top_level = true
	add_child(_bazooka)
	set_weapon(_weapon) # whatever was picked before the model was ready


## Muzzle flash: a hot orange-white blob in front of the barrel and a short burst of light.
func _build_flash() -> void:
	_flash = Node3D.new()
	_flash.name = "MuzzleFlash"
	_muzzle.add_child(_flash)
	var material := StandardMaterial3D.new()
	material.shading_mode = BaseMaterial3D.SHADING_MODE_UNSHADED
	material.transparency = BaseMaterial3D.TRANSPARENCY_ALPHA
	material.blend_mode = BaseMaterial3D.BLEND_MODE_ADD
	material.albedo_color = Color(1.0, 0.72, 0.3, 0.9)
	for part in [[Vector3(0.1, 0.1, 0.1), Vector3(-0.05, 0, 0)], [Vector3(0.24, 0.06, 0.06), Vector3(-0.12, 0, 0)]]:
		var blob := MeshInstance3D.new()
		var sphere := SphereMesh.new()
		sphere.radius = 0.5
		sphere.height = 1.0
		sphere.radial_segments = 8
		sphere.rings = 4
		blob.mesh = sphere
		blob.material_override = material
		blob.scale = part[0]
		blob.position = part[1]
		blob.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
		_flash.add_child(blob)
	_flash_light = OmniLight3D.new()
	_flash_light.light_color = Color(1.0, 0.75, 0.4)
	_flash_light.light_energy = 3.0
	_flash_light.omni_range = 5.0
	_flash_light.position = Vector3(-0.1, 0, 0)
	_flash.add_child(_flash_light)
	_flash.visible = false


## A shot just left the barrel: flash and flip the muzzle up a little.
func fire_effects(suppressed := false) -> void:
	if suppressed:
		_recoil = RECOIL_KICK * 0.18
		return
	_flash_time = FLASH_TIME
	_recoil = RECOIL_KICK
	if _flash != null:
		_flash.visible = true
		_flash.rotation.x = randf() * TAU
		_flash.scale = Vector3.ONE * randf_range(0.8, 1.2)


## Wooden bat along the hand's -Z: knob just behind the palm, barrel end forward.
func _build_bat() -> Node3D:
	var bat := Node3D.new()
	bat.name = "HeldBat"
	var wood := StandardMaterial3D.new()
	wood.albedo_color = Color(0.74, 0.54, 0.32)
	wood.roughness = 0.45
	var tape := StandardMaterial3D.new()
	tape.albedo_color = Color(0.08, 0.08, 0.09)
	tape.roughness = 0.8
	var parts := [
		# [top radius, bottom radius, length, centre along -Z, material]
		[0.043, 0.02, BAT_LENGTH - 0.08, 0.04 + (BAT_LENGTH - 0.08) * 0.5, wood],
		[0.021, 0.019, 0.26, -0.01, tape],
		[0.03, 0.03, 0.025, -0.12, wood],
	]
	for part in parts:
		var mesh := CylinderMesh.new()
		mesh.top_radius = part[0]
		mesh.bottom_radius = part[1]
		mesh.height = part[2]
		mesh.radial_segments = 12
		mesh.material = part[4]
		var instance := MeshInstance3D.new()
		instance.mesh = mesh
		instance.rotation.x = -PI / 2.0 # cylinder +Y -> -Z
		instance.position = Vector3(0, 0, -float(part[3]))
		bat.add_child(instance)
	return bat


## Olive tube along its -Z (the muzzle end), flared at both ends, with a grip and
## trigger under it, a sight on the left, and the warhead poking out while loaded.
func _build_bazooka() -> Node3D:
	var root := Node3D.new()
	root.name = "HeldBazooka"
	var olive := StandardMaterial3D.new()
	olive.albedo_color = Color(0.25, 0.29, 0.17)
	olive.roughness = 0.7
	olive.metallic = 0.2
	var dark := StandardMaterial3D.new()
	dark.albedo_color = Color(0.06, 0.06, 0.06)
	dark.roughness = 0.6
	var warhead_paint := StandardMaterial3D.new()
	warhead_paint.albedo_color = Color(0.36, 0.38, 0.3)
	warhead_paint.roughness = 0.5
	warhead_paint.metallic = 0.4
	var tip_paint := StandardMaterial3D.new()
	tip_paint.albedo_color = Color(0.75, 0.12, 0.08)
	var length := TUBE_BACK + TUBE_FRONT
	# [top radius, bottom radius, height, centre along -Z, material]; "top" faces the muzzle.
	var parts := [
		[TUBE_RADIUS, TUBE_RADIUS, length, (TUBE_FRONT - TUBE_BACK) * 0.5, olive],
		[TUBE_RADIUS * 1.45, TUBE_RADIUS * 1.05, 0.16, TUBE_FRONT - 0.08, olive],
		[TUBE_RADIUS * 1.05, TUBE_RADIUS * 1.6, 0.2, -TUBE_BACK + 0.1, olive],
		[TUBE_RADIUS * 1.12, TUBE_RADIUS * 1.12, 0.05, 0.1, dark],
		[TUBE_RADIUS * 1.12, TUBE_RADIUS * 1.12, 0.05, -0.25, dark],
	]
	for part in parts:
		var mesh := CylinderMesh.new()
		mesh.top_radius = part[0]
		mesh.bottom_radius = part[1]
		mesh.height = part[2]
		mesh.radial_segments = 14
		mesh.material = part[4]
		var instance := MeshInstance3D.new()
		instance.mesh = mesh
		instance.rotation.x = -PI / 2.0 # cylinder +Y -> -Z
		instance.position = Vector3(0, 0, -float(part[3]))
		root.add_child(instance)
	# Black inside, so the open ends read as a tube.
	for end in [[TUBE_FRONT + 0.001, PI / 2.0], [-TUBE_BACK - 0.001, -PI / 2.0]]:
		var cap := MeshInstance3D.new()
		var disc := CylinderMesh.new()
		disc.top_radius = TUBE_RADIUS * 0.9
		disc.bottom_radius = TUBE_RADIUS * 0.9
		disc.height = 0.002
		disc.material = dark
		cap.mesh = disc
		cap.rotation.x = -PI / 2.0
		cap.position = Vector3(0, 0, -float(end[0]))
		root.add_child(cap)
	for box in [[Vector3(0.04, 0.16, 0.06), Vector3(0.0, -0.14, -0.3), dark], [Vector3(0.035, 0.13, 0.05), Vector3(0.0, -0.13, 0.05), dark],
			[Vector3(0.03, 0.07, 0.05), Vector3(0.08, 0.05, -0.05), dark]]:
		var mesh := BoxMesh.new()
		mesh.size = box[0]
		mesh.material = box[2]
		var instance := MeshInstance3D.new()
		instance.mesh = mesh
		instance.position = box[1]
		root.add_child(instance)
	_warhead = Node3D.new()
	_warhead.position = Vector3(0, 0, -TUBE_FRONT)
	root.add_child(_warhead)
	for cone in [[0.055, 0.065, 0.12, 0.0, warhead_paint], [0.012, 0.055, 0.1, 0.11, tip_paint]]:
		var mesh := CylinderMesh.new()
		mesh.top_radius = cone[0]
		mesh.bottom_radius = cone[1]
		mesh.height = cone[2]
		mesh.radial_segments = 12
		mesh.material = cone[4]
		var instance := MeshInstance3D.new()
		instance.mesh = mesh
		instance.rotation.x = -PI / 2.0
		instance.position = Vector3(0, 0, -float(cone[3]) - float(cone[2]) * 0.5)
		_warhead.add_child(instance)
	_bazooka_muzzle = Marker3D.new()
	_bazooka_muzzle.name = "BazookaMuzzle"
	_bazooka_muzzle.position = Vector3(0, 0, -TUBE_FRONT - 0.05)
	root.add_child(_bazooka_muzzle)
	root.visible = false
	return root


## Whether a rocket sits in the tube (the warhead shows at the muzzle).
func set_loaded(loaded: bool) -> void:
	if _warhead != null:
		_warhead.visible = loaded


## "pistol", "m4a1", "bat", "bazooka" or "none".
func set_weapon(value: String) -> void:
	_weapon = value
	_swing_t = -1.0
	if _pistol != null:
		_pistol.visible = value == "pistol"
	if _m4a1 != null:
		_m4a1.visible = value == "m4a1"
	if _bat != null:
		_bat.visible = value == "bat"
	if _bazooka != null:
		_bazooka.visible = value == "bazooka"
	if value != "pistol":
		_raise_hold = 0.0


## Start an overhead bat swing (ignored while one is under way).
func swing() -> void:
	if _weapon == "bat" and _swing_t < 0.0:
		_swing_t = 0.0


## Snap the gun up to aim (or keep it up); it drops back after RAISED_HOLD without shots.
func raise_gun() -> void:
	_raise_hold = RAISED_HOLD


## True once the arm is up far enough for the shot to leave the barrel toward the aim point.
func is_gun_raised() -> bool:
	return _aim_amount >= 0.92


func get_muzzle() -> Node3D:
	if _weapon == "m4a1":
		return _m4a1_muzzle
	return _bazooka_muzzle if _weapon == "bazooka" and _bazooka_muzzle != null else _muzzle


## Dress the model as game_state.gd describes (slot -> item id): which body, the
## T-shirt and jeans colours, a cap, sunglasses.
func apply_look(look: Dictionary) -> void:
	if _rig.is_empty():
		return
	_set_body(str(look.get("body", "male")))
	var game := get_tree().root.get_node_or_null("Game")
	if game == null:
		return
	var shirt: Variant = game.call("item_color", "shirt", str(look.get("shirt", "")))
	var pants: Variant = game.call("item_color", "pants", str(look.get("pants", "")))
	_material.set_shader_parameter("shirt_tint", Color(shirt.r, shirt.g, shirt.b, 1.0) if shirt is Color else Color(0, 0, 0, 0))
	_material.set_shader_parameter("pants_tint", Color(pants.r, pants.g, pants.b, 1.0) if pants is Color else Color(0, 0, 0, 0))
	for part in _accessories:
		part.queue_free()
	_accessories.clear()
	var head: Dictionary = HEADS.get(_body_kind, HEADS["male"])
	var hat: Variant = game.call("item_color", "hat", str(look.get("hat", "none")))
	if hat is Color:
		_add_cap(head, hat)
	var shades: Variant = game.call("item_color", "glasses", str(look.get("glasses", "none")))
	if shades is Color:
		_add_sunglasses(head, shades, str(look.get("glasses", "")) == "gold")


## "male" or "female" (falls back to male while her model isn't in the game).
func _set_body(kind: String) -> void:
	if kind == "female" and not _rigs.has("female"):
		var scene := load(FEMALE_MODEL) as PackedScene if ResourceLoader.exists(FEMALE_MODEL) else null
		if scene == null:
			kind = "male"
		else:
			var her := scene.instantiate() as Node3D
			her.name = "Female"
			add_child(her)
			var nodes: Array[Node] = [her]
			var rig := _make_rig(her, nodes, "female")
			if rig.is_empty():
				her.queue_free()
				kind = "male"
			else:
				_rigs["female"] = rig
	if kind != "female":
		kind = "male"
	if kind == _body_kind:
		return
	_use_rig(kind)


## A plain part of the cap or the glasses, placed in mesh space on the head mount.
func _accessory(mesh: Mesh, at: Vector3, color: Color, rough := 0.6, scale_by := Vector3.ONE, rotation_by := Vector3.ZERO) -> void:
	var material := StandardMaterial3D.new()
	material.albedo_color = color
	material.roughness = rough
	var part := MeshInstance3D.new()
	part.mesh = mesh
	part.material_override = material
	part.position = at
	part.scale = scale_by
	part.rotation = rotation_by
	(_rig["head"] as Node3D).add_child(part)
	_accessories.append(part)


## A baseball cap: a dome over the top of the head, sitting just above the brows,
## and a short peak out over the forehead.
func _add_cap(head: Dictionary, color: Color) -> void:
	var top: float = head["top"]
	var half: float = head["half_width"]
	var forehead := float(head["front"]) - float(head.get("brow", 0.0))
	var back: float = head["back"]
	var radius := half + float(head.get("pad", 0.02))
	var centre_z := (forehead + back) * 0.5
	var depth := (forehead - back) * 0.5 + 0.015
	var base_y := float(head["eyes"]) + 0.055
	var dome := SphereMesh.new()
	dome.radius = radius
	dome.height = radius
	dome.is_hemisphere = true
	dome.radial_segments = 24
	dome.rings = 8
	_accessory(dome, Vector3(0.0, base_y, centre_z), color, 0.8, Vector3(1.0, (top + float(head.get("crown", 0.02)) - base_y) / radius, depth / radius))
	var band := CylinderMesh.new()
	band.top_radius = radius + 0.002
	band.bottom_radius = radius + 0.002
	band.height = 0.022
	band.radial_segments = 24
	_accessory(band, Vector3(0.0, base_y + 0.009, centre_z), color.darkened(0.15), 0.8, Vector3(1.0, 1.0, (depth + 0.002) / (radius + 0.002)))
	var peak := CylinderMesh.new()
	peak.top_radius = 0.078
	peak.bottom_radius = 0.078
	peak.height = 0.01
	peak.radial_segments = 20
	_accessory(peak, Vector3(0.0, base_y + 0.004, forehead + 0.005), color.darkened(0.25), 0.8, Vector3(half / 0.075, 1.0, 1.0), Vector3(0.14, 0.0, 0.0))


## Sunglasses, sized to the face: two oval lenses (aviators larger, drooping) on
## the bridge of the nose, wrapping a little round it, and the arms running back
## along the temples to the ears, inside the hair.
func _add_sunglasses(head: Dictionary, color: Color, aviator: bool) -> void:
	var eyes: float = head["eyes"]
	var half: float = head["half_width"]
	var front := float(head["front"]) + float(head.get("lens_z", 0.0))
	var radius := half * (float(head.get("lens", 0.33)) + (0.02 if aviator else 0.0))
	var apart := half * 0.44 # lens centres either side of the nose
	var frame_color := Color(0.75, 0.6, 0.25) if aviator else Color(0.03, 0.03, 0.03)
	var lens := CylinderMesh.new()
	lens.top_radius = radius
	lens.bottom_radius = radius
	lens.height = 0.004
	lens.radial_segments = 20
	var rim := CylinderMesh.new()
	rim.top_radius = radius + 0.003
	rim.bottom_radius = radius + 0.003
	rim.height = 0.003
	rim.radial_segments = 20
	var tall := 0.9 if aviator else 0.68
	var drop := radius * 0.15 if aviator else 0.0
	for side in [-1.0, 1.0]:
		var at := Vector3(side * apart, eyes - drop, front - absf(side) * 0.004)
		# Disc axis (Y) turned to face forward (+Z), then turned a little round the face.
		var turn := Vector3(PI / 2.0, side * 0.16, 0.0)
		_accessory(lens, at, color, 0.08, Vector3(1.0, 1.0, tall), turn)
		_accessory(rim, at - Vector3(0.0, 0.0, 0.002), frame_color, 0.3, Vector3(1.0, 1.0, tall), turn)
	var bridge := BoxMesh.new()
	bridge.size = Vector3(apart * 2.0 - radius * 1.6, 0.004, 0.004)
	_accessory(bridge, Vector3(0.0, eyes + radius * tall * 0.45, front + 0.002), frame_color, 0.3)
	for side in [-1.0, 1.0]:
		var hinge := Vector3(side * (apart + radius * 0.98), eyes + radius * tall * 0.3, front - 0.008)
		var temple := Vector3(side * (half - 0.004), eyes + 0.004, front - 0.03)
		var ear := Vector3(side * (half - 0.01), eyes - 0.004, front - 0.105)
		_bar(hinge, temple, 0.005, frame_color)
		_bar(temple, ear, 0.005, frame_color)


## A thin square rod from `a` to `b` (mesh space), for glasses' arms.
func _bar(a: Vector3, b: Vector3, thickness: float, color: Color) -> void:
	var box := BoxMesh.new()
	box.size = Vector3(thickness, thickness, a.distance_to(b))
	var dir := (b - a).normalized()
	var basis := Basis.looking_at(dir, Vector3.UP if absf(dir.y) < 0.95 else Vector3.RIGHT)
	_accessory(box, (a + b) * 0.5, color, 0.3, Vector3.ONE, basis.get_euler())


## Multiplies the model colour, so other players are told apart at a glance.
func set_tint(tint: Color) -> void:
	_tint = tint
	for kind in _rigs:
		var material: ShaderMaterial = _rigs[kind]["material"]
		material.set_shader_parameter("albedo_color", (material.get_meta("base_color", Color.WHITE) as Color) * tint)


func _process(delta: float) -> void:
	if _body == null or _rig.is_empty():
		return

	var horizontal := Vector3(_body.velocity.x, 0.0, _body.velocity.z)
	var speed := horizontal.length()
	var local := _body.global_basis.inverse() * horizontal
	var grounded: bool = _body.call("net_grounded") if _body.has_method("net_grounded") else _body.is_on_floor()
	var backwards := local.z > 0.05
	_speed = lerpf(_speed, speed, 1.0 - exp(-10.0 * delta))

	# In the air for more than a moment (not every bump in the road): the jump pose,
	# from its start.
	var was_airborne := _air_time > 0.1
	_air_time = 0.0 if grounded else _air_time + delta
	var airborne := _air_time > 0.1
	var tree: AnimationTree = _rig["tree"]
	if airborne and not was_airborne:
		tree.set("parameters/air_seek/seek_request", 0.0)
	_air_amount = move_toward(_air_amount, 1.0 if airborne else 0.0, delta * 6.0)
	_move_amount = move_toward(_move_amount, clampf(_speed / 1.0, 0.0, 1.0) if grounded else _move_amount, delta * 6.0)

	# Which gaits and how fast the feet go: every clip has one stride cycle per
	# second of its timeline, so the time scale is strides per second.
	var gaits: Array = _rig["gaits"]
	var at := clampf(_speed, float(gaits[0][1]), float(gaits[gaits.size() - 1][1]))
	var stride := float(gaits[0][2])
	for k in range(1, gaits.size()):
		if at <= float(gaits[k][1]):
			var t := inverse_lerp(float(gaits[k - 1][1]), float(gaits[k][1]), at)
			stride = lerpf(float(gaits[k - 1][2]), float(gaits[k][2]), t)
			break
	tree.set("parameters/gait/blend_position", at)
	tree.set("parameters/cadence/scale", _speed / stride * (-1.0 if backwards else 1.0))
	tree.set("parameters/move/blend_amount", _move_amount)
	tree.set("parameters/air/blend_amount", _air_amount)

	if _flash_time > 0.0:
		_flash_time -= delta
		if _flash_time <= 0.0 and _flash != null:
			_flash.visible = false
	_recoil = move_toward(_recoil, 0.0, delta * 3.0)
	_raise_hold = maxf(_raise_hold - delta, 0.0)
	if _raise_hold > 0.0 or _weapon == "bazooka":
		_aim_amount = move_toward(_aim_amount, 1.0, delta * RAISE_SPEED)
	else:
		_aim_amount = move_toward(_aim_amount, 0.0, delta * LOWER_SPEED)
	var aim_t := smoothstep(0.0, 1.0, _aim_amount)
	if _swing_t >= 0.0:
		_swing_t += delta / SWING_TIME
		if _swing_t >= 1.0:
			_swing_t = -1.0

	# Turn the body toward strafe direction, mirrored when backpedalling; square up while aiming.
	var target_yaw := 0.0
	if speed > 0.15:
		if backwards:
			target_yaw = atan2(local.x, local.z)
		else:
			target_yaw = -atan2(local.x, -local.z)
		target_yaw = clampf(target_yaw, -MAX_TURN, MAX_TURN) * (1.0 - aim_t)
	_yaw = lerp_angle(_yaw, target_yaw, 1.0 - exp(-(10.0 + 20.0 * aim_t) * delta))
	rotation.y = _base_yaw + _yaw

	_pose_arm(aim_t)


## Where the right arm should point (arm_pose_modifier.gd) and how much of that.
func _pose_arm(aim_t: float) -> void:
	var arm: SkeletonModifier3D = _rig["arm"]
	var skeleton: Skeleton3D = _rig["skeleton"]
	var shoulder := skeleton.global_transform * skeleton.get_bone_global_pose(_rig["upper"]).origin
	var target := _get_aim_point()
	arm.set("use_target", false)
	if _weapon in ["pistol", "m4a1"]:
		arm.influence = aim_t
		arm.set("direction", _clamp_pitch(target - shoulder))
	elif _weapon == "bazooka":
		# The hand on the front grip, under the tube on the shoulder.
		arm.influence = aim_t
		arm.set("use_target", true)
		arm.set("target", _bazooka_place(target) * BAZOOKA_WRIST)
		arm.set("pole", global_basis * Vector3(-0.6, -1.0, 0.0))
	elif _weapon == "bat" and _swing_t >= 0.0:
		var t := _swing_t
		arm.influence = smoothstep(0.0, 0.12, t) * (1.0 - smoothstep(0.75, 1.0, t))
		var pitch := _swing_pitch(t, REST_PITCH)
		arm.set("direction", global_basis * (Basis(Vector3.RIGHT, pitch) * Vector3(0.12, -1.0, 0.0).normalized()))
	else:
		arm.influence = 0.0


## Aim direction with its elevation kept within MAX_AIM_PITCH.
func _clamp_pitch(dir: Vector3) -> Vector3:
	if dir.length_squared() < 1e-6:
		return global_basis.z
	dir = dir.normalized()
	var flat := Vector2(dir.x, dir.z).length()
	var pitch := clampf(atan2(dir.y, flat), -MAX_AIM_PITCH, MAX_AIM_PITCH)
	var heading := Vector3(dir.x, 0.0, dir.z).normalized() if flat > 1e-4 else global_basis.z.normalized()
	return heading * cos(pitch) + Vector3.UP * sin(pitch)


## The bazooka on the right shoulder pointing at `target` (world transform).
func _bazooka_place(target: Vector3) -> Transform3D:
	var skeleton: Skeleton3D = _rig["skeleton"]
	var shoulder := skeleton.global_transform * skeleton.get_bone_global_pose(_rig["upper"]).origin
	var on_shoulder := shoulder + global_basis * Vector3(0.03, 0.13, 0.0)
	var tube_dir := target - on_shoulder
	if tube_dir.length_squared() < 0.25:
		tube_dir = global_basis.z
	var up := global_basis.y.normalized()
	return Transform3D(Basis.looking_at(tube_dir.normalized(), up) * Basis(Vector3.RIGHT, _recoil * 0.5), on_shoulder)


## The pose is final (clips, then the arm): put the weapon in the hand.
func _on_skeleton_updated(kind: String) -> void:
	if kind != _body_kind or _gun_hand == null:
		return
	var skeleton: Skeleton3D = _rig["skeleton"]
	var to_world := skeleton.global_transform
	var upper := to_world * skeleton.get_bone_global_pose(_rig["upper"]).origin
	var fore := to_world * skeleton.get_bone_global_pose(_rig["fore"]).origin
	var wrist := to_world * skeleton.get_bone_global_pose(_rig["hand"]).origin
	var along := (wrist - fore).normalized()
	var palm := wrist + along * PALM
	var up := global_basis.y.normalized()
	var aim_t := smoothstep(0.0, 1.0, _aim_amount)
	var target := _get_aim_point()

	if _weapon == "bazooka":
		_bazooka.global_transform = _bazooka_place(target)
		_gun_hand.global_transform = Transform3D(_bazooka.global_basis, palm)
		return

	if _weapon == "bat":
		# The bat continues the arm (shoulder to hand), tilted forward.
		var arm_dir := (wrist - upper).normalized() if _swing_t >= 0.0 else along
		var bat_dir := Basis(global_basis.x.normalized(), BAT_TILT) * arm_dir
		var side := global_basis.x.normalized()
		if absf(bat_dir.dot(side)) > 0.95:
			side = up
		_gun_hand.global_transform = Transform3D(Basis.looking_at(bat_dir, side), palm)
		return

	# Lowered: barrel forward-and-down along the leg. Raised: straight at the aim point.
	var rest_dir := global_basis * Vector3(0.0, -sin(REST_GUN_DOWN), cos(REST_GUN_DOWN))
	var rest_basis := Basis.looking_at(rest_dir.normalized(), up)
	var aim_dir := target - palm
	if aim_dir.length_squared() < 0.04:
		aim_dir = global_basis.z
	var aim_basis := Basis.looking_at(aim_dir.normalized(), up)
	var rotation_q := Quaternion(rest_basis).slerp(Quaternion(aim_basis), aim_t)
	_gun_hand.global_transform = Transform3D(Basis(rotation_q) * Basis(Vector3.RIGHT, _recoil), palm)


## Arm pitch through a swing: wind up overhead and back, chop down in front, recover.
func _swing_pitch(t: float, rest: float) -> float:
	const WOUND := -3.3
	const STRUCK := -0.85
	if t < 0.38:
		return lerpf(rest, WOUND, smoothstep(0.0, 1.0, t / 0.38))
	if t < 0.58:
		var k := (t - 0.38) / 0.2
		return lerpf(WOUND, STRUCK, k * k * (3.0 - 2.0 * k))
	return lerpf(STRUCK, rest, smoothstep(0.0, 1.0, (t - 0.58) / 0.42))


func _get_aim_point() -> Vector3:
	if has_aim_point:
		return aim_point
	var skeleton: Skeleton3D = _rig["skeleton"]
	var shoulder := skeleton.global_transform * skeleton.get_bone_global_pose(_rig["upper"]).origin
	return shoulder + global_basis.z.normalized() * 20.0
