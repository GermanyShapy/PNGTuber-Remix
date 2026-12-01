extends Node

var devices : Array = []
var change_setting : bool = false
var counter : int = 0

func _ready() -> void:
	%UIThemeButton.item_selected.connect(Settings._on_ui_theme_button_item_selected)
	%UIThemeButton.select(Settings.theme_settings.theme_id)
	%MicroPhoneMenu.get_popup().connect("id_pressed",choosing_device)
	_populate_languages()
	LanguageManager.language_changed.connect(_on_language_changed)
	get_parent().close_requested.connect(close)
	sliders_revalue(Global.settings_dict)
	devices = GlobalMicAudio.mic_input.get_device_names()
	for i in devices:
		%MicroPhoneMenu.get_popup().add_item(i)
		if i == Settings.theme_settings.microphone:
			%MicroPhoneMenu.select(devices.find(i))
	%SelectedScreen.add_item("All Screens")
	for i in DisplayServer.get_screen_count():
		%SelectedScreen.add_item("Screen " + str(i))
	if Global.settings_dict.monitor == Monitor.ALL_SCREENS:
		%SelectedScreen.select(0)
	else:
		if %SelectedScreen.item_count > Global.settings_dict.monitor:
			%SelectedScreen.select(Global.settings_dict.monitor + 1)
		else:
			Global.settings_dict.monitor = Monitor.ALL_SCREENS
			%SelectedScreen.select(0)
	check_data()
	_build_gamepad_label_option()
	# Deferred: this node readies while the popup is still setting up its
	# children, and add_child() is refused until that finishes.
	_build_bounce_on_click.call_deferred()
	_build_blueprint_enable.call_deferred()
	_build_pen_driver_option.call_deferred()
	init_hotkey_list()
	# A new project drops every binding; the rows must not outlive them.
	Global.new_file.connect(reset_hotkey_rows)


## Empties the rows only -- init_hotkey_list() would rescan the old sprites and
## add them straight back, because new_file fires before they are deleted.
func reset_hotkey_rows() -> void:
	if %HotkeyItemList == null:
		return
	for child in %HotkeyItemList.get_children():
		%HotkeyItemList.remove_child(child)
		child.queue_free()

func _populate_languages() -> void:
	%LanguageOptions.clear()
	var selected_index := 0
	for index in LanguageManager.available_languages.size():
		var locale_code: String = LanguageManager.available_languages[index]
		%LanguageOptions.add_item(LanguageManager.get_display_name(locale_code))
		if locale_code == LanguageManager.get_current_locale():
			selected_index = index
	%LanguageOptions.select(selected_index)

func _on_remix_language_set(index: int) -> void:
	if index < 0 or index >= LanguageManager.available_languages.size():
		return
	LanguageManager.set_language(LanguageManager.available_languages[index])
	
func _on_language_changed(_locale: String) -> void:
	_populate_languages()
	_localize_gamepad_label_option()
	_localize_pen_driver_option()


# --- Gamepad label style -----------------------------------------------------
#
# Built at runtime instead of living in the scene: it is one label plus one
# dropdown, and adding them here keeps the popup's .tscn untouched. The choice
# is stored in Global.settings_dict, so it is written into the model and loaded
# back with it.

const GAMEPAD_LABEL_OPTIONS: Array = [
	{"id": 0, "text": "TR_GAMEPAD_LABELS_ALL"},
	{"id": 1, "text": "TR_GAMEPAD_LABELS_XB"},
	{"id": 2, "text": "TR_GAMEPAD_LABELS_PS"},
	{"id": 3, "text": "TR_GAMEPAD_LABELS_NS"},
]

var _gamepad_label_title: Label
var _gamepad_label_option: OptionButton


func _build_gamepad_label_option() -> void:
	if _gamepad_label_option != null:
		return
	var grid: GridContainer = %MaxFPS.get_parent()
	_gamepad_label_title = Label.new()
	_gamepad_label_title.name = "GamepadLabelsLabel"
	_gamepad_label_title.custom_minimum_size = Vector2(144, 0)
	_gamepad_label_title.vertical_alignment = VERTICAL_ALIGNMENT_CENTER
	_gamepad_label_option = OptionButton.new()
	_gamepad_label_option.name = "GamepadLabelsOption"
	_gamepad_label_option.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	grid.add_child(_gamepad_label_title)
	grid.add_child(_gamepad_label_option)
	_gamepad_label_option.item_selected.connect(_on_gamepad_label_selected)
	_localize_gamepad_label_option()
	gamepad_label_select(int(Global.settings_dict.get("gamepad_labels", 0)))


func _localize_gamepad_label_option() -> void:
	if _gamepad_label_option == null:
		return
	_gamepad_label_title.text = tr("TR_GAMEPAD_LABELS")
	_gamepad_label_title.tooltip_text = tr("TR_GAMEPAD_LABELS_TOOLTIP")
	var current := _gamepad_label_option.get_selected_id()
	_gamepad_label_option.clear()
	for option in GAMEPAD_LABEL_OPTIONS:
		_gamepad_label_option.add_item(tr(option["text"]), int(option["id"]))
	gamepad_label_select(current)


## Selects by the *stored value* (item id), never by index: the ids are what the
## save file holds, and the ones already published must stay put.
func gamepad_label_select(style_id: int) -> void:
	if _gamepad_label_option == null:
		return
	var idx := _gamepad_label_option.get_item_index(style_id)
	_gamepad_label_option.select(idx if idx >= 0 else 0)


func _on_gamepad_label_selected(index: int) -> void:
	Global.settings_dict["gamepad_labels"] = _gamepad_label_option.get_item_id(index)
	# Every binding label is written imperatively (vendor choice, chord members),
	# so nothing re-derives it on its own: let the widgets that draw one repaint.
	Global.binding_labels_changed.emit()

# --- Tablet driver -----------------------------------------------------------
#
# WinInk double-fires pen clicks, so the driver is user-visible. The choice is a
# property of the machine rather than of the model, so it lives in
# Settings.theme_settings and is written to Preferences.pRDat.

const PEN_DRIVER_OPTIONS: Array = [
	{"id": 0, "value": "auto", "text": "TR_TABLET_DRIVER_AUTO"},
	{"id": 1, "value": "winink", "text": "TR_TABLET_DRIVER_WININK"},
	{"id": 2, "value": "wintab", "text": "TR_TABLET_DRIVER_WINTAB"},
	{"id": 3, "value": "dummy", "text": "TR_TABLET_DRIVER_DUMMY"},
]

var _pen_driver_title: Label
var _pen_driver_option: OptionButton


func _build_pen_driver_option() -> void:
	if _pen_driver_option != null or !OS.has_feature("windows"):
		return
	# Right under the tracking backend: both pick a native input source.
	var grid: GridContainer = %BackendOption.get_parent()
	_pen_driver_title = Label.new()
	_pen_driver_title.name = "PenDriverLabel"
	_pen_driver_title.custom_minimum_size = Vector2(144, 0)
	_pen_driver_title.vertical_alignment = VERTICAL_ALIGNMENT_CENTER
	_pen_driver_option = OptionButton.new()
	_pen_driver_option.name = "PenDriverOption"
	_pen_driver_option.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	grid.add_child(_pen_driver_title)
	grid.add_child(_pen_driver_option)
	_pen_driver_option.item_selected.connect(_on_pen_driver_selected)
	_localize_pen_driver_option()
	pen_driver_select(str(Settings.theme_settings.get("pen_driver", "auto")))


func _localize_pen_driver_option() -> void:
	if _pen_driver_option == null:
		return
	_pen_driver_title.text = tr("TR_TABLET_DRIVER")
	_pen_driver_title.tooltip_text = tr("TR_TABLET_DRIVER_TOOLTIP")
	var current := _pen_driver_option.get_selected_id()
	_pen_driver_option.clear()
	for option in PEN_DRIVER_OPTIONS:
		_pen_driver_option.add_item(tr(option["text"]), int(option["id"]))
	pen_driver_select_id(current)


## Selects by the stored driver name; "auto" stays selectable as the default.
func pen_driver_select(driver: String) -> void:
	for option in PEN_DRIVER_OPTIONS:
		if str(option["value"]) == driver:
			pen_driver_select_id(int(option["id"]))
			return
	pen_driver_select_id(0)


func pen_driver_select_id(driver_id: int) -> void:
	if _pen_driver_option == null:
		return
	var idx := _pen_driver_option.get_item_index(driver_id)
	_pen_driver_option.select(idx if idx >= 0 else 0)


func _on_pen_driver_selected(index: int) -> void:
	var driver_id := _pen_driver_option.get_item_id(index)
	for option in PEN_DRIVER_OPTIONS:
		if int(option["id"]) == driver_id:
			Settings.set_pen_driver(str(option["value"]))
			return

# --- Click bounce ------------------------------------------------------------
#
# Model-wide, and only the pop-up windows feed clicks to the model (the editor
# canvas uses the left button for selection and window drags), so the wording
# says so and the widget lives next to the other model-wide options.

var _bounce_on_click: CheckBox


func _build_bounce_on_click() -> void:
	if _bounce_on_click != null:
		return
	var host: Node = %OutOfBounds.get_parent()
	_bounce_on_click = CheckBox.new()
	_bounce_on_click.name = "BounceOnClickCheck"
	_bounce_on_click.text = "TR_BOUNCE_ON_CLICK"
	_bounce_on_click.tooltip_text = "TR_BOUNCE_ON_CLICK_TOOLTIP"
	_bounce_on_click.toggled.connect(_on_bounce_on_click_toggled)
	host.add_child(_bounce_on_click)
	# Right under "out of bounds", above the hotkey list.
	if %OutOfBounds.get_parent() == host:
		host.move_child(_bounce_on_click, %OutOfBounds.get_index() + 1)
	# A load or a new project replaces the flag wholesale.
	Global.load_model.connect(_sync_bounce_on_click)
	Global.new_file.connect(_sync_bounce_on_click)
	_sync_bounce_on_click()


func _sync_bounce_on_click() -> void:
	if _bounce_on_click == null:
		return
	_bounce_on_click.set_pressed_no_signal(Global.settings_dict.get("bounce_on_click", false))


func _on_bounce_on_click_toggled(toggled_on: bool) -> void:
	# Settings toggles stay out of the undo stack: it belongs to edits made on
	# the canvas / right panel, and a Ctrl+Z here would revert a preference
	# instead of the sprite the user was working on.
	Global.settings_dict["bounce_on_click"] = toggled_on


# --- Blueprint rules ---------------------------------------------------------
#
# One master switch here; the rule editor lives in its own window. Off is the
# shipped default, and off has to mean "no engine, no subscriptions".

var _blueprint_enable: CheckBox
var _blueprint_manage: Button


func _build_blueprint_enable() -> void:
	if _blueprint_enable != null:
		return
	var host: Node = %OutOfBounds.get_parent()
	_blueprint_enable = CheckBox.new()
	_blueprint_enable.name = "BlueprintEnableCheck"
	_blueprint_enable.text = "TR_BP_ENABLE"
	_blueprint_enable.tooltip_text = "TR_BP_ENABLE_TOOLTIP"
	_blueprint_enable.toggled.connect(_on_blueprint_enable_toggled)
	host.add_child(_blueprint_enable)
	# Directly under the click bounce switch, which is the other model-wide one.
	if _bounce_on_click != null and _bounce_on_click.get_parent() == host:
		host.move_child(_blueprint_enable, _bounce_on_click.get_index() + 1)
	elif %OutOfBounds.get_parent() == host:
		host.move_child(_blueprint_enable, %OutOfBounds.get_index() + 1)

	_blueprint_manage = Button.new()
	_blueprint_manage.name = "BlueprintManageButton"
	_blueprint_manage.text = "TR_BP_UI_MANAGE"
	_blueprint_manage.pressed.connect(_on_blueprint_manage_pressed)
	host.add_child(_blueprint_manage)
	host.move_child(_blueprint_manage, _blueprint_enable.get_index() + 1)

	# A load or a new project replaces the flag wholesale.
	Global.load_model.connect(_sync_blueprint_enable)
	Global.new_file.connect(_sync_blueprint_enable)
	_sync_blueprint_enable()


func _sync_blueprint_enable() -> void:
	if _blueprint_enable == null:
		return
	var data = Global.settings_dict.get("blueprints", {})
	var enabled: bool = data is Dictionary and bool(data.get("enabled", false))
	_blueprint_enable.set_pressed_no_signal(enabled)


func _on_blueprint_enable_toggled(toggled_on: bool) -> void:
	# Turning the switch off also ends the editor's preview run, otherwise the
	# preview flag would keep the engine alive behind an unchecked box.
	if not toggled_on and Global.main != null \
			and Global.main.has_method("_end_blueprint_preview"):
		Global.main._end_blueprint_preview()
	var data = Global.settings_dict.get("blueprints", {})
	if not (data is Dictionary):
		data = BlueprintData.default_blueprints()
		Global.settings_dict["blueprints"] = data
	# Same dictionary instance, so the edit lands in settings_dict in place.
	data["enabled"] = toggled_on
	Global.blueprints_changed.emit()


## Opening the editor does not touch the switch: the rules run while the window
## is open (main keeps a preview flag), and closing it restores what the user
## had chosen. Turning the feature on for real stays a separate decision.
func _on_blueprint_manage_pressed() -> void:
	if Global.main != null and Global.main.has_method("open_blueprint_editor"):
		Global.main.open_blueprint_editor()


func close():
	get_parent().queue_free()
func check_data():
	change_setting = false
	# Null until _build_gamepad_label_option() has run; the build syncs it itself.
	gamepad_label_select(int(Global.settings_dict.get("gamepad_labels", 0)))
	pen_driver_select(str(Settings.theme_settings.get("pen_driver", "auto")))
	%AutoLoadCheck.button_pressed = Settings.theme_settings.auto_load
	%SaveOnExitCheck.button_pressed = Settings.theme_settings.save_on_exit
	%AutoSaveCheck.button_pressed = Global.settings_dict.auto_save
	%ImportTrim.button_pressed = Settings.theme_settings.enable_trimmer
	%UIScalingSpinBox.value = Settings.theme_settings.ui_scaling
	%CustomCursorEditor.button_pressed = Settings.theme_settings.custom_cursor_editor
	%CustomCursorPreview.button_pressed = Settings.theme_settings.custom_cursor_preview
	%FloatyPanning.button_pressed = Settings.theme_settings.floaty_panning
	#%UseThreads.button_pressed = Settings.theme_settings.use_threading
	%KeepOldTrimData.button_pressed = Settings.theme_settings.save_raw_sprite
	%SaveUnusedImages.button_pressed = Settings.theme_settings.save_unused_files
	%PhysicsTick.value = Settings.theme_settings.phys_tick_per_frame
	%PhysicsSteps.value = Settings.theme_settings.phys_steps
	%JitterFix.value = Settings.theme_settings.phys_jitter
	%DevMode.button_pressed = Settings.theme_settings.dev_mode
	%FollowMouseGlobalInput.button_pressed = Settings.theme_settings.use_glob_input

	if OS.has_feature("windows"):
		%BackendOption.set_item_disabled(0, false)
		%BackendOption.set_item_disabled(1, true)
		%BackendOption.set_item_disabled(3, true)
	elif OS.has_feature("linux"):
		%BackendOption.set_item_disabled(1, false)
		%BackendOption.set_item_disabled(0, true)
		%BackendOption.set_item_disabled(3, true)
	elif OS.has_feature("macos"):
		%BackendOption.set_item_disabled(3, false)
		%BackendOption.set_item_disabled(0, true)
		%BackendOption.set_item_disabled(1, true)
	else:
		%BackendOption.set_item_disabled(0, true)
		%BackendOption.set_item_disabled(1, true)
		%BackendOption.set_item_disabled(3, true)
		%BackendOption.select(2)

	match Settings.theme_settings.backend_type:
		"windows":
			if OS.has_feature("windows"):
				%BackendOption.select(0)
			else:
				%BackendOption.set_item_disabled(0, true)
				%BackendOption.select(2)
		"x11":
			if OS.has_feature("linux"):
				%BackendOption.select(1)
			else:
				%BackendOption.set_item_disabled(1, true)
				%BackendOption.select(2)
		"macos":
			if OS.has_feature("macos"):
				%BackendOption.select(3)
			else:
				%BackendOption.set_item_disabled(3, true)
				%BackendOption.select(2)
		"dummy":
			%BackendOption.select(2)
		_:
			%BackendOption.select(2)

	change_setting = true

## One row per distinct binding, stored as {"event": InputEvent, "members": Array}.
## A chord is a primary event plus its member set, so identity can no longer be
## "primary event only": LB and LB+B would collapse into one row, and the
## surviving row could neither display nor address the chord (the settings list
## re-scans every binding when it opens).
func append_unique_hotkey_to_dict(hotkey_event: InputEvent, dict: Dictionary, members: Array = []):
	if hotkey_event == null:
		return
	for hotkey_name in dict:
		var entry: Dictionary = dict[hotkey_name]
		if CustomHotkeyMapButton.is_same_binding(entry["event"], entry["members"], hotkey_event, members):
			return
	dict[_binding_name(hotkey_event, members)] = {
		"event": hotkey_event.duplicate(),
		"members": members.duplicate(true),
	}


## Name of a binding row. Built from `as_text()` on purpose: the name is the key
## of a persisted dictionary, so it must not depend on the UI language or on
## which controller happens to be connected.
func _binding_name(hotkey_event: InputEvent, members: Array) -> String:
	var parts: PackedStringArray = []
	for m in members:
		parts.append(_stable_name(m as InputEvent))
	parts.append(_stable_name(hotkey_event))
	var base := " + ".join(parts)
	var name := base
	var suffix := 2
	while Global.settings_dict.custom_hotkeys.has(name):
		name = "%s (%d)" % [base, suffix]
		suffix += 1
	return name


## `as_text()` on a joypad button appends the whole vendor alias list
## ("Joypad Button 9 (Left Shoulder, Sony L1, Xbox LB)"). That is noise in a name
## field, and two members made the row unreadable -- drop the parenthesised part.
## The number that identifies the button is always outside it.
func _stable_name(p_event: InputEvent) -> String:
	var raw := p_event.as_text() if p_event != null else ""
	var cut := raw.find(" (")
	return raw if cut < 0 else raw.substr(0, cut)


func init_hotkey_list():
	# This list can be built before any model is loaded, so the chord table may
	# not exist yet (it is normally created by the binding widgets / on load).
	if not Global.settings_dict.has("custom_hotkey_chords"):
		Global.settings_dict["custom_hotkey_chords"] = {}
	#Search all states and sprites
	var state_buttons = get_tree().get_nodes_in_group("StateButtons")
	var sprites = get_tree().get_nodes_in_group("Sprites")
	var hotkey_dict: Dictionary = {}
	
	for state_btn: StateButton in state_buttons:
		append_unique_hotkey_to_dict(state_btn.saved_event, hotkey_dict, state_btn.chord_modifiers)
		
	for sprite: SpriteObject in sprites:
		append_unique_hotkey_to_dict(sprite.saved_event, hotkey_dict, sprite.chord_modifiers)

		if InputMap.has_action(sprite.disappear_keys): #disappear keys
			var dis_action_events = InputMap.action_get_events(sprite.disappear_keys)
			for id in dis_action_events.size():
				var dis_members: Array = sprite.disappear_chords[id] if id < sprite.disappear_chords.size() else []
				append_unique_hotkey_to_dict(dis_action_events[id], hotkey_dict, dis_members)
	
	for cycle in Global.settings_dict.cycles:
		append_unique_hotkey_to_dict(cycle.toggle, hotkey_dict, cycle.get("toggle_chord", []))
		append_unique_hotkey_to_dict(cycle.forward, hotkey_dict, cycle.get("forward_chord", []))
		append_unique_hotkey_to_dict(cycle.backward, hotkey_dict, cycle.get("backward_chord", []))

	# Model-wide bounce keys belong in this list too: the prune below drops every
	# row the scan did not see, so a lone bounce key could never be remapped here.
	var bounce_keys: Array = Global.settings_dict.get("bounce_keys", [])
	var bounce_chords: Array = Global.settings_dict.get("bounce_key_chords", [])
	for i in range(bounce_keys.size()):
		var bounce_members: Array = []
		if i < bounce_chords.size() and bounce_chords[i] is Array:
			bounce_members = bounce_chords[i]
		append_unique_hotkey_to_dict(bounce_keys[i], hotkey_dict, bounce_members)

	#Get intersection of scaned hotkeys and global hotkeys
	#New hotkeys will be added, named by its event
	#Unexisting global hotkeys will be removed
	for hotkey_name in hotkey_dict:
		var entry: Dictionary = hotkey_dict[hotkey_name]
		var is_diffent = true
		for existing_name in Global.settings_dict.custom_hotkeys:
			var existing_members: Array = Global.settings_dict.custom_hotkey_chords.get(existing_name, [])
			if CustomHotkeyMapButton.is_same_binding(Global.settings_dict.custom_hotkeys[existing_name], existing_members, entry["event"], entry["members"]):
				is_diffent = false
				break
		
		if is_diffent:
			Global.settings_dict.custom_hotkeys[hotkey_name] = entry["event"]
			# The member set travels with the name: without it the row displays
			# the primary only and matches no binding at all.
			Global.settings_dict.custom_hotkey_chords[hotkey_name] = entry["members"]
	
	var union_hotkeys = (Global.settings_dict.custom_hotkeys as Dictionary).duplicate()
	for hotkey_name in union_hotkeys:
		var is_diffent = true
		var union_members: Array = Global.settings_dict.custom_hotkey_chords.get(hotkey_name, [])
		for scanned_name in hotkey_dict:
			var entry: Dictionary = hotkey_dict[scanned_name]
			if CustomHotkeyMapButton.is_same_binding(union_hotkeys[hotkey_name], union_members, entry["event"], entry["members"]):
				is_diffent = false
				break
		
		if is_diffent:
			Global.settings_dict.custom_hotkeys.erase(hotkey_name)
			Global.settings_dict.custom_hotkey_chords.erase(hotkey_name)

	# Drops member sets orphaned by older builds / hand-edited settings: the
	# table is keyed by hotkey name, so a name that no longer exists is dead.
	for chord_name in (Global.settings_dict.custom_hotkey_chords as Dictionary).duplicate():
		if not Global.settings_dict.custom_hotkeys.has(chord_name):
			Global.settings_dict.custom_hotkey_chords.erase(chord_name)
			
	Global.settings_dict.custom_hotkeys.sort()
	#####################
	#Create Items
	for hotkey_name in Global.settings_dict.custom_hotkeys:
		var new_item = preload("res://UI/EditorUI/TopUI/Components/hotkey_item.tscn").instantiate()
		var btn = new_item.get_node("%CustomHotkeyMapButton") as CustomHotkeyMapButton
		btn.hotkey_name = hotkey_name
		btn.hotkey_event = (Global.settings_dict.custom_hotkeys[hotkey_name] as InputEvent).duplicate()
		%HotkeyItemList.add_child(new_item)

func _physics_process(_delta):
	%VolumeBar.value = GlobalMicAudio.volume
	%DelayBar.value = GlobalMicAudio.delay

func sliders_revalue(settings_dict):
	%InputCheckButton.button_pressed = settings_dict.checkinput
	%VolumeSlider.value = settings_dict.volume_limit
	%SensitivitySlider.value = settings_dict.sensitivity_limit
	%AntiAlCheck.button_pressed = settings_dict.anti_alias
#	$TopBarInput.origin_alias()
	%AutoSaveCheck.button_pressed = settings_dict.auto_save
	%AutoSaveSpin.value = settings_dict.auto_save_timer
	%DelaySlider.value = settings_dict.volume_delay
	%DeltaTimeCheck.button_pressed = settings_dict.should_delta
	#%MaxFPSlider.value = settings_dict.max_fps
	match_fps(settings_dict.max_fps)
	
	%OutOfBounds.button_pressed = settings_dict.snap_out_of_bounds

func _on_volume_slider_drag_ended(value_changed: bool) -> void:
	if value_changed:
		Global.settings_dict.volume_limit = %VolumeSlider.value

func _on_delay_slider_drag_ended(value_changed: bool) -> void:
	if value_changed:
		Global.settings_dict.volume_delay = %DelaySlider.value

func _on_sensitivity_slider_drag_ended(value_changed: bool) -> void:
	if value_changed:
		Global.settings_dict.sensitivity_limit = %SensitivitySlider.value

func _on_sensitivity_slider_value_changed(value: float) -> void:
	%SensitivityBar.value = value

func _on_auto_load_check_toggled(toggled_on: bool) -> void:
	Settings.theme_settings.auto_load = toggled_on
	Settings.save()

func _on_save_on_exit_check_toggled(toggled_on: bool) -> void:
	Settings.theme_settings.save_on_exit = toggled_on
	Settings.save()

func _on_delta_time_check_toggled(toggled_on: bool) -> void:
	Global.settings_dict.should_delta = toggled_on

func _on_auto_save_spin_value_changed(value):
	Global.settings_dict.auto_save_timer = value
	Settings.setup_auto_save()

func choosing_device(id):
	if id != null:
		if GlobalMicAudio.mic_input.get_device_names().has(devices[id]):
			GlobalMicAudio.mic_input.set_microphone(id)
			GlobalMicAudio.mic_input.start_audio()
			Settings.theme_settings.microphone = devices[id]
			Settings.save()
	else:
		reset_mic_list()

func _on_reset_mic_button_pressed():
	reset_mic_list()

func reset_mic_list():
	%MicroPhoneMenu.get_popup().clear()
	devices = GlobalMicAudio.mic_input.get_device_names()
	for i in devices:
		%MicroPhoneMenu.get_popup().add_item(i)
	choosing_device(0)

func _on_anti_al_check_toggled(toggled_on):
	Global.settings_dict.anti_alias = toggled_on
	if toggled_on:
		Global.sprite_container.texture_filter = CanvasItem.TEXTURE_FILTER_LINEAR_WITH_MIPMAPS
	else:
		Global.sprite_container.texture_filter = CanvasItem.TEXTURE_FILTER_NEAREST_WITH_MIPMAPS

func _on_input_check_button_toggled(toggled_on):
	Global.settings_dict.checkinput = toggled_on

func _on_auto_save_check_toggled(toggled_on):
	Global.settings_dict.auto_save = toggled_on
	Settings.setup_auto_save()

func _on_import_trim_toggled(toggled_on: bool) -> void:
	Settings.theme_settings.enable_trimmer = toggled_on
	Settings.save()

func _on_selected_screen_item_selected(index: int) -> void:
	if index == 0:
		Global.main.get_node("%Marker").current_screen = Monitor.ALL_SCREENS
	else:
		Global.main.get_node("%Marker").current_screen = index - 1
	Global.settings_dict.monitor = Global.main.get_node("%Marker").current_screen
	print(Global.settings_dict.monitor)

func _on_ui_scaling_slider_value_changed(value: float) -> void:
	if change_setting:
		Settings.theme_settings.ui_scaling = value
		Settings.scale_window()
		Settings.save()
		%UIScalingSpinBox.value = value
		get_parent().move_to_center()

func _on_ui_scaling_spin_box_value_changed(value: float) -> void:
	if change_setting:
		Settings.theme_settings.ui_scaling = value
		Settings.scale_window()
		Settings.save()
		get_parent().move_to_center()

func cursor_changed():
	Settings.change_cursor()
	Settings.save()

func _on_custom_cursor_editor_toggled(toggled_on: bool) -> void:
	if !change_setting: return
	Settings.theme_settings.custom_cursor_editor = toggled_on
	cursor_changed()
	Settings.save()

func _on_custom_cursor_preview_toggled(toggled_on: bool) -> void:
	if !change_setting: return
	Settings.theme_settings.custom_cursor_preview = toggled_on
	cursor_changed()
	Settings.save()

func _on_select_cursor_file_selected(path: String) -> void:
	if !change_setting: return
	Settings.theme_settings.custom_cursor_path = path
	cursor_changed()
	Settings.save()

func _on_remove_custom_cursor_pressed() -> void:
	if !change_setting: return
	Settings.theme_settings.custom_cursor_path = ""
	cursor_changed()
	Settings.save()

func _on_floaty_panning_toggled(toggled_on: bool) -> void:
	if !change_setting: return
	Settings.theme_settings.floaty_panning = toggled_on
	Settings.save()
	Global.update_camera_smoothing()

func _on_use_threads_toggled(_toggled_on: bool) -> void:
	if !change_setting: return
	Settings.theme_settings.use_threading = false
	Settings.save()

func _on_keep_old_trim_data_toggled(toggled_on: bool) -> void:
	Settings.theme_settings.save_raw_sprite = toggled_on
	Settings.save()

func _on_out_of_bounds_toggled(toggled_on: bool) -> void:
	Global.settings_dict.snap_out_of_bounds = toggled_on

func _on_save_unused_images_toggled(toggled_on: bool) -> void:
	Settings.theme_settings.save_unused_files = toggled_on
	Settings.save()

func _on_backend_option_item_selected(index: int) -> void:
	match index:
		0:
			Settings.theme_settings.backend_type = "windows"
		1:
			Settings.theme_settings.backend_type = "x11"
		2:
			Settings.theme_settings.backend_type = "dummy"
		3:
			Settings.theme_settings.backend_type = "macos"
	Settings.save()
	Settings.update_tracking_backend()

func _on_physics_tick_value_changed(value: float) -> void:
	if !change_setting: return
	Settings.theme_settings.phys_tick_per_frame = value
	Engine.physics_ticks_per_second = int(value)
	Settings.save()

func _on_physics_steps_value_changed(value: float) -> void:
	if !change_setting: return
	Settings.theme_settings.phys_steps = value
	Engine.max_physics_steps_per_frame = int(value)
	Settings.save()

func _on_jitter_fix_drag_ended(value_changed: bool) -> void:
	if !change_setting: return
	if !value_changed: return
	Settings.theme_settings.phys_jitter = %JitterFix.value
	Engine.physics_jitter_fix = %JitterFix.value
	Settings.save()

func _on_pickles_gui_input(event: InputEvent) -> void:
	if event.is_action_pressed("lmb"):
		counter += 1
		check_dev_mode()

func check_dev_mode():
	if counter >= 10:
		%DevMode.show()
		%DevWarning.show()

func _on_dev_mode_toggled(toggled_on: bool) -> void:
	if change_setting:
		Settings.theme_settings.dev_mode = toggled_on
		Global.dev_mode.emit(Settings.theme_settings.dev_mode)
		Settings.save()

func _on_follow_mouse_global_input_toggled(toggled_on: bool) -> void:
	if change_setting:
		Settings.theme_settings.use_glob_input = toggled_on
		Settings.save()

func _on_max_fps_item_selected(index: int) -> void:
	match index:
		0:
			Global.settings_dict.max_fps = 8
		1:
			Global.settings_dict.max_fps = 10
		2:
			Global.settings_dict.max_fps = 12
		3:
			Global.settings_dict.max_fps = 15
		4:
			Global.settings_dict.max_fps = 30
		5:
			Global.settings_dict.max_fps = 60
		6:
			Global.settings_dict.max_fps = 90
		7:
			Global.settings_dict.max_fps = 120
		8:
			Global.settings_dict.max_fps = 240
	
	Engine.max_fps = Global.settings_dict.max_fps

func match_fps(fps):
	match fps:
		8:
			%MaxFPS.select(0)
		10:
			%MaxFPS.select(1)
		12:
			%MaxFPS.select(2)
		15:
			%MaxFPS.select(3)
		30:
			%MaxFPS.select(4)
		60:
			%MaxFPS.select(5)
		90:
			%MaxFPS.select(6)
		120:
			%MaxFPS.select(7)
		240:
			%MaxFPS.select(8)
		0:
			Global.settings_dict.max_fps = 240
			Engine.max_fps = Global.settings_dict.max_fps
			%MaxFPS.select(8)
		_:
			Global.settings_dict.max_fps = 60
			Engine.max_fps = Global.settings_dict.max_fps
			%MaxFPS.select(5)
