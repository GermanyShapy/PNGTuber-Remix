extends Node

@export var actor : SpriteObject
@export var mesh : CustomMesh = null

@onready var dragger : Node2D = %Dragger
@onready var modifier_node : Node2D = %Modifier
@onready var modifier1_node : Node2D = %Modifier1
@onready var sprite_node : Node = %Sprite2D
@onready var follow_component : Node = %FollowPosition
@onready var rotation_node : Node2D = %Rotation

var applied_pos : Vector2 = Vector2.ZERO
var applied_rotation : float = 0.0
var applied_scale : Vector2 = Vector2.ONE

var hit_rotation : float = 0.0

var last_wobble_pos : Vector2 = Vector2.ZERO
var glob : Vector2 = Vector2.ZERO

var follow_point_rot : float = 0.0
var should_rot_rotation : float = 0.0
var last_rot : float = 0.0
var paused_rotation : float = 0.0

var paused_wobble : Vector2 = Vector2.ZERO

var calc_length : float = 0.0

var prev_smoothed_pos : Vector2 = Vector2.ZERO
var has_prev : bool = false
var biased : float = 0.0

var ik_smoothed_rot : float = 0.0
var ik_angular_velocity : float = 0.0

var last_modifier_position : Vector2 = Vector2.ZERO
var shadow_target : Vector2 = Vector2.ZERO

var index_change_len : float = 0.0
var index_change_len_y : float = 0.0

var last_mouse_position : Vector2 = Vector2.ZERO
var last_dist : Vector2 = Vector2.ZERO
var applied_pos_offset : Vector2 = Vector2.ZERO

# Per-frame parameter snapshot, refreshed by _refresh_frame_params(). Untyped:
# values come straight from sprite_data and keep its null semantics.
var mv_static_obj
var mv_should_rotate
var mv_hidden_item
var mv_rainbow
var mv_tint
var mv_xAmp
var mv_xFrq
var mv_yAmp
var mv_yFrq
var mv_dragSpeed
var mv_physics
var mv_ignore_bounce
var mv_stretchAmount
var mv_phys_eff
var mv_rdragStr
var mv_rot_frq
var mv_rLimitMin
var mv_rLimitMax
var mv_follow_wa_tip
var mv_world_axis_movement
var mv_index_change
var mv_index_change_y
var mv_hit_physics

var modifier_global : Vector2 =  Vector2.ZERO
var yvel : float = 0.0

# %Modifier1's inverse global transform (and frame number) from the previous physics frame.
# With physics off the lag is two samples taken in their own anchor frames, so a parent's
# motion cancels; the inverse serves both that measurement and the drag carry.
var prev_modifier1_inv : Transform2D = Transform2D.IDENTITY
var prev_modifier1_frame : int = -1

# Static-skip. `skip_wrote` is raised by every pose write in the tick, so the
# next tick knows whether re-deriving could change anything; it starts true so
# the first tick always runs. `skip_prev_neutral` makes the tick that turns
# neutral run in full, so a settling sprite never skips mid-convergence.
# `skip_was_skipping` marks that the last tick exited early, so the first live
# tick can re-seat the dragger instead of lerping across the gap.
# `skip_debug_force_full` is a probe-only switch: it keeps this tick on the old
# full path so both branches can be A/B'd inside one process.
var skip_wrote : bool = true
var skip_prev_neutral : bool = false
var skip_was_skipping : bool = false
var skip_debug_force_full : bool = false

# Snapshot validity: save_state()/get_state() raise the actor's data_ver, so a
# tick whose inputs did not move skips the 22-key read. The audit re-reads every
# AUDIT_INTERVAL ticks in case a writer misses the bump and never self-heals.
const AUDIT_INTERVAL : int = 120
var seen_data_ver : int = -1
var seen_mouth_ver : int = -1
var mv_shared : bool = true
var audit_left : int = -1

func _ready() -> void:
	var initial_pos : Vector2 = actor.global_position
	applied_pos = initial_pos
	glob = initial_pos
	await get_tree().create_timer(0.025).timeout
	ik_smoothed_rot = modifier1_node.global_rotation
	last_modifier_position = sprite_node.global_position
	dragger.top_level = true
	dragger.global_position = modifier_node.global_position

# Direct sprite_data reads beat per-call get_value() overhead; mouth-variant
# sprites (shared_movement=false) keep get_value() for its prefix fallback.
func _refresh_frame_params() -> void:
	var d: Dictionary = actor.sprite_data
	mv_shared = d.get("shared_movement") == true
	mv_static_obj = d.get("static_obj")
	mv_should_rotate = d.get("should_rotate")
	mv_hidden_item = d.get("hidden_item")
	mv_rainbow = d.get("rainbow")
	mv_tint = d.get("tint")
	mv_xAmp = d.get("xAmp")
	mv_xFrq = d.get("xFrq")
	mv_yAmp = d.get("yAmp")
	mv_yFrq = d.get("yFrq")
	mv_dragSpeed = d.get("dragSpeed")
	mv_physics = d.get("physics")
	mv_ignore_bounce = d.get("ignore_bounce")
	mv_stretchAmount = d.get("stretchAmount")
	mv_phys_eff = d.get("phys_eff")
	mv_rdragStr = d.get("rdragStr")
	mv_rot_frq = d.get("rot_frq")
	mv_rLimitMin = d.get("rLimitMin")
	mv_rLimitMax = d.get("rLimitMax")
	mv_follow_wa_tip = d.get("follow_wa_tip")
	mv_world_axis_movement = d.get("world_axis_movement")
	mv_index_change = d.get("index_change")
	mv_index_change_y = d.get("index_change_y")
	mv_hit_physics = d.get("hit_physics")
	if not d.shared_movement:
		mv_static_obj = actor.get_value("static_obj")
		mv_should_rotate = actor.get_value("should_rotate")
		mv_hidden_item = actor.get_value("hidden_item")
		mv_rainbow = actor.get_value("rainbow")
		mv_tint = actor.get_value("tint")
		mv_xAmp = actor.get_value("xAmp")
		mv_xFrq = actor.get_value("xFrq")
		mv_yAmp = actor.get_value("yAmp")
		mv_yFrq = actor.get_value("yFrq")
		mv_dragSpeed = actor.get_value("dragSpeed")
		mv_physics = actor.get_value("physics")
		mv_ignore_bounce = actor.get_value("ignore_bounce")
		mv_stretchAmount = actor.get_value("stretchAmount")
		mv_phys_eff = actor.get_value("phys_eff")
		mv_rdragStr = actor.get_value("rdragStr")
		mv_rot_frq = actor.get_value("rot_frq")
		mv_rLimitMin = actor.get_value("rLimitMin")
		mv_rLimitMax = actor.get_value("rLimitMax")
		mv_follow_wa_tip = actor.get_value("follow_wa_tip")
		mv_world_axis_movement = actor.get_value("world_axis_movement")
		mv_index_change = actor.get_value("index_change")
		mv_index_change_y = actor.get_value("index_change_y")
		mv_hit_physics = actor.get_value("hit_physics")

# A tick is inert only when no driver below can change the pose. static_obj is
# excluded because its pin is deferred and must keep following the container;
# world-axis movement needs a global target read; Mesh deforms on its own clock.
func _params_neutral() -> bool:
	if mv_static_obj or mv_should_rotate or mv_rainbow or mv_hidden_item:
		return false
	if mv_follow_wa_tip or mv_hit_physics or mv_world_axis_movement:
		return false
	if mv_xAmp != 0.0 or mv_yAmp != 0.0:
		return false
	if mv_stretchAmount != 0.0 or mv_rdragStr != 0.0 or mv_rot_frq != 0.0:
		return false
	if mv_dragSpeed != null and mv_dragSpeed > 0.0:
		return false
	if mv_index_change != 0 or mv_index_change_y != 0:
		return false
	return true

func _physics_process(delta: float) -> void:
	var ver : int = actor.data_ver
	var stale : bool = ver != seen_data_ver \
		or (not mv_shared and Global.mouth_ver != seen_mouth_ver)
	if audit_left < 0:
		# Offset by instance id so the audit does not land as one spike.
		audit_left = 1 + int(actor.get_instance_id() % AUDIT_INTERVAL)
	audit_left -= 1
	if audit_left <= 0:
		audit_left = AUDIT_INTERVAL
		stale = true
	if stale:
		seen_data_ver = ver
		seen_mouth_ver = Global.mouth_ver
		_refresh_frame_params()

	# Deferring the call costs a message-queue slot for every sprite; only the
	# few static-pinned ones actually need it.
	if mv_static_obj and not actor.dragging:
		apply_static_object_pin.call_deferred()

	# Sleeping (rest_mode 2/3/6 out of the tree) pauses the movement: nothing is rebuilt, so the
	# state and the node transforms keep what the last awake frame left. Nothing else may write
	# applied_pos / %Modifier while a sprite rests.
	var sleeping : bool = !Global.static_view and actor.is_rest \
		and (actor.rest_mode == 2 or actor.rest_mode == 3 or actor.rest_mode == 6)

	# Static-skip: with every driver at neutral a settled sprite would only
	# re-derive the pose it already holds. Sleeping, static-view, drag and Mesh
	# sprites keep the full tick, and so does a changed snapshot.
	if not skip_debug_force_full and not stale and not sleeping and not Global.static_view \
			and not actor.dragging and mesh == null:
		# Unchanged inputs and verdict: nothing to re-derive.
		if skip_prev_neutral and not skip_wrote:
			skip_was_skipping = true
			return
		skip_prev_neutral = _params_neutral()
	else:
		# Leaving the skippable states must cost one full tick before skipping again.
		skip_prev_neutral = false
	if skip_was_skipping:
		# The anchor stopped tracking while skipping; re-seat it once so a new
		# drag parameter does not lerp across the whole gap, and drop the stale
		# sample so the first live tick adds no impulse.
		skip_was_skipping = false
		prev_modifier1_frame = -1
		if not sleeping and not Global.static_view:
			dragger.global_position = modifier1_node.global_position + last_wobble_pos
	skip_wrote = false

	# applied_pos holds only the wobble and the drag lag: %Modifier1 already applies the follow
	# offset to this sprite, so seeding it here would count that offset twice.
	if !sleeping:
		applied_pos = Vector2.ZERO
	if sleeping:
		# rest_mode 6 ("sleep and reset"): hold the neutral pose and clear the motion state, so
		# waking rebuilds the motion from a clean slate instead of the pose frozen at sleep time.
		if actor.rest_mode == 6:
			last_wobble_pos = Vector2.ZERO
			paused_wobble = Vector2.ZERO
			# The rotation sine is referenced to Global.tick, so the phase only restarts from zero
			# by setting this to the clock (zeroing it is a no-op -> the wake residue report).
			paused_rotation = Global.tick
			should_rot_rotation = 0.0
			applied_pos = Vector2.ZERO
			applied_rotation = 0.0
			if not modifier_node.scale.is_equal_approx(Vector2.ONE):
				modifier_node.scale = Vector2.ONE
		# Park the dragger too: a stale one would make the first awake frame read the whole parked
		# distance as lag.
		if not dragger.global_position.is_equal_approx(modifier_node.global_position):
			dragger.global_position = modifier_node.global_position
	elif Global.static_view:
		static_prev()
	elif actor.rest_mode in [4,7]:	# Disable
		# Same per-tick cost rule as below: compare before writing.
		var tint : Color = mv_tint
		if not modifier_node.position.is_equal_approx(Vector2.ZERO):
			modifier_node.position = Vector2.ZERO
			skip_wrote = true
		if not is_equal_approx(modifier_node.rotation, 0.0):
			modifier_node.rotation = 0.0
			skip_wrote = true
		if not modifier_node.scale.is_equal_approx(Vector2.ONE):
			modifier_node.scale = Vector2.ONE
			skip_wrote = true
		if not sprite_node.self_modulate.is_equal_approx(tint):
			sprite_node.self_modulate = tint
			skip_wrote = true
		return
	else:	# Active movements
		if mv_should_rotate:
			auto_rotate()
		else:
			should_rot_rotation = 0.0
		rainbow(delta)
		movements(delta)

	if !mv_follow_wa_tip:
		follow_point_rot = 0.0
	else:
		follow_wiggle(delta)
	if !Global.static_view:
		var final_rot: float = applied_rotation + follow_point_rot + should_rot_rotation + hit_rotation
		# Builtin is_finite() is an order of magnitude cheaper than the generic
		# GlobalCalculations helper, and this runs per sprite per tick.
		if not is_finite(final_rot):
			final_rot = 0.0
		# A transform write marks the canvas item dirty for physics interpolation
		# even when the value is unchanged, and with hundreds of sprites that cost
		# dominates the frame. Skip the write when nothing actually moved.
		if not is_equal_approx(modifier_node.rotation, final_rot):
			modifier_node.rotation = final_rot
			skip_wrote = true
		var final_position: Vector2 = applied_pos
		if not is_finite(final_position.x):
			final_position.x = 0.0
		if not is_finite(final_position.y):
			final_position.y = 0.0
		if Global.grid_snap:
			final_position = Global.snap_position(final_position)
		# applied_pos is accumulated in actor-local space, while %Modifier lives under
		# %Rotation. Write it back as a world-axis offset (legacy behaviour, so neither
		# %Rotation's IK look-at nor %Modifier1's follow rotation steers the motion)
		# or as a %Rotation-local offset (merged behaviour, follows the sprite's rotation).
		if mv_world_axis_movement:
			# applied_pos no longer holds the follow offset: subtracting modifier1_node.position
			# here would strip it twice and flip the sprite to -f.
			var world_pos: Vector2 = modifier1_node.global_position + final_position
			if not modifier_node.global_position.is_equal_approx(world_pos):
				modifier_node.global_position = world_pos
				skip_wrote = true
		elif not modifier_node.position.is_equal_approx(final_position):
			modifier_node.position = final_position
			skip_wrote = true

	# Reading global_position forces a transform flush; only do it when the
	# index-change feature actually needs it (almost never).
	if mv_index_change != 0 or mv_index_change_y != 0:
		shadow_target = modifier_node.global_position + follow_component.final_target
		var test = (shadow_target - actor.global_position).normalized()
		var signed_len_x = (test.x)
		var signed_len_y = (test.y)
		index_change_len = lerp(index_change_len, signed_len_x, 0.95)
		index_change_len_y = lerp(index_change_len_y, signed_len_y, 0.95)
		index_change_len = index_change_len * mv_index_change
		index_change_len_y = index_change_len_y * mv_index_change_y
		var new_z: int = clamp(floori(index_change_len + index_change_len_y), -250, 250)
		if modifier_node.z_index != new_z:
			modifier_node.z_index = new_z
			skip_wrote = true
	elif modifier_node.z_index != 0:
		modifier_node.z_index = 0
		skip_wrote = true

	chained_hit_reaction()
	hit_rotation = lerp(hit_rotation, 0.0, 0.1)

	# `mesh` is null for nearly every sprite; checking it first keeps the
	# per-tick string compare off the hot path.
	if mesh != null and actor.sprite_type == "Mesh" and is_instance_valid(mesh):
		var can_deform : bool = false
		if is_instance_valid(Global.mesh_text_node) && Global.mode == 2:
			can_deform = Global.mesh_text_node.deform
		if can_deform:
			return

		if Global.static_view:
			mesh.deform_x = 0.5
			mesh.deform_y = 0.5
		else:
			var t : Vector2 = (last_modifier_position - %Origin.global_position)
			var mesh_len = (last_wobble_pos + follow_component.final_target )
			var amp = Vector2(mv_xAmp, mv_yAmp)
			var middle_x = (abs(actor.get_value("pos_x_min"))+ actor.get_value("pos_x_max"))*0.5
			var middle_y = (abs(actor.get_value("pos_y_min"))+ actor.get_value("pos_y_max"))*0.5
			var follow_amp = Vector2(middle_x, middle_y)
			var final_amp = amp  + follow_amp
			if mv_physics:
				mesh_len +=   t
				var dir = Vector2(actor.get_value("mesh_phys_x"), actor.get_value("mesh_phys_y")).normalized()
				final_amp -=  (Vector2(300,300) -  abs(Vector2(actor.get_value("mesh_phys_x"), actor.get_value("mesh_phys_y"))))*dir

			var safe_deform_pos
			if Tracker.working:
				safe_deform_pos = mesh.apply_wobble_to_deformer(mesh_len , delta, final_amp, 0.08)

			else:
				safe_deform_pos = mesh.apply_wobble_to_deformer(mesh_len, delta, final_amp, 0.15)
			if abs(safe_deform_pos.x) != 0:
				mesh.deform_x = safe_deform_pos.x
			if abs(safe_deform_pos.y) != 0:
				mesh.deform_y = safe_deform_pos.y

			mesh.call_deferred("update_physics", delta, false)

		last_modifier_position = last_modifier_position.lerp(%Origin.global_position,0.125 )

func chained_hit_reaction():
	if mv_hit_physics:
		var p = actor.get_parent().owner
		if p.get_value("can_be_hit"):
			var hit : float = p.get_node("%Movements").hit_rotation * actor.get_value("reaction_strength")
			var final_hit : float = hit*0.5
			final_hit = wrapf(final_hit, -PI, PI)
			hit_rotation += final_hit

func apply_static_object_pin() -> void:
	if !actor.get_value("static_obj") or actor.dragging:
		return

	# Position is stored in the container's space, except for a sprite nested in
	# another static sprite, where it stays relative to that parent.
	var object_pos : Vector2 = actor.get_value("position")
	var pos : Vector2 = Global.main.get_node("%Node2D").to_global(object_pos)
	var p : Node = actor.get_parent()
	if p is Node2D && (p is Sprite2D or p is WigglyAppendage2D or p is CustomMesh):
		var parent : Node = p.owner
		if parent is SpriteObject && is_instance_valid(parent) && parent.get_value("static_obj"):
			pos = (p as Node2D).to_global(object_pos)

	%Rotation.global_position = pos

func static_prev() -> void:
	modifier_node.position = Vector2.ZERO
	modifier_node.rotation = 0.0
	modifier_node.scale = Vector2.ONE
	modifier1_node.position = Vector2.ZERO
	modifier1_node.rotation = 0.0
	modifier1_node.scale = Vector2.ONE
	sprite_node.self_modulate = actor.get_value("tint")
	modifier_node.z_index = 0

func movements(delta: float) -> void:
	glob = dragger.global_position
	apply_recursive_look_at_chain(actor)
	wobble(delta)

	var physics_on : bool = mv_physics
	# A previous anchor frame is usable only while frames are contiguous: after a rest /
	# static-view gap it is stale, so neither the carry nor the differential may use it.
	var anchor_ready : bool = !physics_on and prev_modifier1_frame == Engine.get_physics_frames() - 1
	drag(delta, anchor_ready)

	# This pre-compensation moves the previous sample in world space; with physics off the hop is
	# already inside the frame differential, so applying it again re-injects the dropped motion.
	if mv_ignore_bounce && !mv_static_obj && physics_on:
		glob -= Vector2(0.0, Global.sprite_container.bounceChange)

	var l : Vector2
	if physics_on:
		l = glob - dragger.global_position
	else:
		# Both samples are read in %Modifier1's frame at the time each was taken, so a parent's
		# displacement cancels; reading both through one shared frame cancels nothing, so the two
		# frames must stay different on purpose.
		var m1 : Transform2D = modifier1_node.global_transform
		var m1_inv : Transform2D = m1.affine_inverse()
		if anchor_ready:
			l = (prev_modifier1_inv * glob) - (m1_inv * dragger.global_position)
		else:
			l = Vector2.ZERO
		prev_modifier1_inv = m1_inv
		prev_modifier1_frame = Engine.get_physics_frames()
	var length : float = l.y + l.x
	length = add_parent_physics(length)
	calc_length = length
	stretch(calc_length)
	rotational_drag(calc_length, delta)

# The IK chain node belongs to the actor being walked: this movement's own
# %Rotation for the first call, each nested actor's for the recursion. Resolving
# %Rotation costs a scene-unique-name lookup, so only sprites that actually have
# a look-at target pay for it; the rest reuse the cached node.
func _chain_node(actor_node: SpriteObject) -> Node2D:
	if actor_node == null or not is_instance_valid(actor_node) or actor_node == actor:
		return rotation_node
	var node: Node2D = actor_node.get_node_or_null("%Rotation")
	return node if node != null else rotation_node

func apply_recursive_look_at_chain(actor_node: SpriteObject) -> void:
	if actor_node == null or not is_instance_valid(actor_node):
		set_chain_rotation(rotation_node, 0.0)
		return
	var target_ik = actor_node.target_ik
	if target_ik == null or not is_instance_valid(target_ik):
		set_chain_rotation(_chain_node(actor_node), 0.0)
		return
	var root = actor_node.get_node_or_null("%Origin")
	var target = target_ik.get_node_or_null("%Origin")
	if root == null or target == null:
		set_chain_rotation(_chain_node(actor_node), 0.0)
		return
	var chain_node: Node2D = _chain_node(actor_node)
	apply_look_at_ik(target.global_position - root.global_position, chain_node)

	var ik_chain = target_ik.target_ik
	if ik_chain != null && is_instance_valid(ik_chain):
		var target_pos_2: Vector2 = ik_chain.get_node("%Origin").global_position - root.global_position
		apply_look_at_ik(target_pos_2, chain_node)

	if actor_node.has_node("%Sprite2D"):
		var sprite_root = actor_node.get_node("%Sprite2D")
		for child in sprite_root.get_children():
			if child is SpriteObject && is_instance_valid(child):
				apply_recursive_look_at_chain(child)

func set_chain_rotation(rotation_node: Node2D, value: float) -> void:
	# Rotation is only driven by the IK chain, so resetting it every frame is a
	# no-op for the vast majority of sprites -- skipping the write keeps the
	# canvas item out of the physics-interpolation update set.
	if rotation_node == null or is_equal_approx(rotation_node.rotation, value):
		return
	rotation_node.rotation = value
	skip_wrote = true

func apply_look_at_ik(target_pos: Vector2, rotation_node : Node2D) -> void:
	var chain_softness: float = actor.get_value("chain_softness")
	var rot_min: float = actor.get_value("chain_rot_min")
	var rot_max: float = actor.get_value("chain_rot_max")
	var bone_len: float = actor.get_value("bone_length")
	var rigidity = 1.0/ max(chain_softness, 0.0001)
	var lerp_amount = clamp(target_pos.length() / max(bone_len, 0.001) * rigidity, 0.0, 1.0)
	var target_angle_global = target_pos.normalized().angle()
	target_angle_global = wrapf(target_angle_global, -PI, PI)
	target_angle_global = clamp(target_angle_global, rot_min, rot_max)
	rotation_node.global_rotation = lerp_angle(rotation_node.global_rotation,target_angle_global,lerp_amount)

func add_parent_physics(length : float) -> float:
	# The parent's calc_length is deliberately NOT added any more: the world difference
	# already carries the parent's motion once, and the parent's own value contains *its*
	# parent's, so a nested chain would accumulate the same motion level by level. Restoring
	# the old behaviour means adding parent.owner's %Movements.calc_length back here.
	return length

func drag(_delta : float, p_carry_anchor : bool = false) -> void:
	var drag_speed = mv_dragSpeed
	# Chase the anchor, not the modifier: the modifier is what this function writes, so a
	# modifier-based target fed back into itself (inflated offset, half the tracking rate).
	var target = modifier1_node.global_position + last_wobble_pos
	if drag_speed > 0:
		var t = 1.0 / drag_speed
		# The dragger is world-space while with physics off the lag is measured in %Modifier1's
		# frame, so carry the state by the anchor's delta first -- without it the lerp re-injects
		# the anchor's motion as a standing lag.
		# One read serves all three uses: the write guard wants the node's CURRENT value, which
		# the carried `from` no longer holds.
		var node_pos : Vector2 = dragger.global_position
		var from : Vector2 = node_pos
		if p_carry_anchor:
			from = modifier1_node.global_transform * (prev_modifier1_inv * from)
		var next: Vector2 = from.lerp(target, t)
		var landed : Vector2 = node_pos
		if not node_pos.is_equal_approx(next):
			dragger.global_position = next
			landed = next
		# applied_pos = dragger - anchor: the sprite lands on the trailing dragger.
		applied_pos = applied_pos.lerp(actor.to_local(landed) - modifier1_node.position, 0.5)
	elif not dragger.global_position.is_equal_approx(target):
		dragger.global_position = target

func wobble(delta: float) -> void:
	# pause_movement is always false.
	# Can't find out any input to pause_movement. Maybe it's a deprecated toggle instead by Global.static_view.
	if true: # !actor.get_value("pause_movement"):
		var offset = delta if Global.settings_dict.should_delta else 1.0
		
		if mv_xAmp != 0.0:
			paused_wobble.x += offset
			last_wobble_pos.x = mv_xAmp * sin(paused_wobble.x * mv_xFrq)
		else:
			last_wobble_pos.x = 0
		if mv_yAmp != 0.0:
			paused_wobble.y += offset
			last_wobble_pos.y = mv_yAmp * sin(paused_wobble.y * mv_yFrq)
		else:
			last_wobble_pos.y = 0
	
	applied_pos += last_wobble_pos

func rotational_drag(length, delta: float):
	var rdrag_str = mv_rdragStr
	var rot_frq = mv_rot_frq

	if 0.0 == rot_frq:
		last_rot = 0.0
		if 0.0 == rdrag_str:
			return #no need to rotation drag
	else:
		last_rot = sin((Global.tick-paused_rotation) * rot_frq) * deg_to_rad(rdrag_str)

	var min_rot : float = deg_to_rad(mv_rLimitMin)
	var max_rot : float = deg_to_rad(mv_rLimitMax)
	var free_wind : bool = (min_rot == -TAU) and (max_rot == TAU)
	var final_last_rot : float = clamp(last_rot, min_rot, max_rot)

	yvel = ((length * rdrag_str)) * (mv_phys_eff/200.0)
	yvel = clampf(deg_to_rad(yvel), min_rot, max_rot)

	# blend both targets once instead.
	var target_rot : float = final_last_rot + yvel
	target_rot = clampf(target_rot, min_rot, max_rot)
	
	# Inertial regression under simulated gravity.
	# When crossing PI, it will fall from the other side.
	if free_wind:
		if applied_rotation > final_last_rot + PI:
			applied_rotation -= TAU
		elif applied_rotation < final_last_rot - PI:
			applied_rotation += TAU
			
		# Recalculate target angle based on the current angle,
		# add the difference between the current angle and up,
		# as well as the contribution of original target_rot.
		# Both offsets are measured from final_last_rot.
		var _applied_rot = applied_rotation - final_last_rot
		var _target = target_rot - final_last_rot
		if _applied_rot < 0.0 and _target > 0.0 and _target - _applied_rot > PI:
			target_rot = final_last_rot + _applied_rot * 2 + PI + absf(_target - PI)
		elif _applied_rot > 0.0 and _target < 0.0 and _target - _applied_rot < -PI:
			target_rot = final_last_rot + _applied_rot * 2 - PI - absf(_target + PI)

	var rot_step : float = clampf((target_rot - applied_rotation) * 0.15, -PI * 0.15, PI * 0.15)
	if not is_finite(rot_step):
		applied_rotation = 0.0
		return
	applied_rotation += rot_step

func stretch(length : float) -> void:
	var syvel : float = (length * mv_stretchAmount * 0.01)* (mv_phys_eff/200.0)
	var target : Vector2 = Vector2(1.0 - syvel, 1.0 + syvel)
	var next : Vector2 = modifier_node.scale.lerp(target, 0.15)
	if not modifier_node.scale.is_equal_approx(next):
		modifier_node.scale = next
		skip_wrote = true

func follow_wiggle(_delta : float) -> void:
	var parent = actor.get_parent()
	if !parent or !(parent is WigglyAppendage2D):
		follow_point_rot = 0.0
		return

	var tip_index : int = clamp(actor.get_value("tip_point"), 0, parent.points.size() - 1)
	var raw_tip : Vector2 = parent.to_global(parent.points[tip_index])
	var real_tip : Vector2 = parent.points[tip_index]
	var local_tip : Vector2 = actor.to_local(raw_tip)

	if !has_prev:
		prev_smoothed_pos = local_tip
		has_prev = true

	var d : float = prev_smoothed_pos.distance_to(local_tip)
	var w : float = clamp(d * actor.get_value("follow_strength"), 0.0, 1.0)
	prev_smoothed_pos = prev_smoothed_pos.lerp(local_tip, w)

	applied_pos = prev_smoothed_pos

	var prev_point : Vector2 = local_tip
	if tip_index > 0:
		prev_point = parent.points[tip_index - 1]

	var dir : Vector2 = real_tip - prev_point

	var rest_angle : float = parent._rest_direction_angle
	var target_ang : float = wrapf(dir.rotated(-rest_angle).angle(), -PI, PI)

	if abs(target_ang - biased) < actor.get_value("rotation_threshold"):
		return

	biased = lerp(biased, target_ang, actor.get_value("follow_strength"))
	follow_point_rot = clamp(biased, deg_to_rad(actor.get_value("follow_wa_mini")), deg_to_rad(actor.get_value("follow_wa_max")))

func rainbow(delta : float) -> void:
	if mv_hidden_item and Global.mode != 0:
		sprite_node.self_modulate.a = 0.0
		return

	if mv_rainbow:
		var h_speed : float = actor.get_value("rainbow_speed") * delta
		if actor.get_value("rainbow_self"):
			sprite_node.self_modulate.s = 1.0
			modifier_node.modulate.s = 0.0
			sprite_node.self_modulate.h = wrap(sprite_node.self_modulate.h + h_speed, 0.0, 1.0)
		else:
			sprite_node.self_modulate.s = 0.0
			modifier_node.modulate.s = 1.0
			modifier_node.modulate.h = wrap(modifier_node.modulate.h + h_speed, 0.0, 1.0)
	else:
		var tint: Color = mv_tint
		if sprite_node.self_modulate != tint:
			sprite_node.self_modulate = tint
			skip_wrote = true
		if modifier_node.modulate.s != 0.0:
			modifier_node.modulate.s = 0.0
			skip_wrote = true

func auto_rotate():
	should_rot_rotation += actor.get_value("should_rot_speed")

func actor_get_parent():
	return get_parent()
