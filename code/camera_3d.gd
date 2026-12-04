
extends Camera3D

@export var follow_speed: float = 8.0
@export var mouse_sensitivity: float = 0.003

@export var camera_distance: float = 5.0
@export var camera_height: float = 1.5

@export var min_zoom: float = 2.0
@export var max_zoom: float = 10.0
@export var zoom_speed: float = 0.5

@export var min_pitch: float = -60.0
@export var max_pitch: float = 35.0

var yaw: float = 0.0
var pitch: float = 10.0

var player: Node3D


func _ready():
	player = get_parent()

	current = true

	Input.set_mouse_mode(Input.MOUSE_MODE_CAPTURED)


func _process(delta):

	if player == null:
		return

	# PLAYER FOLLOW POSITION
	var target = player.global_position + Vector3(0, camera_height, 0)

	# CAMERA ORBIT
	var pitch_rad = deg_to_rad(pitch)

	var offset = Vector3(
		sin(yaw) * cos(pitch_rad),
		sin(pitch_rad),
		cos(yaw) * cos(pitch_rad)
	) * camera_distance

	# SMOOTH CAMERA MOVEMENT
	var desired_position = target + offset

	global_position = global_position.lerp(
		desired_position,
		1.0 - exp(-follow_speed * delta)
	)

	# LOOK AT PLAYER
	look_at(target, Vector3.UP)


func _unhandled_input(event):

	# MOUSE CAMERA ROTATION
	if event is InputEventMouseMotion:
		if Input.mouse_mode == Input.MOUSE_MODE_CAPTURED:

			yaw -= event.relative.x * mouse_sensitivity

			pitch += event.relative.y * mouse_sensitivity

			pitch = clamp(
				pitch,
				deg_to_rad(min_pitch),
				deg_to_rad(max_pitch)
			)

			pitch = rad_to_deg(pitch)

	# CAMERA ZOOM
	if event is InputEventMouseButton and event.pressed:

		if event.button_index == MOUSE_BUTTON_WHEEL_UP:
			camera_distance = max(
				min_zoom,
				camera_distance - zoom_speed
			)

		elif event.button_index == MOUSE_BUTTON_WHEEL_DOWN:
			camera_distance = min(
				max_zoom,
				camera_distance + zoom_speed
			)

	# RELEASE MOUSE
	if event.is_action_pressed("ui_cancel"):
		Input.set_mouse_mode(Input.MOUSE_MODE_VISIBLE)


func _input(event):

	if event is InputEventMouseButton and event.pressed:
		if Input.mouse_mode == Input.MOUSE_MODE_VISIBLE:
			Input.set_mouse_mode(Input.MOUSE_MODE_CAPTURED)
