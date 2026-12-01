class_name BlueprintEngine
extends Node

## Runtime half of the rule system. `main._sync_blueprint_engine()` is the only
## place that creates or frees it, so a disabled feature really costs nothing:
## no node, no signal connection, no per-frame work.
##
## Step S3 adds conditions, run modes, cooldowns and variables on top of the
## S2 trigger layer. Actions arrive in S4, so a rule that passes every gate is
## counted but not executed yet.
##
## Id lifecycle: every table below is keyed by rule id, and ids are reused after
## a delete, so `rebuild()` drops them wholesale instead of patching them
## (see `BlueprintData.remove_rule`).

## Every input row that can fire, flattened out of the rule list. One row per
## trigger, because a rule may listen to several bindings.
var _input_rows: Array[Dictionary] = []
## Non-input triggers, one table each. They are kept apart because the way they
## are polled differs: timers count down, state/speaking arrive as signals, and
## a cycle toggle is an edge on `active`.
var _timer_rows: Array[Dictionary] = []
var _state_rows: Array[Dictionary] = []
var _speaking_rows: Array[Dictionary] = []
var _cycle_rows: Array[Dictionary] = []
var _click_rows: Array[Dictionary] = []
## Rules watching the model itself being loaded.
var _load_ids: Array[String] = []
## Hits collected this frame, drained with the same budget as everything else.
## Signals fire while an action is still running, so rules are queued instead of
## run inline: a rule that switches state must not re-enter the engine.
var _pending: Array[String] = []
## cycle index -> last known `active`, for toggle edges.
var _cycle_active: Dictionary = {}
## `model_load` fires once per loaded model, not once per edit.
var _model_loaded := false
## Armed by a press on a sprite, fired on release if it was a tap.
var _tap_rules: Array[String] = []
var _tap_sprite: int = -1
var _tap_from := Vector2.ZERO
var _tap_at: int = 0
## rule id -> the rule dictionary itself (owned by settings_dict.blueprints).
var _rules: Dictionary = {}
## Executed count per rule.
var _fired: Dictionary = {}
## Last condition verdict per rule, for the `on_change` edge and the log.
var _last_result: Dictionary = {}
## Reasons behind the last verdict, shown in the editor log.
var _last_verdict: Dictionary = {}
## rule id -> tick (ms) before which the rule stays silent.
var _cooldown_until: Dictionary = {}
## Variable name -> "model" or "rule".
var _var_scopes: Dictionary = {}
## Model-scoped values, shared by every rule.
var _model_vars: Dictionary = {}
## rule id -> {var name: value}, invisible to the other rules.
var _rule_vars: Dictionary = {}
## channel key -> {frame: int, rule_id: String}. One entry per channel that was
## used this frame; the frame check makes it self-expiring.
var _claims: Dictionary = {}
## Ring buffer of execution results, newest last. The editor shows the tail.
var _log_entries: Array[Dictionary] = []
## Running action chains. Each one holds its own program counter, so a `wait`
## suspends only that rule while the others keep going.
var _contexts: Array[Dictionary] = []

const LOG_LIMIT: int = 50
## Time one frame may spend advancing suspended chains before the rest waits
## for the next frame. Guards against a rule set that is simply too big.
const FRAME_BUDGET_USEC: int = 200
## A chain that queues itself (state -> rule -> state) must not stall a frame.
const PENDING_LIMIT: int = 16
## Floor for the timer trigger: below this the rule would run every frame.
const TIMER_MIN_MS: int = 50
## A tap, not a drag: releasing sooner than this and having moved less than the
## pixel limit fires `sprite_click`. Dragging a sprite is a long press plus
## movement, so the two never fire each other.
const TAP_MAX_MS: int = 250
const TAP_MAX_PX: float = 6.0


func _ready() -> void:
	# A load replaces the whole rule set; a new project clears it.
	Global.load_model.connect(_reset_state)
	Global.new_file.connect(_reset_state)
	# Trigger sources that already exist in the app. Connecting here and nowhere
	# else means a dropped engine really leaves nothing behind.
	Global.animation_state.connect(_on_state_changed)
	Global.speaking.connect(_on_speaking_started)
	Global.not_speaking.connect(_on_speaking_ended)
	# GlobInput already ran this frame: its frame state must be fresh before
	# anything asks "was this just pressed".
	process_priority = 0
	rebuild()


## Re-reads the rule set from the model. Called on creation and whenever the
## rule set changes.
func rebuild() -> void:
	_input_rows.clear()
	_timer_rows.clear()
	_state_rows.clear()
	_speaking_rows.clear()
	_cycle_rows.clear()
	_click_rows.clear()
	_load_ids.clear()
	_pending.clear()
	_cycle_active.clear()
	_rules.clear()
	_fired.clear()
	_last_result.clear()
	_last_verdict.clear()
	_cooldown_until.clear()
	_var_scopes.clear()
	_model_vars.clear()
	_rule_vars.clear()
	_claims.clear()
	# A suspended chain belongs to a rule set that no longer exists.
	_contexts.clear()

	var data = Global.settings_dict.get("blueprints", {})
	if not (data is Dictionary):
		_set_idle()
		return

	for rule in data.get("rules", []):
		if not (rule is Dictionary):
			continue
		var rule_id := str(rule.get("id", ""))
		if rule_id.is_empty():
			continue
		_rules[rule_id] = rule
		_rule_vars[rule_id] = {}
		if not bool(rule.get("enabled", true)):
			continue
		for trigger in rule.get("triggers", []):
			if trigger is Dictionary:
				_collect_trigger(rule_id, trigger)

	_init_variables(data.get("variables", []))
	_take_cycle_snapshot()
	# Created together with the model, so the first build *is* the load.
	if not _model_loaded:
		_model_loaded = true
		_queue_load_rules()
	_set_idle()


## One trigger row -> the table that polls it. Unknown types are dropped here:
## the registry is the only source of types, and a stale save must not crash.
func _collect_trigger(p_rule_id: String, p_trigger: Dictionary) -> void:
	var type := str(p_trigger.get("type", ""))
	match type:
		"input":
			var event = p_trigger.get("event", null)
			# A half-written row without a usable event can never fire; skipping
			# it keeps the poll loop free of per-frame null checks.
			if not (event is InputEvent):
				return
			_input_rows.append({
				"rule_id": p_rule_id,
				"event": event,
				"inclusive": bool(p_trigger.get("inclusive", true)),
				"chord": p_trigger.get("chord", []),
			})
		"timer":
			# `seconds` is what the editor writes; a zero interval would fire on
			# every frame, so it is floored instead.
			var interval := int(max(TIMER_MIN_MS / 1000.0, float(p_trigger.get("seconds", 1.0))) * 1000.0)
			_timer_rows.append({
				"rule_id": p_rule_id,
				"interval_ms": interval,
				"next_at": Time.get_ticks_msec() + interval,
			})
		"state_change":
			_state_rows.append({"rule_id": p_rule_id, "index": int(p_trigger.get("index", -1))})
		"speaking_start":
			_speaking_rows.append({"rule_id": p_rule_id, "on_start": true})
		"speaking_end":
			_speaking_rows.append({"rule_id": p_rule_id, "on_start": false})
		"cycle_toggle":
			_cycle_rows.append({"rule_id": p_rule_id, "index": int(p_trigger.get("index", -1))})
		"sprite_click":
			_click_rows.append({"rule_id": p_rule_id, "sprite_id": int(p_trigger.get("sprite_id", -1))})
		"model_load":
			_load_ids.append(p_rule_id)


## Executed count for one rule. Resets on model load, like the rules.
func get_hit_count(p_rule_id: String) -> int:
	return int(_fired.get(p_rule_id, 0))


func total_hits() -> int:
	var total: int = 0
	for count in _fired.values():
		total += int(count)
	return total


func input_row_count() -> int:
	return _input_rows.size()


## Why the last evaluation of a rule failed, for the editor log.
func last_verdict(p_rule_id: String) -> Dictionary:
	return _last_verdict.get(p_rule_id, {})


## Rules share `model` variables and cannot see each other's `rule` variables,
## so every read and write has to say which rule is asking.
func get_variable(p_rule_id: String, p_name: String) -> Variant:
	if str(_var_scopes.get(p_name, DEFAULT_SCOPE)) == "model":
		return _model_vars.get(p_name, null)
	var names: Dictionary = _rule_vars.get(p_rule_id, {})
	return names.get(p_name, null)


## Undeclared variables are shared. The editor has no panel to declare one, so
## a rule-scoped value would be unreachable from any other rule -- and the
## "initialize on load, add on press" pattern needs exactly that. A declared
## `rule` scope still wins, and a declared `model` one is what templates use.
const DEFAULT_SCOPE := "model"


## The editor collects every literal in a LineEdit, so "5" arrives as text. A
## value that parses as a number has to be stored as one, otherwise `+ 5` starts
## from 0 and `>= 3` falls back to comparing the two strings.
static func _coerce_literal(p_value):
	if p_value is String:
		var text := (p_value as String).strip_edges()
		if text.is_valid_float():
			return float(text)
	return p_value


func set_variable(p_rule_id: String, p_name: String, p_value) -> void:
	var value = _coerce_literal(p_value)
	if str(_var_scopes.get(p_name, DEFAULT_SCOPE)) == "model":
		_model_vars[p_name] = value
		return
	if not _rule_vars.has(p_rule_id):
		_rule_vars[p_rule_id] = {}
	(_rule_vars[p_rule_id] as Dictionary)[p_name] = value


func _process(p_delta: float) -> void:
	_poll_input()
	_poll_timers()
	_poll_cycles()
	# Signal hits are queued: draining them here keeps the per-frame budget and
	# the "one action chain at a time" rule intact.
	_drain_pending()
	_tick_contexts(p_delta)


## `sprite_click` means a tap. Firing on the press would also fire at the start
## of every drag, so the press only arms and the release decides: too slow or
## moved too far turns it into a drag and the rules stay quiet.
func _input(p_event: InputEvent) -> void:
	# Motion is tracked from here because a Control may consume it, and a drag
	# that never reports movement would still fire as a tap.
	if _tap_rules.is_empty() or not (p_event is InputEventMouseMotion):
		return
	if (_tap_from - (p_event as InputEventMouseMotion).position).length() > TAP_MAX_PX:
		_tap_rules.clear()


## Buttons come from `_unhandled_input`, so a click on a panel button that
## happens to sit over a sprite does not arm a rule.
func _unhandled_input(p_event: InputEvent) -> void:
	if _click_rows.is_empty() or not (p_event is InputEventMouseButton):
		return
	var click := p_event as InputEventMouseButton
	if click.button_index != MOUSE_BUTTON_LEFT:
		return
	if click.pressed:
		_arm_tap(click.position)
		return
	_release_tap(click.position)


func _arm_tap(p_point: Vector2) -> void:
	_tap_rules.clear()
	_tap_sprite = _sprite_at(p_point)
	if _tap_sprite < 0:
		return
	_tap_from = p_point
	_tap_at = Time.get_ticks_msec()
	for row in _click_rows:
		if int(row["sprite_id"]) < 0 or int(row["sprite_id"]) == _tap_sprite:
			_tap_rules.append(str(row["rule_id"]))


func _release_tap(p_point: Vector2) -> void:
	if _tap_rules.is_empty():
		return
	var moved: float = (_tap_from - p_point).length()
	var held: int = Time.get_ticks_msec() - _tap_at
	var rules := _tap_rules.duplicate()
	_tap_rules.clear()
	# The sprite may have been hidden or dragged away between press and release.
	if moved > TAP_MAX_PX or held > TAP_MAX_MS:
		return
	if _sprite_at(p_point) != _tap_sprite:
		return
	for rule_id in rules:
		_queue_hit(str(rule_id))


func _poll_timers() -> void:
	if _timer_rows.is_empty():
		return
	var now := Time.get_ticks_msec()
	for row in _timer_rows:
		if now < int(row["next_at"]):
			continue
		# Skipping whole periods keeps a stalled frame from firing a burst.
		var interval: int = int(row["interval_ms"])
		var next_at: int = int(row["next_at"])
		while next_at <= now:
			next_at += interval
		row["next_at"] = next_at
		_queue_hit(str(row["rule_id"]))


## `cycle.active` is flipped from three places (key, rule, load) and only the
## key path has a signal, so the edge is read off the data instead.
func _poll_cycles() -> void:
	if _cycle_rows.is_empty():
		return
	var cycles = Global.settings_dict.get("cycles", [])
	if not (cycles is Array):
		return
	var list: Array = cycles
	for i in list.size():
		var active := bool((list[i] as Dictionary).get("active", false))
		if bool(_cycle_active.get(i, false)) == active:
			continue
		_cycle_active[i] = active
		for row in _cycle_rows:
			var index: int = int(row["index"])
			if index < 0 or index == i:
				_queue_hit(str(row["rule_id"]))


func _take_cycle_snapshot() -> void:
	_cycle_active.clear()
	var cycles = Global.settings_dict.get("cycles", [])
	if not (cycles is Array):
		return
	var list: Array = cycles
	for i in list.size():
		_cycle_active[i] = bool((list[i] as Dictionary).get("active", false))


func _on_state_changed(p_state: int) -> void:
	for row in _state_rows:
		var index: int = int(row["index"])
		if index < 0 or index == p_state:
			_queue_hit(str(row["rule_id"]))


func _on_speaking_started() -> void:
	_queue_speaking(true)


func _on_speaking_ended() -> void:
	_queue_speaking(false)


func _queue_speaking(p_on_start: bool) -> void:
	for row in _speaking_rows:
		if bool(row["on_start"]) == p_on_start:
			_queue_hit(str(row["rule_id"]))


func _queue_load_rules() -> void:
	for rule_id in _load_ids:
		_queue_hit(rule_id)


## Deduplicated: two triggers of the same rule in one frame mean one run, which
## is what the rule author expects from a single key press.
func _queue_hit(p_rule_id: String) -> void:
	if _pending.size() >= PENDING_LIMIT or _pending.has(p_rule_id):
		return
	_pending.append(p_rule_id)
	set_process(true)


func _drain_pending() -> void:
	if _pending.is_empty():
		return
	# Copy first: running a rule may queue another hit, which belongs to the
	# next frame rather than to this loop.
	var batch := _pending.duplicate()
	_pending.clear()
	for rule_id in batch:
		run_rule(str(rule_id))
	_set_idle()


## Path to the collision shape the sprite already uses for grabbing. Reusing it
## keeps "clickable" meaning the same thing everywhere instead of inventing a
## second hit box from the texture.
const HIT_SHAPE_PATH := "Modifier1/Rotation/Modifier/Sprite2D/HitDetection/Coll"


## Topmost sprite under the point, or -1. The last match wins, which matches the
## draw order of siblings.
func _sprite_at(p_point: Vector2) -> int:
	var found := -1
	for node in get_tree().get_nodes_in_group("Sprites"):
		if not bool(node.visible) or not node.was_active_before:
			continue
		var coll = node.get_node_or_null(HIT_SHAPE_PATH)
		if coll == null or not (coll is CollisionShape2D) or coll.shape == null:
			continue
		if _shape_has_point(coll, _to_canvas_space(p_point, node)):
			found = int(node.sprite_id)
	return found


## Sprites live in their own SubViewport, so a click that arrives on the main
## viewport has to be mapped through the container before it can be compared
## with a sprite's transform.
func _to_canvas_space(p_point: Vector2, p_node: Node) -> Vector2:
	var vp := p_node.get_viewport()
	if vp == null or vp == get_viewport():
		return p_point
	var container := vp.get_parent()
	if not (container is SubViewportContainer):
		return p_point
	var local: Vector2 = container.get_global_transform_with_canvas().affine_inverse() * p_point
	var shrink: float = float((container as SubViewportContainer).stretch_shrink)
	if shrink > 0.0:
		local /= shrink
	# The container gives screen coordinates; the sprite's transform is in world
	# space, and that viewport has a camera of its own.
	return vp.get_canvas_transform().affine_inverse() * local


func _shape_has_point(p_coll: CollisionShape2D, p_point: Vector2) -> bool:
	var local: Vector2 = p_coll.global_transform.affine_inverse() * p_point
	var shape: Shape2D = p_coll.shape
	if shape is CircleShape2D:
		return local.length() <= shape.radius
	if shape is RectangleShape2D:
		return Rect2(-shape.size * 0.5, shape.size).has_point(local)
	if shape is CapsuleShape2D:
		var half: float = maxf(0.0, shape.height * 0.5 - shape.radius)
		var clamped := Vector2(local.x, clampf(local.y, -half, half))
		return local.distance_to(clamped) <= shape.radius
	return false


func _poll_input() -> void:
	# Typing a rule name must not fire the rule that listens to that key.
	var focus: Control = get_viewport().gui_get_focus_owner()
	if focus is LineEdit or focus is TextEdit:
		return

	for row in _input_rows:
		if GlobInput.is_input_just_pressed(row["event"], row["inclusive"], row["chord"]):
			run_rule(row["rule_id"])


## Every gate a trigger hit has to pass: cooldown, conditions, run mode.
## Public so the editor's "test this rule" button can drive it by hand.
func run_rule(p_rule_id: String) -> void:
	var rule = _rules.get(p_rule_id, null)
	if not (rule is Dictionary):
		return

	var now := Time.get_ticks_msec()
	# Silence during the cooldown is total: the verdict is not even recorded,
	# so a condition that turned true meanwhile still fires once it expires.
	if now < int(_cooldown_until.get(p_rule_id, 0)):
		return

	var verdict := _evaluate_conditions(p_rule_id, rule)
	var passed: bool = verdict["ok"]
	_last_verdict[p_rule_id] = verdict

	var previous := bool(_last_result.get(p_rule_id, false))
	_last_result[p_rule_id] = passed

	# `on_change` wants the false -> true edge only; `always` takes every hit.
	if not passed:
		# A rule that silently does nothing is indistinguishable from a broken
		# one, so every gate that stops the run says why in the log.
		_log(p_rule_id, "skipped", "condition: %s" % str(verdict.get("fail_type", "")))
		# 「否则…」 means "run when the condition does not hold", so this is a
		# branch rather than the end of the rule.
		_start_else(p_rule_id, rule)
		return
	if str(rule.get("run_mode", "on_change")) != "always" and previous:
		_log(p_rule_id, "skipped", "no change")
		return

	_fired[p_rule_id] = get_hit_count(p_rule_id) + 1
	_start_context(p_rule_id, rule.get("actions", []))
	var cooldown := int(rule.get("cooldown_ms", BlueprintData.DEFAULT_COOLDOWN_MS))
	if cooldown > 0:
		_cooldown_until[p_rule_id] = now + cooldown
	_set_idle()


## Starts a chain and runs it until it either finishes or hits a `wait`.
func _start_context(p_rule_id: String, p_actions, p_in_else := false) -> void:
	if not (p_actions is Array) or (p_actions as Array).is_empty():
		return
	_contexts.append({
		"rule_id": p_rule_id,
		"actions": p_actions,
		"pc": 0,
		"wait_left": 0.0,
		# Set for the else chain: a failing `branch` inside it must stop there
		# instead of jumping back to the same list forever.
		"in_else": p_in_else,
	})
	_step_context(_contexts[_contexts.size() - 1])


func _start_else(p_rule_id: String, p_rule: Dictionary) -> void:
	var otherwise = p_rule.get("else_actions", [])
	if not (otherwise is Array) or (otherwise as Array).is_empty():
		return
	_start_context(p_rule_id, otherwise, true)


## Advances one chain. Returns false once it has nothing left to run.
##
## `wait` suspends only this chain: the counter stays on the next action and the
## ticker picks it up when the timer drains.
func _step_context(p_ctx: Dictionary) -> bool:
	var actions = p_ctx["actions"]
	if not (actions is Array):
		return false

	var list: Array = actions
	while int(p_ctx["pc"]) < list.size():
		var action = list[int(p_ctx["pc"])]
		p_ctx["pc"] = int(p_ctx["pc"]) + 1
		if not (action is Dictionary):
			continue

		var type := str((action as Dictionary).get("type", ""))
		if type == "wait":
			var seconds := float((action as Dictionary).get("seconds", 0.0))
			if seconds > 0.0:
				p_ctx["wait_left"] = seconds
				return true
			continue

		if type == "branch":
			# False abandons the rest of `actions` and runs the rule's
			# `else_actions` instead, which is the if/else of this system.
			if not _branch_taken(p_ctx, action):
				if bool(p_ctx.get("in_else", false)):
					return false
				var rule = _rules.get(p_ctx["rule_id"], null)
				var otherwise = (rule as Dictionary).get("else_actions", []) if rule is Dictionary else []
				var else_list: Array = otherwise if otherwise is Array else []
				if else_list.is_empty():
					return false
				p_ctx["actions"] = else_list
				p_ctx["pc"] = 0
				list = else_list
			continue

		_run_leaf(p_ctx, action)
	return false


func _branch_taken(p_ctx: Dictionary, p_action: Dictionary) -> bool:
	var verdict := BlueprintConditions.evaluate(
		p_action.get("condition", {}), _build_ctx(str(p_ctx["rule_id"])))
	return bool(verdict["ok"])


## Flow actions handled here; everything else is a runtime action and goes
## through the same refusal path the channel layer checks.
func _run_leaf(p_ctx: Dictionary, p_action: Dictionary) -> void:
	var rule_id := str(p_ctx["rule_id"])
	match str(p_action.get("type", "")):
		"log":
			_log(rule_id, "log", str(p_action.get("text", "")))
		"set_var":
			set_variable(rule_id, str(p_action.get("name", "")), p_action.get("value", null))
		"change_var":
			_change_var(rule_id, p_action)
		_:
			var reason := _run_action(rule_id, p_action)
			if not reason.is_empty():
				_log(rule_id, "denied", reason)


## Arithmetic on numbers, concatenation for text. A division by zero is ignored
## instead of producing INF, which would poison every later comparison.
func _change_var(p_rule_id: String, p_action: Dictionary) -> void:
	var name := str(p_action.get("name", ""))
	if name.is_empty():
		return

	if str(p_action.get("op", "+")) == "append":
		set_variable(p_rule_id, name, str(get_variable(p_rule_id, name)) + str(p_action.get("value", "")))
		return

	var current = get_variable(p_rule_id, name)
	# Both sides come out of the editor as text, and `float("5")` is what turns
	# a typed 5 into an addend; without this the sum silently added zero.
	var left = _coerce_literal(current)
	var right = _coerce_literal(p_action.get("value", 0))
	var a := float(left) if (left is int or left is float) else 0.0
	var b := float(right) if (right is int or right is float) else 0.0
	match str(p_action.get("op", "+")):
		"+": set_variable(p_rule_id, name, a + b)
		"-": set_variable(p_rule_id, name, a - b)
		"*": set_variable(p_rule_id, name, a * b)
		"/":
			if is_zero_approx(b):
				return
			set_variable(p_rule_id, name, a / b)


func _tick_contexts(p_delta: float) -> void:
	if _contexts.is_empty():
		return

	var start := Time.get_ticks_usec()
	var i := 0
	while i < _contexts.size():
		var ctx: Dictionary = _contexts[i]
		if float(ctx["wait_left"]) > 0.0:
			ctx["wait_left"] = float(ctx["wait_left"]) - p_delta
			if float(ctx["wait_left"]) > 0.0:
				i += 1
				continue
			ctx["wait_left"] = 0.0

		if not _step_context(ctx):
			_contexts.remove_at(i)
			continue
		i += 1
		# Over budget: the rest resumes next frame rather than stalling this one.
		if Time.get_ticks_usec() - start > FRAME_BUDGET_USEC:
			break

	_set_idle()


func _run_action(p_rule_id: String, p_action: Dictionary) -> String:
	var type := str(p_action.get("type", ""))
	match type:
		"show_sprite", "hide_sprite", "toggle_sprite":
			return _sprite_action(p_rule_id, type, int(p_action.get("sprite_id", 0)))
		"set_layer_visible":
			return _layer_action(p_rule_id, int(p_action.get("sprite_id", 0)),
				bool(p_action.get("visible", true)))
		"switch_state":
			# The state channel never denies: the last switch of the frame wins,
			# which is what a user pressing two rules at once expects to see.
			return BlueprintActions.switch_state(int(p_action.get("index", -1)))
		"cycle_on", "cycle_off", "cycle_next", "cycle_prev", "cycle_to":
			return _cycle_action(p_rule_id, type, int(p_action.get("index", -1)),
				int(p_action.get("pos", 0)))
		_:
			return "unknown action '%s'" % type


func _sprite_action(p_rule_id: String, p_type: String, p_sprite_id: int) -> String:
	var actor := _find_sprite(p_sprite_id)
	if actor == null:
		return "sprite %d not found" % p_sprite_id
	var claim := _claim("sprite:%d" % p_sprite_id, p_rule_id)
	if not claim["ok"]:
		return "denied by %s" % claim["holder"]
	match p_type:
		"show_sprite": return BlueprintActions.show_sprite(actor)
		"hide_sprite": return BlueprintActions.hide_sprite(actor)
		_:
			return BlueprintActions.toggle_sprite(actor)


func _layer_action(p_rule_id: String, p_sprite_id: int, p_visible: bool) -> String:
	var actor := _find_sprite(p_sprite_id)
	if actor == null:
		return "sprite %d not found" % p_sprite_id
	var claim := _claim("layer:%d" % p_sprite_id, p_rule_id)
	if not claim["ok"]:
		return "denied by %s" % claim["holder"]
	return BlueprintActions.set_layer_visible(actor, p_visible)


func _cycle_action(p_rule_id: String, p_type: String, p_index: int, p_pos: int) -> String:
	var cycle = _cycle_at(p_index)
	if not (cycle is Dictionary):
		return "cycle %d does not exist" % p_index
	# One channel per cycle: two rules driving different cycles must both run.
	var claim := _claim("cycle:%d" % p_index, p_rule_id)
	if not claim["ok"]:
		return "denied by %s" % claim["holder"]
	match p_type:
		"cycle_on": return BlueprintActions.cycle_on(cycle, p_pos)
		"cycle_off": return BlueprintActions.cycle_off(cycle)
		"cycle_next": return BlueprintActions.cycle_next(cycle)
		"cycle_prev": return BlueprintActions.cycle_prev(cycle)
		_:
			return BlueprintActions.cycle_to(cycle, p_pos)


## Reserves a channel for this frame. A second rule asking for a channel that is
## already taken in the same frame is refused instead of queued: queueing would
## make the action land seconds later and read as a lag bug.
func _claim(p_channel: String, p_rule_id: String) -> Dictionary:
	var frame := Engine.get_process_frames()
	var holder: Dictionary = _claims.get(p_channel, {})
	if int(holder.get("frame", -1)) == frame and str(holder.get("rule_id", "")) != p_rule_id:
		return {"ok": false, "holder": str(holder.get("rule_id", ""))}
	_claims[p_channel] = {"frame": frame, "rule_id": p_rule_id}
	return {"ok": true, "holder": ""}


func _find_sprite(p_sprite_id: int) -> Node:
	for node in get_tree().get_nodes_in_group("Sprites"):
		if int(node.sprite_id) == p_sprite_id:
			return node
	return null


func _cycle_at(p_index: int):
	var cycles = Global.settings_dict.get("cycles", [])
	if not (cycles is Array):
		return null
	var list: Array = cycles
	if p_index < 0 or p_index >= list.size():
		return null
	return list[p_index]


func _log(p_rule_id: String, p_result: String, p_reason: String) -> void:
	if _log_entries.size() >= LOG_LIMIT:
		_log_entries.pop_front()
	var entry := {
		"time": Time.get_ticks_msec(),
		"rule_id": p_rule_id,
		"result": p_result,
		"reason": p_reason,
	}
	_log_entries.append(entry)
	# Printing is opt-in: a normal session has no console to read it and the
	# headless probes rely on stdout staying quiet. The signal is not opt-in --
	# the editor's log panel would otherwise only refresh on manual actions.
	if Global.blueprint_console_mirror:
		print("[blueprint] %s  %s  %s" % [p_rule_id, p_result, p_reason])
	Global.blueprint_logged.emit(entry)


func get_log() -> Array[Dictionary]:
	return _log_entries


func _evaluate_conditions(p_rule_id: String, p_rule: Dictionary) -> Dictionary:
	var conditions = p_rule.get("conditions", [])
	if not (conditions is Array):
		return {"ok": true, "fail_index": -1, "fail_type": "", "fail_child": -1}
	return BlueprintConditions.evaluate_all(conditions, _build_ctx(p_rule_id))


## Read-only view of the model for the condition evaluator. The closures carry
## the rule id, because a `rule`-scoped variable only exists inside its rule.
func _build_ctx(p_rule_id: String) -> Dictionary:
	return {
		"vars": func(p_name: String) -> Variant: return get_variable(p_rule_id, p_name),
		"state_index": int(Global.current_state),
		"is_cycle_active": func(p_index: int) -> bool: return _cycle_is_active(p_index),
		"is_sprite_shown": func(p_sprite_id: int) -> bool: return _sprite_is_shown(p_sprite_id),
	}


func _cycle_is_active(p_index: int) -> bool:
	var cycles = Global.settings_dict.get("cycles", [])
	if not (cycles is Array):
		return false
	var list: Array = cycles
	if p_index < 0 or p_index >= list.size():
		return false
	return bool((list[p_index] as Dictionary).get("active", false))


func _sprite_is_shown(p_sprite_id: int) -> bool:
	for node in get_tree().get_nodes_in_group("Sprites"):
		if int(node.sprite_id) == p_sprite_id:
			# Only the per-sprite flag counts: `is_visible_in_tree()` is already
			# true for nested sprites their parent has put to sleep.
			return bool(node.was_active_before)
	return false


func _init_variables(p_variables) -> void:
	if not (p_variables is Array):
		return
	for entry in p_variables:
		if not (entry is Dictionary):
			continue
		var name := str(entry.get("name", ""))
		if name.is_empty():
			continue
		var scope := str(entry.get("scope", "model"))
		# Declared defaults come from the same LineEdit world as action values.
		var default = _coerce_literal(entry.get("default", null))
		_var_scopes[name] = scope
		if scope == "model":
			_model_vars[name] = default
			continue
		# A rule-scoped variable is one value per rule: every rule starts from
		# the same default but none of them reads another's copy.
		for rule_id in _rule_vars:
			(_rule_vars[rule_id] as Dictionary)[name] = default


func _reset_state() -> void:
	# Ids may have been freed and reused by the incoming model, so nothing in
	# these tables can be trusted afterwards.
	_model_loaded = false
	rebuild()


func _set_idle() -> void:
	# Nothing to poll and nothing suspended means nothing to run: the idle
	# engine must not touch the frame budget at all.
	var polling: bool = not _input_rows.is_empty() or not _timer_rows.is_empty() \
		or not _cycle_rows.is_empty()
	set_process(polling or not _pending.is_empty() or not _contexts.is_empty())
