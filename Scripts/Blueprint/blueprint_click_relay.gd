extends Node

## Forwards the input of one extra window to the blueprint engine.
##
## An `Add Window` pop-up is its own Viewport, so a click there never reaches the
## engine node in the main window; this relay is added as a child of that window
## and hands the event over together with the viewport it came from.

## Untyped on purpose: the engine preloads this script, and a typed reference
## back to it would make the two files load each other.
var engine: Node = null


func _input(p_event: InputEvent) -> void:
	if is_instance_valid(engine):
		engine._handle_pointer(p_event, get_viewport())
