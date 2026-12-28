extends Control
## In-game Pause Menu overlay toggled via ESC in `nyc_city.tscn` and `test_lab.tscn`.

signal resume_requested
signal randomize_requested
signal toggle_mode_requested
signal main_menu_requested
signal quit_requested

@onready var resume_button: Button = $CenterContainer/Card/Margin/VBox/ResumeButton
@onready var randomize_button: Button = $CenterContainer/Card/Margin/VBox/RandomizeButton
@onready var toggle_mode_button: Button = $CenterContainer/Card/Margin/VBox/ToggleModeButton
@onready var main_menu_button: Button = $CenterContainer/Card/Margin/VBox/MainMenuButton
@onready var quit_button: Button = $CenterContainer/Card/Margin/VBox/QuitButton
@onready var mode_info_label: Label = $CenterContainer/Card/Margin/VBox/ModeInfoLabel


func _ready() -> void:
	visible = false
	mouse_filter = Control.MOUSE_FILTER_IGNORE
	if resume_button != null:
		resume_button.pressed.connect(func() -> void: resume_requested.emit())
	if randomize_button != null:
		randomize_button.pressed.connect(func() -> void: randomize_requested.emit())
	if toggle_mode_button != null:
		toggle_mode_button.pressed.connect(func() -> void: toggle_mode_requested.emit())
	if main_menu_button != null:
		main_menu_button.pressed.connect(func() -> void: main_menu_requested.emit())
	if quit_button != null:
		quit_button.pressed.connect(func() -> void: quit_requested.emit())


func set_menu_open(open: bool, current_mode: String = "FPS") -> void:
	visible = open
	mouse_filter = Control.MOUSE_FILTER_STOP if open else Control.MOUSE_FILTER_IGNORE
	update_mode_label(current_mode)
	if open and resume_button != null:
		resume_button.grab_focus()


func update_mode_label(current_mode: String) -> void:
	if mode_info_label != null:
		mode_info_label.text = "โหมดกล้องปัจจุบัน: %s  |  กด ESC เพื่อกลับเข้าเกม" % current_mode
	if toggle_mode_button != null:
		var next_mode: String = "DRONE" if current_mode == "FPS" else "FPS"
		toggle_mode_button.text = "สลับโหมดเป็น %s (Switch to %s) [V]" % [next_mode, next_mode]
