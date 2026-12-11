extends Node2D
class_name SpriteObject

var sprite_data := {}
var cached_defaults := {}

# Bumped on every states[] rewrite; every states[] writer must call this.
var states_ver: int = 0

func bump_states_ver() -> void:
	states_ver += 1
	same_cache.clear()

# Single entry point for whole-array rewrites. states[] is behind an
# identical-content cache, so a rewrite that skips the bump leaves stale
# equality verdicts behind for the rest of the session.
func set_states(new_states: Array) -> void:
	states = new_states
	bump_states_ver()

var same_cache: Dictionary = {}
var _cache_checks: int = 0

# Cached states[from] == states[to] verdict, valid until the next states[] rewrite.
func states_content_equal(from: int, to: int) -> bool:
	# Out-of-range pairs must answer "not equal": negative subscripts read from
	# the array's end here, comparing the wrong slots.
	if from < 0 or to < 0 or from >= states.size() or to >= states.size():
		return false
	# 16 bits per index: collision-free up to 65536 states.
	var ck: int = from * 65536 + to
	if same_cache.has(ck):
		_cache_checks += 1
		if _cache_checks % 4096 == 0:
			# Insurance against a missed bump point.
			var real: bool = (states[from] as Dictionary) == (states[to] as Dictionary)
			if real != same_cache[ck]:
				push_warning("T11 stale states cache on '%s'" % name)
				same_cache[ck] = real
		return same_cache[ck]
	var same: bool = (states[from] as Dictionary) == (states[to] as Dictionary)
	same_cache[ck] = same
	return same

const DEFAULT_DATA := {
	# Use mouth closed movement for all mouth states?
	shared_movement = true,
	editing_for = Global.Mouth.Closed,
	
	# Movement when mouth closed
	xAmp = 0,
	xFrq = 0,
	yAmp = 0,
	yFrq = 0,
	dragSpeed = 0,
	stretchAmount = 0,
	rdragStr = 0,
	rot_frq = 0.0,
	rLimitMin = -180,
	rLimitMax = 180,
	should_rot_speed = 0.01,
	should_rotate = false,
	mouse_delay = 0.1,
	look_at_mouse_pos = 0,
	look_at_mouse_pos_y = 0,
	mouse_rotation = 0.0,
	mouse_rotation_max = 0.0,
	mouse_scale_x = 0.0,
	mouse_scale_y = 0.0,
	drag_snap = 0.0,
	index_change = 0,
	index_change_y = 0,
	
	pos_x_min = 0,
	pos_x_max = 0,
	pos_y_min = 0,
	pos_y_max = 0,

	rot_min = 0,
	rot_max = 0,

	scale_x_min = 0,
	scale_x_max = 0,
	scale_y_min = 0,
	scale_y_max = 0,

	pos_swap_x = false,
	pos_swap_y = false,
	scale_swap_x = false,
	scale_swap_y = false,
	
	pos_invert_x = false,
	pos_invert_y = false,
	scale_invert_x = false,
	scale_invert_y = false,
	
	
	# Movement when mouth open
	mo_xAmp = 0,
	mo_xFrq = 0,
	mo_yAmp = 0,
	mo_yFrq = 0,
	mo_dragSpeed = 0,
	mo_stretchAmount = 0,
	mo_rdragStr = 0,
	mo_rot_frq = 0.0,
	mo_rLimitMin = -180,
	mo_rLimitMax = 180,
	mo_should_rot_speed = 0.01,
	mo_should_rotate = false,
	mo_mouse_delay = 0.1,
	mo_look_at_mouse_pos = 0,
	mo_look_at_mouse_pos_y = 0,
	mo_mouse_rotation = 0.0,
	mo_mouse_rotation_max = 0.0,
	mo_mouse_scale_x = 0.0,
	mo_mouse_scale_y = 0.0,
	mo_drag_snap = 0.0,
	mo_index_change = 0,
	mo_index_change_y = 0,
	
	mo_pos_x_min = 0,
	mo_pos_x_max = 0,
	mo_pos_y_min = 0,
	mo_pos_y_max = 0,

	mo_rot_min = 0,
	mo_rot_max = 0,

	mo_scale_x_min = 0,
	mo_scale_x_max = 0,
	mo_scale_y_min = 0,
	mo_scale_y_max = 0,

	mo_pos_swap_x = false,
	mo_pos_swap_y = false,
	mo_scale_swap_x = false,
	mo_scale_swap_y = false,

	mo_pos_invert_x = false,
	mo_pos_invert_y = false,
	mo_scale_invert_x = false,
	mo_scale_invert_y = false,


	# Movement when screaming
	scream_xAmp = 0,
	scream_xFrq = 0,
	scream_yAmp = 0,
	scream_yFrq = 0,
	scream_dragSpeed = 0,
	scream_stretchAmount = 0,
	scream_rdragStr = 0,
	scream_rot_frq = 0.0,
	scream_rLimitMin = -180,
	scream_rLimitMax = 180,
	scream_should_rot_speed = 0.01,
	scream_should_rotate = false,
	scream_mouse_delay = 0.1,
	scream_look_at_mouse_pos = 0,
	scream_look_at_mouse_pos_y = 0,
	scream_mouse_rotation = 0.0,
	scream_mouse_rotation_max = 0.0,
	scream_mouse_scale_x = 0.0,
	scream_mouse_scale_y = 0.0,
	scream_drag_snap = 0.0,
	scream_index_change = 0,
	scream_index_change_y = 0,
	
	scream_mouse_pos_min = 0,
	scream_mouse_pos_max = 0,
	scream_mouse_pos_y_min = 0,
	scream_mouse_pos_y_max = 0,
	
	
	scream_pos_x_min = 0,
	scream_pos_x_max = 0,
	scream_pos_y_min = 0,
	scream_pos_y_max = 0,

	scream_rot_min = 0,
	scream_rot_max = 0,

	scream_scale_x_min = 0,
	scream_scale_x_max = 0,
	scream_scale_y_min = 0,
	scream_scale_y_max = 0,

	scream_pos_swap_x = false,
	scream_pos_swap_y = false,
	scream_scale_swap_x = false,
	scream_scale_swap_y = false,
	
	
	scream_pos_invert_x = false,
	scream_pos_invert_y = false,
	scream_scale_invert_x = false,
	scream_scale_invert_y = false,
	
	
	# Other stuff idk
	blend_mode = "Normal",
	visible = true,
	colored = Color.WHITE,
	tint = Color.WHITE,
	z_index = 0,
	open_eyes = true,
	open_mouth = false,
	should_blink = false,
	should_talk =  false,
	animation_speed = 1,
	hframes = 1,
	scale = Vector2(1,1),
	folder = false,
	position = Vector2.ZERO,
	rotation = 0.0,
	offset = Vector2(0,0),
	skew = Vector2(0,0),
	ignore_bounce = false,
	world_axis_movement = false,
	clip = 0,
	fade = false,
	fade_asset = false,
	fade_speed = 1.0,
	fade_speed_asset = 1.0,
	physics = true,
	advanced_lipsync = false,
	should_reset = false,
	should_reset_state = false,
	one_shot = false,
 	never_reset = false,
	rainbow = false,
	rainbow_self = false,
	rainbow_speed = 0.01,
	follow_wa_tip = false,
	tip_point = 0,
	follow_wa_mini = -180,
	follow_wa_max = 180,
	follow_mouse_velocity = false,
	static_obj = false,
	is_cycle = false,
	cycle = 0,
	pause_movement = false,
	follow_type = 15,
	follow_type2 = 15,
	follow_type3 = 15,
	snap_pos = false,
	snap_rot = false,
	snap_scale = false,
	
	follow_range = true,
	follow_strength = 0.155,
	rotation_threshold = 0.01,
	hidden_item = false,
	
	
	follow_eye = 0,
	gaze_eye = 0,
	style_eye = 0,
	
	udp_pos = 0,
	udp_rot = 0,
	udp_scale = 0,
	follow_mouth = 0,
	
	
	chain_softness = 5,
	chain_rot_min = -3.14,
	chain_rot_max = 3.14,
	bone_length = 50,
	
	mesh_phys_x = 75,
	mesh_phys_y = 75,
	
	use_object_pos = false,
	# Mouse-follow range mapping (position follow only).
	# false (default) = legacy 1.4.x rule: the Range X/Y sliders define how far
	#   the mouse must move from the screen centre to reach min/max, so min/max
	#   can be hit before the mouse reaches the screen edge.
	# true = the min/max values are only reached when the mouse touches the edge
	#   of the selected screen area.
	use_screen_edge_range = false,
	phys_eff = 25.0,
	
	can_be_hit = false,
	hit_physics = false,
	reaction_strength = 0.5,
	
	}

var reaction_config = %ReactionConfig
var modifier : Node2D = %Modifier
var modifier1 : Node2D = %Modifier1
var movements = %Movements
@export var sprite_object : Node2D
@export var grab_object : BaseButton
@export var static_collision : CollisionShape2D
var used_image_id : int = 0
var used_image_id_normal : int = 0
var referenced_data : ImageData  = null
var referenced_data_normal : ImageData = null

var tween : Tween
var tween_speaking : Tween
var tween_blinking : Tween
#Movement
var heldTicks = 0
#Wobble
var squish = 1
# Misc
var treeitem = null
var layer_color : Color = Color.BLACK
var visb
var sprite_name : String = ""
@export var states : Array = [{}]
var coord
var dragging : bool = false
var of = Vector2(0,0)

var sprite_id : float
var parent_id : float = 0
var physics_effect = 1
var glob : Vector2 = Vector2.ZERO

@export var sprite_type : String = "WiggleApp"

var img_animated : bool = false
var is_plus_first_import : bool = false
var rotated : float = 0
var flipped_h : bool = false
var flipped_v : bool = false
var is_collapsed : bool = false
var played_once : bool = false

@onready var og_glob = global_position

var dt = 0.0
var fidx = 0
# Binding storage. A chord keeps its primary event here (the last member
# pressed) and the other members in `chord_modifiers`. Any raw write to
# `saved_event` drops the chord, so a binding that lost its member list degrades
# to a plain key instead of silently keeping a stale chord.
var saved_event : InputEvent:
	get:
		return _saved_event
	set(value):
		_saved_event = value
		chord_modifiers = []
var _saved_event : InputEvent
var chord_modifiers : Array = []
# Parallel to the disappear-key action's event list: element i holds the members
# of event i (empty = plain key).
var disappear_chords : Array = []
# Index -> member array, rebuilt from disappear_chords for action queries.
var disappear_chord_map : Dictionary = {}
var is_asset : bool = false
var was_active_before : bool = true
var show_only : bool = false
var should_disappear : bool = false
var hold_to_show : bool = false
var min_duration : float = 0.0
# How long the sprite stays on screen after its own hide intent (key release, a
# toggle press or the disappear key) instead of hiding at once.
var tail_duration : float = 0.0
var cast_time : float = 0.0
var inclusive_key_check : bool = false
var saved_keys : Array = []
var disappear_keys : String = str(sprite_id) + "Disappear"
var rest_mode : int = 0
var ignore_if_rest : bool = false
var auto_show : bool = false
var auto_hide : bool = false
# Single source of truth for "this sprite is asleep", i.e. it is out of the
# visible tree because an ancestor (or itself) is hidden. Every follow /
# movement component used to keep a private copy of this recomputed by its own
# visibility_changed handler; the value was always identical, so it lives here.
var is_rest : bool = false


## Writes a binding atomically: the chord members are only ever set together
## with their primary event.
func apply_binding(p_event: InputEvent, p_members: Array = []) -> void:
	saved_event = p_event
	chord_modifiers = p_members.duplicate(true) if p_members != null else []


## Installs the per-row disappear chords and rebuilds the index map used by the
## action query.
func apply_disappear_chords(p_chords: Array) -> void:
	disappear_chords = p_chords.duplicate(true) if p_chords != null else []
	disappear_chord_map.clear()
	for i in range(disappear_chords.size()):
		var members = disappear_chords[i]
		if members is Array and not members.is_empty():
			disappear_chord_map[i] = members

var last_mouse_position : Vector2 = Vector2(0,0)
var last_dist : Vector2 = Vector2(0,0)
var old_global: Vector2 = Vector2(-999999999999,-9999999999)

var selected : bool = false

var drag_offsets = {} 

# Values sampled when an editor gesture (mouse drag, WASD nudge, wheel rotate,
# grid snap) starts. Those gestures write sprite_data -- and thus
# states[current] -- on every frame, overwriting the value that existed before
# the gesture began, so the only way Ctrl+Z can restore it is to snapshot at
# start time and hand the whole gesture to the undo stack as one entry on end.
# Up to a handful of keys per gesture: `offset()` rewrites both position and
# offset, so a single nudge has to restore both or it comes back half-undone.
# pending_record_start maps node -> Dictionary{action: start_value}.
var pending_record_actions : Array[String] = []
var pending_record_start : Dictionary = {}

var target_ik : SpriteObject = null

var hidden_target_id_check : float = -1

#region shader
# const preload: evaluated once at script load, resource is globally cached and
# shared by all 100+ instances (no per-node copy), so const is the right semantic.
const sprite_normal_shader = preload("res://Scripts/Shaders/SpriteShader.gdshader")
const sprite_add_shader = preload("res://Scripts/Shaders/SpriteAddShader.gdshader")
const sprite_sub_shader = preload("res://Scripts/Shaders/SpriteSubShader.gdshader")
const sprite_multiply_shader = preload("res://Scripts/Shaders/SpriteMultiplyShader.gdshader")
const sprite_masking_shader = preload("res://Scripts/Shaders/SpriteMaskingShader.gdshader")
# EasyBlend textures: previously preloaded inside set_blend() on every call;
# hoisted to class-level consts so each is loaded exactly once.
const blend_texture_burn = preload("res://Misc/EasyBlend/Blends/burn.png")
const blend_texture_hardmix = preload("res://Misc/EasyBlend/Blends/hardmix.png")
const blend_texture_cursed = preload("res://Misc/EasyBlend/Blends/test1.png")
const blend_texture_multiply = preload("res://Misc/EasyBlend/Blends/multiply.png")

# Idempotency short-circuit: mouth-state switches / undo-redo / batch property
# refreshes call set_blend() on every sprite; skip redundant shader writes when
# the blend has not actually changed.
var _active_blend := ""
#endregion

func get_default_object_data() -> Dictionary:
	return {}

func does_value_match_default(value: Variant, key: String) -> bool:
	if value is float:
		return is_equal_approx(value, cached_defaults[key])
	
	if value is Vector2:
		return value.is_equal_approx(cached_defaults[key])
	
	return value == cached_defaults[key]

func is_default(key: String, use_alts := true) -> bool:
	if key not in sprite_data:
		return true
	
	if key not in cached_defaults:
		return true
	
	var value = get_value(key) if use_alts else sprite_data[key]
	return does_value_match_default(value, key)

func is_all_default(key: String) -> bool:
	if key not in sprite_data:
		return true
	
	if key not in cached_defaults:
		return true
	
	for prefix: String in ["", "mo_", "scream_"]:
		if prefix and sprite_data.shared_movement:
			break
		
		var new_key := prefix + key
		var value = sprite_data[new_key]
		
		if not does_value_match_default(value, new_key):
			return false
	
	return true

func get_value(key: String) -> Variant:
	# One hash lookup instead of two: the old form did `key not in sprite_data`
	# and then `sprite_data[key]`. get_value runs ~19x per sprite per switch.
	var default = sprite_data.get(key)

	if sprite_data.shared_movement:
		return default
	
	# The mouth-variant prefix is cached on Global (Global._refresh_mouth_prefix):
	# it depends only on editing_for / mouth, never on the sprite, so the old
	# per-call property read + branch + match collapses into one member read.
	var prefix := Global.mouth_prefix
	if prefix.is_empty():
		return default
	var vkey := prefix + key
	if vkey in sprite_data:
		return sprite_data[vkey]

	return default

func set_blend(blend: String) -> void:
	if blend == _active_blend:
		return
	_active_blend = blend

	match blend:
		# TODO Completely upgrade other blend mode(SpriteShader)： Burn, HardMix, Cursed
		"Normal":
			(sprite_object.material as ShaderMaterial).shader = sprite_normal_shader
			sprite_object.material.set_shader_parameter("enabled", false)
		"Add":
			(sprite_object.material as ShaderMaterial).shader = sprite_add_shader
			sprite_object.material.set_shader_parameter("enabled", true)
			# Add is implemented by render_mode blend_add; no Blend texture needed
			# (optional texture: res://Misc/EasyBlend/Blends/add.png)
		"Subtract":
			(sprite_object.material as ShaderMaterial).shader = sprite_sub_shader
			sprite_object.material.set_shader_parameter("enabled", true)
			# Subtract is implemented by render_mode blend_sub; no Blend texture
			# needed (optional texture: res://Misc/EasyBlend/Blends/exclusion.png)
		"Multiply":
			(sprite_object.material as ShaderMaterial).shader = sprite_multiply_shader
			sprite_object.material.set_shader_parameter("enabled", true)
			# Multiply is implemented by render_mode blend_mul; no Blend texture
			# needed (optional texture: res://Misc/EasyBlend/Blends/multiply.png)
		"Burn":
			(sprite_object.material as ShaderMaterial).shader = sprite_normal_shader
			sprite_object.material.set_shader_parameter("enabled", true)
			sprite_object.material.set_shader_parameter("Blend", blend_texture_burn)
		"HardMix":
			(sprite_object.material as ShaderMaterial).shader = sprite_normal_shader
			sprite_object.material.set_shader_parameter("enabled", true)
			sprite_object.material.set_shader_parameter("Blend", blend_texture_hardmix)
		"Cursed":
			(sprite_object.material as ShaderMaterial).shader = sprite_normal_shader
			sprite_object.material.set_shader_parameter("enabled", true)
			sprite_object.material.set_shader_parameter("Blend", blend_texture_cursed)
		"Masking":
			(sprite_object.material as ShaderMaterial).shader = sprite_masking_shader
			sprite_object.material.set_shader_parameter("enabled", true)
			sprite_object.material.set_shader_parameter("Blend", blend_texture_multiply)
		_:
			# Fallback: legacy saves may carry old enum values like TR_BLEND_NORMAL;
			# render as Normal so the previous blended shader does not linger.
			(sprite_object.material as ShaderMaterial).shader = sprite_normal_shader
			sprite_object.material.set_shader_parameter("enabled", false)

func reparent_obj(parent, no_global : bool = false):
	for i in parent:
		if i.parent_id == sprite_id:
			if no_global:
				i.get_parent().remove_child(i)
				%Sprite2D.add_child(i)
			else:
				var og_pos = i.global_position
				i.get_parent().remove_child(i)
				%Sprite2D.add_child(i)
				i.global_position = og_pos
				i.visibility_changed.emit()

func image_replaced(image_date : ImageData):
	if !get_value("folder"):
		if image_date == referenced_data:
			var texture = ImageTextureLoaderManager.check_flips(image_date.runtime_texture, self)
			if sprite_object is CustomMesh:
				sprite_object.texture = texture
			else:
				sprite_object.texture.diffuse_texture = texture
			
			ImageTrimmer.set_thumbnail(treeitem)
		if image_date == referenced_data_normal:
			var texture = ImageTextureLoaderManager.check_flips(image_date.runtime_texture, self)
			sprite_object.texture.normal_texture = texture
	else:
		return

func reposition(parent):
	for i in parent:
		if i.sprite_id == parent_id:
			for state in states:
				if !state.is_empty():
					var contain = i
					var desired_global = contain.to_global(state.position)
					var desired_local = contain.to_local(desired_global)
					state.position = get_parent().to_local(desired_local)
			break

func old_reposition():
	var parent = get_parent().owner
	if parent is not SpriteObject:
		parent = Global.sprite_container

	for state in states:
		if state.has("global_position"):
			var gl = state.global_position
			state.position = parent.to_local(gl)
			state.erase("global_position")

func trigger_fade(was_visible: bool):
	if tween:
		tween.kill()
	var target = get_value("visible")
	if target:
		visible = true
		if !was_visible:
			modulate.a = 0.0
		tween = get_tree().create_tween()
		tween.tween_property(self, "modulate:a", get_value("colored").a, get_value("fade_speed"))
	else:
		if was_visible:
			modulate.a = get_value("colored").a
		tween = get_tree().create_tween()
		tween.tween_property(self, "modulate:a", 0.0, get_value("fade_speed"))
		await tween.finished
		visible = false

func fade_asset(was_visible: bool, node: Node, node_hide: Node) -> bool:
	var tween_name
	if node == %Modifier:
		tween_name = "tween_speaking"
	elif node == %Modifier1:
		tween_name = "tween_blinking"
	else:
		tween_name = "tween"
		
	var start_a = node.modulate.a
	if self[tween_name]:
		self[tween_name].kill()
	var target = !was_visible
	node_hide.visible = true  
	# The "tween" slot is the asset show/hide path: node is the actor root whose
	# modulate carries the user's colored alpha, so fade to colored.a instead of
	# overriding it (1.4.x behavior). Mouth/blink slots fade their own layer
	# nodes and must end at full opacity.
	var target_a: float = get_value("colored").a if tween_name == "tween" else 1.0
	if target:
		if start_a == target_a:
			return true
		node.modulate.a = start_a
		self[tween_name] = get_tree().create_tween()
		self[tween_name].tween_property(node, "modulate:a", target_a, get_value("fade_speed_asset") * absf(target_a - start_a))
		await self[tween_name].finished
		node.modulate.a = target_a
		return true
	else:
		if start_a == 0.0:
			return false
		node.modulate.a = start_a
		self[tween_name] = get_tree().create_tween()
		self[tween_name].tween_property(node, "modulate:a", 0.0, get_value("fade_speed_asset") * start_a)
		await self[tween_name].finished
		node_hide.visible = false
		return false

func reference_ik_target():
	for i in get_tree().get_nodes_in_group("Sprites"):
		if i.sprite_id == hidden_target_id_check:
			target_ik = i
			break

func fade_reset(node: Node = self):
	var tween_name
	if node == %Modifier:
		tween_name = "tween_speaking"
	elif node == %Modifier1:
		tween_name = "tween_blinking"
	else:
		tween_name = "tween"
	
	if self[tween_name]:
		self[tween_name].kill()
	node.modulate.a = 1.0

func sync_asset_visibility(vis: bool) -> void:
	# Single source of truth for the (modulate.a, %Sprite2D.visible) pair that
	# fade_asset's start_a short-circuit relies on. Always use this instead of
	# writing %Sprite2D.visible / was_active_before directly, otherwise a hidden
	# sprite keeps alpha=1.0 and its first fade-in gets skipped.
	%Sprite2D.visible = vis
	was_active_before = vis
	modulate.a = get_value("colored").a if vis else 0.0

## Layer-tree visibility: the persistent half. Writes the flag into the state
## data so it survives a state switch, then mirrors it on the node -- the same
## three steps the layer panel's eye button performs.
##
## Not to be confused with `sync_asset_visibility` (temporary show/hide used by
## reactions and fades) or with `ReactionConfig.sprite_hide` (a timed episode).
## A rule that should only hide the sprite until something else shows it must
## use those; this one is for "this layer is off in this state".
const EYE_OPEN := preload("res://UI/Assets/EyeButton.png")
const EYE_CLOSED := preload("res://UI/Assets/EyeButton2.png")


func set_layer_visible(p_visible: bool) -> void:
	sprite_data.visible = p_visible
	visible = p_visible
	# save_state() lives on each subclass (sprites, appendages and props each
	# store a different set of keys), so the call has to go through the method
	# table rather than a typed call.
	if has_method("save_state"):
		call("save_state", Global.current_state)
	# The layer tree keeps its own eye button, and only a click on that button
	# ever repainted it. Anything else that hides a layer (a rule, a load) used
	# to leave the icon lying about the state, so it is written from here too.
	if treeitem != null and is_instance_valid(treeitem):
		treeitem.set_button(0, 0, EYE_OPEN if p_visible else EYE_CLOSED)


func _on_visibility_changed() -> void:
	# The scene root connects its own visibility_changed to this method
	# (base_object.tscn). CanvasItem propagates that signal down the tree, so it
	# also fires when an ancestor hides / shows -- which is exactly the state
	# is_visible_in_tree() reports.
	is_rest = !is_visible_in_tree()
	if tween == null:
		return
	if is_rest:
		# Falling asleep: freeze the show/hide fade on the side it belongs to.
		# A killed tween never resumes, so its trailing write would be lost.
		tween.kill()
		modulate.a = 1.0 if was_active_before else 0.0
	elif !was_active_before and !auto_show:
		# Waking up while logically hidden. Hiding/showing a sprite only flips
		# its own %Sprite2D.visible, and children are parented under it, so an
		# ancestor coming back re-enables this whole subtree mid fade-out: the
		# sprite would be drawn again at whatever alpha its auto-hide had
		# reached (~50% for a fade half done) and only then disappear. A hidden
		# asset must stay hidden (auto_hide is sticky) unless auto_show / its
		# key brings it back, so finish the pending hide here instead.
		tween.kill()
		modulate.a = 0.0
		if sprite_object != null:
			sprite_object.visible = false

func sync_sprite_cycle_in_states():
	for s in states:
		s.is_cycle = sprite_data.is_cycle
		s.cycle = sprite_data.cycle
	bump_states_ver()

# Start recording a gesture that edits `action` (a sprite_data key such as
# "position", "rotation" or "offset"). Re-entering with the same action keeps
# the earliest snapshot, so a run of wheel ticks collapses into one undo entry.
# Adding a *different* action to a gesture already in progress does not settle
# the old one -- both keys are snapshotted and restored together, which is what
# an offset nudge needs (it moves position and offset at once).
func begin_value_record(action : String) -> void:
	if action.is_empty() or pending_record_actions.has(action):
		return
	pending_record_actions.append(action)
	if pending_record_start.is_empty():
		for s in Global.held_sprites:
			if s == null or not is_instance_valid(s):
				continue
			pending_record_start[s] = {action: s.sprite_data[action]}
	else:
		for s in pending_record_start.keys():
			if s == null or not is_instance_valid(s):
				continue
			pending_record_start[s][action] = s.sprite_data[action]

# Counterpart of begin_value_record(). The gesture is settled -- and pushed as
# ONE undo entry covering every recorded key -- only when its last action ends.
# Idempotent: a second call with nothing pending pushes nothing, which the drag
# helpers rely on since both the button-up handler and the lmb-release fallback
# fire for the same gesture.
func end_value_record(action : String) -> void:
	if action.is_empty() or not pending_record_actions.has(action) or pending_record_start.is_empty():
		return
	pending_record_actions.erase(action)
	if not pending_record_actions.is_empty():
		return
	var record_data : Array = []
	for s in pending_record_start.keys():
		if s == null or not is_instance_valid(s):
			continue
		for key in pending_record_start[s]:
			var start_value : Variant = pending_record_start[s][key]
			var end_value : Variant = s.sprite_data[key]
			if _value_unchanged(start_value, end_value):
				continue
			record_data.append({
				node = s,
				action = key,
				state = Global.current_state,
				value = start_value,
				new_val = end_value,
			})
	pending_record_start.clear()
	if record_data.is_empty():
		return
	UndoRedoManager.push_data(record_data)

static func _value_unchanged(a : Variant, b : Variant) -> bool:
	match typeof(a):
		TYPE_VECTOR2:
			return (a as Vector2).is_equal_approx(b)
		TYPE_FLOAT:
			return is_equal_approx(a as float, b as float)
	return a == b

# Thin wrappers: mouse drag is the position gesture.
func begin_drag_record() -> void:
	begin_value_record("position")

func end_drag_record() -> void:
	end_value_record("position")
