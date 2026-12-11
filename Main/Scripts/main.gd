extends Control

var sprite_paths : PackedStringArray
var sprite_path : String
var model_path : String
var psd_path : String

var filepath : Array = []
enum State {
	LoadFile,
	SaveFile,
	SaveFileAs,
	LoadSprites,
	ReplaceSprite,
	AddNormal,
	AddAppend,
	ImportPSD,
	}
var current_state : State
var can_scroll : bool = false
var _dropped_model_path : String = ""

@onready var origin = %SpritesContainer
var of := Vector2.ZERO
var cam_pos_before_pan := Vector2.ZERO

# Null whenever the rule system is off, which is the shipped default.
var _blueprint_engine: BlueprintEngine = null
# Editor window, created on first use and freed with the engine.
var _blueprint_editor: Window = null
# True while the editor is open on a model whose switch is off: rules run so the
# editor can be used, but the save keeps `enabled = false`.
var _blueprint_preview: bool = false

func _ready():
	Global.viewport = %SubViewportContainer
	Global.viewer = %Effects
	Global.main = self
	Global.sprite_container = %SpritesContainer
	Global.top_ui = %TopUI
	Global.light = %LightSource
	Global.camera = %Camera2D
	Global.camera_pos = %CamPos
	Global.mesh_pointer = %MeshPointer
	Global.update_camera_smoothing()
	
	Global.theme_update.connect(update_theme)
	Global.file_dialog = %FileDialog
	%FileDialog.use_native_dialog = true
	update_theme(Settings.current_theme)
	await get_tree().create_timer(0.1).timeout
	Global.update_ui_pieces.emit()
	Global.update_camera_smoothing()
	Global.project_updates.connect(update_text)
	Global.mode_changed.connect(mode_changed)
	Global.update_ui_pieces.connect(update_pieces)
	update_pieces()
	get_window().files_dropped.connect(file_dropped)
	# The engine exists only while the feature is on: no node, no connections.
	Global.blueprints_changed.connect(_sync_blueprint_engine)
	Global.load_model.connect(_sync_blueprint_engine)
	Global.new_file.connect(_sync_blueprint_engine)
	_sync_blueprint_engine()


## Creates, refreshes or frees the rule engine to match the master switch.
## The single place that owns its lifetime, so switching the feature off is
## guaranteed to leave nothing subscribed behind.
func _sync_blueprint_engine() -> void:
	if not _blueprints_enabled():
		_drop_blueprint_engine()
		return

	if _blueprint_engine != null and is_instance_valid(_blueprint_engine) \
			and not _blueprint_engine.is_queued_for_deletion():
		_blueprint_engine.rebuild()
		return

	# A previously dropped engine may still be queued for deletion; two live
	# engines would run every rule twice, so anything stale goes first.
	_drop_blueprint_engine()
	_blueprint_engine = BlueprintEngine.new()
	_blueprint_engine.name = "BlueprintEngine"
	add_child(_blueprint_engine)


func _drop_blueprint_engine() -> void:
	_drop_engine()
	# The editor is worthless without an engine, and leaving it open on a model
	# whose rules no longer run is worse than closing it.
	if _blueprint_editor != null and is_instance_valid(_blueprint_editor):
		_blueprint_editor.queue_free()
	_blueprint_editor = null


## Frees the engine node only. Used when the editor closes: the rules have to
## stop, but the window stays alive so reopening keeps its selection and scroll.
func _drop_engine() -> void:
	# Stops polling right away; the node itself is freed at frame end.
	for child in get_children():
		if child is BlueprintEngine:
			child.set_process(false)
			child.queue_free()
	_blueprint_engine = null


## Opens (or re-focuses) the rule editor. A real OS window, so it can sit on a
## second monitor while the model stays visible.
func open_blueprint_editor() -> void:
	# Editing implies "run the rules while I look at them", but it must not
	# rewrite the user's switch: closing the window puts the old state back.
	if not _blueprint_preview:
		_blueprint_preview = true
		_sync_blueprint_engine()

	if _blueprint_editor == null or not is_instance_valid(_blueprint_editor):
		var scene := load("res://UI/Blueprint/blueprint_editor.tscn") as PackedScene
		if scene == null:
			return
		# The window asks for a native frame by itself (`force_native` in the
		# scene). Flipping `root.gui_embed_subwindows` around it was the first
		# attempt: it is undone by the engine as soon as a child window is on
		# screen, and it silently re-configures every other window in the app.
		_blueprint_editor = scene.instantiate() as Window
		add_child(_blueprint_editor)
		_blueprint_editor.popup_centered()
		return

	# Closing the window hides it; reopening reuses the same instance so the
	# selection and scroll position survive.
	if _blueprint_editor.visible:
		_blueprint_editor.grab_focus()
	else:
		_blueprint_editor.popup_centered()


## Called by the editor when its window is hidden. Hands control back to the
## saved switch: the rules stop unless the user had really turned the feature on.
func _end_blueprint_preview() -> void:
	if not _blueprint_preview:
		return
	_blueprint_preview = false
	if _blueprints_enabled():
		return
	_drop_engine()


func _blueprints_enabled() -> bool:
	if _blueprint_preview:
		return true
	var data = Global.settings_dict.get("blueprints", {})
	return data is Dictionary and bool(data.get("enabled", false))

func file_dropped(files : PackedStringArray):
	sprite_paths.clear()
	for file in files:
		if file.get_extension().to_lower() == "png":
			current_state = State.LoadSprites
			sprite_paths.append(file)
		elif file.get_extension().to_lower() == "pngremix":
			current_state = State.LoadFile
			sprite_paths.clear()
			_dropped_model_path = file
			UnsavedGuard.request(UnsavedDialog.Ask.OPEN, _open_dropped_model)
			break
	
	if sprite_paths.is_empty(): return
	
	if !sprite_paths.is_empty():
		if Settings.theme_settings.enable_trimmer:
			%ConfirmTrim.popup_centered()
		else:
			ImageTextureLoaderManager.trim = false
			import_objects()

func update_pieces():
	%ProjectNamePanel.visible = Settings.theme_settings.hide_bottom_bar

func _open_dropped_model() -> void:
	if _dropped_model_path == "":
		return
	var path := _dropped_model_path
	_dropped_model_path = ""
	Global.new_file.emit()
	SaveAndLoad.load_file(path, true)

func mode_changed(mode : int):
	if Settings.theme_settings.hide_bottom_bar:
		if mode == 0:
			%ProjectNamePanel.show()
		else:
			%ProjectNamePanel.hide()

func update_theme(new_theme : Theme = preload("res://Themes/PurpleTheme/GUITheme.tres")):
	%UIHold.theme = new_theme
	%ConfirmTrim.theme = new_theme
	%ConfirmationDialog.theme = new_theme

func new_file():
	# Creating a model clears the editor without offering a save first, so the
	# prompt has to name the loss when there is work at risk.
	if SaveAndLoad.is_dirty():
		%ConfirmationDialog.dialog_text = tr("TR_NEW_PNGTUBER_UNSAVED_TEXT")
	else:
		%ConfirmationDialog.dialog_text = tr("TR_NEW_PNGTUBER_TEXT")
	%ConfirmationDialog.popup()

func load_file():
	#%FileDialog.filters = ["*.pngRemix, *.save"]
	%FileDialog.filters = ["*.pngRemix"]
	$FileDialog.file_mode = 0
	current_state = State.LoadFile
	%FileDialog.show()

func save_as_file():
	%FileDialog.filters = ["*.pngRemix"]
	$FileDialog.file_mode = 4
	current_state = State.SaveFileAs
	%FileDialog.show()

func load_sprites():
	%FileDialog.filters = ["*.png, *.apng, *.gif", "*.png", "*.svg", "*.apng"]
	$FileDialog.file_mode = 1
	current_state = State.LoadSprites
	%FileDialog.show()

func import_psd():
	%FileDialog.filters = ["*.psd"]
	$FileDialog.file_mode = 0
	current_state = State.ImportPSD
	%FileDialog.show()

func load_append_sprites():
	%FileDialog.filters = ["*.png, *.apng, *.gif", "*.png", "*.svg", "*.apng"]
	$FileDialog.file_mode = 1
	current_state = State.AddAppend
	%FileDialog.show()

func replacing_sprite():
	if Global.held_sprites.size() == 1:
		if Global.held_sprites[0] != null && is_instance_valid(Global.held_sprites[0]):
			if not Global.held_sprites[0].get_value("folder"):
				%FileDialog.filters = ["*.png, *.apng, *.gif", "*.svg", "*.apng"]
				$FileDialog.file_mode = 0
				current_state = State.ReplaceSprite
				%FileDialog.show()

func add_normal_sprite():
	if Global.held_sprites.size() == 1:
		if Global.held_sprites[0] != null && is_instance_valid(Global.held_sprites[0]):
			if not Global.held_sprites[0].get_value("folder"):
				if Global.held_sprites[0].referenced_data.img_animated:
					%FileDialog.filters = ["*.gif"]
				elif Global.held_sprites[0].referenced_data.is_apng:
					%FileDialog.filters = ["*.png","*.apng"]
				else:
					%FileDialog.filters = ["*.png", "*.svg"]
				$FileDialog.file_mode = 0
				current_state = State.AddNormal
				%FileDialog.show()

func _on_file_dialog_file_selected(path): 
	match current_state:
		State.LoadFile:
			ImageTextureLoaderManager.trim = false
			SaveAndLoad.import_trimmed = false
			if path.get_extension().to_lower() == "save":
				if Settings.theme_settings.enable_trimmer:
					model_path = path
					%ConfirmTrim.popup_centered()
				else:
					SaveAndLoad.load_file(path, true)
			else:
				SaveAndLoad.load_file(path, true)
		State.SaveFileAs:
			SaveAndLoad.save_file(path)
		State.ReplaceSprite:
			if Settings.theme_settings.enable_trimmer:
				var apng_test = AImgIOAPNGImporter.load_from_file(path)
				if apng_test != ["No frames", null]:
					ImageTextureLoaderManager.trim = false
					%FileImporter.replace_texture(path)
				else:
					sprite_path = path
					%ConfirmTrim.popup_centered()
			else:
				ImageTextureLoaderManager.trim = false
				%FileImporter.replace_texture(path)
		State.AddNormal:
			if Settings.theme_settings.enable_trimmer:
				var apng_test = AImgIOAPNGImporter.load_from_file(path)
				if apng_test != ["No frames", null]:
					ImageTextureLoaderManager.trim = false
					%FileImporter.add_normal(path)
				else:
					sprite_path = path
					%ConfirmTrim.popup_centered()
			else:
				ImageTextureLoaderManager.trim = false
				%FileImporter.add_normal(path)
		State.ImportPSD:
			# Same trim prompt as the PNG import: "trim" crops each layer to its painted
			# pixels, and the offset checkbox keeps that content where Photoshop had it.
			if Settings.theme_settings.enable_trimmer:
				psd_path = path
				%ConfirmTrim.popup_centered()
			else:
				ImageTextureLoaderManager.trim = false
				SaveAndLoad.load_images_from_psd(path)

func _on_file_dialog_files_selected(paths):
	if current_state == State.LoadSprites or current_state == State.AddAppend:
		sprite_paths = paths
		if Settings.theme_settings.enable_trimmer:
			%ConfirmTrim.popup_centered()
		else:
			ImageTextureLoaderManager.trim = false
			import_objects()

func import_objects():
		for path in sprite_paths:
			var sprte_obj
			if current_state == State.LoadSprites:
				sprte_obj = %FileImporter.import_sprite(path)
			elif current_state == State.AddAppend:
				sprte_obj = %FileImporter.import_appendage(path)
			%SpritesContainer.add_child(sprte_obj)
			sprte_obj.get_node("%Sprite2D/Grab").anchors_preset = Control.LayoutPreset.PRESET_FULL_RECT

			sprte_obj.sprite_id = sprte_obj.get_instance_id()
			sprte_obj.disappear_keys = str(sprte_obj.sprite_id) + "Disappear"
			
			# One blank slot per state button; set_states() also invalidates the
			# identical-content cache every states[] rewrite has to clear.
			var state_count = get_tree().get_nodes_in_group("StateButtons").size()
			var blank_states: Array = []
			for i in state_count:
				blank_states.append({})
			sprte_obj.set_states(blank_states)
				
			if current_state == State.AddAppend:
				sprte_obj.correct_sprite_size()
				sprte_obj.update_wiggle_parts()
				Global.update_layers.emit(0, sprte_obj, "WiggleApp")
			else:
				Global.update_layers.emit(0, sprte_obj, "Sprite2D")

func _on_confirmation_dialog_confirmed():
	Global.image_manager_data.clear()
	Global.remake_image_manager.emit()
	Global.save_path = ""
	# A fresh project must not inherit bindings: custom hotkeys are a derived
	# table over the states/sprites/cycles that are about to be deleted, the
	# cycles themselves point at those sprites, and the bounce triggers are
	# model-scoped. Cleared before new_file so the listeners read the new state.
	Global.settings_dict.custom_hotkeys = {}
	Global.settings_dict.custom_hotkey_chords = {}
	Global.settings_dict.cycles = []
	BounceInput.rebuild([], [])
	Global.settings_dict["bounce_on_click"] = false
	Global.settings_dict["bounce_inclusive"] = true
	# Rules are model-scoped too: a fresh project starts with none.
	Global.settings_dict["blueprints"] = BlueprintData.default_blueprints()
	Global.new_file.emit()
	clear_sprites()
	Global.settings_dict.max_fps = 60
	Global.settings_dict.should_delta = true
	%TopUI.update_fps(60)
	Global.main.get_node("%Marker").current_screen = Monitor.ALL_SCREENS
	Global.settings_dict.monitor = Monitor.ALL_SCREENS
	%ConfirmationDialog.hide()
	Global.project_updates.emit("New Project!")
	Global.load_sprite_states(0)
	SaveAndLoad.mark_baseline(SaveAndLoad.BaselineKind.NEW)

func clear_sprites():
	Global.held_sprite = null
	Global.deselect.emit()
	for i in get_tree().get_nodes_in_group("Sprites"):
		if InputMap.has_action(str(i.sprite_id)):
			InputMap.erase_action(str(i.sprite_id))
		if InputMap.has_action(i.disappear_keys):
			InputMap.erase_action(i.disappear_keys)

	for i in Global.sprite_container.get_children():
		i.queue_free()
	
	Global.delete_states.emit()
	Global.reset_states.emit()
	Global.camera.zoom = Vector2(1,1)
	%CamPos.global_position = Vector2(0, 0)
	Global.settings_dict.zoom = Vector2(1,1)
	Global.settings_dict.pan = Vector2(0, 0)
	UndoRedoManager.undo_data.clear()
	UndoRedoManager.redo_data.clear()

func set_zoom(new_zoom: Vector2) -> void:
	var mouse_pos := %Node2D.get_local_mouse_position() as Vector2
	var cam_pos := %Node2D.to_local(%Camera2D.get_screen_center_position()) as Vector2
	var last_zoom: float = %Camera2D.zoom.x
	
	%Camera2D.zoom = new_zoom.clampf(0.001, 10.0)
	Global.settings_dict.zoom = %Camera2D.zoom
	
	var change: float = %Camera2D.zoom.x / last_zoom
	%CamPos.position = (cam_pos - mouse_pos) / change + mouse_pos
	%Camera2D.reset_smoothing()
	Global.settings_dict.pan = %CamPos.global_position

func _input(event):
	if can_scroll && not Input.is_action_pressed("ctrl"):
		if event.is_action_pressed("scrollup"):
			if Input.is_action_pressed("alt"):
				set_zoom(%Camera2D.zoom*1.1)
			else:
				var val = min(%Camera2D.zoom.x*1.1, 15.0)
				%Camera2D.zoom = Vector2(val, val)
				Global.settings_dict.zoom = %Camera2D.zoom

				
		elif event.is_action_pressed("scrolldown"):
			if Input.is_action_pressed("alt"):
				set_zoom(%Camera2D.zoom/1.1)
			else:
				var val = max(%Camera2D.zoom.x/1.1, 0.01)
				%Camera2D.zoom = Vector2(val, val)
				Global.settings_dict.zoom = %Camera2D.zoom
				
				
		if Input.is_action_just_pressed("pan"):
			cam_pos_before_pan = %CamPos.global_position
			of = get_global_mouse_position()
		
		elif Input.is_action_pressed("pan"):
			var offset: Vector2 = of - get_global_mouse_position()
			offset /= %Camera2D.zoom
			%CamPos.global_position = cam_pos_before_pan + offset
			Global.settings_dict.pan = %CamPos.global_position

func _on_sub_viewport_container_mouse_entered():
	can_scroll = true

func _on_sub_viewport_container_mouse_exited():
	can_scroll = false

func _on_confirmation_dialog_canceled() -> void:
	%ConfirmationDialog.hide()

func update_text(arg):
	if arg is String:
		# A demo model has no save target, so show the same placeholder a new
		# project gets instead of an empty label.
		if arg == "New Project!" or Global.save_path == "":
			%ProjectNameLabel.text = "No Path"
		else:
			%ProjectNameLabel.text = Global.save_path
