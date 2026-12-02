extends Node
## Drives GUI pointer events through the viewport; isolates bridge latency with a stub.
class BridgeStub extends Node:
	func submit_task(_text, _priority, _floor, _project, _id): pass

var button := Button.new()
var flock = preload("res://scripts/ui/orb_flock.gd").new()
var quest = preload("res://scenes/quest_board_view.tscn").instantiate()
var power = preload("res://scripts/ui/power_flyout.gd").new()
var pointer := Vector2(900, 600)

var clock := preload("res://benchmarks/frame_clock.gd").new()

func _ready() -> void:
	add_child(clock)
	run.call_deferred()

func move(to: Vector2) -> void:
	var event := InputEventMouseMotion.new()
	event.position = to
	get_tree().root.push_input(event, true)

func click(down: bool) -> void:
	var event := InputEventMouseButton.new()
	event.position = pointer
	event.button_index = MOUSE_BUTTON_LEFT
	event.pressed = down
	get_tree().root.push_input(event, true)

func run() -> void:
	get_tree().root.add_child(power)
	get_tree().root.add_child(quest)
	var bridge := BridgeStub.new()
	get_tree().root.add_child(bridge)
	quest._bridge = bridge
	quest._connection_status = "connected"
	quest._description_edit.text = "Test quest"
	get_tree().root.add_child(flock)
	get_tree().root.add_child(button)
	button.size = Vector2(100, 60)
	button.position = Vector2(850, 570)
	for reduced in [false, true]:
		ProjectSettings.set_setting("accessibility/motion/reduced", reduced)
		for action in ["hover", "press", "flyout open", "flyout close", "loading", "notification"]:
			if "--dock-only" in OS.get_cmdline_user_args() and action != "flyout close": continue
			for trial in 10:
				click(false)
				button.release_focus()
				move(pointer if action == "press" else Vector2(1, 1))
				if action == "flyout open": flock.collapse()
				if action == "flyout close": flock.switch_to("power")
				quest._submitting = false
				quest._clear_status()
				await get_tree().create_timer(0.28).timeout
				var previous: Variant = value(action)
				var start := Time.get_ticks_usec()
				match action:
					"hover": move(pointer)
					"press": click(true)
					"flyout open": flock.switch_to("power")
					"flyout close": flock.collapse()
					"loading": quest._on_single_submit_pressed()
					"notification": power._toast_message("Saved", Color.WHITE)
				var first := -1
				var last := 0
				while true:
					var elapsed := Time.get_ticks_usec() - start
					var current: Variant = value(action)
					if previous != current:
						if first < 0: first = elapsed
						last = elapsed
					previous = current
					print("FRAME,",action,",",trial,",",elapsed,",",Performance.get_monitor(Performance.TIME_PROCESS),",",Performance.get_monitor(Performance.TIME_PHYSICS_PROCESS),",",clock.process_us,",",clock.physics_us)
					if elapsed >= (1500000 if action == "notification" else 320000): break
					await get_tree().process_frame
				print("RESULT,",reduced,",",action,",",trial,",",first,",",last)
	get_tree().quit()

func value(action: String) -> Variant:
	if action == "notification":
		return [power._toast.visible, power._toast.modulate.a] if power._toast else [false, 1.0]
	if action == "loading": return quest._status_label.text
	if action == "flyout close":
		var tween: Tween = flock._transition_tween
		return [flock._flyout_host.visible, tween != null and tween.is_running()]
	if action.begins_with("flyout"):
		return [flock._flyout_host.visible, flock._flyout_host.modulate.a, flock._orbs[0].position]
	return button.modulate
