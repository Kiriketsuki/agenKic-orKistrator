extends Node
## Run with --headless --max-fps 120 res://benchmarks/motion.tscn.
var clock := preload("res://benchmarks/frame_clock.gd").new()

func _ready() -> void:
	add_child(clock)
	run.call_deferred()

var quest
var overlay
var terminal
var scroll
var title
var manager
var character
var floor_node

func mount(scene: String) -> Node:
	var node = load("res://scenes/" + scene + ".tscn").instantiate()
	get_tree().root.add_child(node)
	return node

func run() -> void:
	var panel = load("res://scenes/panel_base.tscn").instantiate()
	get_tree().root.add_child(panel)
	quest = mount("quest_board_view")
	overlay = mount("status_overlay")
	terminal = mount("terminal_view")
	floor_node = mount("floor_scene")
	scroll = mount("spell_scroll_view")
	title = mount("title_screen")
	manager = mount("main").get_node("UILayer/PanelManager")
	manager._restoring_layout = true
	character = mount("agent_character")
	await get_tree().create_timer(0.4).timeout
	for reduced in [false, true]:
		ProjectSettings.set_setting("accessibility/motion/reduced", reduced)
		for action in ["open", "undock", "focus", "navigation", "insert", "remove", "success", "error", "counter", "agent state", "rotate", "scroll", "menu", "close", "spawn"]:
			for trial in 10:
				var button: Button = panel.get_close_button()
				button.release_focus()
				if action == "close": manager.open_panel("benchmark", "Benchmark")
				quest._clear_status()
				quest._submitting = true
				if action == "remove": quest._add_task_row()
				await get_tree().create_timer(0.12).timeout
				var start := Time.get_ticks_usec()
				var initial: Variant = value(panel, button, action)
				match action:
					"open": panel.play_materialize_animation()
					"close": manager.close_panel("benchmark")
					"menu": title._move_focus(1)
					"spawn": character._play_spawn_animation()
					"scroll": scroll._play_unroll_flourish()
					"undock": panel.play_undock_animation()
					"focus": button.grab_focus()
					"navigation": quest._set_mode("chain" if trial % 2 == 0 else "single")
					"insert": quest._add_task_row()
					"remove": quest._remove_task_row(quest._chain_rows.back())
					"success": quest._on_command_succeeded(quest.PATH_SUBMIT_TASK, 201, "{}")
					"error": quest._on_command_failed(quest.PATH_SUBMIT_TASK, 400, "test")
					"counter": overlay.set_uptime_seconds(trial + 1)
					"agent state": terminal._on_state_changed(terminal._agent_id, "", "idle" if trial % 2 else "working", "")
					"rotate": floor_node.rotate_to_edge(1 if trial % 2 == 0 else 0, 1 if trial % 2 == 0 else -1)
				var first := -1
				var last := 0
				var previous: Variant = initial
				while true:
					var elapsed := Time.get_ticks_usec() - start
					var current: Variant = value(panel, button, action)
					if previous != current:
						if first < 0: first = elapsed
						last = elapsed
					previous = current
					print("FRAME,",action,",",trial,",",elapsed,",",Performance.get_monitor(Performance.TIME_PROCESS),",",Performance.get_monitor(Performance.TIME_PHYSICS_PROCESS),",",clock.process_us,",",clock.physics_us)
					if elapsed >= (500000 if action in ["open", "rotate", "undock", "focus", "spawn", "scroll"] else 30000): break
					await get_tree().process_frame
				print("RESULT,",reduced,",",action,",",trial,",",first,",",last)
	get_tree().quit()

func value(panel: Control, button: Button, action: String) -> Variant:
	match action:
		"close": return manager.panels_by_id.has("benchmark")
		"menu": return title._focused_index
		"scroll": return scroll.modulate.a
		"spawn": return character.modulate.a
		"navigation": return quest._chain_form.visible
		"insert", "remove": return quest._task_rows.get_child_count()
		"success", "error": return quest._status_label.text
		"counter": return overlay._uptime_label.text
		"agent state": return terminal._state_label.text
		"rotate": return floor_node._prism_rot
		"focus": return button.modulate
	if action == "open": return panel.modulate.a
	return panel.scale
