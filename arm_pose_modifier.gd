extends SkeletonModifier3D
## Poses the right arm on top of whatever the clips have it doing: straight from the
## shoulder along `direction` (aiming a gun, the bat swing), or, with `use_target`,
## bent at the elbow so the wrist reaches `target` (the bazooka's front grip).
## `influence` (0..1) blends it in and out; player_model_animator.gd sets everything
## each frame and places the weapon once the pose is final (skeleton_updated).

## World-space direction the arm should point (shoulder to hand).
var direction := Vector3.FORWARD
## Reach for this world point with the wrist instead, the elbow bent toward `pole`.
var use_target := false
var target := Vector3.ZERO
var pole := Vector3.DOWN

var _upper := -1
var _fore := -1
var _hand := -1


## Find the arm's bones by their Mixamo names ("mixamorig_RightArm", ... or bare).
func setup(skeleton: Skeleton3D) -> void:
	_upper = find_bone(skeleton, "RightArm")
	_fore = find_bone(skeleton, "RightForeArm")
	_hand = find_bone(skeleton, "RightHand")


static func find_bone(skeleton: Skeleton3D, suffix: String) -> int:
	for i in skeleton.get_bone_count():
		var bone_name := skeleton.get_bone_name(i)
		if bone_name == suffix or bone_name.ends_with(":" + suffix) or bone_name.ends_with("_" + suffix):
			return i
	return -1


func _process_modification_with_delta(_delta: float) -> void:
	var skeleton := get_skeleton()
	if skeleton == null or _upper < 0 or _fore < 0 or _hand < 0:
		return
	# Elbow and wrist as in the rest pose (the arm straight there), then the upper
	# arm turned so the hand lies along the wanted line from the shoulder.
	skeleton.set_bone_pose_rotation(_fore, skeleton.get_bone_rest(_fore).basis.get_rotation_quaternion())
	skeleton.set_bone_pose_rotation(_hand, skeleton.get_bone_rest(_hand).basis.get_rotation_quaternion())
	var to_local := skeleton.global_transform.affine_inverse()
	var upper := skeleton.get_bone_global_pose(_upper)
	var want := (to_local.basis * direction)
	if use_target:
		want = to_local * target - upper.origin
	_turn(skeleton, _upper, skeleton.get_bone_global_pose(_hand).origin - upper.origin, want)
	if not use_target:
		return
	# Bend: the shoulder angle opens the elbow toward the pole, then the forearm
	# turns to put the wrist on the target.
	var a := upper.origin.distance_to(skeleton.get_bone_global_pose(_fore).origin)
	var b := skeleton.get_bone_global_pose(_fore).origin.distance_to(skeleton.get_bone_global_pose(_hand).origin)
	var d := clampf(want.length(), absf(a - b) + 0.001, a + b - 0.001)
	var bend_axis := want.cross(to_local.basis * pole)
	if bend_axis.length_squared() < 1e-10:
		return
	var shoulder_angle := acos(clampf((a * a + d * d - b * b) / (2.0 * a * d), -1.0, 1.0))
	upper = skeleton.get_bone_global_pose(_upper)
	upper.basis = Basis(bend_axis.normalized(), shoulder_angle) * upper.basis
	skeleton.set_bone_global_pose(_upper, upper)
	var elbow := skeleton.get_bone_global_pose(_fore).origin
	_turn(skeleton, _fore, skeleton.get_bone_global_pose(_hand).origin - elbow, upper.origin + want - elbow)


## Turn a bone (in skeleton space) so `from` points along `to`.
func _turn(skeleton: Skeleton3D, bone: int, from: Vector3, to: Vector3) -> void:
	if from.length_squared() < 1e-10 or to.length_squared() < 1e-10:
		return
	var pose := skeleton.get_bone_global_pose(bone)
	pose.basis = Basis(Quaternion(from.normalized(), to.normalized())) * pose.basis
	skeleton.set_bone_global_pose(bone, pose)
