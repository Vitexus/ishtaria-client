extends SkeletonModifier3D
## The tool or weapon in the character's right hand, and the swing made with it. The model hangs from
## the hand bone; the swing turns the arm, the wrist and the chest on top of whatever clip is playing,
## so it works on every rig (Kenney, Quaternius, a datadisk's own) without a clip of its own.

const SURVIVAL := "res://assets/kenney/survival-kit/Models/GLB format/"
const RPG := "res://assets/quaternius/ultimate-rpg-items/Models/"
const MINIPOLY := "res://assets/minipoly/weapons/Models/"

## Per item: model file, length in metres, where the hand grips it (share of the length from the bottom),
## how it is carried ("low": forward, head down; "up": point upward) and how it is swung.
const ITEMS := {
	"axe": [SURVIVAL + "tool-axe", 0.7, 0.18, "low", "side"],
	"stone_axe": [SURVIVAL + "tool-axe", 0.65, 0.18, "low", "side"],
	"pickaxe": [SURVIVAL + "tool-pickaxe", 0.75, 0.18, "low", "over"],
	"stone_pickaxe": [SURVIVAL + "tool-pickaxe", 0.7, 0.18, "low", "over"],
	"axe_small": [RPG + "axe_small", 0.55, 0.2, "low", "side"],
	"axe_double": [RPG + "axe_double", 0.9, 0.2, "low", "side"],
	"axe_2": [MINIPOLY + "axe_2", 0.7, 0.2, "low", "side"],
	"axe_3": [MINIPOLY + "axe_3", 0.75, 0.2, "low", "side"],
	"devils_axe": [MINIPOLY + "devils_axe", 0.9, 0.2, "low", "side"],
	"cleaver": [MINIPOLY + "cleaver", 0.4, 0.15, "low", "over"],
	"scythe": [RPG + "scythe", 1.4, 0.35, "up", "side"],
	"doublesided_hammer": [RPG + "doublesided_hammer", 0.8, 0.2, "low", "over"],
	"sword": [RPG + "sword", 0.9, 0.08, "low", "over"],
	"sword_2": [RPG + "sword_2", 0.95, 0.08, "low", "over"],
	"talwar": [MINIPOLY + "talwar", 0.85, 0.1, "low", "over"],
	"devils_sword": [MINIPOLY + "devils_sword", 1.0, 0.1, "low", "over"],
	"dagger": [RPG + "dagger", 0.35, 0.15, "low", "over"],
	"dagger_2": [MINIPOLY + "dagger_2", 0.35, 0.15, "low", "over"],
	"knife": [RPG + "knife", 0.3, 0.15, "low", "over"],
	"spear": [RPG + "spear", 1.9, 0.45, "up", "over"],
	"trident": [MINIPOLY + "trident", 1.9, 0.45, "up", "over"],
	"fishing_rod": [RPG + "spear", 1.8, 0.2, "up", "over"],
}
const TINTS := {"stone_axe": Color("9b9ca0"), "stone_pickaxe": Color("9b9ca0"), "fishing_rod": Color("c49a63")}
const UNITS_PER_METRE := 2.09
## A model without finger bones may bring its right hand already closed as this morph target, with the
## handle's axis (mesh space) in the glTF extras of the same node.
const GRIP := "grip_R"
## The kits' handles are stout: inside a closed fist they are drawn thinner.
const FIST_THICKNESS := 0.65
## One swing takes about as long as the server's cooldown between blows (`etc/resources.json`).
const SWING_S := 0.7
const IMPACT := 0.55

## Poses of a swing in the model's space (+Z is ahead, -X the right hand's side): upper arm, forearm,
## the tool's handle and its cutting edge, and the chest's turn. Wind-up first, then the blow.
const SWINGS := {
	"side": [
		[Vector3(-0.45, -0.85, -0.3), Vector3(-0.6, 0.35, -0.55), Vector3(-0.35, 0.65, -0.7), Vector3(-0.6, 0.0, 0.8), -0.6],
		[Vector3(-0.3, -0.65, 0.7), Vector3(0.3, -0.25, 0.92), Vector3(0.35, 0.0, 0.93), Vector3(0.93, 0.0, -0.35), 0.4],
	],
	"over": [
		[Vector3(-0.35, 0.85, 0.1), Vector3(-0.1, 0.6, -0.75), Vector3(0.0, 0.2, -1.0), Vector3(0.0, 1.0, 0.2), -0.15],
		[Vector3(-0.2, -0.3, 0.93), Vector3(0.0, -0.45, 0.9), Vector3(0.0, -0.35, 0.93), Vector3(0.0, -0.93, -0.35), 0.1],
	],
}

var item_id := ""
var _model: Node3D
var _attachment: BoneAttachment3D
## The mesh whose hand closes round the handle, if the model has one.
var _fist: MeshInstance3D
var _bones := {}
## The hand's pose seen from the tool's grip, so a wanted tool direction can be turned into a wrist pose.
var _grip_basis := Basis.IDENTITY
var _started := -1

static func can_hold(id: String) -> bool:
	return ITEMS.has(id)

## Puts `id` into the right hand of `model` (a character made by the catalog, already posed by its idle
## clip), replacing what it held. Returns the node, or null when there is nothing to draw or no hand.
static func hold(model: Node3D, id: String, body_scale := 1.0) -> Node:
	var skeletons := model.find_children("*", "Skeleton3D", true, false)
	if skeletons.is_empty():
		return null
	var skeleton := skeletons[0] as Skeleton3D
	for mesh: MeshInstance3D in model.find_children("*", "MeshInstance3D", true, false):
		var shape := mesh.find_blend_shape_by_name(GRIP)
		if shape >= 0:
			mesh.set_blend_shape_value(shape, 0.0)
	for old in skeleton.get_children():
		if old.has_meta("held_item"):
			skeleton.remove_child(old)
			old.queue_free()
	if not ITEMS.has(id):
		return null
	var held: SkeletonModifier3D = new()
	held.set_meta("held_item", true)
	skeleton.add_child(held)
	if not held._setup(model, skeleton, id, body_scale):
		skeleton.remove_child(held)
		held.free()
		return null
	return held

static func _find_bone(skeleton: Skeleton3D, names: Array) -> int:
	for name: String in names:
		var bone := skeleton.find_bone(name)
		if bone >= 0:
			return bone
	return -1

## The transform from the skeleton's space to the character model's space.
static func _skeleton_to_model(model: Node3D, skeleton: Skeleton3D) -> Transform3D:
	var result := Transform3D.IDENTITY
	var node: Node = skeleton
	while node != model and node is Node3D:
		result = (node as Node3D).transform * result
		node = node.get_parent()
	return result

func _setup(model: Node3D, skeleton: Skeleton3D, id: String, body_scale: float) -> bool:
	_model = model
	item_id = id
	_bones = {
		"chest": _find_bone(skeleton, ["Chest"]),
		"upper": _find_bone(skeleton, ["RightArm", "UpperArm.R", "UpperArm_R"]),
		"fore": _find_bone(skeleton, ["RightForeArm", "LowerArm.R", "Forearm_R"]),
		"hand": _find_bone(skeleton, ["RightHand", "Wrist.R", "Hand_R"]),
	}
	if _bones.upper < 0 or _bones.fore < 0 or _bones.hand < 0:
		return false
	var spec: Array = ITEMS[id]
	var scene: PackedScene = load(spec[0] + ".glb")
	if scene == null:
		return false
	var item := scene.instantiate() as Node3D
	var box := _bounds(item)
	if box.size.y <= 0.0:
		item.free()
		return false
	if TINTS.has(id):
		_tint(item, TINTS[id])

	var to_model := _skeleton_to_model(model, skeleton)
	var hand: Transform3D = to_model * skeleton.get_bone_global_pose(_bones.hand)
	var elbow: Vector3 = (to_model * skeleton.get_bone_global_pose(_bones.fore)).origin
	var units := UNITS_PER_METRE * body_scale
	# Carried: the handle ahead with the head down, or upright.
	var handle := Vector3(0.0, 0.3, 1.0) if spec[3] == "low" else Vector3(0.0, 1.0, 0.2)
	var edge := Vector3(0.0, -1.0, 0.0) if spec[3] == "low" else Vector3(0.0, 0.0, 1.0)
	var basis := _tool_basis(handle, edge)
	var palm := hand.origin + (hand.origin - elbow).normalized() * 0.07 * units
	var scale: float = float(spec[1]) * units / box.size.y

	var thickness := 1.0
	var fist := _find_fist(model, skeleton, _bones.hand)
	if not fist.is_empty():
		_fist = fist.mesh
		thickness = FIST_THICKNESS
		basis = _tool_basis(hand.basis * (fist.axis as Vector3), edge)
		palm = hand * (fist.at as Vector3)
	# The models stand along +Y; the edge is on the side that reaches farther from the handle.
	var turn := Basis.IDENTITY if box.end.x >= -box.position.x else Basis(Vector3.UP, PI)
	var grip_point := Vector3(0.0, box.position.y + box.size.y * float(spec[2]), 0.0)
	var placed := Transform3D(basis * turn.scaled(Vector3(thickness, 1.0, thickness) * scale), palm) \
		* Transform3D(Basis.IDENTITY, -grip_point)
	_grip_basis = basis.inverse() * hand.basis.orthonormalized()

	_attachment = BoneAttachment3D.new()
	_attachment.name = "HeldItem"
	_attachment.set_meta("held_item", true)
	skeleton.add_child(_attachment)
	_attachment.bone_name = skeleton.get_bone_name(_bones.hand)
	item.transform = hand.affine_inverse() * placed
	_attachment.add_child(item)
	_close_fist(true)
	return true

## The closing hand of `model` and the handle's axis in the hand bone's space, or nothing.
static func _find_fist(model: Node3D, skeleton: Skeleton3D, hand: int) -> Dictionary:
	for mesh: MeshInstance3D in model.find_children("*", "MeshInstance3D", true, false):
		if mesh.find_blend_shape_by_name(GRIP) < 0 or mesh.skin == null:
			continue
		var extras: Variant = mesh.get_meta("extras", {})
		var grip: Variant = (extras as Dictionary).get(GRIP) if extras is Dictionary else null
		if not (grip is Dictionary and _is_vector(grip.get("at")) and _is_vector(grip.get("axis"))):
			continue
		for index in mesh.skin.get_bind_count():
			var bone := mesh.skin.get_bind_bone(index)
			if bone < 0:
				bone = skeleton.find_bone(mesh.skin.get_bind_name(index))
			if bone == hand:
				var bind := mesh.skin.get_bind_pose(index)
				var at := Vector3(grip.at[0], grip.at[1], grip.at[2])
				var axis := Vector3(grip.axis[0], grip.axis[1], grip.axis[2])
				return {"mesh": mesh, "at": bind * at, "axis": (bind.basis * axis).normalized()}
	return {}

static func _is_vector(value: Variant) -> bool:
	return value is Array and value.size() == 3 and value.all(func(v: Variant) -> bool: return v is float or v is int)

func _close_fist(closed: bool) -> void:
	if is_instance_valid(_fist):
		_fist.set_blend_shape_value(_fist.find_blend_shape_by_name(GRIP), 1.0 if closed else 0.0)

## Columns: the edge's direction (+X), the handle's (+Y), and the flat of the blade.
static func _tool_basis(handle: Vector3, edge: Vector3) -> Basis:
	var y := handle.normalized()
	var x := (edge - y * edge.dot(y)).normalized()
	return Basis(x, y, x.cross(y))

static func _bounds(node: Node3D) -> AABB:
	var box := AABB()
	var first := true
	for mesh: MeshInstance3D in node.find_children("*", "MeshInstance3D", true, false):
		var local := mesh.transform
		var parent := mesh.get_parent()
		while parent != node and parent is Node3D:
			local = (parent as Node3D).transform * local
			parent = parent.get_parent()
		var part := local * mesh.get_aabb()
		box = part if first else box.merge(part)
		first = false
	return box

static func _tint(node: Node, color: Color) -> void:
	for mesh: MeshInstance3D in node.find_children("*", "MeshInstance3D", true, false):
		for surface in mesh.mesh.get_surface_count():
			var source := mesh.get_active_material(surface)
			if source is BaseMaterial3D:
				var material: BaseMaterial3D = source.duplicate()
				material.albedo_color *= color
				mesh.set_surface_override_material(surface, material)

## Shows or hides the item (it is put away while swimming, rowing or sitting).
func set_shown(value: bool) -> void:
	if is_instance_valid(_attachment):
		_attachment.visible = value
		_close_fist(value)

func is_shown() -> bool:
	return is_instance_valid(_attachment) and _attachment.visible

## Starts a swing; false while one is still going or the item is put away.
func swing() -> bool:
	if swinging() or not is_shown():
		return false
	_started = Time.get_ticks_msec()
	return true

func swinging() -> bool:
	return _started >= 0 and Time.get_ticks_msec() - _started < int(SWING_S * 1000.0)

## Seconds until the current swing lands (0 without one or after it landed).
func impact_delay() -> float:
	if not swinging():
		return 0.0
	return maxf(SWING_S * IMPACT - (Time.get_ticks_msec() - _started) / 1000.0, 0.0)

func _process_modification_with_delta(_delta: float) -> void:
	if not swinging():
		return
	var skeleton := get_skeleton()
	var phase := (Time.get_ticks_msec() - _started) / (SWING_S * 1000.0)
	var keys: Array = SWINGS[ITEMS[item_id][4]]
	var pose: Array = keys[0]
	var weight := 1.0
	if phase < 0.35:
		weight = smoothstep(0.0, 0.35, phase)
	elif phase < IMPACT:
		var strike := (phase - 0.35) / (IMPACT - 0.35)
		pose = []
		for index in 4:
			pose.append((keys[0][index] as Vector3).normalized().slerp((keys[1][index] as Vector3).normalized(), strike * strike))
		pose.append(lerpf(keys[0][4], keys[1][4], strike * strike))
	else:
		pose = keys[1]
		weight = 1.0 - smoothstep(0.7, 1.0, phase)
	var to_model := _skeleton_to_model(_model, skeleton)
	if _bones.chest >= 0:
		_turn(skeleton, to_model, _bones.chest, Basis(Vector3.UP, float(pose[4]) * weight))
	_aim(skeleton, to_model, _bones.upper, _bones.fore, pose[0], weight)
	_aim(skeleton, to_model, _bones.fore, _bones.hand, pose[1], weight)
	var hand: Transform3D = to_model * skeleton.get_bone_global_pose(_bones.hand)
	var current := hand.basis.orthonormalized()
	var wanted := (_tool_basis(pose[2], pose[3]) * _grip_basis).orthonormalized()
	_turn(skeleton, to_model, _bones.hand, Basis(current.get_rotation_quaternion().slerp(wanted.get_rotation_quaternion(), weight)) * current.inverse())

## Turns a bone so that its child lies in `direction` from it, as far as `weight` says.
func _aim(skeleton: Skeleton3D, to_model: Transform3D, bone: int, child: int, direction: Vector3, weight: float) -> void:
	var from: Vector3 = (to_model * skeleton.get_bone_global_pose(bone)).origin
	var to: Vector3 = (to_model * skeleton.get_bone_global_pose(child)).origin
	var current := (to - from).normalized()
	_turn(skeleton, to_model, bone, Basis(Quaternion(current, current.slerp(direction.normalized(), weight))))

## Rotates a bone about its own joint by a rotation given in the model's space.
func _turn(skeleton: Skeleton3D, to_model: Transform3D, bone: int, rotation: Basis) -> void:
	var pose: Transform3D = to_model * skeleton.get_bone_global_pose(bone)
	pose.basis = rotation * pose.basis
	skeleton.set_bone_global_pose(bone, to_model.affine_inverse() * pose)
