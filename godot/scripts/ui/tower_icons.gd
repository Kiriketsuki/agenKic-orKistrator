class_name TowerIcons
extends RefCounted
## Neutral masks take their ink from the owning Control.
const MASKS := {
	"add": preload("res://assets/ui/icons/add.png"),
	"assigned": preload("res://assets/ui/icons/assigned.png"),
	"back": preload("res://assets/ui/icons/back.png"),
	"banish": preload("res://assets/ui/icons/banish.png"),
	"candle": preload("res://assets/ui/icons/candle.png"),
	"claude": preload("res://assets/ui/icons/claude.png"),
	"close": preload("res://assets/ui/icons/close.png"),
	"codex": preload("res://assets/ui/icons/codex.png"),
	"copy": preload("res://assets/ui/icons/copy.png"),
	"deepseek": preload("res://assets/ui/icons/deepseek.png"),
	"details": preload("res://assets/ui/icons/details.png"),
	"down": preload("res://assets/ui/icons/down.png"),
	"empty": preload("res://assets/ui/icons/empty.png"),
	"folder": preload("res://assets/ui/icons/folder.png"),
	"forward": preload("res://assets/ui/icons/forward.png"),
	"gemini": preload("res://assets/ui/icons/gemini.png"),
	"grimoire": preload("res://assets/ui/icons/grimoire.png"),
	"idle": preload("res://assets/ui/icons/idle.png"),
	"link": preload("res://assets/ui/icons/link.png"),
	"map": preload("res://assets/ui/icons/map.png"),
	"notice": preload("res://assets/ui/icons/notice.png"),
	"ollama": preload("res://assets/ui/icons/ollama.png"),
	"openai": preload("res://assets/ui/icons/openai.png"),
	"opencode": preload("res://assets/ui/icons/opencode.png"),
	"panels": preload("res://assets/ui/icons/panels.png"),
	"pi": preload("res://assets/ui/icons/pi.png"),
	"power": preload("res://assets/ui/icons/power.png"),
	"quest": preload("res://assets/ui/icons/quest.png"),
	"quill": preload("res://assets/ui/icons/quill.png"),
	"quit": preload("res://assets/ui/icons/quit.png"),
	"reporting": preload("res://assets/ui/icons/reporting.png"),
	"restart": preload("res://assets/ui/icons/restart.png"),
	"save": preload("res://assets/ui/icons/save.png"),
	"scroll": preload("res://assets/ui/icons/scroll.png"),
	"seal": preload("res://assets/ui/icons/seal.png"),
	"send": preload("res://assets/ui/icons/send.png"),
	"settings": preload("res://assets/ui/icons/settings.png"),
	"sim": preload("res://assets/ui/icons/sim.png"),
	"terminal": preload("res://assets/ui/icons/terminal.png"),
	"unknown": preload("res://assets/ui/icons/unknown.png"),
	"up": preload("res://assets/ui/icons/up.png"),
	"working": preload("res://assets/ui/icons/working.png"),
}


static func texture(key: String) -> Texture2D:
	return MASKS.get(key, MASKS["unknown"])


## Reserve a leading margin so the caption and mark travel together.
static func mark(label: Label, key: String, ink: Color) -> void:
	var image := label.get_node_or_null("TowerMark") as TextureRect
	if image == null:
		image = TextureRect.new()
		image.name = "TowerMark"
		image.mouse_filter = Control.MOUSE_FILTER_IGNORE
		image.expand_mode = TextureRect.EXPAND_IGNORE_SIZE
		image.stretch_mode = TextureRect.STRETCH_KEEP_ASPECT_CENTERED
		label.add_child(image)
		image.anchor_top = 0.5
		image.anchor_bottom = 0.5
		image.offset_top = -12
		image.offset_bottom = 12
		image.offset_right = 24
		var margin := StyleBoxEmpty.new()
		margin.content_margin_left = 30
		label.add_theme_stylebox_override("normal", margin)
	image.visible = not key.is_empty()
	image.texture = texture(key)
	image.self_modulate = ink
