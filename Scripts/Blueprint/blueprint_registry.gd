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
##
## One row per *thing you can do*, not per direction: show/hide/toggle are the
## same action with a different mode, so they live behind one dropdown instead
## of three near-identical entries the user has to read twice.
##
## This list is the whole vocabulary. A type that is not here cannot be created
## and is not executed either -- there is no compatibility layer for the shapes
## this pass replaced.
const ACTIONS := [
	{"type": "sprite_visible", "label": "TR_BP_ACT_SPRITE_VISIBLE"},
	{"type": "layer_visible", "label": "TR_BP_ACT_LAYER_VISIBLE"},
	{"type": "switch_state", "label": "TR_BP_ACT_SWITCH_STATE"},
	{"type": "cycle_control", "label": "TR_BP_ACT_CYCLE_CONTROL"},
	# A conditional action has no body, so in the list it reads as "if ..." with
	# nothing under it and the only visible effect is that the rest of the list
	# silently stops. Conditions belong on the rule (`conditions`), where a false
	# verdict runs `else_actions`.
	{"type": "wait", "label": "TR_BP_FLOW_WAIT"},
	{"type": "log", "label": "TR_BP_FLOW_LOG"},
	{"type": "set_var", "label": "TR_BP_FLOW_SET_VAR"},
]

const COMPARE_OPS := ["==", "!=", ">", "<", ">=", "<="]
## `=` assigns, the arithmetic four work on numbers, `append` joins text. The
## label keys live next to them so the picker can read like a sentence.
const CHANGE_OPS := ["=", "+", "-", "*", "/", "append"]
const CHANGE_OP_LABELS := ["TR_BP_OP_SET", "TR_BP_OP_ADD", "TR_BP_OP_SUB",
	"TR_BP_OP_MUL", "TR_BP_OP_DIV", "TR_BP_OP_APPEND"]
## Values a compare side can hold. `bool` is listed because `var_is_true` has no
## other way to be reached: without a boolean there is nothing true to test.
const SOURCE_KINDS := ["num", "text", "var", "bool"]
const SOURCE_KIND_LABELS := ["TR_BP_SRC_NUM", "TR_BP_SRC_TEXT", "TR_BP_SRC_VAR", "TR_BP_SRC_BOOL"]

## Modes behind the merged rows. Values are save data; append, never reorder.
const SPRITE_MODES := ["show", "hide", "toggle"]
const SPRITE_MODE_LABELS := ["TR_BP_MODE_SHOW", "TR_BP_MODE_HIDE", "TR_BP_MODE_TOGGLE"]
const LAYER_MODES := ["show", "hide", "toggle"]
const LAYER_MODE_LABELS := ["TR_BP_MODE_SHOW", "TR_BP_MODE_HIDE", "TR_BP_MODE_TOGGLE"]
const CYCLE_MODES := ["on", "off", "next", "prev", "to"]
const CYCLE_MODE_LABELS := ["TR_BP_MODE_ON", "TR_BP_MODE_OFF", "TR_BP_MODE_NEXT",
	"TR_BP_MODE_PREV", "TR_BP_MODE_TO"]
## Modes offered by a type, as (values, label keys). Used by the parameter row.
const MODES := {
	"sprite_visible": [SPRITE_MODES, SPRITE_MODE_LABELS],
	"layer_visible": [LAYER_MODES, LAYER_MODE_LABELS],
	"cycle_control": [CYCLE_MODES, CYCLE_MODE_LABELS],
}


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
		"sprite_visible":
			row["sprite_id"] = 0
			row["mode"] = "show"
		"layer_visible":
			row["sprite_id"] = 0
			row["mode"] = "show"
		"sprite_click":
			row["sprite_id"] = 0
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
		"state_is", "cycle_is_active", "switch_state":
			row["index"] = 0
		"sprite_is_shown":
			row["sprite_id"] = 0
		"and", "or":
			row["children"] = []
		"cycle_control":
			row["index"] = 0
			row["mode"] = "on"
			row["pos"] = 0
		"wait":
			row["seconds"] = 0.5
		"log":
			row["text"] = ""
		"set_var":
			row["name"] = ""
			row["op"] = "="
			row["value"] = 0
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
