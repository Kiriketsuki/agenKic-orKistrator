extends Node
## Compare immediate content replacement with a short reveal on the same widgets.
const Motion = preload("res://scripts/autoload/ui_motion.gd")
var clock := preload("res://benchmarks/frame_clock.gd").new()
var quest = preload("res://scenes/quest_board_view.tscn").instantiate()
var terminal = preload("res://scenes/terminal_view.tscn").instantiate()
var status = preload("res://scenes/status_overlay.tscn").instantiate()

func _ready() -> void:
	for widget in [clock, quest, terminal, status]:
		add_child(widget)
	run.call_deferred()

func run() -> void:
	for fade in [false, true]:
		for action in ["insert", "remove", "counter", "navigation", "agent state", "loading", "success", "error"]:
			for trial in 10:
				if action == "remove": quest._add_task_row()
				await get_tree().process_frame
				var start := Time.get_ticks_usec()
				var target := update(action, trial)
				if fade:
					target.modulate.a = 0.45
					target.create_tween().set_trans(Motion.ARRIVE).set_ease(Motion.OUT).tween_property(target, "modulate:a", 1.0, Motion.FEEDBACK)
				var ready_us := Time.get_ticks_usec() - start
				# queue_free commits removals at the end of the frame.
				if action == "remove":
					await get_tree().process_frame
					ready_us = Time.get_ticks_usec() - start
				while target.modulate.a < 1.0:
					await get_tree().process_frame
					ready_us = Time.get_ticks_usec() - start
					print("FRAME,",action,",",trial,",",ready_us,",",clock.process_us,",",clock.physics_us)
				print("CONTENT,",action,",",fade,",",trial,",",ready_us)
	get_tree().quit()

func update(action: String, trial: int) -> Control:
	match action:
		"insert":
			quest._add_task_row()
			return quest._chain_rows.back().hbox
		"remove":
			quest._remove_task_row(quest._chain_rows.back())
			return quest._task_rows
		"counter":
			status.set_uptime_seconds(trial + 1)
			return status._uptime_label
		"navigation":
			quest._set_mode("chain" if trial % 2 == 0 else "single")
			return quest._chain_form if trial % 2 == 0 else quest._single_form
		"agent state":
			terminal._on_state_changed(terminal._agent_id, "", "working" if trial % 2 == 0 else "idle", "")
			return terminal._state_label
		"loading":
			quest._show_status("Sealing the quest...", quest.INK_COLOR)
		"success":
			quest._submitting = true
			quest._on_command_succeeded(quest.PATH_SUBMIT_TASK, 201, "{}")
		"error":
			quest._submitting = true
			quest._on_command_failed(quest.PATH_SUBMIT_TASK, 400, "test")
	return quest._status_label
