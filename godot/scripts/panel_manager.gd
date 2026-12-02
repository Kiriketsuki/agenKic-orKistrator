extends Control

## PanelManager — owns floating panels, dock zones, and master-width layout state.

class_name PanelManager

const Motion = preload("res://scripts/autoload/ui_motion.gd")

signal master_region_changed(region: Rect2)

const PANEL_BASE_SCENE: PackedScene = preload("res://scenes/panel_base.tscn")
const MASTER_RATIO_DEFAULT: float = 0.6
const MASTER_RATIO_MIN: float = 0.2
const MASTER_RATIO_MAX: float = 0.8
const MASTER_RATIO_SNAP_POINTS: Array[float] = [0.25, 0.5, 0.75]
const DIVIDER_WIDTH: float = 16.0
const DOCK_PREVIEW_WIDTH: float = 144.0

## Base panel id for the spell scroll. With SigilConfig.max_scroll_panels
## clamped to 1 (the default), every agent scroll shares this exact id, so
## opening a different agent's scroll retargets the one existing panel in
## place instead of spawning a second one — the original T9 singleton
## behavior. Above 1, _scroll_panel_id_for_agent() suffixes this with the
## agent id so up to MAX_SCROLL_PANELS can coexist; see that function's
## doc-comment for why the cap itself decides which id scheme applies.
const SCROLL_PANEL_ID: String = "spell-scroll"
const SCROLL_WIDTH_RATIO: float = 0.4
## Per-panel position/size shift applied to the 2nd, 3rd, ... open scroll
## panel so simultaneously open panels cascade instead of stacking exactly on
## top of one another. Values mirror the scale of _default_floating_position's
## own per-index offset (28px/24px) below.
const SCROLL_CASCADE_OFFSET: Vector2 = Vector2(36.0, 28.0)
## Minimum terminal columns the scroll's default open width must fit without
## wrapping, at spell_scroll_view.gd's terminal font (Monospace family,
## SCROLL_TERMINAL_FONT_SIZE). Matches spell_scroll_view.gd's
## _configure_font() font size (28) and family list — kept in sync by hand
## since the two scripts have no shared constant module.
const SCROLL_MIN_COLUMNS: int = 100
const SCROLL_TERMINAL_FONT_SIZE: int = 28
## RichTextLabel content margin plus the panel's own left/right chrome
## (title bar padding, border, scrollbar gutter).
const SCROLL_CHROME_PADDING_PX: float = 96.0

## Singleton panel id for the quest board (#118) — a non-agent panel (empty
## agent_id) mounted via PanelContentRouter's "quest" mode.
const QUEST_BOARD_PANEL_ID: String = "quest-board"

## F5 Panels Orb — built-in layout preset names, alongside any named custom
## save a keeper makes through the flyout (see LayoutPresets).
const GRID_PRESET_NAME: String = "GRID"
const FOCUS_PRESET_NAME: String = "FOCUS"
const GRID_COLUMNS: int = 2
const GRID_PADDING: float = 24.0
const FOCUS_WIDTH_RATIO: float = 0.65

## T18 (#129) — panel effect knobs live in the same tower.json the tower
## layer reads. PanelManager loads its own TowerConfig instance rather than
## reaching into ProviderPalette's static cache: that cache is a tower-layer
## implementation detail keyed to palette/particle concerns, and the UI layer
## having its own read keeps the dependency one-directional. The extra read
## is one file parse at startup — see the "not done" notes for the deferred
## unification.
const TOWER_CONFIG_PATH: String = "res://config/tower.json"

var master_ratio: float = MASTER_RATIO_DEFAULT
var left_tree: DwindleTree = DwindleTree.new("left")
var right_tree: DwindleTree = DwindleTree.new("right")
var panels_by_id: Dictionary = {}
var mode_preferences: Dictionary = {}

var _dragging_master_boundary: bool = false
var _dragging_master_boundary_side: String = ""
var _last_layout: Dictionary = {}
var _active_preview_side: String = ""
var _fullscreen_panel: PanelBase = null
var _active_panel: PanelBase = null
var _panels_hidden: bool = false
var _restoring_layout: bool = false
var _layout_persistence: LayoutPersistence = LayoutPersistence.new()
var _agent_list: Dictionary = {}
var _tower_config: TowerConfig = null
## Least-recently-focused-first ordering of currently open scroll panel ids
## (per-agent or the shared singleton id, whichever _scroll_panel_id_for_agent
## is currently handing out). Updated by focus_panel() on every focus and
## pruned in close_panel() — see _touch_scroll_focus().
var _scroll_focus_order: Array[String] = []

@onready var _dimmer: ColorRect = $Dimmer
@onready var _left_preview: ColorRect = $DockPreviews/LeftPreview
@onready var _right_preview: ColorRect = $DockPreviews/RightPreview
@onready var _left_zone: Control = $DockZones/LeftZone
@onready var _right_zone: Control = $DockZones/RightZone
@onready var _floating_layer: Control = $FloatingLayer
@onready var _left_divider: ColorRect = $Dividers/LeftDivider
@onready var _right_divider: ColorRect = $Dividers/RightDivider
@onready var _tower_manager: Node = get_node_or_null("../../Tower")
@onready var _bridge_manager: Node = get_node_or_null("/root/BridgeManager")
# The old top-right "Panels" Button is gone (round 6 keeper feedback): the
# Panels orb flyout covers the same agent list. The popup stays reachable
# through the toggle_panel_menu hotkey only.
@onready var _panel_menu_popup: PopupPanel = $PanelMenuPopup
@onready var _panel_menu_list: ItemList = $PanelMenuPopup/PanelList


func _ready() -> void:
	# F5 Panels Orb — panels_flyout.gd looks this group up rather than
	# walking a fragile absolute node path, mirroring grimoire_flyout.gd's
	# "tower_manager" group lookup.
	add_to_group("panel_manager")
	anchors_preset = Control.PRESET_FULL_RECT
	offset_left = 0.0
	offset_top = 0.0
	offset_right = 0.0
	offset_bottom = 0.0
	mouse_filter = Control.MOUSE_FILTER_IGNORE
	_tower_config = TowerConfig.from_file(TOWER_CONFIG_PATH)
	get_viewport().size_changed.connect(_refresh_layout)
	_bind_divider(_left_divider, "left")
	_bind_divider(_right_divider, "right")
	if _tower_manager != null and _tower_manager.has_method("set_master_region"):
		master_region_changed.connect(func(region: Rect2) -> void:
			_tower_manager.call("set_master_region", region)
		)
	if _tower_manager != null and _tower_manager.has_signal("agent_panel_requested"):
		_tower_manager.connect("agent_panel_requested", _open_agent_panel)
	if _bridge_manager != null:
		if _bridge_manager.has_signal("agent_registered"):
			_bridge_manager.connect("agent_registered", _on_agent_registered)
		if _bridge_manager.has_signal("agent_deregistered"):
			_bridge_manager.connect("agent_deregistered", _on_agent_deregistered)
		if _bridge_manager.has_method("get_registered_agents"):
			for agent_data: BridgeData.AgentData in _bridge_manager.get_registered_agents():
				_agent_list[agent_data.id] = agent_data
	_panel_menu_list.item_selected.connect(_on_panel_menu_item_selected)
	_rebuild_panel_menu()
	_restore_layout()
	_refresh_layout()


func open_panel(panel_id: String, title: String, agent_id: String = "", preferred_mode: String = "scroll") -> PanelBase:
	if panels_by_id.has(panel_id):
		var existing: PanelBase = panels_by_id[panel_id]
		focus_panel(existing)
		return existing
	var panel: PanelBase = PANEL_BASE_SCENE.instantiate() as PanelBase
	panel.panel_id = panel_id
	panel.agent_id = agent_id
	panel.set_panel_title(title)
	panel.set_mode(mode_preferences.get(agent_id, preferred_mode) if not agent_id.is_empty() else preferred_mode)
	panel.position = _default_floating_position(panels_by_id.size())
	_floating_layer.add_child(panel)
	panel.size = Vector2(maxf(840.0, panel.custom_minimum_size.x), maxf(560.0, panel.custom_minimum_size.y))
	_wire_panel(panel)
	panels_by_id[panel_id] = panel
	focus_panel(panel)
	_save_layout()
	return panel


func close_panel(panel_id: String) -> void:
	if not panels_by_id.has(panel_id):
		return
	var panel: PanelBase = panels_by_id[panel_id]
	if _fullscreen_panel == panel:
		_fullscreen_panel = null
		_dimmer.visible = false
	if _active_panel == panel:
		_active_panel = null
	left_tree.remove_panel(panel_id)
	right_tree.remove_panel(panel_id)
	# panels_by_id is the sole source of truth for scroll-singleton tracking
	# (see open_scroll_panel) — erasing here is sufficient to "close" it.
	panels_by_id.erase(panel_id)
	_scroll_focus_order.erase(panel_id)
	panel.queue_free()
	_refresh_layout()
	_save_layout()


func focus_panel(panel: PanelBase) -> void:
	_active_panel = panel
	var parent: Node = panel.get_parent()
	if parent is Control:
		(parent as Control).move_child(panel, parent.get_child_count() - 1)
	_touch_scroll_focus(panel.panel_id)


## Moves `panel_id` to the most-recently-focused end of _scroll_focus_order.
## Non-scroll panels (quest board, anything else future) are ignored — the
## eviction cap in _evict_scroll_panel_if_at_cap() only ever targets agent
## scroll panels.
func _touch_scroll_focus(panel_id: String) -> void:
	if not panel_id.begins_with(SCROLL_PANEL_ID):
		return
	_scroll_focus_order.erase(panel_id)
	_scroll_focus_order.append(panel_id)


## The currently-open scroll panel id that was focused most recently, or ""
## if none are open. Used by _apply_focus_layout() (FOCUS preset) in place of
## the old single hardcoded SCROLL_PANEL_ID lookup.
func _most_recent_scroll_panel_id() -> String:
	for i: int in range(_scroll_focus_order.size() - 1, -1, -1):
		var panel_id: String = _scroll_focus_order[i]
		if panels_by_id.has(panel_id):
			return panel_id
	return ""


func has_panel(panel_id: String) -> bool:
	return panels_by_id.has(panel_id)


func get_panel(panel_id: String) -> PanelBase:
	return panels_by_id.get(panel_id, null)


func show_dock_preview(side: String, visible_flag: bool) -> void:
	var preview: ColorRect = _left_preview if side == "left" else _right_preview
	preview.visible = visible_flag


func _wire_panel(panel: PanelBase) -> void:
	# T18 (#129) — thread the panel effect config ONCE, mirroring T17's
	# TowerManager -> FloorScene.configure_particle_budget() thread-through.
	# Must land BEFORE PanelContentRouter.mount() below, because
	# SpellScrollView.setup() reads panel.get_effect_settings() to configure its
	# parchment flutter uniforms in the same frame.
	if _tower_config != null:
		panel.configure_panel_effects(
			_tower_config.panel_effects_enabled,
			_tower_config.panel_bob_amplitude_px,
			_tower_config.panel_bob_period_sec,
			_tower_config.panel_flutter_amplitude_px,
			_tower_config.max_drag_trail_particles
		)
	panel.focus_requested.connect(func(p: PanelBase) -> void:
		focus_panel(p)
	)
	panel.close_requested.connect(func(p: PanelBase) -> void:
		close_panel(p.panel_id)
	)
	panel.drag_started.connect(func(p: PanelBase) -> void:
		_on_panel_drag_started(p)
	)
	panel.drag_moved.connect(func(p: PanelBase, rect: Rect2) -> void:
		_on_panel_drag_moved(p, rect)
	)
	panel.drag_finished.connect(func(p: PanelBase, rect: Rect2) -> void:
		_on_panel_drag_finished(p, rect)
	)
	panel.resize_finished.connect(func(_p: PanelBase, _rect: Rect2) -> void:
		_save_layout()
	)
	panel.fullscreen_requested.connect(func(p: PanelBase) -> void:
		_enter_fullscreen(p)
	)
	panel.restore_requested.connect(func(p: PanelBase) -> void:
		_restore_fullscreen(p)
	)
	panel.mode_changed.connect(func(p: PanelBase, next_mode: String) -> void:
		if not p.agent_id.is_empty():
			mode_preferences[p.agent_id] = next_mode
		PanelContentRouter.mount(p, next_mode, _bridge_manager, _get_agent_data(p.agent_id))
		_save_layout()
	)
	PanelContentRouter.mount(panel, panel.mode, _bridge_manager, _get_agent_data(panel.agent_id))


func _bind_divider(divider: ColorRect, side: String) -> void:
	divider.mouse_filter = Control.MOUSE_FILTER_STOP
	divider.gui_input.connect(func(event: InputEvent) -> void:
		if event is InputEventMouseButton:
			var mb: InputEventMouseButton = event as InputEventMouseButton
			if mb.button_index != MOUSE_BUTTON_LEFT:
				return
			_dragging_master_boundary = mb.pressed and _divider_visible(side)
			if _dragging_master_boundary:
				_dragging_master_boundary_side = side
				get_viewport().set_input_as_handled()
		elif _dragging_master_boundary and event is InputEventMouseMotion:
			var motion: InputEventMouseMotion = event as InputEventMouseMotion
			_update_master_ratio_from_pointer(_dragging_master_boundary_side, motion.position.x)
			get_viewport().set_input_as_handled()
	)


func _input(event: InputEvent) -> void:
	if not _dragging_master_boundary:
		_handle_hotkeys(event)
		return
	if event is InputEventMouseMotion:
		var motion: InputEventMouseMotion = event as InputEventMouseMotion
		var side: String = _dragging_master_boundary_side
		if side.is_empty():
			side = "left" if _left_divider.visible else "right"
		_update_master_ratio_from_pointer(side, motion.position.x)
		get_viewport().set_input_as_handled()
	elif event is InputEventMouseButton:
		var mb: InputEventMouseButton = event as InputEventMouseButton
		if not mb.pressed and mb.button_index == MOUSE_BUTTON_LEFT:
			_dragging_master_boundary = false
			_dragging_master_boundary_side = ""
			get_viewport().set_input_as_handled()
	_handle_hotkeys(event)


func _refresh_layout() -> void:
	_last_layout = _compute_regions()
	_apply_regions(_last_layout)
	_layout_docked_panels()
	master_region_changed.emit(_last_layout.get("master", Rect2()))


func _compute_regions() -> Dictionary:
	var viewport_rect: Rect2 = get_viewport_rect()
	var left_active: bool = not left_tree.is_empty()
	var right_active: bool = not right_tree.is_empty()
	if not left_active and not right_active:
		return {
			"master": viewport_rect,
			"left": Rect2(viewport_rect.position, Vector2.ZERO),
			"right": Rect2(viewport_rect.end, Vector2.ZERO),
		}
	var master_width: float = viewport_rect.size.x * clampf(master_ratio, MASTER_RATIO_MIN, MASTER_RATIO_MAX)
	var side_width_total: float = viewport_rect.size.x - master_width
	var left_width: float = 0.0
	var right_width: float = 0.0
	if left_active and right_active:
		left_width = side_width_total * 0.5
		right_width = side_width_total * 0.5
	elif left_active:
		left_width = side_width_total
	else:
		right_width = side_width_total
	var master_rect: Rect2 = Rect2(Vector2(left_width, 0.0), Vector2(master_width, viewport_rect.size.y))
	var right_x: float = master_rect.position.x + master_rect.size.x
	return {
		"master": master_rect,
		"left": Rect2(Vector2.ZERO, Vector2(left_width, viewport_rect.size.y)),
		"right": Rect2(Vector2(right_x, 0.0), Vector2(right_width, viewport_rect.size.y)),
	}


func _apply_regions(regions: Dictionary) -> void:
	var left_rect: Rect2 = regions.get("left", Rect2())
	var right_rect: Rect2 = regions.get("right", Rect2())
	var viewport_size: Vector2 = get_viewport_rect().size
	_left_zone.position = left_rect.position
	_left_zone.size = left_rect.size
	_right_zone.position = right_rect.position
	_right_zone.size = right_rect.size
	_left_preview.position = Vector2.ZERO
	_left_preview.size = Vector2(minf(DOCK_PREVIEW_WIDTH, viewport_size.x), viewport_size.y)
	_right_preview.position = Vector2(maxf(viewport_size.x - DOCK_PREVIEW_WIDTH, 0.0), 0.0)
	_right_preview.size = Vector2(minf(DOCK_PREVIEW_WIDTH, viewport_size.x), viewport_size.y)
	_left_divider.visible = left_rect.size.x > 0.0
	_right_divider.visible = right_rect.size.x > 0.0
	if _left_divider.visible:
		_left_divider.position = Vector2(left_rect.size.x - (DIVIDER_WIDTH * 0.5), 0.0)
		_left_divider.size = Vector2(DIVIDER_WIDTH, left_rect.size.y)
	if _right_divider.visible:
		_right_divider.position = Vector2(right_rect.position.x - (DIVIDER_WIDTH * 0.5), 0.0)
		_right_divider.size = Vector2(DIVIDER_WIDTH, right_rect.size.y)


func _update_master_ratio_from_pointer(side: String, pointer_x: float) -> void:
	var viewport_width: float = maxf(get_viewport_rect().size.x, 1.0)
	var normalized: float = pointer_x / viewport_width
	var left_active: bool = not left_tree.is_empty()
	var right_active: bool = not right_tree.is_empty()
	if left_active and right_active:
		normalized = 1.0 - (normalized * 2.0) if side == "left" else (normalized * 2.0) - 1.0
	elif side == "left":
		normalized = 1.0 - normalized
	master_ratio = _snapped_master_ratio(clampf(normalized, MASTER_RATIO_MIN, MASTER_RATIO_MAX))
	_refresh_layout()
	_save_layout()


func _snapped_master_ratio(value: float) -> float:
	for snap_point: float in MASTER_RATIO_SNAP_POINTS:
		if absf(value - snap_point) <= 0.03:
			return snap_point
	return value


func _divider_visible(side: String) -> bool:
	return _left_divider.visible if side == "left" else _right_divider.visible


func _default_floating_position(index: int) -> Vector2:
	var viewport_size: Vector2 = get_viewport_rect().size
	var base: Vector2 = viewport_size * Vector2(0.56, 0.16)
	var offset: Vector2 = Vector2(28.0 * index, 24.0 * index)
	return base + offset


func _handle_hotkeys(event: InputEvent) -> void:
	# Character-key hotkeys (f/p/k) must never fire while the user is typing
	# into a text field — the quest board (#118) introduces the panel
	# framework's first in-panel text-entry form, which first exposes this
	# pre-existing latent hazard (PanelManager._handle_hotkeys runs in
	# _input(), before GUI focus consumes the key in _gui_input). Ctrl-chord
	# and non-character actions below are left ungated, matching prior
	# behavior.
	# While the pointer sits over a terminal or scroll body, every keystroke
	# belongs to the agent's tmux session. Escape must forward, not close the
	# panel, so every hotkey stands down until the pointer leaves the body.
	# F2 (#175): the orb flock gates hotkeys the same way KeyPassthrough
	# does, for the same reason — while a flyout is open or a drag is live,
	# a panel hotkey must not fire underneath it.
	if KeyPassthrough.hover_active or OrbFlock.suspend_hotkeys:
		return
	var typing: bool = _focus_owner_accepts_text()
	if event.is_action_pressed("panel_fullscreen") and not typing and _active_panel != null:
		_active_panel.toggle_fullscreen()
		get_viewport().set_input_as_handled()
	elif event.is_action_pressed("ui_cancel"):
		if _fullscreen_panel != null:
			_restore_fullscreen(_fullscreen_panel)
		elif _active_panel != null:
			close_panel(_active_panel.panel_id)
		get_viewport().set_input_as_handled()
	elif event.is_action_pressed("hide_all_panels"):
		_toggle_panel_visibility()
		get_viewport().set_input_as_handled()
	elif event.is_action_pressed("reset_panel_layout"):
		reset_layout()
		get_viewport().set_input_as_handled()
	elif event.is_action_pressed("toggle_panel_menu") and not typing:
		_toggle_panel_menu()
		get_viewport().set_input_as_handled()
	elif event.is_action_pressed("toggle_quest_board") and not typing:
		_toggle_quest_board()
		get_viewport().set_input_as_handled()
	elif event.is_action_pressed("toggle_terminal"):
		# Do not steal Ctrl+T away from a focused live-PTY terminal: a shell,
		# tmux, or REPL running inside it may itself bind Ctrl+T (e.g. a
		# remapped tmux prefix). Leave the event unhandled so it falls
		# through to Control._gui_input on the focused Terminal node instead
		# of being swallowed here and flipping the panel back to "scroll".
		if not _focus_owner_is_live_terminal():
			_toggle_active_panel_terminal_mode()
			get_viewport().set_input_as_handled()


## True when the viewport's current keyboard focus owner is (or is nested
## inside) a godot-xterm "Terminal" Control — i.e. the user is actively
## focused on a live PTY terminal and typed keystrokes, including Ctrl+T,
## should reach it rather than being intercepted as a global hotkey.
## Walks the ancestor chain because godot-xterm's Terminal may itself be a
## container whose internal child receives GUI focus.
func _focus_owner_is_live_terminal() -> bool:
	var viewport: Viewport = get_viewport()
	if viewport == null:
		return false
	var focus_owner: Control = viewport.gui_get_focus_owner()
	var node: Node = focus_owner
	while node != null:
		if node.get_class() == "Terminal":
			return true
		node = node.get_parent()
	return false


## True when the viewport's current keyboard focus owner is a text-entry
## Control (LineEdit/TextEdit) or a live godot-xterm Terminal — i.e. typed
## characters should reach that widget rather than being intercepted here as
## a global single-key hotkey. Introduced by the quest board (#118), whose
## form fields are the panel framework's first in-panel text entry.
func _focus_owner_accepts_text() -> bool:
	var viewport: Viewport = get_viewport()
	if viewport == null:
		return false
	var focus_owner: Control = viewport.gui_get_focus_owner()
	if focus_owner is LineEdit or focus_owner is TextEdit:
		return true
	return _focus_owner_is_live_terminal()


## Ctrl+T global toggle — flips the currently focused agent scroll panel
## between "scroll" and "terminal" mode, mirroring the Disenchant/Enchant
## buttons. Routes through PanelBase.set_mode() -> mode_changed so mounting
## and mode_preferences persistence happen through the existing _wire_panel
## plumbing. With up to MAX_SCROLL_PANELS scroll panels open at once (#169),
## there is no longer one single "the" scroll panel to fall back to — the
## focused panel is the only unambiguous target, so a non-scroll active panel
## (or no active panel) is simply a no-op.
func _toggle_active_panel_terminal_mode() -> void:
	var panel: PanelBase = _active_panel
	if panel == null or panel.agent_id.is_empty() or not panel.panel_id.begins_with(SCROLL_PANEL_ID):
		return
	panel.set_mode("terminal" if panel.mode == "scroll" else "scroll")


func _on_panel_drag_started(panel: PanelBase) -> void:
	focus_panel(panel)
	if panel.state != PanelBase.PanelState.DOCKED:
		return
	var docked_side: String = panel.dock_side
	_remove_panel_from_trees(panel.panel_id)
	_reparent_preserving_global(panel, _floating_layer)
	panel.set_panel_state(PanelBase.PanelState.UNDOCKING)
	panel.dock_side = ""
	panel.play_undock_animation()
	_refresh_layout()
	_show_preview_for_side(docked_side)


func _on_panel_drag_moved(_panel: PanelBase, rect: Rect2) -> void:
	_show_preview_for_side(_dock_side_for_rect(rect))


func _on_panel_drag_finished(panel: PanelBase, rect: Rect2) -> void:
	var target_side: String = _dock_side_for_rect(rect)
	_show_preview_for_side("")
	if target_side.is_empty():
		panel.set_panel_state(PanelBase.PanelState.FLOATING)
		_save_layout()
		return
	_dock_panel(panel, target_side)


func _dock_panel(panel: PanelBase, side: String) -> void:
	_remove_panel_from_trees(panel.panel_id)
	panel.remember_restore_rect()
	panel.set_panel_state(PanelBase.PanelState.DOCKING)
	if side == "left":
		left_tree.insert_panel(panel)
		_reparent_preserving_global(panel, _left_zone)
	else:
		right_tree.insert_panel(panel)
		_reparent_preserving_global(panel, _right_zone)
	panel.dock_side = side
	_refresh_layout()
	_save_layout()


func _layout_docked_panels() -> void:
	_apply_tree_layout(left_tree, _left_zone)
	_apply_tree_layout(right_tree, _right_zone)


func _apply_tree_layout(tree: DwindleTree, zone: Control) -> void:
	if tree.is_empty():
		return
	var solved: Dictionary = tree.layout(Rect2(Vector2.ZERO, zone.size))
	for panel_id: String in solved:
		if not panels_by_id.has(panel_id):
			continue
		var panel: PanelBase = panels_by_id[panel_id]
		if panel == _fullscreen_panel:
			continue
		if panel.get_parent() != zone:
			_reparent_preserving_global(panel, zone)
		_tween_panel_to_rect(panel, solved[panel_id], true)


func _tween_panel_to_rect(panel: PanelBase, target_rect: Rect2, docked: bool) -> void:
	var tween: Tween = create_tween().set_parallel(true)
	tween.tween_property(panel, "position", target_rect.position, Motion.duration(Motion.REVEAL)).set_trans(Motion.ARRIVE).set_ease(Motion.OUT)
	tween.tween_property(panel, "size", target_rect.size, Motion.duration(Motion.REVEAL)).set_trans(Motion.ARRIVE).set_ease(Motion.OUT)
	if docked:
		tween.finished.connect(func() -> void:
			panel.set_docked(panel.dock_side)
		)


func _dock_side_for_rect(rect: Rect2) -> String:
	var viewport_width: float = get_viewport_rect().size.x
	if rect.position.x <= DOCK_PREVIEW_WIDTH:
		return "left"
	if rect.end.x >= viewport_width - DOCK_PREVIEW_WIDTH:
		return "right"
	return ""


func _show_preview_for_side(side: String) -> void:
	_active_preview_side = side
	_left_preview.visible = side == "left"
	_right_preview.visible = side == "right"


func _remove_panel_from_trees(panel_id: String) -> void:
	left_tree.remove_panel(panel_id)
	right_tree.remove_panel(panel_id)


func _reparent_preserving_global(panel: PanelBase, new_parent: Control) -> void:
	var global_rect: Rect2 = panel.get_global_rect()
	panel.reparent(new_parent)
	panel.global_position = global_rect.position


func _enter_fullscreen(panel: PanelBase) -> void:
	if _fullscreen_panel != null and _fullscreen_panel != panel:
		_restore_fullscreen(_fullscreen_panel)
	panel.previous_state = panel.state
	panel.remember_restore_rect()
	_fullscreen_panel = panel
	_dimmer.visible = true
	_dimmer.color.a = 0.0
	_reparent_preserving_global(panel, _floating_layer)
	panel.set_panel_state(PanelBase.PanelState.FULLSCREEN)
	focus_panel(panel)
	var viewport_rect: Rect2 = get_viewport_rect()
	var tween: Tween = create_tween().set_parallel(true)
	tween.tween_property(_dimmer, "color:a", 0.45, Motion.duration(Motion.REVEAL)).set_trans(Motion.ARRIVE).set_ease(Motion.OUT)
	tween.tween_property(panel, "position", viewport_rect.position, Motion.duration(Motion.REVEAL)).set_trans(Motion.ARRIVE).set_ease(Motion.OUT)
	tween.tween_property(panel, "size", viewport_rect.size, Motion.duration(Motion.REVEAL)).set_trans(Motion.ARRIVE).set_ease(Motion.OUT)


func _restore_fullscreen(panel: PanelBase) -> void:
	if _fullscreen_panel != panel:
		return
	_fullscreen_panel = null
	var tween: Tween = create_tween()
	tween.tween_property(_dimmer, "color:a", 0.0, Motion.duration(Motion.REVEAL)).set_trans(Motion.ARRIVE).set_ease(Motion.OUT)
	tween.finished.connect(func() -> void:
		_dimmer.visible = false
	)
	if panel.previous_state == PanelBase.PanelState.DOCKED and not panel.dock_side.is_empty():
		panel.set_panel_state(PanelBase.PanelState.DOCKED)
		if panel.dock_side == "left":
			_reparent_preserving_global(panel, _left_zone)
		else:
			_reparent_preserving_global(panel, _right_zone)
		_refresh_layout()
		return
	_reparent_preserving_global(panel, _floating_layer)
	panel.set_panel_state(PanelBase.PanelState.FLOATING)
	_tween_panel_to_rect(panel, panel.restore_rect, false)


func _toggle_panel_visibility() -> void:
	_panels_hidden = not _panels_hidden
	for panel_id: String in panels_by_id:
		var panel: PanelBase = panels_by_id[panel_id]
		panel.visible = not _panels_hidden
	if _fullscreen_panel != null:
		_dimmer.visible = not _panels_hidden


func reset_layout() -> void:
	if _fullscreen_panel != null:
		_restore_fullscreen(_fullscreen_panel)
	for panel_id: String in panels_by_id.keys():
		var panel: PanelBase = panels_by_id[panel_id]
		panel.queue_free()
	panels_by_id.clear()
	left_tree = DwindleTree.new("left")
	right_tree = DwindleTree.new("right")
	master_ratio = MASTER_RATIO_DEFAULT
	_active_panel = null
	_panels_hidden = false
	_show_preview_for_side("")
	_dimmer.visible = false
	_refresh_layout()
	_save_layout()


func _open_agent_panel(agent_id: String) -> void:
	open_scroll_panel(agent_id)


## Opens (or focuses) the singleton quest-board panel (#118). Uses an empty
## agent_id deliberately — the quest board is not scoped to any agent, so
## _save_layout()'s `if not agent_id.is_empty()` guard never writes a
## mode_preferences entry for it, and _validated_mode() (which only allows
## "scroll"/"terminal") is never consulted for this panel's mode.
func open_quest_board() -> PanelBase:
	var panel: PanelBase = open_panel(QUEST_BOARD_PANEL_ID, "Quest Board", "", "quest")
	_fit_panel_to_content(panel)
	return panel


## Grows `panel` so its ContentRoot can hold the injected view's minimum
## size (plus the title bar), clamped to the viewport. The quest board's
## form is taller than the 560 px default panel, and without this the form
## overflows the panel body.
func _fit_panel_to_content(panel: PanelBase) -> void:
	if panel == null:
		return
	var content_root: MarginContainer = panel.get_content_root()
	if content_root == null:
		return
	var view: Control = content_root.get_node_or_null("InjectedContent") as Control
	if view == null:
		return
	# ContentRoot anchors full-rect below the title bar; offset_top is the
	# title bar height and stays valid even before the first layout pass.
	var title_h: float = content_root.offset_top
	var needed: Vector2 = view.get_combined_minimum_size()
	var viewport_size: Vector2 = get_viewport_rect().size
	panel.size.y = clampf(maxf(panel.size.y, needed.y + title_h), panel.size.y, viewport_size.y - 40.0)
	panel.position.y = clampf(panel.position.y, 0.0, maxf(0.0, viewport_size.y - panel.size.y))


## F5 Panels Orb — public wrapper so panels_flyout.gd's QUEST BOARD toggle
## mirrors the "toggle_quest_board" hotkey path exactly (_handle_hotkeys
## calls the same private method).
func toggle_quest_board() -> void:
	_toggle_quest_board()


func _toggle_quest_board() -> void:
	if panels_by_id.has(QUEST_BOARD_PANEL_ID):
		close_panel(QUEST_BOARD_PANEL_ID)
	else:
		open_quest_board()


## Reads the keeper's open-panel cap fresh from disk on every call rather than
## caching it in a field. PanelManager and SigilConfigPage are wired
## independently (see that page's OPEN PANELS row) with no signal between
## them, so a cache here would go stale the moment the keeper changes the
## setting without a restart. ConfigFile.load() is one small parse — cheap
## enough to pay on every scroll-panel open.
func _max_scroll_panels() -> int:
	return SigilConfig.load_from_file().max_scroll_panels


## Panel id for `agent_id`'s scroll/terminal panel. Below/at a cap of 1, every
## agent shares the exact same id (SCROLL_PANEL_ID) — the dictionary lookups
## in open_scroll_panel() below then always find "the" existing panel and
## retarget it in place, reproducing T9's original singleton behavior
## byte-for-byte with no separate code path to keep in sync. Above 1, each
## agent gets its own suffixed id so multiple panels coexist in panels_by_id.
func _scroll_panel_id_for_agent(agent_id: String) -> String:
	if _max_scroll_panels() <= 1:
		return SCROLL_PANEL_ID
	return "%s:%s" % [SCROLL_PANEL_ID, agent_id]


## Opens (or retargets/focuses) the spell-scroll panel for `agent_id`. Up to
## SigilConfig.max_scroll_panels may be open at once (#169); clicking an
## agent that already has one open focuses it instead of duplicating, and
## opening a new one past the cap closes the least-recently-focused scroll
## panel first (_evict_scroll_panel_if_at_cap()).
func open_scroll_panel(agent_id: String) -> void:
	var agent_data: BridgeData.AgentData = _get_agent_data(agent_id)
	var title: String = "%s — Spell Scroll" % _agent_title(agent_id, agent_data)
	var preferred_mode: String = _validated_mode(mode_preferences.get(agent_id, "scroll"))
	var panel_id: String = _scroll_panel_id_for_agent(agent_id)
	if panels_by_id.has(panel_id):
		var existing: PanelBase = panels_by_id[panel_id]
		if existing.agent_id == agent_id:
			focus_panel(existing)
			return
		# Only reachable at cap 1, where panel_id is the bare shared
		# SCROLL_PANEL_ID and this is a different agent's panel — retarget it
		# in place instead of closing, so the singleton case never pays a
		# close+reopen slide animation for what looks to the keeper like a
		# single panel being repointed.
		existing.agent_id = agent_id
		existing.set_panel_title(title)
		# "terminal" is now a legitimate mode (T10) alongside "scroll", so a
		# per-agent preference is honored here instead of being force-reset —
		# validated against {scroll, terminal} so a stray invalid
		# mode_preferences value still can't blank the panel to the generic
		# placeholder (see _validated_mode). A mode flip already routes
		# through PanelContentRouter.mount() (via the mode_changed handler in
		# _wire_panel), which re-instantiates the view scoped to the new
		# agent — swap_agent() below only needs to run when the mode stayed
		# the same and the existing view instance must be retargeted in place.
		var mode_changed: bool = existing.mode != preferred_mode
		if mode_changed:
			existing.set_mode(preferred_mode)
		else:
			var view: Node = existing.get_content_root().get_node_or_null("InjectedContent")
			if view != null and view.has_method("swap_agent"):
				view.call("swap_agent", agent_data)
		if preferred_mode == "scroll":
			existing.on_animation_hook(&"rescroll")
		focus_panel(existing)
		_save_layout()
		return
	_evict_scroll_panel_if_at_cap()
	var panel: PanelBase = open_panel(panel_id, title, agent_id, preferred_mode)
	if panel.mode != preferred_mode:
		# Same validated-preference honoring as above, for the fresh-open path.
		panel.set_mode(preferred_mode)
	_place_scroll_panel(panel)


## Closes the least-recently-focused open scroll panel when opening one more
## would exceed the keeper's cap. No-op below the cap, and a no-op if nothing
## is open yet (both fall out of the size check naturally). Runs BEFORE the
## new panel is created, so a cap of N never briefly holds N+1 panels.
func _evict_scroll_panel_if_at_cap() -> void:
	var cap: int = _max_scroll_panels()
	var open_ids: Array[String] = []
	for panel_id: String in _scroll_focus_order:
		if panels_by_id.has(panel_id):
			open_ids.append(panel_id)
	# Evicts in a LOOP, not once: the keeper can lower the cap in sigil
	# config while more panels than the new cap are already open (3 open,
	# cap dropped to 1). A single close would then leave cap+1 panels up
	# once the new one opens. Closing oldest-first until there is room for
	# exactly one more converges on the new cap instead.
	var evict_index: int = 0
	while open_ids.size() - evict_index >= cap and evict_index < open_ids.size():
		close_panel(open_ids[evict_index])
		evict_index += 1


## Opens (or retargets/focuses) the scroll panel for `agent_id` and forces it
## into terminal mode (T14 / #119 "Open terminal" context-menu action). Reuses
## open_scroll_panel for creation/targeting/placement/eviction, then flips the
## mode if it isn't already "terminal" — set_mode routes through the existing
## mode_changed -> PanelContentRouter.mount() + mode_preferences persistence,
## so this needs no separate mounting logic.
func open_agent_terminal(agent_id: String) -> void:
	open_scroll_panel(agent_id)
	var panel: PanelBase = panels_by_id.get(_scroll_panel_id_for_agent(agent_id)) as PanelBase
	if panel != null and panel.mode != "terminal":
		panel.set_mode("terminal")


## Validates a mode_preferences value against the known mode set, defaulting
## to "scroll" for anything else (including legacy/garbage values) — the
## original T9 hazard this guards against, now that "terminal" (T10) is a
## second legitimate value alongside "scroll".
func _validated_mode(value: String) -> String:
	if value == "scroll" or value == "terminal":
		return value
	return "scroll"


## Sizes/places the scroll panel at the right ~40% of the viewport and slides
## it in from off the right edge, composing over PanelBase's own materialize
## fade/scale (already playing from _ready()). When other scroll panels are
## already open (#169, up to MAX_SCROLL_PANELS), this one's rect is cascaded
## via PanelManagerMath.tile_scroll_rect() by its position in
## _scroll_focus_order so simultaneously open panels do not perfectly overlap.
func _place_scroll_panel(panel: PanelBase) -> void:
	var viewport_size: Vector2 = get_viewport_rect().size
	# Width/height come from the keeper's sigil config (read fresh, same
	# reasoning as _max_scroll_panels): they set where a panel OPENS, and
	# PanelBase's drag-resize still applies on top. The min-open-width floor
	# still wins so a narrow configured width can never wrap the terminal
	# below SCROLL_MIN_COLUMNS.
	var config: SigilConfig = SigilConfig.load_from_file()
	var width: float = maxf(_scroll_min_open_width(), maxf(panel.custom_minimum_size.x, viewport_size.x * config.scroll_width_ratio))
	var height: float = viewport_size.y * config.scroll_height_ratio
	var cascade_index: int = maxi(_scroll_focus_order.find(panel.panel_id), 0)
	var target_rect: Rect2 = PanelManagerMath.tile_scroll_rect(viewport_size, width, cascade_index, SCROLL_CASCADE_OFFSET, height)
	panel.set_floating_at(target_rect)
	panel.position = Vector2(viewport_size.x + 24.0, target_rect.position.y)
	var tween: Tween = create_tween()
	tween.tween_property(panel, "position:x", target_rect.position.x, Motion.duration(Motion.REVEAL)) \
		.set_trans(Motion.ARRIVE).set_ease(Motion.OUT)
	# open_panel() already ran _save_layout() once, but that captured the
	# panel's pre-placement default rect (before set_floating_at()/the slide
	# above ran). Re-save once the slide-in tween settles at target_rect so
	# the persisted layout reflects the actual right-anchored placement
	# instead of the stale default floating rect.
	tween.finished.connect(_save_layout)


## The scroll panel's default open width, wide enough that
## SCROLL_MIN_COLUMNS of the terminal's monospace font render without
## wrapping. Measures the font's actual character advance rather than
## assuming one, so the width tracks the real glyph metrics on this system.
## Only feeds the DEFAULT width in _place_scroll_panel — a keeper who
## resizes the panel afterward is bound only by panel_base.gd's
## _scaled_minimum_size floor, not by this column count.
func _scroll_min_open_width() -> float:
	var font: SystemFont = SystemFont.new()
	font.font_names = PackedStringArray(["Monospace", "DejaVu Sans Mono", "Courier New", "Consolas"])
	font.allow_system_fallback = true
	var sample: String = "M".repeat(SCROLL_MIN_COLUMNS)
	var advance_total: float = font.get_string_size(
		sample, HORIZONTAL_ALIGNMENT_LEFT, -1.0, SCROLL_TERMINAL_FONT_SIZE
	).x
	return advance_total + SCROLL_CHROME_PADDING_PX


## Builds the human title for an agent-scoped panel: fantasy name plus the
## provider when the bridge knows them, otherwise a shortened id. The raw
## UUID never reaches a title bar.
func _agent_title(agent_id: String, agent_data: BridgeData.AgentData) -> String:
	if agent_data == null:
		return agent_id.left(8)
	var shown: String = agent_data.display_name()
	if shown == agent_id:
		shown = agent_id.left(8)
	if not agent_data.provider.is_empty():
		shown += " · " + agent_data.provider
	return shown


func _get_agent_data(agent_id: String) -> BridgeData.AgentData:
	if agent_id.is_empty():
		return null
	if _agent_list.has(agent_id):
		return _agent_list[agent_id]
	if _bridge_manager != null and _bridge_manager.has_method("get_agent"):
		return _bridge_manager.call("get_agent", agent_id)
	return null


func _toggle_panel_menu() -> void:
	if _panel_menu_popup.visible:
		_panel_menu_popup.hide()
		return
	_rebuild_panel_menu()
	_panel_menu_popup.popup(Rect2i(Vector2i(get_viewport_rect().size.x - 300, 48), Vector2i(280, 320)))


func _rebuild_panel_menu() -> void:
	_panel_menu_list.clear()
	var agent_ids: Array[String] = []
	for agent_id: String in _agent_list:
		agent_ids.append(agent_id)
	agent_ids.sort()
	for agent_id: String in agent_ids:
		# The list shows the human title. The raw id rides along as item
		# metadata so selection still targets the exact agent.
		var item_index: int = _panel_menu_list.add_item(_agent_title(agent_id, _agent_list[agent_id]), TowerIcons.texture(_agent_list[agent_id].provider))
		_panel_menu_list.set_item_metadata(item_index, agent_id)


func _on_panel_menu_item_selected(index: int) -> void:
	var agent_id: String = String(_panel_menu_list.get_item_metadata(index))
	_panel_menu_popup.hide()
	_open_agent_panel(agent_id)


func _on_agent_registered(agent_data: BridgeData.AgentData) -> void:
	_agent_list[agent_data.id] = agent_data
	_rebuild_panel_menu()


func _on_agent_deregistered(agent_id: String) -> void:
	_agent_list.erase(agent_id)
	_rebuild_panel_menu()


func _save_layout() -> void:
	if _restoring_layout:
		return
	var floating: Array[Dictionary] = []
	var panels: Array[Dictionary] = []
	for panel_id: String in panels_by_id:
		var panel: PanelBase = panels_by_id[panel_id]
		if not panel.agent_id.is_empty():
			mode_preferences[panel.agent_id] = panel.mode
		panels.append({
			"panel_id": panel.panel_id,
			"agent_id": panel.agent_id,
			"title": panel.panel_title,
			"mode": panel.mode,
		})
		if panel.dock_side.is_empty():
			var layout_rect: Rect2 = Rect2(panel.position, panel.size)
			if panel.state == PanelBase.PanelState.FULLSCREEN:
				layout_rect = panel.restore_rect
			floating.append({
				"panel_id": panel.panel_id,
				"mode": panel.mode,
				"position": [layout_rect.position.x, layout_rect.position.y],
				"size": [layout_rect.size.x, layout_rect.size.y],
			})
	var data: Dictionary = {
		"master_ratio": master_ratio,
		"left_zone": left_tree.serialize(),
		"right_zone": right_tree.serialize(),
		"floating": floating,
		"panels": panels,
		"mode_preferences": mode_preferences.duplicate(true),
	}
	_layout_persistence.save(data)


func _restore_layout() -> void:
	var data: Dictionary = _layout_persistence.load()
	if data.is_empty():
		return
	_restoring_layout = true
	mode_preferences = data.get("mode_preferences", {}).duplicate(true)
	master_ratio = data.get("master_ratio", MASTER_RATIO_DEFAULT)
	var floating_by_id: Dictionary = {}
	for entry: Dictionary in data.get("floating", []):
		floating_by_id[entry.get("panel_id", "")] = entry
	# Drop any saved panel whose agent_id names an agent that no longer exists
	# (server restarted with a fresh roster, etc.) — restoring it would open a
	# dead-content agent panel. _agent_list is already populated from
	# get_registered_agents() above in _ready() by the time this runs.
	# Reuses the same filter capture_arrangement()/restore_arrangement() use
	# for F5 presets, so "skip a banished agent on restore" is one tested rule
	# (PanelManagerMath.filter_arrangement_for_agents) instead of two.
	var known_agent_ids: Array = _agent_list.keys()
	var filtered_panels: Dictionary = filter_arrangement_for_agents(
		{"panels": data.get("panels", [])}, known_agent_ids
	)
	for entry: Variant in filtered_panels.get("panels", []):
		var panel_entry: Dictionary = entry as Dictionary
		var panel_id: String = panel_entry.get("panel_id", "")
		if panel_id.is_empty():
			continue
		var agent_id: String = panel_entry.get("agent_id", "")
		if not agent_id.is_empty():
			mode_preferences[agent_id] = panel_entry.get("mode", mode_preferences.get(agent_id, "scroll"))
		var panel: PanelBase = open_panel(
			panel_id,
			panel_entry.get("title", panel_id),
			agent_id,
			panel_entry.get("mode", "scroll")
		)
		if floating_by_id.has(panel_id):
			var floating_entry: Dictionary = floating_by_id[panel_id]
			var position_values: Array = floating_entry.get("position", [panel.position.x, panel.position.y])
			var size_values: Array = floating_entry.get("size", [panel.size.x, panel.size.y])
			panel.position = Vector2(position_values[0], position_values[1])
			panel.size = Vector2(size_values[0], size_values[1])
			panel.set_panel_state(PanelBase.PanelState.FLOATING)
	var panels_lookup: Dictionary = {}
	for panel_id: String in panels_by_id:
		panels_lookup[panel_id] = panels_by_id[panel_id]
	left_tree.restore(data.get("left_zone", null), panels_lookup)
	right_tree.restore(data.get("right_zone", null), panels_lookup)
	for panel_id: String in left_tree.panel_ids():
		if panels_by_id.has(panel_id):
			panels_by_id[panel_id].dock_side = "left"
	for panel_id: String in right_tree.panel_ids():
		if panels_by_id.has(panel_id):
			panels_by_id[panel_id].dock_side = "right"
	_restoring_layout = false


## F5 Panels Orb — captures the current floating panel arrangement as
## {"panels": [{panel_id, agent_id, title, mode, position, size}, ...]},
## reusing the same restore_rect serialization _save_layout() already builds
## for its "floating" block (per the spec's technical plan). Docked panels
## are left out: a preset replays the freeform floating case, matching the
## GRID/FOCUS built-ins below.
func capture_arrangement() -> Dictionary:
	var panels: Array[Dictionary] = []
	for panel_id: String in panels_by_id:
		var panel: PanelBase = panels_by_id[panel_id]
		if not panel.dock_side.is_empty():
			continue
		var layout_rect: Rect2 = Rect2(panel.position, panel.size)
		if panel.state == PanelBase.PanelState.FULLSCREEN:
			layout_rect = panel.restore_rect
		panels.append({
			"panel_id": panel.panel_id,
			"agent_id": panel.agent_id,
			"title": panel.panel_title,
			"mode": panel.mode,
			"position": [layout_rect.position.x, layout_rect.position.y],
			"size": [layout_rect.size.x, layout_rect.size.y],
		})
	return {"panels": panels}


## Drops any arrangement entry whose agent_id names an agent absent from
## `known_agent_ids`. An empty agent_id (the quest board, say) always
## survives, since it names no agent. Delegates to PanelManagerMath, an
## autoload-free script, so the "restore skips a banished agent without
## error" rule is testable headlessly (tests/layout_presets_test.gd) without
## preloading this file's own autoload-bound OrbFlock reference.
static func filter_arrangement_for_agents(arrangement: Dictionary, known_agent_ids: Array) -> Dictionary:
	return PanelManagerMath.filter_arrangement_for_agents(arrangement, known_agent_ids)


## Restores a captured (or preset) arrangement, opening or moving each panel
## to its saved position and size. Entries naming a banished agent are
## dropped first (filter_arrangement_for_agents), so a missing agent is
## skipped without error rather than opening a broken panel.
func restore_arrangement(arrangement: Dictionary) -> void:
	var known_agent_ids: Array = []
	for agent_id: String in _agent_list:
		known_agent_ids.append(agent_id)
	var filtered: Dictionary = filter_arrangement_for_agents(arrangement, known_agent_ids)
	for entry: Variant in filtered.get("panels", []):
		var panel_entry: Dictionary = entry as Dictionary
		var panel_id: String = panel_entry.get("panel_id", "")
		if panel_id.is_empty():
			continue
		var panel: PanelBase = open_panel(
			panel_id,
			panel_entry.get("title", panel_id),
			panel_entry.get("agent_id", ""),
			panel_entry.get("mode", "scroll")
		)
		var position_values: Array = panel_entry.get("position", [panel.position.x, panel.position.y])
		var size_values: Array = panel_entry.get("size", [panel.size.x, panel.size.y])
		panel.dock_side = ""
		panel.position = Vector2(position_values[0], position_values[1])
		panel.size = Vector2(size_values[0], size_values[1])
		panel.set_panel_state(PanelBase.PanelState.FLOATING)
	_save_layout()


## Applies a layout preset by name. GRID and FOCUS are the built-in
## procedural layouts computed fresh against the current viewport; any other
## name looks up a keeper-saved custom preset in LayoutPresets and restores
## it via restore_arrangement (which already skips a banished agent).
func apply_named_preset(preset_name: String) -> void:
	match preset_name:
		GRID_PRESET_NAME:
			_apply_grid_layout()
		FOCUS_PRESET_NAME:
			_apply_focus_layout()
		_:
			var presets: LayoutPresets = LayoutPresets.load_from_file()
			if presets.has_preset(preset_name):
				restore_arrangement(presets.get_preset(preset_name))


## Saves the current arrangement under `preset_name` in LayoutPresets,
## persisted to user://orki_settings.cfg's [layouts] section.
func save_named_preset(preset_name: String) -> void:
	var presets: LayoutPresets = LayoutPresets.load_from_file()
	presets.set_preset(preset_name, capture_arrangement())
	presets.save_to_file()


## Names of every keeper-saved custom preset (GRID/FOCUS excluded — those
## are always available and are not stored in LayoutPresets).
func custom_preset_names() -> Array:
	return LayoutPresets.load_from_file().preset_names()


## GRID: tiles every open, undocked (floating) panel into an even grid
## across the viewport. Docked panels are left out, matching
## capture_arrangement()'s own docked-panel exclusion — a preset replays the
## freeform floating case, not the dock layout. Deterministic panel order
## (sorted ids) keeps repeated calls stable for the same open panel set.
func _apply_grid_layout() -> void:
	var viewport_size: Vector2 = get_viewport_rect().size
	var ids: Array = panels_by_id.keys().filter(
		func(id: Variant) -> bool: return (panels_by_id[id] as PanelBase).dock_side.is_empty()
	)
	ids.sort()
	var count: int = ids.size()
	if count == 0:
		return
	var columns: int = mini(GRID_COLUMNS, count)
	var rows: int = ceili(float(count) / float(columns))
	var cell_w: float = (viewport_size.x - GRID_PADDING * float(columns + 1)) / float(columns)
	var cell_h: float = (viewport_size.y - GRID_PADDING * float(rows + 1)) / float(rows)
	for i: int in range(count):
		var panel: PanelBase = panels_by_id[ids[i]]
		var col: int = i % columns
		var row: int = i / columns
		panel.dock_side = ""
		panel.position = Vector2(GRID_PADDING + float(col) * (cell_w + GRID_PADDING), GRID_PADDING + float(row) * (cell_h + GRID_PADDING))
		panel.size = Vector2(cell_w, cell_h)
		panel.set_panel_state(PanelBase.PanelState.FLOATING)
	_save_layout()


## FOCUS: the scroll panel (or, absent one, the first panel) takes a wide
## right-anchored column; every other open panel stacks in a rail on the
## left.
func _apply_focus_layout() -> void:
	var viewport_size: Vector2 = get_viewport_rect().size
	var ids: Array = panels_by_id.keys()
	ids.sort()
	if ids.is_empty():
		return
	var focus_id: String = _most_recent_scroll_panel_id()
	if focus_id.is_empty() or not panels_by_id.has(focus_id):
		focus_id = ids[0]
	var focus_width: float = viewport_size.x * FOCUS_WIDTH_RATIO
	var rail_width: float = viewport_size.x - focus_width
	var focus_panel_ref: PanelBase = panels_by_id[focus_id]
	focus_panel_ref.dock_side = ""
	focus_panel_ref.position = Vector2(rail_width, 0.0)
	focus_panel_ref.size = Vector2(focus_width, viewport_size.y)
	focus_panel_ref.set_panel_state(PanelBase.PanelState.FLOATING)
	var rail_ids: Array = ids.filter(func(id: Variant) -> bool: return id != focus_id)
	var rail_count: int = rail_ids.size()
	if rail_count > 0:
		var rail_cell_h: float = viewport_size.y / float(rail_count)
		for i: int in range(rail_count):
			var panel: PanelBase = panels_by_id[rail_ids[i]]
			panel.dock_side = ""
			panel.position = Vector2(0.0, float(i) * rail_cell_h)
			panel.size = Vector2(rail_width, rail_cell_h)
			panel.set_panel_state(PanelBase.PanelState.FLOATING)
	_save_layout()
