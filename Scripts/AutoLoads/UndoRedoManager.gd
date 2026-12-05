extends RefCounted
class_name UndoRedoManager

static var undo_data : Array = []
static var redo_data : Array = []

# A long editing session used to grow both stacks without bound while each
# entry keeps node references alive. The oldest entries are the least useful,
# so they are dropped from the far end.
const MAX_ENTRIES := 200

static func _append_capped(stack: Array, data) -> void:
	stack.append(data)
	while stack.size() > MAX_ENTRIES:
		stack.pop_front()

static func push_data(data : Variant = null):
	if data == null: return
	# Nothing to replay, and the dispatch below indexes data[0].
	if data is Array and data.is_empty(): return
	if data is Dictionary and data.is_empty(): return
	_append_capped(undo_data, data)
	# A new edit invalidates the redo branch; replaying it would apply a value
	# that no longer follows the current one.
	redo_data.clear()
	#print(data)

static func undo():
	if undo_data.size() == 0:
		print("no data to undo")
		return
	
	var data = undo_data.pop_back()
	if data is Array:
		if data.is_empty():
			return
		if data[0].has("node"):
			undo_action_object(data)
		elif data[0].has("layer"):
			undo_mesh_layer(data)
			
	elif data is Dictionary:
		if data.has("tree"):
			undo_tree(data)
		elif data.has("sprite_container"):
			undo_sprite_container(data)
		elif data.has("light"):
			undo_light(data)

static func redo():
	if redo_data.size() == 0:
		print("no data to redo")
		return
	
	var data = redo_data.pop_back() 
	if data is Array:
		if data.is_empty():
			return
		if data[0].has("node"):
			redo_action_object(data)
		elif data[0].has("layer"):
			redo_mesh_layer(data)
	elif data is Dictionary:
		if data.has("tree"):
			redo_tree(data)
		elif data.has("sprite_container"):
			redo_sprite_container(data)
		elif data.has("light"):
			redo_light(data)

static func undo_action_object(data):
	var pos_changed := false
	var offset_changed := false
	for dt in data:
		if dt.node == null or !is_instance_valid(dt.node): continue
		if dt.node.get_value(dt.action) == null: continue
		if  dt.node.states.is_empty() : continue
		if  dt.node.states.size() >  dt.state:
			if Global.current_state ==  dt.state:
				dt.node.sprite_data[ dt.action] = dt.value
				dt.node.save_state( dt.state)
				dt.node.get_state(dt.state)
				Global.reinfo.emit()
				# The property panel caches X/Y/offset in its own SpinBoxes and
				# nothing else refreshes them after an undo, so the numbers
				# would keep showing where the gesture ended.
				pos_changed = pos_changed or dt.action == "position"
				offset_changed = offset_changed or dt.action == "offset"
			else:
				dt.node.states[dt.state][dt.action] = dt.value
				dt.node.bump_states_ver()
	_append_capped(redo_data, data)
	_refresh_pos_spins(pos_changed, offset_changed)

static func _refresh_pos_spins(pos_changed: bool, offset_changed: bool) -> void:
	# update_offset_spins also refreshes the position spins, so it wins.
	if offset_changed:
		Global.update_offset_spins.emit()
	elif pos_changed:
		Global.update_pos_spins.emit()

static func redo_action_object(data):
	var pos_changed := false
	var offset_changed := false
	for dt in data:
		if dt.node == null or !is_instance_valid(dt.node): continue
		if dt.node.get_value(dt.action) == null: continue
		if  dt.node.states.is_empty() : continue
		if  dt.node.states.size() >  dt.state:
			if Global.current_state ==  dt.state:
				dt.node.sprite_data[ dt.action] = dt.new_val
				dt.node.save_state( dt.state)
				dt.node.get_state(dt.state)
				Global.reinfo.emit()
				pos_changed = pos_changed or dt.action == "position"
				offset_changed = offset_changed or dt.action == "offset"
			else:
				dt.node.states[dt.state][dt.action] = dt.new_val
				dt.node.bump_states_ver()
	_append_capped(undo_data, data)
	_refresh_pos_spins(pos_changed, offset_changed)

# Parenting is shared by every preset, but states[] store the local position of
# the parent that was live when the move happened. Re-express those values in the
# new parent's space so switching presets does not relocate the part.
static func restore_layer_position(sprite, old_scene_parent: Node2D, world_position: Vector2) -> void:
	if sprite == null or not is_instance_valid(sprite):
		return
	var new_scene_parent: Node2D = sprite.get_parent()
	var bumped := false
	if is_instance_valid(new_scene_parent) and is_instance_valid(old_scene_parent) and new_scene_parent != old_scene_parent:
		for state in sprite.states:
			if state.has("position"):
				state.position = new_scene_parent.to_local(old_scene_parent.to_global(state.position))
				bumped = true

	# The node keeps its world spot; the data side follows the node's new locals.
	sprite.global_position = world_position
	sprite.sprite_data.position = sprite.position
	if Global.current_state >= 0 and Global.current_state < sprite.states.size():
		var active: Dictionary = sprite.states[Global.current_state]
		# An empty slot is a layer that was never seeded yet (it is created as
		# [{}]), not "a preset without a position": get_state() fills it from
		# sprite_data, and half-filling it here would cancel that seed.
		if not active.is_empty():
			if not active.has("position") or active.position != sprite.position:
				active.position = sprite.position
				bumped = true

	# Every states[] rewrite must invalidate the identical-content cache.
	if bumped:
		sprite.bump_states_ver()
		# The property panel keeps its own X/Y SpinBoxes and nothing else
		# refreshes them after a drag settles or an undo re-parents a layer.
		Global.update_pos_spins.emit()

# The recorded index was taken with the item still in the list, so after removal
# the sibling at that index has shifted down: anchor on the one before it.
static func _restore_index(item, parent, index: int) -> void:
	var count: int = parent.get_child_count()
	if count <= 1:
		return
	index = clampi(index, 0, count - 1)
	if index == 0:
		item.move_before(parent.get_child(0))
	else:
		item.move_after(parent.get_child(index - 1))

static func undo_tree(data):
	var item = data.item
	var old_parent = data.old_parent
	var old_index = data.old_index

	if not is_instance_valid(item) or not is_instance_valid(old_parent):
		return

	# Captured before the node changes parent: states[] hold local coordinates.
	var sprite = item.get_metadata(0).sprite_object
	# The layer can be gone (deleted outside the undo stack). Touching a freed
	# instance raises before anything is restored, so drop the entry instead.
	if not is_instance_valid(sprite):
		return
	var old_scene_parent: Node2D = sprite.get_parent()
	var world_position: Vector2 = sprite.global_position

	if item.get_parent():
		item.get_parent().remove_child(item)

	old_parent.add_child(item)
	_restore_index(item, old_parent, old_index)

	if old_parent == data.tree.get_root():
		item.get_metadata(0).sprite_object.parent_id = 0
		if item.get_metadata(0).sprite_object.get_parent() != Global.sprite_container:
			item.get_metadata(0).sprite_object.get_parent().remove_child(item.get_metadata(0).sprite_object)
			Global.sprite_container.add_child(item.get_metadata(0).sprite_object)
	else:
		if item.get_metadata(0).sprite_object.get_parent() != old_parent.get_metadata(0).sprite_object.get_node("%Sprite2D"):
			item.get_metadata(0).sprite_object.get_parent().remove_child(item.get_metadata(0).sprite_object)
			old_parent.get_metadata(0).sprite_object.get_node("%Sprite2D").add_child(item.get_metadata(0).sprite_object)
			item.get_metadata(0).sprite_object.parent_id = old_parent.get_metadata(0).sprite_object.sprite_id
	restore_layer_position(sprite, old_scene_parent, world_position)
	_append_capped(redo_data, data)
	Global.reinfo.emit()

static func redo_tree(data):
	var item = data.item
	var new_parent = data.new_parent
	var new_index = data.new_index
	if not is_instance_valid(item) or not is_instance_valid(new_parent):
		return
	var sprite = item.get_metadata(0).sprite_object
	if not is_instance_valid(sprite):
		return
	var old_scene_parent: Node2D = sprite.get_parent()
	var world_position: Vector2 = sprite.global_position
	if item.get_parent():
		item.get_parent().remove_child(item)
	new_parent.add_child(item)
	_restore_index(item, new_parent, new_index)
	if new_parent == data.tree.get_root():
		item.get_metadata(0).sprite_object.parent_id = 0
		if item.get_metadata(0).sprite_object.get_parent() != Global.sprite_container:
			item.get_metadata(0).sprite_object.get_parent().remove_child(item.get_metadata(0).sprite_object)
			Global.sprite_container.add_child(item.get_metadata(0).sprite_object)
	else:
		if item.get_metadata(0).sprite_object.get_parent() != new_parent.get_metadata(0).sprite_object.get_node("%Sprite2D"):
			item.get_metadata(0).sprite_object.get_parent().remove_child(item.get_metadata(0).sprite_object)
			new_parent.get_metadata(0).sprite_object.get_node("%Sprite2D").add_child(item.get_metadata(0).sprite_object)
			item.get_metadata(0).sprite_object.parent_id = new_parent.get_metadata(0).sprite_object.sprite_id
		
	restore_layer_position(sprite, old_scene_parent, world_position)
	_append_capped(undo_data, data)
	Global.reinfo.emit()

static func undo_sprite_container(data):
	match data.action:
		"bounce_state":
			if Global.current_state == data.state:
				data.sprite_container.bounce_state = data.value
				Global.sprite_container.save_state(Global.current_state)
				Global.update_anim.emit()
			else:
				if !Global.settings_dict.states.is_empty():
					if Global.settings_dict.states.size() > data.state:
						Global.settings_dict.states[data.state].bounce_state =  data.value
			
		"blink_chance":
			if Global.current_state == data.state:
				Global.settings_dict.blink_chance = data.value
			else:
				if !Global.settings_dict.states.is_empty():
					if Global.settings_dict.states.size() > data.state:
						Global.settings_dict.states[data.state].blink_chance =  data.value
			
		"should_squish":
			if Global.current_state == data.state:
				data.sprite_container.should_squish = data.value
				Global.sprite_container.save_state(Global.current_state)
				Global.update_anim.emit()
			else:
				if !Global.settings_dict.states.is_empty():
					if Global.settings_dict.states.size() > data.state:
						Global.settings_dict.states[data.state].should_squish =  data.value
		"blink_speed":
			Global.settings_dict.blink_speed = data.value
		"squish_amount":
			if Global.current_state == data.state:
				data.sprite_container.squish_amount = data.value
				Global.sprite_container.save_state(Global.current_state)
				Global.update_anim.emit()
			else:
				if !Global.settings_dict.states.is_empty():
					if Global.settings_dict.states.size() > data.state:
						Global.settings_dict.states[data.state].squish_amount =  data.value
		"current_mc_anim":
			if Global.current_state == data.state:
				data.sprite_container.current_mc_anim = data.value
				Global.sprite_container.save_state(Global.current_state)
				Global.update_anim.emit()
			else:
				if !Global.settings_dict.states.is_empty():
					if Global.settings_dict.states.size() > data.state:
						Global.settings_dict.states[data.state].current_mc_anim =  data.value
		"current_mo_anim":
			if Global.current_state == data.state:
				data.sprite_container.current_mo_anim = data.value
				Global.sprite_container.save_state(Global.current_state)
				Global.update_anim.emit()
			else:
				if !Global.settings_dict.states.is_empty():
					if Global.settings_dict.states.size() > data.state:
						Global.settings_dict.states[data.state].current_mo_anim =  data.value
	# Undo and redo are reciprocal: without this the entry is lost after one step.
	_append_capped(redo_data, data)

static func redo_sprite_container(data):
	match data.action:
		"bounce_state":
			if Global.current_state == data.state:
				data.sprite_container.bounce_state = data.new_val
				Global.sprite_container.save_state(Global.current_state)
				Global.update_anim.emit()
			else:
				if !Global.settings_dict.states.is_empty():
					if Global.settings_dict.states.size() > data.state:
						Global.settings_dict.states[data.state].bounce_state =  data.new_val
			
		"blink_chance":
			if Global.current_state == data.state:
				data.sprite_container.blink_chance = data.new_val
				Global.sprite_container.save_state(Global.current_state)
				Global.update_anim.emit()
			else:
				if !Global.settings_dict.states.is_empty():
					if Global.settings_dict.states.size() > data.state:
						Global.settings_dict.states[data.state].blink_chance =  data.new_val
			
		"should_squish":
			if Global.current_state == data.state:
				data.sprite_container.should_squish = data.new_val
				Global.sprite_container.save_state(Global.current_state)
				Global.update_anim.emit()
			else:
				if !Global.settings_dict.states.is_empty():
					if Global.settings_dict.states.size() > data.state:
						Global.settings_dict.states[data.state].should_squish =  data.new_val
		"blink_speed":
			Global.settings_dict.blink_speed = data.new_val
		"squish_amount":
			if Global.current_state == data.state:
				data.sprite_container.squish_amount = data.new_val
				Global.sprite_container.save_state(Global.current_state)
				Global.update_anim.emit()
			else:
				if !Global.settings_dict.states.is_empty():
					if Global.settings_dict.states.size() > data.state:
						Global.settings_dict.states[data.state].squish_amount =  data.new_val
		"current_mc_anim":
			if Global.current_state == data.state:
				data.sprite_container.current_mc_anim = data.new_val
				Global.sprite_container.save_state(Global.current_state)
				Global.update_anim.emit()
			else:
				if !Global.settings_dict.states.is_empty():
					if Global.settings_dict.states.size() > data.state:
						Global.settings_dict.states[data.state].current_mc_anim =  data.new_val
		"current_mo_anim":
			if Global.current_state == data.state:
				data.sprite_container.current_mo_anim = data.new_val
				Global.sprite_container.save_state(Global.current_state)
				Global.update_anim.emit()
			else:
				if !Global.settings_dict.states.is_empty():
					if Global.settings_dict.states.size() > data.state:
						Global.settings_dict.states[data.state].current_mo_anim =  data.new_val
	_append_capped(undo_data, data)

static func undo_mesh_layer(data):
	for lyr in data:
		if lyr.layer == null or !is_instance_valid(lyr.layer):
			continue
		
		match lyr.action:
			"stiffness":
				lyr.layer.stiffness = lyr.value
			"damping":
				lyr.layer.damping = lyr.value
			"mass":
				lyr.layer.mass = lyr.value
			"follow_lerp":
				lyr.layer.follow_lerp = lyr.value
			"noise_speed":
				lyr.layer.noise_speed = lyr.value
			"noise_scale":
				lyr.layer.noise_scale = lyr.value
			"sine_speed":
				lyr.layer.sine_speed = lyr.value
			"sine_amp":
				lyr.layer.sine_amplitude = lyr.value
			"motion":
				lyr.layer.motion = lyr.value
			"target_strength":
				lyr.layer.target_strength = lyr.value
			
	Global.reinfo.emit()
	_append_capped(redo_data, data)

static func redo_mesh_layer(data):
	for lyr in data:
		if lyr.layer == null or !is_instance_valid(lyr.layer):
			continue
		
		match lyr.action:
			"stiffness":
				lyr.layer.stiffness = lyr.new_val
			"damping":
				lyr.layer.damping = lyr.new_val
			"mass":
				lyr.layer.mass = lyr.new_val
			"follow_lerp":
				lyr.layer.follow_lerp = lyr.new_val
			"noise_speed":
				lyr.layer.noise_speed = lyr.new_val
			"noise_scale":
				lyr.layer.noise_scale = lyr.new_val
			"sine_speed":
				lyr.layer.sine_speed = lyr.new_val
			"sine_amp":
				lyr.layer.sine_amplitude = lyr.new_val
			"motion":
				lyr.layer.motion = lyr.new_val
			"target_strength":
				lyr.layer.target_strength = lyr.new_val
			
	Global.reinfo.emit()
	_append_capped(undo_data, data)

static func undo_light(data):
	match data.action:
		"visible":
			if Global.current_state == data.state:
				data.light.visible = data.value
				data.light.save_state(Global.current_state)
				Global.update_anim.emit()
			else:
				if !Global.settings_dict.light_states.is_empty():
					if Global.settings_dict.light_states.size() > data.state:
						Global.settings_dict.light_states[data.state].visible =  data.value
		"energy":
			if Global.current_state == data.state:
				data.light.energy = data.value
				data.light.save_state(Global.current_state)
				Global.update_anim.emit()
			else:
				if !Global.settings_dict.light_states.is_empty():
					if Global.settings_dict.light_states.size() > data.state:
						Global.settings_dict.light_states[data.state].energy =  data.value
		"color":
			if Global.current_state == data.state:
				data.light.color = data.value
				data.light.save_state(Global.current_state)
				Global.update_anim.emit()
			else:
				if !Global.settings_dict.light_states.is_empty():
					if Global.settings_dict.light_states.size() > data.state:
						Global.settings_dict.light_states[data.state].color =  data.value
		"global_position":
			if Global.current_state == data.state:
				data.light.global_position = data.value
				data.light.save_state(Global.current_state)
				Global.update_anim.emit()
			else:
				if !Global.settings_dict.light_states.is_empty():
					if Global.settings_dict.light_states.size() > data.state:
						Global.settings_dict.light_states[data.state].global_position =  data.value
		"scale":
			if Global.current_state == data.state:
				data.light.scale = data.value
				data.light.save_state(Global.current_state)
				Global.update_anim.emit()
			else:
				if !Global.settings_dict.light_states.is_empty():
					if Global.settings_dict.light_states.size() > data.state:
						Global.settings_dict.light_states[data.state].scale =  data.value
		"blend":
			if Global.current_state == data.state:
				data.light.blend = data.value
				data.light.save_state(Global.current_state)
				Global.update_anim.emit()
			else:
				if !Global.settings_dict.light_states.is_empty():
					if Global.settings_dict.light_states.size() > data.state:
						Global.settings_dict.light_states[data.state].blend =  data.value
	_append_capped(redo_data, data)

static func redo_light(data):
	match data.action:
		"visible":
			if Global.current_state == data.state:
				data.light.visible = data.new_val
				data.light.save_state(Global.current_state)
				Global.update_anim.emit()
			else:
				if !Global.settings_dict.light_states.is_empty():
					if Global.settings_dict.light_states.size() > data.state:
						Global.settings_dict.light_states[data.state].visible =  data.new_val
		"energy":
			if Global.current_state == data.state:
				data.light.energy = data.new_val
				data.light.save_state(Global.current_state)
				Global.update_anim.emit()
			else:
				if !Global.settings_dict.light_states.is_empty():
					if Global.settings_dict.light_states.size() > data.state:
						Global.settings_dict.light_states[data.state].energy =  data.new_val
		"color":
			if Global.current_state == data.state:
				data.light.color = data.new_val
				data.light.save_state(Global.current_state)
				Global.update_anim.emit()
			else:
				if !Global.settings_dict.light_states.is_empty():
					if Global.settings_dict.light_states.size() > data.state:
						Global.settings_dict.light_states[data.state].color =  data.new_val
		"global_position":
			if Global.current_state == data.state:
				data.light.global_position = data.new_val
				data.light.save_state(Global.current_state)
				Global.update_anim.emit()
			else:
				if !Global.settings_dict.light_states.is_empty():
					if Global.settings_dict.light_states.size() > data.state:
						Global.settings_dict.light_states[data.state].global_position =  data.new_val
		"scale":
			if Global.current_state == data.state:
				data.light.scale = data.new_val
				data.light.save_state(Global.current_state)
				Global.update_anim.emit()
			else:
				if !Global.settings_dict.light_states.is_empty():
					if Global.settings_dict.light_states.size() > data.state:
						Global.settings_dict.light_states[data.state].scale =  data.new_val
		"blend":
			if Global.current_state == data.state:
				data.light.blend = data.new_val
				data.light.save_state(Global.current_state)
				Global.update_anim.emit()
			else:
				if !Global.settings_dict.light_states.is_empty():
					if Global.settings_dict.light_states.size() > data.state:
						Global.settings_dict.light_states[data.state].blend =  data.new_val
	_append_capped(undo_data, data)
