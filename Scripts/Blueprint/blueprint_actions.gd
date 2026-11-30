class_name BlueprintActions

## Every runtime call the rule system is allowed to make, in one place. No
## other blueprint script touches ReactionConfig, the cycle controller or the
## state switch, so a rule can only ever do what is listed here.
##
## Each action returns "" on success or a short reason why it refused; the
## engine writes that reason into the execution log and the editor shows it.
##
## Two different meanings of "hide" live here on purpose:
##   * `hide_sprite`  - temporary, goes through the reaction funnel, an
##                      `auto_show` / `tail_duration` episode may bring it back.
##   * `set_layer_visible` - persistent, written into the current state's data,
##                      stays off across state switches until something flips it.
## Merging them would make a rule's intent unreadable a week later.


static func show_sprite(p_actor: Node) -> String:
	ReactionConfig.sprite_show(p_actor)
	return ""


static func hide_sprite(p_actor: Node) -> String:
	ReactionConfig.sprite_hide(p_actor)
	return ""


static func toggle_sprite(p_actor: Node) -> String:
	# `was_active_before` is the only honest "is it showing" flag; the node's
	# own visibility is already true for nested sprites whose parent slept.
	if bool(p_actor.was_active_before):
		ReactionConfig.sprite_hide(p_actor)
	else:
		ReactionConfig.sprite_show(p_actor)
	return ""


static func set_layer_visible(p_actor: Node, p_visible: bool) -> String:
	if not p_actor.has_method("set_layer_visible"):
		return "sprite cannot store a layer flag"
	p_actor.set_layer_visible(p_visible)
	return ""


static func switch_state(p_index: int) -> String:
	if p_index < 0 or p_index >= Global.settings_dict.states.size():
		return "state %d does not exist" % p_index
	# The single entry point: it coalesces same-frame requests and keeps the
	# signal fan-out in one place.
	Global.get_sprite_states(p_index)
	return ""


static func cycle_on(p_cycle: Dictionary, p_pos: int) -> String:
	if not _usable(p_cycle):
		return "cycle has no members"
	GlobInput.cycle.toggle_to(p_cycle, p_pos)
	return ""


static func cycle_off(p_cycle: Dictionary) -> String:
	if not _usable(p_cycle):
		return "cycle has no members"
	# toggle_cycle() flips; only call it when there is something to turn off,
	# otherwise an "off" action would switch the cycle on.
	if bool(p_cycle.get("active", false)):
		GlobInput.cycle.toggle_cycle(p_cycle)
	return ""


static func cycle_next(p_cycle: Dictionary) -> String:
	if not _usable(p_cycle):
		return "cycle has no members"
	GlobInput.cycle.toggle_forward(p_cycle)
	return ""


static func cycle_prev(p_cycle: Dictionary) -> String:
	if not _usable(p_cycle):
		return "cycle has no members"
	GlobInput.cycle.toggle_backward(p_cycle)
	return ""


static func cycle_to(p_cycle: Dictionary, p_pos: int) -> String:
	if not _usable(p_cycle):
		return "cycle has no members"
	GlobInput.cycle.toggle_to(p_cycle, p_pos)
	return ""


## A cycle that lost all its members is still a valid dictionary; rotating it
## would wrap onto an empty array.
static func _usable(p_cycle: Dictionary) -> bool:
	var members = p_cycle.get("sprites", [])
	return members is Array and not (members as Array).is_empty()
