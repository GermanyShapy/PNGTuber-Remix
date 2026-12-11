extends Node
class_name StateUI

var state_button  = preload("res://UI/StateButton/state_button.tscn")
static var is_showing_state_remap_popup = false
# Called when the node enters the scene tree for the first time.
func _ready():
	Global.delete_states.connect(delete_all_states)
	Global.remake_states.connect(update_states)
	Global.reset_states.connect(initial_state)
	Global.remake_for_plus.connect(plus_import)
	# The state can also change from outside this panel (a blueprint rule, the
	# websocket, a load). Without this the highlight kept pointing at whatever
	# slot was clicked last, and the panel disagreed with the model.
	Global.animation_state.connect(_on_state_applied)
	delete_all_states()
	initial_state()


func _on_state_applied(p_state: int) -> void:
	if StateButton.selected_state != null and is_instance_valid(StateButton.selected_state) \
			and StateButton.selected_state.state == p_state:
		return
	var box := get_node_or_null("%StateButtons")
	if box == null:
		return
	for child in box.get_children():
		if not is_instance_valid(child) or child.is_queued_for_deletion():
			continue
		if child.state == p_state:
			child.select_state()
			return

func initial_state():
		
	add_state()

func _on_delete_state_pressed():
	if Global.settings_dict.states.size() > 1:
		
		# Only buttons that will still exist next frame: the group keeps nodes
		# that are queued for deletion, and indexing into that list would delete
		# the same state twice while leaving its button alive.
		var state_btn : Array = []
		for b in get_tree().get_nodes_in_group("StateButtons"):
			if is_instance_valid(b) and not b.is_queued_for_deletion():
				state_btn.append(b)
		# current_state can outlive its slot (a stale hotkey or a coalesced
		# switch); an index past the end must not delete the wrong state.
		var slot : int = Global.current_state
		if slot < 0 or slot >= state_btn.size() or slot >= Global.settings_dict.states.size():
			slot = 0
		
		InputMap.erase_action(state_btn[slot].input_key)
		state_btn[slot].erase_actions()
		
		# The node keeps ticking until it is actually freed at the end of the
		# frame; its stale state index would drive one more switch.
		state_btn[slot].set_physics_process(false)
		state_btn[slot].queue_free()

		Global.settings_dict.states.remove_at(slot)
		Global.settings_dict.light_states.remove_at(slot)
		
		
		
		var sprites = get_tree().get_nodes_in_group("Sprites")
		for i in sprites:
			if slot < i.states.size():
				i.states.remove_at(slot)
			# Removal renumbers the later slots: cached verdicts now point elsewhere.
			i.bump_states_ver()
		
		Global.current_state = 0
		# Slots shifted: a pin would now name a different state.
		StateButton.pinned_state = -1
		# The freed button stays in the group until the frame ends, so asking for
		# the first member of the group would re-select the node we just deleted
		# and leave selected_state pointing at a dead object.
		var first_live : StateButton = null
		for btn in get_tree().get_nodes_in_group("StateButtons"):
			if is_instance_valid(btn) and not btn.is_queued_for_deletion():
				first_live = btn
				break
		if first_live != null:
			first_live.select_state()
		Global.load_sprite_states(Global.current_state)
		
	update_state_numbering()

func update_state_numbering():
	# Renumbering must be immediate: while it waited, every later button kept
	# its old index and a click in that window fed an out-of-range id into
	# Global.get_sprite_states(). Walking the container also skips the button
	# that is still awaiting deletion, which get_index() would count.
	var box := get_node_or_null("%StateButtons")
	if box == null:
		return
	var number : int = 0
	for i in box.get_children():
		if not is_instance_valid(i) or i.is_queued_for_deletion():
			continue
		i.state = number
		number += 1

func _on_add_state_pressed():
	add_state()
	var new_state: int = Global.settings_dict.states.size() - 1
	for sprite in get_tree().get_nodes_in_group("Sprites"):
		# Only the freshly added slot: a sprite carrying extra slots (state count
		# mismatch) must not have an older preset overwritten by this click.
		if new_state < 0 or new_state >= sprite.states.size():
			continue
		if not (sprite.states[new_state] as Dictionary).is_empty():
			continue
		# Capture the visible layer position before the new preset is applied:
		# the data model can lag the node (mouth-variant keys), and a stale
		# value would fling the part the first time this preset is shown.
		sprite.save_state(new_state)
		if (sprite.states[new_state].position as Vector2) != sprite.position:
			sprite.states[new_state].position = sprite.position
			# save_state bumped before this write: the cache must see the final
			# content, or a switch may take the identical-state shortcut.
			sprite.bump_states_ver()
	Global.load_sprite_states(new_state)

func delete_all_states():
	var state_btn  = get_tree().get_nodes_in_group("StateButtons")
		
	for i in state_btn:
		if InputMap.has_action(i.input_key):
			InputMap.erase_action(i.input_key)
		i.erase_actions()
		
	for i in state_btn:
		# Stop polling before the free: the node survives the rest of the frame
		# and would otherwise drive a switch against a cleared state list.
		i.set_physics_process(false)
		i.queue_free()
		
	Global.settings_dict.states = []
	# Kept index-parallel with states: the old [{}] seed left light_states one
	# slot longer than states for the whole session, so light_info could be read
	# at an index that has no state behind it.
	Global.settings_dict.light_states = []
	# Every index is about to be reassigned; a pin from the previous model would
	# point at whatever state happens to sit on that number now.
	StateButton.pinned_state = -1

func plus_import():
	for i in 9:
		add_state()

## Buttons that will still exist next frame. The group keeps nodes that are
## only queued for deletion, so counting the group right after a delete would
## report one slot too many and push every sprite one state out of range.
func _live_state_count() -> int:
	var n : int = 0
	for b in get_tree().get_nodes_in_group("StateButtons"):
		if is_instance_valid(b) and not b.is_queued_for_deletion():
			n += 1
	return n

func add_state():
	var button = state_button.instantiate()
	var state_count = Global.settings_dict.states.size()
	button.state = state_count
	button.text = str(state_count + 1) 
	%StateButtons.add_child(button)
	InputMap.add_action(button.input_key)
	
	Global.settings_dict.states.append({
	mouth_closed = 0,
	mouth_open = 3,
	current_mc_anim = "Idle",
	current_mo_anim = "One Bounce",
	})
	
	Global.settings_dict.light_states.append({})
	
	state_count = _live_state_count()
	_resize_sprite_states(state_count)


## Keeps every sprite index-parallel with the buttons. Appending the difference
## only worked in one direction: a sprite with extra slots grew further on every
## call, so the offsets drifted apart instead of converging.
func _resize_sprite_states(state_count: int, pad_from_data := false) -> void:
	for i in get_tree().get_nodes_in_group("Sprites"):
		if i.states.size() == state_count:
			continue
		while i.states.size() < state_count:
			# Array.resize() pads with null, and a null slot has no keys.
			i.states.append(i.sprite_data.duplicate(true) if pad_from_data else {})
		i.states.resize(state_count)
		i.bump_states_ver()


func update_states(states):
	var states_size = states.size()
	for l in states_size:
		var button = state_button.instantiate()
		button.state = l 
		button.text = str(l + 1)
		%StateButtons.add_child(button)
		InputMap.add_action(button.input_key)
	# Count once, after every button exists: counting inside the loop rescanned
	# the group once per state and padded the sprites with a stale number.
	var state_count = _live_state_count()
	_resize_sprite_states(state_count)

func _on_duplicate_state_pressed() -> void:
	# Nothing to copy from before the first state exists (reset / mid-load).
	if Global.settings_dict.states.is_empty():
		return
	var button = state_button.instantiate()
	var state_count = Global.settings_dict.states.size()
	button.state = state_count
	button.text = str(state_count + 1) 
	%StateButtons.add_child(button)
	InputMap.add_action(button.input_key)
	
	# Duplicating reads the selected slot; a stale selection past the end would
	# raise instead of copying, so fall back to the first one.
	var src : int = Global.current_state
	if src < 0 or src >= Global.settings_dict.states.size():
		src = 0
	
	Global.settings_dict.states.append(Global.settings_dict.states[src].duplicate(true))
	
	if src < Global.settings_dict.light_states.size():
		Global.settings_dict.light_states.append(Global.settings_dict.light_states[src].duplicate(true))
	else:
		Global.settings_dict.light_states.append({})
	
	state_count = _live_state_count()
	# A duplicated state is a copy of the live sprite data, not a blank slot.
	_resize_sprite_states(state_count, true)


func _on_state_remap_pressed() -> void:
	if StateButton.selected_state != null && is_instance_valid(StateButton.selected_state):
		%StateName.text = StateButton.selected_state.state_name
		%StateHoldToShowCheck.set_pressed(StateButton.selected_state.state_hold_to_show)
		%StateInclusiveKeyCheckCheck.set_pressed(StateButton.selected_state.state_inclusive_key_check)
	%StateButtonHbox.get_node("StateRemapButton").update_key_text()
	for row in [%CustomKeyUp, %CustomKeyDown, %CustomKeyLeft, %CustomKeyRight]:
		row.refresh()
	%StateRemapPopup.popup()
	is_showing_state_remap_popup = true

func _on_state_remap_popup_close_requested() -> void:
	%StateRemapPopup.hide()
	is_showing_state_remap_popup = false

func _on_state_name_text_submitted(new_text: String) -> void:
	if StateButton.selected_state != null && is_instance_valid(StateButton.selected_state):
		StateButton.selected_state.state_name = new_text
		StateButton.selected_state.text = new_text

func _on_state_hold_to_show_check_toggled(toggled_on: bool) -> void:
	if StateButton.selected_state != null && is_instance_valid(StateButton.selected_state):
		StateButton.selected_state.state_hold_to_show = toggled_on

func _on_state_inclusive_key_check_check_toggled(toggled_on: bool) -> void:
	if StateButton.selected_state != null && is_instance_valid(StateButton.selected_state):
		StateButton.selected_state.state_inclusive_key_check = toggled_on
