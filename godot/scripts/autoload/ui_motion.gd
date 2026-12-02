extends Node
## Shared policy for interactive controls, panel reveals and tower navigation.
const TAP := 0.07
const FEEDBACK := 0.11
const REVEAL := 0.16
const TRAVEL := 0.24
const NOTICE_HOLD := 1.2
const DOCK_BOB_PERIOD := 2.6
const ORB_PRESSED_SCALE := 0.92
const ARRIVE := Tween.TRANS_CUBIC
const RELEASE := Tween.TRANS_BACK
const OUT := Tween.EASE_OUT
const SPRING_STIFFNESS := 220.0
const SPRING_DAMPING := 28.0
const GLIDE_STIFFNESS := 40.0
const GLIDE_DAMPING := 4.7
const GLIDE_SETTLE_DISTANCE := 1.0
const GLIDE_SETTLE_SPEED := 8.0
const SPRING_SETTLE_DISTANCE := 0.5
const SPRING_SETTLE_SPEED := 4.0

static func reduced() -> bool:
	return ProjectSettings.get_setting("accessibility/motion/reduced", false)

static func duration(seconds: float) -> float:
	return 0.0 if reduced() else seconds

func _ready() -> void:
	get_tree().node_added.connect(_track)

func _track(node: Node) -> void:
	if node is BaseButton:
		var button := node as BaseButton
		for event in [button.mouse_entered, button.mouse_exited, button.focus_entered,
				button.focus_exited, button.button_down, button.button_up]:
			var callback := _feedback.bind(button)
			if not event.is_connected(callback):
				event.connect(callback)

func _feedback(button: BaseButton) -> void:
	var previous: Tween = button.get_meta(&"motion_tween", null) if button.has_meta(&"motion_tween") else null
	if previous:
		previous.kill()
	var target := Color.WHITE
	if not button.disabled:
		if button.is_pressed():
			target = Color(0.80, 0.80, 0.80)
		elif button.has_focus() or button.is_hovered():
			target = Color(1.12, 1.12, 1.12)
	if reduced():
		button.modulate = target
		return
	var tween := button.create_tween().set_trans(ARRIVE).set_ease(OUT)
	button.set_meta(&"motion_tween", tween)
	tween.tween_property(button, "modulate", target, TAP)
