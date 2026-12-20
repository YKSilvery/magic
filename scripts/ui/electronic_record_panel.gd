extends PanelContainer

const Icons := preload("res://scripts/ui/pixel_icons.gd")
const LOGS := [
	["最后一次校时", "06:10", "把两台钟放在同一张桌上。左边的接着飞船，右边的接着营地的路灯。到早饭时，它们已经差了十一分钟。",
		"18:42", "天黑前又去读了一次数。右边的钟停了。拆开才发现，里面塞着一张纸条：‘别等我们回来再走。’"],
	["雨水样本", "03:26", "雨声吵醒了我。帐顶漏了三处，索性把量杯排在行军床边。天亮时，三个杯子里的水是三种颜色。",
		"09:04", "蒸馏到一半，最小的那团凝胶醒了。它把空瓶推到漏雨的地方，又推了一只过来。今天先不收帐篷了。"],
	["留灯的人", "16:08", "换掉了门口那盏灯的灯芯。归队名单上只剩我一个人，箱子里却多出了一套刚洗过的工具。",
		"23:51", "褪色线越过了河岸。隔着水，能看见另一顶和这里一模一样的帐篷。我把灯关了两次，对面也闪了两次。"],
]

var _serial: Label
var _body: RichTextLabel
var _location: Label

func _ready() -> void:
	name = "ElectronicRecord"
	set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)
	add_theme_stylebox_override("panel", UIPanelStyle.make_chamfer_panel(3, 2, Color("#24343b"), UIPanelStyle.SLATE, 24, 24))
	var column := VBoxContainer.new()
	column.add_theme_constant_override("separation", 14)
	add_child(column)
	var header := HBoxContainer.new()
	header.add_theme_constant_override("separation", 12)
	column.add_child(header)
	var icon := TextureRect.new()
	icon.texture = Icons.get_icon("old_electronic_record")
	icon.expand_mode = TextureRect.EXPAND_IGNORE_SIZE
	icon.custom_minimum_size = Vector2(36, 36)
	header.add_child(icon)
	_serial = Label.new()
	_serial.add_theme_color_override("font_color", UIPanelStyle.MINT)
	_serial.add_theme_font_size_override("font_size", 16)
	header.add_child(_serial)
	column.add_child(HSeparator.new())
	_body = RichTextLabel.new()
	_body.bbcode_enabled = true
	_body.size_flags_vertical = Control.SIZE_EXPAND_FILL
	_body.add_theme_color_override("default_color", Color("#e4e9db"))
	_body.add_theme_font_size_override("normal_font_size", 18)
	_body.add_theme_constant_override("line_separation", 6)
	column.add_child(_body)
	column.add_child(HSeparator.new())
	_location = Label.new()
	_location.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	_location.add_theme_color_override("font_color", Color("#8ce3e5"))
	_location.add_theme_font_size_override("font_size", 16)
	column.add_child(_location)

func display(data: Dictionary, marked: bool) -> void:
	var entry := int(data.get("entry", 0))
	var log_lines: Array = LOGS[posmod(entry, LOGS.size())]
	_serial.text = "野外调查队    /    个人日志    %03d" % entry
	_body.text = "[font_size=24][color=#f0cf89]%s[/color][/font_size]\n" % log_lines[0]
	for i in [1, 3]:
		_body.text += "\n[color=#8fe6c4]%s[/color]   %s\n" % [log_lines[i], log_lines[i + 1]]
	_body.scroll_to_line(0)
	_location.text = "定位数据缺失"
	if data.has_all(["layer", "x", "z"]):
		_location.text = "旧帐篷   /   第 %d 层     X %.1f    Z %.1f    ·    %s" % [int(data.layer), data.x, data.z,
			"已标在地图上" if marked else "未写入当前地图"]
