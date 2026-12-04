extends Node3D
# Works on an Area3D, Node3D or any 3D node. Put your can scene as a child of this node.

@export_group("Form")
@export var preset: String = "monkey"       # monkey, cow, frog, chicken or custom
@export var form_model: PackedScene          # the animal model (with its AnimationPlayer if it has one)
@export var form_name_override := ""
@export var duration := 25.0                 # seconds, 0 = permanent
@export var model_scale := 1.0               # 1.0 = use the preset's body size (when there is no animal model)
@export var model_yaw := 180.0               # animal walks backwards? try 0, 90, -90
@export var model_y_offset := 0.0            # raise if the animal sinks into the ground

@export_group("Custom stats (only for preset = custom)")
@export var custom_speed := 1.0
@export var custom_jump := 1.0
@export var custom_gravity := 1.0
@export var custom_swim := 1.0
@export_range(0.0, 0.95) var custom_resist := 0.0
@export_enum("none", "double_jump", "glide", "ground_pound") var custom_ability: String = "none"

@export_group("Interaction")
@export var trigger_radius := 3.0            # how close the player must be (meters)
@export var auto_eat := false                # true = eat as soon as you get close
@export var interact_key: Key = KEY_E
@export var prompt_text := "Press E to eat"
@export var prompt_height := 1.0             # meters above the can
@export var prompt_size := 0.01              # label size, raise if the text is too small
@export var debug_print := true              # prints key presses and status

@export_group("Holding in hand")
@export var hold_offset := Vector3(0.0, 0.05, 0.06)         # in meters, relative to the hand
@export var hold_rotation_degrees := Vector3(0.0, 0.0, 0.0) # turn the can in the hand
@export var hold_scale_multiplier := 1.0                    # make the can bigger or smaller in hand

@export_group("Food look")
@export var food_scene: PackedScene          # optional: your can scene, if it isn't already a child
@export var food_color := Color(1.0, 0.85, 0.15)
@export var spin_speed := 1.0
@export var bob_height := 0.08
@export var float_height := 0.0              # lift the can above the ground; 0 = keep where you placed it

var presets := {
	"monkey": {"name": "Monkey", "scale": 0.85, "speed": 1.25, "jump": 1.2, "gravity": 1.0, "swim": 0.8, "resist": 0.0, "ability": "double_jump", "color": Color(1.0, 0.85, 0.15)},
	"cow": {"name": "Cow", "scale": 1.4, "speed": 0.8, "jump": 0.7, "gravity": 1.2, "swim": 0.7, "resist": 0.9, "ability": "ground_pound", "color": Color(0.95, 0.95, 0.95)},
	"frog": {"name": "Frog", "scale": 0.75, "speed": 1.0, "jump": 1.6, "gravity": 1.0, "swim": 1.8, "resist": 0.0, "ability": "none", "color": Color(0.3, 0.85, 0.3)},
	"chicken": {"name": "Chicken", "scale": 0.7, "speed": 1.05, "jump": 0.9, "gravity": 0.9, "swim": 0.8, "resist": 0.0, "ability": "glide", "color": Color(1.0, 0.6, 0.2)},
}

var _look: Node3D
var _label: Label3D
var _player: Node3D
var _pending_form: Dictionary = {}
var _t := 0.0
var _busy := false
var _grabbed := false
var _key_was_down := false
var _was_near := false
var _is_near := false
var _dbg_timer := 0.0


func _ready() -> void:
	print("Food script running on: ", get_path())

	# make sure an "interact" action exists, no Input Map setup needed
	if not InputMap.has_action("interact"):
		InputMap.add_action("interact")
		var ev := InputEventKey.new()
		ev.physical_keycode = interact_key
		InputMap.action_add_event("interact", ev)

	_look = Node3D.new()
	_look.name = "Look"
	add_child(_look)

	# any visual nodes you added by hand move under Look so they spin too
	for c in get_children():
		if c != _look and c is Node3D and not (c is CollisionShape3D) and not (c is Label3D):
			c.reparent(_look)

	if food_scene != null:
		_look.add_child(food_scene.instantiate())
	if _look.get_child_count() == 0:
		var mi := MeshInstance3D.new()
		var sm := SphereMesh.new()
		sm.radius = 0.2
		sm.height = 0.4
		var mat := StandardMaterial3D.new()
		var col: Color = food_color
		if presets.has(preset):
			col = presets[preset]["color"]
		mat.albedo_color = col
		sm.material = mat
		mi.mesh = sm
		_look.add_child(mi)

	# keep the can where you placed it (a physics can would roll away)
	for rb in _look.find_children("*", "RigidBody3D", true, false):
		(rb as RigidBody3D).freeze = true

	# the label ignores this node's scale and follows the food on its own
	_label = Label3D.new()
	_label.text = prompt_text
	_label.top_level = true
	_label.billboard = BaseMaterial3D.BILLBOARD_ENABLED
	_label.no_depth_test = true
	_label.pixel_size = prompt_size
	_label.font_size = 64
	_label.outline_size = 16
	_label.visible = false
	add_child(_label)

	await get_tree().process_frame
	_player = _find_player()
	print("Food '", name, "' ready | player found: ", _player != null)
	_print_group_members()


# the node that actually moves: the CharacterBody3D in the "player" group
func _find_player() -> Node3D:
	var fallback: Node3D = null
	for n in get_tree().get_nodes_in_group("player"):
		if n is CharacterBody3D:
			return n as CharacterBody3D
		if fallback == null and n is Node3D:
			fallback = n as Node3D
	if fallback != null:
		return fallback
	return get_tree().root.find_child("CharacterBody3D", true, false) as Node3D


func _print_group_members() -> void:
	var members := get_tree().get_nodes_in_group("player")
	print("Nodes in group 'player': ", members.size())
	for n in members:
		print("   ", n.get_path(), " | CharacterBody3D: ", n is CharacterBody3D, " | has begin_eat: ", n.has_method("begin_eat"))


# where the can really is in the world
func _food_position() -> Vector3:
	if _look != null and is_instance_valid(_look):
		if _look.get_child_count() > 0:
			var c := _look.get_child(0) as Node3D
			if c != null:
				return c.global_position
		return _look.global_position
	return global_position


# way 1: key event (catches the press even if polling misses it)
func _input(event: InputEvent) -> void:
	var k := event as InputEventKey
	if k == null or not k.pressed or k.echo:
		return
	if k.keycode == interact_key or k.physical_keycode == interact_key:
		_try_interact("key event")


func _try_interact(source: String) -> void:
	if debug_print:
		print("E pressed (", source, ") | near: ", _is_near, " | busy: ", _busy, " | grabbed: ", _grabbed)
	if _is_near and not _busy and not _grabbed:
		_start()


func _process(delta: float) -> void:
	if _look == null or not is_instance_valid(_look):
		return

	if not _grabbed:
		_t += delta
		_look.rotation.y += spin_speed * delta
		_look.position.y = float_height + sin(_t * 2.0) * bob_height

	if _busy or _grabbed:
		_label.visible = false
		return

	if _player == null or not is_instance_valid(_player):
		_player = _find_player()
		return

	var food_pos: Vector3 = _food_position()
	var dist: float = food_pos.distance_to(_player.global_position)
	_is_near = dist <= trigger_radius

	_label.global_position = food_pos + Vector3(0.0, prompt_height, 0.0)
	_label.visible = _is_near and not auto_eat

	if _is_near != _was_near:
		_was_near = _is_near
		print("Food '", name, "': player ", "is near" if _is_near else "walked away")

	if debug_print:
		_dbg_timer += delta
		if _dbg_timer >= 2.0:
			_dbg_timer = 0.0
			print("Food '", name, "' | distance: %.2f | radius: %.2f" % [dist, trigger_radius])

	# way 2 and 3: input action + direct key check
	var down := Input.is_key_pressed(interact_key) or Input.is_physical_key_pressed(interact_key)
	var pressed: bool = Input.is_action_just_pressed("interact") or (down and not _key_was_down)
	_key_was_down = down

	if _is_near and (auto_eat or pressed):
		if pressed:
			print("E pressed (polling)")
		_start()


func _start() -> void:
	if _busy or _player == null:
		return
	if not _player.has_method("begin_eat"):
		push_error("The player node '%s' has no begin_eat(). Paste the latest full player script onto the CharacterBody3D." % _player.get_path())
		return
	_busy = true
	_label.visible = false
	_pending_form = _build_form()
	_toast("Yum!")
	print("Eating started")
	_player.call("begin_eat", self, _pending_form)


# called by the player when the pick-up animation reaches the grab moment
func grab(hand: Node3D) -> void:
	if _grabbed or _look == null:
		return
	_grabbed = true
	var world_scale: Vector3 = _look.global_transform.basis.get_scale()
	_look.reparent(hand, false)
	# bones from Mixamo files are often scaled, so compensate to keep the can's real size
	var ps: Vector3 = hand.global_transform.basis.get_scale()
	ps = Vector3(maxf(ps.x, 0.0001), maxf(ps.y, 0.0001), maxf(ps.z, 0.0001))
	_look.position = Vector3(hold_offset.x / ps.x, hold_offset.y / ps.y, hold_offset.z / ps.z)
	_look.rotation = Vector3.ZERO
	_look.rotation_degrees = hold_rotation_degrees
	_look.scale = Vector3(
		world_scale.x * hold_scale_multiplier / ps.x,
		world_scale.y * hold_scale_multiplier / ps.y,
		world_scale.z * hold_scale_multiplier / ps.z)
	print("Can is in the hand")


# called by the player when the eating animation is done with the food
func consume() -> void:
	_toast("You became a %s!" % String(_pending_form.get("name", "something new")))
	if _look != null and is_instance_valid(_look):
		_look.queue_free()
	_look = null
	if _label != null and is_instance_valid(_label):
		_label.queue_free()
	queue_free()


# short message at the top of the screen, lives in the scene so it outlasts the can
func _toast(text: String) -> void:
	var layer := CanvasLayer.new()
	layer.layer = 100
	get_tree().current_scene.add_child(layer)
	var lbl := Label.new()
	lbl.text = text
	lbl.add_theme_font_size_override("font_size", 40)
	lbl.add_theme_color_override("font_outline_color", Color.BLACK)
	lbl.add_theme_constant_override("outline_size", 12)
	lbl.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
	layer.add_child(lbl)
	lbl.set_anchors_and_offsets_preset(Control.PRESET_TOP_WIDE)
	lbl.offset_top = 70.0
	var tw := lbl.create_tween()
	tw.tween_interval(1.6)
	tw.tween_property(lbl, "modulate:a", 0.0, 0.8)
	tw.tween_callback(layer.queue_free)


func _build_form() -> Dictionary:
	var d: Dictionary
	if preset == "custom" or not presets.has(preset):
		d = {
			"name": "Custom", "speed": custom_speed, "jump": custom_jump, "gravity": custom_gravity,
			"swim": custom_swim, "resist": custom_resist, "ability": custom_ability,
		}
	else:
		d = (presets[preset] as Dictionary).duplicate()
	if form_name_override != "":
		d["name"] = form_name_override

	# with an animal model, use model_scale; without one, the human changes size by preset
	var base_scale: float = float(d.get("scale", 1.0))
	if form_model != null:
		d["scale"] = model_scale
	elif not is_equal_approx(model_scale, 1.0):
		d["scale"] = model_scale
	else:
		d["scale"] = base_scale

	d["model"] = form_model
	d["duration"] = duration
	d["yaw"] = model_yaw
	d["y"] = model_y_offset
	return d
