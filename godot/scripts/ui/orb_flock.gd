extends Control

## OrbFlock — F2 (#175) HUD control replacing the flat SummonBar toolbar
## with three draggable, dockable orbs (Grimoire, Panels, Power). Owns the
## drag/flick/dock state machine and delegates all spring, momentum,
## ricochet, and stack-offset math to OrbPhysics (orb_physics.gd), which
## stays pure and node-free so it is headlessly tested on its own
## (tests/orb_physics_test.gd). This script only wires that math to Orb
## (orb.gd) child controls and to the expand/collapse/flyout UI.
##
## State machine:
##   DOCKED    — flock rests as a stacked deck against a screen edge.
##   DRAGGING  — the pointer holds an orb; the flock chases it with a
##               chained trail (each trailing orb eases toward the one
##               ahead of it, per Must-Have "drag with chained trail").
##   FLYING    — released with velocity: momentum carries the flock, top
##               and bottom edges ricochet, then it springs into DOCKED
##               once the momentum bleeds off.
##   OPEN      — a tap expanded the flock into a horizontal row; the active
##               orb's flyout Control shows below the row.
##
## Flyout registration API (F3/F4/F5 plug in without touching this file):
##   register_flyout(orb_id: String, control: Control) -> void
## The Grimoire flyout (grimoire_flyout.gd) is a child scene node under this
## node; see main.tscn, where it is registered in _ready() the same way the
## F2-era interim SummonBar panel used to be.

class_name OrbFlock

const Motion = preload("res://scripts/autoload/ui_motion.gd")

enum State { DOCKED, DRAGGING, FLYING, OPEN }

## True while a flyout is open or a drag is live. PanelManager reads this
## the same way it already reads KeyPassthrough.hover_active: a hotkey gate
## a second, independent system can set, so an open flyout or a live drag
## cannot lose a keystroke to a panel action underneath it.
static var suspend_hotkeys: bool = false

const ORB_DEFS: Array[Dictionary] = [
	{"id": "grimoire", "color": Color("#c9a227"), "tooltip": "Grimoire, summoning and sigils."},
	{"id": "panels", "color": Color("#6fb8a8"), "tooltip": "Panels, scrolls, quests, layouts."},
	{"id": "power", "color": Color("#a4443a"), "tooltip": "Power, restart, banish, settings."},
]

# Doubled from the pre-2x base resolution (960x540 design reference) to
# match the doubled project.godot viewport (see defect 3, epic 169).
const ORB_RADIUS: float = 52.0
const ORB_SPACING_PX: float = 128.0
const ROW_TOP_MARGIN_PX: float = 48.0
const FLYOUT_TOP_MARGIN_PX: float = 24.0
const FLYOUT_DEFAULT_SIZE: Vector2 = Vector2(840.0, 440.0)
const DRAG_THRESHOLD_PX: float = 12.0
const MAX_FLICK_SPEED: float = 4400.0
const FLICK_MIN_SPEED: float = 80.0
const CHASE_RATE: float = 14.0

## Idle bob (keeper feedback, item 4c): a slow vertical sine applied to each
## DOCKED orb's drawn position only — never to _trail_positions, which stays
## the physics/dock-math truth _apply_positions and _snap_dock_positions
## read. Doubled alongside every other screen-space UI size in this file
## (see ORB_RADIUS's doc-comment) from the pre-2x base of 3px.
const DOCK_BOB_AMPLITUDE_PX: float = 6.0
## Per-orb phase stagger so the stack does not bob in lockstep.
const DOCK_BOB_PHASE_STEP: float = 0.9

## Dock-to-row and row-to-dock transition timing. The open uses a back
## ease so orbs land with a small overshoot. The collapse is a plain
## cubic ease out. The flyout fades in after the row starts moving.
const FLYOUT_RISE_PX: float = 20.0

var _orbs: Array[Orb] = []
var _flyouts: Dictionary = {}
var _flyout_host: Control
var _row_rect: Rect2 = Rect2()
var _flyout_rect: Rect2 = Rect2()

var _state: State = State.DOCKED
var _edge: OrbPhysics.Edge = OrbPhysics.Edge.BOTTOM
var _dock_height: float = 0.0
var _lead_position: Vector2 = Vector2.ZERO
var _velocity: Vector2 = Vector2.ZERO
var _trail_positions: Array[Vector2] = []

var _transition_tween: Tween

var _dragging_orb_index: int = -1
var _has_dragged: bool = false
var _drag_start_position: Vector2 = Vector2.ZERO
var _drag_previous_position: Vector2 = Vector2.ZERO
var _drag_previous_time: float = 0.0

var _flyout_reveal: Tween
var _active_flyout_id: String = ""

## Accumulates while DOCKED, driving the idle bob (item 4c).
var _bob_time: float = 0.0
## The release-position axis value along the current dock edge (screen y for
## LEFT/RIGHT, screen x for BOTTOM), fed to OrbPhysics.edge_dock_anchor().
## -1.0 means "never released yet" — _snap_dock_positions() then centers the
## dock instead of clamping toward a stale zero, keeping the boot dock at
## bottom-center (item 4a).
var _dock_release_along_edge: float = -1.0


func _ready() -> void:
	# suspend_hotkeys is a static var, so it survives change_scene_to_file
	# (see the class doc-comment). A scene that quits to title while a flyout
	# still holds it true would otherwise gate every hotkey forever after
	# re-entering the tower. Reset it here so a fresh OrbFlock always starts
	# from a clean gate, regardless of what the previous scene left behind.
	suspend_hotkeys = false
	set_anchors_preset(Control.PRESET_FULL_RECT)
	mouse_filter = Control.MOUSE_FILTER_IGNORE
	_flyout_host = Control.new()
	_flyout_host.name = "FlyoutHost"
	_flyout_host.mouse_filter = Control.MOUSE_FILTER_STOP
	_flyout_host.visible = false
	add_child(_flyout_host)

	for def: Dictionary in ORB_DEFS:
		var orb: Orb = Orb.new()
		orb.name = "Orb_" + String(def["id"])
		orb.orb_id = String(def["id"])
		orb.accent_color = def["color"]
		orb.orb_radius = ORB_RADIUS
		orb.tooltip_text = String(def["tooltip"])
		orb.press_started.connect(_on_orb_press_started)
		orb.press_moved.connect(_on_orb_press_moved)
		orb.press_ended.connect(_on_orb_press_ended)
		add_child(orb)
		_orbs.append(orb)
		_trail_positions.append(Vector2.ZERO)

	_dock_height = get_viewport_rect().size.y * 0.5
	_snap_dock_positions()
	get_viewport().size_changed.connect(_on_viewport_resized)

	# Grimoire Summoning (F3) — the sigil grid and placement-mode controller
	# lives as a child scene node (see main.tscn).
	var grimoire_flyout: Node = get_node_or_null("GrimoireFlyout")
	if grimoire_flyout is Control:
		register_flyout("grimoire", grimoire_flyout as Control)

	# Power Controls (F4) — Banish All, Restart, Settings, Quit to title.
	var power_flyout: Node = get_node_or_null("PowerFlyout")
	if power_flyout is Control:
		register_flyout("power", power_flyout as Control)

	# Panels Orb and Restyle (F5) — agent list, quest board/minimap toggles,
	# and layout presets, hosted in the flyout the same way as the two above.
	var panels_flyout: Node = get_node_or_null("PanelsFlyout")
	if panels_flyout is Control:
		register_flyout("panels", panels_flyout as Control)


## Registers `control` as the flyout panel for `orb_id`. The control is
## reparented under this flock's flyout host and hidden until that orb's
## flyout is the active one. Safe to call before or after _ready() runs on
## the flock, and safe to call more than once for the same orb_id (the
## later registration replaces the earlier one).
func register_flyout(orb_id: String, control: Control) -> void:
	if _flyouts.has(orb_id) and _flyouts[orb_id] != control:
		var old: Control = _flyouts[orb_id]
		if old.get_parent() == _flyout_host:
			_flyout_host.remove_child(old)
	_flyouts[orb_id] = control
	if control.get_parent() != _flyout_host:
		if control.get_parent() != null:
			control.get_parent().remove_child(control)
		_flyout_host.add_child(control)
	control.visible = (_state == State.OPEN and _active_flyout_id == orb_id)


func _process(delta: float) -> void:
	match _state:
		State.DRAGGING:
			_update_chain(delta)
			_apply_positions()
		State.FLYING:
			_update_flying(delta)
			_update_chain(delta)
			_apply_positions()
		State.DOCKED:
			if Motion.reduced():
				return
			_bob_time += delta
			_apply_docked_positions()
		_:
			pass


## Item 4d — the lone-orb bug. Chasing always rooted at index 0 regardless of
## which orb the keeper actually grabbed: dragging a trailing orb wrote
## _lead_position into _trail_positions[0] (via the two callers below), so
## the visible Orb_grimoire (index 0) jumped to the pointer while the orb
## really under the pointer never moved, and on release the flock reformed
## around the wrong anchor, leaving the true dragged orb stranded off to one
## side (see screenshot 12). Chasing now roots at whichever orb is actually
## being dragged (_dragging_orb_index) and cascades outward both ways, so
## every orb — lead or trailing — reunifies the same way once released.
func _update_chain(delta: float) -> void:
	var root: int = _dragging_orb_index if _dragging_orb_index != -1 else 0
	_trail_positions[root] = _lead_position
	var rate: float = clampf(CHASE_RATE * delta, 0.0, 1.0)
	for i in range(root + 1, _trail_positions.size()):
		_trail_positions[i] = _trail_positions[i].lerp(_trail_positions[i - 1], rate)
	for i in range(root - 1, -1, -1):
		_trail_positions[i] = _trail_positions[i].lerp(_trail_positions[i + 1], rate)


## Round 6 keeper feedback — gravity runs continuously from the instant of
## release instead of a momentum phase followed by a spring. Every frame
## re-picks the edge (LEFT/RIGHT/BOTTOM, never TOP, per item 4a) and pulls
## toward it while the flick's momentum still carries the flock, so the
## motion reads as one smooth arc with no mid-air pause.
func _update_flying(delta: float) -> void:
	var viewport_size: Vector2 = get_viewport_rect().size
	var result: Dictionary = OrbPhysics.glide_step(_lead_position, _velocity, delta, viewport_size, ORB_RADIUS, OrbPhysics.DEFAULT_RICOCHET_FRACTION)
	_lead_position = result["position"]
	_velocity = result["velocity"]
	_edge = result["edge"]
	if result["settled"]:
		_dock_release_along_edge = OrbPhysics.dock_release_coordinate(_edge, _lead_position)
		_dock_height = _lead_position.y
		_set_state(State.DOCKED)


func _apply_positions() -> void:
	for i in _orbs.size():
		_orbs[i].position = _trail_positions[i] - Vector2(ORB_RADIUS, ORB_RADIUS)


## Idle bob (item 4c): draws each DOCKED orb offset from its stored
## _trail_positions entry by a per-orb sine, without touching
## _trail_positions itself. _snap_dock_positions() and stack_offset() keep
## reading the un-bobbed dock position, so the bob is purely visual. Skipped
## while the collapse-to-dock tween is still running — that tween owns
## `position` directly (_move_orbs_to), and a per-frame bob write here would
## fight it and cut the animation short.
func _apply_docked_positions() -> void:
	if _transition_tween != null and _transition_tween.is_valid() and _transition_tween.is_running():
		return
	for i in _orbs.size():
		var phase: float = float(i) * DOCK_BOB_PHASE_STEP
		var bob: float = sin((_bob_time * TAU / Motion.DOCK_BOB_PERIOD) + phase) * DOCK_BOB_AMPLITUDE_PX
		_orbs[i].position = _trail_positions[i] - Vector2(ORB_RADIUS, ORB_RADIUS) + Vector2(0.0, bob)


func _snap_dock_positions(animate: bool = false) -> void:
	var viewport_size: Vector2 = get_viewport_rect().size
	# Item 4a — before the first release, there is no recorded dock
	# coordinate yet, so the boot dock stays bottom-center (per the keeper's
	# rule) rather than clamping toward a stale zero on the BOTTOM edge.
	var along_edge: float = (
		_dock_release_along_edge if _dock_release_along_edge >= 0.0
		else viewport_size.x * 0.5
	)
	var anchor: Vector2 = OrbPhysics.edge_dock_anchor(_edge, viewport_size, ORB_RADIUS, along_edge)
	var targets: Array[Vector2] = []
	for i in _orbs.size():
		targets.append(anchor + OrbPhysics.stack_offset(i, _edge))
	_move_orbs_to(targets, animate, Motion.duration(Motion.REVEAL), Motion.ARRIVE)
	_lead_position = anchor
	# Lead orb (index 0) draws on top of the stack.
	if _orbs.size() > 0:
		move_child(_orbs[0], _orbs.size() - 1)


func _on_viewport_resized() -> void:
	if _state == State.DOCKED:
		_snap_dock_positions()
	elif _state == State.OPEN:
		_layout_row()


func _on_orb_press_started(orb: Orb, _at_position: Vector2) -> void:
	# Track the pressed orb even while OPEN, so a tap on a non-active orb
	# still reaches _on_orb_press_ended and _on_orb_tapped below. The old
	# early return here left _dragging_orb_index at -1 through the whole
	# press while OPEN, so press_ended's own -1 guard swallowed every tap
	# on Panels or Power once the flock had already expanded.
	_dragging_orb_index = _orbs.find(orb)
	_has_dragged = false
	_drag_start_position = orb.global_position + Vector2(ORB_RADIUS, ORB_RADIUS)
	_drag_previous_position = _drag_start_position
	_drag_previous_time = Time.get_ticks_msec() / 1000.0


func _on_orb_press_moved(orb: Orb, at_position: Vector2) -> void:
	if _dragging_orb_index == -1:
		return
	if _state == State.OPEN:
		# The open row is a fixed layout, not a draggable dock. Ignore
		# motion so a tap-and-slight-wobble on Panels or Power still ends
		# as a tap in _on_orb_press_ended, instead of starting a drag.
		return
	if not _has_dragged:
		if at_position.distance_to(_drag_start_position) < DRAG_THRESHOLD_PX:
			return
		_has_dragged = true
		_set_state(State.DRAGGING)
		# The grabbed orb reads on top of the stack for the whole drag,
		# matching the dock's "lead orb drawn on top" rule (item 4d).
		move_child(_orbs[_dragging_orb_index], _orbs.size() - 1)
	var now: float = Time.get_ticks_msec() / 1000.0
	_drag_previous_position = _lead_position
	_drag_previous_time = now
	_lead_position = at_position
	_trail_positions[_dragging_orb_index] = _lead_position
	_apply_positions()


func _on_orb_press_ended(orb: Orb, at_position: Vector2) -> void:
	if _dragging_orb_index == -1:
		return
	if _has_dragged and Motion.reduced():
		_edge = OrbPhysics.nearest_edge(at_position, get_viewport_rect().size)
		_dock_release_along_edge = OrbPhysics.dock_release_coordinate(_edge, at_position)
		_set_state(State.DOCKED)
		_snap_dock_positions()
	elif _has_dragged:
		var now: float = Time.get_ticks_msec() / 1000.0
		var dt: float = maxf(now - _drag_previous_time, 1.0 / 120.0)
		var velocity: Vector2 = OrbPhysics.flick_velocity(_drag_previous_position, at_position, dt, MAX_FLICK_SPEED)
		_velocity = velocity if velocity.length() >= FLICK_MIN_SPEED else Vector2.ZERO
		_lead_position = at_position
		_trail_positions[_dragging_orb_index] = _lead_position
		_set_state(State.FLYING)
	else:
		_on_orb_tapped(orb)
	_dragging_orb_index = -1
	_has_dragged = false


func _on_orb_tapped(orb: Orb) -> void:
	if _state == State.OPEN:
		if _active_flyout_id == orb.orb_id:
			collapse()
		else:
			_show_flyout(orb.orb_id)
		return
	_expand()


func _expand() -> void:
	_set_state(State.OPEN)
	_layout_row(true)
	_show_flyout(_orbs[0].orb_id if _orbs.size() > 0 else "")


## Opens the flock (if not already OPEN) and shows orb_id's flyout. Lets a
## flyout hand off to a sibling flyout — the Power flyout's SETTINGS action
## (F4) uses this to switch to the Grimoire orb's sigil config page (F3)
## instead of duplicating that page.
func switch_to(orb_id: String) -> void:
	if _state != State.OPEN:
		_set_state(State.OPEN)
		_layout_row(true)
	_show_flyout(orb_id)


func collapse() -> void:
	if _state != State.OPEN:
		return
	_set_state(State.DOCKED)
	_active_flyout_id = ""
	_flyout_host.visible = false
	for id: String in _flyouts.keys():
		(_flyouts[id] as Control).visible = false
	_snap_dock_positions(true)


## Lays out the open row. `animate` tweens each orb from where it stands
## to its row slot; a viewport resize relayout passes false and snaps.
func _layout_row(animate: bool = false) -> void:
	var viewport_size: Vector2 = get_viewport_rect().size
	var count: int = _orbs.size()
	var total_width: float = ORB_SPACING_PX * float(maxi(count - 1, 0))
	var start_x: float = (viewport_size.x - total_width) * 0.5
	var row_y: float = ROW_TOP_MARGIN_PX + ORB_RADIUS
	var targets: Array[Vector2] = []
	for i in count:
		targets.append(Vector2(start_x + ORB_SPACING_PX * float(i), row_y))
	_move_orbs_to(targets, animate, Motion.duration(Motion.REVEAL), Motion.RELEASE)
	_row_rect = Rect2(
		Vector2(start_x - ORB_RADIUS, row_y - ORB_RADIUS),
		Vector2(total_width + ORB_RADIUS * 2.0, ORB_RADIUS * 2.0)
	)


## Moves every orb to its target center. Animated moves share one tween
## (killed and rebuilt on each transition so a fast open-close-open never
## stacks tweens). _trail_positions updates immediately either way, so the
## chain and hit rects always describe the destination, not the flight.
func _move_orbs_to(targets: Array[Vector2], animate: bool, duration: float, trans: Tween.TransitionType) -> void:
	if _transition_tween != null and _transition_tween.is_valid():
		_transition_tween.kill()
	for i in _orbs.size():
		_trail_positions[i] = targets[i]
	if not animate or Motion.reduced():
		for i in _orbs.size():
			_orbs[i].position = targets[i] - Vector2(ORB_RADIUS, ORB_RADIUS)
		return
	_transition_tween = create_tween().set_parallel(true)
	_transition_tween.set_trans(trans).set_ease(Motion.OUT)
	for i in _orbs.size():
		_transition_tween.tween_property(
			_orbs[i], "position", targets[i] - Vector2(ORB_RADIUS, ORB_RADIUS), duration
		)


func _show_flyout(orb_id: String) -> void:
	_active_flyout_id = orb_id
	_flyout_host.visible = true
	var viewport_size: Vector2 = get_viewport_rect().size
	var flyout_size: Vector2 = FLYOUT_DEFAULT_SIZE
	var control: Control = _flyouts.get(orb_id, null)
	if control != null:
		control.visible = true
		if control.size != Vector2.ZERO:
			flyout_size = control.size
	for id: String in _flyouts.keys():
		if id != orb_id:
			(_flyouts[id] as Control).visible = false
	var flyout_top: float = ROW_TOP_MARGIN_PX + ORB_RADIUS * 2.0 + FLYOUT_TOP_MARGIN_PX
	var flyout_left: float = (viewport_size.x - flyout_size.x) * 0.5
	_flyout_host.position = Vector2(flyout_left, flyout_top)
	_flyout_host.size = flyout_size
	_flyout_rect = Rect2(_flyout_host.position, flyout_size)
	if control != null:
		control.position = Vector2.ZERO
	# Fade the flyout in with a small rise while the row settles. The hit
	# rect above already describes the final position, so input stays
	# correct during the fade.
	if _flyout_reveal:
		_flyout_reveal.kill()
	if Motion.reduced():
		_flyout_host.modulate.a = 1.0
		return
	_flyout_host.modulate.a = 0.0
	_flyout_host.position.y = flyout_top + FLYOUT_RISE_PX
	_flyout_reveal = create_tween().set_parallel(true)
	_flyout_reveal.set_trans(Motion.ARRIVE).set_ease(Motion.OUT)
	_flyout_reveal.tween_property(_flyout_host, "modulate:a", 1.0, Motion.duration(Motion.REVEAL))
	_flyout_reveal.tween_property(_flyout_host, "position:y", flyout_top, Motion.duration(Motion.REVEAL))


func _set_state(new_state: State) -> void:
	_state = new_state
	suspend_hotkeys = (new_state == State.OPEN or new_state == State.DRAGGING)


func _input(event: InputEvent) -> void:
	if _state != State.OPEN:
		return
	# The sigil config modal lives on the OverlayLayer, outside _row_rect and
	# _flyout_rect, so without this gate any click on it (including BACK)
	# collapsed the flock and hid the grimoire flyout underneath (round 6
	# keeper feedback). While the modal is open, it owns all input.
	if SigilConfigPage.is_open:
		return
	if event.is_action_pressed("ui_cancel"):
		# GrimoireFlyout's own _unhandled_input cancels an in-flight sigil
		# placement on Escape. _input runs before _unhandled_input, so without
		# this check the flock would collapse (hiding the flyout host) first
		# and steal the event, leaving the drag stuck: _dragging still true,
		# the ghost still drawn, modulate still dimmed. Defer to placement
		# mode and let GrimoireFlyout's own handler cancel it instead.
		if GrimoireFlyout.is_placing:
			return
		collapse()
		get_viewport().set_input_as_handled()
		return
	if event is InputEventMouseButton:
		var mb: InputEventMouseButton = event as InputEventMouseButton
		if not mb.pressed or mb.button_index != MOUSE_BUTTON_LEFT:
			return
		if _row_rect.has_point(mb.position) or _flyout_rect.has_point(mb.position):
			return
		collapse()
		get_viewport().set_input_as_handled()
