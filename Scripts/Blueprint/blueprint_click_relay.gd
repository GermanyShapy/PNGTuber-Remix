extends Node

## Forwards the input of one extra window to the blueprint engine.
##
## An `Add Window` pop-up is its own Window, so it is its own Viewport: the
## engine, which lives in the main window, never receives a click that happens
## there. This node is added as a child of that window, where it does get them,
## and hands them over with the viewport they came from so the coordinate
## mapping can use the right container.

## Untyped on purpose: the engine preloads this script, and a typed reference
## back to it would make the two files load each other.
var engine: Node = null


func _ready() -> void:
	# Last child of the window, which is where input propagation starts; the
	# window's own `_input` (drag / bounce) still runs afterwards.
	set_process_input(true)


func _input(p_event: InputEvent) -> void:
	if engine == null or not is_instance_valid(engine):
		return
	if engine.has_method("_handle_pointer"):
		engine._handle_pointer(p_event, get_viewport())
