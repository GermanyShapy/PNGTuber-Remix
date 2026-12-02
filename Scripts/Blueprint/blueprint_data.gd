class_name BlueprintData

## Rule-table data model for the Blueprint system: defaults, migration and
## structural validation. Everything here is plain data, so the dictionary can
## be stored with `FileAccess.store_var` as part of `settings_dict`.
##
## Field names follow the task spec section 2.1 (the single source of truth):
## triggers, conditions and actions all carry their type in `type`, so one key
## reads the same everywhere.
##
## Id lifecycle: `next_rule_id()` reuses the number of a deleted rule, so the
## only safe way to hold rule state is to rebuild it from the live rule list
## (see `rule_ids()`). Never keep an incremental, id-keyed table across a
## delete: the freed id would silently attach to the next rule created.

const SCHEMA_VERSION: int = 1
const RULE_ID_PREFIX: String = "r_"
const RULE_ID_DIGITS: int = 4
const DEFAULT_COOLDOWN_MS: int = 300

# Published save values: never rename or reorder these.
const RUN_MODES := ["on_change", "always"]
const VAR_TYPES := ["number", "text", "bool"]
const VAR_SCOPES := ["rule", "model"]


## The value a model without rules starts from, and what a missing save key
## falls back to. Rules ship disabled so an upgrade cannot change behaviour.
static func default_blueprints() -> Dictionary:
	return {
		"schema_version": SCHEMA_VERSION,
		"enabled": false,
		"rules": [],
		"variables": [],
	}


## Turns anything a save or the UI hands over into a well-formed rule set.
## Unknown keys survive; malformed entries are dropped rather than trusted,
## since a hand-edited save must not be able to crash the engine later.
## One declaration, with every field at a usable value. Types and scopes that
## this build does not know fall back to the neutral one instead of being kept
## as a value nothing can read.
##
## `owner` is only written for a rule-scoped declaration: it says which rule the
## variable belongs to, which is what lets the panel hide it on the other rules.
## It is omitted otherwise so a model-scoped declaration keeps its old shape.
static func normalize_variable(p_entry) -> Dictionary:
	if typeof(p_entry) != TYPE_DICTIONARY:
		return {}
	var src: Dictionary = p_entry
	var name := str(src.get("name", "")).strip_edges()
	if name.is_empty():
		return {}
	var type := str(src.get("type", "number"))
	var scope := str(src.get("scope", "model"))
	var out := {
		"name": name,
		"type": type if type in VAR_TYPES else "number",
		"scope": scope if scope in VAR_SCOPES else "model",
		"default": coerce_for_type(src.get("default", null), type),
	}
	var owner := str(src.get("owner", "")).strip_edges()
	if not owner.is_empty():
		out["owner"] = owner
	return out


## Editor text is a string, so a number has to be read out of it and a bool has
## to accept the words a user actually types.
static func coerce_for_type(p_value, p_type: String):
	match p_type:
		"number":
			if p_value is int or p_value is float:
				return p_value
			if p_value is String and (p_value as String).strip_edges().is_valid_float():
				return float((p_value as String).strip_edges())
			return 0
		"bool":
			if p_value is bool:
				return p_value
			if p_value is int or p_value is float:
				return not is_zero_approx(float(p_value))
			if p_value is String:
				var text := (p_value as String).strip_edges().to_lower()
				if text in ["true", "1", "yes", "是", "真"]:
					return true
			return false
		"text":
			return str(p_value) if p_value != null else ""
	return p_value


static func variable_index(p_variables, p_name: String) -> int:
	if not (p_variables is Array):
		return -1
	var list: Array = p_variables
	for i in list.size():
		if str((list[i] as Dictionary).get("name", "")) == p_name:
			return i
	return -1


## Adds the name if it is not there yet and returns its index. Existing entries
## keep their type and scope: an action writing a value must not redefine what
## the user declared in the panel.
static func ensure_variable(p_variables: Array, p_name: String, p_type: String = "", p_default = null, p_owner: String = "") -> int:
	var name := p_name.strip_edges()
	if name.is_empty():
		return -1
	var index := variable_index(p_variables, name)
	if index >= 0:
		return index
	var entry := {
		"name": name,
		"type": p_type if p_type in VAR_TYPES else "number",
		# An owner only exists for a rule-scoped declaration; passing one is what
		# makes the name belong to that rule instead of to the model.
		"scope": "rule" if not p_owner.is_empty() else "model",
		"default": coerce_for_type(p_default, p_type if p_type in VAR_TYPES else "number"),
	}
	if not p_owner.is_empty():
		entry["owner"] = p_owner
	p_variables.append(entry)
	return p_variables.size() - 1


## Drops the declarations a deleted rule owned. Left behind they would point at
## a rule that no longer exists and keep showing up in the panel.
static func drop_rule_variables(p_data: Dictionary, p_rule_id: String) -> int:
	var list = p_data.get("variables", [])
	if not (list is Array) or p_rule_id.is_empty():
		return 0
	var variables: Array = list
	var removed: int = 0
	for i in range(variables.size() - 1, -1, -1):
		var entry = variables[i]
		if entry is Dictionary and str((entry as Dictionary).get("owner", "")) == p_rule_id:
			variables.remove_at(i)
			removed += 1
	return removed


## Every variable name a rule set mentions, in first-seen order. Groups are
## walked too, otherwise a name used only inside a group would never be
## registered.
static func collect_var_names(p_rules) -> Array:
	var out: Array = []
	if not (p_rules is Array):
		return out
	for rule in p_rules:
		if not (rule is Dictionary):
			continue
		for field in ["conditions", "actions", "else_actions"]:
			var entries = (rule as Dictionary).get(field, [])
			if entries is Array:
				for entry in entries:
					_collect_entry_vars(entry, out)
	return out


static func _collect_entry_vars(p_entry, p_out: Array) -> void:
	if not (p_entry is Dictionary):
		return
	var entry: Dictionary = p_entry
	var type := str(entry.get("type", ""))
	if type == "and" or type == "or":
		for child in entry.get("children", []):
			_collect_entry_vars(child, p_out)
		return
	if type == "var_is_true" or type == "set_var":
		_add_name(str(entry.get("name", "")), p_out)
		return
	if type == "compare":
		for side in ["left", "right"]:
			var source = entry.get(side, null)
			if source is Dictionary and str((source as Dictionary).get("src", "")) == "var":
				_add_name(str((source as Dictionary).get("name", "")), p_out)


static func _add_name(p_name: String, p_out: Array) -> void:
	var name := p_name.strip_edges()
	if not name.is_empty() and not p_out.has(name):
		p_out.append(name)


## Registers every name the rules use, so the panel lists what exists and the
## dropdowns have something to offer. Called by the editor after an edit, not on
## load: deleting a declaration must stick.
static func register_variables(p_data: Dictionary) -> void:
	var variables: Array = p_data.get("variables", [])
	if not (variables is Array):
		variables = []
		p_data["variables"] = variables
	for name in collect_var_names(p_data.get("rules", [])):
		ensure_variable(variables, name)


## Renames a declaration and every reference to it, so a rename in the panel
## cannot silently break the rules that use the name.
static func rename_variable(p_data: Dictionary, p_old: String, p_new: String) -> bool:
	var variables: Array = p_data.get("variables", [])
	var new_name := p_new.strip_edges()
	if new_name.is_empty() or new_name == p_old:
		return false
	if variable_index(variables, new_name) >= 0:
		return false
	var index := variable_index(variables, p_old)
	if index < 0:
		return false
	(variables[index] as Dictionary)["name"] = new_name
	for rule in p_data.get("rules", []):
		if not (rule is Dictionary):
			continue
		for field in ["conditions", "actions", "else_actions"]:
			var entries = (rule as Dictionary).get(field, [])
			if entries is Array:
				for entry in entries:
					_rename_entry_vars(entry, p_old, new_name)
	return true


static func _rename_entry_vars(p_entry, p_old: String, p_new: String) -> void:
	if not (p_entry is Dictionary):
		return
	var entry: Dictionary = p_entry
	var type := str(entry.get("type", ""))
	if type == "and" or type == "or":
		for child in entry.get("children", []):
			_rename_entry_vars(child, p_old, p_new)
		return
	if type == "var_is_true" or type == "set_var":
		if str(entry.get("name", "")) == p_old:
			entry["name"] = p_new
		return
	if type == "compare":
		for side in ["left", "right"]:
			var source = entry.get(side, null)
			if source is Dictionary and str((source as Dictionary).get("src", "")) == "var":
				if str((source as Dictionary).get("name", "")) == p_old:
					(source as Dictionary)["name"] = p_new


static func normalize(p_raw) -> Dictionary:
	if typeof(p_raw) != TYPE_DICTIONARY:
		return default_blueprints()

	var data: Dictionary = migrate((p_raw as Dictionary).duplicate(true))
	data["enabled"] = bool(data.get("enabled", false))

	var rules: Array = []
	var raw_rules = data.get("rules", [])
	if raw_rules is Array:
		for entry in raw_rules:
			var rule := _normalize_rule(entry)
			if rule.is_empty():
				continue
			# Ids are the only stable reference into the rule set, so a missing
			# or duplicated one is reissued instead of keeping the collision.
			if str(rule["id"]) == "" or _has_rule_id(rules, str(rule["id"])):
				rule["id"] = next_rule_id(rules)
			rules.append(rule)
	data["rules"] = rules

	var variables: Array = []
	var raw_vars = data.get("variables", [])
	if raw_vars is Array:
		for entry in raw_vars:
			var variable := normalize_variable(entry)
			if variable.is_empty():
				continue
			# Names are the key every reference uses, so the first declaration
			# wins and a duplicate is dropped rather than shadowing it.
			if variable_index(variables, str(variable["name"])) >= 0:
				continue
			variables.append(variable)
	data["variables"] = variables

	return data


## Schema migration chain. Only v1 exists, so this currently just pins the
## version; the next step must be added as `_migrate_blueprints_v1_to_v2()` and
## called from here before the version is stamped.
static func migrate(p_data: Dictionary) -> Dictionary:
	var data: Dictionary = p_data
	var version: int = int(data.get("schema_version", SCHEMA_VERSION))
	# A save written by a newer build keeps its content as-is: downgrading
	# would destroy rules the user can still open after upgrading again.
	if version > SCHEMA_VERSION:
		push_warning("BlueprintData: rules from schema %d opened by schema %d" % [version, SCHEMA_VERSION])
	data["schema_version"] = SCHEMA_VERSION
	return data


## A rule with every required key at its neutral value. The UI appends the
## first trigger itself, so an empty trigger list here means "manual only".
static func new_rule(p_id: String) -> Dictionary:
	return {
		"id": p_id,
		"name": "",
		"enabled": true,
		"triggers": [],
		# Every hit runs by default. `on_change` looked like "nothing happens"
		# to a user who never found the switch, so the quiet mode is opt-in.
		"run_mode": "always",
		"cooldown_ms": DEFAULT_COOLDOWN_MS,
		"conditions": [],
		"actions": [],
		"else_actions": [],
	}


## Next free id, computed from the live rules. Reissuing the id of a rule that
## was deleted cannot break a reference, because references only ever point at
## rules that still exist.
static func next_rule_id(p_rules: Array) -> String:
	var highest: int = 0
	for entry in p_rules:
		if typeof(entry) != TYPE_DICTIONARY:
			continue
		var number: int = rule_id_number(str((entry as Dictionary).get("id", "")))
		if number > highest:
			highest = number
	return format_rule_id(highest + 1)


static func format_rule_id(p_number: int) -> String:
	return RULE_ID_PREFIX + str(maxi(p_number, 1)).pad_zeros(RULE_ID_DIGITS)


## The only delete path. Returns true when the rule existed.
##
## Deleting frees the id, and `next_rule_id()` will hand that same id to the
## next rule created. Every id-keyed table held elsewhere (run_mode memory,
## cooldowns, live contexts, log rows) must therefore be rebuilt from
## `rule_ids()` after a delete instead of being patched in place, otherwise the
## new rule inherits the deleted one's state.
static func remove_rule(p_data: Dictionary, p_id: String) -> bool:
	var rules = p_data.get("rules", [])
	if not (rules is Array):
		return false
	var list: Array = rules
	for i in list.size():
		if typeof(list[i]) != TYPE_DICTIONARY:
			continue
		if str((list[i] as Dictionary).get("id", "")) == p_id:
			list.remove_at(i)
			return true
	return false


## Live ids, in list order. Use it to filter any id-keyed state so entries that
## outlived their rule are dropped rather than carried forward.
static func rule_ids(p_data: Dictionary) -> Array[String]:
	var ids: Array[String] = []
	var rules = p_data.get("rules", [])
	if not (rules is Array):
		return ids
	for entry in rules:
		if typeof(entry) == TYPE_DICTIONARY:
			ids.append(str((entry as Dictionary).get("id", "")))
	return ids


## The six starter rules. Each entry may produce more than one rule (talking
## needs a start rule and an end rule) and may bring its own variables.
##
## A template cannot know the user's sprites, states or cycles, so it always
## points at slot 0 / sprite 0: the point is the shape of the logic, and the
## user picks the real target in the editor.
static func templates() -> Array:
	return [
		{
			"label": "TR_BP_TPL_KEY_STATE",
			"rules": [{
				"triggers": [BlueprintRegistry.make_row("input")],
				"actions": [BlueprintRegistry.make_row("switch_state")],
			}],
			"variables": [],
		},
		{
			"label": "TR_BP_TPL_SPEAK_STATE",
			# One rule cannot do both halves: the two triggers need different
			# actions, which is exactly the case a rule table handles with two
			# rules rather than a graph.
			"rules": [
				{
					"triggers": [BlueprintRegistry.make_row("speaking_start")],
					"actions": [BlueprintRegistry.make_row("switch_state")],
				},
				{
					"triggers": [BlueprintRegistry.make_row("speaking_end")],
					"actions": [{"type": "switch_state", "index": 0}],
				},
			],
			"variables": [],
		},
		{
			"label": "TR_BP_TPL_TIMER_CYCLE",
			"rules": [{
				"triggers": [{"type": "timer", "seconds": 3.0}],
				"actions": [{"type": "cycle_control", "index": 0, "mode": "next", "pos": 0}],
				# Without a cooldown a timer rule can fire twice in one frame on
				# a slow frame; the timer itself already spaces the hits.
				"cooldown_ms": 100,
			}],
			"variables": [],
		},
		{
			"label": "TR_BP_TPL_CLICK_COUNT",
			"rules": [{
				"triggers": [BlueprintRegistry.make_row("sprite_click")],
				"actions": [
					{"type": "set_var", "name": "clicks", "op": "+", "value": 1},
					BlueprintRegistry.make_row("log"),
				],
			}],
			"variables": [{"name": "clicks", "type": "number", "scope": "model", "default": 0}],
		},
		{
			"label": "TR_BP_TPL_SCORE_UNLOCK",
			# Two rules instead of one conditional action: the condition lives on
			# the rule, so each step is readable and `on_change` keeps the second
			# one from switching the state on every further click.
			"rules": [
				{
					"triggers": [BlueprintRegistry.make_row("sprite_click")],
					"conditions": [{
						"type": "compare",
						"left": {"src": "var", "name": "score"},
						"op": "<",
						"right": {"src": "num", "value": 10.0},
					}],
					"actions": [
						{"type": "set_var", "name": "score", "op": "+", "value": 1},
						BlueprintRegistry.make_row("log"),
					],
				},
				{
					"triggers": [BlueprintRegistry.make_row("sprite_click")],
					"conditions": [{
						"type": "compare",
						"left": {"src": "var", "name": "score"},
						"op": ">=",
						"right": {"src": "num", "value": 10.0},
					}],
					"run_mode": "on_change",
					"actions": [
						BlueprintRegistry.make_row("switch_state"),
						BlueprintRegistry.make_row("log"),
					],
				},
			],
			"variables": [{"name": "score", "type": "number", "scope": "model", "default": 0}],
		},
		{
			"label": "TR_BP_TPL_MODEL_RESET",
			"rules": [{
				"triggers": [BlueprintRegistry.make_row("model_load")],
				"actions": [{"type": "set_var", "name": "score", "value": 0}],
			}],
			"variables": [{"name": "score", "type": "number", "scope": "model", "default": 0}],
		},
	]


## Cycle actions store a list position, and deleting a cycle from the middle
## shifts every position after it. Rewriting the references here keeps a rule
## pointing at the cycle the user picked.
##
## A reference to the removed cycle becomes -1: the action is refused at run
## time and the editor can show it as invalid, which is louder than silently
## retargeting it at whichever cycle slid into that slot.
##
## Call with the index the cycle still had, i.e. before it leaves the array.
## Returns how many actions were rewritten.
static func on_cycle_deleted(p_data: Dictionary, p_cycle_index: int) -> int:
	var rules = p_data.get("rules", [])
	if not (rules is Array):
		return 0

	var touched: int = 0
	for rule in rules:
		if not (rule is Dictionary):
			continue
		for key in ["actions", "else_actions"]:
			var list = (rule as Dictionary).get(key, [])
			if not (list is Array):
				continue
			for action in list:
				if not (action is Dictionary):
					continue
				if str((action as Dictionary).get("type", "")) != "cycle_control":
					continue
				var index := int((action as Dictionary).get("index", -1))
				if index == p_cycle_index:
					(action as Dictionary)["index"] = -1
					touched += 1
				elif index > p_cycle_index:
					(action as Dictionary)["index"] = index - 1
					touched += 1
	return touched


## Parsed id number, or 0 when the string is not an id this build produced.
static func rule_id_number(p_id: String) -> int:
	if not p_id.begins_with(RULE_ID_PREFIX):
		return 0
	var tail := p_id.substr(RULE_ID_PREFIX.length())
	if tail.is_empty() or not tail.is_valid_int():
		return 0
	return maxi(tail.to_int(), 0)


## Structural validation only: whether the referenced sprites, cycles and
## registry types exist is the registry's job, once it lands.
static func validate(p_data) -> Array[String]:
	var errors: Array[String] = []
	if typeof(p_data) != TYPE_DICTIONARY:
		errors.append("blueprints is not a dictionary")
		return errors

	var data: Dictionary = p_data
	# has() first: get(key, default) would make a missing key look well-typed.
	if data.has("enabled") and not (data["enabled"] is bool):
		errors.append("enabled is not a bool")

	var rules = data.get("rules", [])
	if not (rules is Array):
		errors.append("rules is not an array")
	else:
		for i in (rules as Array).size():
			for message in validate_rule(rules[i]):
				errors.append("rules[%d]: %s" % [i, message])

	var variables = data.get("variables", [])
	if not (variables is Array):
		errors.append("variables is not an array")
	else:
		for i in (variables as Array).size():
			for message in validate_variable(variables[i]):
				errors.append("variables[%d]: %s" % [i, message])

	return errors


static func validate_rule(p_rule) -> Array[String]:
	var errors: Array[String] = []
	if typeof(p_rule) != TYPE_DICTIONARY:
		errors.append("not a dictionary")
		return errors

	var rule: Dictionary = p_rule
	var id := str(rule.get("id", ""))
	if rule_id_number(id) <= 0:
		errors.append("id '%s' is not %s<digits>" % [id, RULE_ID_PREFIX])
	if not (rule.get("name", "") is String):
		errors.append("name is not a string")
	if rule.has("enabled") and not (rule["enabled"] is bool):
		errors.append("enabled is not a bool")

	var run_mode := str(rule.get("run_mode", ""))
	if not run_mode in RUN_MODES:
		errors.append("run_mode '%s' is not one of %s" % [run_mode, RUN_MODES])

	var cooldown = rule.get("cooldown_ms", DEFAULT_COOLDOWN_MS)
	if not (cooldown is int or cooldown is float) or float(cooldown) < 0.0:
		errors.append("cooldown_ms is not a non-negative number")

	for key in ["triggers", "conditions", "actions", "else_actions"]:
		if not (rule.get(key, []) is Array):
			errors.append("%s is not an array" % key)

	_check_entries(errors, rule.get("triggers", []), "triggers")
	_check_entries(errors, rule.get("conditions", []), "conditions")
	_check_entries(errors, rule.get("actions", []), "actions")
	_check_entries(errors, rule.get("else_actions", []), "else_actions")
	return errors


static func validate_variable(p_var) -> Array[String]:
	var errors: Array[String] = []
	if typeof(p_var) != TYPE_DICTIONARY:
		errors.append("not a dictionary")
		return errors

	var variable: Dictionary = p_var
	if str(variable.get("name", "")).is_empty():
		errors.append("name is empty")
	var var_type := str(variable.get("type", ""))
	if not var_type in VAR_TYPES:
		errors.append("type '%s' is not one of %s" % [var_type, VAR_TYPES])
	var scope := str(variable.get("scope", ""))
	if not scope in VAR_SCOPES:
		errors.append("scope '%s' is not one of %s" % [scope, VAR_SCOPES])
	return errors


static func _has_rule_id(p_rules: Array, p_id: String) -> bool:
	for entry in p_rules:
		if typeof(entry) != TYPE_DICTIONARY:
			continue
		if str((entry as Dictionary).get("id", "")) == p_id:
			return true
	return false


static func _check_entries(p_errors: Array[String], p_entries, p_label: String) -> void:
	if not (p_entries is Array):
		return
	var entries: Array = p_entries
	for i in entries.size():
		if typeof(entries[i]) != TYPE_DICTIONARY:
			p_errors.append("%s[%d] is not a dictionary" % [p_label, i])
			continue
		if str((entries[i] as Dictionary).get("type", "")).is_empty():
			p_errors.append("%s[%d] has no type" % [p_label, i])


static func _normalize_rule(p_entry) -> Dictionary:
	if typeof(p_entry) != TYPE_DICTIONARY:
		return {}

	var src: Dictionary = p_entry
	var rule: Dictionary = new_rule(str(src.get("id", "")))
	# has() first: get(key, default) would make a missing key look well-typed
	# and the plain read right after it would then fail on the same key.
	if src.has("name") and src["name"] is String:
		rule["name"] = src["name"]
	if src.has("enabled") and src["enabled"] is bool:
		rule["enabled"] = src["enabled"]
	var run_mode := str(src.get("run_mode", ""))
	rule["run_mode"] = run_mode if run_mode in RUN_MODES else "on_change"

	var cooldown = src.get("cooldown_ms", DEFAULT_COOLDOWN_MS)
	if cooldown is int or cooldown is float:
		rule["cooldown_ms"] = maxi(int(cooldown), 0)

	rule["triggers"] = _normalize_entries(src.get("triggers", []))
	rule["conditions"] = _normalize_entries(src.get("conditions", []))
	rule["actions"] = _normalize_entries(src.get("actions", []))
	rule["else_actions"] = _normalize_entries(src.get("else_actions", []))
	return rule


static func _normalize_entries(p_raw) -> Array:
	var out: Array = []
	if not (p_raw is Array):
		return out

	for entry in p_raw:
		if typeof(entry) != TYPE_DICTIONARY:
			continue
		var item: Dictionary = (entry as Dictionary).duplicate(true)
		var type := str(item.get("type", ""))
		# An entry without a type can never be dispatched, so it is dropped
		# here instead of reaching the registry as a dead row.
		if type.is_empty():
			continue
		if type == "set_var" and not item.has("op"):
			item["op"] = "="
		# A group with nothing in it evaluates to a constant, but on screen it
		# is an empty box the user cannot tell apart from "ignored" — prune it,
		# and prune a group that only held groups that were pruned.
		if type == "and" or type == "or":
			var children := _normalize_entries(item.get("children", []))
			if children.is_empty():
				continue
			item["children"] = children
		out.append(item)
	return out
