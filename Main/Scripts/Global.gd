extends Node2D

enum Mouth {
	Closed,
	Open,
	Screaming
}

signal key_pressed
signal blink

signal reinfo
signal animation_state
signal slider_values
signal light_info

# Binding labels depend on a setting, not on the model: the widgets that draw
# one connect this and re-derive their own text. Keeps the settings popup from
# walking the tree and knowing which controls exist.
signal binding_labels_changed
# The bounce hotkeys are replaced as a whole set (panel edit, load, hotkey
# remap), so listeners re-read the list instead of patching one row.
signal bounce_bindings_changed

signal speaking
signal not_speaking

signal update_anim
signal remake_layers
signal update_layers
signal update_layer_visib
signal reparent_objects
signal reparent_layers

signal new_file
signal load_model
signal project_updates

signal mode_changed
signal deselect
signal theme_update

signal update_pos_spins
signal update_offset_spins

signal delete_states
signal remake_states
signal remake_for_plus
signal reset_states

signal update_mouse_vel_pos
signal editing_for_changed
signal add_window
signal edit_windows

signal update_ui_pieces
signal image_replaced
signal add_new_image
signal delete_image
signal remake_image_manager
signal show_model_warning

signal dev_mode

# Emitted whenever `settings_dict.blueprints` changes shape: the master switch
# or the rule set itself. `main` listens to create, refresh or drop the engine.
signal blueprints_changed

# Emitted once per executed or refused rule. The editor listens so its log
# panel fills in live instead of only when the user selects a rule. The
# dictionary is shared with the engine's ring buffer: treat it as read-only.
signal blueprint_logged(entry: Dictionary)

# Remix version
@onready var version: String = ProjectSettings.get_setting("application/config/version")

var blink_timer : Timer = Timer.new()
var held_sprite = null
var held_sprites : Array[SpriteObject] = []

# Gesture bookkeeping for the undo stack. A WASD nudge or a run of Ctrl+wheel
# ticks rewrites sprite_data every frame, so the value that existed before the
# gesture is snapshotted when it starts and settled once it goes idle -- without
# this the pre-gesture value is already gone by the time Ctrl+Z is pressed.
var _nudge_recording : bool = false
var _offset_recording : bool = false
var _wheel_rotate_last_ms : int = -1
const WHEEL_ROTATE_SETTLE_MS : int = 600
var tick = 0
var current_state : int = 0
var mouth := Mouth.Closed:
	set(x):
		if x == mouth: return
		mouth = x
		_refresh_mouth_prefix()
var editing_for := Mouth.Closed:
	set(x):
		if x == editing_for: return
		editing_for = x
		_refresh_mouth_prefix()
		editing_for_changed.emit()

# Mouth-variant prefix cache for SpriteObjectClass.get_value(). The prefix
# depends only on editing_for / mouth -- never on the sprite -- so resolving it
# once per change turns the hot path (get_value runs ~35x per sprite per state
# switch) into a single member read instead of a property read + branch + match.
# An empty prefix means "no variant lookup, return the plain value", which is
# exactly what Mouth.Closed used to short-circuit to.
var mouth_prefix : String = ""

# Mirrors blueprint execution to stdout. On only where something can actually
# read it: the editor captures stdout, and the shipped console build pipes it
# into its own window. A plain double-clicked exe has neither, so it stays off
# and a normal session keeps stdout clean.
var blueprint_console_mirror : bool = _stdout_is_observable()


static func _stdout_is_observable() -> bool:
	if OS.is_debug_build():
		return true
	var handle := OS.get_stdout_type()
	return handle == OS.STD_HANDLE_CONSOLE or handle == OS.STD_HANDLE_PIPE


func _refresh_mouth_prefix() -> void:
	var st : int = editing_for
	if st == Mouth.Closed:
		st = mouth
	match st:
		Mouth.Open: mouth_prefix = "mo_"
		Mouth.Screaming: mouth_prefix = "scream_"
		_: mouth_prefix = ""

var settings_dict : Dictionary = {
	sensitivity_limit = 1,
	volume_limit = 0.1,
	volume_delay = 0.5,
	blink_speed = 1,
	blink_chance = 10,
	checkinput = true,
	bg_color = Color.SLATE_GRAY,
	is_transparent = false,
	states = [{}],
	light_states = [{}],
	darken = false,
	anti_alias = true,

	dim_color = Color.DIM_GRAY,
	auto_save = false,
	auto_save_timer = 1.0,

	saved_inputs = [],
	zoom = Vector2(1,1),
	pan = Vector2(0, 0),

	should_delta = true,
	max_fps = 60,
	monitor = Monitor.ALL_SCREENS,
	snap_out_of_bounds = true,
	cycles = [],

	trimmed = false,
	
	custom_hotkeys = {},

	# Model-wide bounce triggers: one setting for the whole model, unlike the
	# per-state "bounce when changing states".
	bounce_on_click = false,
	bounce_keys = [],
	bounce_key_chords = [],
	bounce_inclusive = true,

	# Which vendor layout joypad labels use: 0 = all three (default), 1 = Xbox,
	# 2 = PlayStation, 3 = Nintendo. Saved with the model, like every setting.
	gamepad_labels = 0,

	# Optional rule system. Stored with the model so a saved show keeps its
	# automation; the engine itself only exists while `enabled` is true.
	blueprints = BlueprintData.default_blueprints()
}

var image_manager_data : Array = []

var mode: int = 0: set = set_mode

var show_warning: bool = false:
	set(n_mode):
		show_model_warning.emit(n_mode)
		show_warning = n_mode

var new_rot = 0
var static_view : bool = false
var spinbox_held : bool = false

var main = null
var sprite_container = null

var grid_visible: bool = false
var grid_snap: bool = false
var grid_size: float = 1.0
var grid_overlay: Node2D = null

func snap_position(pos: Vector2) -> Vector2:
	if !grid_snap or grid_size <= 0.0:
		return pos
	return Vector2(
		round(pos.x / grid_size) * grid_size,
		round(pos.y / grid_size) * grid_size
	)
var viewer = null
var viewport = null
var top_ui = null
var file_dialog : FileDialog = null
var light = null
var camera : Camera2D = null
var camera_pos : Node2D = null
var mesh_pointer : Node2D = null

var throwable_spawner : Node2D = null

var frame_counter : int = 0
const FRAME_INTERVAL : int = 3  # Run every 5 frames
var swtich_session_popup : Node = null
var over_tex : bool = false
var over_normal_tex : bool = false

var over_mesh_tex : bool = false
var mesh_text_node : Node = null

var save_path : String = ""

# --- Freeze diagnostics -------------------------------------------------------
# Every switch below is opt-in: with none of them set, the build behaves exactly
# like the release one. The environment-variable form exists because PowerShell
# parses a bare `--flag` token as its own operator, which broke the first hand
# run of these tests.
var _diag_hb_interval: float = 0.0
var _diag_hb_accum: float = 0.0
var _diag_file: String = ""
var _diag_thread: Thread = null
var _diag_thread_stop: bool = false
var _diag_mutex: Mutex = Mutex.new()
var _diag_last_main_ms: int = 0
var _diag_output_registered: bool = false
var _diag_trace_on: bool = false
var _diag_phase: String = ""

# State-switch throttling. When a rendered frame overruns its budget the engine
# catches up by running several physics ticks in the next one, and StateButton
# polls its hotkey from _physics_process while StandGlobalInput refreshes
# just_pressed_details only once per *rendered* frame -- so a single key press
# used to fire a full switch per tick (~85 ms x 5 on a 336-sprite model).
# Requests arriving inside the same rendered frame are coalesced here and the
# last one is applied once, when _process drains it at the end of that frame.
var _switch_frame : int = -1
var _coalesced_state : int = -1

var is_editor : bool = true:
	set(x):
		if x == is_editor:
			is_editor = x
			return
		var was_editor := is_editor
		is_editor = x
		Settings.change_cursor()
		# Editor panels are not refreshed while in preview mode (see
		# _emit_state_signals), so push one full refresh on the way back.
		if x and not was_editor:
			call_deferred("_refresh_editor_ui")

var image_data = ImageData.new()
var image_data_normal = ImageData.new()
var selected_mesh_inx : int = 1
var folder_texture : Texture2D = null

var obj : Object = Object.new()

## True when a diagnostic switch is set, either as DIAG_<NAME> or after `--`.
static func has_diag_flag(p_name: String) -> bool:
	if OS.get_environment("DIAG_" + p_name.to_upper().replace("-", "_")) != "":
		return true
	return OS.get_cmdline_user_args().has("--" + p_name)


## Heartbeat period in seconds; 0 keeps the log disabled.
static func get_diag_heartbeat_interval() -> float:
	var raw := OS.get_environment("DIAG_HEARTBEAT")
	if raw.is_empty():
		for arg in OS.get_cmdline_user_args():
			if arg.begins_with("--heartbeat="):
				raw = arg.substr("--heartbeat=".length())
				break
	if not raw.is_valid_float():
		return 0.0
	return maxf(1.0, raw.to_float())


func _diag_init() -> void:
	_diag_hb_interval = get_diag_heartbeat_interval()
	_diag_trace_on = has_diag_flag("trace")
	var any_switch := (
		has_diag_flag("no-rawmouse")
		or has_diag_flag("no-gihook")
		or has_diag_flag("no-additional")
		or _diag_trace_on
	)
	if not any_switch and _diag_hb_interval <= 0.0:
		return
	_diag_file = OS.get_executable_path().get_base_dir().path_join("diag.log")
	_diag_write("BOOT", "pid=%d heartbeat=%.1fs no-rawmouse=%s no-gihook=%s no-additional=%s" % [
		OS.get_process_id(),
		_diag_hb_interval,
		str(has_diag_flag("no-rawmouse")),
		str(has_diag_flag("no-gihook")),
		str(has_diag_flag("no-additional")),
	])
	if _diag_hb_interval <= 0.0:
		return
	_diag_last_main_ms = Time.get_ticks_msec()
	_diag_thread = Thread.new()
	_diag_thread.start(_diag_thread_loop)


func _diag_shutdown() -> void:
	_diag_thread_stop = true
	if _diag_thread != null and _diag_thread.is_started():
		_diag_thread.wait_to_finish()
	_diag_thread = null


## Records a named step so a stall can be attributed to the call that never came
## back. Only active with DIAG_TRACE, and meant for event-driven steps only: a
## per-frame caller would turn this into a disk-write loop and change timing.
func diag_trace(p_tag: String) -> void:
	if not _diag_trace_on:
		return
	_diag_write("TRC", p_tag)


## Marks the step the main thread is currently inside; the next heartbeat reports
## it, so a stall that starts between two beats still names its phase.
func diag_phase(p_name: String) -> void:
	_diag_phase = p_name


func _diag_write(p_tag: String, p_payload: String) -> void:
	if _diag_file.is_empty():
		return
	_diag_mutex.lock()
	var mode := FileAccess.READ_WRITE if FileAccess.file_exists(_diag_file) else FileAccess.WRITE
	var file := FileAccess.open(_diag_file, mode)
	if file != null:
		file.seek_end()
		file.store_line("%s t=%.1fs %s" % [p_tag, Time.get_ticks_msec() / 1000.0, p_payload])
		file.flush()
		file.close()
	_diag_mutex.unlock()


func _diag_main_beat() -> void:
	_diag_mutex.lock()
	_diag_last_main_ms = Time.get_ticks_msec()
	_diag_mutex.unlock()
	var phase := _diag_phase if not _diag_phase.is_empty() else "-"
	_diag_write("M", "proc=%d drawn=%d phys=%d mem=%dMB nodes=%d orphans=%d phase=%s" % [
		Engine.get_process_frames(),
		Engine.get_frames_drawn(),
		Engine.get_physics_frames(),
		int(OS.get_static_memory_usage() / 1048576),
		int(Performance.get_monitor(Performance.OBJECT_NODE_COUNT)),
		int(Performance.get_monitor(Performance.OBJECT_ORPHAN_NODE_COUNT)),
		phase,
	])


## Runs off the main thread on purpose: if the main thread blocks, this one keeps
## writing, so the log proves whether the whole process died or only the thread
## that renders and runs game logic.
func _diag_thread_loop() -> void:
	var period_ms := int(_diag_hb_interval * 1000.0)
	while not _diag_thread_stop:
		var waited := 0
		while waited < period_ms and not _diag_thread_stop:
			OS.delay_msec(100)
			waited += 100
		if _diag_thread_stop:
			break
		_diag_mutex.lock()
		var silent_ms := Time.get_ticks_msec() - _diag_last_main_ms
		_diag_mutex.unlock()
		if silent_ms > period_ms * 5 / 2:
			_diag_write("STALL", "main_silent=%ds" % (silent_ms / 1000))
		else:
			_diag_write("T", "")


func _ready():
	_diag_init()
	if not has_diag_flag("no-additional"):
		DisplayServer.register_additional_output(obj)
		_diag_output_registered = true
	var img = Image.create_empty(32,32, false, Image.FORMAT_RGBA8)
	folder_texture = ImageTexture.create_from_image(img)
	create_placeholders()
	get_window().min_size = Vector2(360,360) # For those who want to use the main window as a desktop pet
	add_child(blink_timer)
	blinking()
	get_window().title = "PNGTuber-Remix V" + version
	current_state = 0

func _exit_tree() -> void:
	if _diag_output_registered:
		DisplayServer.unregister_additional_output(obj)
	_diag_shutdown()

func create_placeholders():
	image_data.runtime_texture = preload("res://Misc/TestAssets/Placeholder.png")
	image_data_normal.runtime_texture = preload("res://Misc/TestAssets/Placeholder_n.png")

func set_mode(new_mode) -> void:
	if new_mode == mode: return
	mode = new_mode

	match mode:
		0:
			get_viewport().transparent_bg = false
			RenderingServer.set_default_clear_color(Color.SLATE_GRAY)
			if main.has_node("%Control"):
				main.get_node("%Control").show()
				var control = main.get_node("%Control")
				control.get_node("%RightPanel").show()
				control.get_node("%MeshPanel").hide()
				control.get_node("%BrushesPanel").hide()
				control.get_node("%BrushData").hide()
			is_editor = true
		1:
			RenderingServer.set_default_clear_color(settings_dict.bg_color)
			get_viewport().transparent_bg = settings_dict.is_transparent
			if main.has_node("%Control"):
				main.get_node("%Control").hide()
			is_editor = false
			if light != null && is_instance_valid(light):
				light.get_node("Grab").hide()
			deselect.emit()
			static_view = false
		2:
			get_viewport().transparent_bg = false
			RenderingServer.set_default_clear_color(Color.SLATE_GRAY)
			if main.has_node("%Control"):
				main.get_node("%Control").show()
				var control = main.get_node("%Control")
				control.get_node("%RightPanel").hide()
				control.get_node("%MeshPanel").show()
				control.get_node("%BrushesPanel").show()
				control.get_node("%BrushData").show()
			is_editor = true

	for i in Global.get_tree().get_nodes_in_group("Meshes"):
		i.get_node("%MeshEditor").queue_redraw()

	#save current change
	for i in get_tree().get_nodes_in_group("Sprites"):
		i.save_state(current_state)

	Settings.theme_settings.mode = mode
	Settings.save()
	mode_changed.emit(mode)

func blinking():
	blink_timer.wait_time = settings_dict.blink_speed
	blink_timer.start()
	await blink_timer.timeout
	var rand = randi() % int(settings_dict.blink_chance)
	if rand == 0:
		blink.emit()
	blinking()

func load_sprite_states(state):
	# A structural reload (model load / state added / state deleted) is not a
	# switch, so reset the throttle baseline: a switch issued later in this very
	# frame must apply immediately instead of being coalesced onto the reload.
	_switch_frame = -1
	_coalesced_state = -1

	current_state = state
	for i in get_tree().get_nodes_in_group("Sprites"):
		i.get_state(current_state)

	# include_layer_visib stays false: the original load path never repainted
	# the layer-visibility buttons, only get_sprite_states did.
	_emit_state_signals(current_state, false)

func get_sprite_states(state):
	# Coalesce every further request inside the same rendered frame: a physics
	# catch-up burst must not multiply the cost of one key press.
	var frame := Engine.get_process_frames()
	if frame == _switch_frame:
		_coalesced_state = state
		return
	_apply_state(state)

# Unconditional apply. Must stay free of the coalescing guard above: _process
# drains the pending request within the very same frame the burst arrived in,
# so re-entering get_sprite_states() there would coalesce onto itself and
# postpone the switch by a frame.
func _apply_state(state):
	# A request can outlive the slot it targets: a state deleted between the
	# click and the coalesced drain leaves an id past the end. Dropping it here
	# keeps current_state (and every consumer of the signals below) in range.
	if state < 0 or state >= settings_dict.states.size():
		return

	_switch_frame = Engine.get_process_frames()
	_coalesced_state = -1

	var group_sprites: Array[Node] = get_tree().get_nodes_in_group("Sprites")
	if is_editor:
		for i in group_sprites:
			i.save_state(current_state)

	var from := current_state
	current_state = state

	for i in group_sprites:
		# Identical content: get_state() would merge the same values back into
		# sprite_data and re-write every guarded property with the value it
		# already holds (measured: the data-driven half is ~57% of get_state,
		# and 42% of all switches -- ~98% within a cluster -- are identical).
		# Safe because is_editor just ran save_state(from), so states[from]
		# mirrors sprite_data; any real difference, including an unsaved edit,
		# makes the comparison fail and takes the full path instead.
		# The compare is a deep dictionary walk per sprite, so the verdict is
		# cached inside states_content_equal().
		var st : Array = i.states
		if (from < st.size() and state < st.size()
				and i.has_method("apply_state_side_effects")
				and i.states_content_equal(from, state)):
			i.apply_state_side_effects(state)
		elif state >= 0 and state < st.size():
			# A coalesced switch can outlive the state it targeted (deleted in
			# between); reading a missing slot would raise on every frame.
			i.get_state(current_state)

	_emit_state_signals(current_state)

# Signals are split by who consumes them:
#   * animation_state -> SpritesContainer.get_state + reaction_config.
#     reset_animations; light_info -> light_source.get_state (LightSource lives
#     inside the rendered SubViewport). Both drive the model itself.
#   * update_anim -> model_effects / model_animation_parameters set_data(),
#     which push values into sliders and those value_changed handlers call
#     sprite_container.save_state() again. That write-back is a persistence
#     side effect, not just a repaint, so it stays unconditional.
#   * reinfo / update_layer_visib only repaint editor panels that do not exist
#     in preview mode -- and reinfo alone walks every sprite in the model
#     (336 sel() calls, ~11 ms), so they are skipped there.
# When the editor comes back, the is_editor setter pushes a full refresh.
func _emit_state_signals(state : int, include_layer_visib : bool = true) -> void:
	animation_state.emit(state)
	light_info.emit(state)
	update_anim.emit()

	if is_editor:
		reinfo.emit()
		if include_layer_visib:
			update_layer_visib.emit()

func _refresh_editor_ui() -> void:
	reinfo.emit()
	update_layer_visib.emit()
	update_anim.emit()

func _input(_event : InputEvent):
	for i in held_sprites:
		if i != null && is_instance_valid(i):
			if Input.is_action_pressed("ctrl"):
				if Input.is_action_pressed("scrollup"):
					i.begin_value_record("rotation")
					i.sprite_data.rotation -= 0.05
					rot(i)
					_wheel_rotate_last_ms = Time.get_ticks_msec()

				elif Input.is_action_pressed("scrolldown"):
					i.begin_value_record("rotation")
					i.sprite_data.rotation += 0.05
					rot(i)
					_wheel_rotate_last_ms = Time.get_ticks_msec()

func offset(i):
	i.get_node("%Grab").anchors_preset = Control.LayoutPreset.PRESET_FULL_RECT
	i.sprite_data.position = i.position
	i.sprite_data.offset = i.get_node("%Sprite2D").position
	i.save_state(current_state)

	update_offset_spins.emit()

func _process(delta):
	if _diag_hb_interval > 0.0:
		_diag_hb_accum += delta
		if _diag_hb_accum >= _diag_hb_interval:
			_diag_hb_accum = 0.0
			_diag_main_beat()
	if _coalesced_state >= 0:
		var pending := _coalesced_state
		_coalesced_state = -1
		# Only apply when the coalesced target actually differs: repeats of a
		# switch that already happened must not cost another full pass.
		if pending != current_state:
			_apply_state(pending)
	if settings_dict.should_delta:
		tick = wrap(tick + delta, 0, 922337203685477630)
	else:
		tick = wrap(tick + 1, 0, 922337203685477630)
	if !spinbox_held:
		moving_origin(delta)
		moving_sprite(delta)

	# A run of Ctrl+wheel ticks has no release event to hang the settle on, so
	# the record is closed once the wheel has been idle for a moment.
	if _wheel_rotate_last_ms >= 0 and Time.get_ticks_msec() - _wheel_rotate_last_ms > WHEEL_ROTATE_SETTLE_MS:
		for i in held_sprites:
			if i != null && is_instance_valid(i):
				i.end_value_record("rotation")
		_wheel_rotate_last_ms = -1

const OFFSET_KEYS : Array[String] = ["up", "down", "left", "right"]

func moving_origin(delta):
	var key_down := false
	for k in OFFSET_KEYS:
		if Input.is_action_pressed(k):
			key_down = true
			break

	# offset() rewrites both position and offset, so record both keys: undoing
	# only one of them would put the sprite back half way.
	if key_down and not _offset_recording:
		_offset_recording = true
		for i in held_sprites:
			if i != null && is_instance_valid(i):
				i.begin_value_record("position")
				i.begin_value_record("offset")

	for i in held_sprites:
		if i != null && is_instance_valid(i):
			if Input.is_action_pressed("up"):
				i.get_node("%Sprite2D").global_position.y += 10 * delta
				i.global_position.y -= 10 * delta
				offset(i)
			elif Input.is_action_pressed("down"):
				i.get_node("%Sprite2D").global_position.y -= 10 * delta
				i.global_position.y += 10 * delta
				offset(i)
			if Input.is_action_pressed("left"):
				i.get_node("%Sprite2D").global_position.x += 10 * delta
				i.global_position.x -= 10 * delta
				offset(i)
			elif Input.is_action_pressed("right"):
				i.get_node("%Sprite2D").global_position.x -= 10 * delta
				i.global_position.x += 10 * delta

				offset(i)


		if main.can_scroll:
			if Input.is_action_pressed("ctrl"):
				if Input.is_action_just_pressed("lmb"):
					i.begin_value_record("position")
					i.begin_value_record("offset")
					var of = i.get_parent().get_global_mouse_position() - i.global_position
					i.global_position += of
					i.get_node("%Sprite2D").global_position -= of

					offset(i)
					i.end_value_record("position")
					i.end_value_record("offset")

	# Arrow keys do have a release edge, so the gesture settles here -- same
	# shape as the WASD nudge above.
	if not key_down and _offset_recording:
		_offset_recording = false
		for i in held_sprites:
			if i != null && is_instance_valid(i):
				i.end_value_record("position")
				i.end_value_record("offset")

func rot(i):
	i.rotation = i.get_value("rotation")
	i.save_state(current_state)
	update_pos_spins.emit()

const MOVE_KEYS : Array[String] = ["w", "s", "a", "d"]

func moving_sprite(delta):
	var key_down := false
	for k in MOVE_KEYS:
		if Input.is_action_pressed(k):
			key_down = true
			break

	if key_down and not _nudge_recording:
		_nudge_recording = true
		for i in held_sprites:
			if i != null && is_instance_valid(i):
				i.begin_value_record("position")

	for i in held_sprites:
		if i != null && is_instance_valid(i):
			if Input.is_action_pressed("w"):
				i.position.y -= 10 * delta
				i.sprite_data.position.y -= 10 * delta
				update_spins()
			elif Input.is_action_pressed("s"):
				i.position.y += 10 * delta
				i.sprite_data.position.y += 10 * delta
				update_spins()

			if Input.is_action_pressed("a"):
				i.position.x -= 10 * delta
				i.sprite_data.position.x -= 10 * delta
				update_spins()

			elif Input.is_action_pressed("d"):
				i.position.x += 10 * delta
				i.sprite_data.position.x += 10 * delta
				update_spins()

	if not key_down and _nudge_recording:
		_nudge_recording = false
		for i in held_sprites:
			if i != null && is_instance_valid(i):
				i.end_value_record("position")

func update_spins():
	for i in held_sprites:
		if i != null && is_instance_valid(i):
			i.save_state(current_state)
			update_pos_spins.emit()

func _physics_process(_delta: float) -> void:
	mouse_delay()
	if Input.is_action_just_pressed("debug_rep"):
		print_orphan_nodes()

func mouse_delay():
	frame_counter += 1
	if frame_counter >= FRAME_INTERVAL:
		update_mouse_vel_pos.emit()
		frame_counter = 0

func update_camera_smoothing() -> void:
	if !is_instance_valid(camera): return
	camera.position_smoothing_enabled = Settings.theme_settings.floaty_panning
