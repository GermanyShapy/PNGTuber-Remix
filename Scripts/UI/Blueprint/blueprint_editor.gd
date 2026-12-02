extends Window

## Blueprint rule editor. A real OS window — `main.open_blueprint_editor()`
## turns subwindow embedding off just while it is created — so it can live on a
## second monitor next to the model.
##
## Built in code because the row shape depends on `BlueprintRegistry`, which is
## data: adding a parameter type should not also mean editing a scene.
##
## Every edit writes straight into `settings_dict.blueprints` and then emits
## `blueprints_changed`, which is what makes the engine re-index. The editor's
## own refresh is suppressed for that emit, otherwise rebuilding the panels
## would steal focus from the control the user is typing in.
##
## Closing hides the window; the editor is only freed when the master switch
## turns off (`main._drop_blueprint_engine`).
##
## Signal handlers take their extra context through `Callable.bind()` instead of
## lambdas: GDScript refuses a multi-line lambda as a call argument, and this
## file would be unreadable if every handler were a one-liner.

const WINDOW_SIZE := Vector2i(1000, 680)
const LIST_WIDTH := 240
const LOG_HEIGHT := 150
## Rebuild the log view once it has grown past the engine's ring buffer, so the
## panel never accumulates rows the engine has already dropped.
const LOG_ROWS_BEFORE_REBUILD := BlueprintEngine.LOG_LIMIT * 2

## Stored `run_mode` values and the label keys that name them, in that order.
const RUN_MODES := ["always", "on_change"]
const RUN_MODE_LABELS := ["TR_BP_RUN_ALWAYS", "TR_BP_RUN_ON_CHANGE"]
## Result values an entry can carry, in the order the picker lists them. The
## first one is empty, which means "no restriction".
const LOG_FILTER_RESULTS := ["", "log", "skipped", "denied"]
const LOG_FILTER_LABELS := ["TR_BP_UI_LOG_ALL", "TR_BP_UI_LOG_EXEC",
	"TR_BP_UI_LOG_SKIPPED", "TR_BP_UI_LOG_DENIED"]

var _list: ItemList
var _sections: VBoxContainer
var _log_view: RichTextLabel
var _log_filter_edit: LineEdit
var _log_filter_result: OptionButton
var _console_check: CheckBox
var _name_edit: LineEdit
var _enabled_check: CheckBox
var _empty_hint: Label
var _meta_row: HBoxContainer
var _vars_box: VBoxContainer
var _run_mode_picker: OptionButton
var _template_menu: MenuButton
var _cooldown_spin: SpinBox
## Created on the first delete of a big group, reused afterwards.
var _confirm: ConfirmationDialog = null
## The group a pending confirmation would delete. Empty when none is open.
var _pending_group: Dictionary = {}

var _selected: int = -1
## Set while this editor is the one emitting, so its own refresh does not run.
var _self_emitting: bool = false
## Rows currently in the log view. A RichTextLabel never shrinks on its own, so
## the view is rebuilt from the engine ring buffer once it doubles the limit.
var _log_rows: int = 0
## A rebuild requested by `_commit()` is queued, never run inline; see there.
var _rebuild_queued: bool = false
## Variable group key -> true when the user folded it away. Kept across the
## panel rebuilds so a fold does not spring open on the next edit.
var _var_folds: Dictionary = {}
## What the variable panel currently shows. `_commit()` runs on every parameter
## edit, so rebuilding the rows unconditionally would destroy and recreate a
## dozen widgets each time a spin box steps -- and take the focus with them.
var _vars_signature: String = ""
## While set, the next combo becomes the trigger's binding.
var _capture_row: Dictionary = {}
var _capture_button: Button = null
var _session: BindingSession = null


func _ready() -> void:
	title = tr("TR_BP_UI_TITLE")
	size = WINDOW_SIZE
	min_size = Vector2i(720, 480)
	# Same theme object as the main window; replaced on Global.theme_update.
	theme = Settings.current_theme
	_build_ui()
	# Hide instead of free: `main.open_blueprint_editor()` reuses this instance,
	# which is what keeps the selection and scroll position across a close.
	close_requested.connect(_on_close_requested)
	# A click on the main window never reaches this viewport, so the armed row
	# has to be dropped when the window loses focus.
	focus_exited.connect(_on_window_focus_exited)
	Global.theme_update.connect(_on_theme_update)
	Global.blueprints_changed.connect(_on_blueprints_changed)
	Global.blueprint_logged.connect(_on_blueprint_logged)
	Global.load_model.connect(_on_model_changed)
	Global.new_file.connect(_on_model_changed)
	# Dropdown items are built with tr(), which freezes the text, so a language
	# change has to rebuild the panels rather than repaint them.
	LanguageManager.language_changed.connect(_on_language_changed)
	_refresh_all()


## Capture follows the hotkey settings control (`CustomHotkeyMapButton._input`)
## step by step: every event is swallowed while a row is armed, modifier bits
## ride inside the events of the keys pressed with them, and a chord commits
## once all of its members are released. Escape is *not* a cancel here -- it is
## a perfectly valid key, and treating it as "undo" made it unbindable.
func _input(p_event: InputEvent) -> void:
	if _capture_button == null or _session == null:
		set_process_input(false)
		return
	# A Window is not a CanvasItem: `is_visible_in_tree()` does not exist here.
	if not visible:
		_cancel_capture()
		return
	if p_event is InputEventMouseMotion:
		return

	# Sticks have no storable release edge; leaving the deadzone only marks the
	# member released.
	if p_event is InputEventJoypadMotion:
		get_viewport().set_input_as_handled()
		if GlobInput.is_joy_pushed(p_event):
			_session.press(GlobInput.normalize_joy_event(p_event))
			_preview_capture()
		else:
			_session.release_axis((p_event as InputEventJoypadMotion).axis)
			_try_commit_capture()
		return

	if p_event is InputEventMouseButton:
		var click := p_event as InputEventMouseButton
		# Only a click that lands on the armed button binds; a stray click on
		# the rest of the window must not turn into a mouse binding.
		if click.pressed and not _capture_button.get_global_rect().has_point(click.position):
			return
		get_viewport().set_input_as_handled()
		if click.pressed:
			_session.press(click)
			_preview_capture()
		elif not _session.is_empty():
			_session.release(click)
			_try_commit_capture()
		return

	if p_event is InputEventKey:
		var key := p_event as InputEventKey
		# Auto-repeat is not a new press: it must not reorder the chord members.
		if key.echo:
			return
		get_viewport().set_input_as_handled()
		if key.pressed:
			_session.press(key)
			_preview_capture()
			return
		if _session.is_empty():
			# A key already held when the wait started: bind it on its own.
			_apply_binding(key, [])
			return
		_session.release(key)
		_try_commit_capture()
		return

	if p_event is InputEventJoypadButton:
		get_viewport().set_input_as_handled()
		if (p_event as InputEventJoypadButton).pressed:
			_session.press(p_event)
			_preview_capture()
		else:
			_session.release(p_event)
			_try_commit_capture()


func _preview_capture() -> void:
	if _capture_button != null and is_instance_valid(_capture_button) and _session != null:
		var preview := _session.preview_text()
		_capture_button.text = preview if not preview.is_empty() else "..."


func _try_commit_capture() -> void:
	if _session == null:
		return
	if not _session.is_ready():
		_preview_capture()
		return
	var taken := _session.take()
	_session.clear()
	if taken.is_empty():
		_cancel_capture()
		return
	_apply_binding(taken["primary"], taken["members"])


## Writes the binding and disarms in one step, so a row can never be left armed
## after it already holds a value.
func _apply_binding(p_event: InputEvent, p_members: Array) -> void:
	var row := _capture_row
	var button := _capture_button
	_capture_row = {}
	_capture_button = null
	set_process_input(false)
	row["event"] = p_event
	row["chord"] = p_members
	if button != null and is_instance_valid(button):
		button.set_pressed_no_signal(false)
		button.text = _binding_text(row)
	_commit()


func _cancel_capture() -> void:
	var row := _capture_row
	var button := _capture_button
	_capture_row = {}
	_capture_button = null
	if _session != null:
		_session.clear()
	set_process_input(false)
	if button != null and is_instance_valid(button):
		button.set_pressed_no_signal(false)
		button.text = _binding_text(row)


func _binding_text(p_row: Dictionary) -> String:
	var existing = p_row.get("event", null)
	if not (existing is InputEvent):
		return "—"
	var members = p_row.get("chord", [])
	return InputDisplayName.text(existing, members if members is Array else [])


func _on_close_requested() -> void:
	hide()
	# main runs the rules only because this window is open; closing it hands the
	# saved switch back the decision.
	_cancel_capture()
	if Global.main != null and Global.main.has_method("_end_blueprint_preview"):
		Global.main._end_blueprint_preview()


func _on_window_focus_exited() -> void:
	_cancel_capture()


func _on_theme_update(p_theme: Theme) -> void:
	theme = p_theme
	# Group boxes carry a stylebox derived from the old theme, so the panels have
	# to be rebuilt; a plain repaint would leave them tinted for the wrong theme.
	_refresh_all()


func _on_language_changed(_locale: String) -> void:
	title = tr("TR_BP_UI_TITLE")
	_fill_templates()
	_refresh_all()


func _on_model_changed() -> void:
	_selected = -1
	_refresh_all()


func _on_blueprints_changed() -> void:
	if _self_emitting:
		return
	# Someone else changed the rule set (the master switch, a load): rebuild.
	_refresh_all()


# --- data access ----------------------------------------------------------

func _book() -> Dictionary:
	var data = Global.settings_dict.get("blueprints", {})
	if data is Dictionary:
		return data
	var fresh := BlueprintData.default_blueprints()
	Global.settings_dict["blueprints"] = fresh
	return fresh


func _rules() -> Array:
	var list = _book().get("rules", [])
	return list if list is Array else []


## Any change goes through here: mutate, announce, redraw.
##
## `p_rebuild` is false for parameter edits. Rebuilding the rows on every spin
## step would replace the widget under the user's mouse and kill the drag.
##
## The rebuild itself is deferred by one message loop: a `focus_exited` handler
## runs in the middle of the click that stole focus, so freeing the rows there
## destroys the button before its release arrives and the click is lost --
## which is why "click a button right after typing" needed two clicks.
func _commit(p_rebuild: bool = false) -> void:
	_self_emitting = true
	Global.blueprints_changed.emit()
	_self_emitting = false
	_refresh_list()
	# New and Duplicate move the selection without emitting `item_selected`, so
	# the hint and the editor panel have to follow here -- otherwise a rule
	# created from an empty list stays invisible with its fields still hidden.
	var has_selection := _selected >= 0 and _selected < _rules().size()
	_empty_hint.visible = _rules().is_empty()
	_set_editor_visible(has_selection)
	if not has_selection:
		_clear_sections()
		_refresh_variables()
		return
	if p_rebuild:
		_queue_rebuild()


func _queue_rebuild() -> void:
	if _rebuild_queued:
		return
	_rebuild_queued = true
	_run_queued_rebuild.call_deferred()


func _run_queued_rebuild() -> void:
	_rebuild_queued = false
	if not is_inside_tree() or _selected_rule().is_empty():
		return
	# Reload the head as well: the fields would otherwise keep the previous
	# rule's values and show something that is not what is being edited.
	_refresh_variables()
	_load_rule_into_editor()


func _selected_rule() -> Dictionary:
	var rules := _rules()
	if _selected < 0 or _selected >= rules.size():
		return {}
	var rule = rules[_selected]
	return rule if rule is Dictionary else {}


# --- ui construction ------------------------------------------------------

func _build_ui() -> void:
	var margin := MarginContainer.new()
	margin.set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)
	margin.add_theme_constant_override("margin_left", 8)
	margin.add_theme_constant_override("margin_right", 8)
	margin.add_theme_constant_override("margin_top", 8)
	margin.add_theme_constant_override("margin_bottom", 8)
	add_child(margin)

	var root := VBoxContainer.new()
	root.add_theme_constant_override("separation", 6)
	margin.add_child(root)

	var split := HSplitContainer.new()
	split.size_flags_vertical = Control.SIZE_EXPAND_FILL
	split.split_offset = LIST_WIDTH
	root.add_child(split)

	split.add_child(_build_left_panel())
	split.add_child(_build_editor_panel())

	var log_panel := PanelContainer.new()
	log_panel.custom_minimum_size = Vector2(0, LOG_HEIGHT)
	root.add_child(log_panel)

	var log_box := VBoxContainer.new()
	log_box.add_theme_constant_override("separation", 2)
	log_panel.add_child(log_box)

	var log_bar := HBoxContainer.new()
	log_box.add_child(log_bar)

	var log_title := Label.new()
	log_title.text = "TR_BP_UI_LOG"
	log_bar.add_child(log_title)

	# Filter by result and by text: a busy rule set writes a line per frame and
	# the interesting row is the one that was denied, not the twenty that ran.
	_log_filter_edit = LineEdit.new()
	_log_filter_edit.custom_minimum_size = Vector2(150, 0)
	_log_filter_edit.placeholder_text = "TR_BP_UI_LOG_FILTER"
	_log_filter_edit.clear_button_enabled = true
	_log_filter_edit.text_changed.connect(_on_log_filter_changed)
	log_bar.add_child(_log_filter_edit)

	_log_filter_result = OptionButton.new()
	_log_filter_result.custom_minimum_size = Vector2(96, 0)
	for i in LOG_FILTER_RESULTS.size():
		_log_filter_result.add_item(tr(str(LOG_FILTER_LABELS[i])), i)
		_log_filter_result.set_item_metadata(i, str(LOG_FILTER_RESULTS[i]))
	_log_filter_result.select(0)
	_log_filter_result.item_selected.connect(_on_log_filter_result_changed)
	log_bar.add_child(_log_filter_result)

	var clear := _make_button("TR_BP_UI_LOG_CLEAR", _on_clear_log)
	clear.tooltip_text = "TR_BP_UI_LOG_CLEAR_TIP"
	log_bar.add_child(clear)

	var log_spacer := Control.new()
	log_spacer.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	log_bar.add_child(log_spacer)

	_console_check = CheckBox.new()
	_console_check.text = "TR_BP_UI_CONSOLE"
	_console_check.tooltip_text = "TR_BP_UI_CONSOLE_TOOLTIP"
	# Seeded from the session-detected default; the user can still override it.
	_console_check.set_pressed_no_signal(Global.blueprint_console_mirror)
	_console_check.toggled.connect(_on_console_mirror_toggled)
	log_bar.add_child(_console_check)

	_log_view = RichTextLabel.new()
	_log_view.scroll_following = true
	_log_view.selection_enabled = true
	# `push_color` only adds a [color] tag, and tags are ignored unless BBCode is
	# on; `add_text` is still verbatim, so rule text cannot inject markup.
	_log_view.bbcode_enabled = true
	# Without this the label keeps its minimum height (zero) inside the panel's
	# VBox, so rows were appended and never drawn.
	_log_view.size_flags_vertical = Control.SIZE_EXPAND_FILL
	log_box.add_child(_log_view)


func _build_left_panel() -> Control:
	var box := VBoxContainer.new()
	box.add_theme_constant_override("separation", 4)

	var bar := HBoxContainer.new()
	box.add_child(bar)
	bar.add_child(_make_button("TR_BP_UI_NEW", _on_new_pressed))
	bar.add_child(_make_button("TR_BP_UI_DUPLICATE", _on_duplicate_pressed))
	bar.add_child(_make_button("TR_BP_UI_DELETE", _on_delete_pressed))

	# The button says what it does ("new from preset"), so no separate caption:
	# a caption above it read as a section title and still left the control
	# looking like plain text.
	# A MenuButton, not an OptionButton: the templates are one-shot actions, and
	# an OptionButton draws the chosen entry with a radio dot as if the dropdown
	# were a setting that stays on.
	_template_menu = MenuButton.new()
	_template_menu.text = "TR_BP_UI_TEMPLATE"
	_template_menu.tooltip_text = "TR_BP_UI_TEMPLATE_TIP"
	_template_menu.flat = false
	# The theme styles `Button` but has no MenuButton entry, which left this one
	# as bare text -- it did not read as something clickable at all.
	for state in ["normal", "hover", "pressed", "focus", "disabled"]:
		var style := get_theme_stylebox(state, "Button")
		if style != null:
			_template_menu.add_theme_stylebox_override(state, style)
	for color in ["font_color", "font_hover_color", "font_pressed_color", "font_focus_color"]:
		_template_menu.add_theme_color_override(color, get_theme_color(color, "Button"))
	_template_menu.get_popup().id_pressed.connect(_on_template_chosen)
	box.add_child(_template_menu)
	_fill_templates()

	_list = ItemList.new()
	_list.size_flags_vertical = Control.SIZE_EXPAND_FILL
	_list.item_selected.connect(_on_rule_selected)
	box.add_child(_list)
	return box


## Popup items are built with tr(), which freezes the text, so a language change
## has to refill them instead of repainting.
func _fill_templates() -> void:
	if _template_menu == null:
		return
	var popup := _template_menu.get_popup()
	popup.clear()
	var specs := BlueprintData.templates()
	for i in specs.size():
		popup.add_item(tr(str((specs[i] as Dictionary)["label"])), i)


func _build_editor_panel() -> Control:
	var box := VBoxContainer.new()
	box.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	box.add_theme_constant_override("separation", 6)

	var head := HBoxContainer.new()
	box.add_child(head)

	_enabled_check = CheckBox.new()
	_enabled_check.text = "TR_BP_UI_ENABLED"
	_enabled_check.toggled.connect(_on_enabled_toggled)
	head.add_child(_enabled_check)

	_name_edit = LineEdit.new()
	_name_edit.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	_name_edit.placeholder_text = "TR_BP_UI_RULE"
	_name_edit.text_submitted.connect(_on_name_submitted)
	_name_edit.focus_exited.connect(_commit_name)
	head.add_child(_name_edit)

	head.add_child(_make_button("TR_BP_UI_TEST", _on_test_pressed))

	_meta_row = _build_meta_row()
	box.add_child(_meta_row)

	var scroll := ScrollContainer.new()
	scroll.size_flags_vertical = Control.SIZE_EXPAND_FILL
	box.add_child(scroll)

	var inner := VBoxContainer.new()
	inner.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	scroll.add_child(inner)

	_empty_hint = Label.new()
	_empty_hint.text = "TR_BP_UI_NO_RULES"
	_empty_hint.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	inner.add_child(_empty_hint)

	# Above the four sections on purpose: the variables are what those sections
	# refer to, and `var_is_true` is unusable without a declared boolean.
	_vars_box = VBoxContainer.new()
	_vars_box.add_theme_constant_override("separation", 2)
	_vars_box.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	inner.add_child(_vars_box)

	_sections = VBoxContainer.new()
	_sections.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	_sections.add_theme_constant_override("separation", 10)
	inner.add_child(_sections)
	return box


## How often the rule may run, and how long it stays quiet afterwards. Both are
## rule fields with no UI before, which is why a rule could look dead: the
## default used to be the edge-triggered mode.
func _build_meta_row() -> HBoxContainer:
	var row := HBoxContainer.new()
	row.add_theme_constant_override("separation", 6)

	var run_label := Label.new()
	run_label.text = "TR_BP_UI_RUN_MODE"
	row.add_child(run_label)

	_run_mode_picker = OptionButton.new()
	_run_mode_picker.custom_minimum_size = Vector2(150, 0)
	_run_mode_picker.item_selected.connect(_on_run_mode_selected)
	row.add_child(_run_mode_picker)

	var cooldown_label := Label.new()
	cooldown_label.text = "TR_BP_UI_COOLDOWN"
	row.add_child(cooldown_label)

	_cooldown_spin = SpinBox.new()
	_cooldown_spin.min_value = 0
	_cooldown_spin.max_value = 10000
	_cooldown_spin.step = 50
	_cooldown_spin.allow_greater = false
	_cooldown_spin.suffix = "ms"
	_cooldown_spin.value_changed.connect(_on_cooldown_changed)
	row.add_child(_cooldown_spin)
	return row


## Items are rebuilt on every load so a language switch does not leave them
## frozen in the old locale; neither `add_item` nor `select` emits
## `item_selected`, so filling them cannot write back.
func _fill_run_mode(p_value: String) -> void:
	if _run_mode_picker == null:
		return
	_run_mode_picker.clear()
	var chosen := 0
	for i in RUN_MODES.size():
		_run_mode_picker.add_item(tr(str(RUN_MODE_LABELS[i])))
		_run_mode_picker.set_item_metadata(i, str(RUN_MODES[i]))
		if str(RUN_MODES[i]) == p_value:
			chosen = i
	_run_mode_picker.select(chosen)


func _on_run_mode_selected(p_index: int) -> void:
	var rule := _selected_rule()
	if rule.is_empty():
		return
	rule["run_mode"] = str(_run_mode_picker.get_item_metadata(p_index))
	_commit()


func _on_cooldown_changed(p_value: float) -> void:
	var rule := _selected_rule()
	if rule.is_empty():
		return
	rule["cooldown_ms"] = int(p_value)
	_commit()


func _make_button(p_key: String, p_callback: Callable) -> Button:
	var button := Button.new()
	button.text = p_key
	button.pressed.connect(p_callback)
	return button


# --- list ----------------------------------------------------------------

func _refresh_list() -> void:
	if _list == null:
		return

	_list.clear()
	var rules := _rules()
	for i in rules.size():
		var rule: Dictionary = rules[i]
		_list.add_item(_display_name(rule, i))
		if not bool(rule.get("enabled", true)):
			_list.set_item_custom_fg_color(i, Color(0.6, 0.6, 0.6))
	if _selected >= 0 and _selected < _list.item_count:
		_list.select(_selected)


func _display_name(p_rule: Dictionary, p_index: int) -> String:
	var rule_name := str(p_rule.get("name", ""))
	if not rule_name.is_empty():
		return rule_name
	# The default name is never written into the save; it is computed here.
	return "%s %d" % [tr("TR_BP_UI_RULE"), p_index + 1]


# --- variables ------------------------------------------------------------

func _variables() -> Array:
	var list = _book().get("variables", [])
	return list if list is Array else []


func _first_variable_name() -> String:
	for entry in _variables():
		var name := str((entry as Dictionary).get("name", ""))
		if not name.is_empty():
			return name
	return ""


## One row per declaration: name, type, scope, initial value. Rows are built
## from the data every time, so a rename or a type change cannot leave a widget
## showing the previous value.
##
## The list is split in two: a model-scoped variable is shared by every rule,
## while a rule-scoped one belongs to the rule it was declared on and must not
## follow the user to the next rule. Each half folds, because a model with a
## dozen variables would otherwise push the four sections off screen.
func _refresh_variables() -> void:
	if _vars_box == null:
		return
	# Everything the panel draws comes from these three inputs. Rebuilding only
	# on a real change keeps the rows (and their focus) alive while the user
	# edits something else, which is most of what `_commit()` is called for.
	var signature := _vars_state()
	if signature == _vars_signature and _vars_box.get_child_count() > 0:
		return
	_vars_signature = signature
	for child in _vars_box.get_children():
		_vars_box.remove_child(child)
		child.queue_free()

	var vars := _variables()
	var header := HBoxContainer.new()
	header.add_theme_constant_override("separation", 6)
	var title := Label.new()
	title.text = tr("TR_BP_VAR_TITLE") % vars.size()
	title.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	header.add_child(title)
	var add := Button.new()
	add.text = "TR_BP_VAR_ADD"
	add.pressed.connect(_on_add_variable)
	header.add_child(add)
	_vars_box.add_child(header)

	if vars.is_empty():
		var hint := Label.new()
		hint.text = "TR_BP_VAR_EMPTY"
		hint.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
		_vars_box.add_child(hint)
		return

	var groups := _variable_groups(vars)
	_add_var_group("model", tr("TR_BP_VAR_GROUP_ALL") % (groups["model"] as Array).size(),
		groups["model"], "TR_BP_VAR_GROUP_ALL_EMPTY")
	if _selected_rule().is_empty():
		var no_rule := Label.new()
		no_rule.text = "TR_BP_VAR_GROUP_RULE_NO_RULE"
		no_rule.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
		_vars_box.add_child(no_rule)
	else:
		_add_var_group("rule", tr("TR_BP_VAR_GROUP_RULE") % (groups["rule"] as Array).size(),
			groups["rule"], "TR_BP_VAR_GROUP_RULE_EMPTY")


## Signature of what the variable panel shows: locale (every caption is a
## translation key), the selected rule, the declarations it may see, and the
## fold state. Cheap enough to build on every commit; the rows are not.
func _vars_state() -> String:
	var groups := _variable_groups(_variables())
	var folds := ""
	for key in _var_folds:
		folds += "%s=%s;" % [key, _var_folds[key]]
	return "%s|%s|%s|%s|%s" % [TranslationServer.get_locale(),
		str(_selected_rule().get("id", "")), str(groups["model"]), str(groups["rule"]),
		folds]


## Splits the declarations by what the selected rule may actually see: a
## rule-scoped variable belongs to the rule it was declared on and nowhere else.
func _variable_groups(p_vars: Array) -> Dictionary:
	var rule_id := str(_selected_rule().get("id", ""))
	var model: Array = []
	var own: Array = []
	for entry in p_vars:
		if not (entry is Dictionary):
			continue
		if str(entry.get("scope", "model")) != "rule":
			model.append(entry)
			continue
		if str(entry.get("owner", "")) == rule_id:
			own.append(entry)
	return {"model": model, "rule": own}


func _add_var_group(p_key: String, p_title: String, p_rows: Array, p_empty_key: String) -> void:
	var head := Button.new()
	head.toggle_mode = true
	head.flat = true
	head.alignment = HORIZONTAL_ALIGNMENT_LEFT
	head.set_meta("title", p_title)
	var open := not bool(_var_folds.get(p_key, false))
	head.set_pressed_no_signal(open)
	head.text = ("▾ " if open else "▸ ") + p_title

	var body := VBoxContainer.new()
	body.add_theme_constant_override("separation", 2)
	body.visible = open
	if p_rows.is_empty():
		var empty := Label.new()
		empty.text = p_empty_key
		empty.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
		body.add_child(empty)
	for entry in p_rows:
		body.add_child(_variable_row(entry))

	head.toggled.connect(_on_var_group_toggled.bind(p_key, head, body))
	_vars_box.add_child(head)
	_vars_box.add_child(body)


func _on_var_group_toggled(p_open: bool, p_key: String, p_head: Button, p_body: VBoxContainer) -> void:
	# Remember "collapsed", since that is what survives a rebuild: the panel is
	# rebuilt on every commit and an expanded group would otherwise reopen.
	_var_folds[p_key] = not p_open
	p_body.visible = p_open
	p_head.text = ("▾ " if p_open else "▸ ") + str(p_head.get_meta("title", ""))


func _variable_row(p_var: Dictionary) -> Control:
	var line := HBoxContainer.new()
	line.add_theme_constant_override("separation", 4)

	var name_edit := LineEdit.new()
	name_edit.custom_minimum_size = Vector2(110, 0)
	name_edit.text = str(p_var.get("name", ""))
	name_edit.tooltip_text = "TR_BP_VAR_NAME_TIP"
	name_edit.focus_exited.connect(_on_var_renamed.bind(p_var, name_edit))
	name_edit.text_submitted.connect(_on_var_renamed_submitted.bind(p_var, name_edit))
	line.add_child(name_edit)

	var type_picker := OptionButton.new()
	type_picker.custom_minimum_size = Vector2(86, 0)
	for i in BlueprintData.VAR_TYPES.size():
		var type := str(BlueprintData.VAR_TYPES[i])
		type_picker.add_item(tr(str(VAR_TYPE_LABELS[i])))
		type_picker.set_item_metadata(i, type)
		if type == str(p_var.get("type", "number")):
			type_picker.select(i)
	type_picker.item_selected.connect(_on_var_type.bind(type_picker, p_var))
	line.add_child(type_picker)

	var scope_picker := OptionButton.new()
	scope_picker.custom_minimum_size = Vector2(96, 0)
	for i in BlueprintData.VAR_SCOPES.size():
		var scope := str(BlueprintData.VAR_SCOPES[i])
		scope_picker.add_item(tr(str(VAR_SCOPE_LABELS[i])))
		scope_picker.set_item_metadata(i, scope)
		if scope == str(p_var.get("scope", "model")):
			scope_picker.select(i)
	scope_picker.item_selected.connect(_on_var_scope.bind(scope_picker, p_var))
	line.add_child(scope_picker)

	line.add_child(_var_default_editor(p_var))

	var remove := Button.new()
	remove.text = "×"
	remove.tooltip_text = "TR_BP_VAR_REMOVE"
	remove.pressed.connect(_on_var_remove.bind(p_var))
	line.add_child(remove)
	return line


## A boolean default is a choice between two values, not a text field: typing
## "yes" into a LineEdit would end up as a string and `var_is_true` would still
## never pass.
func _var_default_editor(p_var: Dictionary) -> Control:
	if str(p_var.get("type", "number")) == "bool":
		var picker := OptionButton.new()
		picker.custom_minimum_size = Vector2(72, 0)
		picker.add_item(tr("TR_BP_LIT_TRUE"))
		picker.set_item_metadata(0, true)
		picker.add_item(tr("TR_BP_LIT_FALSE"))
		picker.set_item_metadata(1, false)
		picker.select(0 if bool(p_var.get("default", false)) else 1)
		picker.item_selected.connect(_on_var_default_bool.bind(picker, p_var))
		return picker

	var edit := LineEdit.new()
	edit.custom_minimum_size = Vector2(90, 0)
	edit.text = str(p_var.get("default", ""))
	edit.tooltip_text = "TR_BP_VAR_DEFAULT"
	edit.focus_exited.connect(_on_var_default_text.bind(p_var, edit))
	edit.text_submitted.connect(_on_var_default_submitted.bind(p_var, edit))
	return edit


func _on_add_variable() -> void:
	var vars := _variables()
	var n := vars.size() + 1
	while BlueprintData.variable_index(vars, tr("TR_BP_VAR_NEW_NAME") % n) >= 0:
		n += 1
	BlueprintData.ensure_variable(vars, tr("TR_BP_VAR_NEW_NAME") % n, "number", 0)
	_commit(true)


func _on_var_renamed(p_var: Dictionary, p_edit: LineEdit) -> void:
	var old := str(p_var.get("name", ""))
	if p_edit.text == old:
		return
	# A rename also rewrites every reference, so nothing keeps pointing at a
	# name that no longer exists. A duplicate or empty name is refused.
	if not BlueprintData.rename_variable(_book(), old, p_edit.text):
		p_edit.text = old
		return
	_commit(true)


func _on_var_renamed_submitted(_p_text: String, p_var: Dictionary, p_edit: LineEdit) -> void:
	_on_var_renamed(p_var, p_edit)
	p_edit.release_focus()


func _on_var_type(p_index: int, p_picker: OptionButton, p_var: Dictionary) -> void:
	var type := str(p_picker.get_item_metadata(p_index))
	p_var["type"] = type
	# The old default belongs to the old type; "0" is not a boolean.
	p_var["default"] = BlueprintData.coerce_for_type(p_var.get("default", null), type)
	_commit(true)


func _on_var_scope(p_index: int, p_picker: OptionButton, p_var: Dictionary) -> void:
	var scope := str(p_picker.get_item_metadata(p_index))
	p_var["scope"] = scope
	# A rule-scoped declaration is owned by the rule it was switched on, so the
	# next rule does not list it (that was the complaint). Switching back to a
	# shared variable drops the owner again.
	var rule_id := str(_selected_rule().get("id", ""))
	if scope == "rule" and not rule_id.is_empty():
		p_var["owner"] = rule_id
	else:
		p_var.erase("owner")
	_commit(true)


func _on_var_default_text(p_var: Dictionary, p_edit: LineEdit) -> void:
	p_var["default"] = BlueprintData.coerce_for_type(p_edit.text, str(p_var.get("type", "number")))
	_commit()


func _on_var_default_submitted(_p_text: String, p_var: Dictionary, p_edit: LineEdit) -> void:
	_on_var_default_text(p_var, p_edit)
	p_edit.release_focus()


func _on_var_default_bool(p_index: int, p_picker: OptionButton, p_var: Dictionary) -> void:
	p_var["default"] = bool(p_picker.get_item_metadata(p_index))
	_commit()


func _on_var_remove(p_var: Dictionary) -> void:
	var vars := _variables()
	var index := BlueprintData.variable_index(vars, str(p_var.get("name", "")))
	if index < 0:
		return
	vars.remove_at(index)
	_commit(true)


## Dropdown of every name this rule can see: the shared ones plus its own local
## ones. Another rule's local variable is not offered -- picking it would write a
## reference the runtime can never resolve.
func _variable_picker(p_row: Dictionary, p_key: String) -> Control:
	var picker := OptionButton.new()
	picker.custom_minimum_size = Vector2(150, 0)
	var current := str(p_row.get(p_key, ""))
	var groups := _variable_groups(_variables())
	var visible: Array = groups["model"] + groups["rule"]
	var chosen := -1
	for entry in visible:
		var name := str((entry as Dictionary).get("name", ""))
		if name.is_empty():
			continue
		picker.add_item(name)
		picker.set_item_metadata(picker.item_count - 1, name)
		if name == current:
			chosen = picker.item_count - 1
	if current != "" and chosen < 0:
		picker.add_item("%s (%s)" % [current, tr("TR_BP_VAR_UNDECLARED")])
		picker.set_item_metadata(picker.item_count - 1, current)
		chosen = picker.item_count - 1
	if current == "":
		# Nothing chosen yet: a leading blank entry keeps the widget from
		# silently showing the first variable as if it had been picked.
		picker.add_item(tr("TR_BP_VAR_NONE"))
		picker.set_item_metadata(picker.item_count - 1, "")
		chosen = picker.item_count - 1
	if chosen >= 0:
		picker.select(chosen)
	picker.item_selected.connect(_on_variable_selected.bind(picker, p_row, p_key))
	return picker


func _on_variable_selected(p_index: int, p_picker: OptionButton, p_row: Dictionary, p_key: String) -> void:
	p_row[p_key] = str(p_picker.get_item_metadata(p_index))
	_commit()


func _refresh_all() -> void:
	_refresh_list()
	var has_selection := _selected >= 0 and _selected < _rules().size()
	_empty_hint.visible = _rules().is_empty()
	_set_editor_visible(has_selection)
	_refresh_variables()
	if has_selection:
		_load_rule_into_editor()
	else:
		_clear_sections()
	# Repaint the history too: opening the window (or rebuilding after a master
	# switch toggle) must not leave rows from the previous engine on screen.
	_refresh_log()


func _set_editor_visible(p_visible: bool) -> void:
	_enabled_check.visible = p_visible
	_name_edit.visible = p_visible
	_meta_row.visible = p_visible
	_vars_box.visible = p_visible
	_sections.visible = p_visible


func _clear_sections() -> void:
	for child in _sections.get_children():
		child.queue_free()


# --- selection -----------------------------------------------------------

func _on_rule_selected(p_index: int) -> void:
	_selected = p_index
	var rule := _selected_rule()
	if rule.is_empty():
		_set_editor_visible(false)
		_clear_sections()
		return
	_set_editor_visible(true)
	# The variable panel is per-rule now (a rule-scoped declaration belongs to
	# one rule), so the list has to follow the selection, not just commits.
	_refresh_variables()
	_load_rule_into_editor()


func _load_rule_into_editor() -> void:
	var rule := _selected_rule()
	if rule.is_empty():
		return
	# set_pressed_no_signal: filling the widgets must not write back.
	_enabled_check.set_pressed_no_signal(bool(rule.get("enabled", true)))
	_name_edit.text = str(rule.get("name", ""))
	_fill_run_mode(str(rule.get("run_mode", "always")))
	# `value = x` emits value_changed and would write back mid-load.
	_cooldown_spin.set_value_no_signal(float(rule.get("cooldown_ms", BlueprintData.DEFAULT_COOLDOWN_MS)))
	_rebuild_sections()
	_refresh_log()


# --- rule list operations -------------------------------------------------

## A template may bring several rules and its own variables; both are added,
## never merged into an existing rule, so the user can see what it produced.
func _on_template_chosen(p_index: int) -> void:
	var specs := BlueprintData.templates()
	if p_index < 0 or p_index >= specs.size():
		return
	var spec: Dictionary = specs[p_index]
	var rules := _rules()

	var first_new := rules.size()
	for body in spec.get("rules", []):
		if not (body is Dictionary):
			continue
		var rule := BlueprintData.new_rule(BlueprintData.next_rule_id(rules))
		for key in (body as Dictionary):
			rule[key] = (body as Dictionary)[key]
		rules.append(rule)

	var known := _variable_names()
	for entry in spec.get("variables", []):
		if entry is Dictionary and not known.has(str((entry as Dictionary)["name"])):
			var list = _book().get("variables", [])
			if list is Array:
				(list as Array).append((entry as Dictionary).duplicate(true))

	if rules.size() > first_new:
		_selected = first_new
	_commit(true)


func _variable_names() -> Array:
	var names: Array = []
	var list = _book().get("variables", [])
	if list is Array:
		for entry in list:
			if entry is Dictionary:
				names.append(str((entry as Dictionary).get("name", "")))
	return names


func _on_new_pressed() -> void:
	var rules := _rules()
	var rule := BlueprintData.new_rule(BlueprintData.next_rule_id(rules))
	# A rule with no trigger can only be run from the Test button; every real
	# rule starts from an input binding, which is what the templates do too.
	rule["triggers"] = [BlueprintRegistry.make_row("input")]
	rules.append(rule)
	_selected = rules.size() - 1
	_commit(true)


func _on_duplicate_pressed() -> void:
	var rule := _selected_rule()
	if rule.is_empty():
		return
	var rules := _rules()
	var copy: Dictionary = rule.duplicate(true)
	copy["id"] = BlueprintData.next_rule_id(rules)
	# The suffix is baked into the saved name: the two rules must be told apart
	# in the list, and the user can rename either of them later.
	copy["name"] = "%s %s" % [_display_name(rule, _selected), tr("TR_BP_UI_COPY_SUFFIX")]
	rules.insert(_selected + 1, copy)
	_selected += 1
	_commit(true)


func _on_delete_pressed() -> void:
	var rule := _selected_rule()
	if rule.is_empty():
		return
	var rules := _rules()
	var removed_id := str(rule.get("id", ""))
	rules.remove_at(_selected)
	BlueprintData.drop_rule_variables(_book(), removed_id)
	# The engine keys its state by id; dropping the rule here and announcing it
	# is what makes it rebuild those tables (see BlueprintData.remove_rule).
	_selected = clampi(_selected, -1, rules.size() - 1)
	_commit(true)


func _on_enabled_toggled(p_toggled: bool) -> void:
	var rule := _selected_rule()
	if rule.is_empty():
		return
	rule["enabled"] = p_toggled
	_commit()


func _on_name_submitted(_text: String) -> void:
	_commit_name()
	# Enter means "done": leaving the field focused keeps it highlighted and the
	# next click then only clears the selection instead of pressing a button.
	_name_edit.release_focus()


func _commit_name() -> void:
	var rule := _selected_rule()
	if rule.is_empty():
		return
	var typed := _name_edit.text.strip_edges()
	if str(rule.get("name", "")) == typed:
		return
	# Empty means "use the default name", so the default is never saved.
	rule["name"] = typed
	_commit()


# --- sections ------------------------------------------------------------

func _rebuild_sections() -> void:
	_clear_sections()
	var rule := _selected_rule()
	if rule.is_empty():
		return

	_add_section("TR_BP_UI_WHEN", "TR_BP_UI_WHEN_TIP", "triggers", rule, "trigger")
	_add_condition_section(rule)
	_add_section("TR_BP_UI_ACTIONS", "TR_BP_UI_ACTIONS_TIP", "actions", rule, "action")
	_add_section("TR_BP_UI_ELSE_ACTIONS", "TR_BP_UI_ELSE_TIP", "else_actions", rule, "action")


## Section title, the scope hint behind the marker, and the add control. The
## sections read like a sentence ("when ... and ... then"), which is exactly
## where the logic gets misread, so each one says what its list means.
func _add_section(p_title_key: String, p_tip_key: String, p_field: String,
		p_rule: Dictionary, p_kind: String) -> void:
	var header := _make_section_header(p_title_key, p_tip_key)
	header.add_child(_make_add_button(p_field, p_kind, []))

	var rows := VBoxContainer.new()
	rows.add_theme_constant_override("separation", 2)
	_sections.add_child(rows)

	var entries = p_rule.get(p_field, [])
	if not (entries is Array):
		return
	for i in (entries as Array).size():
		if entries[i] is Dictionary:
			rows.add_child(_make_row_control((entries[i] as Dictionary), p_field, [i], p_kind))


## Conditions differ from the other three sections: besides a plain condition
## they take groups, which is the only way to write an OR.
func _add_condition_section(p_rule: Dictionary) -> void:
	var header := _make_section_header("TR_BP_UI_CONDITIONS", "TR_BP_UI_CONDITIONS_TIP")
	header.add_child(_make_add_button("conditions", "condition", []))
	header.add_child(_make_add_group_button("conditions", []))

	var rows := VBoxContainer.new()
	rows.add_theme_constant_override("separation", 2)
	_sections.add_child(rows)

	var entries = p_rule.get("conditions", [])
	if not (entries is Array):
		return
	for i in (entries as Array).size():
		if entries[i] is Dictionary:
			rows.add_child(_make_condition_control((entries[i] as Dictionary), "conditions", [i], 0))


func _make_section_header(p_title_key: String, p_tip_key: String) -> HBoxContainer:
	var header := HBoxContainer.new()
	_sections.add_child(header)

	var title := Label.new()
	title.text = p_title_key
	header.add_child(title)

	# tooltip_text is auto-translated like any other control text, so the key
	# can be stored raw and follows a language change by itself.
	var tip := Label.new()
	tip.text = "ⓘ"
	# The tooltip panel is drawn at the cursor, and this theme gives it no inner
	# padding, so without a lead-in the first character sits under the pointer.
	# tr() here is safe: a language change rebuilds the sections.
	tip.tooltip_text = "   " + tr(p_tip_key)
	tip.mouse_filter = Control.MOUSE_FILTER_STOP
	header.add_child(tip)

	var spacer := Control.new()
	spacer.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	header.add_child(spacer)
	return header


## Dropdown that appends one row of the chosen type into the list at `p_path`.
func _make_add_button(p_field: String, p_kind: String, p_path: Array) -> OptionButton:
	var button := OptionButton.new()
	var entries := _entries_for(p_kind)
	for i in entries.size():
		var entry: Dictionary = entries[i]
		button.add_item(tr(str(entry["label"])), i)
		button.set_item_metadata(i, str(entry["type"]))
	# Adding items auto-selects the first one and takes over the caption;
	# clearing the selection and setting the text afterwards is what leaves
	# the button showing "Add" instead of an empty or type-named box.
	button.selected = -1
	button.text = "TR_BP_UI_ADD"
	button.item_selected.connect(_on_add_row.bind(button, p_field, p_path))
	return button


## OR has to be asked for explicitly: the top-level list is an implicit AND, so
## a group is the only place "any of" exists. Two items, two click targets,
## no mode switch to forget about.
func _make_add_group_button(p_field: String, p_path: Array) -> MenuButton:
	var button := MenuButton.new()
	button.text = "TR_BP_UI_ADD_GROUP"
	var popup := button.get_popup()
	popup.add_item(tr("TR_BP_COND_AND"), 0)
	popup.set_item_metadata(0, "and")
	popup.add_item(tr("TR_BP_COND_OR"), 1)
	popup.set_item_metadata(1, "or")
	popup.id_pressed.connect(_on_add_group.bind(button, p_field, p_path))
	return button


func _on_add_group(p_id: int, p_menu: MenuButton, p_field: String, p_path: Array) -> void:
	var target = _container(p_field, p_path)
	if not (target is Array):
		return
	var popup := p_menu.get_popup()
	var list: Array = target
	list.append(BlueprintRegistry.make_row(str(popup.get_item_metadata(p_id))))
	_commit(true)


func _on_add_row(p_index: int, p_button: OptionButton, p_field: String, p_path: Array) -> void:
	var target = _container(p_field, p_path)
	if not (target is Array):
		return
	var list: Array = target
	list.append(BlueprintRegistry.make_row(str(p_button.get_item_metadata(p_index))))
	_commit(true)


func _entries_for(p_kind: String) -> Array:
	if p_kind == "trigger":
		return BlueprintRegistry.trigger_types()
	if p_kind == "condition":
		return BlueprintRegistry.condition_types()
	return BlueprintRegistry.action_types()


## Rows are addressed by the index path down the nested lists, so one control
## builder serves the flat sections and every group level.
func _make_row_control(p_row: Dictionary, p_field: String, p_path: Array, p_kind: String) -> Control:
	var line := HBoxContainer.new()
	line.add_theme_constant_override("separation", 4)

	var type_picker := OptionButton.new()
	type_picker.custom_minimum_size = Vector2(170, 0)
	var entries := _entries_for(p_kind)
	var current := str(p_row.get("type", ""))
	var matched := false
	for i in entries.size():
		var entry: Dictionary = entries[i]
		type_picker.add_item(tr(str(entry["label"])), i)
		type_picker.set_item_metadata(i, str(entry["type"]))
		if str(entry["type"]) == current:
			type_picker.select(i)
			matched = true
	if not matched and not current.is_empty():
		# A type this build no longer offers (an in-memory row from before the
		# merge). Showing it beats silently displaying the first entry, which
		# would make the row look like a different action.
		type_picker.add_item("%s (%s)" % [current, tr("TR_BP_LEGACY_TYPE")])
		type_picker.set_item_metadata(type_picker.item_count - 1, current)
		type_picker.select(type_picker.item_count - 1)
	type_picker.item_selected.connect(_on_row_type_changed.bind(type_picker, p_field, p_path))
	line.add_child(type_picker)

	for control in _make_param_controls(p_row):
		line.add_child(control)

	var remove := Button.new()
	remove.text = "×"
	remove.tooltip_text = "TR_BP_UI_REMOVE"
	remove.pressed.connect(_on_row_remove.bind(p_field, p_path))
	line.add_child(remove)
	return line


## A group node is a container, not a condition: it gets a box with its own
## relation, its own counting and its own add buttons.
func _make_condition_control(p_row: Dictionary, p_field: String, p_path: Array, p_list_depth: int) -> Control:
	var type := str(p_row.get("type", ""))
	if type == "and" or type == "or":
		return _make_group_control(p_row, p_field, p_path, p_list_depth + 1)
	return _make_row_control(p_row, p_field, p_path, "condition")


## Replacing the type resets the parameters: the old ones belong to a different
## shape and would otherwise be read by the wrong reader.
func _on_row_type_changed(p_chosen: int, p_picker: OptionButton, p_field: String, p_path: Array) -> void:
	var parent = _parent_list(p_field, p_path)
	if not (parent is Array):
		return
	var list: Array = parent
	var index := _last_index(p_path)
	if index < 0 or index >= list.size():
		return
	list[index] = BlueprintRegistry.make_row(str(p_picker.get_item_metadata(p_chosen)))
	_commit(true)


func _on_row_remove(p_field: String, p_path: Array) -> void:
	var parent = _parent_list(p_field, p_path)
	if not (parent is Array):
		return
	var list: Array = parent
	var index := _last_index(p_path)
	if index >= 0 and index < list.size():
		list.remove_at(index)
		_commit(true)


# --- condition groups -----------------------------------------------------

## Two levels of nesting: flat list (0), group (1), group in a group (2).
## SC2 allows any depth, but past two nobody can read the rule, and two already
## covers `A and (B or (C and D))`.
const GROUP_MAX_DEPTH := 2
const GROUP_INDENT := 16
## Labels for the declaration editors, in the same order as the data constants.
## `VAR_SCOPES` is ["rule", "model"], so the keys follow that order.
const VAR_TYPE_LABELS := ["TR_BP_TYPE_NUMBER", "TR_BP_TYPE_TEXT", "TR_BP_TYPE_BOOL"]
const VAR_SCOPE_LABELS := ["TR_BP_SCOPE_RULE", "TR_BP_SCOPE_MODEL"]

## Deleting a group with this many children or more asks first: below three a
## single click is cheaper than a dialog nobody reads.
const GROUP_DELETE_CONFIRM_CHILDREN := 3


## The list a path addresses: `[]` is the rule field itself, `[i]` is the
## `children` of the group at index i, `[i, j]` one level deeper.
## Returns null when the path does not exist any more (a stale callback).
func _container(p_field: String, p_path: Array):
	var list = _selected_rule().get(p_field, [])
	if not (list is Array):
		return null
	var current = list
	for step in p_path:
		var items: Array = current
		var index := int(step)
		if index < 0 or index >= items.size():
			return null
		var item = items[index]
		if not (item is Dictionary):
			return null
		var kids = (item as Dictionary).get("children", [])
		if not (kids is Array):
			return null
		current = kids
	return current


func _parent_list(p_field: String, p_path: Array):
	return _container(p_field, p_path.slice(0, p_path.size() - 1))


func _last_index(p_path: Array) -> int:
	if p_path.is_empty():
		return -1
	return int(p_path[p_path.size() - 1])


func _row_at(p_field: String, p_path: Array) -> Dictionary:
	var parent = _parent_list(p_field, p_path)
	if not (parent is Array):
		return {}
	var list: Array = parent
	var index := _last_index(p_path)
	if index < 0 or index >= list.size():
		return {}
	var item = list[index]
	return item if item is Dictionary else {}


func _make_group_control(p_group: Dictionary, p_field: String, p_path: Array, p_depth: int) -> Control:
	var frame := PanelContainer.new()
	frame.add_theme_stylebox_override("panel", _group_style(p_depth))
	var box := VBoxContainer.new()
	box.add_theme_constant_override("separation", 2)
	frame.add_child(box)

	var children: Array = []
	var raw_children = p_group.get("children", [])
	if raw_children is Array:
		children = raw_children

	var head := HBoxContainer.new()
	head.add_theme_constant_override("separation", 6)
	box.add_child(head)

	var relation := OptionButton.new()
	relation.add_item(tr("TR_BP_GROUP_AND"))
	relation.set_item_metadata(0, "and")
	relation.add_item(tr("TR_BP_GROUP_OR"))
	relation.set_item_metadata(1, "or")
	relation.select(1 if str(p_group.get("type", "and")) == "or" else 0)
	relation.item_selected.connect(_on_group_relation.bind(p_field, p_path))
	head.add_child(relation)

	# The count is the whole point of the header: it says how much this box
	# owns, which is what makes a nested group readable at a glance.
	var count := Label.new()
	count.text = tr("TR_BP_GROUP_COUNT") % children.size()
	head.add_child(count)

	var spacer := Control.new()
	spacer.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	head.add_child(spacer)

	var remove := Button.new()
	remove.text = "×"
	# F9: deleting a box takes everything in it, so the tooltip has to say so.
	remove.tooltip_text = tr("TR_BP_GROUP_DELETE") % children.size()
	remove.pressed.connect(_on_group_remove.bind(p_field, p_path))
	head.add_child(remove)

	var body := VBoxContainer.new()
	body.add_theme_constant_override("separation", 2)
	box.add_child(_indent(body))

	if children.is_empty():
		# An empty group evaluates to always-true / always-false, which looks
		# like a rule that ignores this box — say it instead of leaving a gap.
		var hint := Label.new()
		hint.text = "TR_BP_GROUP_EMPTY"
		hint.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
		hint.modulate = Color(0.65, 0.65, 0.65)
		body.add_child(hint)
	else:
		for i in children.size():
			if children[i] is Dictionary:
				body.add_child(_make_condition_control(
					(children[i] as Dictionary), p_field, p_path + [i], p_depth))

	var footer := HBoxContainer.new()
	footer.add_theme_constant_override("separation", 4)
	footer.add_child(_make_add_button(p_field, "condition", p_path))
	if p_depth < GROUP_MAX_DEPTH:
		footer.add_child(_make_add_group_button(p_field, p_path))
	box.add_child(_indent(footer))
	return frame


func _indent(p_child: Control) -> MarginContainer:
	var margin := MarginContainer.new()
	margin.add_theme_constant_override("margin_left", GROUP_INDENT)
	margin.add_child(p_child)
	return margin


## Tinted panel plus a left edge bar: at two levels of nesting, an indent alone
## is not enough to tell which box you are looking at. Colours are derived from
## the current theme panel so this works in both the light and the dark theme.
func _group_style(p_depth: int) -> StyleBoxFlat:
	var style := StyleBoxFlat.new()
	var base := get_theme_stylebox("panel", "PanelContainer")
	if base is StyleBoxFlat:
		style = (base as StyleBoxFlat).duplicate() as StyleBoxFlat

	var bg := style.bg_color
	# Push away from the background: darker on a light theme, lighter on a dark
	# one, and one extra step for the inner box so the two levels differ.
	var light_theme := bg.get_luminance() > 0.5
	var shift := 0.06 if p_depth <= 1 else 0.11
	style.bg_color = bg.darkened(shift) if light_theme else bg.lightened(shift)

	var edge := get_theme_color("font_color", "Label")
	edge.a = 0.55 if p_depth <= 1 else 0.85
	style.border_color = edge
	style.border_width_left = 3
	style.border_width_top = 1
	style.border_width_right = 1
	style.border_width_bottom = 1
	style.set_content_margin_all(6)
	style.corner_radius_top_left = 4
	style.corner_radius_bottom_left = 4
	return style


func _on_group_relation(p_index: int, p_field: String, p_path: Array) -> void:
	var group: Dictionary = _row_at(p_field, p_path)
	if group.is_empty():
		return
	group["type"] = "or" if p_index == 1 else "and"
	_commit(true)


## Deleting a group is the one destructive click in this panel that can throw
## away a lot at once, so three or more children ask first.
func _on_group_remove(p_field: String, p_path: Array) -> void:
	var group: Dictionary = _row_at(p_field, p_path)
	if group.is_empty():
		return
	var children = group.get("children", [])
	var count: int = (children as Array).size() if children is Array else 0
	if count < GROUP_DELETE_CONFIRM_CHILDREN:
		_delete_group(p_field, p_path)
		return
	_pending_group = {"field": p_field, "path": p_path.duplicate()}
	_ask_group_delete(count)


func _ask_group_delete(p_count: int) -> void:
	if _confirm == null or not is_instance_valid(_confirm):
		_confirm = ConfirmationDialog.new()
		_confirm.confirmed.connect(_on_group_delete_confirmed)
		add_child(_confirm)
	# Default button captions are engine strings; both keys already exist.
	_confirm.get_ok_button().text = "TR_DELETE"
	_confirm.get_cancel_button().text = "TR_CANCEL"
	_confirm.dialog_text = tr("TR_BP_GROUP_DELETE_TITLE") % p_count
	_confirm.popup_centered()


func _on_group_delete_confirmed() -> void:
	if _pending_group.is_empty():
		return
	var field := str(_pending_group["field"])
	var path: Array = _pending_group["path"]
	_pending_group = {}
	_delete_group(field, path)


func _delete_group(p_field: String, p_path: Array) -> void:
	var parent = _parent_list(p_field, p_path)
	if not (parent is Array):
		return
	var list: Array = parent
	var index := _last_index(p_path)
	if index >= 0 and index < list.size():
		list.remove_at(index)
		_commit(true)


# --- parameters ----------------------------------------------------------

func _make_param_controls(p_row: Dictionary) -> Array[Control]:
	var out: Array[Control] = []
	match str(p_row.get("type", "")):
		"sprite_visible":
			out.append(_sprite_picker(p_row, "sprite_id"))
			out.append(_mode_picker(p_row, "mode", BlueprintRegistry.SPRITE_MODES,
				BlueprintRegistry.SPRITE_MODE_LABELS))
		"layer_visible":
			out.append(_sprite_picker(p_row, "sprite_id"))
			out.append(_mode_picker(p_row, "mode", BlueprintRegistry.LAYER_MODES,
				BlueprintRegistry.LAYER_MODE_LABELS))
		"cycle_control":
			out.append(_cycle_picker(p_row, "index", 0))
			out.append(_mode_picker(p_row, "mode", BlueprintRegistry.CYCLE_MODES,
				BlueprintRegistry.CYCLE_MODE_LABELS))
			# Start and jump take a position; next/prev/off ignore it, so the
			# spin box only appears where it means something.
			if str(p_row.get("mode", "on")) in ["on", "to"]:
				out.append(_spin(p_row, "pos", 0, 999, 1))
		"sprite_click", "sprite_is_shown":
			out.append(_sprite_picker(p_row, "sprite_id"))
		"state_is", "switch_state":
			out.append(_state_picker(p_row, "index", 0))
		"state_change":
			out.append(_state_picker(p_row, "index", -1))
		"cycle_is_active":
			out.append(_cycle_picker(p_row, "index", 0))
		"cycle_toggle":
			out.append(_cycle_picker(p_row, "index", -1))
		"timer", "wait":
			out.append(_spin_float(p_row, "seconds", 0.1, 3600.0, 0.1))
		"log":
			out.append(_text(p_row, "text", ""))
		"var_is_true":
			out.append(_variable_picker(p_row, "name"))
		"set_var":
			out.append(_var_name_editor(p_row))
			out.append(_value_editor(p_row))
		"compare":
			out.append(_value_source(p_row, "left"))
			out.append(_op_picker(p_row))
			out.append(_value_source(p_row, "right"))
		"input":
			out.append(_input_picker(p_row))
		_:
			pass
	return out


## Every picker stores its value in item metadata, so metadata must be written
## against the item that was just added. Indexing it by the loop counter shifts
## the whole table as soon as a leading "any" entry exists: the last item then
## has no metadata and picking it crashed the editor with `int(null)`.
func _add_int_item(p_picker: OptionButton, p_label: String, p_value: int) -> void:
	p_picker.add_item(p_label)
	p_picker.set_item_metadata(p_picker.item_count - 1, p_value)


func _select_int_item(p_picker: OptionButton, p_value: int) -> void:
	for i in p_picker.item_count:
		var meta = p_picker.get_item_metadata(i)
		if (meta is int or meta is float) and int(meta) == p_value:
			p_picker.select(i)
			return
	if p_picker.item_count > 0:
		p_picker.select(0)


func _sprite_picker(p_row: Dictionary, p_key: String) -> Control:
	var picker := OptionButton.new()
	picker.custom_minimum_size = Vector2(150, 0)
	var sprites := get_tree().get_nodes_in_group("Sprites")
	var current := int(p_row.get(p_key, 0))
	var found := false
	for i in sprites.size():
		var node = sprites[i]
		# `sprite_id` may be stored as a float; rules keep the int form and the
		# engine compares as int on both sides.
		var id := int(node.sprite_id)
		var label := str(node.sprite_name)
		if label.is_empty():
			label = "#%d" % (i + 1)
		_add_int_item(picker, label, id)
		if id == current:
			picker.select(picker.item_count - 1)
			found = true
	if not found:
		_add_int_item(picker, "—", current)
		picker.select(picker.item_count - 1)
	picker.item_selected.connect(_on_meta_int_selected.bind(picker, p_row, p_key))
	return picker


func _state_picker(p_row: Dictionary, p_key: String, p_any: int) -> Control:
	var picker := OptionButton.new()
	picker.custom_minimum_size = Vector2(130, 0)
	if p_any < 0:
		_add_int_item(picker, tr("TR_BP_ANY_STATE"), p_any)
	var states: Array = Global.settings_dict.get("states", [])
	for i in states.size():
		_add_int_item(picker, _state_label(i, states[i]), i)
	if picker.item_count == 0:
		# A model without states still needs a selectable row, otherwise the
		# button is blank and the row cannot be configured at all.
		_add_int_item(picker, "—", 0)
	_select_int_item(picker, int(p_row.get(p_key, p_any)))
	picker.item_selected.connect(_on_meta_int_selected.bind(picker, p_row, p_key))
	return picker


func _state_label(p_index: int, p_state) -> String:
	var state_name := ""
	if p_state is Dictionary:
		state_name = str((p_state as Dictionary).get("name", ""))
	if state_name.is_empty():
		state_name = "State %d" % (p_index + 1)
	return state_name


func _cycle_picker(p_row: Dictionary, p_key: String, p_any: int) -> Control:
	var picker := OptionButton.new()
	picker.custom_minimum_size = Vector2(130, 0)
	if p_any < 0:
		_add_int_item(picker, tr("TR_BP_ANY_CYCLE"), p_any)
	var cycles: Array = Global.settings_dict.get("cycles", [])
	for i in cycles.size():
		_add_int_item(picker, _cycle_label(i, cycles[i]), i)
	if picker.item_count == 0:
		_add_int_item(picker, "—", 0)
	_select_int_item(picker, int(p_row.get(p_key, p_any)))
	picker.item_selected.connect(_on_meta_int_selected.bind(picker, p_row, p_key))
	return picker


func _cycle_label(p_index: int, p_cycle) -> String:
	var cycle_name := ""
	if p_cycle is Dictionary:
		cycle_name = str((p_cycle as Dictionary).get("name", ""))
	if cycle_name.is_empty():
		cycle_name = "Cycle %d" % (p_index + 1)
	return cycle_name


## The verb behind a merged action (show / hide / toggle, and the cycle five).
## Values live in the registry so the engine and the editor read the same list.
func _mode_picker(p_row: Dictionary, p_key: String, p_values: Array, p_labels: Array) -> Control:
	var picker := OptionButton.new()
	picker.custom_minimum_size = Vector2(96, 0)
	var current := str(p_row.get(p_key, str(p_values[0])))
	for i in p_values.size():
		picker.add_item(tr(str(p_labels[i])))
		picker.set_item_metadata(picker.item_count - 1, str(p_values[i]))
		if str(p_values[i]) == current:
			picker.select(picker.item_count - 1)
	picker.item_selected.connect(_on_mode_selected.bind(picker, p_row, p_key))
	return picker


func _on_mode_selected(p_index: int, p_picker: OptionButton, p_row: Dictionary, p_key: String) -> void:
	p_row[p_key] = str(p_picker.get_item_metadata(p_index))
	# `cycle_control` shows its position spin box only for the modes that use
	# one, so the row has to be laid out again after a mode change.
	_commit(true)


## Shared by the sprite / state / cycle pickers: all three store the metadata
## value of the chosen item as an int. A picker whose metadata is missing is
## left alone rather than turned into a 0, which would retarget the row.
func _on_meta_int_selected(p_index: int, p_picker: OptionButton, p_row: Dictionary, p_key: String) -> void:
	var meta = p_picker.get_item_metadata(p_index)
	if not (meta is int or meta is float):
		return
	p_row[p_key] = int(meta)
	_commit()


func _spin(p_row: Dictionary, p_key: String, p_min: int, p_max: int, p_step: int) -> Control:
	var spin := SpinBox.new()
	spin.min_value = p_min
	spin.max_value = p_max
	spin.step = p_step
	spin.allow_greater = false
	spin.value = int(p_row.get(p_key, p_min))
	spin.value_changed.connect(_on_int_changed.bind(p_row, p_key))
	return spin


func _on_int_changed(p_value: float, p_row: Dictionary, p_key: String) -> void:
	p_row[p_key] = int(p_value)
	_commit()


func _spin_float(p_row: Dictionary, p_key: String, p_min: float, p_max: float, p_step: float) -> Control:
	var spin := SpinBox.new()
	spin.min_value = p_min
	spin.max_value = p_max
	spin.step = p_step
	spin.value = float(p_row.get(p_key, p_min))
	spin.value_changed.connect(_on_float_changed.bind(p_row, p_key))
	return spin


func _on_float_changed(p_value: float, p_row: Dictionary, p_key: String) -> void:
	p_row[p_key] = p_value
	_commit()


func _text(p_row: Dictionary, p_key: String, p_placeholder: String) -> Control:
	var edit := LineEdit.new()
	edit.custom_minimum_size = Vector2(140, 0)
	edit.text = str(p_row.get(p_key, ""))
	edit.placeholder_text = p_placeholder
	edit.focus_exited.connect(_on_text_complete.bind(p_row, p_key, edit))
	edit.text_submitted.connect(_on_text_submitted.bind(p_row, p_key, edit))
	return edit


func _on_text_complete(p_row: Dictionary, p_key: String, p_edit: LineEdit) -> void:
	p_row[p_key] = p_edit.text
	_commit()


func _on_text_submitted(_p_text: String, p_row: Dictionary, p_key: String, p_edit: LineEdit) -> void:
	_on_text_complete(p_row, p_key, p_edit)
	p_edit.release_focus()


## Typing a name here is what declares the variable: committing the field adds
## it to the panel (one shared value, number) unless it is already there. That
## keeps "just type a name and it exists" without resurrecting a declaration the
## user deleted on purpose.
func _var_name_editor(p_row: Dictionary) -> Control:
	var edit := LineEdit.new()
	edit.custom_minimum_size = Vector2(120, 0)
	edit.text = str(p_row.get("name", ""))
	edit.placeholder_text = "TR_BP_VAR_NEW_HINT"
	edit.focus_exited.connect(_on_var_name_committed.bind(p_row, edit))
	edit.text_submitted.connect(_on_var_name_submitted.bind(p_row, edit))
	return edit


func _on_var_name_committed(p_row: Dictionary, p_edit: LineEdit) -> void:
	var name := p_edit.text.strip_edges()
	p_edit.text = name
	p_row["name"] = name
	var vars := _variables()
	var known := BlueprintData.variable_index(vars, name) >= 0
	BlueprintData.ensure_variable(vars, name)
	# Only rebuild when the list actually grew; otherwise this would replace the
	# widget the user is still working in for no gain.
	_commit(not known and not name.is_empty())


func _on_var_name_submitted(_p_text: String, p_row: Dictionary, p_edit: LineEdit) -> void:
	_on_var_name_committed(p_row, p_edit)
	p_edit.release_focus()


## `=` plus the arithmetic four plus text append. The symbols stay in the data;
## the labels are words, because "=" inside a dropdown read like a comparison.
func _value_editor(p_row: Dictionary) -> Control:
	var hold := HBoxContainer.new()
	hold.add_theme_constant_override("separation", 4)

	var op_picker := OptionButton.new()
	for i in BlueprintRegistry.CHANGE_OPS.size():
		var op := str(BlueprintRegistry.CHANGE_OPS[i])
		op_picker.add_item(tr(str(BlueprintRegistry.CHANGE_OP_LABELS[i])))
		op_picker.set_item_metadata(i, op)
	var current := str(p_row.get("op", "="))
	for i in op_picker.item_count:
		if str(op_picker.get_item_metadata(i)) == current:
			op_picker.select(i)
	op_picker.item_selected.connect(_on_change_op.bind(op_picker, p_row))
	hold.add_child(op_picker)

	var edit := LineEdit.new()
	edit.custom_minimum_size = Vector2(120, 0)
	edit.text = str(p_row.get("value", ""))
	edit.placeholder_text = "0"
	edit.tooltip_text = "TR_BP_UI_VAR_HINT"
	edit.focus_exited.connect(_on_text_complete.bind(p_row, "value", edit))
	edit.text_submitted.connect(_on_text_submitted.bind(p_row, "value", edit))
	hold.add_child(edit)
	return hold


func _on_change_op(p_index: int, p_picker: OptionButton, p_row: Dictionary) -> void:
	p_row["op"] = str(p_picker.get_item_metadata(p_index))
	_commit()


func _op_picker(p_row: Dictionary) -> Control:
	var picker := OptionButton.new()
	picker.custom_minimum_size = Vector2(64, 0)
	for op in BlueprintRegistry.COMPARE_OPS:
		picker.add_item(op)
		picker.set_item_metadata(picker.item_count - 1, op)
	var current := str(p_row.get("op", "=="))
	for i in picker.item_count:
		if str(picker.get_item_metadata(i)) == current:
			picker.select(i)
	picker.item_selected.connect(_on_change_op.bind(picker, p_row))
	return picker


## One side of a compare: literal text, literal number, or a variable name.
func _value_source(p_row: Dictionary, p_key: String) -> Control:
	var hold := HBoxContainer.new()
	hold.add_theme_constant_override("separation", 4)

	var raw = p_row.get(p_key, null)
	var source: Dictionary = raw if raw is Dictionary else {}
	if source.is_empty():
		source = {"src": "num", "value": 0.0}
		p_row[p_key] = source

	var kind_picker := OptionButton.new()
	for i in BlueprintRegistry.SOURCE_KINDS.size():
		var kind := str(BlueprintRegistry.SOURCE_KINDS[i])
		kind_picker.add_item(tr(str(BlueprintRegistry.SOURCE_KIND_LABELS[i])))
		kind_picker.set_item_metadata(i, kind)
	var current := str(source.get("src", "num"))
	for i in kind_picker.item_count:
		if str(kind_picker.get_item_metadata(i)) == current:
			kind_picker.select(i)
	kind_picker.item_selected.connect(_on_source_kind.bind(kind_picker, source))
	hold.add_child(kind_picker)

	match str(source.get("src", "num")):
		"var":
			hold.add_child(_source_name(source))
		"bool":
			hold.add_child(_source_bool(source))
		_:
			hold.add_child(_source_value(source))
	return hold


## Switching the kind changes which field the row carries, so the row is rebuilt
## rather than repainted -- and the old value has to go, or a text literal would
## be read as a number.
func _on_source_kind(p_index: int, p_picker: OptionButton, p_source: Dictionary) -> void:
	var kind := str(p_picker.get_item_metadata(p_index))
	p_source.clear()
	match kind:
		"var":
			p_source["src"] = "var"
			p_source["name"] = _first_variable_name()
		"bool":
			p_source["src"] = "bool"
			p_source["value"] = true
		"text":
			p_source["src"] = "text"
			p_source["value"] = ""
		_:
			p_source["src"] = "num"
			p_source["value"] = 0.0
	_commit(true)


## Only declared names are offered: a typo here fails the comparison silently,
## which is exactly the "nothing happens" feeling the panel is meant to remove.
func _source_name(p_source: Dictionary) -> Control:
	return _variable_picker(p_source, "name")


func _source_bool(p_source: Dictionary) -> Control:
	var picker := OptionButton.new()
	picker.custom_minimum_size = Vector2(72, 0)
	picker.add_item(tr("TR_BP_LIT_TRUE"))
	picker.set_item_metadata(0, true)
	picker.add_item(tr("TR_BP_LIT_FALSE"))
	picker.set_item_metadata(1, false)
	picker.select(0 if bool(p_source.get("value", true)) else 1)
	picker.item_selected.connect(_on_bool_selected.bind(picker, p_source))
	return picker


func _on_bool_selected(p_index: int, p_picker: OptionButton, p_source: Dictionary) -> void:
	p_source["value"] = bool(p_picker.get_item_metadata(p_index))
	_commit()


func _source_value(p_source: Dictionary) -> Control:
	var edit := LineEdit.new()
	edit.custom_minimum_size = Vector2(90, 0)
	edit.text = str(p_source.get("value", ""))
	edit.focus_exited.connect(_on_text_complete.bind(p_source, "value", edit))
	edit.text_submitted.connect(_on_text_submitted.bind(p_source, "value", edit))
	return edit


## A toggle button, like the hotkey settings control: press to arm, press again
## to drop the wait. Escape is a bindable key, so it cannot double as "cancel".
func _input_picker(p_row: Dictionary) -> Control:
	var button := Button.new()
	button.toggle_mode = true
	button.custom_minimum_size = Vector2(130, 0)
	button.text = _binding_text(p_row)
	button.toggled.connect(_on_capture_toggled.bind(p_row, button))
	return button


func _on_capture_toggled(p_on: bool, p_row: Dictionary, p_button: Button) -> void:
	if not p_on:
		_cancel_capture()
		return
	if _capture_button != null and is_instance_valid(_capture_button) and _capture_button != p_button:
		# Only one row may listen at a time.
		_capture_button.set_pressed_no_signal(false)
		_cancel_capture()
	if _session == null:
		_session = BindingSession.new()
	else:
		_session.clear()
	_capture_row = p_row
	_capture_button = p_button
	p_button.text = tr("TR_AWAITING_INPUT")
	set_process_input(true)


# --- test / log ----------------------------------------------------------

func _on_test_pressed() -> void:
	var rule := _selected_rule()
	if rule.is_empty():
		return
	# The engine is the only thing that knows how to run a chain, including the
	# cooldown and channel bookkeeping.
	var engine = Global.main._blueprint_engine if Global.main != null else null
	if engine == null:
		_append_log("(engine is off)", Color(0.8, 0.6, 0.2))
		return
	engine.run_rule(str(rule.get("id", "")))
	_refresh_log()


func _refresh_log() -> void:
	if _log_view == null:
		return
	_log_view.clear()
	_log_rows = 0
	var engine = Global.main._blueprint_engine if Global.main != null else null
	if engine == null:
		return
	for entry in engine.get_log():
		_append_entry(entry)


## Live rows: the engine announces every execution, so the panel fills in while
## the user plays instead of only when a rule is selected.
func _on_blueprint_logged(p_entry: Dictionary) -> void:
	if _log_view == null:
		return
	_append_entry(p_entry)


func _append_entry(p_entry: Dictionary) -> void:
	if _log_view == null:
		return
	# The ring buffer is the ceiling; past twice that the view would only hold
	# rows the engine already dropped, so rebuild from the buffer.
	if _log_rows >= LOG_ROWS_BEFORE_REBUILD:
		_refresh_log()
		return
	if not _log_matches(p_entry):
		return
	var row: Dictionary = p_entry
	var result := str(row.get("result", ""))
	_append_log("%s  %s  %s" % [_log_row_name(row), result, str(row.get("reason", ""))],
		_log_color(result))
	_log_rows += 1


## The id is what the engine knows; the name is what the user typed and what
## they will search for, so a row shows both when the rule has a name.
func _log_row_name(p_entry: Dictionary) -> String:
	var id := str(p_entry.get("rule_id", ""))
	var rules := _rules()
	for i in rules.size():
		if str((rules[i] as Dictionary).get("id", "")) == id:
			return "%s  %s" % [id, _display_name(rules[i] as Dictionary, i)]
	return id


## A row shows when it passes the result picker and the text field. Text is
## matched against the rule name and the reason, both case-insensitively.
func _log_matches(p_entry: Dictionary) -> bool:
	var wanted := ""
	if _log_filter_result != null and _log_filter_result.selected >= 0:
		wanted = str(_log_filter_result.get_item_metadata(_log_filter_result.selected))
	if not wanted.is_empty() and str(p_entry.get("result", "")) != wanted:
		return false
	var needle := _log_filter_edit.text.strip_edges().to_lower() if _log_filter_edit != null else ""
	if needle.is_empty():
		return true
	var haystack := "%s %s %s" % [str(p_entry.get("rule_id", "")),
		_log_row_name(p_entry), str(p_entry.get("reason", ""))]
	return haystack.to_lower().contains(needle)


func _on_log_filter_changed(_p_text: String) -> void:
	# Rebuild from the engine buffer: the view only holds rows that passed the
	# previous filter, so it cannot be re-filtered in place.
	_refresh_log()


func _on_log_filter_result_changed(_p_index: int) -> void:
	_refresh_log()


## Clears the engine's buffer as well. This window redraws from that buffer, so
## emptying only the label would bring every row back on the next execution.
func _on_clear_log() -> void:
	var engine = Global.main._blueprint_engine if Global.main != null else null
	if engine != null:
		engine.clear_log()
	if _log_view != null:
		_log_view.clear()
	_log_rows = 0


func _on_console_mirror_toggled(p_on: bool) -> void:
	# A session preference, not a model one: it must not enter the save file.
	Global.blueprint_console_mirror = p_on


## Tints are derived from the theme's own text colour: the editor is used with
## both the light and the dark theme, and fixed greys washed out on the light one.
## `skipped` is information rather than a failure, hence a cool blue.
func _log_color(p_result: String) -> Color:
	var base := get_theme_color("font_color", "Label")
	match p_result:
		"denied":
			return base.lerp(Color(0.85, 0.45, 0.15), 0.75)
		"skipped":
			return base.lerp(Color(0.2, 0.45, 0.9), 0.6)
	return base


func _append_log(p_text: String, p_color: Color) -> void:
	if _log_view == null:
		return
	_log_view.push_color(p_color)
	_log_view.add_text(p_text + "\n")
	_log_view.pop()
