extends Node3D

@export var target: Node3D                  # optional: drag the CharacterBody3D here
@export var distance := 5.0
@export var pivot_height := 1.5             # look-at point above the player's feet
@export var shoulder_offset := 0.0          # e.g. 0.6 for an over-the-shoulder view
@export var mouse_sensitivity := 0.003
@export var min_pitch := -60.0              # degrees, looking down
@export var max_pitch := 30.0               # degrees, looking up
@export var follow_smoothing := 15.0
@export var zoom_step := 0.5                # mouse wheel zoom
@export var min_distance := 2.0
@export var max_distance := 10.0

@onready var spring_arm: SpringArm3D = $SpringArm3D
@onready var camera: Camera3D = $SpringArm3D/Camera3D

var yaw := 0.0
var pitch := deg_to_rad(-15.0)


func _ready() -> void:
	top_level = true   # ignore the parent's movement and rotation

	target = _find_target()
	if target == null:
		push_error("CameraRig: couldn't find the player. Drag the CharacterBody3D into 'Target'.")
		set_process(false)
		return
	print("CameraRig following: ", target.get_path())

	# make sure the camera sits at the end of the spring arm
	camera.transform = Transform3D.IDENTITY
	camera.position.x = shoulder_offset
	camera.make_current()

	# spring arm pulls the camera in so it can't clip into terrain
	spring_arm.spring_length = distance
	var shape := SphereShape3D.new()
	shape.radius = 0.3
	spring_arm.shape = shape
	if target is CollisionObject3D:
		spring_arm.add_excluded_object(target.get_rid())

	global_position = target.global_position + Vector3(0, pivot_height, 0)
	Input.mouse_mode = Input.MOUSE_MODE_CAPTURED


func _find_target() -> Node3D:
	if target != null:
		return target
	var grouped := get_tree().get_first_node_in_group("player")
	if grouped is Node3D:
		return grouped
	# sibling named CharacterBody3D (your current scene layout)
	var sibling := get_parent().get_node_or_null("CharacterBody3D")
	if sibling is Node3D:
		return sibling
	# last resort: first CharacterBody3D anywhere in the scene
	return get_tree().root.find_child("CharacterBody3D", true, false) as Node3D


func _unhandled_input(event: InputEvent) -> void:
	if event is InputEventMouseMotion and Input.mouse_mode == Input.MOUSE_MODE_CAPTURED:
		yaw -= event.relative.x * mouse_sensitivity
		pitch -= event.relative.y * mouse_sensitivity
		pitch = clampf(pitch, deg_to_rad(min_pitch), deg_to_rad(max_pitch))

	elif event is InputEventMouseButton and event.pressed:
		if event.button_index == MOUSE_BUTTON_WHEEL_UP:
			distance = clampf(distance - zoom_step, min_distance, max_distance)
		elif event.button_index == MOUSE_BUTTON_WHEEL_DOWN:
			distance = clampf(distance + zoom_step, min_distance, max_distance)
		else:
			Input.mouse_mode = Input.MOUSE_MODE_CAPTURED   # click to recapture

	if event.is_action_pressed("ui_cancel"):
		Input.mouse_mode = Input.MOUSE_MODE_VISIBLE        # Esc frees the cursor


func _process(delta: float) -> void:
	var goal := target.global_position + Vector3(0, pivot_height, 0)
	global_position = global_position.lerp(goal, 1.0 - exp(-follow_smoothing * delta))
	rotation = Vector3(pitch, yaw, 0.0)
	spring_arm.spring_length = lerpf(spring_arm.spring_length, distance, 8.0 * delta)
