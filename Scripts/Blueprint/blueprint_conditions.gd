class_name BlueprintConditions

## Evaluates one condition row against a read-only context.
##
## Pure on purpose: nothing here touches Global, so the headless probes can
## drive every branch with a fake context and count how many rows actually ran.
##
## Context keys (all optional):
##   vars             Callable(name: String) -> Variant
##   state_index      int
##   is_cycle_active  Callable(index: int) -> bool
##   is_sprite_shown  Callable(sprite_id: int) -> bool
##
## `p_probe`, when non-empty, gets `evals` bumped once per leaf row evaluated.
## Group rows do not count themselves, so the number reads as "how many actual
## conditions ran". That is how a short circuit is proven: a skipped row must
## not show up.
##
## Returns {ok: bool, index: int}. `index` is the failing child of an and/or
## group and -1 when the row itself passed or failed on its own.


static func evaluate(p_cond, p_ctx: Dictionary, p_probe: Dictionary = {}) -> Dictionary:
	if not (p_cond is Dictionary):
		return _verdict(false, -1)

	var cond: Dictionary = p_cond
	var type := str(cond.get("type", ""))
	if not p_probe.is_empty() and type != "and" and type != "or":
		p_probe["evals"] = int(p_probe.get("evals", 0)) + 1

	match type:
		"compare":
			return _verdict(_compare_row(cond, p_ctx), -1)
		"var_is_true":
			return _verdict(_truthy(_read_var(str(cond.get("name", "")), p_ctx)), -1)
		"state_is":
			return _verdict(_read_state(p_ctx) == int(cond.get("index", -1)), -1)
		"cycle_is_active":
			return _verdict(_read_cycle(cond, p_ctx), -1)
		"sprite_is_shown":
			return _verdict(_read_sprite(cond, p_ctx), -1)
		"and":
			return _group(cond, p_ctx, p_probe, true)
		"or":
			return _group(cond, p_ctx, p_probe, false)
		_:
			# A row whose type this build does not know can never be trusted to
			# hold, so it fails instead of silently passing the rule.
			return _verdict(false, -1)


## Whole rule: flat list, implicit AND. Stops at the first false row and
## reports which one it was, because that index is what the log shows the user.
static func evaluate_all(p_conditions, p_ctx: Dictionary, p_probe: Dictionary = {}) -> Dictionary:
	if not (p_conditions is Array) or (p_conditions as Array).is_empty():
		return {"ok": true, "fail_index": -1, "fail_type": "", "fail_child": -1}

	var list: Array = p_conditions
	for i in list.size():
		var verdict := evaluate(list[i], p_ctx, p_probe)
		if not verdict["ok"]:
			var cond: Dictionary = list[i] if list[i] is Dictionary else {}
			return {
				"ok": false,
				"fail_index": i,
				"fail_type": str(cond.get("type", "")),
				"fail_child": int(verdict["index"]),
			}
	return {"ok": true, "fail_index": -1, "fail_type": "", "fail_child": -1}


static func _group(p_cond: Dictionary, p_ctx: Dictionary, p_probe: Dictionary, p_all: bool) -> Dictionary:
	var children = p_cond.get("children", [])
	if not (children is Array) or (children as Array).is_empty():
		# An empty group asserts nothing: true for and, false for or.
		return _verdict(p_all, -1)

	var list: Array = children
	for i in list.size():
		var verdict := evaluate(list[i], p_ctx, p_probe)
		if p_all and not verdict["ok"]:
			# Everything after the first false child must stay unevaluated.
			return _verdict(false, i)
		if not p_all and verdict["ok"]:
			return _verdict(true, -1)
	return _verdict(p_all, -1)


static func _compare_row(p_cond: Dictionary, p_ctx: Dictionary) -> bool:
	var left = _resolve(p_cond.get("left", null), p_ctx)
	var right = _resolve(p_cond.get("right", null), p_ctx)
	return _compare(left, right, str(p_cond.get("op", "==")))


## Right-hand sides are literal sources; only `var` reaches into the model.
static func _resolve(p_value, p_ctx: Dictionary) -> Variant:
	if not (p_value is Dictionary):
		return p_value

	var source: Dictionary = p_value
	match str(source.get("src", "num")):
		"var":
			return _read_var(str(source.get("name", "")), p_ctx)
		"text":
			return str(source.get("value", ""))
		"num":
			return float(source.get("value", 0.0))
		_:
			return source.get("value", null)


static func _compare(p_left, p_right, p_op: String) -> bool:
	# Numbers compare numerically; anything else falls back to the text the
	# editor shows, and only equality makes sense there.
	if _is_number(p_left) and _is_number(p_right):
		var a := float(p_left)
		var b := float(p_right)
		match p_op:
			"==": return is_equal_approx(a, b)
			"!=": return not is_equal_approx(a, b)
			">": return a > b
			"<": return a < b
			">=": return a >= b
			"<=": return a <= b
		return false

	if p_left is bool or p_right is bool:
		match p_op:
			"==": return bool(p_left) == bool(p_right)
			"!=": return bool(p_left) != bool(p_right)
		return false

	var a := str(p_left)
	var b := str(p_right)
	match p_op:
		"==": return a == b
		"!=": return a != b
	return false


## Truthiness for `var_is_true`. A saved bool is taken as-is; numbers are true
## when non-zero and text when non-empty, matching what the editor promises.
static func _truthy(p_value) -> bool:
	if p_value == null:
		return false
	if p_value is bool:
		return p_value
	if p_value is int or p_value is float:
		return not is_zero_approx(float(p_value))
	if p_value is String:
		return not (p_value as String).is_empty()
	return false


static func _is_number(p_value) -> bool:
	return p_value is int or p_value is float


static func _read_var(p_name: String, p_ctx: Dictionary) -> Variant:
	var reader = p_ctx.get("vars")
	if reader is Callable:
		return (reader as Callable).call(p_name)
	return null


static func _read_state(p_ctx: Dictionary) -> int:
	return int(p_ctx.get("state_index", -1))


static func _read_cycle(p_cond: Dictionary, p_ctx: Dictionary) -> bool:
	var reader = p_ctx.get("is_cycle_active")
	if reader is Callable:
		return bool((reader as Callable).call(int(p_cond.get("index", -1))))
	return false


static func _read_sprite(p_cond: Dictionary, p_ctx: Dictionary) -> bool:
	var reader = p_ctx.get("is_sprite_shown")
	if reader is Callable:
		return bool((reader as Callable).call(int(p_cond.get("sprite_id", 0))))
	return false


static func _verdict(p_ok: bool, p_index: int) -> Dictionary:
	return {"ok": p_ok, "index": p_index}
