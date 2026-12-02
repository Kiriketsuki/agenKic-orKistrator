extends Control

## SpellScrollView â€” parchment-themed output detail view mounted into a
## PanelBase's ContentRoot when the panel is in "scroll" mode. Renders one
## agent's full output history and live stream as sepia ink on aged
## parchment, with a quill-writing reveal animation for new live output.

class_name SpellScrollView

const Motion = preload("res://scripts/autoload/ui_motion.gd")

const CHARS_PER_SEC: float = 60.0
const QUILL_BOB_SPEED: float = 9.0
const QUILL_BOB_AMPLITUDE: float = 0.22
const HISTORY_BACKFILL_LINES: int = 200

## Seconds between visible-pane snapshot polls while the scroll runs in
## snapshot mode. Matches TerminalView.SCREEN_POLL_SECONDS.
const SCREEN_POLL_SECONDS: float = 0.7

## Provider badge ink. Empty key is the fallback.
const PROVIDER_INKS: Dictionary = {
	"claude": {"color": Color(0.55, 0.32, 0.14, 1.0)},
	"gemini": {"color": Color(0.32, 0.42, 0.52, 1.0)},
	"openai": {"color": Color(0.4, 0.4, 0.4, 1.0)},
	"ollama": {"color": Color(0.3, 0.5, 0.3, 1.0)},
	"deepseek": {"color": Color(0.45, 0.25, 0.55, 1.0)},
	"": {"color": Color(0.4, 0.35, 0.3, 1.0)},
}

## Send/Disenchant button chrome (#169 style pass) â€” dark-parchment fill with
## a gold border, the same palette sigil_config_page.gd uses for its own
## panel/border (PANEL_BG_COLOR/PANEL_BORDER_COLOR). Duplicated locally
## rather than shared, matching this codebase's convention of each view
## styling its own Controls in code independently (see
## quest_board_view.gd's _style_line_edit/_style_text_edit). Disenchant is a
## real mode switch (scroll -> raw terminal), not a delete, but it reads to
## the keeper as the "leave" action next to Send's "act" action, so it gets
## a distinct warm ember accent instead of gold â€” the two must never be
## visually interchangeable at a glance.
const ACTION_BUTTON_BG_COLOR: Color = Color(0.075, 0.082, 0.125, 0.985)
const ACTION_BUTTON_HOVER_COLOR: Color = Color(0.118, 0.129, 0.188, 1.0)
const ACTION_BUTTON_PRESSED_COLOR: Color = Color(0.235, 0.196, 0.086, 1.0)
const ACTION_BUTTON_DISABLED_COLOR: Color = Color(0.075, 0.082, 0.125, 0.5)
const ACTION_BUTTON_FONT_COLOR: Color = Color(0.855, 0.867, 0.914, 1.0)
const ACTION_BUTTON_BORDER_WIDTH: int = 2
const ACTION_BUTTON_CORNER_RADIUS: int = 6
const ACTION_BUTTON_MARGIN_H: float = 18.0
const ACTION_BUTTON_MARGIN_V: float = 8.0
const SEND_BUTTON_BORDER_COLOR: Color = Color(0.788, 0.635, 0.153, 1.0)
const DISENCHANT_BUTTON_BORDER_COLOR: Color = Color(0.75, 0.28, 0.16, 1.0)
const DISENCHANT_BUTTON_HOVER_COLOR: Color = Color(0.235, 0.11, 0.08, 1.0)
const DISENCHANT_BUTTON_PRESSED_COLOR: Color = Color(0.32, 0.13, 0.09, 1.0)

@onready var _parchment: ColorRect = $Parchment
@onready var _name_label: Label = $Header/NameLabel
@onready var _provider_badge: Label = $Header/ProviderBadge
@onready var _state_label: Label = $Header/StateLabel
@onready var _history: RichTextLabel = $History
@onready var _quill: TextureRect = $QuillGlyph
@onready var _disenchant_button: Button = $Header/DisenchantButton
@onready var _input_line: LineEdit = $Footer/Input
@onready var _send_button: Button = $Footer/Send

var _panel: PanelBase = null
var _bridge: Node = null
var _agent_id: String = ""
var _signals_connected: bool = false
var _bob_time: float = 0.0
## True from the moment a backfill fetch is issued until its response (or a
## superseding swap_agent()) lands. While true, live output is held in
## _pending_live_chunks instead of being appended directly, so backfilled
## (older) history can never be inserted below live (newer) output that
## raced ahead of it, and the live chunk's quill reveal is never
## short-circuited by the backfill's instant-reveal.
var _backfill_pending: bool = false
var _pending_live_chunks: Array = []
## Snapshot mode. An interactive CLI agent (Claude Code, Gemini CLI) writes to
## its tmux pane and never produces line-oriented output chunks, so the
## backfill comes back empty and the parchment stays blank. In that case the
## scroll polls the same visible-pane snapshot the terminal chat body uses and
## renders it through the sepia parser. The first real output chunk ends
## snapshot mode, because line-oriented history is the better view.
var _snapshot_mode: bool = false
var _snapshot_timer: Timer = null
## True while the pointer sits over the history body, which is the mouse-based
## signal that every keystroke forwards to tmux. See _set_body_hover.
var _body_hover: bool = false


func _ready() -> void:
	_configure_parchment_material()
	_configure_font()
	_quill.visible = false
	_apply_flutter_uniforms()
	if _parchment != null and not _parchment.resized.is_connected(_apply_flutter_uniforms):
		_parchment.resized.connect(_apply_flutter_uniforms)


func _exit_tree() -> void:
	# A view freed mid-hover must not leave the global hotkey gate stuck.
	if _body_hover:
		KeyPassthrough.hover_active = false


func _process(delta: float) -> void:
	if _history == null:
		return
	var total: int = _history.get_total_character_count()
	if _history.visible_characters < total:
		var advance: int = int(ceil(CHARS_PER_SEC * delta))
		_history.visible_characters = mini(_history.visible_characters + advance, total)
		_bob_time += delta * QUILL_BOB_SPEED
		_quill.visible = true
		_quill.rotation = sin(_bob_time) * QUILL_BOB_AMPLITUDE
	elif _quill.visible:
		_quill.visible = false
		_quill.rotation = 0.0
		_bob_time = 0.0


# ---------------------------------------------------------------------------
# Public API
# ---------------------------------------------------------------------------

## Called once by PanelContentRouter right after this view is added to the
## tree. `agent_data` may be null if the agent isn't known yet.
func setup(panel: PanelBase, agent_data: BridgeData.AgentData, bridge: Node) -> void:
	_panel = panel
	_bridge = bridge
	_restyle_close_button()
	_disable_mode_toggle()
	_wire_disenchant_button()
	_style_scroll_buttons()
	_clear_history()
	_apply_agent(agent_data)
	_connect_bridge_signals()
	if _panel != null and not _panel.animation_hook_requested.is_connected(_on_panel_animation_hook):
		_panel.animation_hook_requested.connect(_on_panel_animation_hook)
	_apply_flutter_uniforms()
	_play_unroll_flourish.call_deferred()
	_request_backfill()
	_wire_input_line()


## The scroll carries the same input line as the chat view. Without one, a TUI
## prompt inside the session is unreachable from scroll mode: arrows fall
## through to the tower and move the floor focus instead.
func _wire_input_line() -> void:
	if _input_line == null:
		return
	if not _input_line.text_submitted.is_connected(_on_input_submitted):
		_input_line.text_submitted.connect(_on_input_submitted)
	if _history != null and not _history.mouse_entered.is_connected(_on_history_mouse_entered):
		_history.mouse_entered.connect(_on_history_mouse_entered)
		_history.mouse_exited.connect(_on_history_mouse_exited)
	if _send_button != null and not _send_button.pressed.is_connected(_on_send_pressed):
		_send_button.pressed.connect(_on_send_pressed)
	_input_line.call_deferred("grab_focus")


func _on_send_pressed() -> void:
	if _input_line != null:
		_on_input_submitted(_input_line.text)


func _on_input_submitted(text: String) -> void:
	if text.strip_edges().is_empty() or _bridge == null or _agent_id.is_empty():
		return
	if _bridge.has_method("send_input"):
		# The orchestrator appends Enter, so the CLI receives a submitted line.
		_bridge.call("send_input", _agent_id, text)
	if _input_line != null:
		_input_line.clear()


## Mouse-based key passthrough, the same rule as TerminalView: while the
## pointer sits over the parchment history, EVERY keystroke forwards to the
## agent's tmux session through KeyPassthrough and the PanelBase border turns
## amber. While the pointer sits over the input line, keys edit locally.
func _set_body_hover(hovering: bool) -> void:
	_body_hover = hovering
	KeyPassthrough.hover_active = hovering
	if _panel != null:
		_panel.set_passthrough_active(hovering and not _agent_id.is_empty())
	if _input_line == null:
		return
	if hovering:
		# A focused LineEdit consumes keys before _unhandled_key_input runs.
		_input_line.release_focus()
	else:
		_input_line.grab_focus()


func _on_history_mouse_entered() -> void:
	_set_body_hover(true)


func _on_history_mouse_exited() -> void:
	_set_body_hover(false)


func _unhandled_key_input(event: InputEvent) -> void:
	if not _body_hover or _bridge == null or _agent_id.is_empty():
		return
	var key_name: String = KeyPassthrough.key_name_for(event as InputEventKey)
	if key_name.is_empty():
		return
	if _bridge.has_method("send_key"):
		_bridge.call("send_key", _agent_id, key_name)
	get_viewport().set_input_as_handled()


## Called by PanelManager when the singleton scroll panel is retargeted to a
## different agent (clicking another agent while a scroll is already open).
func swap_agent(agent_data: BridgeData.AgentData) -> void:
	_clear_history()
	_apply_agent(agent_data)
	_request_backfill()


# ---------------------------------------------------------------------------
# Setup helpers
# ---------------------------------------------------------------------------

func _configure_parchment_material() -> void:
	if _parchment == null:
		return
	var material: ShaderMaterial = _parchment.material as ShaderMaterial
	if material == null:
		return
	if material.get_shader_parameter("fibre_noise") == null:
		var noise: FastNoiseLite = FastNoiseLite.new()
		noise.noise_type = FastNoiseLite.TYPE_PERLIN
		noise.frequency = 0.045
		noise.fractal_octaves = 3
		var noise_texture: NoiseTexture2D = NoiseTexture2D.new()
		noise_texture.width = 256
		noise_texture.height = 256
		noise_texture.seamless = true
		noise_texture.noise = noise
		material.set_shader_parameter("fibre_noise", noise_texture)


## T18 (#129) â€” parchment edge flutter. Amplitude arrives in pixels from
## tower.json (panel_flutter_amplitude_px) via PanelBase.get_effect_settings()
## and is converted to the shader's UV units against the parchment's current
## pixel height. Must be re-applied on resize, because the px->UV conversion
## depends on that height. When the panel reports effects disabled (the config
## knob is off, or the panel is in terminal mode) flutter_enabled is set false
## and the shader renders exactly as it did before T18.
func _apply_flutter_uniforms() -> void:
	if _parchment == null:
		return
	var material: ShaderMaterial = _parchment.material as ShaderMaterial
	if material == null:
		return
	var enabled: bool = false
	var amplitude_px: float = PanelFloatMath.DEFAULT_FLUTTER_AMPLITUDE_PX
	var period_sec: float = PanelFloatMath.DEFAULT_BOB_PERIOD_SEC
	if _panel != null:
		var settings: Dictionary = _panel.get_effect_settings()
		enabled = bool(settings["enabled"]) and not Motion.reduced()
		amplitude_px = float(settings["flutter_amplitude_px"])
		period_sec = float(settings["bob_period_sec"])
	var uv_amplitude: float = PanelFloatMath.flutter_uv_amplitude(amplitude_px, _parchment.size.y)
	material.set_shader_parameter("flutter_enabled", enabled and uv_amplitude > 0.0)
	material.set_shader_parameter("flutter_amplitude", uv_amplitude)
	material.set_shader_parameter("flutter_speed", PanelFloatMath.flutter_speed_rad(period_sec))


func _configure_font() -> void:
	var font: SystemFont = SystemFont.new()
	font.font_names = PackedStringArray(["Monospace", "DejaVu Sans Mono", "Courier New", "Consolas"])
	font.allow_system_fallback = true
	_history.add_theme_font_override("normal_font", font)
	_history.add_theme_font_override("bold_font", font)
	_history.add_theme_font_size_override("normal_font_size", 28)
	_history.add_theme_font_size_override("bold_font_size", 28)
	_name_label.add_theme_font_override("font", font)


func _restyle_close_button() -> void:
	if _panel == null:
		return
	var button: Button = _panel.get_close_button()
	if button == null:
		return
	button.icon = TowerIcons.texture("candle")
	button.tooltip_text = "Seal the scroll"
	button.add_theme_color_override("icon_normal_color", Color(0.55, 0.12, 0.1, 1.0))


## The spell scroll is a dedicated panel type, not a generic mode among
## others â€” toggling the shared T8 title bar's Mode button away from
## "scroll" here would persist a non-scroll mode_preferences entry for this
## agent (PanelManager._wire_panel's mode_changed handler) and silently
## replace the scroll with the generic placeholder on the next click,
## for this panel and for any future scroll open for the same agent.
func _disable_mode_toggle() -> void:
	if _panel == null:
		return
	var button: Button = _panel.get_mode_button()
	if button == null:
		return
	button.visible = false
	button.disabled = true


## Disenchant is the scroll's dedicated toggle into "terminal" mode â€” routed
## through the same PanelBase.set_mode() -> mode_changed plumbing the T8
## generic Mode button used, so PanelManager._wire_panel's mode_changed
## handler (mount + persist mode_preferences) applies unchanged.
func _wire_disenchant_button() -> void:
	if _panel == null or _disenchant_button == null:
		return
	if not _disenchant_button.pressed.is_connected(_on_disenchant_pressed):
		_disenchant_button.pressed.connect(_on_disenchant_pressed)


func _on_disenchant_pressed() -> void:
	if _panel != null:
		_panel.set_mode("terminal")


# ---------------------------------------------------------------------------
# Button chrome
# ---------------------------------------------------------------------------

## Styles the Footer/Send and Header/DisenchantButton nodes from
## spell_scroll_view.tscn â€” see the ACTION_BUTTON_*/SEND_BUTTON_*/
## DISENCHANT_BUTTON_* consts' doc-comment for the palette and why Disenchant
## carries a distinct accent from Send.
func _style_scroll_buttons() -> void:
	_style_action_button(_send_button, SEND_BUTTON_BORDER_COLOR, ACTION_BUTTON_HOVER_COLOR, ACTION_BUTTON_PRESSED_COLOR)
	_style_action_button(
		_disenchant_button, DISENCHANT_BUTTON_BORDER_COLOR, DISENCHANT_BUTTON_HOVER_COLOR, DISENCHANT_BUTTON_PRESSED_COLOR
	)


func _style_action_button(button: Button, border_color: Color, hover_bg: Color, pressed_bg: Color) -> void:
	if button == null:
		return
	button.add_theme_stylebox_override("normal", _build_action_button_style(ACTION_BUTTON_BG_COLOR, border_color))
	button.add_theme_stylebox_override("hover", _build_action_button_style(hover_bg, border_color))
	button.add_theme_stylebox_override("pressed", _build_action_button_style(pressed_bg, border_color))
	button.add_theme_stylebox_override("disabled", _build_action_button_style(ACTION_BUTTON_DISABLED_COLOR, border_color))
	button.add_theme_color_override("font_color", ACTION_BUTTON_FONT_COLOR)
	button.add_theme_color_override("font_hover_color", border_color)
	button.add_theme_color_override("font_pressed_color", border_color)


func _build_action_button_style(bg_color: Color, border_color: Color) -> StyleBoxFlat:
	var style := StyleBoxFlat.new()
	style.bg_color = bg_color
	style.border_color = border_color
	style.set_border_width_all(ACTION_BUTTON_BORDER_WIDTH)
	style.set_corner_radius_all(ACTION_BUTTON_CORNER_RADIUS)
	style.content_margin_left = ACTION_BUTTON_MARGIN_H
	style.content_margin_right = ACTION_BUTTON_MARGIN_H
	style.content_margin_top = ACTION_BUTTON_MARGIN_V
	style.content_margin_bottom = ACTION_BUTTON_MARGIN_V
	return style


func _apply_agent(agent_data: BridgeData.AgentData) -> void:
	if agent_data == null:
		_agent_id = ""
		_name_label.text = "Unknown Agent"
		_state_label.text = ""
		TowerIcons.mark(_state_label, "", Color.WHITE)
		TowerIcons.mark(_provider_badge, "", Color.WHITE)
		if _panel != null:
			_panel.set_panel_title("Spell Scroll")
		return
	_agent_id = agent_data.id
	# Show the fantasy name the orchestrator assigned at spawn time.
	# display_name falls back to the raw UUID when no name exists.
	var shown_name: String = agent_data.display_name()
	_name_label.text = shown_name
	_state_label.text = agent_data.state.capitalize()
	TowerIcons.mark(_state_label, agent_data.state, _state_label.get_theme_color("font_color"))
	var provider_info: Dictionary = PROVIDER_INKS.get(agent_data.provider, PROVIDER_INKS[""])
	TowerIcons.mark(_provider_badge, agent_data.provider if not agent_data.provider.is_empty() else "unknown", provider_info["color"])
	_provider_badge.add_theme_color_override("font_color", provider_info["color"])
	if _panel != null:
		_panel.set_panel_title("%s â€” Spell Scroll" % shown_name)


func _connect_bridge_signals() -> void:
	if _signals_connected or _bridge == null:
		return
	if _bridge.has_signal("agent_output"):
		_bridge.connect("agent_output", _on_live_output)
	if _bridge.has_signal("agent_state_changed"):
		_bridge.connect("agent_state_changed", _on_state_changed)
	if _bridge.has_signal("agent_output_history"):
		_bridge.connect("agent_output_history", _on_history_backfill)
	if _bridge.has_signal("agent_screen"):
		_bridge.connect("agent_screen", _on_screen_snapshot)
	_signals_connected = true


func _request_backfill() -> void:
	if _bridge == null or _agent_id.is_empty():
		return
	if _bridge.has_method("fetch_agent_output_history"):
		_backfill_pending = true
		_bridge.call("fetch_agent_output_history", _agent_id, HISTORY_BACKFILL_LINES)


func _clear_history() -> void:
	_history.clear()
	# Set explicitly (rather than leaving the -1 "show everything" sentinel) so
	# that any text appended after this point starts hidden and can be
	# revealed either instantly (backfill) or via the quill writer (live).
	_history.visible_characters = 0
	_quill.visible = false
	_bob_time = 0.0
	_backfill_pending = false
	_pending_live_chunks.clear()
	_disable_snapshot_mode()


# ---------------------------------------------------------------------------
# Bridge signal handlers
# ---------------------------------------------------------------------------

func _on_history_backfill(agent_id: String, chunks: Array) -> void:
	if agent_id != _agent_id:
		return
	if not _backfill_pending:
		# Already superseded by a later swap_agent()/_request_backfill() call
		# for this same agent id (e.g. rapid re-open) â€” drop it rather than
		# risk appending stale history after newer content.
		return
	_backfill_pending = false
	var appended: int = 0
	for item: Variant in chunks:
		var chunk: BridgeData.AgentOutputChunk = item as BridgeData.AgentOutputChunk
		if chunk == null:
			continue
		_history.append_text(AnsiSepiaParser.to_bbcode(chunk.payload) + "\n")
		appended += 1
	# Backfilled history appears instantly â€” only new live output is quill-written.
	# Cap the instant reveal at the backfill's own end so it can never race
	# ahead of and short-circuit a live chunk appended below it.
	_history.visible_characters = _history.get_total_character_count()
	# Flush any live output that arrived while the backfill was in flight â€”
	# appended now (after, i.e. below, the backfilled history) and left
	# unrevealed so _process() quill-writes it normally.
	var pending: Array = _pending_live_chunks
	_pending_live_chunks = []
	for chunk: BridgeData.AgentOutputChunk in pending:
		_history.append_text(AnsiSepiaParser.to_bbcode(chunk.payload) + "\n")
	if appended == 0 and pending.is_empty():
		_enable_snapshot_mode()


func _on_live_output(chunk: BridgeData.AgentOutputChunk) -> void:
	if chunk == null or chunk.agent_id != _agent_id:
		return
	if _backfill_pending:
		# Hold until the backfill lands so older history can't be inserted
		# below this newer line, and so this line's quill reveal can't be
		# short-circuited by the backfill's instant visible_characters set.
		_pending_live_chunks.append(chunk)
		return
	if _snapshot_mode:
		# Line-oriented output arrived after all, so leave the pane snapshot
		# behind and start the real history from this chunk.
		_disable_snapshot_mode()
		_history.clear()
		_history.visible_characters = 0
	_history.append_text(AnsiSepiaParser.to_bbcode(chunk.payload) + "\n")
	# visible_characters is left behind on purpose â€” _process() advances it.


# ---------------------------------------------------------------------------
# Snapshot mode (interactive CLI agents with no line-oriented history)
# ---------------------------------------------------------------------------

func _enable_snapshot_mode() -> void:
	if _snapshot_mode or _bridge == null or _agent_id.is_empty():
		return
	if not _bridge.has_method("fetch_agent_screen"):
		return
	_snapshot_mode = true
	if _snapshot_timer == null:
		var timer: Timer = Timer.new()
		timer.name = "ScreenPoll"
		timer.wait_time = SCREEN_POLL_SECONDS
		timer.timeout.connect(_on_snapshot_tick)
		add_child(timer)
		_snapshot_timer = timer
	_snapshot_timer.start()
	_on_snapshot_tick()


func _disable_snapshot_mode() -> void:
	_snapshot_mode = false
	if _snapshot_timer != null and is_instance_valid(_snapshot_timer):
		_snapshot_timer.stop()


func _on_snapshot_tick() -> void:
	if not _snapshot_mode or _bridge == null or _agent_id.is_empty():
		return
	_bridge.call("fetch_agent_screen", _agent_id)


## Full-pane snapshot replace, the same contract TerminalView uses. An empty
## payload means a transient failure, so the last good frame stays on screen.
func _on_screen_snapshot(agent_id: String, text: String) -> void:
	if not _snapshot_mode or agent_id != _agent_id or _history == null:
		return
	if text == "":
		return
	# The scroll is a reading surface: the CLI's input box and statusline at
	# the pane bottom are chrome, so they go before the sepia render.
	var trimmed: String = AnsiSgrScanner.trim_blank_lines(AnsiSgrScanner.strip_bottom_chrome(text))
	if trimmed == "":
		return
	_history.clear()
	_history.append_text(AnsiSepiaParser.to_bbcode(trimmed))
	# A snapshot is a redraw of the whole pane, not new writing, so it appears
	# at once and the quill stays down.
	_history.visible_characters = _history.get_total_character_count()


func _on_state_changed(agent_id: String, _old_state: String, new_state: String, _task_id: String) -> void:
	if agent_id != _agent_id:
		return
	_state_label.text = new_state.capitalize()
	TowerIcons.mark(_state_label, new_state, _state_label.get_theme_color("font_color"))


func _on_panel_animation_hook(_panel_ref: PanelBase, hook_name: StringName) -> void:
	if hook_name == &"rescroll":
		_play_unroll_flourish()


# ---------------------------------------------------------------------------
# Animation
# ---------------------------------------------------------------------------

func _play_unroll_flourish() -> void:
	if not is_inside_tree():
		return
	modulate.a = 0.0
	scale = Vector2(1.0, 0.85)
	var tween: Tween = create_tween().set_parallel(true)
	tween.tween_property(self, "modulate:a", 1.0, Motion.duration(Motion.REVEAL)).set_trans(Motion.ARRIVE).set_ease(Motion.OUT)
	tween.tween_property(self, "scale", Vector2.ONE, Motion.duration(Motion.REVEAL)).set_trans(Motion.RELEASE).set_ease(Motion.OUT)
