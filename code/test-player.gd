extends CharacterBody3D

@export_group("Nodes")
@export var visual: Node3D                 # your Visual node (auto-found if empty)

@export_group("Model fix")
@export_range(-180.0, 180.0, 90.0) var model_yaw_offset := 180.0   # facing wrong? try 0, 90, -90, 180
@export var visual_y_offset := 0.0         # raise (+) or lower (-) the whole model
@export var fix_hips_height := true        # re-base each clip to this character's standing height
@export var hips_height_offset := 0.0      # still sinking? raise (+0.05). floating? lower (-0.05)
@export var lock_root_xz := true           # stops hips drifting sideways out of the capsule

@export_group("Walking")
@export var walk_speed := 3.5
@export var run_speed := 6.5               # hold Shift on land
@export var acceleration := 40.0
@export var friction := 35.0
@export var air_control := 0.4
@export var turn_speed := 12.0

@export_group("Jumping")
@export var jump_velocity := 12.0
@export var gravity := 18.0
@export var fall_gravity_multiplier := 1.1
@export var jump_cut_multiplier := 0.5     # release Space early = shorter jump
@export var coyote_time := 0.12
@export var jump_buffer_time := 0.12

@export_group("Swimming")
@export var auto_find_water := true        # looks for a node with the keyword below in its name
@export var water_name_keyword := "water"
@export var water_node: Node3D             # or drag your water node here yourself
@export var water_level := 0.0             # used only when no water node is found
@export var swim_depth := 1.0              # feet depth before swimming starts
@export var surface_float_depth := 1.4     # feet depth when floating
@export var swim_speed := 3.5
@export var swim_accel := 6.0
@export var vertical_swim_speed := 3.0
@export var buoyancy := 4.0
@export var surface_jump_velocity := 7.5
@export var swim_tilt_degrees := 0.0       # try 65 if the swim animation looks upright
@export var body_half_height := 0.9

@export_group("Animation")
# folder with your Mixamo FBX files; used only for states the AnimationPlayer has no clip for
@export var animation_folder := "res://doc's"
# optional exact paths, e.g. {"idle": "res://doc's/Breathing Idle.fbx"}
@export var extra_animation_files := {}
@export var jump_anim_speed := 1.3
# seconds of the jump clip to skip so the leap starts right when you press Space
@export_range(0.0, 1.5, 0.05) var jump_anim_start_time := 0.35

@export_group("Safety and debug")
@export var fall_limit := -30.0            # respawn if the player falls below this Y
@export var debug_print := false
@export var print_hips_info := false       # prints one line per clip at start

var anim: AnimationPlayer
var skeleton: Skeleton3D
var water_mesh: MeshInstance3D
var clips := {}                            # state -> real clip name
var fallback := {"run": "walk", "fall": "jump", "jump": "idle", "tread": "swim", "swim": "walk"}
var current_clip := ""

var swimming := false
var coyote_timer := 0.0
var jump_buffer := 0.0
var stun := 0.0
var tilt := 0.0
var spawn_position := Vector3.ZERO
var visual_base_y := 0.0
var _dbg_timer := 0.0


func _ready() -> void:
	spawn_position = global_position
	add_to_group("player")

	if visual == null:
		visual = get_node_or_null("Visual")
	if visual == null:
		push_error("Player: add a Node3D named 'Visual' under the CharacterBody3D and put the model inside it")
		set_physics_process(false)
		return

	visual_base_y = visual.position.y          # keep whatever height you set in the editor
	anim = visual.find_child("AnimationPlayer", true, false) as AnimationPlayer
	skeleton = _find_skeleton(visual)
	_setup_animations()
	_find_water()


# ---------------------------------------------------------------- water

func _find_water() -> void:
	if water_node == null and auto_find_water:
		water_node = _search_water(get_tree().current_scene)
	if water_node:
		water_mesh = _pick_mesh(water_node)
		print("Water found: ", water_node.get_path(), " | mesh: ", water_mesh != null)
	else:
		print("No water node found, using Water Level = ", water_level)


func _search_water(n: Node) -> Node3D:
	if n == self:
		return null
	if n is Node3D and String(n.name).to_lower().contains(water_name_keyword.to_lower()):
		return n as Node3D
	for c in n.get_children():
		var r := _search_water(c)
		if r != null:
			return r
	return null


func _pick_mesh(n: Node) -> MeshInstance3D:
	if n is MeshInstance3D:
		return n as MeshInstance3D
	for c in n.find_children("*", "MeshInstance3D", true, false):
		return c as MeshInstance3D
	return null


# surface height at this position, or -INF if there's no water here
func _water_surface_at(pos: Vector3) -> float:
	if water_mesh != null and is_instance_valid(water_mesh):
		var box: AABB = water_mesh.global_transform * water_mesh.get_aabb()
		if pos.x < box.position.x or pos.x > box.end.x or pos.z < box.position.z or pos.z > box.end.z:
			return -INF
		return box.end.y
	if water_node != null:
		return water_node.global_position.y
	return water_level


# ---------------------------------------------------------------- animations

func _setup_animations() -> void:
	if anim == null:
		push_warning("Player: no AnimationPlayer found under Visual")
		return

	var keywords := {
		"idle": ["idle", "stand", "breath"],
		"walk": ["walk"],
		"run": ["run", "jog", "sprint"],
		"jump": ["jump"],
		"fall": ["fall"],
		"swim": ["swim"],
		"tread": ["tread", "float"],
	}

	# 1) match clips already in the AnimationPlayer (works with "new/walk" style names)
	for state in keywords:
		for clip_name in anim.get_animation_list():
			var lower := String(clip_name).to_lower()
			for k in keywords[state]:
				if lower.contains(k):
					clips[state] = String(clip_name)
					break
			if clips.has(state):
				break

	# 2) for states still missing, load them from FBX files
	var lib := AnimationLibrary.new()
	var folder_files := _list_fbx_files(animation_folder)
	for state in keywords:
		if clips.has(state):
			continue

		var path := ""
		if extra_animation_files.has(state):
			path = String(extra_animation_files[state])
		else:
			for f in folder_files:
				var lower_name := f.get_file().to_lower()
				for k in keywords[state]:
					if lower_name.contains(k):
						path = f
						break
				if path != "":
					break

		if path == "":
			continue
		if not ResourceLoader.exists(path):
			print("Missing animation file for '", state, "': ", path)
			continue
		var found_clip: Animation = _grab_clip(path)
		if found_clip == null:
			print("No usable clip inside: ", path)
			continue
		lib.add_animation(state, found_clip.duplicate() as Animation)
		clips[state] = "ext/" + state
		print("Loaded '", state, "' from ", path)

	if lib.get_animation_list().size() > 0:
		if anim.has_animation_library("ext"):
			anim.remove_animation_library("ext")
		anim.add_animation_library("ext", lib)

	# 3) loop settings
	for state in ["idle", "walk", "run", "swim", "tread", "fall"]:
		if clips.has(state) and anim.has_animation(clips[state]):
			anim.get_animation(clips[state]).loop_mode = Animation.LOOP_LINEAR
	if clips.has("jump") and anim.has_animation(clips["jump"]):
		anim.get_animation(clips["jump"]).loop_mode = Animation.LOOP_NONE

	# 4) re-base hips height so walk/run don't sink the model
	if fix_hips_height and skeleton != null:
		for state in clips:
			var clip_path: String = clips[state]
			if anim.has_animation(clip_path):
				_fix_hips_height(anim.get_animation(clip_path), clip_path)
	elif skeleton == null:
		push_warning("Player: no Skeleton3D found, hips fix skipped")

	print("Mapped clips: ", clips)


func _find_skeleton(n: Node) -> Skeleton3D:
	if n is Skeleton3D:
		return n as Skeleton3D
	for c in n.get_children():
		var r: Skeleton3D = _find_skeleton(c)
		if r != null:
			return r
	return null


# makes every clip's hips start at THIS character's standing height
func _fix_hips_height(a: Animation, clip_label: String) -> void:
	if a.has_meta("hips_fixed"):
		return
	for t in a.get_track_count():
		if a.track_get_type(t) != Animation.TYPE_POSITION_3D:
			continue
		var bone_name := String(a.track_get_path(t).get_concatenated_subnames())
		if not bone_name.to_lower().contains("hips"):
			continue
		var bone := skeleton.find_bone(bone_name)
		if bone < 0:
			continue
		var key_count := a.track_get_key_count(t)
		if key_count == 0:
			continue

		var rest: Vector3 = skeleton.get_bone_rest(bone).origin
		var first: Vector3 = a.track_get_key_value(t, 0)

		# clip made at a totally different scale? rescale it
		var scale_fix := 1.0
		if absf(first.y) > 0.0001 and absf(rest.y) > 0.0001:
			var ratio: float = rest.y / first.y
			if ratio < 0.2 or ratio > 5.0:
				scale_fix = ratio
		var first_scaled: Vector3 = first * scale_fix

		for k in key_count:
			var v: Vector3 = (a.track_get_key_value(t, k) as Vector3) * scale_fix
			v.y = v.y - first_scaled.y + rest.y + hips_height_offset
			if lock_root_xz:
				v.x = rest.x
				v.z = rest.z
			else:
				v.x = v.x - first_scaled.x + rest.x
				v.z = v.z - first_scaled.z + rest.z
			a.track_set_key_value(t, k, v)

		if print_hips_info:
			print("Hips fix [%s] rest_y=%.3f clip_first_y=%.3f scale=%.3f" % [clip_label, rest.y, first.y, scale_fix])
	a.set_meta("hips_fixed", true)


func _list_fbx_files(folder: String) -> Array[String]:
	var result: Array[String] = []
	if folder == "" or not DirAccess.dir_exists_absolute(folder):
		return result
	for f in DirAccess.get_files_at(folder):
		var name_clean := f.trim_suffix(".import")
		var ext := name_clean.get_extension().to_lower()
		if ext == "fbx" or ext == "glb" or ext == "gltf" or ext == "dae":
			var full := folder.path_join(name_clean)
			if not result.has(full):
				result.append(full)
	return result


# returns the clip with the most tracks (skips RESET and empty "Take 001" style clips)
func _grab_clip(path: String) -> Animation:
	var res = load(path)
	var best: Animation = null

	if res is AnimationLibrary:
		for n in res.get_animation_list():
			if n == "RESET":
				continue
			var a: Animation = res.get_animation(n)
			if best == null or a.get_track_count() > best.get_track_count():
				best = a
	elif res is PackedScene:
		var inst: Node = res.instantiate()
		var player := inst.find_child("AnimationPlayer", true, false) as AnimationPlayer
		if player:
			for n in player.get_animation_list():
				if n == "RESET":
					continue
				var a: Animation = player.get_animation(n)
				if best == null or a.get_track_count() > best.get_track_count():
					best = a
		inst.free()

	if best != null and best.get_track_count() == 0:
		return null
	return best


# plays the jump clip RIGHT NOW with no blend, skipping the crouch wind-up
func _start_jump_anim() -> void:
	if anim == null or not clips.has("jump") or not anim.has_animation(clips["jump"]):
		return
	var clip: String = clips["jump"]
	var start: float = minf(jump_anim_start_time, anim.get_animation(clip).length * 0.8)
	anim.play(clip, 0.0)
	anim.seek(start, true)
	anim.speed_scale = jump_anim_speed
	current_clip = clip


func _update_animation() -> void:
	var speed := Vector2(velocity.x, velocity.z).length()
	var grounded: bool = is_on_floor() or coyote_timer > 0.0

	if swimming:
		_play("swim" if speed > 0.5 else "tread")
	elif not grounded:
		# jump clip while rising; fall clip on the way down or if the jump clip ran out
		var jump_done := false
		if anim and clips.has("jump") and anim.current_animation == clips["jump"]:
			jump_done = anim.current_animation_position >= anim.current_animation_length - 0.1
		_play("jump" if (velocity.y > 0.5 and not jump_done) else "fall")
	elif speed > walk_speed + 1.0:
		_play("run")
	elif speed > 0.3:
		_play("walk")
	else:
		_play("idle")

	# match leg speed to movement speed so the feet don't slide
	if anim:
		var cur: String = anim.current_animation
		if cur == clips.get("walk", "") or cur == clips.get("run", ""):
			anim.speed_scale = clampf(speed / walk_speed, 0.6, 1.6)
		elif cur == clips.get("jump", ""):
			anim.speed_scale = jump_anim_speed
		else:
			anim.speed_scale = 1.0


func _play(state: String) -> void:
	if anim == null:
		return

	# no idle clip at all: hold the first frame of the walk as a standing pose
	if state == "idle" and not clips.has("idle") and clips.has("walk"):
		if current_clip != "idle_hold":
			anim.play(clips["walk"], 0.0)
			anim.seek(0.0, true)
			anim.pause()
			current_clip = "idle_hold"
		return

	var s := state
	for i in 4:
		if clips.has(s):
			break
		if fallback.has(s):
			s = fallback[s]
	if not clips.has(s) or not anim.has_animation(clips[s]):
		if anim.is_playing():
			anim.pause()
		current_clip = ""
		return

	var clip: String = clips[s]
	if current_clip != clip:
		anim.play(clip, 0.2)
		current_clip = clip
	elif not anim.is_playing() and anim.get_animation(clip).loop_mode != Animation.LOOP_NONE:
		anim.play(clip)


# ---------------------------------------------------------------- movement

func _physics_process(delta: float) -> void:
	# respawn if we fell out of the world
	if global_position.y < fall_limit:
		global_position = spawn_position
		velocity = Vector3.ZERO

	# timers
	if Input.is_action_just_pressed("ui_accept"):
		jump_buffer = jump_buffer_time
	else:
		jump_buffer -= delta
	stun = maxf(stun - delta, 0.0)

	# water check: inside the water's footprint AND deep enough (with hysteresis)
	var surface: float = _water_surface_at(global_position)
	var depth: float = -1000.0
	if surface != -INF:
		depth = surface - global_position.y
	var was_swimming := swimming
	var enter_depth: float = swim_depth - 0.2 if swimming else swim_depth
	swimming = depth > enter_depth
	if swimming and not was_swimming:
		velocity.y *= 0.3          # soften the splash

	var dir := _get_move_dir()
	if stun > 0.0:
		dir = Vector3.ZERO

	if swimming:
		_swim(dir, depth, delta)
	else:
		_walk(dir, delta)

	_rotate_visual(dir, delta)
	move_and_slide()
	_update_animation()

	if debug_print:
		_debug(delta, surface)


# input relative to the camera
func _get_move_dir() -> Vector3:
	var input := Input.get_vector("ui_left", "ui_right", "ui_up", "ui_down")
	var cam := get_viewport().get_camera_3d()
	if cam == null:
		return Vector3(input.x, 0, input.y)
	var forward := -cam.global_transform.basis.z
	forward.y = 0
	forward = forward.normalized()
	var right := cam.global_transform.basis.x
	right.y = 0
	right = right.normalized()
	return right * input.x + forward * -input.y


func _walk(dir: Vector3, delta: float) -> void:
	if is_on_floor():
		coyote_timer = coyote_time
	else:
		coyote_timer -= delta
		var g := gravity
		if velocity.y < 0.0:
			g *= fall_gravity_multiplier
		velocity.y -= g * delta

	if jump_buffer > 0.0 and coyote_timer > 0.0:
		velocity.y = jump_velocity
		jump_buffer = 0.0
		coyote_timer = 0.0
		_start_jump_anim()         # animation starts the instant you press Space
	if Input.is_action_just_released("ui_accept") and velocity.y > 0.0:
		velocity.y *= jump_cut_multiplier

	var top_speed: float = walk_speed
	if Input.is_key_pressed(KEY_SHIFT):
		top_speed = run_speed
	var control: float = 1.0 if is_on_floor() else air_control
	var horiz := Vector3(velocity.x, 0, velocity.z)
	if dir.length() > 0.1:
		horiz = horiz.move_toward(dir * top_speed, acceleration * control * delta)
	else:
		var f: float = friction if is_on_floor() else friction * 0.1
		horiz = horiz.move_toward(Vector3.ZERO, f * delta)
	velocity.x = horiz.x
	velocity.z = horiz.z


func _swim(dir: Vector3, depth: float, delta: float) -> void:
	coyote_timer = 0.0

	var horiz := Vector3(velocity.x, 0, velocity.z)
	if dir.length() > 0.1:
		horiz = horiz.move_toward(dir * swim_speed, swim_accel * delta)
	else:
		horiz = horiz.move_toward(Vector3.ZERO, swim_accel * 0.6 * delta)
	velocity.x = horiz.x
	velocity.z = horiz.z

	# leap out of the water from the surface
	if jump_buffer > 0.0 and depth <= surface_float_depth + 0.25:
		velocity.y = surface_jump_velocity
		jump_buffer = 0.0
		_start_jump_anim()
		return

	# Space = up, Shift = dive, otherwise float at the surface
	var target_vy: float = 0.0
	if Input.is_action_pressed("ui_accept") and depth > surface_float_depth + 0.2:
		target_vy = vertical_swim_speed
	elif Input.is_key_pressed(KEY_SHIFT):
		target_vy = -vertical_swim_speed
	else:
		target_vy = clampf((depth - surface_float_depth) * buoyancy, -2.0, 2.0)
	velocity.y = move_toward(velocity.y, target_vy, 20.0 * delta)


func _rotate_visual(dir: Vector3, delta: float) -> void:
	if dir.length() > 0.1:
		var target_yaw: float = atan2(dir.x, dir.z) + deg_to_rad(model_yaw_offset)
		visual.rotation.y = lerp_angle(visual.rotation.y, target_yaw, turn_speed * delta)

	# optional lean-forward while swimming
	var moving: bool = Vector2(velocity.x, velocity.z).length() > 0.5
	var target_tilt: float = 0.0
	if swimming and moving:
		target_tilt = deg_to_rad(swim_tilt_degrees)
	tilt = lerpf(tilt, target_tilt, 6.0 * delta)
	visual.rotation.x = tilt
	visual.position.y = visual_base_y + visual_y_offset + body_half_height * (1.0 - cos(tilt))


# call this from bombs, bees, etc.
func bounce_back(from_position: Vector3, force := 10.0) -> void:
	var away := global_position - from_position
	away.y = 0
	away = away.normalized()
	velocity = away * force
	velocity.y = force * 0.8
	stun = 0.3


# ---------------------------------------------------------------- debug

func _debug(delta: float, surface: float) -> void:
	_dbg_timer += delta
	if _dbg_timer < 1.0:
		return
	_dbg_timer = 0.0
	var playing: bool = anim.is_playing() if anim else false
	print("y: %.2f | water surface: %.2f | floor: %s | swimming: %s | clip: %s | playing: %s" % [
		global_position.y, surface, is_on_floor(), swimming, current_clip, playing])
