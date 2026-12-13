extends Control
## 一起来掼蛋 V1.0（全量迁移第一阶段：单机完整可玩）
const APP_VERSION := "V1.0"
## 以 iOS v2.1.8 源码为唯一参照：坐标系直接用 iOS pt（基准 852×393
## 横屏），源码常量原样搬入，绘制时乘缩放 s。规则/AI 在 engine.gd，
## 声音/424 条语音在 sound.gd。液态玻璃只能毛玻璃仿、字体为思源黑体。
const Guandan := preload("res://scripts/engine.gd")
const SoundScript := preload("res://scripts/sound.gd")

class LayerDraw:
	extends Control
	var main: Control
	var layer := 0
	var card_rank := ""
	var card_suit := ""
	var card_selected := false
	func _draw() -> void:
		if main:
			main._draw_layer(layer, self)


# Theme（CardView.swift 原值）
const NAVY_DEEP := Color(0.02, 0.05, 0.12)
const NAVY := Color(0.04, 0.10, 0.22)
const NAVY_LIGHT := Color(0.10, 0.19, 0.38)
const FELT := Color(0.03, 0.16, 0.18)
const GOLD := Color(0.98, 0.72, 0.18)
const GOLD_LIGHT := Color(1.0, 0.87, 0.48)
const GOLD_DARK := Color(0.72, 0.50, 0.12)
const CREAM := Color(1.0, 0.97, 0.90)
const CARD_RED := Color(0.85, 0.10, 0.16)
const CARD_BLACK := Color(0.08, 0.10, 0.16)

var font: Font
var emoji_font: Font
var tex_joker_big: Texture2D
var tex_joker_small: Texture2D
var tex_avatars: Array = [] # 座位 0你 1左 2对 3右（iOS 座位序）
var tex_bgs: Dictionary = {}
var bg_options := [
	["square1", "方桌·深蓝金边"], ["square2", "方桌·翡翠茶馆"],
	["square3", "方桌·中国红"], ["square4", "方桌·紫色星空"],
	["oval1", "椭圆·深蓝金边"], ["oval2", "椭圆·翡翠茶馆"],
	["oval3", "椭圆·中国红"], ["oval4", "椭圆·紫色星空"],
	["classic", "经典深蓝"],
]
var sound: Node # GuandanSound
var tex_avatar_options: Dictionary = {}

# 设置（AppSettings 默认：音乐/音效/震动开，帧率关，大小100，方桌1）
var set_bgm := true
var set_sfx := true
var set_vib := true
var set_fps := false
var set_scale := 100.0
var set_bg := "square1"

var state := "home" # home / table
var overlay := "" # "" / settings / changelog / rules / lan
var launch_t := 0.0 # 启动动画 2.3s，点按跳过；截图模式跳过
var launch_done := false
var W := 1704.0 # 物理像素
var H := 786.0
var s := 2.0 # px per pt
var wp := 852.0 # pt 宽
var hp := 393.0 # pt 高
var time := 0.0
var buttons: Array = []
var particles: Array = [] # 金色粒子（漂浮牌拖动/特效）
var rng := RandomNumberGenerator.new()
var fps_value := 60

# 首页漂浮牌
var float_cards: Array = []
var drag_card := -1
var drag_offset := Vector2.ZERO
var drag_vel := Vector2.ZERO
var last_drag_pos := Vector2.ZERO
var last_drag_time := 0.0
var last_spawn_pos := Vector2(-9999, -9999)

# 牌桌
var hand: Array = []
var selected: Array = []
var phase := "dealing" # dealing / my / ai
var deal_t := 0.0
var countdown := 15.0
var ai_queue: Array = []
var ai_timer := 0.0
var ai_round := 0
var current_seat := 0
var played: Dictionary = {}
var pass_flag: Dictionary = {}
var combo_name: Dictionary = {}
var counts := [27, 27, 27, 27]
var names := ["你", "大壮", "阿哲", "小花"] # GameState 默认名
var broadcast := ""
var hint_step := 0
var trustee := false
var auto_timer := 0.0
var grouped := false
var first_mark_seat := 0
var fx_t := -1.0 # 牌型特效计时
var fx_text := ""
var fx_count := 4
var fx_origin := Vector2.ZERO
var peek := false # 按住空白透明化
# ---- 全量迁移游戏状态（对照 GameState.swift）----
var mode := "full" # quick / full
var hands: Array = [[], [], [], []]
var team_level_idx := [0, 0]
var round_level := 2
var last_finish: Array = []
var finished: Array = []
var last_play: Dictionary = {} # {seat,cards,info}
var passes := 0
var jiefeng_seat := -1
var bomb_count := 0
var pending_leader := 0
var pending_note := ""
var tribute_events: Array = []
var tribute_t := 0.0
var tribute_note := ""
var settlement_title := ""
var settlement_text := ""
var match_over := false
var settle_delay := -1.0
var bubble: Dictionary = {}
var bubble_until: Dictionary = {}
var ai_thinking_seat := -1
var ai_pending_cards: Array = []
var ai_has_pending := false
var turn_seq := 0
var game_token := 0
var no_beat := false
var grouped_groups: Array = [] # engine.group_hand 结果缓存
var alarm_seats: Dictionary = {}
var last_pass_key: Dictionary = {}
var urge_turn := -1
var sf_cycle_suit := ""
var sf_cycle_idx := 0
var sf_cycle_sig := ""
var deal_sound_step := -1
var press_group_col := -1
var press_card_idx := -1
var press_group_was_all := false
var press_long_done := false
var suit_avail_cache: Dictionary = {}
var suit_avail_sig := ""

# 输入
var press_pos := Vector2.ZERO # pt
var press_time := 0.0
var press_kind := "" # button/card/hand/group/blank/scroll/slider
var press_button := ""
var swipe_mode := true
var slide_last := -1
var scroll_last_y := 0.0
var settings_scroll := 0.0
var rules_scroll := 0.0
var changelog_scroll := 0.0

var frost: ColorRect
var bg_node: LayerDraw
var bg_viewport: SubViewport
var bg_rect: TextureRect
var dyn_node: LayerDraw
var overlay_node: LayerDraw
# 性能优化：静态层签名不变不重绘，动态层只画动画元素；
# 渐变/圆角改单次多边形绘制，文字宽度与牌面纹理缓存。
var dyn_buttons: Array = []
var overlay_buttons: Array = []
var drawing_layer := 0
var bg_sig := ""
var overlay_sig := ""
var text_w_cache: Dictionary = {}
var wrap_cache: Dictionary = {}
var grad_tex_cache: Dictionary = {}
var rrect_pts_cache: Dictionary = {}
var card_tex_cache: Dictionary = {}
var card_tex_ready := false
var generating_card_tex := false
var glow_tex: Texture2D
var vignette_tex: Texture2D
var cv: CanvasItem
var shot_mode := ""
var shot_path := ""
var shot_t := -1.0


func _ready() -> void:
	rng.randomize()
	_load_settings()
	font = load("res://assets/font.ttf")
	# 思源黑体子集无表情字形，🎉 用 Noto Color Emoji 单字形子集做 fallback，
	# 保证各平台更新日志里的表情都正常显示、不出豆腐块
	emoji_font = load("res://assets/emoji.ttf")
	if emoji_font:
		font.fallbacks = [emoji_font]
	tex_joker_big = load("res://assets/joker_big.png")
	tex_joker_small = load("res://assets/joker_small.png")
	tex_avatar_options = {
		"self": load("res://assets/avatar_self.png"),
		"male1": load("res://assets/avatar_male1.png"),
		"male2": load("res://assets/avatar_male2.png"),
		"female1": load("res://assets/avatar_female1.png"),
		"female2": load("res://assets/avatar_female2.png"),
	}
	tex_avatars = [tex_avatar_options["self"], tex_avatar_options["male1"],
		tex_avatar_options["male2"], tex_avatar_options["female1"]]
	for o in bg_options:
		if o[0] != "classic":
			var fname: String = "TableBg" + o[0].capitalize().replace(" ", "") + ".jpg"
			tex_bgs[o[0]] = load("res://assets/" + fname)
	sound = SoundScript.new()
	sound.setup(self)
	sound.set_bgm(set_bgm)
	sound.set_sfx(set_sfx)
	sound.set_vib(set_vib)

	# 设置页毛玻璃（仿液态玻璃）：屏幕纹理模糊 + 深蓝染色
	frost = ColorRect.new()
	var sh := Shader.new()
	sh.code = """
shader_type canvas_item;
uniform vec2 rect_size = vec2(800.0, 369.0);
uniform float radius = 30.0;
void fragment() {
	vec2 p = (UV - 0.5) * rect_size;
	vec2 q = abs(p) - (rect_size * 0.5 - vec2(radius));
	float d = length(max(q, 0.0)) + min(max(q.x, q.y), 0.0) - radius;
	if (d > 0.0) { discard; }
	// 原毛玻璃为屏幕采样模糊后与深蓝混合 80%、不透明度 92%，
	// 背景透出极少；改静态深蓝渐变近似，避免每帧全屏回读拷贝
	vec3 col = vec3(0.03, 0.12, 0.23);
	col += vec3(0.05, 0.045, 0.03) * (1.0 - UV.y);
	COLOR = vec4(col, 0.96);
}
"""
	var mat := ShaderMaterial.new()
	mat.shader = sh
	frost.material = mat
	frost.visible = false
	frost.mouse_filter = MOUSE_FILTER_IGNORE
	# 静态层渲染到 SubViewport 纹理：签名不变时每帧只贴一张图，
	# 不再逐帧提交数百个多边形/文字绘制命令
	bg_viewport = SubViewport.new()
	bg_viewport.size = Vector2i(1917, 884)
	bg_viewport.transparent_bg = true
	bg_viewport.render_target_update_mode = SubViewport.UPDATE_ONCE
	bg_node = LayerDraw.new()
	bg_node.main = self
	bg_node.layer = 0
	bg_node.set_anchors_preset(Control.PRESET_FULL_RECT)
	bg_node.mouse_filter = MOUSE_FILTER_IGNORE
	bg_viewport.add_child(bg_node)
	add_child(bg_viewport)
	bg_rect = TextureRect.new()
	bg_rect.texture = bg_viewport.get_texture()
	bg_rect.expand_mode = TextureRect.EXPAND_IGNORE_SIZE
	bg_rect.stretch_mode = TextureRect.STRETCH_SCALE
	bg_rect.set_anchors_preset(Control.PRESET_FULL_RECT)
	bg_rect.mouse_filter = MOUSE_FILTER_IGNORE
	add_child(bg_rect)
	dyn_node = LayerDraw.new()
	dyn_node.main = self
	dyn_node.layer = 2
	dyn_node.set_anchors_preset(Control.PRESET_FULL_RECT)
	dyn_node.mouse_filter = MOUSE_FILTER_IGNORE
	add_child(dyn_node)
	add_child(frost)
	overlay_node = LayerDraw.new()
	overlay_node.main = self
	overlay_node.layer = 1
	overlay_node.set_anchors_preset(Control.PRESET_FULL_RECT)
	overlay_node.mouse_filter = MOUSE_FILTER_IGNORE
	add_child(overlay_node)

	_init_float_cards()
	_init_hand()
	_make_radial_textures()
	_generate_card_textures()

	for a in OS.get_cmdline_user_args():
		if a.begins_with("--shot="):
			var parts := a.trim_prefix("--shot=").split(":")
			shot_mode = parts[0]
			shot_path = parts[1] if parts.size() > 1 else "/tmp/shot.png"
	if shot_mode != "":
		launch_done = true
		rng.seed = 20261213
		if shot_mode == "table":
			_start_game("full")
			_finish_deal()
		elif shot_mode == "settings":
			overlay = "settings"
		elif shot_mode == "changelog":
			overlay = "changelog"
		elif shot_mode == "bomb":
			_start_game("full")
			_finish_deal()
			# 截图用：找一手炸弹真出触发特效（无则任意领出）
			var bomb_cards: Array = []
			for g in Guandan.group_hand(hand, round_level):
				if g["is_bomb"]:
					bomb_cards = g["cards"]
					break
			if bomb_cards.is_empty():
				bomb_cards = Guandan.find_lead(hand, round_level, 27)
			_do_play(0, bomb_cards)
			fx_t = 0.05
		elif shot_mode == "settlement":
			_start_game("quick")
			_finish_deal()
			finished = [0, 2, 1, 3]
			_settle()
			phase = "settlement"
			settle_delay = -1.0
		shot_t = 3.4 if shot_mode == "home" else 0.4


func _card(rank: String, suit: String) -> Dictionary:
	return {"rank": rank, "suit": suit}


func _init_hand() -> void:
	hand = [
		_card("大王", ""), _card("小王", ""), _card("2", "♥"),
		_card("A", "♠"), _card("A", "♥"),
		_card("K", "♠"), _card("K", "♥"), _card("K", "♣"),
		_card("Q", "♠"), _card("Q", "♥"),
		_card("J", "♠"), _card("J", "♥"), _card("J", "♣"),
		_card("10", "♠"), _card("10", "♥"), _card("10", "♣"),
		_card("9", "♠"), _card("9", "♥"),
		_card("8", "♠"), _card("8", "♥"), _card("8", "♣"), _card("8", "♦"),
		_card("7", "♠"), _card("7", "♥"),
		_card("6", "♥"), _card("5", "♥"), _card("3", "♦"),
	]
	selected.clear()
	for i in hand.size():
		selected.append(false)
	counts = [27, 27, 27, 27]


func _init_float_cards() -> void:
	# HomeView specs 原样：牌面/相对位置/旋转角
	var specs := [
		["大王", "", 0.10, 0.22, -14.0],
		["A", "♠", 0.24, 0.78, 10.0],
		["K", "♥", 0.88, 0.20, 13.0],
		["小王", "", 0.91, 0.76, -10.0],
		["Q", "♦", 0.05, 0.52, 8.0],
		["J", "♣", 0.96, 0.48, -7.0],
		["10", "♥", 0.36, 0.13, -6.0],
		["9", "♠", 0.66, 0.86, 7.0],
		["8", "♦", 0.70, 0.11, 5.0],
	]
	float_cards.clear()
	for sp in specs:
		var ang := rng.randf_range(0.0, TAU)
		var spd := rng.randf_range(30.0, 52.0) # targetSpeeds 30...52
		float_cards.append({
			"rank": sp[0], "suit": sp[1],
			"rel": Vector2(sp[2], sp[3]), "pos": Vector2.ZERO,
			"vel": Vector2(cos(ang), sin(ang)) * spd,
			"target": spd,
			"rot": deg_to_rad(float(sp[4])),
			"vr": deg_to_rad(rng.randf_range(-9.0, 9.0)),
			"placed": false,
		})


# ---------------- 坐标/绘制工具（全部 pt） ----------------

func P(x: float, y: float) -> Vector2:
	return Vector2(x * s, y * s)


func R(x: float, y: float, w: float, h: float) -> Rect2:
	return Rect2(x * s, y * s, w * s, h * s)


func RR(r: Rect2) -> Rect2: # pt Rect2 -> px
	return Rect2(r.position * s, r.size * s)


func _rounded_pts(r: Rect2, radius: float) -> PackedVector2Array:
	# 圆角矩形轮廓点（pt 坐标），按尺寸/半径缓存形状后平移
	var rad := clampf(radius, 0.0, minf(r.size.x, r.size.y) / 2.0)
	var key := "%d_%d_%d" % [int(round(r.size.x * 2)), int(round(r.size.y * 2)),
		int(round(rad * 2))]
	var base: PackedVector2Array
	if rrect_pts_cache.has(key):
		base = rrect_pts_cache[key]
	else:
		base = PackedVector2Array()
		if rad < 0.6:
			base = PackedVector2Array([Vector2.ZERO, Vector2(r.size.x, 0),
				r.size, Vector2(0, r.size.y)])
		else:
			var seg := clampi(int(rad / 3.0), 3, 8)
			var corners := [Vector2(r.size.x - rad, rad), Vector2(r.size.x - rad, r.size.y - rad),
				Vector2(rad, r.size.y - rad), Vector2(rad, rad)]
			for ci in 4:
				var start := -PI / 2.0 + ci * PI / 2.0
				for i in seg + 1:
					var ang := start + (PI / 2.0) * float(i) / seg
					base.append(corners[ci] + Vector2(cos(ang), sin(ang)) * rad)
		rrect_pts_cache[key] = base
	var pts := PackedVector2Array()
	pts.resize(base.size())
	for i in base.size():
		pts[i] = (base[i] + r.position) * s
	return pts


func _rrect(r: Rect2, bg: Color, border: Color = Color(0, 0, 0, 0),
		bw: float = 0.0, radius: float = 10.0) -> void:
	# 多边形填充+描边，替代每帧新建 StyleBoxFlat（旧实现每帧数百个）
	if bg.a > 0.003:
		cv.draw_colored_polygon(_rounded_pts(r, radius), bg)
	if bw > 0.0 and border.a > 0.003:
		var inner := r.grow(-bw / 2.0)
		var pts := _rounded_pts(inner, maxf(0.0, radius - bw / 2.0))
		pts.append(pts[0])
		cv.draw_polyline(pts, border, bw * s, true)


func _grad_texture(top: Color, bottom: Color) -> Texture2D:
	var key := "%s|%s" % [top.to_html(), bottom.to_html()]
	if grad_tex_cache.has(key):
		return grad_tex_cache[key]
	var img := Image.create(1, 64, false, Image.FORMAT_RGBA8)
	for y in 64:
		img.set_pixel(0, y, top.lerp(bottom, float(y) / 63.0))
	var tex := ImageTexture.create_from_image(img)
	grad_tex_cache[key] = tex
	return tex


func _grad_rect(r: Rect2, top: Color, bottom: Color, radius: float = 10.0) -> void:
	# 单次带 UV 的多边形绘制，替代原先最多 72 条分带 StyleBox
	var pts := _rounded_pts(r, radius)
	var uvs := PackedVector2Array()
	uvs.resize(pts.size())
	var y0 := r.position.y * s
	var hh := maxf(1.0, r.size.y * s)
	for i in pts.size():
		uvs[i] = Vector2(0.5, clampf((pts[i].y - y0) / hh, 0.0, 1.0))
	cv.draw_polygon(pts, PackedColorArray([Color.WHITE]), uvs,
		_grad_texture(top, bottom))


func _make_radial_textures() -> void:
	# 首页光晕与牌桌暗角预渲染成径向渐变纹理，替代每帧十余层全屏椭圆/圆弧叠加
	var n := 256
	var glow := Image.create(n, n, false, Image.FORMAT_RGBA8)
	var vig := Image.create(n, n, false, Image.FORMAT_RGBA8)
	for y in n:
		for x in n:
			var d := Vector2(float(x) / n - 0.5, float(y) / n - 0.5).length() * 2.0
			var ga := 0.46 * pow(clampf(1.0 - d, 0.0, 1.0), 1.6)
			glow.set_pixel(x, y, Color(FELT.r, FELT.g, FELT.b, ga))
			var va := 0.30 * pow(clampf((d - 0.52) / 0.48, 0.0, 1.0), 1.7)
			vig.set_pixel(x, y, Color(0, 0, 0, va))
	glow_tex = ImageTexture.create_from_image(glow)
	vignette_tex = ImageTexture.create_from_image(vig)


func _text_w(txt: String, size: float) -> float:
	var fs := int(round(size * s))
	var key := txt + "|" + str(fs)
	if text_w_cache.has(key):
		return float(text_w_cache[key]) / s
	var w := font.get_string_size(txt, HORIZONTAL_ALIGNMENT_LEFT, -1, fs).x
	if text_w_cache.size() > 4000:
		text_w_cache.clear()
	text_w_cache[key] = w
	return w / s


func _text(cx: float, cy: float, txt: String, size: float, color: Color) -> void:
	var fs := int(round(size * s))
	var w := _text_w(txt, size) * s
	cv.draw_string(font, Vector2(cx * s - w / 2.0, cy * s + size * 0.36 * s),
		txt, HORIZONTAL_ALIGNMENT_LEFT, -1, fs, color)


func _text_left(x: float, cy: float, txt: String, size: float, color: Color) -> void:
	cv.draw_string(font, Vector2(x * s, cy * s + size * 0.36 * s),
		txt, HORIZONTAL_ALIGNMENT_LEFT, -1, int(round(size * s)), color)


func _text_shadow(cx: float, cy: float, txt: String, size: float,
		color: Color, shadow: Color, dy: float = 3.0) -> void:
	_text(cx, cy + dy, txt, size, shadow)
	_text(cx, cy, txt, size, color)


func _wrap(txt: String, size: float, max_w: float) -> Array:
	var key := txt + "|" + str(int(round(size * s))) + "|" + str(int(round(max_w * 2)))
	if wrap_cache.has(key):
		return wrap_cache[key]
	var lines: Array = []
	var cur := ""
	for i in txt.length():
		var ch := txt[i]
		if _text_w(cur + ch, size) > max_w and cur != "":
			lines.append(cur)
			cur = ch
		else:
			cur += ch
	if cur != "":
		lines.append(cur)
	wrap_cache[key] = lines
	return lines


func _suit_color(suit: String) -> Color:
	return CARD_RED if suit == "♥" or suit == "♦" else CARD_BLACK


func _add_btn(id: String, rect: Rect2) -> void:
	var entry := {"id": id, "rect": rect}
	if drawing_layer == 1:
		overlay_buttons.append(entry)
	elif drawing_layer == 2:
		dyn_buttons.append(entry)
	else:
		buttons.append(entry)


# NavyGoldButtonStyle：圆角10、深蓝渐变或金渐变、金边1.2、阴影、按压0.94
func _navy_gold_btn(r: Rect2, prominent: bool = false, glow: bool = false,
		dimmed: bool = false, pressed: bool = false, alpha: float = 1.0) -> void:
	var rect := r
	if pressed:
		rect = Rect2(r.get_center() - r.size * 0.47, r.size * 0.94)
		alpha *= 0.85
	# 阴影
	var sh_col := Color(GOLD.r, GOLD.g, GOLD.b, 0.55 * alpha) if glow \
		else Color(0, 0, 0, 0.45 * alpha)
	_rrect(Rect2(rect.position + Vector2(0, 2), rect.size), sh_col,
		Color(0, 0, 0, 0), 0, 10)
	if prominent:
		_grad_rect(rect, _a(GOLD_LIGHT, alpha), _a(GOLD_DARK, alpha), 10)
	elif dimmed:
		_grad_rect(rect, _a(Color(0.13, 0.15, 0.19), alpha),
			_a(Color(0.08, 0.09, 0.12), alpha), 10)
	else:
		_grad_rect(rect, _a(NAVY_LIGHT, alpha), _a(NAVY, alpha), 10)
	var bc := Color(0.35, 0.38, 0.43, 0.7 * alpha) if dimmed else _a(GOLD, alpha)
	_rrect(rect, Color(0, 0, 0, 0), bc, 1.6 if glow else 1.2, 10)


func _a(c: Color, alpha: float) -> Color:
	return Color(c.r, c.g, c.b, c.a * alpha)


# 小图标（SF Symbol 仿绘）：wifi/book/gear/doc/house/restart/megaphone/music/speaker/speed/wave/photo/slider
func _icon(kind: String, c: Vector2, size: float, color: Color) -> void:
	var u := size / 16.0
	match kind:
		"wifi":
			for i in 3:
				var rr := (3.5 + float(i) * 3.2) * u
				cv.draw_arc(P(c.x, c.y + 4.5 * u), rr * s, PI * 1.22, PI * 1.78,
					24, color, 1.7 * u * s, true)
			cv.draw_circle(P(c.x, c.y + 4.5 * u), 1.6 * u * s, color)
		"book":
			_rrect(Rect2(c.x - 6 * u, c.y - 7 * u, 12 * u, 14 * u), color,
				Color(0, 0, 0, 0), 0, 2 * u)
			cv.draw_line(P(c.x, c.y - 7 * u), P(c.x, c.y + 7 * u),
				Color(0.04, 0.10, 0.22, color.a), 1.4 * u * s, true)
		"gear":
			for i in 8:
				var ang := float(i) / 8.0 * TAU
				cv.draw_line(P(c.x + cos(ang) * 4.6 * u, c.y + sin(ang) * 4.6 * u),
					P(c.x + cos(ang) * 7.2 * u, c.y + sin(ang) * 7.2 * u),
					color, 2.4 * u * s, true)
			cv.draw_circle(P(c.x, c.y), 4.6 * u * s, color)
			cv.draw_circle(P(c.x, c.y), 2.0 * u * s, Color(0.04, 0.10, 0.22, color.a))
		"doc":
			_rrect(Rect2(c.x - 5.5 * u, c.y - 7.5 * u, 11 * u, 15 * u), color,
				Color(0, 0, 0, 0), 0, 2 * u)
			for i in 3:
				cv.draw_line(P(c.x - 3 * u, c.y - 3.5 * u + i * 3.4 * u),
					P(c.x + 3 * u, c.y - 3.5 * u + i * 3.4 * u),
					Color(0.04, 0.10, 0.22, color.a), 1.3 * u * s, true)
		"house":
			cv.draw_colored_polygon(PackedVector2Array([
				P(c.x, c.y - 7.5 * u), P(c.x + 7.5 * u, c.y - 0.5 * u),
				P(c.x + 5.5 * u, c.y - 0.5 * u), P(c.x + 5.5 * u, c.y + 7 * u),
				P(c.x - 5.5 * u, c.y + 7 * u), P(c.x - 5.5 * u, c.y - 0.5 * u),
				P(c.x - 7.5 * u, c.y - 0.5 * u)]), color)
		"restart":
			cv.draw_arc(P(c.x, c.y), 6.2 * u * s, PI * 0.35, PI * 2.05,
				32, color, 2.0 * u * s, true)
			var tip := c + Vector2(cos(PI * 0.35), sin(PI * 0.35)) * 6.2 * u
			cv.draw_colored_polygon(PackedVector2Array([
				P(tip.x + 3.6 * u, tip.y - 0.6 * u), P(tip.x - 0.8 * u, tip.y - 3.8 * u),
				P(tip.x - 0.6 * u, tip.y + 2.6 * u)]), color)
		"megaphone":
			cv.draw_colored_polygon(PackedVector2Array([
				P(c.x - 6 * u, c.y - 2.5 * u), P(c.x + 5 * u, c.y - 6.5 * u),
				P(c.x + 5 * u, c.y + 6.5 * u), P(c.x - 6 * u, c.y + 2.5 * u)]), color)
			_rrect(Rect2(c.x - 4.5 * u, c.y + 2 * u, 3 * u, 5.5 * u), color,
				Color(0, 0, 0, 0), 0, 1 * u)
		"music":
			cv.draw_circle(P(c.x - 3.5 * u, c.y + 5 * u), 3.2 * u * s, color)
			cv.draw_line(P(c.x - 0.6 * u, c.y + 5 * u), P(c.x - 0.6 * u, c.y - 6 * u),
				color, 2.0 * u * s, true)
			cv.draw_colored_polygon(PackedVector2Array([
				P(c.x - 0.6 * u, c.y - 6 * u), P(c.x + 6 * u, c.y - 8 * u),
				P(c.x + 6 * u, c.y - 3.5 * u), P(c.x - 0.6 * u, c.y - 1.8 * u)]), color)
		"speaker":
			cv.draw_colored_polygon(PackedVector2Array([
				P(c.x - 7 * u, c.y - 2.5 * u), P(c.x - 3 * u, c.y - 2.5 * u),
				P(c.x + 2 * u, c.y - 6.5 * u), P(c.x + 2 * u, c.y + 6.5 * u),
				P(c.x - 3 * u, c.y + 2.5 * u), P(c.x - 7 * u, c.y + 2.5 * u)]), color)
			for i in 2:
				cv.draw_arc(P(c.x + 2.5 * u, c.y), (3.5 + i * 3.0) * u * s,
					-PI * 0.32, PI * 0.32, 20, color, 1.7 * u * s, true)
		"speed":
			cv.draw_arc(P(c.x, c.y + 2 * u), 7 * u * s, PI * 1.05, PI * 1.95,
				28, color, 2.0 * u * s, true)
			cv.draw_line(P(c.x, c.y + 2 * u), P(c.x + 4.5 * u, c.y - 3.5 * u),
				color, 2.0 * u * s, true)
			cv.draw_circle(P(c.x, c.y + 2 * u), 1.8 * u * s, color)
		"wave":
			for i in 5:
				var hh: float = [4.0, 9.0, 13.0, 9.0, 4.0][i] * u
				cv.draw_line(P(c.x + (float(i) - 2.0) * 3.4 * u, c.y - hh / 2),
					P(c.x + (float(i) - 2.0) * 3.4 * u, c.y + hh / 2),
					color, 2.2 * u * s, true)
		"photo":
			_rrect(Rect2(c.x - 7.5 * u, c.y - 6 * u, 15 * u, 12 * u),
				Color(0, 0, 0, 0), color, 1.6 * u, 2 * u)
			cv.draw_circle(P(c.x - 3.5 * u, c.y - 2.5 * u), 1.8 * u * s, color)
			cv.draw_colored_polygon(PackedVector2Array([
				P(c.x - 7 * u, c.y + 5.5 * u), P(c.x - 1 * u, c.y - 1 * u),
				P(c.x + 3 * u, c.y + 2.5 * u), P(c.x + 5.5 * u, c.y - 0.5 * u),
				P(c.x + 7 * u, c.y + 5.5 * u)]), color)
		"slider":
			cv.draw_line(P(c.x - 7 * u, c.y), P(c.x + 7 * u, c.y), color, 2.0 * u * s, true)
			cv.draw_circle(P(c.x + 2 * u, c.y), 3.4 * u * s, color)
		"alarm":
			cv.draw_arc(P(c.x, c.y + 1.5 * u), 5.6 * u * s, 0, TAU, 32,
				color, 1.8 * u * s, true)
			cv.draw_line(P(c.x, c.y + 1.5 * u), P(c.x, c.y - 2.2 * u),
				color, 1.6 * u * s, true)
			cv.draw_line(P(c.x, c.y + 1.5 * u), P(c.x + 3.0 * u, c.y + 2.8 * u),
				color, 1.6 * u * s, true)
			cv.draw_line(P(c.x - 4.5 * u, c.y - 5.5 * u), P(c.x - 6.5 * u, c.y - 7.5 * u),
				color, 2.0 * u * s, true)
			cv.draw_line(P(c.x + 4.5 * u, c.y - 5.5 * u), P(c.x + 6.5 * u, c.y - 7.5 * u),
				color, 2.0 * u * s, true)


# CardFaceView（CardView.swift）：width 决定全部比例，高=宽*1.42
func _draw_card(r: Rect2, rank: String, suit: String, alpha: float = 1.0,
		is_selected: bool = false, dimmed: bool = false) -> void:
	# 牌面纹理缓存命中时一次贴图（基准牌宽 58pt，纹理含阴影边距）
	if card_tex_ready and not generating_card_tex:
		var key := rank + suit + ("_sel" if is_selected else "")
		if card_tex_cache.has(key):
			var k := r.size.x / 58.0
			var mod := Color(1, 1, 1, alpha)
			if dimmed:
				mod = Color(0.80, 0.80, 0.84, alpha * 0.82)
			cv.draw_texture_rect(card_tex_cache[key],
				Rect2((r.position - Vector2(6, 4) * k) * s,
					Vector2(70, 94.36) * k * s), false, mod)
			_draw_level_badge(r, rank, suit, alpha)
			return
	var w := r.size.x
	var h := r.size.y
	var radius := maxf(4.0, w * 0.12)
	if dimmed:
		alpha *= 0.82
	# 阴影
	var sh := Color(GOLD.r, GOLD.g, GOLD.b, 0.65 * alpha) if is_selected \
		else Color(NAVY_DEEP.r, NAVY_DEEP.g, NAVY_DEEP.b, 0.35 * alpha)
	_rrect(Rect2(r.position + Vector2(0, 2), r.size), sh, Color(0, 0, 0, 0), 0, radius)
	if rank == "大王" or rank == "小王":
		var tex: Texture2D = tex_joker_big if rank == "大王" else tex_joker_small
		_draw_tex_fill(tex, r, alpha, radius)
		# 左上角小字标注胶囊
		var label := rank
		var fs := maxf(8.0, w * 0.19)
		var lw := _text_w(label, fs) + 8
		var lh := fs * 1.25 + 2
		var lr := Rect2(r.position + Vector2(w * 0.05, w * 0.05), Vector2(lw, lh))
		_rrect(lr, Color(0, 0, 0, 0.62 * alpha),
			_a(GOLD if rank == "大王" else Color(1, 1, 1, 0.7), alpha),
			0.8, lh / 2)
		_text(lr.get_center().x, lr.get_center().y, label, fs,
			_a(GOLD_LIGHT if rank == "大王" else Color.WHITE, alpha))
	else:
		_grad_rect(r, Color(1, 1, 1, alpha), Color(0.96, 0.94, 0.88, alpha), radius)
		var ink := _a(_suit_color(suit), alpha)
		if dimmed:
			ink = ink.lerp(Color(0.45, 0.45, 0.48, alpha), 0.35)
		# 左上角点数+花色（spacing -w*0.04，padding 左0.09w 上0.05w）
		var rank_fs := w * 0.34
		var suit_fs := w * 0.30
		var tx := r.position.x + w * 0.09 + _text_w(rank, rank_fs) / 2
		_text(tx, r.position.y + w * 0.05 + rank_fs * 0.58, rank, rank_fs, ink)
		_text(r.position.x + w * 0.09 + _text_w(suit, suit_fs) / 2,
			r.position.y + w * 0.05 + rank_fs * 1.16 - w * 0.04 + suit_fs * 0.5,
			suit, suit_fs, ink)
		# 中央大花色 offset(0.10w, 0.16h)，字号0.62w
		_text(r.get_center().x + w * 0.10, r.get_center().y + h * 0.16,
			suit, w * 0.62, Color(ink.r, ink.g, ink.b, 0.92 * alpha))
		if not generating_card_tex:
			_draw_level_badge(r, rank, suit, alpha)
	# 描边
	_rrect(r, Color(0, 0, 0, 0),
		_a(GOLD if is_selected else Color(GOLD_DARK.r, GOLD_DARK.g, GOLD_DARK.b, 0.38), alpha),
		2.4 if is_selected else 0.8, radius)


func _draw_level_badge(r: Rect2, rank: String, suit: String, alpha: float) -> void:
	# 级牌/逢人配角标：红桃级牌=配，其余级牌=级（随本局级牌变化，
	# 不进牌面纹理缓存，动态叠画）
	if rank != Guandan.rank_text(round_level):
		return
	var w := r.size.x
	var badge := "配" if suit == "♥" else "级"
	var bfs := maxf(8.0, w * 0.20)
	var bw2 := _text_w(badge, bfs) + 8
	var bh2 := bfs * 1.25 + 2
	var br := Rect2(r.position.x + w - w * 0.05 - bw2,
		r.position.y + w * 0.05, bw2, bh2)
	_grad_rect(br, _a(GOLD_LIGHT, alpha), _a(GOLD_DARK, alpha), bh2 / 2)
	_rrect(br, Color(0, 0, 0, 0), _a(GOLD_DARK, alpha), 0.8, bh2 / 2)
	_text(br.get_center().x, br.get_center().y, badge, bfs,
		Color(0.30, 0.18, 0.0, alpha))


func _generate_card_textures() -> void:
	# 启动时把用到的牌面（普通/选中两态）各渲染一次成纹理，之后贴图复用
	var combos: Dictionary = {}
	for suit in ["♠", "♥", "♣", "♦"]:
		for r in range(2, 15):
			var rank := Guandan.rank_text(r)
			combos[rank + suit] = [rank, suit]
	combos["小王"] = ["小王", ""]
	combos["大王"] = ["大王", ""]
	var jobs: Array = []
	for key in combos:
		for sel in [false, true]:
			var vp := SubViewport.new()
			vp.size = Vector2i(210, 283) # 70x94.36pt @3x
			vp.transparent_bg = true
			vp.render_target_update_mode = SubViewport.UPDATE_ONCE
			var node := LayerDraw.new()
			node.main = self
			node.layer = 99
			node.card_rank = combos[key][0]
			node.card_suit = combos[key][1]
			node.card_selected = sel
			node.set_anchors_preset(Control.PRESET_FULL_RECT)
			vp.add_child(node)
			add_child(vp)
			jobs.append([vp, key + ("_sel" if sel else "")])
	await RenderingServer.frame_post_draw
	await RenderingServer.frame_post_draw
	for job in jobs:
		var vp: SubViewport = job[0]
		var img := vp.get_texture().get_image()
		if img and img.get_width() == 210:
			img.generate_mipmaps()
			card_tex_cache[job[1]] = ImageTexture.create_from_image(img)
		vp.queue_free()
	card_tex_ready = not card_tex_cache.is_empty()
	bg_sig = "" # 触发静态层用纹理重绘一次


func _draw_tex_fill(tex: Texture2D, r: Rect2, alpha: float, _radius: float) -> void:
	# scaledToFill + 圆角裁切近似：等比裁切填满（大小王完整显示不裁 JO）
	var ts := tex.get_size()
	var scale := maxf(r.size.x / ts.x, r.size.y / ts.y)
	var src := Rect2(Vector2((ts.x - r.size.x / scale) / 2,
		(ts.y - r.size.y / scale) / 2), Vector2(r.size.x / scale, r.size.y / scale))
	cv.draw_texture_rect_region(tex, RR(r), src, Color(1, 1, 1, alpha))


func _draw_card_back(r: Rect2, alpha: float = 1.0) -> void:
	# CardBackView：白边框 + 亮宝蓝面板 padding0.07w + 金框 + 菱形
	var w := r.size.x
	_rrect(Rect2(r.position + Vector2(0, 1.5), r.size),
		Color(NAVY.r, NAVY.g, NAVY.b, 0.30 * alpha), Color(0, 0, 0, 0), 0,
		maxf(3.0, w * 0.12))
	_rrect(r, Color(0.98, 0.96, 0.90, alpha), _a(GOLD, alpha), 1.4,
		maxf(3.0, w * 0.12))
	var inner := r.grow(-w * 0.07)
	_grad_rect(inner, Color(0.18, 0.36, 0.68, alpha),
		Color(0.10, 0.22, 0.50, alpha), maxf(2.0, w * 0.08))
	_rrect(inner, Color(0, 0, 0, 0), _a(GOLD, alpha), 1.2, maxf(2.0, w * 0.08))
	var c := r.get_center()
	var d := w * 0.17
	cv.draw_colored_polygon(PackedVector2Array([
		P(c.x, c.y - d * 1.35), P(c.x + d, c.y), P(c.x, c.y + d * 1.35),
		P(c.x - d, c.y)]), _a(GOLD_LIGHT, alpha))


# ---------------- 布局常量（TableView.body 原样） ----------------

func _card_w() -> float:
	return minf(58.0, maxf(46.0, wp / 14.3)) if wp > hp \
		else minf(50.0, maxf(38.0, wp / 11.5))


func _hand_h() -> float:
	return _card_w() * 1.42 + 60.0


func _hand_top() -> float:
	return hp - 4.0 - 46.0 - _hand_h()


func _action_pos() -> Vector2:
	return Vector2(wp / 2, _hand_top() - (84.0 if grouped else 52.0))


func _seat_center(seat: int) -> Vector2:
	# seatBadge position：对家(2)顶中 y34，左(1)/右(3) x=margin+56 / w-margin-56，y=h*0.34
	match seat:
		1:
			return Vector2(12 + 56, hp * 0.34)
		2:
			return Vector2(wp / 2, 34)
		3:
			return Vector2(wp - 12 - 56, hp * 0.34)
		_:
			return Vector2(12 + 47, hp - 23) # 己方进底部栏（紧凑徽章中心近似）


func _played_center(seat: int) -> Vector2:
	match seat:
		1:
			return Vector2(wp * 0.29, hp * 0.38)
		2:
			return Vector2(wp / 2, hp * 0.31)
		3:
			return Vector2(wp * 0.71, hp * 0.38)
		_:
			return Vector2(wp / 2 + 16, _hand_top() - 50)


func _clock_pos(seat: int) -> Vector2:
	match seat:
		1:
			return Vector2(68, hp * 0.34 + 68)
		2:
			return Vector2(wp / 2 - 136, 34)
		3:
			return Vector2(wp - 68, hp * 0.34 + 68)
		_:
			return Vector2(wp / 2 - 96, _hand_top() - 62)


# ---------------- 游戏逻辑（对照 GameState.swift 单机流程） ----------------

const NAME_POOLS := {
	1: ["大壮", "铁牛", "老根", "大山", "石头", "虎子", "刚子", "大强", "雷子", "山哥", "老黑", "铁山", "洪亮", "大海"],
	2: ["阿哲", "子轩", "明轩", "浩宇", "文博", "俊熙", "晨阳", "嘉言", "书航", "润泽", "天宇", "子睿", "景明", "怀远"],
	3: ["小花", "小雪", "朵朵", "小月", "晴晴", "小雨", "甜甜", "小琳", "梦琪", "晓彤", "欣怡", "婉儿", "小桃", "灵儿"],
}


func _load_settings() -> void:
	var cfg := ConfigFile.new()
	if cfg.load("user://settings.cfg") == OK:
		set_bgm = bool(cfg.get_value("settings", "bgm", true))
		set_sfx = bool(cfg.get_value("settings", "sfx", true))
		set_vib = bool(cfg.get_value("settings", "vib", true))
		set_fps = bool(cfg.get_value("settings", "fps", false))
		set_scale = clampf(float(cfg.get_value("settings", "scale", 100.0)), 70.0, 130.0)
		set_bg = str(cfg.get_value("settings", "tableBg", "square1"))


func _save_settings() -> void:
	var cfg := ConfigFile.new()
	cfg.set_value("settings", "bgm", set_bgm)
	cfg.set_value("settings", "sfx", set_sfx)
	cfg.set_value("settings", "vib", set_vib)
	cfg.set_value("settings", "fps", set_fps)
	cfg.set_value("settings", "scale", set_scale)
	cfg.set_value("settings", "tableBg", set_bg)
	cfg.save("user://settings.cfg")


func _randomize_ai() -> void:
	# 名字/头像/声音同批分配：开新对局/整场重开才重抽，局间不变
	names[0] = "你"
	for seat in range(1, 4):
		var pool: Array = NAME_POOLS[seat]
		var choices := pool.filter(func(n): return n != names[seat])
		if choices.is_empty():
			choices = pool
		names[seat] = choices[rng.randi_range(0, choices.size() - 1)]
	var males := ["male1", "male2"]
	if rng.randf() < 0.5:
		males.reverse()
	var female := "female1" if rng.randf() < 0.5 else "female2"
	tex_avatars = [tex_avatar_options["self"], tex_avatar_options[males[0]],
		tex_avatar_options[males[1]], tex_avatar_options[female]]
	if sound:
		sound.set_voice_speakers([0, 1 if males[0] == "male1" else 2,
			1 if males[1] == "male1" else 2, 3])


func _start_game(m: String) -> void:
	mode = m
	team_level_idx = [0, 0]
	round_level = 2
	last_finish = []
	match_over = false
	trustee = false
	_randomize_ai()
	state = "table"
	overlay = ""
	_start_round(true)


func _restart_round() -> void:
	# 重开本局：重新发牌，级别不变，名字不变，不进贡红桃3先出
	trustee = false
	match_over = false
	state = "table"
	overlay = ""
	_start_round(true)


func _next_round() -> void:
	if mode == "quick":
		_go_home()
		return
	if match_over:
		team_level_idx = [0, 0]
		round_level = 2
		last_finish = []
		match_over = false
		trustee = false
		_randomize_ai()
		state = "table"
		_start_round(true)
		return
	state = "table"
	_start_round(false)


func _start_round(first: bool) -> void:
	game_token += 1
	turn_seq += 1
	hands = Guandan.deal(round_level, rng)
	hand = hands[0]
	finished = []
	played.clear()
	pass_flag.clear()
	combo_name.clear()
	last_play = {}
	selected.clear()
	for i in hand.size():
		selected.append(false)
	passes = 0
	jiefeng_seat = -1
	bomb_count = 0
	hint_step = 0
	sf_cycle_suit = ""
	last_pass_key.clear()
	grouped = false
	grouped_groups = []
	alarm_seats.clear()
	fx_t = -1.0
	bubble.clear()
	bubble_until.clear()
	tribute_note = ""
	tribute_events = []
	no_beat = false
	ai_thinking_seat = -1
	ai_has_pending = false
	settle_delay = -1.0
	countdown = 15.0
	counts = [0, 0, 0, 0]
	var leader: int
	var note: String
	if first or last_finish.size() != 4:
		leader = Guandan.first_leader_hearts3(hands)
		note = "红桃 3 先出"
	else:
		var res := _do_tribute()
		leader = int(res["leader"])
		note = str(res["note"])
		tribute_note = note
		hand = hands[0]
		selected.clear()
		for i in hand.size():
			selected.append(false)
	pending_leader = leader
	pending_note = note
	current_seat = leader
	first_mark_seat = leader
	deal_t = 0.0
	deal_sound_step = -1
	phase = "dealing"
	broadcast = "发牌中…"


func _do_tribute() -> Dictionary:
	var plan := Guandan.tribute_plan(last_finish, hands, round_level)
	var notes: Array = []
	var events: Array = []
	if bool(plan.get("anti_tribute", false)):
		for giver in plan["givers"]:
			notes.append(names[giver] + " 抗贡")
			events.append({"seat": giver, "key": "kang", "text": "抗贡了"})
		tribute_events = events
		return {"leader": plan["leader"], "note": "；".join(notes) + "。"}
	var applied := Guandan.apply_tribute(hands, last_finish, round_level)
	hands = applied["hands"]
	for t in applied["transfers"]:
		events.append({"seat": t["giver"], "key": "trib1", "text": "进贡给你"})
		if not t["back"].is_empty():
			events.append({"seat": t["receiver"], "key": "trib2", "text": "还贡给你"})
		notes.append(names[t["giver"]] + " 进贡 " + _card_name(t["gift"])
			+ " 给 " + names[t["receiver"]])
	tribute_events = events
	return {"leader": applied["leader"], "note": "；".join(notes) + "。"}


func _card_name(c: Dictionary) -> String:
	if c["rank"] == "大王" or c["rank"] == "小王":
		return c["rank"]
	return c["suit"] + c["rank"]


func _finish_deal() -> void:
	if phase != "dealing":
		return
	counts = [hands[0].size(), hands[1].size(), hands[2].size(), hands[3].size()]
	var leader := pending_leader
	broadcast = (pending_note + " · " if pending_note != "" else "") \
		+ names[leader] + " 先出牌。本局打 " + Guandan.rank_text(round_level) \
		+ "，红桃 " + Guandan.rank_text(round_level) + " 是逢人配。"
	if not tribute_events.is_empty():
		phase = "tribute"
		tribute_t = 1.6
		for ev in tribute_events:
			_speak(int(ev["seat"]), str(ev["key"]), str(ev["text"]))
		tribute_events = []
	else:
		_begin_playing(leader)


func _begin_playing(leader: int) -> void:
	var greets := [["greet1", "来吧"], ["greet2", "这把我赢定了"],
		["greet3", "手下留情"], ["greet4", "我牌不错哦"]]
	if rng.randf() < 0.85:
		var g: Array = greets[rng.randi_range(0, 3)]
		_speak(leader, g[0], g[1])
	if rng.randf() < 0.5:
		var others := [0, 1, 2, 3].filter(func(x): return x != leader)
		var seat: int = others[rng.randi_range(0, others.size() - 1)]
		var g: Array = greets[rng.randi_range(0, 3)]
		_speak(seat, g[0], g[1])
	_begin_turn(leader)


func _begin_turn(seat: int) -> void:
	current_seat = seat
	turn_seq += 1
	countdown = 15.0
	ai_thinking_seat = -1
	no_beat = false
	phase = "my" if seat == 0 and not trustee else "ai"
	if seat != 0 or trustee:
		_schedule_ai(seat)
	else:
		_check_no_beat()


func _check_no_beat() -> void:
	# v2.1.8：无牌可管显示透明金字提示，点空白过牌，15秒倒计时兜底
	if phase != "my" or trustee or last_play.is_empty() \
			or int(last_play["seat"]) == 0:
		return
	if Guandan.hint_list(hand, last_play["info"], round_level).is_empty():
		for i in selected.size():
			selected[i] = false
		no_beat = true


func _schedule_ai(seat: int) -> void:
	# AI 真实思考：立即真算候选/前瞻，呈现节奏按复杂度 1.2–2.5 秒
	var partner := (seat + 2) % 4
	var partner_remaining: int = 0 if finished.has(partner) else hands[partner].size()
	var last_seat := int(last_play.get("seat", -1))
	var prev: Variant = null
	if not last_play.is_empty() and last_seat != seat:
		prev = last_play["info"]
	var opponents := [(seat + 1) % 4, (seat + 3) % 4].filter(
		func(x): return not finished.has(x))
	var opponent_min := 27
	for o in opponents:
		opponent_min = mini(opponent_min, hands[o].size())
	var complexity := float(hands[seat].size()) / 27.0 \
		+ (0.35 if prev == null else (0.55 if bool(prev["is_bomb"]) else 0.15)) \
		+ (0.2 if opponent_min <= 2 or partner_remaining <= 2 else 0.0)
	ai_timer = clampf(1.05 + complexity * 0.9 + rng.randf_range(0.0, 0.25), 1.2, 2.5)
	ai_thinking_seat = seat
	var decision := Guandan.decide(hands[seat], prev, round_level, {
		"partner_winning": last_seat == partner,
		"partner_remaining": partner_remaining,
		"opponent_min_remaining": opponent_min,
	})
	ai_pending_cards = decision["cards"]
	ai_has_pending = true


func _go_home() -> void:
	game_token += 1
	turn_seq += 1
	state = "home"
	overlay = ""
	trustee = false
	phase = "idle"
	first_mark_seat = -1
	no_beat = false
	ai_thinking_seat = -1
	if sound:
		sound.clear_voice_queue()


func _selected_cards() -> Array:
	var out := []
	for i in hand.size():
		if selected[i]:
			out.append(hand[i])
	return out


func _select_cards(cards: Array) -> void:
	var ids := {}
	for c in cards:
		ids[int(c.get("id", -1))] = true
	for i in hand.size():
		selected[i] = ids.has(int(hand[i].get("id", -2)))


func _is_my_turn() -> bool:
	return state == "table" and phase == "my" and current_seat == 0 and not trustee


func _play_mine() -> void:
	if not _is_my_turn():
		return
	var cards := _selected_cards()
	if cards.is_empty():
		if sound: sound.error()
		broadcast = "先点选手牌，再出牌"
		return
	var info := Guandan.classify(cards, round_level)
	if not bool(info["valid"]):
		if sound: sound.error()
		broadcast = "这不是合法牌型，换一组合试试"
		return
	if not last_play.is_empty() and int(last_play["seat"]) != 0 \
			and not Guandan.can_beat(cards, last_play["info"], round_level):
		if sound: sound.error()
		broadcast = "管不住 " + names[int(last_play["seat"])] + " 的" \
			+ str(last_play["info"]["name"]) + "，换大一点的牌或点「不出」"
		return
	if sound: sound.click()
	no_beat = false
	_do_play(0, cards)


func _pass_mine() -> void:
	if not _is_my_turn():
		return
	if last_play.is_empty() or int(last_play["seat"]) == 0:
		if sound: sound.error()
		broadcast = "这一轮由你先出，不能不出"
		return
	no_beat = false
	_do_pass(0)


func _remove_cards(seat: int, cards: Array) -> void:
	var before: int = hands[seat].size()
	var ids := {}
	for c in cards:
		ids[int(c.get("id", -1))] = true
	hands[seat] = hands[seat].filter(
		func(c): return not ids.has(int(c.get("id", -2))))
	counts[seat] = hands[seat].size()
	if before > 10 and hands[seat].size() <= 10 and not hands[seat].is_empty() \
			and not alarm_seats.has(seat):
		alarm_seats[seat] = true
		if sound: sound.alarm()
	if seat == 0:
		hand = hands[0]
		selected.clear()
		for i in hand.size():
			selected.append(false)
		if grouped:
			_refresh_grouped()


func _refresh_grouped() -> void:
	grouped_groups = Guandan.group_hand(hand, round_level)
	var flat: Array = []
	for g in grouped_groups:
		flat.append_array(g["cards"])
	# 保持选中状态按 id 迁移
	var sel_ids := {}
	for i in hand.size():
		if selected[i]:
			sel_ids[int(hand[i].get("id", -1))] = true
	hand = flat
	hands[0] = hand
	selected.clear()
	for c in hand:
		selected.append(sel_ids.has(int(c.get("id", -2))))


func _do_play(seat: int, cards: Array) -> void:
	var info := Guandan.classify(cards, round_level)
	if not bool(info["valid"]):
		return
	ai_thinking_seat = -1
	first_mark_seat = -1
	var prev_last := last_play
	var was_beat := not prev_last.is_empty() and int(prev_last["seat"]) != seat
	var remaining: int = hands[seat].size() - cards.size()
	var is_first_finish := remaining == 0 and finished.is_empty()
	var bomb_like := bool(info["is_bomb"])
	if bomb_like:
		bomb_count += 1
	if sound:
		sound.play_cards()
		if info["type"] == "bomb" or info["type"] == "jokerBomb":
			sound.bomb(cards.size())
			if set_vib: sound.haptic(60)
	_show_fx(info, cards, seat)
	var bubble_text := _play_speech_text(info, cards)
	var was_jiefeng := jiefeng_seat == seat and not was_beat
	if was_jiefeng:
		_speak(seat, "jiefeng", "接风")
		bubble_text = "接风，" + bubble_text
		jiefeng_seat = -1
	elif was_beat and not bomb_like and rng.randf() < 0.38:
		var presses := [["dani", "大你"], ["yashang", "压上"], ["guanshang", "管上"],
			["pressx1", "拿下"], ["pressx2", "跟上了"], ["pressx3", "压死你"]]
		var pr: Array = presses[rng.randi_range(0, presses.size() - 1)]
		_speak(seat, pr[0], pr[1])
		bubble_text = pr[1] + "，" + bubble_text
	_speak(seat, _voice_key(info), bubble_text)
	if remaining == 0:
		_speak(seat, "wochuwanle", "我出完了")
		bubble_text += "，我出完了"
		if is_first_finish:
			_speak(seat, "touyou", "头游")
			bubble_text += "，头游！"
	elif remaining == 1:
		_speak(seat, "sheng1", "还剩一张")
		bubble_text += "，还剩一张"
	elif remaining == 2:
		_speak(seat, "sheng2", "还剩两张")
		bubble_text += "，还剩两张"
	elif remaining == 3:
		_speak(seat, "sheng3", "还剩三张")
		bubble_text += "，还剩三张"
	_set_bubble(seat, bubble_text)
	if info["type"] == "bomb" and rng.randf() < 0.6:
		var taunts := [["btaunt1", "炸你没商量"], ["btaunt2", "吃我一炸"]]
		var t: Array = taunts[rng.randi_range(0, 1)]
		_speak(seat, t[0], t[1])
	if info["type"] == "sflush" and rng.randf() < 0.6:
		_speak(seat, "sftaunt", "同花顺服不服")
	if info["type"] == "jokerBomb":
		_speak(seat, "twtaunt", "天王炸无敌了")
	if bomb_like and not prev_last.is_empty() \
			and int(prev_last["seat"]) != seat \
			and not finished.has(int(prev_last["seat"])) and rng.randf() < 0.55:
		var lines := [["bombed1", "哎哟"], ["bombed2", "好大的炸弹"]]
		var l: Array = lines[rng.randi_range(0, 1)]
		_speak(int(prev_last["seat"]), l[0], l[1])
	_remove_cards(seat, cards)
	last_play = {"seat": seat, "cards": cards, "info": info}
	played[seat] = cards
	pass_flag[seat] = false
	combo_name[seat] = info["name"]
	passes = 0
	hint_step = 0
	if hands[seat].is_empty() and not finished.has(seat):
		finished.append(seat)
		broadcast = names[seat] + " 出完牌，获得第 " + str(finished.size()) + " 名！"
		var mate := (seat + 2) % 4
		if not finished.has(mate) and rng.randf() < 0.6:
			var lines := [["mate1", "干得漂亮"], ["mate2", "好配合"]]
			var l: Array = lines[rng.randi_range(0, 1)]
			_speak(mate, l[0], l[1])
	else:
		broadcast = names[seat] + " 出了 " + str(info["name"]) \
			+ "（" + str(cards.size()) + " 张）"
	_advance(seat)


func _do_pass(seat: int) -> void:
	if last_play.is_empty() or int(last_play["seat"]) == seat:
		return
	ai_thinking_seat = -1
	first_mark_seat = -1
	played[seat] = []
	pass_flag[seat] = true
	combo_name[seat] = ""
	passes += 1
	if sound: sound.pass_sound()
	var cannot := Guandan.hint_list(hands[seat], last_play["info"], round_level).is_empty()
	var pool: Array = [["yaobuqi", "要不起"], ["yaobuqi", "要不起"],
		["yaobuqi", "要不起"], ["guo", "过"], ["guanbushang", "管不上"],
		["buchu", "不出"], ["passx1", "让给你"], ["passx2", "我不要"]] if cannot \
		else [["buchu", "不出"], ["guo", "过"], ["guole", "过了"], ["bugen", "不跟"],
		["guanbushang", "管不上"], ["yaobuqi", "要不起"],
		["passx1", "让给你"], ["passx2", "我不要"], ["passx3", "你先走"]]
	var pick: Array = pool[rng.randi_range(0, pool.size() - 1)]
	if pick[0] == str(last_pass_key.get(seat, "")):
		var alt := pool.filter(func(x): return x[0] != pick[0])
		if not alt.is_empty():
			pick = alt[rng.randi_range(0, alt.size() - 1)]
	last_pass_key[seat] = pick[0]
	hint_step = 0
	_speak(seat, pick[0], pick[1])
	_set_bubble(seat, pick[1])
	broadcast = names[seat] + " 不出"
	_advance(seat)


func _advance(from_seat: int) -> void:
	var end := Guandan.check_round_end(finished)
	if bool(end["ended"]):
		finished = end["finish_order"]
		_settle()
		return
	if last_play.is_empty():
		_begin_turn(Guandan.next_alive(from_seat, finished))
		return
	var last_seat := int(last_play["seat"])
	if passes >= Guandan.passes_needed(last_seat, finished):
		var rl := Guandan.round_leader(last_seat, finished)
		var leader := int(rl["leader"])
		if bool(rl["is_jiefeng"]):
			jiefeng_seat = leader
		played.clear()
		pass_flag.clear()
		combo_name.clear()
		last_play = {}
		passes = 0
		broadcast = "新的一轮，" + names[leader] + " 先出"
		_begin_turn(leader)
		return
	var nxt := Guandan.next_alive(from_seat, finished)
	if nxt == last_seat and passes > 0:
		nxt = Guandan.next_alive(nxt, finished)
	_begin_turn(nxt)


func _settle() -> void:
	first_mark_seat = -1
	ai_thinking_seat = -1
	var f: Array = finished
	if f.size() != 4:
		return
	last_finish = f.duplicate()
	var res := Guandan.settle_round(f, team_level_idx, bomb_count)
	var win_team := int(res["win_team"])
	var partner_rank := int(res["partner_rank"])
	var up := int(res["up"])
	match_over = bool(res["match_win"])
	team_level_idx = res["team_level_idx"]
	round_level = int(res["round_level"])
	var rank_names := ["头游", "二游", "三游", "末游"]
	var rank_line := ""
	for i in 4:
		rank_line += rank_names[i] + " " + names[int(f[i])] \
			+ ("（我方）" if int(f[i]) % 2 == 0 else "（对方）")
		if i < 3:
			rank_line += " · "
	if match_over:
		settlement_title = "🏆 " + ("我方" if win_team == 0 else "对方") + " 赢下整场！"
		settlement_text = "打 A 成功，全场结束。点击下一局重新从打 2 开始。"
	else:
		settlement_title = "我方获胜" if win_team == 0 else "对方获胜"
		settlement_text = ("我方" if win_team == 0 else "对方") + "头游，队友第 " \
			+ str(partner_rank) + " 名，升 " + str(up) + " 级。下一局打 " \
			+ Guandan.rank_text(round_level) + "。"
	settlement_text += " 本局倍数 ×" + str(res["multiplier"]) \
		+ "（炸弹 " + str(bomb_count) + " 个）。\n" + rank_line
	if mode == "quick":
		settlement_text = "快速一局结果：" + ("我方获胜" if win_team == 0 else "对方获胜") \
			+ " · 头游 " + names[int(f[0])] + " · " \
			+ ("我方" if win_team == 0 else "对方") + "升 " + str(up) \
			+ " 级。快速一局到此结束，点「再来一局」直接重开，或回到首页。\n" + rank_line
	broadcast = settlement_title
	if sound:
		if win_team == 0: sound.win()
		else: sound.lose()
	if partner_rank == 2:
		_speak(int(f[0]), "winsk", "双扣大胜")
		_set_bubble(int(f[0]), "双扣大胜")
	else:
		var lines := [["yinglapiaoliang", "赢啦，漂亮"], ["womenyingla", "我们赢啦"],
			["win2", "拿下这一局"]]
		var l: Array = lines[rng.randi_range(0, lines.size() - 1)]
		_speak(int(f[0]), l[0], l[1])
		_set_bubble(int(f[0]), l[1])
	var losers := f.filter(func(x): return int(x) % 2 != win_team)
	if not losers.is_empty() and rng.randf() < 0.85:
		if partner_rank == 2:
			_speak(int(losers[0]), "losesk", "被双扣了")
		elif partner_rank == 4:
			_speak(int(losers[0]), "baoji", "还好保住了")
		else:
			var lines := [["lose1", "这把输了"], ["lose2", "下局翻盘"]]
			var l: Array = lines[rng.randi_range(0, 1)]
			_speak(int(losers[0]), l[0], l[1])
	phase = "settling"
	settle_delay = 0.65


func _show_fx(info: Dictionary, cards: Array, seat: int) -> void:
	var word := ""
	match str(info["type"]):
		"bomb":
			word = _play_speech_text(info, cards).replace("！", "")
		"jokerBomb":
			word = "天王炸"
		"sflush":
			word = "同花顺"
			if sound: sound.sflush()
		"straight":
			word = "顺子"
			if sound: sound.straight()
		"trioSeq":
			word = "钢板"
			if sound: sound.steel()
		"pairSeq":
			word = "三连对"
			if sound: sound.pair_seq()
		_:
			return
	fx_t = 0.0
	fx_text = word
	fx_count = cards.size()
	fx_origin = _played_center(seat)
	_spawn_sparks(fx_origin, 44 if bool(info["is_bomb"]) else 26)


func _speak(seat: int, key: String, _text: String) -> void:
	if sound:
		sound.speak(seat, key)


func _set_bubble(seat: int, text: String) -> void:
	bubble[seat] = text
	bubble_until[seat] = time + 2.2


func _face_speak(rank: int) -> String:
	match rank:
		2: return "二"
		3: return "三"
		4: return "四"
		5: return "五"
		6: return "六"
		7: return "七"
		8: return "八"
		9: return "九"
		10: return "十"
		11: return "勾"
		12: return "圈"
		13: return "凯"
		14: return "尖"
		_: return str(rank)


func _main_face_speak(info: Dictionary) -> String:
	var m := int(info["main_rank"])
	if m == 100: return "大王"
	if m == 99: return "小王"
	if m == 90: return _face_speak(round_level)
	return _face_speak(m)


func _play_speech_text(info: Dictionary, cards: Array) -> String:
	match str(info["type"]):
		"single": return _main_face_speak(info)
		"pair": return "对" + _main_face_speak(info)
		"trio": return "三张" + _main_face_speak(info)
		"full": return "三带二"
		"straight": return "顺子"
		"pairSeq": return "连对"
		"trioSeq": return "钢板"
		"bomb":
			var cn := {4: "四", 5: "五", 6: "六", 7: "七", 8: "八", 9: "九", 10: "十"}
			return str(cn.get(cards.size(), str(cards.size()))) + "张炸弹！"
		"sflush": return "同花顺！"
		"jokerBomb": return "天王炸！"
		_: return str(info["name"])


func _voice_key(info: Dictionary) -> String:
	match str(info["type"]):
		"single", "pair", "trio":
			var prefix := "s" if info["type"] == "single" else ("p" if info["type"] == "pair" else "t")
			var m := int(info["main_rank"])
			if m == 100: return "sDW"
			if m == 99: return "sXW"
			if m == 90: return prefix + Guandan.rank_text(round_level)
			return prefix + Guandan.rank_text(m)
		"full": return "sandaier"
		"straight": return "shunzi"
		"pairSeq": return "liandui"
		"trioSeq": return "gangban"
		"bomb":
			var n := int(info["count"])
			return "zha" + str(n) if n >= 4 and n <= 10 else "zhadan"
		"sflush": return "tonghuashun"
		"jokerBomb": return "tianwangzha"
		_: return "buchu"


func _hint() -> void:
	if not _is_my_turn():
		return
	if sound: sound.click()
	var prev: Variant = null
	var partner_winning := false
	if not last_play.is_empty() and int(last_play["seat"]) != 0:
		prev = last_play["info"]
		partner_winning = int(last_play["seat"]) == 2
	var partner_remaining: int = 0 if finished.has(2) else hands[2].size()
	var opp_min := 27
	for o in [1, 3]:
		if not finished.has(o):
			opp_min = mini(opp_min, hands[o].size())
	var advice := Guandan.hint_advice(hand, prev, round_level, {
		"partner_winning": partner_winning,
		"partner_remaining": partner_remaining,
		"opponent_min_remaining": opp_min,
	})
	var combos: Array = advice["combos"]
	if combos.is_empty():
		if sound: sound.error()
		broadcast = str(advice["pass_advice"]) if str(advice["pass_advice"]) != "" \
			else "没有能管住的牌，建议点「不出」"
		return
	var pick: Array = combos[hint_step % combos.size()]
	var first_hint := hint_step == 0
	hint_step += 1
	_select_cards(pick)
	var info := Guandan.classify(pick, round_level)
	broadcast = "提示：" + str(info["name"]) + "（再点一次提示换一组合）"
	if str(advice["note"]) != "" and first_hint:
		broadcast = str(advice["note"]) + " 提示：" + str(info["name"])


func _suit_pick(suit: String) -> void:
	if sound: sound.click()
	if state != "table" or not (phase in ["my", "ai", "tribute"]):
		return
	var groups := Guandan.find_suit_sflushes(hand, suit, round_level)
	if groups.is_empty():
		broadcast = "你手里没有 " + suit + " 的同花顺"
		return
	var sig := ""
	for g in groups:
		var ids: Array = []
		for c in g:
			ids.append(int(c.get("id", 0)))
		ids.sort()
		sig += str(ids) + ";"
	if sf_cycle_suit == suit and sf_cycle_sig == sig:
		sf_cycle_idx = (sf_cycle_idx + 1) % groups.size()
	else:
		sf_cycle_suit = suit
		sf_cycle_idx = 0
		sf_cycle_sig = sig
	_select_cards(groups[sf_cycle_idx])
	hint_step = 0
	broadcast = "已选中 " + suit + " 同花顺（第 " + str(sf_cycle_idx + 1) \
		+ "/" + str(groups.size()) + " 组），点「出牌」即可打出" \
		+ ("；再点一次 " + suit + " 换下一组" if groups.size() > 1 else "")


func _groups() -> Array:
	# 理牌分组：返回 [[hand下标...], ...]，与 grouped_groups 列序一致
	if grouped_groups.is_empty() and grouped:
		_refresh_grouped()
	var id_to_idx := {}
	for i in hand.size():
		id_to_idx[int(hand[i].get("id", -1))] = i
	var out: Array = []
	for g in grouped_groups:
		var col: Array = []
		for c in g["cards"]:
			if id_to_idx.has(int(c.get("id", -2))):
				col.append(id_to_idx[int(c.get("id", -2))])
		if not col.is_empty():
			out.append(col)
	return out


func _sort_toggle() -> void:
	if sound: sound.click()
	if state != "table" or phase == "dealing":
		return
	grouped = not grouped
	if grouped:
		_refresh_grouped()
		broadcast = "已一键理牌：按牌型组合分组，短按整组选、长按选单张"
	else:
		grouped_groups = []
		var sel_ids := {}
		for i in hand.size():
			if selected[i]:
				sel_ids[int(hand[i].get("id", -1))] = true
		hand = Guandan.sort_hand(hand, round_level)
		hands[0] = hand
		selected.clear()
		for c in hand:
			selected.append(sel_ids.has(int(c.get("id", -2))))
		broadcast = "已恢复按点数排序"


func _set_trustee(on: bool) -> void:
	trustee = on
	if sound: sound.click()
	if on:
		no_beat = false
		broadcast = "已开启托管，AI 替你出牌 · 点任意手牌或再点托管取消"
		if phase == "my" and current_seat == 0:
			phase = "ai"
			_schedule_ai(0)
	else:
		if current_seat == 0 and phase == "ai":
			ai_thinking_seat = -1
			ai_has_pending = false
			phase = "my"
			countdown = 15.0
			turn_seq += 1
			_check_no_beat()
		broadcast = "已取消托管，恢复手动出牌"


func _on_timeout() -> void:
	var seat := current_seat
	if seat == 0 and trustee:
		return
	if seat != 0:
		return # AI 由思考计时出牌
	if not last_play.is_empty() and int(last_play["seat"]) != seat:
		for i in selected.size():
			selected[i] = false
		no_beat = false
		_do_pass(seat)
		broadcast = "考虑超时，自动不出"
	else:
		var lead := Guandan.timeout_lead(hand, round_level)
		if not lead.is_empty():
			for i in selected.size():
				selected[i] = false
			_do_play(seat, lead)
			broadcast = "考虑超时，系统帮你出了最小的牌"



func _activate(id: String) -> void:
	match id:
		"quick", "full":
			if sound: sound.click()
			_start_game(id)
		"lan":
			if sound: sound.click()
			overlay = "lan"
		"settings":
			if sound: sound.click()
			overlay = "settings"
			settings_scroll = 0.0
		"rules":
			if sound: sound.click()
			overlay = "rules"
			rules_scroll = 0.0
		"changelog":
			if sound: sound.click()
			overlay = "changelog"
			changelog_scroll = 0.0
		"close_overlay":
			if sound: sound.click()
			overlay = ""
		"home":
			if sound: sound.click()
			_go_home()
		"restart":
			if sound: sound.click()
			_restart_round()
		"next_round":
			if sound: sound.click()
			_next_round()
		"play_again":
			if sound: sound.click()
			_start_game("quick")
		"play":
			_play_mine()
		"pass":
			_pass_mine()
		"hint":
			_hint()
		"trustee":
			_set_trustee(not trustee)
		"sort":
			_sort_toggle()
		"set_bgm":
			set_bgm = not set_bgm
			if sound:
				sound.set_bgm(set_bgm)
				sound.click()
			_save_settings()
		"set_sfx":
			set_sfx = not set_sfx
			if sound:
				sound.set_sfx(set_sfx)
				sound.click()
			_save_settings()
		"set_vib":
			set_vib = not set_vib
			if sound:
				sound.set_vib(set_vib)
				sound.click()
				if set_vib: sound.haptic(60)
			_save_settings()
		"set_fps":
			set_fps = not set_fps
			if sound: sound.click()
			_save_settings()
		_:
			if id.begins_with("suit_"):
				_suit_pick(id.trim_prefix("suit_"))
			elif id.begins_with("bg_"):
				set_bg = id.trim_prefix("bg_")
				if sound: sound.click()
				_save_settings()


func _start_bgm(_force: bool = false) -> void:
	if sound:
		sound.start_bgm()


func _spawn_particles(pos: Vector2, n: int) -> void:
	# HomeView.spawnParticles：每次3颗、半径1.8-4.2、寿命0.65-1.1
	for i in n:
		particles.append({
			"pos": pos + Vector2(rng.randf_range(-23, 23), rng.randf_range(-23, 23)),
			"vel": Vector2(rng.randf_range(-14, 14), rng.randf_range(-26, 2)),
			"life": 0.0, "max": rng.randf_range(0.65, 1.1),
			"r": rng.randf_range(1.8, 4.2), "kind": "gold",
		})
	if particles.size() > 240:
		particles = particles.slice(particles.size() - 240)


func _spawn_sparks(origin: Vector2, n: int) -> void:
	var cols := [Color(1, 0.80, 0.25), Color(1, 0.55, 0.12),
		Color(0.95, 0.30, 0.10), Color(1, 0.92, 0.60)]
	for i in n:
		var ang := rng.randf_range(0.0, TAU)
		var dist := rng.randf_range(70, 260)
		particles.append({
			"pos": origin, "vel": Vector2(cos(ang), sin(ang)) * dist / 0.55,
			"life": 0.0, "max": 0.95, "r": rng.randf_range(2.0, 5.0),
			"kind": "spark", "col": cols[i % 4],
		})


# ---------------- 输入 ----------------

func _gui_input(event: InputEvent) -> void:
	if event is InputEventMouseButton:
		if event.button_index == MOUSE_BUTTON_WHEEL_UP and event.pressed:
			_scroll_overlay(-46)
		elif event.button_index == MOUSE_BUTTON_WHEEL_DOWN and event.pressed:
			_scroll_overlay(46)
		elif event.button_index == MOUSE_BUTTON_LEFT:
			if event.pressed:
				_press(event.position / s)
			else:
				_release(event.position / s)
	elif event is InputEventMouseMotion:
		_drag(event.position / s)


func _scroll_overlay(dy: float) -> void:
	match overlay:
		"settings":
			settings_scroll = clampf(settings_scroll + dy, 0, 420)
		"rules":
			rules_scroll = clampf(rules_scroll + dy, 0, 900)
		"changelog":
			changelog_scroll = 0.0


func _press(pos: Vector2) -> void:
	_start_bgm() # 浏览器要求手势后出声
	if not launch_done:
		launch_done = true
		return
	press_pos = pos
	press_time = time
	press_long_done = false
	press_group_col = -1
	press_card_idx = -1
	press_kind = "blank"
	press_button = ""
	if hp > wp:
		return
	for b in overlay_buttons + dyn_buttons + buttons:
		if (b["rect"] as Rect2).has_point(pos):
			press_kind = "button"
			press_button = b["id"]
			if press_button == "scale_slider":
				press_kind = "slider"
				_slider_to(pos)
			return
	if overlay != "":
		press_kind = "scroll"
		scroll_last_y = pos.y
		return
	if state == "home":
		var cw := _float_card_w()
		for i in range(float_cards.size() - 1, -1, -1):
			var c: Dictionary = float_cards[i]
			if c["placed"] and pos.distance_to(c["pos"]) < cw * 0.72:
				drag_card = i
				drag_offset = c["pos"] - pos
				last_drag_pos = c["pos"]
				last_drag_time = time
				drag_vel = Vector2.ZERO
				last_spawn_pos = Vector2(-9999, -9999)
				press_kind = "card"
				float_cards.remove_at(i)
				float_cards.append(c)
				drag_card = float_cards.size() - 1
				return
	elif state == "table" and phase != "dealing" and phase != "settlement":
		if trustee:
			# 托管时点手牌区取消托管（按住空白仍透明化）
			if pos.y > _hand_top() and pos.y < hp - 46:
				press_kind = "trustee_hand"
			peek = true
			return
		var idx := _hand_index_at(pos)
		if idx >= 0 and phase in ["my", "ai", "tribute"]:
			press_card_idx = idx
			press_kind = "group" if grouped else "hand"
			if grouped:
				press_group_col = _group_col_at(pos)
				var groups := _groups()
				press_group_was_all = false
				if press_group_col >= 0 and press_group_col < groups.size():
					press_group_was_all = true
					for i in groups[press_group_col]:
						if not selected[i]:
							press_group_was_all = false
			else:
				swipe_mode = not selected[idx]
				selected[idx] = swipe_mode
				slide_last = idx
				hint_step = 0
				if sound:
					sound.click()
					if set_vib: sound.haptic(25)
			return
		# 任意空白按下即透明化（全覆盖含底栏/按钮间隙）
		peek = true


func _slider_to(pos: Vector2) -> void:
	var r := _slider_rect()
	var t := clampf((pos.x - r.position.x) / r.size.x, 0.0, 1.0)
	set_scale = clampf(roundf((70.0 + t * 60.0) / 5.0) * 5.0, 70.0, 130.0)


func _drag(pos: Vector2) -> void:
	match press_kind:
		"card":
			if drag_card >= 0:
				var c: Dictionary = float_cards[drag_card]
				var center := pos + drag_offset
				var dt := time - last_drag_time
				if dt > 0.008:
					var v := (center - last_drag_pos) / dt
					drag_vel = drag_vel * 0.55 + v * 0.45
					last_drag_pos = center
					last_drag_time = time
				c["pos"] = center
				if center.distance_to(last_spawn_pos) >= 6.0:
					last_spawn_pos = center
					_spawn_particles(center, 3)
		"hand":
			var idx := _hand_index_at(pos)
			if idx >= 0 and slide_last >= 0 and idx != slide_last:
				for i in range(mini(slide_last, idx), maxi(slide_last, idx) + 1):
					selected[i] = swipe_mode
				slide_last = idx
				hint_step = 0
		"scroll":
			_scroll_overlay(scroll_last_y - pos.y)
			scroll_last_y = pos.y
		"slider":
			_slider_to(pos)


func _release(pos: Vector2) -> void:
	var held := time - press_time
	match press_kind:
		"button":
			for b in overlay_buttons + dyn_buttons + buttons:
				if b["id"] == press_button and (b["rect"] as Rect2).has_point(pos):
					_activate(press_button)
					break
		"card":
			if drag_card >= 0:
				var c: Dictionary = float_cards[drag_card]
				var v := drag_vel
				if v.length() > 240.0:
					v = v.normalized() * 240.0
				elif v.length() < 26.0:
					var ang := rng.randf_range(0.0, TAU)
					v = Vector2(cos(ang), sin(ang)) * rng.randf_range(32, 50)
				c["vel"] = v
				c["target"] = rng.randf_range(30, 52)
				drag_card = -1
		"trustee_hand":
			if held < 0.25 and pos.distance_to(press_pos) < 10:
				_set_trustee(false)
		"group":
			if not press_long_done and held < 0.4:
				var groups := _groups()
				if press_group_col >= 0 and press_group_col < groups.size():
					var grp: Array = groups[press_group_col]
					if press_group_was_all and press_card_idx >= 0:
						# 整组已选中单点一张：只留该张
						for i in grp:
							selected[i] = i == press_card_idx
					else:
						for i in grp:
							selected[i] = not press_group_was_all
					hint_step = 0
					if sound:
						sound.click()
						if set_vib: sound.haptic(25)
		"slider":
			_save_settings()
		"blank":
			# 短点空白：无牌可管时过牌，否则取消选中；按住看牌松开不触发
			if state == "table" and overlay == "" and held < 0.25 \
					and pos.distance_to(press_pos) < 10 and not trustee:
				if no_beat and _is_my_turn():
					no_beat = false
					for i in selected.size():
						selected[i] = false
					_do_pass(0)
				else:
					for i in selected.size():
						selected[i] = false
					hint_step = 0
	peek = false
	press_kind = ""
	slide_last = -1


func _float_card_w() -> float:
	return minf(64.0, maxf(42.0, wp * 0.075))


func _hand_rects() -> Array:
	# normalHand：avail=w-24，step=min(cardW*0.64,(avail-cardW)/(n-1))
	# 底边 handTop+handH-6，选中上移12
	var rects := []
	var n := hand.size()
	if n == 0:
		return rects
	var cw := _card_w()
	var ch := cw * 1.42
	if grouped:
		return _grouped_rects()
	var avail := wp - 24
	var step: float = minf(cw * 0.64, (avail - cw) / float(n - 1)) if n > 1 else 0.0
	var total := cw + step * float(n - 1)
	var x0 := (wp - total) / 2
	var bottom := _hand_top() + _hand_h() - 6
	for i in n:
		var lift := 12.0 if selected[i] else 0.0
		rects.append(Rect2(x0 + step * i, bottom - ch - lift, cw, ch))
	return rects


func _grouped_layout() -> Dictionary:
	# groupedHand：列间距3整排居中，列内步距 min(0.40w, 封顶自适应)，选中上移8
	var groups := _groups()
	var cols := maxi(groups.size(), 1)
	var cw := _card_w()
	var ch := cw * 1.42
	var avail := wp - 24
	var gap := 3.0
	if cols > 1:
		gap = minf(3.0, maxf(-cw * 0.38, (avail - cols * cw) / float(cols - 1)))
	var total := cols * cw + maxf(0, cols - 1) * gap
	var x0 := 12 + (avail - total) / 2
	var hand_h := _hand_h() + 54 # groupedExtra
	var max_count := 1
	for g in groups:
		max_count = maxi(max_count, g.size())
	var step_y := cw * 0.40
	if max_count > 1:
		var cap_h := hand_h - 10 - 8
		step_y = maxf(6.0, minf(step_y, (cap_h - ch) / float(max_count - 1)))
	var bottom := _hand_top() - 54 + hand_h - 6
	return {"groups": groups, "x0": x0, "gap": gap, "step_y": step_y,
		"bottom": bottom, "cw": cw, "ch": ch}


func _grouped_rects() -> Array:
	var lay := _grouped_layout()
	var rects: Array = []
	rects.resize(hand.size())
	var groups: Array = lay["groups"]
	for col in groups.size():
		var grp: Array = groups[col]
		# 底牌最小在下，往上渐大：hand 已按大到小，列内反序叠放
		for row in grp.size():
			var idx: int = grp[grp.size() - 1 - row]
			var lift := 8.0 if selected[idx] else 0.0
			rects[idx] = Rect2(lay["x0"] + col * (lay["cw"] + lay["gap"]),
				lay["bottom"] - lay["ch"] - row * lay["step_y"] - lift,
				lay["cw"], lay["ch"])
	return rects


func _group_col_at(pos: Vector2) -> int:
	var lay := _grouped_layout()
	var groups: Array = lay["groups"]
	for col in groups.size():
		var x: float = lay["x0"] + col * (lay["cw"] + lay["gap"])
		if pos.x >= x - 1 and pos.x <= x + lay["cw"] + 1:
			return col
	return -1


func _hand_index_at(pos: Vector2) -> int:
	# 命中收紧：起点必须落在牌面上（点牌上方空白无效）
	var rects := _hand_rects()
	var best := -1
	for i in rects.size():
		if (rects[i] as Rect2).grow(2).has_point(pos):
			best = i # 后画的在上层
	return best


func _slider_rect() -> Rect2:
	var panel := _settings_panel()
	return Rect2(panel.position.x + 330, panel.position.y + 14 + 30 + 10 + 52 + 10 + 10 + 26 - 12 - settings_scroll,
		panel.size.x - 330 - 110, 24)


func _settings_panel() -> Rect2:
	var pw := minf(800.0, wp - 48)
	var ph := minf(470.0, hp - 24)
	return Rect2((wp - pw) / 2, (hp - ph) / 2, pw, ph)


# ---------------- 每帧更新 ----------------

func _process(delta: float) -> void:
	time += delta
	fps_value = int(round(Engine.get_frames_per_second()))
	var vp := get_viewport_rect().size
	W = vp.x
	H = vp.y
	if W >= H:
		s = minf(W / 852.0, H / 393.0)
	else:
		s = minf(W / 393.0, H / 852.0)
	wp = W / s
	hp = H / s

	if not launch_done:
		launch_t += delta
		if launch_t >= 2.3:
			launch_done = true

	for i in range(particles.size() - 1, -1, -1):
		var p: Dictionary = particles[i]
		p["life"] = float(p["life"]) + delta
		if p["kind"] == "spark":
			p["vel"] = (p["vel"] as Vector2) * pow(0.12, delta) + Vector2(0, 260) * delta
		p["pos"] = (p["pos"] as Vector2) + (p["vel"] as Vector2) * delta
		if float(p["life"]) >= float(p["max"]):
			particles.remove_at(i)

	if state == "home" and overlay == "" and launch_done:
		_step_float_cards(delta)

	# 气泡到期清理
	for seat in bubble_until.keys():
		if time >= float(bubble_until[seat]):
			bubble.erase(seat)
			bubble_until.erase(seat)
	# 分组长按约0.4秒选单张
	if press_kind == "group" and not press_long_done \
			and time - press_time >= 0.4 and press_card_idx >= 0:
		press_long_done = true
		var groups := _groups()
		if press_group_col >= 0 and press_group_col < groups.size():
			for i in groups[press_group_col]:
				selected[i] = i == press_card_idx
			hint_step = 0
			if sound:
				sound.click()
				if set_vib: sound.haptic(25)
	if state == "table":
		if phase == "dealing":
			deal_t += delta
			# 发牌音效节流：每轮一次嗖+落桌（对照 DealTiming 调度）
			var step := int(deal_t / 0.35)
			if step != deal_sound_step and deal_t < 2.82:
				deal_sound_step = step
				if sound:
					sound.deal_whoosh()
					sound.deal_land()
			# 落牌计数批量更新（7次，每次+4）
			var cnt := mini(27, int(deal_t / 2.82 * 7.0 + 1.0) * 4)
			counts = [cnt, cnt, cnt, cnt]
			if deal_t >= 2.82:
				_finish_deal()
		elif phase == "tribute":
			tribute_t -= delta
			if tribute_t <= 0.0:
				_begin_playing(pending_leader)
		elif phase == "settling":
			settle_delay -= delta
			if settle_delay <= 0.0:
				phase = "settlement"
		elif phase in ["my", "ai"]:
			countdown -= delta
			if countdown <= 5.0 and countdown > 4.0 and urge_turn != turn_seq:
				urge_turn = turn_seq
				if rng.randf() < 0.45:
					var others := Guandan.alive_seats(finished).filter(
						func(x): return x != current_seat)
					if not others.is_empty():
						var urges := [["urge1", "快点呀"], ["urge2", "想好了没"],
							["urge3", "别磨蹭了"]]
						var u: Array = urges[rng.randi_range(0, 2)]
						var seat: int = others[rng.randi_range(0, others.size() - 1)]
						_speak(seat, u[0], u[1])
						_set_bubble(seat, u[1])
			if phase == "ai":
				ai_timer -= delta
				if ai_timer <= 0.0 and ai_has_pending:
					ai_has_pending = false
					var seat := current_seat
					var cards := ai_pending_cards
					ai_pending_cards = []
					if cards.is_empty():
						_do_pass(seat)
					else:
						_do_play(seat, cards)
			elif countdown <= 0.0:
				_on_timeout()
	if fx_t >= 0.0:
		fx_t += delta
		if fx_t > 1.15:
			fx_t = -1.0

	if frost:
		frost.visible = overlay == "settings"
		if frost.visible:
			var panel := _settings_panel()
			frost.position = panel.position * s
			frost.size = panel.size * s
			(frost.material as ShaderMaterial).set_shader_parameter(
				"rect_size", panel.size * s)
			(frost.material as ShaderMaterial).set_shader_parameter(
				"radius", 30.0 * s)

	if shot_t > 0.0:
		shot_t -= delta
		if shot_t <= 0.0:
			await RenderingServer.frame_post_draw
			var img := get_viewport().get_texture().get_image()
			img.save_png(shot_path)
			print("SHOT_SAVED ", shot_path, " ", img.get_size())
			get_tree().quit()
	# 静态层：签名不变不重绘（保留已生成的绘制命令，GPU 直接合成）
	if bg_viewport and bg_viewport.size != Vector2i(int(W), int(H)):
		bg_viewport.size = Vector2i(int(W), int(H))
		bg_sig = ""
	if bg_rect:
		if fx_t >= 0.0 and fx_t < 0.36:
			var amp := minf(8.0, 3.0 + fx_count * 0.7) * s
			bg_rect.position = Vector2(rng.randf_range(-amp, amp),
				rng.randf_range(-amp, amp))
		elif bg_rect.position != Vector2.ZERO:
			bg_rect.position = Vector2.ZERO
	var sig := _bg_signature()
	if sig != bg_sig:
		bg_sig = sig
		if bg_node:
			bg_node.queue_redraw()
		if bg_viewport:
			bg_viewport.render_target_update_mode = SubViewport.UPDATE_ONCE
	# 动态层：只画漂浮牌/倒计时/脉冲/状态栏等动画元素
	if dyn_node and _dyn_active():
		dyn_node.queue_redraw()
	# 覆盖层：无弹窗无粒子无特效时不重绘；弹窗内容签名不变不重绘
	var osig := _overlay_signature()
	if overlay_node and (osig != overlay_sig or not particles.is_empty()
			or fx_t >= 0.0):
		overlay_sig = osig
		overlay_node.queue_redraw()


func _bg_signature() -> String:
	var sel := ""
	for v in selected:
		sel += "1" if v else "0"
	var hand_key := ""
	for c in hand:
		hand_key += c["rank"] + c["suit"] + ","
	return str([int(W), int(H), state, overlay, launch_done, phase, sel,
		hand_key, str(played), str(pass_flag), str(combo_name), str(counts),
		broadcast, trustee, grouped, peek, press_button, press_kind,
		current_seat, first_mark_seat, set_bg, set_scale, names, round_level,
		team_level_idx, finished, no_beat, ai_thinking_seat,
		str(hands[2].size()) if finished.has(0) else "",
		card_tex_ready, int(countdown) if phase == "my" else 0])


func _overlay_signature() -> String:
	return str([int(W), int(H), overlay, int(settings_scroll),
		int(rules_scroll), int(changelog_scroll), set_bgm, set_sfx,
		set_vib, set_fps, set_scale, set_bg, card_tex_ready])


func _dyn_active() -> bool:
	if hp > wp or not launch_done:
		return true
	if state == "home":
		return overlay == "" or drag_card >= 0 or set_fps
	return true # 牌桌：倒计时/首出脉冲/思考点/状态栏在动态层


func _step_float_cards(delta: float) -> void:
	# HomeView.step 物理：随机转向、目标速度、中央排斥、牌间分离、边界柔和转向
	var cw := _float_card_w()
	var margin := cw * 0.72
	var zone := Rect2(wp * 0.20, hp * 0.24, wp * 0.60, hp * 0.56)
	var zc := zone.get_center()
	for i in float_cards.size():
		var c: Dictionary = float_cards[i]
		if not c["placed"]:
			c["pos"] = Vector2((c["rel"] as Vector2).x * wp,
				(c["rel"] as Vector2).y * hp)
			c["placed"] = true
		if i == drag_card:
			continue
		var pos: Vector2 = c["pos"]
		var vel: Vector2 = c["vel"]
		vel = vel.rotated(rng.randf_range(-1, 1) * 1.9 * delta)
		if rng.randf() < delta * 0.22:
			c["target"] = rng.randf_range(30, 52)
		var speed := vel.length()
		if speed > 0.01:
			var ns := speed + (float(c["target"]) - speed) * minf(1.0, delta * 0.8)
			vel = vel / speed * ns
		if zone.has_point(pos):
			var away := (pos - zc).normalized()
			vel += away * 95.0 * delta
		var desired := cw * 2.0
		for j in float_cards.size():
			if j == i:
				continue
			var other: Dictionary = float_cards[j]
			if not other["placed"]:
				continue
			var d: Vector2 = pos - (other["pos"] as Vector2)
			var dist := d.length()
			if dist < desired and dist > 0.5:
				var overlap := 1.0 - dist / desired
				vel += d / dist * (620.0 * overlap * overlap + 90.0 * overlap) * delta
		var soft := 56.0
		if pos.x < margin + soft:
			vel.x += (margin + soft - pos.x) * 2.6 * delta
		if pos.x > wp - margin - soft:
			vel.x -= (pos.x - (wp - margin - soft)) * 2.6 * delta
		if pos.y < margin + soft:
			vel.y += (margin + soft - pos.y) * 2.6 * delta
		if pos.y > hp - margin - soft:
			vel.y -= (pos.y - (hp - margin - soft)) * 2.6 * delta
		pos += vel * delta
		if pos.x < margin:
			pos.x = margin
			vel.x = absf(vel.x) * 0.85
		if pos.x > wp - margin:
			pos.x = wp - margin
			vel.x = -absf(vel.x) * 0.85
		if pos.y < margin:
			pos.y = margin
			vel.y = absf(vel.y) * 0.85
		if pos.y > hp - margin:
			pos.y = hp - margin
			vel.y = -absf(vel.y) * 0.85
		c["pos"] = pos
		c["vel"] = vel
		var vr := float(c["vr"]) + deg_to_rad(rng.randf_range(-1, 1) * 26.0 * delta)
		vr += -float(c["rot"]) * 0.55 * delta
		vr = clampf(vr, deg_to_rad(-16), deg_to_rad(16))
		c["vr"] = vr
		c["rot"] = clampf(float(c["rot"]) + vr * delta,
			deg_to_rad(-26), deg_to_rad(26))


# ---------------- 绘制入口 ----------------

func _draw_layer(layer: int, node: CanvasItem) -> void:
	cv = node
	drawing_layer = layer
	if layer == 99:
		# 牌面纹理生成：基准牌宽 58pt，3 倍渲染，含阴影边距
		var save_s := s
		s = 3.0
		generating_card_tex = true
		var ld := node as LayerDraw
		_draw_card(Rect2(6, 4, 58, 82.36), ld.card_rank, ld.card_suit,
			1.0, ld.card_selected)
		generating_card_tex = false
		s = save_s
		return
	if layer == 1:
		overlay_buttons.clear()
		_draw_overlay()
		return
	if layer == 2:
		dyn_buttons.clear()
		_draw_dyn()
		return
	buttons.clear()
	if hp > wp:
		pass # 竖屏旋转提示在动态层（手机图标动画）
	elif state == "home":
		_draw_home()
	else:
		_draw_table()
	if overlay == "settings" and hp <= wp:
		_grad_rect(Rect2(0, 0, wp, hp), Color(0.01, 0.10, 0.12, 0.55),
			Color(0, 0, 0, 0.42), 0)


func _draw_dyn() -> void:
	# 动态层：每帧只重绘动画元素，静态画面在 bg 层保留
	if hp > wp:
		_draw_rotate()
		return
	if not launch_done:
		_draw_launch()
		return
	if state == "home":
		_draw_float_cards()
		_draw_changelog_btn()
		_draw_status_bar()
	else:
		if phase != "dealing":
			_draw_badge_dynamics(2, _seat_center(2), false)
			_draw_badge_dynamics(1, _seat_center(1), false)
			_draw_badge_dynamics(3, _seat_center(3), false)
			_draw_badge_dynamics(0, Vector2(12 + 47, hp - 23), true)
		if phase == "ai" and not peek:
			_draw_clock(_clock_pos(current_seat), int(ceil(countdown)),
				set_scale / 100.0)
		if phase == "my" and not trustee and not peek and overlay == "":
			var scale := set_scale / 100.0
			var pos := _action_pos()
			var btn_w := 24 * 2 + _text_w("不出", 19)
			var clock_c: Vector2
			if no_beat:
				clock_c = Vector2(pos.x - (52 + 12 + btn_w) * scale / 2
					+ 26 * scale, pos.y)
			else:
				var total := (btn_w * 3 + 52 + 30) * scale
				clock_c = Vector2(pos.x - total / 2 + (btn_w + 10) * scale
					+ 26 * scale, pos.y)
			_draw_clock(clock_c, int(ceil(countdown)), scale)
		if first_mark_seat >= 0 and phase != "dealing":
			_draw_first_mark()
		if phase == "dealing":
			_draw_dealing()
		_draw_bubbles()
		_draw_status_bar()


func _draw_changelog_btn() -> void:
	var log_w := 16 * 2 + 16 + 6 + _text_w("更新日志", 14)
	var log_r := Rect2(wp - 14 - log_w, 6, log_w, 33)
	if overlay == "":
		_add_btn("changelog", log_r)
	_navy_gold_btn(log_r, false, false, false,
		press_button == "changelog" and press_kind == "button")
	_icon("doc", Vector2(log_r.position.x + 16 + 8, 6 + 16.5), 14, GOLD_LIGHT)
	_text_left(log_r.position.x + 16 + 16 + 6, 6 + 16.5, "更新日志", 14, GOLD_LIGHT)


func _draw_badge_dynamics(seat: int, center: Vector2, compact: bool) -> void:
	# 徽章上的动画元素（思考小点/警报灯）单独在动态层画，徽章本体静态
	var avatar := 34.0 if compact else 42.0
	var pad_h := 7.0 if compact else 9.0
	var text_w := maxf(_text_w(names[seat], 14),
		_text_w("剩 " + str(counts[seat]) + " 张", 11.5))
	var is_current := phase in ["my", "ai"] and current_seat == seat
	var scale := 1.06 if is_current else 1.0
	var thinking := ai_thinking_seat == seat
	var w := pad_h * 2 + avatar + 8 + text_w + (24 if thinking else 0)
	var r := Rect2(center - Vector2(w, avatar + (4.0 if compact else 6.0) * 2)
		* scale / 2, Vector2(w, avatar) * scale)
	var ac := Vector2(r.position.x + pad_h * scale + avatar * scale / 2, center.y)
	var ar := avatar * scale / 2
	if counts[seat] <= 10 and counts[seat] > 0 and phase != "dealing":
		var lp := ac + Vector2(ar - 2, -ar + 2)
		var pulse := 0.6 + 0.4 * sin(time * 5.7)
		cv.draw_circle(lp * s, 13 * pulse * s, Color(1, 0.1, 0.1, 0.35))
		cv.draw_circle(lp * s, 8.5 * s, Color(0.92, 0.16, 0.14))
		cv.draw_arc(lp * s, 8.5 * s, 0, TAU, 32, Color.WHITE, 1.6 * s, true)
		_text(lp.x, lp.y, "!", 10, Color.WHITE)
	if thinking:
		var tx := r.position.x + (pad_h + avatar + 8) * scale
		for i in 3:
			var a := 0.35 + 0.65 * absf(sin(time * 7.0 - i * 1.05))
			cv.draw_circle(P(tx + text_w + 6 + i * 8, center.y), 2.5 * s,
				Color(GOLD_LIGHT.r, GOLD_LIGHT.g, GOLD_LIGHT.b, a))


func _draw_home_bg() -> void:
	_grad_rect(Rect2(0, 0, wp, hp), NAVY_LIGHT, NAVY_DEEP, 0)
	if glow_tex:
		var rx := maxf(wp, hp) * 0.55
		cv.draw_texture_rect(glow_tex, R(wp / 2 - rx, hp / 2 - rx * 0.62,
			rx * 2, rx * 1.24), false)


func _ornament(cx: float, cy: float, w: float, flipped: bool) -> void:
	var bands := 8
	for i in bands:
		var t := float(i) / bands
		var a := (1.0 - t) * 0.85 if flipped else t * 0.85
		# flipped: 左透明右金；否则左金右透明（与源码渐变方向一致）
		if flipped:
			a = t * 0.85
		else:
			a = (1.0 - t) * 0.85
		cv.draw_rect(R(cx - w / 2 + w * t, cy - 0.75, w / bands + 0.5, 1.5),
			Color(GOLD.r, GOLD.g, GOLD.b, a))


func _draw_home() -> void:
	_draw_home_bg()
	# VStack(spacing10) 居中：标题块 + 模式卡 + 联机 + 规则/设置
	var title_h := 62.0 + 6 + 17
	var mode_h := 97.0
	var lan_h := 41.0
	var small_h := 39.0
	var total := title_h + mode_h + lan_h + small_h + 30
	var y := (hp - total) / 2
	# 标题 52pt black rounded 金渐变双阴影
	_text(wp / 2, y + 34, "一起来掼蛋", 52, Color(GOLD.r, GOLD.g, GOLD.b, 0.45))
	_text_shadow(wp / 2, y + 31, "一起来掼蛋", 52, GOLD_LIGHT,
		Color(0, 0, 0, 0.6), 3)
	var sub := "◆ 两副牌 · 逢人配 · 升级打 A ◆"
	var sub_y := y + 62 + 6 + 8.5
	var sub_w := _text_w(sub, 14)
	_ornament(wp / 2 - sub_w / 2 - 10 - 32, sub_y, 64, true)
	_text(wp / 2, sub_y, sub, 14, Color(CREAM.r, CREAM.g, CREAM.b, 0.85))
	_ornament(wp / 2 + sub_w / 2 + 10 + 32, sub_y, 64, false)
	y += title_h + 10
	# 模式卡左右并排：宽 min(300, w*0.36)，间距16
	var bw := minf(300.0, wp * 0.36)
	var x0 := (wp - bw * 2 - 16) / 2
	_mode_card(Rect2(x0, y, bw, mode_h), "quick", "轻松短局", "快速一局",
		"只打一副牌 · 打完立即结算", false)
	_mode_card(Rect2(x0 + bw + 16, y, bw, mode_h), "full", "经典长局", "完整对局",
		"升级打 A · 进贡还贡，一路打到过 A", true)
	y += mode_h + 10
	# 局域网联机一排：padding h30 v9，图标+19pt标题+12.5pt说明
	var lan_title := "局域网联机"
	var lan_desc := "同 WiFi · AI 补位"
	var lan_w := 30 * 2 + 20 + 8 + _text_w(lan_title, 19) + 8 + _text_w(lan_desc, 12.5)
	var lan_r := Rect2((wp - lan_w) / 2, y, lan_w, lan_h)
	if overlay == "":
		_add_btn("lan", lan_r)
	_navy_gold_btn(lan_r, false, false, false, press_button == "lan" and press_kind == "button")
	var lx := lan_r.position.x + 30
	_icon("wifi", Vector2(lx + 10, y + lan_h / 2), 19, GOLD_LIGHT)
	lx += 20 + 8
	_text_left(lx, y + lan_h / 2, lan_title, 19, GOLD_LIGHT)
	lx += _text_w(lan_title, 19) + 8
	_text_left(lx, y + lan_h / 2, lan_desc, 12.5,
		Color(GOLD_LIGHT.r, GOLD_LIGHT.g, GOLD_LIGHT.b, 0.85))
	y += lan_h + 10
	# 规则/设置小按钮并排 spacing14，padding h26 v10，16pt
	var small_defs := [["rules", "规则", "book"], ["settings", "设置", "gear"]]
	var widths: Array = []
	var sw_total := 14.0
	for d in small_defs:
		var w2 := 26 * 2 + 17 + 6 + _text_w(d[1], 16)
		widths.append(w2)
		sw_total += w2
	var sx := (wp - sw_total) / 2
	for i in small_defs.size():
		var r := Rect2(sx, y, widths[i], small_h)
		if overlay == "":
			_add_btn(small_defs[i][0], r)
		_navy_gold_btn(r, false, false, false,
			press_button == small_defs[i][0] and press_kind == "button")
		_icon(small_defs[i][2], Vector2(sx + 26 + 8.5, y + small_h / 2), 16, GOLD_LIGHT)
		_text_left(sx + 26 + 17 + 6, y + small_h / 2, small_defs[i][1], 16, GOLD_LIGHT)
		sx += widths[i] + 14
	# 版本号右下 trailing16 bottom10，13pt goldLight0.85
	var vt := APP_VERSION
	_text_left(wp - 16 - _text_w(vt, 13), hp - 10 - 6.5, vt, 13,
		Color(GOLD_LIGHT.r, GOLD_LIGHT.g, GOLD_LIGHT.b, 0.85))


func _mode_card(r: Rect2, id: String, tag: String, title: String,
		desc: String, prominent: bool) -> void:
	if overlay == "":
		_add_btn(id, r)
	_navy_gold_btn(r, prominent, false, false,
		press_button == id and press_kind == "button")
	var dark := Color(0.25, 0.15, 0.0)
	var cy := r.position.y + 14
	_text(r.get_center().x, cy + 7, tag, 12,
		Color(0.35, 0.20, 0.0, 0.8) if prominent
		else Color(GOLD.r, GOLD.g, GOLD.b, 0.9))
	_text(r.get_center().x, cy + 14 + 4 + 15, title, 26,
		dark if prominent else GOLD_LIGHT)
	_text(r.get_center().x, cy + 14 + 4 + 31 + 4 + 7.5, desc, 12.5,
		Color(dark.r, dark.g, dark.b, 0.85) if prominent
		else Color(GOLD_LIGHT.r, GOLD_LIGHT.g, GOLD_LIGHT.b, 0.85))


func _draw_float_cards() -> void:
	var cw := _float_card_w()
	var ch := cw * 1.42
	for i in float_cards.size():
		var c: Dictionary = float_cards[i]
		if not c["placed"]:
			c["pos"] = Vector2((c["rel"] as Vector2).x * wp,
				(c["rel"] as Vector2).y * hp)
			c["placed"] = true
		var scale := 1.14 if i == drag_card else 1.0
		cv.draw_set_transform((c["pos"] as Vector2) * s, float(c["rot"]),
			Vector2(scale, scale))
		# 变换内用 px 坐标：临时把 s 视为 1 画 pt*scale
		var save_s := s
		s = s * scale
		# 抵消：上面 transform 已 scale，这里直接用原 s 画以免双倍
		s = save_s
		_draw_card(Rect2(-cw / 2, -ch / 2, cw, ch), c["rank"], c["suit"],
			1.0, i == drag_card)
		cv.draw_set_transform(Vector2.ZERO, 0.0, Vector2.ONE)


func _draw_status_bar() -> void:
	# ContentView 左上 leading12 top6 胶囊 padding h10 v4
	var dt := Time.get_time_dict_from_system()
	var time_txt := "%02d:%02d" % [dt["hour"], dt["minute"]]
	var parts_w := _text_w(time_txt, 13) + 7 + 14 + 3 + _text_w("WiFi", 11.5) \
		+ 7 + _text_w("86%", 11.5) + 3 + 27
	var r := Rect2(12, 6, parts_w + 20, 24)
	_rrect(r, Color(0, 0, 0, 0.45), Color(GOLD.r, GOLD.g, GOLD.b, 0.35), 1, 12)
	var x := 12 + 10.0
	var cy := 6 + 12.0
	var col := Color(CREAM.r, CREAM.g, CREAM.b, 0.95)
	_text_left(x, cy, time_txt, 13, col)
	x += _text_w(time_txt, 13) + 7
	_icon("wifi", Vector2(x + 7, cy), 11, col)
	x += 14 + 3
	_text_left(x, cy, "WiFi", 11.5, col)
	x += _text_w("WiFi", 11.5) + 7
	_text_left(x, cy, "86%", 11.5, col) # 网页版电量示意（README 已标注）
	x += _text_w("86%", 11.5) + 3
	# 电池图标 24x12 + 正极2x5，填充绿
	_rrect(Rect2(x, cy - 6, 24, 12), Color(0, 0, 0, 0),
		Color(CREAM.r, CREAM.g, CREAM.b, 0.8), 1, 3.5)
	_rrect(Rect2(x + 2, cy - 4, 20 * 0.86, 8),
		Color(0.35, 0.85, 0.45), Color(0, 0, 0, 0), 0, 2)
	_rrect(Rect2(x + 25, cy - 2.5, 2, 5),
		Color(CREAM.r, CREAM.g, CREAM.b, 0.8), Color(0, 0, 0, 0), 0, 1)
	if set_fps:
		var ft := str(fps_value) + " FPS"
		var fr := Rect2(r.position.x + r.size.x + 8, 6, _text_w(ft, 12) + 16, 22)
		_rrect(fr, Color(0, 0, 0, 0.45), Color(0, 0, 0, 0), 0, 11)
		_text(fr.get_center().x, fr.get_center().y, ft, 12, GOLD_LIGHT)


func _draw_launch() -> void:
	# LaunchView 约2.3s：扇形牌 + 标题 + 副标题 + 点按跳过 + 版本
	_draw_home_bg()
	var t := launch_t
	var fan := [["小王", ""], ["A", "♠"], ["K", "♥"], ["Q", "♦"],
		["J", "♣"], ["10", "♥"], ["大王", ""]]
	var cw := minf(86.0, wp * 0.115)
	var ch := cw * 1.42
	var fan_y := hp * 0.37
	for i in fan.size():
		var spread := float(i - 3)
		var p := clampf((t - 0.15 - i * 0.07) / 0.75, 0.0, 1.0)
		p = 1.0 - pow(1.0 - p, 3.0)
		var center := Vector2(wp / 2 + spread * cw * 0.60 * p,
			fan_y + spread * spread * 3.2 + (1 - p) * 96)
		cv.draw_set_transform(center * s, deg_to_rad(spread * 13 * p),
			Vector2.ONE * (0.55 + 0.45 * p))
		_draw_card(Rect2(-cw / 2, -ch / 2, cw, ch), fan[i][0], fan[i][1],
			clampf((t - 0.15 - i * 0.07) / 0.3, 0.0, 1.0), fan[i][1] == "")
		cv.draw_set_transform(Vector2.ZERO, 0.0, Vector2.ONE)
	var ta := clampf((t - 0.85) / 0.5, 0.0, 1.0)
	_text_shadow(wp / 2, fan_y + ch * 0.5 + 58, "一起来掼蛋", 52,
		Color(GOLD_LIGHT.r, GOLD_LIGHT.g, GOLD_LIGHT.b, ta),
		Color(0, 0, 0, 0.6 * ta), 3)
	_text(wp / 2, fan_y + ch * 0.5 + 98, "◆ 两副牌 · 逢人配 · 升级打 A ◆", 14,
		Color(CREAM.r, CREAM.g, CREAM.b, 0.85 * clampf((t - 1.05) / 0.45, 0, 1)))
	_text(wp / 2, hp - 34, "点按跳过", 12,
		Color(CREAM.r, CREAM.g, CREAM.b, 0.45 * clampf((t - 0.9) / 0.5, 0, 1)))
	_text(wp / 2, hp - 16, APP_VERSION, 13,
		Color(GOLD_LIGHT.r, GOLD_LIGHT.g, GOLD_LIGHT.b,
			0.85 * clampf((t - 1.2) / 0.5, 0, 1)))


func _draw_rotate() -> void:
	# RotateHintView：渐变底 + 卡片 padding36 圆角24 + 手机往左旋转
	_grad_rect(Rect2(0, 0, wp, hp), NAVY_LIGHT, NAVY_DEEP, 0)
	var card_w := wp - 72
	var card_h := 340.0
	var card := Rect2(36, (hp - card_h) / 2, card_w, card_h)
	_rrect(card, Color(NAVY.r, NAVY.g, NAVY.b, 0.85), GOLD, 1.6, 24)
	var tilt := -PI / 2 * (0.5 - 0.5 * cos(time * PI / 1.1))
	var c := Vector2(wp / 2, card.position.y + 92)
	cv.draw_set_transform(c * s, tilt, Vector2.ONE)
	_rrect(Rect2(-26, -52, 52, 104), Color(0, 0, 0, 0), GOLD_LIGHT, 2.5, 12)
	_rrect(Rect2(-20, -44, 40, 88), Color(NAVY_LIGHT.r, NAVY_LIGHT.g, NAVY_LIGHT.b, 0.7),
		Color(0, 0, 0, 0), 0, 8)
	cv.draw_set_transform(Vector2.ZERO, 0.0, Vector2.ONE)
	var y := card.position.y + 176
	_text(wp / 2, y, "请旋转手机横屏游玩", 26, GOLD_LIGHT)
	_text(wp / 2, y + 34, "一起来掼蛋 · 横屏牌桌更宽敞", 15,
		Color(CREAM.r, CREAM.g, CREAM.b, 0.8))
	var hint := "若旋转手机没反应，请从屏幕右上角下滑打开控制中心，关闭「方向锁定」后再旋转"
	var lines := _wrap(hint, 13.5, card_w - 72)
	for i in lines.size():
		_text(wp / 2, y + 66 + i * 20, lines[i], 13.5,
			Color(GOLD_LIGHT.r, GOLD_LIGHT.g, GOLD_LIGHT.b, 0.95))


# ---------------- 牌桌 ----------------

func _viewing_partner() -> bool:
	return phase in ["my", "ai", "tribute", "settling"] and finished.has(0) \
		and not finished.has(2) and hands.size() > 2 and not hands[2].is_empty()


func _suit_available(suit: String) -> bool:
	var sig := str(round_level) + ":"
	for c in hand:
		sig += str(int(c.get("id", 0))) + ","
	if sig != suit_avail_sig:
		suit_avail_sig = sig
		suit_avail_cache.clear()
		for su in ["♠", "♥", "♣", "♦"]:
			suit_avail_cache[su] = Guandan.suit_sflush_available(hand, su, round_level)
	return bool(suit_avail_cache.get(suit, false))


func _draw_bubbles() -> void:
	if state != "table" or phase in ["dealing", "settling", "settlement"]:
		return
	var margin := 68.0
	var positions := {
		2: Vector2(wp / 2 + 122, 84),
		1: Vector2(margin + 140, hp * 0.34 - 44),
		3: Vector2(wp - margin - 140, hp * 0.34 - 44),
		0: Vector2(margin + 118, _hand_top() - 22),
	}
	for seat in bubble.keys():
		var text := str(bubble[seat])
		if text == "":
			continue
		var pos: Vector2 = positions[seat]
		var w := _text_w(text, 13.5) + 24
		var r := Rect2(pos - Vector2(w, 27) / 2, Vector2(w, 27))
		_rrect(r, Color.WHITE, GOLD, 1.6, 13.5)
		_text(pos.x, pos.y, text, 13.5, Color(0.12, 0.14, 0.20))


func _draw_table() -> void:
	_draw_table_bg()
	_draw_level_panel()
	_draw_message_pill()
	_draw_top_right()
	# 四家徽章
	_draw_seat_badge(2, _seat_center(2), false)
	_draw_seat_badge(1, _seat_center(1), false)
	_draw_seat_badge(3, _seat_center(3), false)
	# 出牌区
	if phase != "dealing":
		for seat in 4:
			_draw_played_zone(seat)
	# AI 倒计时在动态层画
	# 手牌
	if phase != "dealing":
		_draw_hand()
	# 底部栏
	_draw_bottom_bar()
	# 操作组只在己方回合、非托管、非按住空白时显示
	if phase == "my" and not trustee and not peek and overlay == "":
		_draw_action_cluster()
	if phase == "settlement":
		_draw_settlement()
	# 首出标记/发牌/状态栏在动态层画


func _draw_settlement() -> void:
	cv.draw_rect(R(0, 0, wp, hp), Color(0, 0, 0, 0.55))
	var pw := minf(560.0, wp - 56)
	var ph := 252.0
	var panel := Rect2((wp - pw) / 2, (hp - ph) / 2, pw, ph)
	_grad_rect(panel, NAVY_LIGHT, NAVY_DEEP, 22)
	_rrect(panel, Color(0, 0, 0, 0), GOLD, 1.8, 22)
	_panel_header(panel, "本局结算")
	_text(panel.get_center().x, panel.position.y + 96, settlement_title, 26, GOLD_LIGHT)
	var lines := _wrap(settlement_text, 14.5, pw - 64)
	var y := panel.position.y + 128
	for ln in lines.slice(0, 4):
		_text(panel.get_center().x, y, ln, 14.5,
			Color(CREAM.r, CREAM.g, CREAM.b, 0.92))
		y += 21
	var primary := "再来一局" if mode == "quick" else ("重新开赛" if match_over else "下一局")
	var primary_id := "play_again" if mode == "quick" else "next_round"
	var defs := [[primary_id, primary], ["home", "回到首页"]]
	var bw := 150.0
	var x := panel.get_center().x - (bw * 2 + 16) / 2
	for i in 2:
		var r := Rect2(x + i * (bw + 16), panel.position.y + ph - 62, bw, 46)
		_navy_gold_btn(r, i == 0, false, false,
			press_button == defs[i][0] and press_kind == "button")
		_text(r.get_center().x, r.get_center().y, defs[i][1], 17,
			Color(0.25, 0.15, 0.0) if i == 0 else GOLD_LIGHT)
		if overlay == "":
			_add_btn(defs[i][0], r)


func _draw_table_bg() -> void:
	if set_bg == "classic" or not tex_bgs.has(set_bg):
		_grad_rect(Rect2(0, 0, wp, hp), NAVY_LIGHT, NAVY_DEEP, 0)
		if glow_tex:
			cv.draw_texture_rect(glow_tex,
				R(wp / 2 - (wp - 120) / 2, hp / 2 - (hp - 80) / 2,
					wp - 120, hp - 80), false)
		cv.draw_arc(P(wp / 2, hp / 2), 1.0, 0, TAU, 64,
			Color(GOLD.r, GOLD.g, GOLD.b, 0.28), 1.5 * s, true)
	else:
		var tex: Texture2D = tex_bgs[set_bg]
		_draw_tex_fill(tex, Rect2(0, 0, wp, hp), 1.0, 0)
		cv.draw_rect(R(0, 0, wp, hp), Color(0, 0, 0, 0.10))
		if vignette_tex:
			cv.draw_texture_rect(vignette_tex, R(0, 0, wp, hp), false)


func _info_panel(r: Rect2) -> void:
	# InfoPanelStyle：深蓝渐变、双层金边圆角14/10.5、微光阴影
	_rrect(Rect2(r.position + Vector2(0, 3), r.size), Color(0, 0, 0, 0.45),
		Color(0, 0, 0, 0), 0, 14)
	_grad_rect(r, Color(NAVY_LIGHT.r, NAVY_LIGHT.g, NAVY_LIGHT.b, 0.92),
		Color(NAVY_DEEP.r, NAVY_DEEP.g, NAVY_DEEP.b, 0.94), 14)
	_rrect(r, Color(0, 0, 0, 0), GOLD, 1.8, 14)
	_rrect(r.grow(-3.5), Color(0, 0, 0, 0),
		Color(GOLD.r, GOLD.g, GOLD.b, 0.38), 0.8, 10.5)


func _draw_level_panel() -> void:
	# frame宽160 position(82,64)，padding h12 v9，两行13/12 spacing2
	var r := Rect2(2, 64 - 25.5, 160, 51)
	_info_panel(r)
	_text_left(2 + 12, 64 - 9, "我方 " + Guandan.rank_text(team_level_idx[0] + 2)
		+ " · 对方 " + Guandan.rank_text(team_level_idx[1] + 2), 13, GOLD_LIGHT)
	_text_left(2 + 12, 64 + 9, "本局打 " + Guandan.rank_text(round_level)
		+ " · 逢人配 ♥" + Guandan.rank_text(round_level), 12,
		Color(CREAM.r, CREAM.g, CREAM.b, 0.85))


func _draw_message_pill() -> void:
	if broadcast == "" or phase == "dealing":
		return
	# 宽176 position(254,62)，喇叭11 + 文字12.5 padding h12 v9
	var lines := _wrap(broadcast, 12.5, 176 - 24 - 11 - 7)
	var lh := 15.0 + 2.5
	var h := maxf(51.0, lines.size() * lh + 18)
	var r := Rect2(2 + 160 + 4, 62 - h / 2, 176, h)
	_info_panel(r)
	_icon("megaphone", Vector2(r.position.x + 12 + 5.5, r.position.y + 9 + 7),
		11, GOLD)
	for i in lines.size():
		_text_left(r.position.x + 12 + 11 + 7,
			r.position.y + 9 + lh * i + lh / 2, lines[i], 12.5, CREAM)


func _draw_top_right() -> void:
	# 规则/设置/首页/重开 spacing8，13.5pt padding h11 v7
	# position x=w-12-156, y=30
	var defs := [["rules", "规则", "book"], ["settings", "设置", "gear"],
		["home", "首页", "house"], ["restart", "重开", "restart"]]
	var widths: Array = []
	var total := 24.0
	for d in defs:
		var w2 := 11 * 2 + 15 + 4 + _text_w(d[1], 13.5)
		widths.append(w2)
		total += w2
	var x := wp - 12 - 156 - total / 2
	for i in defs.size():
		var r := Rect2(x, 30 - 15.5, widths[i], 31)
		if overlay == "":
			_add_btn(defs[i][0], r)
		_navy_gold_btn(r, false, false, false,
			press_button == defs[i][0] and press_kind == "button")
		_icon(defs[i][2], Vector2(x + 11 + 7.5, 30), 13.5, GOLD_LIGHT)
		_text_left(x + 11 + 15 + 4, 30, defs[i][1], 13.5, GOLD_LIGHT)
		x += widths[i] + 8


func _draw_seat_badge(seat: int, center: Vector2, compact: bool) -> void:
	# seatBadge：头像42/34、名字14、剩X张11.5、padding h9/6? v6/4、圆角14
	var is_current := phase in ["my", "ai"] and current_seat == seat
	var avatar := 34.0 if compact else 42.0
	var pad_h := 7.0 if compact else 9.0
	var pad_v := 4.0 if compact else 6.0
	var text_w := maxf(_text_w(names[seat], 14),
		_text_w("剩 " + str(counts[seat]) + " 张", 11.5))
	var thinking := ai_thinking_seat == seat
	var w := pad_h * 2 + avatar + 8 + text_w + (24 if thinking else 0)
	var h := avatar + pad_v * 2
	var scale := 1.06 if is_current else 1.0
	var r := Rect2(center - Vector2(w, h) * scale / 2, Vector2(w, h) * scale)
	_rrect(r.grow(4), Color(GOLD.r, GOLD.g, GOLD.b, 0.18) if is_current
		else Color(0, 0, 0, 0.25), Color(0, 0, 0, 0), 0, 16)
	_rrect(r, Color(0, 0, 0, 0.42 if is_current else 0.30),
		GOLD if is_current else Color(0, 0, 0, 0), 1.4, 14)
	var ac := Vector2(r.position.x + pad_h * scale + avatar * scale / 2,
		center.y)
	var ar := avatar * scale / 2
	# 头像圆形裁切：画圆底 + 纹理（纹理本身已圆裁 PNG）
	cv.draw_circle(ac * s, ar * s, GOLD_LIGHT if seat == 0 or seat == 2 else NAVY_LIGHT)
	cv.draw_texture_rect(tex_avatars[seat],
		Rect2((ac - Vector2(ar, ar)) * s, Vector2(ar * 2, ar * 2) * s), false)
	cv.draw_arc(ac * s, ar * s, 0, TAU, 48,
		GOLD_LIGHT if is_current else Color(GOLD.r, GOLD.g, GOLD.b, 0.6),
		(3.0 if is_current else 1.4) * s, true)
	# 剩余≤10警报灯
	if counts[seat] <= 10 and counts[seat] > 0 and phase != "dealing":
		var lp := ac + Vector2(ar - 2, -ar + 2)
		var pulse := 0.6 + 0.4 * sin(time * 5.7)
		cv.draw_circle(lp * s, 13 * pulse * s, Color(1, 0.1, 0.1, 0.35))
		cv.draw_circle(lp * s, 8.5 * s, Color(0.92, 0.16, 0.14))
		cv.draw_arc(lp * s, 8.5 * s, 0, TAU, 32, Color.WHITE, 1.6 * s, true)
		_text(lp.x, lp.y, "!", 10, Color.WHITE)
	var tx := r.position.x + (pad_h + avatar + 8) * scale
	var fi := finished.find(seat)
	if fi >= 0:
		var labels := ["头游", "二游", "三游", "末游"]
		var cols := [Color(0.92, 0.30, 0.18), Color(0.95, 0.55, 0.16),
			Color(0.25, 0.48, 0.85), Color(0.45, 0.48, 0.54)]
		var lw := _text_w(labels[fi], 11) + 14
		var lr := Rect2(ac.x - lw / 2, center.y - h * scale / 2 - 11, lw, 20)
		_rrect(lr, cols[fi], GOLD_LIGHT, 1.0, 10)
		_text(lr.get_center().x, lr.get_center().y, labels[fi], 11, Color.WHITE)
	_text_left(tx, center.y - 8, names[seat], 14,
		GOLD_LIGHT if is_current else CREAM)
	_text_left(tx, center.y + 9, "剩 " + str(counts[seat]) + " 张", 11.5,
		Color(CREAM.r, CREAM.g, CREAM.b, 0.75))


func _draw_played_zone(seat: int) -> void:
	var center := _played_center(seat)
	if pass_flag.get(seat, false):
		var tw := _text_w("不出", 17) + 32
		var r := Rect2(center.x - tw / 2, center.y - 17, tw, 34)
		_rrect(r, Color(0, 0, 0, 0.42),
			Color(CREAM.r, CREAM.g, CREAM.b, 0.35), 1, 17)
		_text(center.x, center.y, "不出", 17,
			Color(CREAM.r, CREAM.g, CREAM.b, 0.9))
		return
	var cards: Array = played.get(seat, [])
	if cards.is_empty():
		return
	# miniCards cardW36 step19（>6张15），下方牌型名胶囊
	var cw := 36.0
	var ch := cw * 1.42
	var step := 15.0 if cards.size() > 6 else 19.0
	var total := cw + step * float(cards.size() - 1)
	var is_last := true
	for i in cards.size():
		_draw_card(Rect2(center.x - total / 2 + step * i,
			center.y - ch / 2 - 8, cw, ch),
			cards[i]["rank"], cards[i]["suit"], 1.0, is_last)
	var label: String = combo_name.get(seat, "")
	if label != "":
		var tw := _text_w(label, 11.5) + 16
		var r := Rect2(center.x - tw / 2, center.y + ch / 2 - 5, tw, 19)
		_rrect(r, Color(0, 0, 0, 0.4), Color(0, 0, 0, 0), 0, 9.5)
		_text(center.x, r.get_center().y, label, 11.5, GOLD_LIGHT)


func _draw_clock(center: Vector2, value: int, scale: float) -> void:
	# ClockRingView size52*scale，深蓝底金边，进度环≤5变红脉冲
	var urgent := value <= 5
	var size := 52.0 * scale
	if urgent and value % 2 == 0:
		size *= 1.09
	var r := size / 2
	cv.draw_circle((center + Vector2(0, 2)) * s, r * s,
		Color(1, 0.1, 0.1, 0.5) if urgent else Color(GOLD.r, GOLD.g, GOLD.b, 0.4))
	_grad_rect(Rect2(center - Vector2(r, r), Vector2(size, size)),
		NAVY_LIGHT, NAVY_DEEP, r)
	cv.draw_arc(center * s, r * s, 0, TAU, 56,
		Color(GOLD.r, GOLD.g, GOLD.b, 0.35), 1.6 * scale * s, true)
	var ring_r := r - 3.5 * scale
	cv.draw_arc(center * s, ring_r * s, 0, TAU, 56,
		Color(GOLD.r, GOLD.g, GOLD.b, 0.22), 4.0 * scale * s, true)
	var frac := clampf(float(value) / 15.0, 0.0, 1.0)
	cv.draw_arc(center * s, ring_r * s, -PI / 2, -PI / 2 + TAU * frac, 56,
		Color.RED if urgent else GOLD, 4.0 * scale * s, true)
	_icon("alarm", center + Vector2(0, -11 * scale), 10 * scale,
		Color.RED if urgent else GOLD)
	_text(center.x, center.y + 8 * scale, str(maxi(0, value)), 20 * scale,
		Color(1.0, 0.45, 0.42) if urgent else CREAM)


func _draw_hand() -> void:
	var alpha := 0.4 if peek else 1.0
	var dim := trustee or no_beat
	if _viewing_partner():
		var cards: Array = hands[2]
		var cw := _card_w()
		var step: float = minf(cw * 0.64, (wp - 24 - cw) / float(maxi(1, cards.size() - 1))) if cards.size() > 1 else 0.0
		var total: float = cw + step * float(maxi(0, cards.size() - 1))
		var x0: float = (wp - total) / 2
		var top: float = _hand_top() + _hand_h() - 6 - cw * 1.42
		for i in cards.size():
			var r := Rect2(x0 + i * step, top, cw, cw * 1.42)
			_draw_card(r, cards[i]["rank"], cards[i]["suit"], alpha, false, true)
		_gold_big_text("对家的牌", 34)
		return
	var rects := _hand_rects()
	if grouped:
		var lay := _grouped_layout()
		var groups: Array = lay["groups"]
		# 按列、列内从上到下画（底牌最上层）
		for col in groups.size():
			var grp: Array = groups[col]
			for row in range(grp.size() - 1, -1, -1):
				var idx: int = grp[grp.size() - 1 - row]
				_draw_card(rects[idx], hand[idx]["rank"], hand[idx]["suit"],
					alpha, selected[idx], dim)
			# 竖排标签贴底牌左下角
			var tag := _group_tag(grp)
			if tag != "":
				var bottom_idx: int = grp[grp.size() - 1]
				var lift := 8.0 if selected[bottom_idx] else 0.0
				var tag_h := tag.length() * 11 + 7
				var gx: float = lay["x0"] + col * (lay["cw"] + lay["gap"])
				var tr := Rect2(gx + 2, lay["bottom"] - tag_h - 3 - lift, 15, tag_h)
				var tc := _tag_color(tag)
				_rrect(tr, Color(1, 1, 1, 0.95 * alpha), _a(tc, alpha), 1.2, 3)
				for k in tag.length():
					_text(tr.get_center().x,
						tr.position.y + 9 + k * 11, tag[k], 10, _a(tc, alpha))
	else:
		for i in hand.size():
			_draw_card(rects[i], hand[i]["rank"], hand[i]["suit"],
				alpha, selected[i], dim)
	if no_beat and not trustee and not peek:
		var cy := _hand_top() + _hand_h() - 6 - _card_w() * 0.71
		for off in [Vector2(1.6, 1.6), Vector2(-1.6, 1.6),
				Vector2(1.6, -1.6), Vector2(-1.6, -1.6)]:
			_text(wp / 2 + off.x, cy - 12 + off.y, "当前没有大过上家的牌", 25,
				Color(0.45, 0.22, 0.0))
			_text(wp / 2 + off.x, cy + 16 + off.y, "（点击空白处过牌）", 16,
				Color(0.45, 0.22, 0.0))
		_text(wp / 2, cy - 12, "当前没有大过上家的牌", 25, GOLD_LIGHT)
		_text(wp / 2, cy + 16, "（点击空白处过牌）", 16, GOLD_LIGHT)
	elif trustee and not peek:
		_gold_big_text("取消托管", 36)


func _gold_big_text(text: String, size: float) -> void:
	var cy := _hand_top() + _hand_h() - 6 - _card_w() * 0.71
	for off in [Vector2(1.8, 1.8), Vector2(-1.8, 1.8),
			Vector2(1.8, -1.8), Vector2(-1.8, -1.8)]:
		_text(wp / 2 + off.x, cy + off.y, text, size, Color(0.45, 0.22, 0.0))
	_text(wp / 2, cy, text, size, GOLD_LIGHT)


func _group_tag(grp: Array) -> String:
	# 标签取自 engine 分组结果（炸弹红写五炸/顺子绿/同花顺金等）
	var groups := _groups()
	for col in groups.size():
		if groups[col] == grp and col < grouped_groups.size():
			return str(grouped_groups[col].get("label", ""))
	return ""


func _tag_color(tag: String) -> Color:
	if tag.contains("炸"):
		return Color(0.85, 0.10, 0.16)
	if tag.contains("同花"):
		return Color(0.72, 0.48, 0.05)
	if tag.contains("顺"):
		return Color(0.10, 0.55, 0.25)
	if tag.contains("钢") or tag.contains("连对"):
		return Color(0.05, 0.50, 0.55)
	return Color(0.35, 0.38, 0.45)


func _draw_bottom_bar() -> void:
	# 底栏背景全宽高50（bottomBarH+4）顶部金线；控件高46
	var bar := Rect2(0, hp - 48, wp, 50)
	cv.draw_rect(RR(bar), Color(0.03, 0.05, 0.10, 0.72))
	cv.draw_rect(R(0, hp - 48, wp, 1), Color(GOLD.r, GOLD.g, GOLD.b, 0.45))
	# 己方紧凑徽章左下
	_draw_seat_badge(0, Vector2(12 + 47, hp - 23), true)
	if overlay != "":
		return
	# 花色按钮中央 36x36 spacing8
	var suits := ["♠", "♥", "♣", "♦"]
	var sx := wp / 2 - (36 * 4 + 8 * 3) / 2
	for i in 4:
		var r := Rect2(sx + i * 44, hp - 23 - 18, 36, 36)
		_add_btn("suit_" + suits[i], r)
		var has: bool = _suit_available(suits[i])
		var active := phase in ["my", "ai", "tribute"] and not trustee
		_navy_gold_btn(r, false, has, not has,
			press_button == "suit_" + suits[i] and press_kind == "button",
			1.0 if active else 0.75)
		var red := i == 1 or i == 3
		_text(r.get_center().x, r.get_center().y, suits[i], 19,
			(Color(1.0, 0.36, 0.42) if red else CREAM) if has
			else Color(0.42, 0.45, 0.50))
	# 右下托管 + 理牌/还原 spacing8，14.5pt padding h15 v8
	var labels := [["trustee", "托管中" if trustee else "托管"],
		["sort", "还原" if grouped else "理牌"]]
	var widths: Array = []
	var total := 8.0
	for d in labels:
		var w2 := 15 * 2 + _text_w(d[1], 14.5)
		widths.append(w2)
		total += w2
	var x := wp - 12 - total
	for i in labels.size():
		var r := Rect2(x, hp - 23 - 17.5, widths[i], 35)
		_add_btn(labels[i][0], r)
		_navy_gold_btn(r, labels[i][0] == "trustee" and trustee, false, false,
			press_button == labels[i][0] and press_kind == "button")
		_text(r.get_center().x, r.get_center().y, labels[i][1], 14.5,
			Color(0.25, 0.15, 0.0) if labels[i][0] == "trustee" and trustee
			else GOLD_LIGHT)
		x += widths[i] + 8


func _draw_action_cluster() -> void:
	# 不出-倒计时52-提示-出牌 spacing10，按钮19pt padding h24 v12，整体缩放
	# 无牌可管时只显示倒计时+黄色「不出」（v2.0.34 样式）
	var scale := set_scale / 100.0
	var pos := _action_pos()
	var btn_w := 24 * 2 + _text_w("不出", 19)
	var btn_h := 47.0
	var can_pass := not last_play.is_empty() and int(last_play["seat"]) != 0
	var can_play := not _selected_cards().is_empty()
	var defs: Array
	if no_beat:
		defs = [["pass", "不出", true, true]]
		var total := (52 + 12 + btn_w) * scale
		var x := pos.x - total / 2 + (52 + 12) * scale
		var r := Rect2(x, pos.y - btn_h * scale / 2, btn_w * scale, btn_h * scale)
		_add_btn("pass", r)
		_navy_gold_btn(r, true, false, false,
			press_button == "pass" and press_kind == "button")
		_text(r.get_center().x, r.get_center().y, "不出", 19 * scale,
			Color(0.25, 0.15, 0.0))
		return
	defs = [["pass", "不出", false, can_pass],
		["hint", "提示", false, true],
		["play", "出牌", true, can_play]]
	var total2 := (btn_w * 3 + 52 + 30) * scale
	var x2 := pos.x - total2 / 2
	for i in 3:
		if i == 1:
			x2 += (52 + 10) * scale # 倒计时圆环在动态层画
		var r := Rect2(x2, pos.y - btn_h * scale / 2, btn_w * scale, btn_h * scale)
		_add_btn(defs[i][0], r)
		_navy_gold_btn(r, defs[i][2], false, false,
			press_button == defs[i][0] and press_kind == "button",
			1.0 if defs[i][3] else 0.42)
		_text(r.get_center().x, r.get_center().y, defs[i][1], 19 * scale,
			Color(0.25, 0.15, 0.0, 1.0 if defs[i][3] else 0.42) if defs[i][2]
			else Color(GOLD_LIGHT.r, GOLD_LIGHT.g, GOLD_LIGHT.b,
				1.0 if defs[i][3] else 0.42))
		x2 += (btn_w + 10) * scale


func _draw_first_mark() -> void:
	# 首出徽章宽98 position(w-64,78)，箭头圆30 + 首出17 + 名字11
	var center := Vector2(wp - 64, 78)
	var pulse := 0.5 + 0.5 * sin(time * 6.0)
	var r := Rect2(center - Vector2(49, 23), Vector2(98, 46))
	_rrect(r.grow(5), Color(GOLD.r, GOLD.g, GOLD.b, 0.16 + 0.14 * pulse),
		Color(0, 0, 0, 0), 0, 18)
	_grad_rect(r, NAVY_LIGHT, NAVY_DEEP, 16)
	_rrect(r, Color(0, 0, 0, 0), GOLD, 1.8, 16)
	var ac := Vector2(r.position.x + 10 + 15, center.y)
	cv.draw_circle(ac * s, 15 * s, GOLD)
	cv.draw_arc(ac * s, 15 * s, 0, TAU, 40,
		Color(1.0, 0.95, 0.75), 1.4 * s, true)
	# 箭头指向座位：右家向下、对家左上、左家向左、自己左下
	var dirs := {0: Vector2(-0.7, 0.7), 1: Vector2(-1, 0),
		2: Vector2(-0.7, -0.7), 3: Vector2(0, 1)}
	var d: Vector2 = dirs.get(first_mark_seat, Vector2(-0.7, 0.7))
	var tip := ac + d * 8
	var perp := Vector2(-d.y, d.x)
	cv.draw_line((ac - d * 7) * s, tip * s, Color(0.35, 0.20, 0.0), 2.6 * s, true)
	cv.draw_colored_polygon(PackedVector2Array([
		(tip + d * 4) * s, (tip + perp * 4.5) * s, (tip - perp * 4.5) * s]),
		Color(0.35, 0.20, 0.0))
	_text_left(r.position.x + 47, center.y - 8, "首 出", 17, GOLD_LIGHT)
	_text_left(r.position.x + 47, center.y + 10, names[first_mark_seat], 11,
		Color(CREAM.r, CREAM.g, CREAM.b, 0.92))
	for i in 7:
		var pts := [Vector2(-52, -22), Vector2(-30, -30), Vector2(6, -32),
			Vector2(40, -26), Vector2(54, -4), Vector2(34, 26), Vector2(-44, 24)]
		var a := 0.3 + 0.7 * absf(sin(time * 4.2 + i * 0.9))
		_text(center.x + pts[i].x, center.y + pts[i].y, "✦", 9,
			Color(GOLD_LIGHT.r, GOLD_LIGHT.g, GOLD_LIGHT.b, a))


func _draw_dealing() -> void:
	# 发牌约2.82s：中央牌堆逆时针连发四家（右->对->左->己）
	var center := Vector2(wp / 2, hp * 0.44)
	var cw := _card_w() * 0.62
	_draw_card_back(Rect2(center.x - cw / 2, center.y - cw * 0.71, cw, cw * 1.42))
	var targets := {0: Vector2(wp / 2, _hand_top() + 60),
		1: _seat_center(1), 2: _seat_center(2), 3: _seat_center(3)}
	var order := [3, 2, 1, 0]
	for k in 16:
		var t := deal_t / 2.82 * 16.0 - float(k)
		if t < 0.0 or t > 1.0:
			continue
		var dst: Vector2 = targets[order[k % 4]]
		var pos := center.lerp(dst, t)
		pos.y -= sin(t * PI) * 30
		_draw_card_back(Rect2(pos.x - cw / 2, pos.y - cw * 0.71, cw, cw * 1.42))


# ---------------- 覆盖层 ----------------

func _draw_overlay() -> void:
	if hp > wp:
		return
	match overlay:
		"settings":
			_draw_settings()
		"rules":
			_draw_rules()
		"changelog":
			_draw_changelog()
		"lan":
			_draw_lan()
	# 粒子最上层
	for p in particles:
		var life: float = p["life"]
		var max_life: float = p["max"]
		var pos: Vector2 = p["pos"]
		if p["kind"] == "gold":
			var prog := life / max_life
			var a := (1.0 - prog) * (1.0 - prog)
			var rr: float = p["r"] * (1.0 - prog * 0.55)
			cv.draw_circle(pos * s, rr * 2.4 * s,
				Color(GOLD.r, GOLD.g, GOLD.b, a * 0.30))
			cv.draw_circle(pos * s, rr * s,
				Color(GOLD_LIGHT.r, GOLD_LIGHT.g, GOLD_LIGHT.b, a))
		else:
			var a := clampf(1.0 - life / max_life, 0.0, 1.0)
			var col: Color = p["col"]
			cv.draw_circle(pos * s, float(p["r"]) * s,
				Color(col.r, col.g, col.b, a))
	if fx_t >= 0.0:
		_draw_fx()


func _draw_fx() -> void:
	# ComboFxView 炸弹：火光核心+冲击波环+火星+大字（中心 h*0.38）
	var center := Vector2(wp / 2, hp * 0.38)
	var t := fx_t
	var power := minf(1.45, 0.75 + fx_count * 0.11)
	if t < 0.85:
		var core_a := 0.85 * clampf(1.0 - t / 0.85, 0.0, 1.0)
		var core_r := 92 * power * (0.25 + 1.45 * clampf(t / 0.85, 0, 1))
		cv.draw_circle(fx_origin * s, core_r * s, Color(1, 0.55, 0.12, core_a * 0.35))
		cv.draw_circle(fx_origin * s, core_r * 0.55 * s, Color(1, 0.75, 0.25, core_a))
		for ring in 2:
			var rt := clampf((t - ring * 0.13) / 0.8, 0.0, 1.0)
			if rt > 0.0:
				var reach := (3.4 + power * 1.6) - ring * 0.7
				var rr := 60.0 * (0.4 + (reach - 0.4) * rt)
				cv.draw_arc(fx_origin * s, rr * s, 0, TAU, 64,
					Color(1, 0.72, 0.20, 0.95 * (1 - rt)) if ring == 0
					else Color(1, 0.45, 0.10, 0.8 * (1 - rt)),
					(7.0 if ring == 0 else 4.0) * s, true)
	# 大字 58+min(22,count*3)，深蓝描边金字
	var fs := 58 + minf(22.0, fx_count * 3)
	var a := clampf(t / 0.16, 0.0, 1.0) * clampf((1.15 - t) / 0.25, 0.0, 1.0)
	var sc := 0.42 + 0.72 * clampf(t / 0.35, 0.0, 1.0)
	if t > 0.35:
		sc = 1.14 - 0.14 * clampf((t - 0.35) / 0.2, 0.0, 1.0)
	for off in [Vector2(2.5, 0), Vector2(-2.5, 0), Vector2(0, 2.5), Vector2(0, -2.5)]:
		_text(center.x + off.x, center.y + off.y, fx_text, fs * sc,
			Color(0.10, 0.16, 0.34, a))
	_text(center.x, center.y, fx_text, fs * sc, Color(1.0, 0.80, 0.28, a))


func _glass_row(r: Rect2, radius: float = 26.0) -> void:
	_rrect(r, Color(1, 1, 1, 0.07),
		Color(0.95, 0.75, 0.35, 0.35), 1, radius)


func _toggle(c: Vector2, on: bool) -> void:
	# iOS Toggle 51x31，金色 tint
	var r := Rect2(c.x - 25.5, c.y - 15.5, 51, 31)
	_rrect(r, GOLD if on else Color(0.45, 0.48, 0.55, 0.55),
		Color(0, 0, 0, 0), 0, 15.5)
	var kx := c.x + 10 if on else c.x - 10
	cv.draw_circle(P(kx, c.y + 1), 13.5 * s, Color(0, 0, 0, 0.25))
	cv.draw_circle(P(kx, c.y), 13.5 * s, Color.WHITE)


func _draw_settings() -> void:
	var panel := _settings_panel()
	# GlassPanel 边框（毛玻璃底由 frost 节点画）
	_rrect(panel, Color(0, 0, 0, 0),
		Color(1.0, 0.88, 0.50, 0.95), 1.5, 30)
	_rrect(panel.grow(-2), Color(0, 0, 0, 0),
		Color(1, 1, 1, 0.14), 1, 28)
	var ix := panel.position.x + 18
	var iw := panel.size.x - 36
	# header 高30：装饰线 ◆ 设置24 ◆ 装饰线
	var hy := panel.position.y + 14 + 15
	_ornament(ix + (iw / 2 - 54) / 2, hy, iw / 2 - 54, true)
	_text(panel.get_center().x - 42, hy, "◆", 10, GOLD)
	_text(panel.get_center().x, hy, "设置", 24, GOLD_LIGHT)
	_text(panel.get_center().x + 42, hy, "◆", 10, GOLD)
	_ornament(ix + iw - (iw / 2 - 54) / 2, hy, iw / 2 - 54, false)
	# 内容区（可滚动，裁切近似：超出面板不画）
	var cy := panel.position.y + 14 + 30 + 10 - settings_scroll
	var rows := [
		[["set_bgm", "背景音乐", "牌桌背景乐", "music", set_bgm],
			["set_sfx", "音效与人物语音", "出牌与台词", "speaker", set_sfx]],
		[["set_fps", "显示帧率", "左上角帧数", "speed", set_fps],
			["set_vib", "震动反馈", "按钮触感", "wave", set_vib]],
	]
	for row in rows:
		var col_w := (iw - 10) / 2
		for i in 2:
			var d: Array = row[i]
			var r := Rect2(ix + i * (col_w + 10), cy, col_w, 52)
			if r.position.y > panel.position.y + 40 and \
					r.position.y < panel.position.y + panel.size.y - 60:
				_glass_row(r, 26)
				_settings_icon(Vector2(r.position.x + 14 + 16, cy + 26), d[3])
				_text_left(r.position.x + 14 + 32 + 10, cy + 19, d[1], 16, CREAM)
				_text_left(r.position.x + 14 + 32 + 10, cy + 38, d[2], 11,
					Color(CREAM.r, CREAM.g, CREAM.b, 0.6))
				_toggle(Vector2(r.position.x + col_w - 14 - 25.5, cy + 26), d[4])
				_add_btn(d[0], r)
		cy += 52 + 10
	# 滑杆行
	var sr := Rect2(ix, cy, iw, 52)
	if sr.position.y > panel.position.y + 40 and \
			sr.position.y < panel.position.y + panel.size.y - 60:
		_glass_row(sr, 26)
		_settings_icon(Vector2(ix + 14 + 16, cy + 26), "slider")
		_text_left(ix + 14 + 32 + 10, cy + 19, "出牌按钮与闹钟大小", 16, CREAM)
		_text_left(ix + 14 + 32 + 10, cy + 38, "70% – 130%", 11,
			Color(CREAM.r, CREAM.g, CREAM.b, 0.6))
		var track := _slider_rect()
		cv.draw_line(P(track.position.x, cy + 26),
			P(track.position.x + track.size.x, cy + 26),
			Color(1, 1, 1, 0.3), 4 * s, true)
		var t := (set_scale - 70.0) / 60.0
		cv.draw_line(P(track.position.x, cy + 26),
			P(track.position.x + track.size.x * t, cy + 26), GOLD, 4 * s, true)
		cv.draw_circle(P(track.position.x + track.size.x * t, cy + 26),
			13 * s, Color.WHITE)
		_text(ix + iw - 14 - 28, cy + 26, str(int(set_scale)) + "%", 17, GOLD_LIGHT)
		_add_btn("scale_slider", Rect2(track.position.x - 14, cy + 6,
			track.size.x + 28, 40))
	cy += 52 + 10
	# 牌桌背景选择
	var bg_h := 12 + 32 + 8 + 2 * 78 + 12
	var br := Rect2(ix, cy, iw, bg_h)
	br.size.y = minf(br.size.y, panel.position.y + panel.size.y - 62 - cy)
	if br.position.y < panel.position.y + panel.size.y - 60 and br.size.y > 40:
		_glass_row(br, 26)
		_settings_icon(Vector2(ix + 14 + 16, cy + 12 + 16), "photo")
		_text_left(ix + 14 + 32 + 10, cy + 12 + 11, "牌桌背景", 16, CREAM)
		var cur_name := ""
		for o in bg_options:
			if o[0] == set_bg:
				cur_name = o[1]
		_text_left(ix + 14 + 32 + 10, cy + 12 + 27, "当前：" + cur_name, 11,
			Color(CREAM.r, CREAM.g, CREAM.b, 0.6))
		var grid_y := cy + 12 + 32 + 8
		var col_w2 := (iw - 28 - 8 * 4) / 5
		for i in bg_options.size():
			var col := i % 5
			var rowi := i / 5
			var tr := Rect2(ix + 14 + col * (col_w2 + 8),
				grid_y + rowi * 78, col_w2, col_w2 * 9.0 / 16.0)
			if tr.position.y > panel.position.y + panel.size.y - 62:
				continue
			var oid: String = bg_options[i][0]
			if oid == "classic":
				_grad_rect(tr, NAVY_LIGHT, NAVY_DEEP, 8)
			elif tex_bgs.has(oid):
				_draw_tex_fill(tex_bgs[oid], tr, 1.0, 8)
			var sel := oid == set_bg
			_rrect(tr, Color(0, 0, 0, 0),
				GOLD if sel else Color(1, 1, 1, 0.22), 2.5 if sel else 1, 8)
			if sel:
				cv.draw_circle(P(tr.position.x + tr.size.x - 11, tr.position.y + 11),
					8 * s, GOLD)
				_text(tr.position.x + tr.size.x - 11, tr.position.y + 11,
					"✓", 11, Color(0.25, 0.15, 0.0))
			_text(tr.get_center().x, tr.position.y + tr.size.y + 11,
				bg_options[i][1], 11, GOLD_LIGHT if sel
				else Color(CREAM.r, CREAM.g, CREAM.b, 0.75))
			_add_btn("bg_" + oid, Rect2(tr.position, Vector2(col_w2, 74)))
	cy += bg_h + 10
	if cy < panel.position.y + panel.size.y - 70:
		_text(panel.get_center().x, cy + 10,
			"滑杆同时缩放出牌操作组和四位玩家的倒计时闹钟，操作组固定居中、己方回合才显示。",
			12, Color(CREAM.r, CREAM.g, CREAM.b, 0.65))
		_text(panel.get_center().x, cy + 28,
			"（毛玻璃效果仿液态玻璃）",
			11, Color(CREAM.r, CREAM.g, CREAM.b, 0.5))
	# 内容区裁切：关闭按钮下方不露滚动内容
	cv.draw_rect(R(panel.position.x + 4, panel.position.y + panel.size.y - 62,
		panel.size.x - 8, 48), Color(0.03, 0.10, 0.20, 0.96))
	# 关闭按钮高42 金色胶囊
	var close_r := Rect2(ix, panel.position.y + panel.size.y - 14 - 42, iw, 42)
	_rrect(close_r, GOLD, Color(0, 0, 0, 0), 0, 21)
	_rrect(Rect2(close_r.position, Vector2(close_r.size.x, close_r.size.y * 0.55)),
		Color(GOLD_LIGHT.r, GOLD_LIGHT.g, GOLD_LIGHT.b, 0.55),
		Color(0, 0, 0, 0), 0, 21)
	_text(close_r.get_center().x, close_r.get_center().y, "关闭", 17,
		Color(0.25, 0.15, 0.0))
	_add_btn("close_overlay", close_r)


func _settings_icon(c: Vector2, kind: String) -> void:
	cv.draw_circle(c * s, 16 * s, Color(GOLD.r, GOLD.g, GOLD.b, 0.16))
	cv.draw_arc(c * s, 16 * s, 0, TAU, 40,
		Color(GOLD.r, GOLD.g, GOLD.b, 0.45), 1.0 * s, true)
	_icon(kind, c, 15, GOLD_LIGHT)


func _panel_header(panel: Rect2, title: String) -> void:
	var hy := panel.position.y + 16 + 15
	_ornament(panel.position.x + panel.size.x * 0.26, hy,
		panel.size.x * 0.38, true)
	_text(panel.get_center().x - _text_w(title, 24) / 2 - 18, hy, "◆", 10, GOLD)
	_text(panel.get_center().x, hy, title, 24, GOLD_LIGHT)
	_text(panel.get_center().x + _text_w(title, 24) / 2 + 18, hy, "◆", 10, GOLD)
	_ornament(panel.position.x + panel.size.x * 0.74, hy,
		panel.size.x * 0.38, false)


func _draw_rules() -> void:
	cv.draw_rect(R(0, 0, wp, hp), Color(0, 0, 0, 0.55))
	var pw := minf(720.0, wp - 48)
	var ph := hp - 36
	var panel := Rect2((wp - pw) / 2, (hp - ph) / 2, pw, ph)
	_grad_rect(panel, NAVY_LIGHT, NAVY_DEEP, 22)
	_rrect(panel, Color(0, 0, 0, 0), GOLD, 1.8, 22)
	_panel_header(panel, "掼蛋规则")
	var sections := [
		["基本玩法", ["四人两副牌（108 张），对家为一队，每人 27 张。",
			"轮流出牌，逆时针进行，下家在右手边；先出完者为头游，其后依次二游、三游、末游。",
			"快速一局只打一副牌立即结算；完整对局从打 2 开始升级，一路打到过 A 分胜负。"]],
		["牌型", ["单张 / 对子 / 三张 / 三带二（三带二要整手出）。",
			"顺子：5 张连续，A 可作最大，也可作最小（如 A 2 3 4 5）。",
			"连对：3 对连续；钢板：2 组连续三张。",
			"普通牌型只能管同类型、同张数的牌，比大小看主牌点数；炸弹可以管一切普通牌型。"]],
		["大小顺序", ["单张大小：大王 > 小王 > 级牌 > A > K > Q > J > 10 > … > 3 > 2（级牌除外时）。",
			"炸弹大小：4 张炸弹 < 5 张 < 同花顺 < 6 张 < 7 张 < 8 张 < 天王炸（4 张王）。",
			"同张数炸弹之间比点数；同花顺按主牌点数比大小。"]],
		["逢人配", ["红桃级牌是「逢人配」，是百搭牌，可以代替除大小王外的任意一张牌，凑对子、顺子、炸弹都可以。",
			"逢人配单独打出时按级牌本身计算。"]],
		["进贡与抗贡", ["新一局开始前，上一局末游要向头游进贡自己最大的牌（逢人配除外），头游还一张不大于 10 的牌；进贡者先出。",
			"双扣（同一队包揽头游、二游）时，三游、末游分别向头游、二游进贡，大牌给头游，由进大牌的人先出。",
			"进贡方手里有两张大王可抗贡，不用进贡，由头游先出。"]],
		["升级与打 A", ["头游队伍升级：队友二游升 3 级、三游升 2 级、末游升 1 级。",
			"打到 A 后，队友不是末游即可赢下整场；队友末游则停在 A 继续打。"]],
		["接风", ["头游出完后，若轮到头游队友先出、且无人能管头游的最后一手牌，由队友接风先出新一轮。"]],
		["操作小贴士", ["滑动手牌可连续选牌，点按切换，点空白处取消选择。",
			"按住牌桌空白处不放，手牌变半透明、倒计时和操作按钮隐藏，方便看牌桌，松开恢复。",
			"花色按钮一键选取该花色的同花顺；「理牌」按牌型分组显示。",
			"出牌操作组固定居中、己方回合才显示，大小在设置里调整；每回合 15 秒，超时自动处理。",
			"托管后由 AI 代打，点中央「取消托管」大字或右下「托管中」按钮随时接管。"]],
	]
	var y := panel.position.y + 62 - rules_scroll
	for sec in sections:
		if y > panel.position.y + 50 and y < panel.position.y + ph - 70:
			cv.draw_circle(P(panel.position.x + 22 + 15, y), 15 * s,
				Color(GOLD.r, GOLD.g, GOLD.b, 0.16))
			cv.draw_arc(P(panel.position.x + 22 + 15, y), 15 * s, 0, TAU, 36,
				Color(GOLD.r, GOLD.g, GOLD.b, 0.5), 1.0 * s, true)
			_text(panel.position.x + 22 + 15, y, "◆", 11, GOLD_LIGHT)
			_text_left(panel.position.x + 22 + 30 + 9, y, sec[0], 18, GOLD_LIGHT)
		y += 26
		for line in sec[1]:
			var lines := _wrap(line, 15, pw - 44 - 17)
			for ln in lines:
				if y > panel.position.y + 50 and y < panel.position.y + ph - 70:
					_text_left(panel.position.x + 22, y, "◆", 9, GOLD)
					_text_left(panel.position.x + 22 + 17, y, ln, 15,
						Color(CREAM.r, CREAM.g, CREAM.b, 0.92))
				y += 21
			y += 3
		y += 12
	var btn_w := 54 * 2 + _text_w("知道了", 17)
	var br := Rect2((wp - btn_w) / 2, panel.position.y + ph - 16 - 46, btn_w, 46)
	_navy_gold_btn(br, true)
	_text(br.get_center().x, br.get_center().y, "知道了", 17,
		Color(0.25, 0.15, 0.0))
	_add_btn("close_overlay", br)


func _draw_changelog() -> void:
	cv.draw_rect(R(0, 0, wp, hp), Color(0, 0, 0, 0.62))
	var pw := minf(680.0, wp - 56)
	var ph := hp - 32
	var panel := Rect2((wp - pw) / 2, (hp - ph) / 2, pw, ph)
	_grad_rect(panel, NAVY_LIGHT, NAVY_DEEP, 26)
	_rrect(panel, Color(0, 0, 0, 0), GOLD, 2.4, 26)
	_rrect(panel.grow(-6), Color(0, 0, 0, 0),
		Color(GOLD.r, GOLD.g, GOLD.b, 0.45), 1, 20)
	for corner in [Vector2(14, 14), Vector2(pw - 14, 14),
			Vector2(14, ph - 14), Vector2(pw - 14, ph - 14)]:
		_text(panel.position.x + corner.x, panel.position.y + corner.y,
			"◆", 13, GOLD_LIGHT)
	# header：大小王小牌42倾斜 + 标题26 + 副标题13.5
	var hy := panel.position.y + 18 + 30
	for side in [-1, 1]:
		var c := Vector2(panel.get_center().x + side * (pw / 2 - 30 - 21), hy)
		cv.draw_set_transform(c * s, deg_to_rad(11.0 * side), Vector2.ONE)
		_draw_card(Rect2(-21, -29.8, 42, 59.6),
			"大王" if side > 0 else "小王", "", 1.0, true)
		cv.draw_set_transform(Vector2.ZERO, 0.0, Vector2.ONE)
	_text(panel.get_center().x, hy - 12, "更新日志", 26, GOLD_LIGHT)
	_text(panel.get_center().x, hy + 14, "一起来掼蛋 · " + APP_VERSION, 13.5,
		Color(CREAM.r, CREAM.g, CREAM.b, 0.85))
	# V1.0 条目（Hayden 定稿，一句）：金胶囊版本标题 + 条目，
	# 排版照 iOS 日志页 versionSection/itemRow
	var sec_y := hy + 52
	var cap_w := _text_w("v1.0", 14) + 24
	var cap := Rect2(panel.position.x + 30, sec_y - 11, cap_w, 22)
	_grad_rect(cap, GOLD_LIGHT, GOLD, 11)
	_rrect(cap, Color(0, 0, 0, 0), GOLD_LIGHT, 1, 11)
	_text(cap.get_center().x, cap.get_center().y, "v1.0", 14,
		Color(0.35, 0.20, 0.0))
	var cur_x := cap.position.x + cap_w + 8
	_text_left(cur_x, sec_y, "当前版本", 12, GOLD_LIGHT)
	var line_x := cur_x + _text_w("当前版本", 12) + 8
	cv.draw_line(Vector2(line_x * s, sec_y * s),
		Vector2((panel.position.x + pw - 30) * s, sec_y * s),
		Color(GOLD.r, GOLD.g, GOLD.b, 0.55), 1.2 * s, true)
	# 表情单独放大绘制（彩色位图字形同字号偏小），文案一字不改
	var item_y := sec_y + 38
	cv.draw_string(emoji_font,
		Vector2((panel.position.x + 30) * s, (item_y + 7) * s),
		"🎉", HORIZONTAL_ALIGNMENT_LEFT, -1, int(round(21 * s)),
		Color.WHITE)
	_text_left(panel.position.x + 30 + 27, item_y,
		"一起来掼蛋 V1.0 首发", 16, CREAM)
	var btn_w := 58 * 2 + _text_w("关闭", 18)
	var br := Rect2((wp - btn_w) / 2, panel.position.y + ph - 18 - 46, btn_w, 46)
	_navy_gold_btn(br, true)
	_text(br.get_center().x, br.get_center().y, "关闭", 18,
		Color(0.25, 0.15, 0.0))
	_add_btn("close_overlay", br)


func _draw_lan() -> void:
	cv.draw_rect(R(0, 0, wp, hp), Color(0, 0, 0, 0.55))
	var pw := minf(560.0, wp - 56)
	var ph := 250.0
	var panel := Rect2((wp - pw) / 2, (hp - ph) / 2, pw, ph)
	_grad_rect(panel, NAVY_LIGHT, NAVY_DEEP, 22)
	_rrect(panel, Color(0, 0, 0, 0), GOLD, 1.8, 22)
	_panel_header(panel, "局域网联机")
	_text(panel.get_center().x, panel.position.y + 110,
		"同 WiFi · AI 补位", 17, GOLD_LIGHT)
	_text(panel.get_center().x, panel.position.y + 142,
		"下一阶段接入：同 WiFi 建房、AI 补位，与现版互通", 13.5,
		Color(CREAM.r, CREAM.g, CREAM.b, 0.85))
	var btn_w := 58 * 2 + _text_w("关闭", 18)
	var br := Rect2((wp - btn_w) / 2, panel.position.y + ph - 18 - 46, btn_w, 46)
	_navy_gold_btn(br, true)
	_text(br.get_center().x, br.get_center().y, "关闭", 18,
		Color(0.25, 0.15, 0.0))
	_add_btn("close_overlay", br)
