extends SceneTree
## Regression checks for motion suppression and state feedback.
var errors := 0

func check(condition: bool, message: String) -> void:
	if not condition:
		errors += 1
		push_error(message)

func _initialize() -> void:
	run.call_deferred()

func run() -> void:
	ProjectSettings.set_setting("accessibility/motion/reduced", true)
	var panel = load("res://scenes/panel_base.tscn").instantiate()
	root.add_child(panel)
	check(panel.modulate.a == 1.0 and panel.scale == Vector2.ONE, "Panel should open at rest")
	panel.play_undock_animation()
	await process_frame
	check(panel.scale == Vector2.ONE, "Undock should preserve scale")
	var button: Button = panel.get_close_button()
	button.grab_focus()
	check(button.has_focus() and button.modulate != Color.WHITE, "Focus should still have immediate feedback")
	var flock = load("res://scripts/ui/orb_flock.gd").new()
	root.add_child(flock)
	flock.switch_to("power")
	check(flock._flyout_host.visible and flock._flyout_host.modulate.a == 1.0, "Flyout should be readable immediately")
	flock.collapse()
	var docked: Vector2 = flock._orbs[0].position
	await create_timer(0.10).timeout
	check(flock._orbs[0].position == docked, "Reduced-motion orbs should stay docked")
	var orb = flock._orbs[0]
	var point := Vector2(90, 160)
	flock._on_orb_press_started(orb, orb.global_position)
	flock._on_orb_press_moved(orb, point)
	flock._on_orb_press_ended(orb, point)
	check(flock._state == flock.State.DOCKED, "Reduced-motion release should dock immediately")
	ProjectSettings.set_setting("accessibility/motion/reduced", false)
	panel.play_materialize_animation()
	check(panel.modulate.a < 1.0, "Full-motion panel should start its reveal")
	await create_timer(0.5).timeout
	check(panel.modulate.a == 1.0 and panel.scale == Vector2.ONE, "Reveal should finish at rest")
	if errors == 0: print("reduced_motion_test: all cases passed")
	quit(errors)
