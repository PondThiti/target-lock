extends Control
## In-game Pause Menu overlay toggled via ESC in `nyc_city.tscn` and `test_lab.tscn`.
## Includes a live Settings sub-panel (`SettingsPanel`) that applies changes immediately.

signal resume_requested
signal randomize_requested
signal toggle_mode_requested
signal main_menu_requested
signal quit_requested

@onready var center_container: CenterContainer = $CenterContainer
@onready var resume_button: Button = $CenterContainer/Card/Margin/VBox/ResumeButton
@onready var randomize_button: Button = $CenterContainer/Card/Margin/VBox/RandomizeButton
@onready var toggle_mode_button: Button = $CenterContainer/Card/Margin/VBox/ToggleModeButton
@onready var settings_button: Button = $CenterContainer/Card/Margin/VBox/SettingsButton
@onready var main_menu_button: Button = $CenterContainer/Card/Margin/VBox/MainMenuButton
@onready var quit_button: Button = $CenterContainer/Card/Margin/VBox/QuitButton
@onready var mode_info_label: Label = $CenterContainer/Card/Margin/VBox/ModeInfoLabel
@onready var settings_panel: Control = $SettingsPanel


func _ready() -> void:
	visible = false
	mouse_filter = Control.MOUSE_FILTER_IGNORE
	if resume_button != null:
		resume_button.pressed.connect(func() -> void: resume_requested.emit())
	if randomize_button != null:
		randomize_button.pressed.connect(func() -> void: randomize_requested.emit())
	if toggle_mode_button != null:
		toggle_mode_button.pressed.connect(func() -> void: toggle_mode_requested.emit())
	if settings_button != null:
		settings_button.pressed.connect(open_settings_panel)
	if main_menu_button != null:
		main_menu_button.pressed.connect(func() -> void: main_menu_requested.emit())
	if quit_button != null:
		quit_button.pressed.connect(func() -> void: quit_requested.emit())
	if settings_panel != null and settings_panel.has_signal("closed"):
		if not settings_panel.is_connected("closed", _on_settings_closed):
			settings_panel.connect("closed", _on_settings_closed)


func set_menu_open(open: bool, current_mode: String = "FPS") -> void:
	visible = open
	mouse_filter = Control.MOUSE_FILTER_STOP if open else Control.MOUSE_FILTER_IGNORE
	if center_container != null:
		center_container.visible = true
	if settings_panel != null:
		settings_panel.visible = false
		settings_panel.mouse_filter = Control.MOUSE_FILTER_IGNORE
	update_mode_label(current_mode)
	if open and resume_button != null:
		resume_button.grab_focus()


func open_settings_panel() -> void:
	if settings_panel == null:
		return
	if center_container != null:
		center_container.visible = false
	if settings_panel.has_method("open_panel"):
		settings_panel.call("open_panel")


func close_settings_panel() -> void:
	if settings_panel != null and settings_panel.visible:
		if settings_panel.has_method("close_panel"):
			settings_panel.call("close_panel", true)


func is_settings_open() -> bool:
	return settings_panel != null and settings_panel.visible


func _on_settings_closed() -> void:
	if center_container != null:
		center_container.visible = true
	if visible and settings_button != null and is_inside_tree():
		settings_button.grab_focus()


func update_mode_label(current_mode: String) -> void:
	if mode_info_label != null:
		mode_info_label.text = "โหมดกล้องปัจจุบัน: %s  |  กด ESC เพื่อกลับเข้าเกม" % current_mode
	if toggle_mode_button != null:
		var next_mode: String = "DRONE" if current_mode == "FPS" else "FPS"
		toggle_mode_button.text = "สลับโหมดเป็น %s (Switch to %s) [V]" % [next_mode, next_mode]
