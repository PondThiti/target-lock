extends Control
## Real editable Sensitivity & Controls Settings UI (`res://scenes/settings_panel.tscn`).
##
## Binds sliders & toggles directly to `SettingsManager` (Autoload) so changes
## apply live in active gameplay cameras and persist to `user://settings.cfg`.

signal closed

@onready var mouse_sensitivity_slider: HSlider = $CenterWrap/SettingsCard/RootVBox/ScrollArea/SectionsVBox/MouseSection/VBox/MouseSensRow/MouseSensitivitySlider
@onready var mouse_sensitivity_value: Label = $CenterWrap/SettingsCard/RootVBox/ScrollArea/SectionsVBox/MouseSection/VBox/MouseSensRow/MouseSensitivityValue
@onready var invert_y_toggle: CheckButton = $CenterWrap/SettingsCard/RootVBox/ScrollArea/SectionsVBox/MouseSection/VBox/InvertYRow/InvertYToggle

@onready var fps_walk_speed_slider: HSlider = $CenterWrap/SettingsCard/RootVBox/ScrollArea/SectionsVBox/FpsSection/VBox/WalkSpeedRow/FpsWalkSpeedSlider
@onready var fps_walk_speed_value: Label = $CenterWrap/SettingsCard/RootVBox/ScrollArea/SectionsVBox/FpsSection/VBox/WalkSpeedRow/FpsWalkSpeedValue
@onready var fps_sprint_multiplier_slider: HSlider = $CenterWrap/SettingsCard/RootVBox/ScrollArea/SectionsVBox/FpsSection/VBox/SprintMultRow/FpsSprintMultiplierSlider
@onready var fps_sprint_multiplier_value: Label = $CenterWrap/SettingsCard/RootVBox/ScrollArea/SectionsVBox/FpsSection/VBox/SprintMultRow/FpsSprintMultiplierValue

@onready var drone_fly_speed_slider: HSlider = $CenterWrap/SettingsCard/RootVBox/ScrollArea/SectionsVBox/DroneSection/VBox/DroneSpeedRow/DroneFlySpeedSlider
@onready var drone_fly_speed_value: Label = $CenterWrap/SettingsCard/RootVBox/ScrollArea/SectionsVBox/DroneSection/VBox/DroneSpeedRow/DroneFlySpeedValue
@onready var drone_smoothness_slider: HSlider = $CenterWrap/SettingsCard/RootVBox/ScrollArea/SectionsVBox/DroneSection/VBox/DroneSmoothRow/DroneSmoothnessSlider
@onready var drone_smoothness_value: Label = $CenterWrap/SettingsCard/RootVBox/ScrollArea/SectionsVBox/DroneSection/VBox/DroneSmoothRow/DroneSmoothnessValue
@onready var zoom_sensitivity_slider: HSlider = $CenterWrap/SettingsCard/RootVBox/ScrollArea/SectionsVBox/DroneSection/VBox/ZoomSensRow/ZoomSensitivitySlider
@onready var zoom_sensitivity_value: Label = $CenterWrap/SettingsCard/RootVBox/ScrollArea/SectionsVBox/DroneSection/VBox/ZoomSensRow/ZoomSensitivityValue
@onready var base_fov_slider: HSlider = $CenterWrap/SettingsCard/RootVBox/ScrollArea/SectionsVBox/DroneSection/VBox/BaseFovRow/BaseFovSlider
@onready var base_fov_value: Label = $CenterWrap/SettingsCard/RootVBox/ScrollArea/SectionsVBox/DroneSection/VBox/BaseFovRow/BaseFovValue
@onready var target_respawn_delay_slider: HSlider = $CenterWrap/SettingsCard/RootVBox/ScrollArea/SectionsVBox/DroneSection/VBox/RespawnDelayRow/TargetRespawnDelaySlider
@onready var target_respawn_delay_value: Label = $CenterWrap/SettingsCard/RootVBox/ScrollArea/SectionsVBox/DroneSection/VBox/RespawnDelayRow/TargetRespawnDelayValue

@onready var reset_defaults_button: Button = $CenterWrap/SettingsCard/RootVBox/FooterRow/ResetDefaultsButton
@onready var save_back_button: Button = $CenterWrap/SettingsCard/RootVBox/FooterRow/SaveBackButton

var _syncing_ui: bool = false


func _ready() -> void:
	mouse_filter = Control.MOUSE_FILTER_STOP if visible else Control.MOUSE_FILTER_IGNORE
	_connect_controls()
	_connect_settings_manager()
	sync_from_settings()


func _exit_tree() -> void:
	var sm: Node = _get_settings_manager()
	if sm != null and sm.has_signal("settings_changed"):
		if sm.is_connected("settings_changed", sync_from_settings):
			sm.disconnect("settings_changed", sync_from_settings)


func _get_settings_manager() -> Node:
	var tree: SceneTree = get_tree()
	if tree == null or tree.root == null:
		return null
	return tree.root.get_node_or_null("SettingsManager")


func _connect_settings_manager() -> void:
	var sm: Node = _get_settings_manager()
	if sm != null and sm.has_signal("settings_changed"):
		if not sm.is_connected("settings_changed", sync_from_settings):
			sm.connect("settings_changed", sync_from_settings)


func _connect_controls() -> void:
	if mouse_sensitivity_slider != null:
		mouse_sensitivity_slider.value_changed.connect(_on_mouse_sensitivity_changed)
	if invert_y_toggle != null:
		invert_y_toggle.toggled.connect(_on_invert_y_toggled)
	if fps_walk_speed_slider != null:
		fps_walk_speed_slider.value_changed.connect(_on_fps_walk_speed_changed)
	if fps_sprint_multiplier_slider != null:
		fps_sprint_multiplier_slider.value_changed.connect(_on_fps_sprint_multiplier_changed)
	if drone_fly_speed_slider != null:
		drone_fly_speed_slider.value_changed.connect(_on_drone_fly_speed_changed)
	if drone_smoothness_slider != null:
		drone_smoothness_slider.value_changed.connect(_on_drone_smoothness_changed)
	if zoom_sensitivity_slider != null:
		zoom_sensitivity_slider.value_changed.connect(_on_zoom_sensitivity_changed)
	if base_fov_slider != null:
		base_fov_slider.value_changed.connect(_on_base_fov_changed)
	if target_respawn_delay_slider != null:
		target_respawn_delay_slider.value_changed.connect(_on_target_respawn_delay_changed)
	if reset_defaults_button != null:
		reset_defaults_button.pressed.connect(_on_reset_defaults_pressed)
	if save_back_button != null:
		save_back_button.pressed.connect(_on_save_back_pressed)


func open_panel() -> void:
	_connect_settings_manager()
	sync_from_settings()
	visible = true
	mouse_filter = Control.MOUSE_FILTER_STOP
	if save_back_button != null:
		save_back_button.grab_focus()


func close_panel(save: bool = true) -> void:
	var sm: Node = _get_settings_manager()
	if save and sm != null and sm.has_method("save_settings"):
		sm.call("save_settings")
	visible = false
	mouse_filter = Control.MOUSE_FILTER_IGNORE
	closed.emit()


func sync_from_settings() -> void:
	var sm: Node = _get_settings_manager()
	var m_sens: float = float(sm.get("mouse_sensitivity")) if sm != null else 0.25
	var inv_y: bool = bool(sm.get("invert_y")) if sm != null else false
	var walk_spd: float = float(sm.get("fps_walk_speed")) if sm != null else 3.8
	var sprint_mul: float = float(sm.get("fps_sprint_multiplier")) if sm != null else 1.8
	var drone_spd: float = float(sm.get("drone_fly_speed")) if sm != null else 10.0
	var drone_sm: float = float(sm.get("drone_smoothness")) if sm != null else 6.0
	var zoom_sens: float = float(sm.get("zoom_sensitivity")) if sm != null else 4.0
	var fov_val: float = float(sm.get("base_fov")) if sm != null else 70.0
	var respawn_val: float = float(sm.get("target_respawn_delay")) if sm != null else 3.0

	_syncing_ui = true
	if mouse_sensitivity_slider != null:
		mouse_sensitivity_slider.set_value_no_signal(m_sens)
	if invert_y_toggle != null:
		invert_y_toggle.set_pressed_no_signal(inv_y)
	if fps_walk_speed_slider != null:
		fps_walk_speed_slider.set_value_no_signal(walk_spd)
	if fps_sprint_multiplier_slider != null:
		fps_sprint_multiplier_slider.set_value_no_signal(sprint_mul)
	if drone_fly_speed_slider != null:
		drone_fly_speed_slider.set_value_no_signal(drone_spd)
	if drone_smoothness_slider != null:
		drone_smoothness_slider.set_value_no_signal(drone_sm)
	if zoom_sensitivity_slider != null:
		zoom_sensitivity_slider.set_value_no_signal(zoom_sens)
	if base_fov_slider != null:
		base_fov_slider.set_value_no_signal(fov_val)
	if target_respawn_delay_slider != null:
		target_respawn_delay_slider.set_value_no_signal(respawn_val)
	_syncing_ui = false

	_update_value_labels(m_sens, inv_y, walk_spd, sprint_mul, drone_spd, drone_sm, zoom_sens, fov_val, respawn_val)


func _update_value_labels(
	m_sens: float,
	inv_y: bool,
	walk_spd: float,
	sprint_mul: float,
	drone_spd: float,
	drone_sm: float,
	zoom_sens: float,
	fov_val: float,
	respawn_val: float = 3.0
) -> void:
	if mouse_sensitivity_value != null:
		mouse_sensitivity_value.text = "%.2f" % m_sens
	if invert_y_toggle != null:
		invert_y_toggle.text = "เปิด (ON)" if inv_y else "ปิด (OFF)"
	if fps_walk_speed_value != null:
		fps_walk_speed_value.text = "%.1f m/s" % walk_spd
	if fps_sprint_multiplier_value != null:
		fps_sprint_multiplier_value.text = "%.1fx" % sprint_mul
	if drone_fly_speed_value != null:
		drone_fly_speed_value.text = "%.1f m/s" % drone_spd
	if drone_smoothness_value != null:
		drone_smoothness_value.text = "%.1f" % drone_sm
	if zoom_sensitivity_value != null:
		zoom_sensitivity_value.text = "%.1f°" % zoom_sens
	if base_fov_value != null:
		base_fov_value.text = "%.0f°" % fov_val
	if target_respawn_delay_value != null:
		target_respawn_delay_value.text = "%.1f s" % respawn_val


func _on_mouse_sensitivity_changed(val: float) -> void:
	if mouse_sensitivity_value != null:
		mouse_sensitivity_value.text = "%.2f" % val
	if _syncing_ui:
		return
	var sm: Node = _get_settings_manager()
	if sm != null:
		sm.set("mouse_sensitivity", val)


func _on_invert_y_toggled(toggled: bool) -> void:
	if invert_y_toggle != null:
		invert_y_toggle.text = "เปิด (ON)" if toggled else "ปิด (OFF)"
	if _syncing_ui:
		return
	var sm: Node = _get_settings_manager()
	if sm != null:
		sm.set("invert_y", toggled)


func _on_fps_walk_speed_changed(val: float) -> void:
	if fps_walk_speed_value != null:
		fps_walk_speed_value.text = "%.1f m/s" % val
	if _syncing_ui:
		return
	var sm: Node = _get_settings_manager()
	if sm != null:
		sm.set("fps_walk_speed", val)


func _on_fps_sprint_multiplier_changed(val: float) -> void:
	if fps_sprint_multiplier_value != null:
		fps_sprint_multiplier_value.text = "%.1fx" % val
	if _syncing_ui:
		return
	var sm: Node = _get_settings_manager()
	if sm != null:
		sm.set("fps_sprint_multiplier", val)


func _on_drone_fly_speed_changed(val: float) -> void:
	if drone_fly_speed_value != null:
		drone_fly_speed_value.text = "%.1f m/s" % val
	if _syncing_ui:
		return
	var sm: Node = _get_settings_manager()
	if sm != null:
		sm.set("drone_fly_speed", val)


func _on_drone_smoothness_changed(val: float) -> void:
	if drone_smoothness_value != null:
		drone_smoothness_value.text = "%.1f" % val
	if _syncing_ui:
		return
	var sm: Node = _get_settings_manager()
	if sm != null:
		sm.set("drone_smoothness", val)


func _on_zoom_sensitivity_changed(val: float) -> void:
	if zoom_sensitivity_value != null:
		zoom_sensitivity_value.text = "%.1f°" % val
	if _syncing_ui:
		return
	var sm: Node = _get_settings_manager()
	if sm != null:
		sm.set("zoom_sensitivity", val)


func _on_base_fov_changed(val: float) -> void:
	if base_fov_value != null:
		base_fov_value.text = "%.0f°" % val
	if _syncing_ui:
		return
	var sm: Node = _get_settings_manager()
	if sm != null:
		sm.set("base_fov", val)


func _on_target_respawn_delay_changed(val: float) -> void:
	if target_respawn_delay_value != null:
		target_respawn_delay_value.text = "%.1f s" % val
	if _syncing_ui:
		return
	var sm: Node = _get_settings_manager()
	if sm != null:
		sm.set("target_respawn_delay", val)


func _on_reset_defaults_pressed() -> void:
	var sm: Node = _get_settings_manager()
	if sm != null and sm.has_method("reset_defaults"):
		sm.call("reset_defaults")
	sync_from_settings()


func _on_save_back_pressed() -> void:
	close_panel(true)
