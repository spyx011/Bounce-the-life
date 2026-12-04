extends Node3D
# Attach to the Terrain3D node.
# If Godot won't let you attach it there, put it on a child Node3D of Terrain3D
# and drag the Terrain3D node into "Terrain" below.

@export var terrain: Node3D                # leave empty when the script is on the Terrain3D node
@export var water_node: Node3D             # optional: an existing water mesh, its Y becomes the water height
@export var water_level := 0.0             # surface height, used when no water node is set
@export var margin := 0.05                 # ground this close to the surface still counts as dry

@export_group("Optional water sheet")
@export var create_water_plane := false    # draws a blue sheet at the water level if you have no water mesh
@export var water_plane_size := 4000.0
@export var water_color := Color(0.1, 0.4, 0.7, 0.6)

var _data = null


func _enter_tree() -> void:
	add_to_group("water_provider")


func _ready() -> void:
	if terrain == null:
		terrain = self
	_data = terrain.get("data")
	if _data == null and terrain.has_method("get_data"):
		_data = terrain.call("get_data")
	if _data == null:
		push_warning("TerrainWater: couldn't reach Terrain3D data. Everything below Water Level will count as water.")
	if create_water_plane:
		_make_plane()


func get_level() -> float:
	if water_node:
		return water_node.global_position.y
	return water_level


# surface height at this position, or -INF when there's no water here
func get_water_surface_at(pos: Vector3) -> float:
	var level := get_level()
	if _data != null:
		var h: float = _data.get_height(pos)
		if is_nan(h) or h > level - margin:
			return -INF            # no terrain here, or dry land
	return level


func _make_plane() -> void:
	var mi := MeshInstance3D.new()
	var pm := PlaneMesh.new()
	pm.size = Vector2(water_plane_size, water_plane_size)
	mi.mesh = pm
	var mat := StandardMaterial3D.new()
	mat.albedo_color = water_color
	mat.transparency = BaseMaterial3D.TRANSPARENCY_ALPHA
	mat.roughness = 0.1
	mi.material_override = mat
	mi.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
	mi.top_level = true
	mi.position = Vector3(0, get_level(), 0)
	add_child(mi)
