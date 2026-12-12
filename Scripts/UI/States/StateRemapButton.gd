extends Button

class_name RemapButton

@export var action: String
## Empty = the state's own hotkey. Otherwise a direction slot ("key_up" /
## "key_down" / "key_left" / "key_right"): the widget then edits that slot of the
## selected state instead of the hotkey, with the same chord recording.
@export var key_type: String = ""
var state_button: Node
# Collects the inputs pressed while awaiting; a binding commits once every member
# is released (see BindingSession).
var _session := BindingSession.new()
# Only one widget may await at a time: `_input` reaches every node with input
# processing on, so two awaiting rows would both commit the same press.
static var _awaiting: RemapButton = null


func _init() -> void:
	toggle_mode = true
	theme_type_variation = "RemapButton"


func _ready() -> void:
	set_process_input(false)
	Global.binding_labels_changed.connect(update_key_text)
	update_key_text()


func _toggled(_button_pressed: bool) -> void:
	set_process_input(_button_pressed)
	if _button_pressed:
		if is_instance_valid(_awaiting) and _awaiting != self:
			_awaiting.cancel_await()
		_awaiting = self
		_session.clear()
		text = tr("TR_AWAITING_INPUT")
		release_focus()
		MouseCaptureArea.show_for(self)
	else:
		if _awaiting == self:
			_awaiting = null
		update_key_text()
		release_focus()
		MouseCaptureArea.hide_for(self)


## Drops the awaiting state from any entry point (owning row hidden, a click
## outside the capture pad, ...) without relying on the `toggled()` gate.
func cancel_await() -> void:
	_session.clear()
	set_process_input(false)
	MouseCaptureArea.hide_for(self)
	if _awaiting == self:
		_awaiting = null
	if button_pressed:
		button_pressed = false
	else:
		update_key_text()


func _input(event: InputEvent) -> void:
	if not is_visible_in_tree():
		# The owning panel/row was hidden mid-await: stop swallowing input.
		cancel_await()
		return
	if event is InputEventMouseMotion:
		return
	# Sticks report no release edge that can be stored, so coming back into the
	# deadzone only marks the member released (BindingSession.release_axis).
	if event is InputEventJoypadMotion:
		get_viewport().set_input_as_handled()
		if GlobInput.is_joy_pushed(event):
			_session.press(GlobInput.normalize_joy_event(event))
			_update_preview()
		else:
			_session.release_axis((event as InputEventJoypadMotion).axis)
			_try_commit()
		return
	# `_input` runs before GUI picking, so a press that lands on the capture pad is
	# swallowed here before the control it covers ever reacts. A mouse press
	# anywhere else cancels the await instead of binding a stray button.
	if event is InputEventMouseButton:
		var step := MouseCaptureArea.step_mouse(self, event)
		if step == MouseCaptureArea.MouseStep.PRESS_OUTSIDE:
			cancel_await()
			return
		if step == MouseCaptureArea.MouseStep.PRESS_ON_PAD:
			_session.press(event)
			_update_preview()
			return
		if step != MouseCaptureArea.MouseStep.RELEASE_ON_PAD:
			return
		get_viewport().set_input_as_handled()
		_session.press(event)
		_session.release(event)
		_try_commit()
		return
	if event is InputEventKey:
		get_viewport().set_input_as_handled()
		if event.pressed:
			# Auto-repeat is not a new press: it must not reorder the chord members
			# or become the primary.
			if event.echo:
				return
			# A modifier key never joins a chord: its bits travel inside the events
			# of the keys pressed while it is held, so it is only tracked for the
			# preview. It must not cancel them either -- with a modifier down, Godot
			# stamps its bit onto every key event, so cancelling would swallow the
			# whole combination.
			_session.press(event)
			_update_preview()
			return
		if _session.is_empty():
			# Nothing joined the session: a lone modifier, or a key already down when
			# the wait started. Bind it on its own.
			_session.clear()
			_remap_selected_state(event)
			return
		_session.release(event)
		_try_commit()
		return
	if event is InputEventJoypadButton:
		get_viewport().set_input_as_handled()
		if (event as InputEventJoypadButton).pressed:
			_session.press(event)
			_update_preview()
		else:
			_session.release(event)
			_try_commit()


func _try_commit() -> void:
	if not _session.is_ready():
		_update_preview()
		return
	var binding := _session.take()
	_session.clear()
	if binding.is_empty():
		return
	_remap_selected_state(binding["primary"], binding["members"])


func _update_preview() -> void:
	var preview := _session.preview_text()
	text = preview if not preview.is_empty() else tr("TR_AWAITING_INPUT")


## Applies a bound event to the selected state's action. Shared by the
## mouse/keyboard path and the stick path (which passes a normalised axis event).
func _remap_selected_state(event: InputEvent, members: Array = []) -> void:
	if is_instance_valid(StateButton.selected_state):
		var state := StateButton.selected_state
		var target := _target_action(state)
		if not InputMap.has_action(target):
			InputMap.add_action(target)
		InputMap.action_erase_events(target)
		InputMap.action_add_event(target, event)
		if key_type.is_empty():
			state.apply_binding(event, members)
		else:
			state.apply_custom_key(key_type, event, members)
		GlobInput.refresh_action_cache()

	button_pressed = false


## The InputMap action this widget edits: the state hotkey, or one direction slot.
func _target_action(state: StateButton) -> String:
	return state.input_key if key_type.is_empty() else state.custom_action_name(key_type)


## The chord members of the binding this widget edits.
func _target_members(state: StateButton) -> Array:
	return state.chord_modifiers if key_type.is_empty() else state.custom_key_members(key_type)


func update_key_text() -> void:
	if is_instance_valid(StateButton.selected_state):
		var members: Array = _target_members(StateButton.selected_state)
		var events := InputMap.action_get_events(_target_action(StateButton.selected_state))
		if events.size() != 0:
			var bound: InputEvent = events[0]
			BindingLabel.set_button_text(self, InputDisplayName.text(bound, members), not members.is_empty())
			# Compact in the button, full aliases in the tooltip.
			tooltip_text = InputDisplayName.full_text(bound, members) if not members.is_empty() else ""
		else:
			# An unbound slot stays unbound on purpose: four empty slots are a zero
			# vector, never a WASD fallback. It still reads like every other binding
			# button -- "Null" looked like a value instead of "press to bind".
			BindingLabel.set_button_text(self, tr("TR_BIND_KEY"), false)
			tooltip_text = ""


func update_stuff() -> void:
	if is_instance_valid(StateButton.selected_state):
		var state := StateButton.selected_state
		var target := _target_action(state)
		if not InputMap.has_action(target):
			InputMap.add_action(target)
		InputMap.action_erase_events(target)
		var event: InputEvent = state.saved_event if key_type.is_empty() else state.custom_key(key_type)
		if event != null:
			InputMap.action_add_event(target, event)
	update_key_text()


func _on_remove_pressed() -> void:
	if is_instance_valid(StateButton.selected_state):
		var state := StateButton.selected_state
		var target := _target_action(state)
		if InputMap.action_get_events(target).size() != 0:
			InputMap.action_erase_events(target)
			if key_type.is_empty():
				state.apply_binding(null)
			else:
				state.apply_custom_key(key_type, null)
			update_key_text()
