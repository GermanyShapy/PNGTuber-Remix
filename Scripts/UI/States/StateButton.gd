extends Button
class_name StateButton

@export var state : int 
@export var input_key : String = str(randi())
# Same storage rule as the sprites: a raw write to `saved_event` drops the
# chord, so a binding that lost its members degrades to a plain key.
var saved_event : InputEvent:
	get:
		return _saved_event
	set(value):
		_saved_event = value
		chord_modifiers = []
var _saved_event : InputEvent
var chord_modifiers : Array = []
## Per-state direction keys (follow type 14). Each slot is a full binding: a
## primary event plus its own chord members, so "Ctrl+W" is as valid a direction
## as a bare key.
var key_up : InputEvent
var key_down : InputEvent
var key_left : InputEvent
var key_right : InputEvent
var key_up_members : Array = []
var key_down_members : Array = []
var key_left_members : Array = []
var key_right_members : Array = []
## Slot names in the order the panel shows them. The string is also the prefix of
## the InputMap action and the name of the saved field.
const CUSTOM_KEY_TYPES : Array[String] = ["key_up", "key_down", "key_left", "key_right"]
var state_name : String 
var state_hold_to_show : bool = false
var state_inclusive_key_check : bool = false
static var selected_state : StateButton = null
static var other_states : Array[StateButton] = []
## Set when a click put a hold-style state on screen. The poll cannot tell a
## click from a released key, so without this the state would fall back on the
## very next physics frame and the button would look dead.
static var pinned_state : int = -1


## Writes a binding atomically: the chord members are only ever set together
## with their primary event.
func apply_binding(p_event: InputEvent, p_members: Array = []) -> void:
	saved_event = p_event
	chord_modifiers = p_members.duplicate(true) if p_members != null else []


## The InputMap action that carries a direction slot. `input_key` is a stable
## per-state name, so the pair stays unique across states.
func custom_action_name(p_type: String) -> String:
	return p_type + input_key


func custom_key(p_type: String) -> InputEvent:
	match p_type:
		"key_up": return key_up
		"key_down": return key_down
		"key_left": return key_left
		"key_right": return key_right
	return null


func custom_key_members(p_type: String) -> Array:
	match p_type:
		"key_up": return key_up_members
		"key_down": return key_down_members
		"key_left": return key_left_members
		"key_right": return key_right_members
	return []


## Same atomic write as `apply_binding`, for one direction slot.
func apply_custom_key(p_type: String, p_event: InputEvent, p_members: Array = []) -> void:
	var members: Array = p_members.duplicate(true) if p_members != null else []
	match p_type:
		"key_up":
			key_up = p_event
			key_up_members = members
		"key_down":
			key_down = p_event
			key_down_members = members
		"key_left":
			key_left = p_event
			key_left_members = members
		"key_right":
			key_right = p_event
			key_right_members = members


## Whether one direction is held. Goes through GlobalInput because the plugin
## owns the key state (synthetic engine events never reach it), and passes the
## slot's chord members so a combination works like the hotkey's.
func custom_key_pressed(p_type: String) -> bool:
	var event := custom_key(p_type)
	if event == null:
		return false
	return GlobInput.is_input_pressed(event, state_inclusive_key_check, custom_key_members(p_type))


## Drops every InputMap slot this state registered. The delete paths free the
## node, so nothing would ever release them again and InputMap would keep the
## stale bindings for the rest of the session.
func erase_actions() -> void:
	for p_type in CUSTOM_KEY_TYPES:
		var action := custom_action_name(p_type)
		if InputMap.has_action(action):
			InputMap.erase_action(action)

func _ready():
	if state_name.is_empty():
		state_name = str(state+1)
	text = state_name
	if state == 0:
		select_state()
	
	self.process_physics_priority = -1

func _on_pressed():
	if Input.is_action_pressed("ctrl"):
		if not is_instance_valid(selected_state) && self not in other_states:
			select_state()
			pinned_state = state
			Global.get_sprite_states(state)
			return
		elif selected_state != self && self not in other_states:
			other_states.append(self)
			%Selected.show()
			return
		elif selected_state == self && other_states.size() > 0:
			%Selected.hide()
			var placeholder = other_states[0]
			other_states.erase(placeholder)
			placeholder.get_node("%Selected").show()
			selected_state = placeholder
			pinned_state = placeholder.state
			Global.get_sprite_states(placeholder.state)
			return
		elif self in other_states:
			other_states.erase(self)
			%Selected.hide()
			return

	else:
		for i in other_states:
			# A member can be gone (its state was deleted) while it is still
			# listed; skipping it keeps the plain click path alive.
			if is_instance_valid(i):
				i.get_node("%Selected").hide()
			
		other_states.clear()
		select_state()
		pinned_state = state
		Global.get_sprite_states(state)

func initial_update():
	Global.get_sprite_states(state)

func select_state():
	if is_instance_valid(selected_state):
		selected_state.get_node("%Selected").hide()
	selected_state = self
	%Selected.show()

## Hold-priority rule: slots further down the list win. `p_state` is the slot of
## the key that just went down; it only yields to a later slot that is still
## held. A clicked (pinned) state is not holding anything, so a key press always
## takes over from it.
func _held_higher_slot_blocks(p_state: int) -> bool:
	var current: int = Global.current_state
	if current <= p_state:
		return false
	# Resolve the button from the container by slot, not from `selected_state`:
	# the state can also change from outside the panel (websocket, load), which
	# leaves the selection pointing at a different button.
	var box := get_parent()
	var holder: StateButton = null
	# Fast path: unchanged slot order, so the child index equals the state.
	if current < box.get_child_count():
		var direct := box.get_child(current) as StateButton
		if is_instance_valid(direct) and not direct.is_queued_for_deletion() and direct.state == current:
			holder = direct
	if holder == null:
		# A delete is pending, so the child indexes are shifted by one.
		for btn in box.get_children():
			if not is_instance_valid(btn) or btn.is_queued_for_deletion():
				continue
			if btn.state == current:
				holder = btn
				break
	if holder == null or not holder.state_hold_to_show:
		return false
	return GlobInput.is_input_pressed(holder.saved_event, holder.state_inclusive_key_check, holder.chord_modifiers)


func _physics_process(_delta: float) -> void:
	if Global.settings_dict.checkinput != true:
		return
		
	if StateUI.is_showing_state_remap_popup:
		return

	# Deleting the selected state leaves this static reference on the freed
	# button (the tree keeps it in the group until the frame ends), and the
	# poll below would dereference it every frame. Re-seat the selection first.
	if not is_instance_valid(selected_state):
		select_state()
	
	if input_key == "Null" or input_key == "":
		return
	
	if state_hold_to_show:
		var is_action_pressed = GlobInput.is_input_pressed(saved_event, state_inclusive_key_check, chord_modifiers)
		
		if is_action_pressed:
			# The key owns the state from here: its release edge must fall back
			# like it always did, so a click pin does not survive the press.
			pinned_state = -1
			if Global.current_state == state:
				pass
			elif _held_higher_slot_blocks(state):
				# Priority rule: a later slot outranks an earlier one, so this
				# key waits while a higher slot is still held down.
				pass
			else:
				select_state()
				Global.get_sprite_states(state)
				#print("switch on")
		elif !is_action_pressed and Global.current_state == state and pinned_state != state:
			# Both passes must skip the button that is still awaiting deletion:
			# it stays in the container until the frame ends, and it also keeps
			# ticking, so picking it here would seat the selection on a node
			# that is freed moments later.
			var target_btn : StateButton = null
			
			for btn in get_parent().get_children():
				if not is_instance_valid(btn) or btn.is_queued_for_deletion():
					continue
				if btn.state_hold_to_show and GlobInput.is_input_pressed(btn.saved_event, state_inclusive_key_check, btn.chord_modifiers):
					target_btn = btn
			
			if target_btn == null:
				for btn in get_parent().get_children():
					if is_instance_valid(btn) and not btn.is_queued_for_deletion():
						target_btn = btn
						break
			
			if target_btn != null:
				target_btn.select_state()
				Global.get_sprite_states(target_btn.state)
			#print("switch off")
	elif GlobInput.is_input_just_pressed(saved_event, state_inclusive_key_check, chord_modifiers):
		# A real key press supersedes the click pin.
		pinned_state = -1
		select_state()
		Global.get_sprite_states(state)
		#print("switch normal")
	
func update_stuff():
	if saved_event != null && InputMap.has_action(input_key):
		InputMap.action_erase_events(input_key)
		InputMap.action_add_event(input_key, saved_event)
	for p_type in CUSTOM_KEY_TYPES:
		_sync_custom_action(p_type)


## Registers one direction slot. The action is created even while unbound, so a
## later rebuild never has to special-case a missing one; an unbound slot simply
## keeps no events (no fallback key, by design).
func _sync_custom_action(p_type: String) -> void:
	var action := custom_action_name(p_type)
	if not InputMap.has_action(action):
		InputMap.add_action(action)
	var event := custom_key(p_type)
	InputMap.action_erase_events(action)
	if event != null:
		InputMap.action_add_event(action, event)

static func multi_edit(value, value_name, _obj : SpriteObject, states : Array, should_change : bool = false, type : String = "x"):
	if other_states.size() > 0:
		for i in other_states:
			if i == null or !is_instance_valid(i):
				other_states.erase(i)
				continue
			if i.state in range(states.size()):
				if should_change:
					if type == "x":
						states[i.state][value_name].x = value
					else:
						states[i.state][value_name].y = value
				else:
					states[i.state][value_name] = value
			
			#print(value_name)
		_obj.bump_states_ver()
	else:
		return
