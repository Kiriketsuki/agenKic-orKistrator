extends Node
## Measures scene callbacks between frame-start signals and a late-priority node.
## Values exclude renderer/driver work and physics-server work after node callbacks.
var process_us := 0
var physics_us := 0
var _process_start := 0
var _physics_start := 0

func _ready() -> void:
	process_priority = 1000000
	process_physics_priority = 1000000
	get_tree().process_frame.connect(func(): _process_start = Time.get_ticks_usec())
	get_tree().physics_frame.connect(func(): _physics_start = Time.get_ticks_usec())

func _process(_delta: float) -> void:
	process_us = Time.get_ticks_usec() - _process_start

func _physics_process(_delta: float) -> void:
	physics_us = Time.get_ticks_usec() - _physics_start
