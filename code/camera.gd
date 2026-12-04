
extends Camera3D

@export var player: Node3D

@export var distance: float = 7.0
@export var height: float = 3.0
@export var smooth_speed: float = 6.0

func _ready():
	current = true

func _process(delta):
	if player == null:
		return

	# Follow the player's position
	var target_position = player.global_position

	# Stay behind and above the player
	target_position += player.global_transform.basis.z * distance
	target_position.y += height

	# Smoothly move camera with player
	global_position = global_position.lerp(
		target_position,
		1.0 - exp(-smooth_speed * delta)
	)

	# Look at the player
	var look_target = player.global_position
	look_target.y += 1.5

	look_at(look_target, Vector3.UP)
