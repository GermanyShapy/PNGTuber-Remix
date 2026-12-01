class_name BlueprintRegistry

## The only place that knows which trigger / condition / action types exist and
## which parameters each one carries. The editor builds its dropdowns from here
## and the engine dispatches on the same `type` strings, so the two cannot
## drift apart.
##
## `type` values are save data: renaming one breaks every saved rule that uses
## it. Add new types at the end, never reorder or rename.

const TRIGGERS := [
	{"type": "input", "label": "TR_BP_TRIG_INPUT"},
	{"type": "sprite_click", "label": "TR_BP_TRIG_SPRITE_CLICK"},
	{"type": "state_change", "label": "TR_BP_TRIG_STATE_CHANGE"},
	{"type": "cycle_toggle", "label": "TR_BP_TRIG_CYCLE_TOGGLE"},
	{"type": "speaking_start", "label": "TR_BP_TRIG_SPEAKING_START"},
	{"type": "speaking_end", "label": "TR_BP_TRIG_SPEAKING_END"},
	{"type": "model_load", "label": "TR_BP_TRIG_MODEL_LOAD"},
	{"type": "timer", "label": "TR_BP_TRIG_TIMER"},
]

## `and` / `or` are deliberately absent: they are containers, not conditions.
## The editor creates them from the group button and renders them as a box, so
## offering them in the condition dropdown would produce a row with no way to
## edit its children (which is exactly what shipped in the first phase).
## `make_row()` still knows how to build them — saved files contain groups and
## the editor still asks for them.
const CONDITIONS := [
	{"type": "compare", "label": "TR_BP_COND_COMPARE"},
	{"type": "var_is_true", "label": "TR_BP_COND_VAR_TRUE"},
	{"type": "state_is", "label": "TR_BP_COND_STATE_IS"},
	{"type": "cycle_is_active", "label": "TR_BP_COND_CYCLE_ACTIVE"},
	{"type": "sprite_is_shown", "label": "TR_BP_COND_SPRITE_SHOWN"},
]

## Runtime actions and flow actions share one list: the editor offers them from
## the same dropdown, and the engine tells them apart by type.
const ACTIONS := [
	{"type": "show_sprite", "label": "TR_BP_ACT_SHOW_SPRITE"},
	{"type": "hide_sprite", "label": "TR_BP_ACT_HIDE_SPRITE"},
	{"type": "toggle_sprite", "label": "TR_BP_ACT_TOGGLE_SPRITE"},
	{"type": "set_layer_visible", "label": "TR_BP_ACT_LAYER_VISIBLE"},
	{"type": "switch_state", "label": "TR_BP_ACT_SWITCH_STATE"},
	{"type": "cycle_on", "label": "TR_BP_ACT_CYCLE_ON"},
	{"type": "cycle_off", "label": "TR_BP_ACT_CYCLE_OFF"},
	{"type": "cycle_next", "label": "TR_BP_ACT_CYCLE_NEXT"},
	{"type": "cycle_prev", "label": "TR_BP_ACT_CYCLE_PREV"},
	{"type": "cycle_to", "label": "TR_BP_ACT_CYCLE_TO"},
	{"type": "branch", "label": "TR_BP_FLOW_BRANCH"},
	{"type": "wait", "label": "TR_BP_FLOW_WAIT"},
	{"type": "log", "label": "TR_BP_FLOW_LOG"},
	{"type": "set_var", "label": "TR_BP_FLOW_SET_VAR"},
	{"type": "change_var", "label": "TR_BP_FLOW_CHANGE_VAR"},
]

const COMPARE_OPS := ["==", "!=", ">", "<", ">=", "<="]
const CHANGE_OPS := ["+", "-", "*", "/", "append"]


static func trigger_types() -> Array:
	return TRIGGERS


static func condition_types() -> Array:
	return CONDITIONS


static func action_types() -> Array:
	return ACTIONS


static func label_key(p_type: String) -> String:
	for bucket in [TRIGGERS, CONDITIONS, ACTIONS]:
		for entry in bucket:
			if str(entry["type"]) == p_type:
				return str(entry["label"])
	return ""


## A row ready to be inserted: the type plus every parameter at its neutral
## value, so the engine never has to guess what a missing key means.
static func make_row(p_type: String) -> Dictionary:
	var row := {"type": p_type}
	match p_type:
		"input":
			row["event"] = null
			row["chord"] = []
			row["inclusive"] = true
		"sprite_click", "show_sprite", "hide_sprite", "toggle_sprite":
			row["sprite_id"] = 0
		"set_layer_visible":
			row["sprite_id"] = 0
			row["visible"] = true
		"state_change", "cycle_toggle":
			# -1 = "any", which is what an unconfigured trigger means.
			row["index"] = -1
		"timer":
			row["seconds"] = 1.0
		"compare":
			row["left"] = {"src": "num", "value": 0.0}
			row["op"] = "=="
			row["right"] = {"src": "num", "value": 0.0}
		"var_is_true":
			row["name"] = ""
		"state_is", "cycle_is_active", "switch_state", "cycle_off", "cycle_next", "cycle_prev":
			row["index"] = 0
		"sprite_is_shown":
			row["sprite_id"] = 0
		"and", "or":
			row["children"] = []
		"cycle_on", "cycle_to":
			row["index"] = 0
			row["pos"] = 0
		"branch":
			# Same default as a condition row: the parameters the editor shows
			# first should be the ones that make the branch mean something.
			row["condition"] = {
				"type": "compare",
				"left": {"src": "num", "value": 0.0},
				"op": "==",
				"right": {"src": "num", "value": 0.0},
			}
		"wait":
			row["seconds"] = 0.5
		"log":
			row["text"] = ""
		"set_var":
			row["name"] = ""
			row["value"] = 0
		"change_var":
			row["name"] = ""
			row["op"] = "+"
			row["value"] = 1
	return row


## True when the type belongs to the list the editor is filling.
static func is_valid(p_type: String, p_kind: String) -> bool:
	var bucket := TRIGGERS
	if p_kind == "condition":
		bucket = CONDITIONS
	elif p_kind == "action":
		bucket = ACTIONS
	for entry in bucket:
		if str(entry["type"]) == p_type:
			return true
	return false
