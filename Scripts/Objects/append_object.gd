extends SpriteObject


var smooth_rot = 0.0
var smooth_glob = Vector2(0.0,0.0)

func get_default_object_data() -> Dictionary:
	return {
		wiggle_segm = 5,
		wiggle_curve = 0,
		wiggle_stiff = 20,
		wiggle_max_angle = 0.5,
		wiggle_physics_stiffness = 2.5,
		wiggle_gravity = Vector2(0,0),
		wiggle_closed_loop = false,
		width = 80,
		segm_length = 30,
		subdivision = 5,
		auto_wag = false,
		wag_mini = -180,
		wag_max = 180,
		wag_speed = 0.5,
		wag_freq = 0.02,
		
		max_angular_momentum = 15,
		damping = 5,
		comeback_speed = 0.419,
		flip_h = false,
		flip_v = false,
		
		tile = 2,
		anchor_id = null,
		keep_length_anchor = false,
		appendage_angle = 0.0,
		max_anchor_stretch = 999999.0,
		mirror_anchor_movement_h = false,
		mirror_anchor_movement_v = false,
		sync_appendage = null
	}

func _init() -> void:
	cached_defaults = DEFAULT_DATA.merged(get_default_object_data(), true)
	sprite_data = cached_defaults.duplicate(true)

func _ready():
	Global.image_replaced.connect(image_replaced)
	Global.reparent_objects.connect(reparent_obj)
	Global.reparent_objects.connect(set_anchor_sprite)
	update_wiggle_parts()
	Global.reinfo.connect(sel)
	Global.deselect.connect(desel)
	grab_object.button_down.connect(_on_grab_button_down)
	grab_object.button_up.connect(_on_grab_button_up)
	Global.reinfo.connect(update_wiggle_parts)
	await get_tree().create_timer(0.1).timeout
	if sprite_object == null or static_collision == null: return
	static_collision.shape.radius = 250
	if sprite_object.texture:
		var w : float = float(sprite_object.texture.get_width())
		var h : float = float(sprite_object.texture.get_height())
		if w > 0 && h > 0:
			var r : float = min(w, h)
			static_collision.shape.radius = Vector2(r, r).length()*0.5


func sel():
	if self in Global.held_sprites:
		selected = true
		%Origin.show()
		%Grab.stretch_mode = TextureButton.StretchMode.STRETCH_KEEP
		%Grab.texture_normal.width =  %Sprite2D.texture.get_image().get_size().x/2
		%Grab.texture_normal.height = get_value("width")
		%Grab.anchors_preset = Control.LayoutPreset.PRESET_FULL_RECT
		%Grab.position.x -= %Grab.texture_normal.width/2
	else:
		%Origin.hide()
		desel()

func desel():
	%Origin.hide()
	selected = false

func correct_sprite_size(ret : bool = false):
	var w = sprite_object.texture.get_image().get_size().y / 0.98
	var l = sprite_object.texture.get_image().get_size().x / 5
	
	sprite_data.width = w
	sprite_data.segm_length = l
	if ret:
		return [w, l]

func _physics_process(_delta: float) -> void:
	if selected:
		%Grab.mouse_filter = Control.MouseFilter.MOUSE_FILTER_PASS
		%Selection.show()
	else:
		%Grab.mouse_filter = Control.MouseFilter.MOUSE_FILTER_IGNORE
		%Selection.hide()
	#	%Origin.mouse_filter = 2
	if dragging:
		var mouse_pos = get_parent().to_local(get_global_mouse_position())
		for s in Global.held_sprites:
			s.position = mouse_pos - drag_offsets[s]
			s.sprite_data.position = s.position
			s.save_state(Global.current_state)
		Global.update_pos_spins.emit()
	
	
	if !Global.static_view:
		if get_value("auto_wag"):
			sprite_object.curvature = clamp(sin(Global.tick*(get_value("wag_freq")))*get_value("wag_speed"), deg_to_rad(get_value("wag_mini")), deg_to_rad(get_value("wag_max")))
	else:
		if get_value("auto_wag"):
			sprite_object.curvature = 0.0
		
	%Grab.anchors_preset = Control.LayoutPreset.PRESET_FULL_RECT

func wiggle_sprite():
	var wiggle_val = sin(Global.tick*get_value("wiggle_freq"))*get_value("wiggle_amp")
	if get_value("wiggle_physics"):
		if get_parent() is Sprite2D or get_parent() is WigglyAppendage2D:
			var c_parent = get_parent().owner
			var c_parrent_length = (c_parent.glob.y - c_parent.dragger.global_position.y)
			wiggle_val = wiggle_val + (c_parrent_length/10)
		
		
	sprite_object.material.set_shader_parameter("rotation", wiggle_val )

func save_state(id):
	# See sprite_object.gd save_state for why the version moves before the
	# unchanged-content return.
	data_ver += 1
	# Skip the copy when nothing changed (editor-side safety net; see
	# sprite_object.gd save_state for the measurement behind this).
	if id >= 0 and id < states.size() and states[id] == sprite_data:
		return
	states[id] = sprite_data.duplicate()
	bump_states_ver()

# Side-effect half of get_state(); see sprite_object.gd apply_state_side_effects
# for why it is safe to run this instead of the full get_state().
# MUST stay in sync with get_state(): each item below also lives there.
func apply_state_side_effects(id) -> void:
	if id < 0 or id >= states.size(): return
	if (states[id] as Dictionary).is_empty():
		states[id] = sprite_data.duplicate(true)
		bump_states_ver()
		return
	if get_value("should_reset_state"):
		reaction_config.reset_anim()
	if !get_value("should_blink"):
		modifier1.show()
	else:
		reaction_config.update_to_mode_change(Global.mode)
	update_wiggle_parts()

func get_state(id):
	if not states[id].is_empty():
		var dict = states[id]
		sprite_data.merge(dict, true)
		data_ver += 1
		# Guarded writes: with physics interpolation on, every redundant write
		# marks the CanvasItem dirty (measured as the dominant cost of a state
		# switch on a big model).
		var want_z : int = get_value("z_index")
		if modifier1.z_index != want_z:
			modifier1.z_index = want_z
		var want_colored : Color = get_value("colored")
		if modulate != want_colored:
			modulate = want_colored
		var want_tint : Color = get_value("tint")
		if sprite_object.self_modulate != want_tint:
			sprite_object.self_modulate = want_tint
	#	global_position = get_value("global_position")
		if get_value("should_reset_state"):
			reaction_config.reset_anim()
	
		var old_glob = global_position
		apply_transform()
		
		var drag_snap = get_value("drag_snap")
		if (global_position - old_glob).length() > drag_snap && drag_snap != 999999.0:
			modifier.global_position = modifier1.global_position
			%Dragger.global_position = %Modifier.global_position
		
		
		var want_offset : Vector2 = get_value("offset")
		if sprite_object.position != want_offset:
			sprite_object.position = want_offset
		var want_scale := Vector2(
			-1.0 if get_value("flip_h") else 1.0,
			-1.0 if get_value("flip_v") else 1.0)
		if sprite_object.scale != want_scale:
			sprite_object.scale = want_scale
		
		sprite_object.closed = get_value("wiggle_closed_loop")
		sprite_object.gravity = get_value("wiggle_gravity")
		
		sprite_object.texture_mode = get_value("tile")
		match get_value("tile"):
			0:
				sprite_object.texture_repeat = CanvasItem.TEXTURE_REPEAT_DISABLED
			1:
				sprite_object.texture_repeat = CanvasItem.TEXTURE_REPEAT_ENABLED
			2:
				sprite_object.texture_repeat = CanvasItem.TEXTURE_REPEAT_DISABLED
		
		sprite_object.keep_length = get_value("keep_length_anchor")
		var want_hit : bool = get_value("can_be_hit")
		var want_disabled := not want_hit
		if static_collision.disabled != want_disabled:
			static_collision.disabled = want_disabled
		var hit_detect : Node = %HitDetection
		if hit_detect.get_collision_layer_value(2) != want_hit:
			hit_detect.set_collision_layer_value(2, want_hit)
		
		
		var want_clip : int = get_value("clip")
		if sprite_object.get_clip_children_mode() != want_clip:
			sprite_object.set_clip_children_mode(want_clip)
		
		if !get_value("should_blink"):
			modifier1.show()
		else:
			reaction_config.update_to_mode_change(Global.mode)
			
		if get_value("fade"):
			trigger_fade(visible)
		else:
			var want_a : float = get_value("colored").a
			if modulate.a != want_a:
				modulate.a = want_a
			var want_visible : bool = get_value("visible")
			if visible != want_visible:
				visible = want_visible
			
		update_wiggle_parts()
		set_anchor_sprite()
		set_blend(get_value("blend_mode"))
		if get_value("one_shot"):
			if referenced_data.is_apng:
				%AnimatedSpriteTexture.index = 0
				%AnimatedSpriteTexture.proper_apng_one_shot()
			
		if !get_value("cycle") in range(Global.settings_dict.cycles.size() + 1):
			sprite_data.cycle = 0
			
		if !get_value("should_blink"):
			%Modifier1.modulate.a = 1
			%Modifier1.show()
	elif states[id].is_empty():
		# See sprite_object.gd get_state(): empty slot = seed and re-enter, so the
		# node-side offset is applied instead of skipped.
		states[id] = sprite_data.duplicate(true)
		bump_states_ver()
		get_state(id)

func set_anchor_sprite(_placeholder = null):
	if get_value("anchor_id") == null:
		sprite_object.anchor_target = null
	else:
		for i in Global.get_tree().get_nodes_in_group("Sprites"):
			if i.sprite_id == get_value("anchor_id"):
				sprite_object.anchor_target = i.get_node("%Sprite2D")
				return
			else:
				sprite_object.anchor_target = null
				
	if get_value("sync_appendage") == null:
		sprite_object.sync_appendage = null
	else:
		for i in Global.get_tree().get_nodes_in_group("Sprites"):
			if i.sprite_id == get_value("sync_appendage"):
				if i.get_node("%Sprite2D") is WigglyAppendage2D:
					sprite_object.sync_appendage = i.get_node("%Sprite2D")
				else:
					sprite_object.sync_appendage = null
				return
			else:
				sprite_object.sync_appendage = null

func update_wiggle_parts():
	if sprite_object.segment_count != get_value("wiggle_segm"):
		sprite_object.segment_count = get_value("wiggle_segm")
	if sprite_object.curvature != get_value("wiggle_curve"):
		sprite_object.curvature = get_value("wiggle_curve")
	if sprite_object.stiffness != get_value("wiggle_stiff"):
		sprite_object.stiffness = get_value("wiggle_stiff")
	if sprite_object.max_angle != get_value("wiggle_max_angle"):
		sprite_object.max_angle = get_value("wiggle_max_angle")

	if sprite_object.width != get_value("width"):
		sprite_object.width = get_value("width")
	if sprite_object.segment_length != get_value("segm_length"):
		sprite_object.segment_length = get_value("segm_length")
	if sprite_object.subdivision!= get_value("subdivision"):
		sprite_object.subdivision = get_value("subdivision")
		
	if sprite_object.comeback_speed!= get_value("comeback_speed"):
		sprite_object.comeback_speed = get_value("comeback_speed")
		
	if sprite_object.max_angular_momentum!= get_value("max_angular_momentum"):
		sprite_object.max_angular_momentum = get_value("max_angular_momentum")
		
	if sprite_object.damping!= get_value("damping"):
		sprite_object.damping = get_value("damping")
		
	if sprite_object.rest_direction_angle!= get_value("appendage_angle"):
		sprite_object.rest_direction_angle = get_value("appendage_angle")
		
	if sprite_object.max_length_stretch!= get_value("max_anchor_stretch"):
		sprite_object.max_length_stretch = get_value("max_anchor_stretch")
		
	if sprite_object.mirror_anchor_movement_h!= get_value("mirror_anchor_movement_h"):
		sprite_object.mirror_anchor_movement_h = get_value("mirror_anchor_movement_h")
		
	if sprite_object.mirror_anchor_movement_v!= get_value("mirror_anchor_movement_v"):
		sprite_object.mirror_anchor_movement_v = get_value("mirror_anchor_movement_v")

	if sprite_object.keep_length!= get_value("keep_length_anchor"):
		sprite_object.keep_length = get_value("keep_length_anchor")
		
	if sprite_object.closed!= get_value("wiggle_closed_loop"):
		sprite_object.closed = get_value("wiggle_closed_loop")

	if sprite_object.texture_mode!= get_value("tile"):
		sprite_object.texture_mode = get_value("tile")
	if sprite_object.gravity!= get_value("wiggle_gravity"):
		sprite_object.gravity = get_value("wiggle_gravity")

func check_talk():
	if get_value("should_talk"):
		if get_value("open_mouth"):
			%Rotation.hide()
		else:
			%Rotation.show()

func _on_grab_button_down():
	if selected:
		if not Input.is_action_pressed("ctrl"):
			dragging = true
			drag_offsets.clear()
			var mouse_pos = get_parent().to_local(get_global_mouse_position())
			for s in Global.held_sprites:
				drag_offsets[s] = mouse_pos - s.position
			begin_drag_record()

func _on_grab_button_up():
	if selected:
		dragging = false
		save_state(Global.current_state)
		end_drag_record()

func _input(event: InputEvent) -> void:
	if event.is_action_released("lmb"):
		if selected && dragging:
			save_state(Global.current_state)
			dragging = false
			end_drag_record()

func apply_transform():
	var want_pos : Vector2 = get_value("position")
	var want_rot : float = get_value("rotation")
	var want_scale : Vector2 = get_value("scale")
	var want_skew : Vector2 = get_value("skew")
	# Value-guarded for the same reason as sprite_object.gd: the engine's Node2D
	# transform setters have no guard, so an unchanged transform would still cost
	# seven dirty-marking writes per object per state switch.
	var want := Transform2D(want_rot, want_scale, 0.0, want_pos)
	want.x = want.x.rotated(deg_to_rad(want_skew.x))
	want.y = want.y.rotated(deg_to_rad(want_skew.y))
	if transform == want:
		return
	skew = 0.0
	position = want_pos
	rotation = want_rot
	scale = want_scale
	transform.x = transform.x.rotated(deg_to_rad(want_skew.x))
	transform.y = transform.y.rotated(deg_to_rad(want_skew.y))
