extends Control
## 一起来掼蛋 V1.1.3（修复APP启动方向、首页陀螺仪）
const APP_VERSION := "V1.1.3"
## 以 iOS v2.1.8 源码为唯一参照：坐标系直接用 iOS pt（基准 956×440
## 横屏，iPhone 16 Pro Max 逻辑分辨率），源码常量原样搬入，绘制时乘缩放 s。
## Swift 的 w/h 是安全区尺寸（838×419），这里 wp/hp 为全屏 pt，
## 公式用 safe_m（左右岛边距）/safe_b（底部 Home 条边距）换算到安全区。规则/AI 在 engine.gd，
## 声音/424 条语音在 sound.gd。液态玻璃只能毛玻璃仿、字体为思源黑体。
# 更新检测数据源（依次尝试，任一成功即判定），全部查仓库根
# version.json、不限流。不要用 api.github.com：未认证请求按出口 IP
# 限流，共享出口 IP 会直接 rate limit exceeded（Hayden 实测没弹窗）。
# 1) GitHub Pages 的 version.json（主数据源，github.io 国内相对好连；
#    需 Pages 部署时把仓库根 version.json 一并发布到站点根目录）
# 2) jsDelivr CDN 镜像仓库 version.json（国内好连；分支缓存可能滞后，
#    发新版后可 purge 刷新）
# 3) raw.githubusercontent 仓库 version.json（最后兜底）
# 每发新版必须同步更新仓库根 version.json 的 version/notes/url。
const UPDATE_SOURCES := [
	"https://qianboss1337.github.io/guan-dan/version.json",
	"https://cdn.jsdelivr.net/gh/qianboss1337/guan-dan@main/version.json",
	"https://raw.githubusercontent.com/qianboss1337/guan-dan/main/version.json",
]
const UPDATE_TIMEOUT := 15.0 # 单个数据源超时（秒），原 8 秒国内慢网不够
const UPDATE_RETRY_DELAYS := [5.0, 15.0, 30.0] # 全源失败后重试 3 次，间隔递增
const Guandan := preload("res://scripts/engine.gd")
const SoundScript := preload("res://scripts/sound.gd")
const LanScript := preload("res://scripts/lan.gd")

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
var tex_home_bgs: Array = [] # 首页背景三套：赌场牌桌/国风庭院/海边落日
var home_bg_idx := 0 # 每次冷启动随机一张，同一次运行内不变
var bg_options := [
	["oval1", "皇家深蓝"], ["oval2", "翡翠竹韵"],
	["oval3", "朱砂祥云"], ["oval4", "紫夜星河"],
	["oval5", "黑金曜石"], ["oval6", "青花瓷韵"],
	["oval7", "丝绒酒红"], ["oval8", "深海听涛"],
]
var sound: Node # GuandanSound
var tex_avatar_options: Dictionary = {}

# 设置（AppSettings 默认：音乐/音效/震动开，帧率关，大小100，方桌1）
var set_bgm := true
var set_sfx := true
var set_vib := true
var set_fps := false
var set_scale := 100.0
var set_bg := "oval1"
var set_btn_style := "guofeng" # 按钮风格：guofeng=国风金玉（默认），esport=现代电竞

var state := "home" # home / table
var overlay := "" # "" / settings / changelog / rules / lan / licenses
var launch_t := 0.0 # 启动动画 2.3s，不可跳过
var launch_done := true # Godot 标志播完进横屏入场动画，再进首页
var intro_t := 0.0 # 原启动动画横屏版约2.3s：牌扇+标题+副标题+版本，不可跳过，播完进首页
var intro_done := false
var home_enter_t := 0.0 # 入场后首页元素顺滑淡入上浮
# 方向状态机：locked=锁左横屏（启动默认，用户不主动翻右永不解锁）
# unlocking=已切 sensor 等界面翻到右横屏确认；unlocked=右横屏自由态，
# 持续左姿态才重新锁左。竖屏/过渡姿态任何状态都不触发切换。
var orient_state := "locked"
var orient_intent_t := 0.0 # 主动翻转意图持续计时（防误判）
var orient_unlock_t := 0.0 # 解锁后等界面翻转确认计时
var orient_lock_poll := 0.0 # 锁定期间周期重申间隔计时
var orient_diag_log := "boot" # 临时诊断：最近一次状态切换（真机录屏读数用，定符号后删）
var W := 1912.0 # 物理像素
var H := 880.0
var s := 2.0 # px per pt
var wp := 956.0 # pt 宽（全屏）
var hp := 440.0 # pt 高（全屏）
var time := 0.0
var buttons: Array = []
var particles: Array = [] # 金色粒子（漂浮牌拖动/特效）
var rng := RandomNumberGenerator.new()
var fps_value := 60
var fps_smooth := 60.0
var batt_percent := -1 # -1 未知（只画电池外框，照 iOS 模拟器行为）
var batt_charging := false
var net_online := true
var status_poll_t := 0.0
var safe_m := 0.0 # 安全区左右对称边距 pt（灵动岛侧）
var safe_b := 0.0 # 安全区底部边距 pt（Home 指示条）
var seen_version := ""
var announce_show := false
var announce_t := 0.0
var announce_wait := -1.0
var update_seen_tag := "" # 已提示过的新版本号，同版本只提示一次
var update_checked := false
var update_wait := 0.0
var update_pending := false
var update_show := false
var update_t := 0.0
var update_tag := ""
var update_notes := ""
var update_url := ""
var update_inflight := false # 有请求在飞
var update_manual := false # 本轮是设置页手动检查（忽略已提示记录、显示结果）
var update_attempt := 0 # 本轮已重试次数（上限 UPDATE_RETRY_DELAYS.size()）
var update_source_idx := 0 # 本轮正在试第几个数据源
var update_retry_wait := -1.0 # >=0 时倒计时后重试整轮
var update_status := "" # 设置页显示：checking / latest / failed / newer
var update_last_start_ms := 0 # 上轮开始时刻，回前台重查节流用
var overlay_t := 1.0
var overlay_closing := false
var settlement_scroll := 0.0
var quick_note := ""
var quick_note_until := 0.0
var sel_lift: Array = []

# 首页漂浮牌
var float_cards: Array = []
var gyro_base := Vector3.ZERO # 陀螺仪相对校准零点（进首页时姿态）
var gyro_calibrated := false
var gyro_was_home := false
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
var ai_timer := 0.0
var current_seat := 0
var played: Dictionary = {}
var pass_flag: Dictionary = {}
var combo_name: Dictionary = {}
var counts := [27, 27, 27, 27]
var names := ["你", "大壮", "阿哲", "小花"] # GameState 默认名
var broadcast := ""
var hint_step := 0
var trustee := false
var grouped := false
var first_mark_seat := 0
var fx_t := -1.0 # 牌型特效计时
var fx_text := ""
var fx_count := 4
var fx_kind := ""
var fx_suit := ""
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
var deal_prev_t := 0.0 # 发牌音效/计数调度：上一帧 deal_t，跨时刻触发
# 局域网联机状态（主机坐标；客人侧 net_human_seats 为旋转后座位）
var lan: Node = null
var net_role := "none" # none / host / guest
var net_human_seats: Array = []
var net_trustee_seats: Array = []
var net_my_seat := 0
var avatar_keys := ["self", "male1", "male2", "female1"]
var net_event_seq := 0
var last_net_event: Dictionary = {}
var net_voice_seq := 0
var recent_net_voices: Array = []
var settlement_info: Dictionary = {}
var guest_last_event_seq := 0
var guest_last_voice_seq := 0
var guest_deal_seq := -1
var deal_seq_counter := 0
var pending_guest_snapshot: Dictionary = {}
var guest_deal_started_msec := 0
var guest_alarm_seats: Dictionary = {}
var net_selftest_fast := false
var lan_nick_input: LineEdit = null
var lan_ip_input: LineEdit = null
var press_group_col := -1
var press_card_idx := -1
var press_group_was_all := false
var press_group_visited: Dictionary = {}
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
var licenses_scroll := 0.0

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
var shot_freeze := false # 截图模式冻结发牌时钟，截中途时刻
var shot_web := false # 截图模式模拟网页版（隐藏局域网联机入口/规则章）


func _is_web() -> bool:
	return OS.has_feature("web") or shot_web


func _web_portrait() -> bool:
	# 网页版只能横屏：竖屏窗口显示旋转提示页，转横屏后正常进游戏。
	# App 版全程横屏锁定，不走这条。
	return _is_web() and W < H


func _open_url(url: String) -> void:
	# 网页版 OS.shell_open 走 window.open，但 Godot 输入事件经主循环队列
	# 分发、不在浏览器点击手势调用栈内，新标签会被弹窗拦截器挡掉。
	# 改用 JS 同步 window.open，被拦截（返回 null）时同页跳转兜底，保证必达。
	if OS.has_feature("web") and Engine.has_singleton("JavaScriptBridge"):
		var js: Object = Engine.get_singleton("JavaScriptBridge")
		js.eval("var w = window.open('%s', '_blank'); if (!w) { window.location.href = '%s'; }" % [url, url])
	else:
		OS.shell_open(url)


func _force_left_landscape() -> void:
	# 锁定左横屏（手机顶部向左倒、灵动岛在左 = LandscapeRight）。
	# Godot iPhone 映射反直觉：SCREEN_REVERSE_LANDSCAPE -> MaskLandscapeRight
	# （单向锁定），SCREEN_LANDSCAPE -> MaskLandscapeLeft（往右翻），
	# SCREEN_SENSOR_LANDSCAPE -> MaskLandscape（双向，系统按传感器选边）。
	# 工程方向设 sensor，运行时 screen_set_orientation 才生效。
	# 锁定一直保持，用户不主动翻右永不解锁（见 _orient_tick）。
	if OS.has_feature("web"):
		return
	DisplayServer.screen_set_orientation(DisplayServer.SCREEN_REVERSE_LANDSCAPE)
	if Engine.has_singleton("Orientation"):
		var o: Object = Engine.get_singleton("Orientation")
		if o.has_method("lock_landscape_right"):
			o.lock_landscape_right()
		else:
			o.force_landscape_right()


func _release_orientation() -> void:
	# 用户持续右横屏姿态（主动翻右意图）确认后才切 sensor 放开
	if OS.has_feature("web"):
		return
	if Engine.has_singleton("Orientation"):
		var o: Object = Engine.get_singleton("Orientation")
		if o.has_method("unlock_orientation"):
			o.unlock_orientation()
	DisplayServer.screen_set_orientation(DisplayServer.SCREEN_SENSOR_LANDSCAPE)


static func _orient_posture(g: Vector3, interface_right: bool) -> String:
	# Godot iOS 重力是「按界面方向调整」过的（godot_view.mm handleMotion）：
	# 界面 LandscapeRight（岛在左）时 g=(raw.y,-raw.x)；LandscapeLeft 时
	# g=(-raw.y,raw.x)。raw 为设备坐标重力（竖屏 raw=(0,-9.8)，
	# 顶部向左 raw=(-9.8,0)，顶部向右 raw=(9.8,0)）。代入得：
	# 界面岛左：左姿态 g.y≈+9.8 / 右姿态 g.y≈-9.8 / 竖屏 g.x≈-9.8
	# 界面岛右：右姿态 g.y≈+9.8 / 左姿态 g.y≈-9.8 / 竖屏 g.x≈+9.8
	# 旧代码用 |g.x|>5 判「已横屏」实为竖屏误判，正是左→右→左根因。
	if g.length() < 1.0:
		return "unknown" # 无传感器（桌面/网页）
	if g.y > 6.0:
		return "left" if interface_right else "right"
	if g.y < -6.0:
		return "right" if interface_right else "left"
	if interface_right and g.x < -6.0:
		return "portrait"
	if not interface_right and g.x > 6.0:
		return "portrait"
	return "transition"


func _orient_tick(delta: float, g: Vector3) -> void:
	# 方向状态机（启动动画播完后每帧调用，任意页面）：
	# locked：周期重申锁左；仅持续右姿态 0.35s（主动翻右）才解锁。
	# unlocking：等重力符号确认界面已翻到岛右（右姿态 g.y 转正），
	#   1.2s 未确认也进 unlocked（sensor 已接管，不再拉回左）。
	# unlocked：持续左姿态 0.35s 重新锁左；竖屏不触发任何切换，
	#   sensor 只支持双横屏，竖屏保持当前横屏不误翻。
	match orient_state:
		"locked":
			orient_lock_poll -= delta
			if orient_lock_poll <= 0.0:
				orient_lock_poll = 0.25
				_force_left_landscape()
			if _orient_posture(g, true) == "right":
				orient_intent_t += delta
				if orient_intent_t >= 0.35:
					orient_intent_t = 0.0
					orient_unlock_t = 0.0
					orient_state = "unlocking"
					orient_diag_log = "t=%.1f locked>unlocking g=(%.1f,%.1f)" % [time, g.x, g.y]
					gyro_calibrated = false # 界面翻转后重力符号变，陀螺仪重校准
					_release_orientation()
			else:
				orient_intent_t = 0.0
		"unlocking":
			orient_unlock_t += delta
			if _orient_posture(g, false) == "right" or orient_unlock_t >= 1.2:
				orient_state = "unlocked"
				orient_diag_log = "t=%.1f unlocking>unlocked g=(%.1f,%.1f)" % [time, g.x, g.y]
				orient_intent_t = 0.0
		"unlocked":
			if _orient_posture(g, false) == "left":
				orient_intent_t += delta
				if orient_intent_t >= 0.35:
					orient_intent_t = 0.0
					orient_lock_poll = 0.0
					orient_state = "locked"
					orient_diag_log = "t=%.1f unlocked>locked g=(%.1f,%.1f)" % [time, g.x, g.y]
					gyro_calibrated = false
					_force_left_landscape()
			else:
				orient_intent_t = 0.0


func _init() -> void:
	_force_left_landscape()


func _ready() -> void:
	Engine.max_fps = 120 # 120Hz：上限设 120 驱动 CADisplayLink preferredFrameRateRange，配合 plist CADisableMinimumFrameDurationOnPhone（0 时 iOS 只给 60）
	rng.randomize()
	_force_left_landscape()
	_init_status()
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
		"male3": load("res://assets/avatar_male3.png"),
		"male4": load("res://assets/avatar_male4.png"),
		"female1": load("res://assets/avatar_female1.png"),
		"female2": load("res://assets/avatar_female2.png"),
		"female3": load("res://assets/avatar_female3.png"),
		"female4": load("res://assets/avatar_female4.png"),
	}
	tex_avatars = [tex_avatar_options["self"], tex_avatar_options["male1"],
		tex_avatar_options["male2"], tex_avatar_options["female1"]]
	for o in bg_options:
		var fname: String = "TableBg" + o[0].capitalize().replace(" ", "") + ".jpg"
		tex_bgs[o[0]] = load("res://assets/" + fname)
	tex_home_bgs = [load("res://assets/HomeBg1.jpg"),
		load("res://assets/HomeBg2.jpg"), load("res://assets/HomeBg4.jpg")]
	home_bg_idx = rng.randi_range(0, tex_home_bgs.size() - 1)
	sound = SoundScript.new()
	sound.setup(self)
	sound.set_bgm(set_bgm)
	sound.set_sfx(set_sfx)
	sound.set_vib(set_vib)
	lan = LanScript.new()
	lan.setup(self, self)
	_make_lan_inputs()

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
		intro_done = shot_mode != "intro"
		home_enter_t = 1.0
		if shot_mode == "intro":
			intro_t = 1.6 # 启动动画中段截图：牌扇已展开、标题显现
		seen_version = APP_VERSION
		rng.seed = 20261213
		if shot_mode == "floatright":
			# 漂浮牌拖到右半屏自查：多张牌放在右半屏任意位置
			var spots := [Vector2(0.62, 0.22), Vector2(0.78, 0.45), Vector2(0.90, 0.25), Vector2(0.68, 0.78), Vector2(0.88, 0.82)]
			for i in mini(spots.size(), float_cards.size()):
				float_cards[i]["rel"] = spots[i]
				float_cards[i]["placed"] = false
		if shot_mode in ["tableui", "tablebtn", "tablebtnA", "tablebtnB"]:
			set_btn_style = {"tablebtnA": "guofeng",
				"tablebtnB": "esport"}.get(shot_mode, "guofeng")
			# UI 对照截图：理牌列 + 己方回合操作组 + 右家出牌/左家不出，
			# 与正式版截图同状态逐项核对位置（安全区在 _process 模拟）
			set_bg = "oval3"
			_start_game("full")
			_finish_deal()
			_sort_toggle()
			broadcast = "石头 不出"
			first_mark_seat = 0
			played[3] = [_card("A", "♠"), _card("A", "♣"), _card("A", "♥"),
				_card("J", "♠"), _card("J", "♣")]
			combo_name[3] = "三带二"
			pass_flag[1] = true
			last_play = {"seat": 3, "cards": played[3],
				"info": Guandan.classify(played[3], round_level)}
			counts[3] = 22
			_begin_turn(0)
			if shot_mode in ["tablebtn", "tablebtnA", "tablebtnB"]:
				# 按钮风格截图：跟一张小牌，操作组三按钮同款同色且都可用
				played[3] = [_card("3", "♣")]
				combo_name[3] = "单张"
				last_play = {"seat": 3, "cards": played[3],
					"info": Guandan.classify(played[3], round_level)}
				pass_flag.clear()
				counts[3] = 26
				first_mark_seat = 3
				broadcast = names[3] + " 出 3"
				selected[selected.size() - 1] = true
		elif shot_mode in ["tableclock", "tableclock1", "tableclock3"]:
			# AI 回合截图：核对倒计时位置（对家徽章正下方、左右家侧边）不切边不重叠
			set_bg = "oval3"
			_start_game("full")
			_finish_deal()
			broadcast = "小月 不出"
			var clock_seat: int = {"tableclock": 2, "tableclock1": 1,
				"tableclock3": 3}[shot_mode]
			_begin_turn(clock_seat)
			# 长气泡与侧边倒计时同屏，核对不重叠
			_set_bubble(clock_seat, "接风，天王炸，我出完了，头游！")
			ai_thinking_seat = -1
			ai_has_pending = false
		elif shot_mode.begins_with("table"):
			if shot_mode.length() > 5:
				set_bg = "oval" + shot_mode.substr(5)
			_start_game("full")
			_finish_deal()
		elif shot_mode in ["settings", "settings0"]:
			overlay = "settings"
			overlay_t = 1.0
			settings_scroll = 0.0 if shot_mode == "settings0" else 99999.0
		elif shot_mode in ["homebg1", "homebg2", "homebg4"]:
			# 首页背景三套截图：1赌场牌桌/2国风庭院/4海边落日
			home_bg_idx = {"homebg1": 0, "homebg2": 1, "homebg4": 2}[shot_mode]
		elif shot_mode == "homefloat":
			# 漂浮牌初始分布截图：0.4 秒即截，看初始位置不看飘后
			home_bg_idx = 1
		elif shot_mode in ["homebtnA", "homebtnB", "homewebA", "homewebB"]:
			# 首页按钮风格截图：A国风金玉 / B现代电竞（web 版含下载横幅）
			set_btn_style = "esport" if shot_mode.ends_with("B") else "guofeng"
			shot_web = shot_mode.begins_with("homeweb")
		elif shot_mode in ["licenses", "licensesbottom", "licenseshome"]:
			overlay = "licenses"
			overlay_t = 1.0
			licenses_scroll = 99999.0 if shot_mode == "licensesbottom" else 0.0
		elif shot_mode == "changelog":
			overlay = "changelog"
			overlay_t = 1.0
		elif shot_mode == "rules":
			overlay = "rules"
			overlay_t = 1.0
		elif shot_mode == "ruleslan":
			# 规则页滚动到底截图（局域网联机章）
			overlay = "rules"
			overlay_t = 1.0
			rules_scroll = maxf(0.0, _rules_content_h()
				- (_safe_h() - 36 - 62 - 78))
		elif shot_mode == "lan":
			if lan.nickname == "":
				lan.nickname = "小明"
			overlay = "lan"
			overlay_t = 1.0
		elif shot_mode in ["lanempty", "lanai", "lanfull"]:
			# 大厅座位三状态截图：空座+添加按钮 / 已加 AI / 满座可开始
			lan.nickname = "小明"
			lan.create_room()
			if shot_mode in ["lanai", "lanfull"]:
				lan.host_add_ai(1)
			if shot_mode == "lanfull":
				lan.host_add_ai(2)
				lan.host_add_ai(3)
			overlay = "lan"
			overlay_t = 1.0
		elif shot_mode == "announce":
			announce_show = true
			announce_t = 1.0
		elif shot_mode in ["update", "updateA", "updateB"]:
			# 新版本提示弹窗风格截图：A国风金玉 / B现代电竞
			set_btn_style = "esport" if shot_mode.ends_with("B") else "guofeng"
			update_checked = true
			update_tag = "V9.9.9"
			update_notes = "🖼️ 加入了3套首页主题\n🛠️ 本次更新修复了一些已知bug"
			update_url = "https://github.com/qianboss1337/guan-dan/releases/latest"
			update_show = true
			update_t = 1.0
		elif shot_mode == "tribute":
			_start_game("full")
			_finish_deal()
			phase = "tribute"
			tribute_t = 0.8
			tribute_note = "小明 进贡给 你，你 还贡一张小牌，进贡的人先出"
		elif shot_mode in ["sflush", "steel", "pairseq", "jokerbomb", "straight"]:
			_start_game("full")
			_finish_deal()
			fx_kind = {"sflush": "sflush", "steel": "trioSeq",
				"pairseq": "pairSeq", "jokerbomb": "jokerBomb",
				"straight": "straight"}[shot_mode]
			fx_text = {"sflush": "同花顺", "steel": "钢板",
				"pairseq": "三连对", "jokerbomb": "天王炸",
				"straight": "顺子"}[shot_mode]
			fx_suit = "heart"
			fx_count = 5
			fx_t = 0.45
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
		elif shot_mode.begins_with("deal"):
			# 发牌中途截图：deal06/deal14/deal20/deal25 = 0.6/1.4/2.0/2.5 秒
			_start_game("full")
			deal_t = float(shot_mode.substr(4)) / 10.0
			deal_prev_t = deal_t
			shot_freeze = true
			_update_deal_counts()
		elif shot_mode == "settlement":
			_start_game("quick")
			_finish_deal()
			finished = [0, 2, 1, 3]
			_settle()
			phase = "settlement"
			settlement_scroll = 0.0
			settle_delay = -1.0
		elif shot_mode == "homeweb":
			# 网页版首页截图：无局域网联机入口，显示下载 App 提示横幅
			shot_web = true
		elif shot_mode == "rotateweb":
			# 网页版竖屏截图：旋转提示页（配合竖屏 --resolution）
			shot_web = true
			time = 0.55 # 手机图标转到一半的角度
		elif shot_mode == "apptip":
			# 网页版下载 App 说明面板截图
			shot_web = true
			overlay = "apptip"
			overlay_t = 1.0
		elif shot_mode == "rulesweb":
			# 网页版规则页截图：滚动到底，无局域网联机章
			shot_web = true
			overlay = "rules"
			overlay_t = 1.0
			rules_scroll = maxf(0.0, _rules_content_h()
				- (_safe_h() - 36 - 62 - 78))
	if shot_mode != "":
		# 仅截图模式才设定时退出；普通运行设了会在 0.4s 后 quit()，
		# 网页版主循环停止、画面冻在启动动画半空（V1.1 网页卡死根因）
		shot_t = 3.4 if shot_mode in ["home", "homeweb", "homebtnA",
			"homebtnB", "homewebA", "homewebB", "homebg1", "homebg2",
			"homebg4", "floatright"] else 0.4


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


func _random_wander() -> Vector2:
	# 漂浮牌漫游目标：全屏随机，但不落在人物脸和右半屏按钮区，
	# 保证长期飘动覆盖左右全屏、不聚在一边
	for i in 24:
		var p := Vector2(rng.randf_range(0.05, 0.97),
			rng.randf_range(0.10, 0.90))
		if p.x > 0.10 and p.x < 0.32 and p.y < 0.48:
			continue # 人物脸
		if p.x > 0.54 and p.x < 0.93 and p.y > 0.24 and p.y < 0.93:
			continue # 标题/模式卡/联机/规则设置按钮区
		return p
	return Vector2(0.47, 0.55)


func _init_float_cards() -> void:
	# 漂浮牌初始全屏分散：左 5 右 4，避开人物脸（左上）与按钮文字区；
	# 之后按各自漫游目标全屏飘，不聚左
	var specs := [
		["大王", "", 0.38, 0.16, -14.0],
		["A", "♠", 0.07, 0.72, 10.0],
		["K", "♥", 0.56, 0.12, 13.0],
		["小王", "", 0.95, 0.88, -10.0],
		["Q", "♦", 0.47, 0.55, 8.0],
		["J", "♣", 0.96, 0.42, -7.0],
		["10", "♥", 0.54, 0.92, -6.0],
		["9", "♠", 0.24, 0.90, 7.0],
		["8", "♦", 0.07, 0.42, 5.0],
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
			"wander": _random_wander(),
			"wander_t": rng.randf_range(6.0, 12.0),
		})


# ---------------- 坐标/绘制工具（全部 pt） ----------------

func P(x: float, y: float) -> Vector2:
	return Vector2(x * s, y * s)


func PV(v: Vector2) -> Vector2:
	return v * s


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


# 对局按钮统一风格：深蓝玻璃底 + 金色渐变描边 + 顶部高光 + 柔和阴影；
# primary=金色渐变填充深字（出牌/托管中/无牌可管的不出），
# active=玻璃底金边外发光（有同花顺的花色），dim=去饱和灰蓝（禁用/无同花顺），
# normal=玻璃底金边。按下缩小 0.96 并下沉 1pt、整体变暗。
func _btn_fg(variant: String, enabled: bool = true) -> Color:
	# 按钮文字/图标色随预览风格走，现有风格保持原样
	match set_btn_style:
		"guofeng":
			if variant == "primary":
				return Color(1.0, 0.93, 0.78)
			return Color(0.98, 0.88, 0.62, 1.0 if enabled else 0.45)
		"esport":
			if variant == "primary":
				return Color.WHITE
			return Color(0.75, 0.95, 1.0, 1.0 if enabled else 0.45)
		_:
			if variant == "primary":
				return Color(0.25, 0.15, 0.0)
			return Color(GOLD_LIGHT.r, GOLD_LIGHT.g, GOLD_LIGHT.b,
				1.0 if enabled else 0.45)


func _cut_poly(r: Rect2, cut: float) -> PackedVector2Array:
	# 斜切角多边形（左上/右下切角），电竞风
	var p := r.position
	var e := r.position + r.size
	return PackedVector2Array([
		P(p.x + cut, p.y), P(e.x, p.y), P(e.x, e.y - cut),
		P(e.x - cut, e.y), P(p.x, e.y), P(p.x, p.y + cut),
		P(p.x + cut, p.y)])


func _game_btn_preview(r: Rect2, variant: String,
		pressed: bool, alpha: float) -> void:
	var rect := r
	if pressed:
		rect = Rect2(r.get_center() - r.size * 0.48 + Vector2(0, 1),
			r.size * 0.96)
		alpha *= 0.88
	var dim := variant == "dim"
	if set_btn_style == "guofeng":
		# A 国风金玉：玉石绿底+金边双线+云纹角饰，主按钮朱红
		_rrect(Rect2(rect.position + Vector2(0, 3), rect.size),
			Color(0, 0, 0, 0.45 * alpha), Color(0, 0, 0, 0), 0, 10)
		_grad_rect(rect, _a(GOLD_LIGHT, alpha), _a(GOLD_DARK, alpha), 10)
		var inner := rect.grow(-2.0)
		match variant:
			"primary":
				_grad_rect(inner, _a(Color(0.80, 0.18, 0.10), alpha),
					_a(Color(0.52, 0.07, 0.05), alpha), 8)
			"dim":
				_grad_rect(inner, _a(Color(0.20, 0.26, 0.23), alpha),
					_a(Color(0.11, 0.15, 0.13), alpha), 8)
			_:
				_grad_rect(inner, _a(Color(0.07, 0.38, 0.28), alpha),
					_a(Color(0.02, 0.20, 0.15), alpha), 8)
		# 内细金线
		_rrect(inner.grow(-3.0), Color(0, 0, 0, 0),
			Color(0.98, 0.82, 0.45, (0.35 if dim else 0.65) * alpha), 1.0, 6)
		# 云纹角饰：四角小卷云弧
		var cc := Color(0.98, 0.82, 0.45, (0.4 if dim else 0.9) * alpha)
		for corner in [rect.position + Vector2(9, 9),
				rect.position + Vector2(rect.size.x - 9, 9),
				rect.position + Vector2(9, rect.size.y - 9),
				rect.position + rect.size - Vector2(9, 9)]:
			cv.draw_arc(P(corner.x, corner.y), 4.5 * s, 0, TAU * 0.78, 20,
				cc, 1.6 * s, true)
			cv.draw_arc(P(corner.x, corner.y), 2.0 * s, 0, TAU * 0.78, 14,
				cc, 1.3 * s, true)
	else:
		# B 现代电竞：深色底+斜切角+霓虹蓝紫光边，主按钮蓝紫渐变发光
		var cut := minf(14.0, rect.size.y * 0.32)
		var neon := Color(0.20, 0.85, 1.0) # 青蓝
		var violet := Color(0.72, 0.30, 1.0) # 紫
		if variant == "primary":
			for grow in [8.0, 4.0]:
				cv.draw_colored_polygon(_cut_poly(rect.grow(grow), cut + grow),
					Color(violet.r, violet.g, violet.b,
						(0.14 if grow > 4.0 else 0.26) * alpha))
		elif variant == "active":
			cv.draw_colored_polygon(_cut_poly(rect.grow(3.5), cut + 3.5),
				Color(neon.r, neon.g, neon.b, 0.30 * alpha))
		cv.draw_colored_polygon(_cut_poly(
			Rect2(rect.position + Vector2(0, 3), rect.size), cut),
			Color(0, 0, 0, 0.5 * alpha))
		var edge := Color(0.35, 0.38, 0.48) if dim else \
			(violet if variant == "primary" else neon)
		cv.draw_colored_polygon(_cut_poly(rect, cut), _a(edge, alpha))
		var inner2 := rect.grow(-1.8)
		if variant == "primary":
			# 蓝紫斜渐变近似：上青下紫两段
			cv.draw_colored_polygon(_cut_poly(inner2, cut - 1.8),
				_a(Color(0.45, 0.16, 0.85), alpha))
			var ip := inner2.position
			var ie := inner2.position + inner2.size
			var mid_y := ip.y + inner2.size.y * 0.55
			cv.draw_colored_polygon(PackedVector2Array([
				P(ip.x + cut - 1.8, ip.y), P(ie.x, ip.y), P(ie.x, mid_y),
				P(ip.x, mid_y), P(ip.x, ip.y + cut - 1.8),
				P(ip.x + cut - 1.8, ip.y)]),
				_a(Color(0.05, 0.45, 0.95, 0.85), alpha))
		elif dim:
			cv.draw_colored_polygon(_cut_poly(inner2, cut - 1.8),
				_a(Color(0.10, 0.11, 0.16), alpha))
		else:
			cv.draw_colored_polygon(_cut_poly(inner2, cut - 1.8),
				_a(Color(0.05, 0.07, 0.16), alpha))
		# 斜切 accent 短线（右下）
		var e := rect.position + rect.size
		cv.draw_line(P(e.x - cut - 10, e.y - 1.8), P(e.x - 1.8, e.y - cut + 8),
			_a(edge, alpha), 2.2 * s, true)


func _home_btn(r: Rect2, prominent: bool = false,
		pressed: bool = false) -> void:
	# 首页按钮跟随设置按钮风格，与局内同一绘制：国风金玉=玉石绿金边云纹
	# （完整对局主卡朱红突出），现代电竞=深色斜切霓虹青光边（主卡蓝紫渐变）。
	# 布局尺寸/点击区不变，只换绘制。
	_game_btn_preview(r, "primary" if prominent else "normal", pressed, 1.0)


func _home_fg(prominent: bool = false, alpha: float = 1.0) -> Color:
	var c := _btn_fg("primary" if prominent else "normal")
	return Color(c.r, c.g, c.b, c.a * alpha)


func _game_btn(r: Rect2, variant: String = "normal",
		pressed: bool = false, alpha: float = 1.0) -> void:
	if set_btn_style != "":
		_game_btn_preview(r, variant, pressed, alpha)
		return
	var rect := r
	if pressed:
		rect = Rect2(r.get_center() - r.size * 0.48 + Vector2(0, 1),
			r.size * 0.96)
		alpha *= 0.88
	var radius := rect.size.y / 2.0 # 胶囊形大弧度
	var dim := variant == "dim"
	# 立体浮雕：底部深色厚边 + 柔和阴影
	_rrect(Rect2(rect.position + Vector2(0, 4), rect.size),
		Color(0, 0, 0, 0.42 * alpha), Color(0, 0, 0, 0), 0, radius)
	_rrect(Rect2(rect.position + Vector2(0, 2.5), rect.size),
		_a(GOLD_DARK if variant == "primary" else Color(0.02, 0.04, 0.10),
			alpha), Color(0, 0, 0, 0), 0, radius)
	# 主按钮金色光环（多层扩散）/ 激活态外发光
	if variant == "primary":
		for grow in [9.0, 6.0, 3.0]:
			_rrect(rect.grow(grow),
				Color(1.0, 0.78, 0.25, (0.10 + (9.0 - grow) * 0.035) * alpha),
				Color(0, 0, 0, 0), 0, radius + grow)
	elif variant == "active":
		_rrect(rect.grow(3.0),
			Color(GOLD.r, GOLD.g, GOLD.b, 0.32 * alpha),
			Color(0, 0, 0, 0), 0, radius + 3.0)
	# 金色渐变描边：整块金渐变打底，内层玻璃底内缩 1.5 露出渐变边
	if dim:
		_grad_rect(rect, _a(Color(0.42, 0.45, 0.50), alpha),
			_a(Color(0.26, 0.28, 0.33), alpha), radius)
	else:
		_grad_rect(rect, _a(GOLD_LIGHT, alpha), _a(GOLD_DARK, alpha), radius)
	var inner := rect.grow(-1.5)
	var ir := maxf(0.0, radius - 1.5)
	match variant:
		"primary":
			_grad_rect(inner, _a(Color(1.0, 0.90, 0.55), alpha),
				_a(Color(0.93, 0.62, 0.14), alpha), ir)
		"dim":
			_grad_rect(inner, _a(Color(0.16, 0.18, 0.23, 0.92), alpha),
				_a(Color(0.09, 0.10, 0.14, 0.94), alpha), ir)
		_:
			# 深蓝玻璃：上亮下深、半透明透出牌桌
			_grad_rect(inner, _a(Color(0.13, 0.24, 0.46, 0.90), alpha),
				_a(Color(0.03, 0.08, 0.20, 0.94), alpha), ir)
	# 顶部玻璃高光带 + 内描边
	var hl := Rect2(inner.position + Vector2(radius * 0.7, 1.5),
		Vector2(inner.size.x - radius * 1.4, inner.size.y * 0.38))
	_grad_rect(hl, Color(1, 1, 1, (0.20 if variant == "primary" else 0.14) * alpha),
		Color(1, 1, 1, 0.0), hl.size.y / 2.0)
	_rrect(inner, Color(0, 0, 0, 0),
		Color(1, 1, 1, (0.10 if dim else 0.16) * alpha), 0.8, ir)


func _btn_icon(kind: String, c: Vector2, size: float, color: Color) -> void:
	# 操作组新图标：不出=叉号圆圈，提示=灯泡，出牌=牌面+箭头
	var u := size / 24.0
	match kind:
		"pass":
			cv.draw_arc(P(c.x, c.y), 9.5 * u * s, 0, TAU, 40, color, 2.4 * u * s, true)
			cv.draw_line(P(c.x - 4.5 * u, c.y - 4.5 * u),
				P(c.x + 4.5 * u, c.y + 4.5 * u), color, 2.6 * u * s, true)
			cv.draw_line(P(c.x + 4.5 * u, c.y - 4.5 * u),
				P(c.x - 4.5 * u, c.y + 4.5 * u), color, 2.6 * u * s, true)
		"hint":
			cv.draw_circle(P(c.x, c.y - 2.5 * u), 7.0 * u * s, color)
			cv.draw_circle(P(c.x - 2.2 * u, c.y - 5.0 * u), 2.0 * u * s,
				Color(1, 1, 1, 0.85 * color.a))
			_rrect(Rect2(c.x - 3.2 * u, c.y + 4.2 * u, 6.4 * u, 2.2 * u),
				color, Color(0, 0, 0, 0), 0, 1.1 * u)
			_rrect(Rect2(c.x - 2.4 * u, c.y + 7.2 * u, 4.8 * u, 2.0 * u),
				color, Color(0, 0, 0, 0), 0, 1.0 * u)
			for a in [-2.35, -1.57, -0.79]:
				var d := Vector2(cos(a), sin(a))
				cv.draw_line(P(c.x + d.x * 10.0 * u, c.y - 2.5 * u + d.y * 10.0 * u),
					P(c.x + d.x * 12.5 * u, c.y - 2.5 * u + d.y * 12.5 * u),
					color, 2.0 * u * s, true)
		"play":
			# 倾斜小牌面 + 右箭头
			var card := Rect2(c.x - 11 * u, c.y - 9 * u, 13 * u, 18 * u)
			_rrect(card, Color(1, 0.98, 0.92, color.a), color, 1.6 * u, 2.5 * u)
			_text(card.get_center().x, card.get_center().y - 3.5 * u, "A",
				10.5 * u, Color(0.75, 0.12, 0.14, color.a))
			_text(card.get_center().x, card.get_center().y + 4.0 * u, "♥",
				9.0 * u, Color(0.75, 0.12, 0.14, color.a))
			var arrow := PackedVector2Array([
				P(c.x + 4.5 * u, c.y - 5.5 * u), P(c.x + 12.5 * u, c.y),
				P(c.x + 4.5 * u, c.y + 5.5 * u)])
			cv.draw_colored_polygon(arrow, color)


func _a(c: Color, alpha: float) -> Color:
	return Color(c.r, c.g, c.b, c.a * alpha)


func _haptic(ms: int = 25) -> void:
	if sound and set_vib:
		sound.haptic(ms)


func _open_overlay(name: String) -> void:
	overlay = name
	overlay_t = 0.0
	overlay_closing = false


func _close_overlay() -> void:
	if overlay == "lan" and lan != null and not lan.in_game \
			and lan.state != "idle" and not lan.selftest_running:
		lan.leave_room() # 等待中关大厅 = 离开房间（照正式版）
	if overlay != "" and not overlay_closing:
		overlay_closing = true
		overlay_t = minf(overlay_t, 0.22)


func _maybe_announce() -> void:
	# iOS maybeShowAnnouncement：启动完+横屏+首页+无弹窗+未看过本版本，延迟0.45复核
	if announce_show or announce_wait >= 0.0:
		return
	if launch_done and wp > hp and state == "home" and overlay == "" \
			and seen_version != APP_VERSION:
		announce_wait = 0.45


func _can_play_selected() -> bool:
	if not _is_my_turn():
		return false
	var cards := _selected_cards()
	if cards.is_empty():
		return false
	if not bool(Guandan.classify(cards, round_level)["valid"]):
		return false
	if not last_play.is_empty() and int(last_play["seat"]) != 0:
		return Guandan.can_beat(cards, last_play["info"], round_level)
	return true


func _settings_metrics() -> Dictionary:
	var panel := _settings_panel()
	var iw := panel.size.x - 36.0
	var col_w := (iw - 28.0 - 24.0) / 4.0
	var thumb_h := col_w * 9.0 / 16.0
	var cell_h := thumb_h + 4.0 + 14.0
	var rows_n := int(ceil(float(bg_options.size()) / 4.0))
	var grid_h := cell_h * rows_n + 8.0 * maxf(0.0, rows_n - 1.0)
	var bg_h := 12.0 + 32.0 + 8.0 + grid_h + 12.0
	# App 版多一行「检查更新」（网页版不检测、不显示该行）
	var content_h := 4.0 + 114.0 + 10.0 + 52.0 + 10.0 + 52.0 + 10.0 \
		+ (62.0 if not _is_web() else 0.0) + bg_h + 10.0 + 30.0
	var view_h := panel.size.y - 120.0
	return {"panel": panel, "iw": iw, "col_w": col_w, "thumb_h": thumb_h,
		"cell_h": cell_h, "grid_h": grid_h, "bg_h": bg_h,
		"content_h": content_h, "view_h": view_h,
		"max_scroll": maxf(0.0, content_h - view_h)}


func _rules_content_h() -> float:
	# 与 _draw_rules 相同的累计高度（不绘制）
	var pw := minf(720.0, wp - 48)
	var total := 0.0
	for sec in _rules_sections():
		total += 26.0
		for line in sec[2]:
			total += _wrap(line, 15, pw - 44 - 17).size() * 21.0 + 3.0
		total += 12.0
	return total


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
		"person":
			cv.draw_circle(P(c.x - 3.4 * u, c.y - 3 * u), 3.2 * u * s, color)
			cv.draw_circle(P(c.x + 3.4 * u, c.y - 3 * u), 3.2 * u * s, color)
			_rrect(Rect2(c.x - 7.5 * u, c.y + 1 * u, 15 * u, 6.5 * u), color, Color(0,0,0,0), 0, 3 * u)
		"stack":
			for i in 3:
				_rrect(Rect2(c.x - 6 * u + i * 1.6 * u, c.y - 7 * u + i * 3.4 * u, 9 * u, 12 * u), Color(0,0,0,0), color, 1.5 * u, 1.6 * u)
		"sort":
			cv.draw_line(P(c.x - 3 * u, c.y - 7 * u), P(c.x - 3 * u, c.y + 6 * u), color, 1.8 * u * s, true)
			cv.draw_colored_polygon(PackedVector2Array([P(c.x - 6 * u, c.y + 2 * u), P(c.x, c.y + 2 * u), P(c.x - 3 * u, c.y + 7 * u)]), color)
			cv.draw_line(P(c.x + 3 * u, c.y + 7 * u), P(c.x + 3 * u, c.y - 6 * u), color, 1.8 * u * s, true)
			cv.draw_colored_polygon(PackedVector2Array([P(c.x, c.y - 2 * u), P(c.x + 6 * u, c.y - 2 * u), P(c.x + 3 * u, c.y - 7 * u)]), color)
		"sparkle":
			_text(c.x, c.y, "★", size, color)
		"gift":
			_rrect(Rect2(c.x - 6.5 * u, c.y - 1 * u, 13 * u, 8 * u), color, Color(0,0,0,0), 0, 1.5 * u)
			_rrect(Rect2(c.x - 7.5 * u, c.y - 4.5 * u, 15 * u, 3.5 * u), color, Color(0,0,0,0), 0, 1.5 * u)
			cv.draw_line(P(c.x, c.y - 4.5 * u), P(c.x, c.y + 7 * u), Color(0.04,0.10,0.22,color.a), 1.8 * u * s, true)
			cv.draw_arc(P(c.x - 3 * u, c.y - 5.5 * u), 2.6 * u * s, 0, TAU, 20, color, 1.6 * u * s, true)
			cv.draw_arc(P(c.x + 3 * u, c.y - 5.5 * u), 2.6 * u * s, 0, TAU, 20, color, 1.6 * u * s, true)
		"chart":
			cv.draw_polyline(PackedVector2Array([P(c.x - 7 * u, c.y + 6 * u), P(c.x - 2 * u, c.y), P(c.x + 1 * u, c.y + 2.5 * u), P(c.x + 6.5 * u, c.y - 6 * u)]), color, 2.0 * u * s, true)
			cv.draw_colored_polygon(PackedVector2Array([P(c.x + 2.5 * u, c.y - 6.5 * u), P(c.x + 7.5 * u, c.y - 7 * u), P(c.x + 7 * u, c.y - 2 * u)]), color)
		"wind":
			for i in 3:
				var yy := c.y + (float(i) - 1.0) * 4.6 * u
				cv.draw_line(P(c.x - 7 * u, yy), P(c.x + (4.0 - i * 1.6) * u, yy), color, 1.9 * u * s, true)
				cv.draw_arc(P(c.x + (4.0 - i * 1.6) * u, yy - 1.8 * u), 1.8 * u * s, -PI * 0.5, PI * 0.9, 16, color, 1.7 * u * s, true)
		"hand":
			cv.draw_circle(P(c.x, c.y - 1 * u), 4.6 * u * s, Color(0,0,0,0))
			cv.draw_arc(P(c.x, c.y - 1 * u), 4.6 * u * s, 0, TAU, 28, color, 1.8 * u * s, true)
			cv.draw_arc(P(c.x, c.y - 1 * u), 7.2 * u * s, PI * 1.15, PI * 1.85, 20, color, 1.7 * u * s, true)
			cv.draw_line(P(c.x, c.y + 3.6 * u), P(c.x, c.y + 7.5 * u), color, 2.0 * u * s, true)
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
		is_selected: bool = false, dimmed: bool = false,
		show_badge: bool = true) -> void:
	# 牌面纹理缓存命中时一次贴图（基准牌宽 58pt，纹理含阴影边距）
	if card_tex_ready and not generating_card_tex:
		var key := rank + suit + ("_sel" if is_selected else "")
		if card_tex_cache.has(key):
			var k := r.size.x / 58.0
			var mod := Color(1, 1, 1, alpha)
			if dimmed:
				mod = Color(0.84, 0.84, 0.87, alpha) # 降饱和0.78+亮度-0.07近似，不透明
			cv.draw_texture_rect(card_tex_cache[key],
				Rect2((r.position - Vector2(6, 4) * k) * s,
					Vector2(70, 94.36) * k * s), false, mod)
			if show_badge:
				_draw_level_badge(r, rank, suit, alpha)
			return
	var w := r.size.x
	var h := r.size.y
	var radius := maxf(4.0, w * 0.12)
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
		_grad_rect(r, Color(0.82, 0.82, 0.84, alpha) if dimmed else Color(1, 1, 1, alpha), Color(0.70, 0.70, 0.72, alpha) if dimmed else Color(0.96, 0.94, 0.88, alpha), radius)
		var ink := _a(_suit_color(suit), alpha)
		if dimmed:
			ink = ink.lerp(Color(0.45, 0.45, 0.48, alpha), 0.55)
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
		if not generating_card_tex and show_badge:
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


func _draw_tex_fill(tex: Texture2D, r: Rect2, alpha: float, radius: float) -> void:
	# scaledToFill + 圆角裁切：圆角多边形带 UV 贴图，四角真裁切
	var ts := tex.get_size()
	var scale := maxf(r.size.x / ts.x, r.size.y / ts.y)
	var src := Rect2(Vector2((ts.x - r.size.x / scale) / 2,
		(ts.y - r.size.y / scale) / 2), Vector2(r.size.x / scale, r.size.y / scale))
	if radius < 0.6:
		cv.draw_texture_rect_region(tex, RR(r), src, Color(1, 1, 1, alpha))
		return
	var pts := _rounded_pts(r, radius)
	var uvs := PackedVector2Array()
	uvs.resize(pts.size())
	for i in pts.size():
		var local := pts[i] / s - r.position
		uvs[i] = (src.position + Vector2(local.x / r.size.x * src.size.x,
			local.y / r.size.y * src.size.y)) / ts
	cv.draw_polygon(pts, PackedColorArray([Color(1, 1, 1, alpha)]), uvs, tex)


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

func _safe_w() -> float: # Swift geo.size.width（安全区宽）
	return wp - safe_m * 2


func _safe_h() -> float: # Swift geo.size.height（安全区高，横屏顶边距 0）
	return hp - safe_b


func _card_w() -> float:
	return minf(58.0, maxf(46.0, _safe_w() / 14.3)) if wp > hp \
		else minf(50.0, maxf(38.0, wp / 11.5))


func _hand_h() -> float:
	return _card_w() * 1.42 + 60.0


func _hand_top() -> float:
	return _safe_h() - 4.0 - 46.0 - _hand_h()


func _action_pos() -> Vector2:
	return Vector2(wp / 2, _hand_top() - (84.0 if grouped else 52.0))


func _seat_center(seat: int) -> Vector2:
	# seatBadge position：对家(2)顶中 y34，左(1)/右(3) x=margin+56 / w-margin-56，y=h*0.34
	match seat:
		1:
			return Vector2(safe_m + 12 + 56, _safe_h() * 0.34)
		2:
			return Vector2(wp / 2, 44 if finished.has(2) else 34)
		3:
			return Vector2(wp - safe_m - 12 - 56, _safe_h() * 0.34)
		_:
			return Vector2(safe_m + 12 + 47, _safe_h() - 23) # 己方进底部栏


func _played_center(seat: int) -> Vector2:
	match seat:
		1:
			return Vector2(safe_m + _safe_w() * 0.29, _safe_h() * 0.38)
		2:
			return Vector2(wp / 2, _safe_h() * 0.31)
		3:
			return Vector2(safe_m + _safe_w() * 0.71, _safe_h() * 0.38)
		_:
			return Vector2(wp / 2 + 16, _hand_top() - 50)


func _badge_half_w(seat: int) -> float:
	# 与 _draw_seat_badge 非 compact 当前回合（scale 1.06）同公式
	var text_w := maxf(_text_w(names[seat], 14),
		_text_w("剩 " + str(counts[seat]) + " 张", 11.5))
	var w := 9.0 * 2 + 42.0 + 8.0 + text_w \
		+ (24.0 if ai_thinking_seat == seat else 0.0)
	return w * 1.06 / 2.0


func _clock_pos(seat: int) -> Vector2:
	# 左家(1)/右家(3)放徽章侧边（朝牌桌中心一侧），垂直与徽章居中对齐；
	# 对家(2)放徽章正下方居中（Hayden 指定，不挡播报栏/气泡/右上按钮）；
	# 圆环半径 26，侧边间隔 6，下方与徽章中心距 56
	match seat:
		1:
			var c := _seat_center(seat)
			return Vector2(c.x + _badge_half_w(seat) + 6.0 + 26.0, c.y)
		2:
			var c := _seat_center(seat)
			return Vector2(c.x, c.y + 56.0)
		3:
			var c := _seat_center(seat)
			return Vector2(c.x - _badge_half_w(seat) - 6.0 - 26.0, c.y)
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
		set_bg = str(cfg.get_value("settings", "tableBg", "oval1"))
		set_btn_style = str(cfg.get_value("settings", "btnStyle", "guofeng"))
		if set_btn_style not in ["guofeng", "esport"]:
			set_btn_style = "guofeng"
		# 旧 9 套存档归一化到新 8 套，无效值回默认皇家深蓝
		set_bg = {"square1": "oval1", "square2": "oval2",
			"square3": "oval3", "square4": "oval4",
			"classic": "oval1"}.get(set_bg, set_bg)
		if set_bg not in ["oval1", "oval2", "oval3", "oval4",
				"oval5", "oval6", "oval7", "oval8"]:
			set_bg = "oval1"
		seen_version = str(cfg.get_value("announcement", "seenVersion", ""))
		update_seen_tag = str(cfg.get_value("update", "seenTag", ""))


func _save_settings() -> void:
	var cfg := ConfigFile.new()
	cfg.set_value("settings", "bgm", set_bgm)
	cfg.set_value("settings", "sfx", set_sfx)
	cfg.set_value("settings", "vib", set_vib)
	cfg.set_value("settings", "fps", set_fps)
	cfg.set_value("settings", "scale", set_scale)
	cfg.set_value("settings", "tableBg", set_bg)
	cfg.set_value("settings", "btnStyle", set_btn_style)
	cfg.set_value("announcement", "seenVersion", seen_version)
	cfg.set_value("update", "seenTag", update_seen_tag)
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
	# 头像池男4女4：每局开局随机抽，男座位两张互不重复；
	# 快速开始每局重抽（_start_game），完整对局整场不变（局间不调用本函数）
	var male_pool := ["male1", "male2", "male3", "male4"]
	var males: Array = []
	for i in 2:
		var pick := rng.randi_range(0, male_pool.size() - 1)
		males.append(male_pool[pick])
		male_pool.remove_at(pick)
	var female: String = ["female1", "female2", "female3", "female4"][
		rng.randi_range(0, 3)]
	avatar_keys = ["self", males[0], males[1], female]
	_apply_avatar_keys()
	if sound:
		# 男声只有两组、女声一组：按座位固定分配，保证两男座位声音不同、
		# 性别与头像/名字匹配（座位1/2男名池、座位3女名池）
		sound.set_voice_speakers([0, 1, 2, 3])


func _start_game(m: String) -> void:
	net_selftest_fast = false
	_net_reset()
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
	if net_role == "guest":
		broadcast = "只有房主可以重开本局"
		return
	trustee = false
	match_over = false
	state = "table"
	overlay = ""
	_start_round(true)


func _next_round() -> void:
	if net_role == "guest":
		broadcast = "等待房主结束房间" if mode == "quick" \
			else "等待房主开始下一局"
		return
	if mode == "quick":
		if net_role == "host" and lan != null:
			lan.end_room_as_host()
			_net_reset()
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
	if not _selftest_fast_active():
		net_selftest_fast = false
	deal_seq_counter += 1
	settlement_info = {}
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
	particles.clear()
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
	deal_prev_t = 0.0
	phase = "dealing"
	broadcast = "发牌中…"
	_net_broadcast()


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


# 发牌时序（DealTiming，GameState.swift 原样）：0.14 开始连发，
# 每 24ms 一手 2 张共 56 手，飞行 0.38，理牌 1.86–2.18，
# 级牌提示 2.14，首出标记 2.48，总长 2.82 不可跳过。
const DEAL_START := 0.14
const DEAL_EMIT := 0.024
const DEAL_FLIGHT := 0.38
const DEAL_EMISSIONS := 56
const DEAL_SETTLE_START := 1.86
const DEAL_SETTLE_END := 2.18
const DEAL_LEVEL_START := 2.14
const DEAL_FIRST_MARK := 2.48
const DEAL_TOTAL := 2.82


func _deal_schedule(prev: float, now: float) -> void:
	# 音效与画面飞行严格对齐（GameState 调度原样）：
	# 每 8 手一次嗖（发出时）+ 落桌轻响（落地时），
	# 理牌滑入/级牌提示/首出标记各一声轻响。
	if not sound:
		return
	for emission in range(0, DEAL_EMISSIONS, 8):
		var emit_at := DEAL_START + emission * DEAL_EMIT
		if prev < emit_at and now >= emit_at:
			sound.deal_whoosh()
		var land_at := emit_at + DEAL_FLIGHT
		if prev < land_at and now >= land_at:
			sound.deal_land()
	for at in [DEAL_SETTLE_START, DEAL_LEVEL_START, DEAL_FIRST_MARK]:
		if prev < at and now >= at:
			sound.deal_land()


func _update_deal_counts() -> void:
	# 落牌计数批量更新 7 次、每次 +4（GameState 原样）
	var cnt := 0
	for round_i in 7:
		var land_at := DEAL_START + (round_i * 8 + 7) * DEAL_EMIT + DEAL_FLIGHT
		if deal_t >= land_at:
			cnt = mini(27, (round_i + 1) * 4)
	counts = [cnt, cnt, cnt, cnt]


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
		tribute_t = 0.3 if _selftest_fast_active() else 1.6
		for ev in tribute_events:
			_speak(int(ev["seat"]), str(ev["key"]), str(ev["text"]))
		tribute_events = []
		_net_broadcast()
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
	ai_has_pending = false
	no_beat = false
	if net_role == "guest":
		phase = "my" if seat == 0 and not trustee else "ai"
		if seat == 0 and not trustee:
			_check_no_beat()
		return
	phase = "my" if seat == 0 and not trustee else "ai"
	if seat == 0 and trustee:
		_schedule_ai(seat)
	elif seat != 0:
		if net_role == "host" and net_human_seats.has(seat) \
				and not net_trustee_seats.has(seat):
			pass # 远程真人思考中，等意图或房主倒计时超时
		else:
			_schedule_ai(seat)
	else:
		_check_no_beat()
	_net_broadcast()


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
	ai_timer = 0.05 if _selftest_fast_active() else clampf(
		1.05 + complexity * 0.9 + rng.randf_range(0.0, 0.25), 1.2, 2.5)
	ai_thinking_seat = seat
	var decision := Guandan.decide(hands[seat], prev, round_level, {
		"partner_winning": last_seat == partner,
		"partner_remaining": partner_remaining,
		"opponent_min_remaining": opponent_min,
	})
	ai_pending_cards = decision["cards"]
	ai_has_pending = true


func _go_home() -> void:
	if net_role == "host" and lan != null:
		lan.end_room_as_host()
		_net_reset()
	elif net_role == "guest" and lan != null:
		lan.leave_room()
		return
	net_selftest_fast = false
	game_token += 1
	turn_seq += 1
	state = "home"
	overlay = ""
	overlay_closing = false
	trustee = false
	phase = "idle"
	first_mark_seat = -1
	no_beat = false
	ai_thinking_seat = -1
	particles.clear()
	fx_t = -1.0
	peek = false
	# 语音队列回首页不清（照 iOS），当前句与排队句播完为止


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
	if net_role == "guest":
		var ids: Array = []
		for c in cards:
			ids.append(int(c.get("id", -1)))
		lan.guest_send_play(ids)
		return
	_do_play(0, cards)


func _pass_mine() -> void:
	if not _is_my_turn():
		return
	if last_play.is_empty() or int(last_play["seat"]) == 0:
		if sound: sound.error()
		broadcast = "这一轮由你先出，不能不出"
		return
	no_beat = false
	if net_role == "guest":
		lan.guest_send_pass()
		return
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
	if net_role == "host":
		net_event_seq += 1
		var ev_ids: Array = []
		for c in cards:
			ev_ids.append(int(c.get("id", -1)))
		last_net_event = {"seq": net_event_seq, "kind": "play",
			"seat": seat, "cardIds": ev_ids, "bubble": bubble_text}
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
	if net_role == "host":
		net_event_seq += 1
		last_net_event = {"seq": net_event_seq, "kind": "pass",
			"seat": seat, "cardIds": [], "bubble": pick[1]}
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
		settlement_text = "快速开始结果：" + ("我方获胜" if win_team == 0 else "对方获胜") \
			+ " · 头游 " + names[int(f[0])] + " · " \
			+ ("我方" if win_team == 0 else "对方") + "升 " + str(up) \
			+ " 级。快速开始到此结束，点「再来一局」直接重开，或回到首页。\n" + rank_line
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
	if net_role == "host":
		settlement_info = {"finished": f.duplicate(),
			"winTeam": win_team, "partnerRank": partner_rank,
			"up": up, "matchWin": match_over,
			"bombCount": bomb_count, "roundLevelAfter": round_level}
	phase = "settling"
	settle_delay = 0.25 if _selftest_fast_active() else 0.65
	_net_broadcast()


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
	fx_kind = str(info["type"])
	fx_suit = ""
	for c in cards:
		if str(c["suit"]) != "":
			fx_suit = str(c["suit"])
			break
	fx_count = cards.size()
	fx_origin = _played_center(seat)
	_spawn_sparks(fx_origin, 44 if bool(info["is_bomb"]) else 26)


func _speak(seat: int, key: String, _text: String) -> void:
	if net_role == "host":
		net_voice_seq += 1
		recent_net_voices.append({"seq": net_voice_seq,
			"seat": seat, "key": key})
		while recent_net_voices.size() > 24:
			recent_net_voices.remove_at(0)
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
	# 禁用态在按钮命中层拦截（仅己方回合非托管可点）
	if sound: sound.click()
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
	if net_role == "guest":
		trustee = on
		if sound: sound.click()
		lan.guest_send_trustee(on)
		broadcast = "已开启托管，AI 替你出牌" if on else "已取消托管，恢复手动出牌"
		return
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
	_net_broadcast()


func _on_timeout() -> void:
	if net_role == "guest":
		return # 房主权威超时，客人只显示倒计时
	var seat := current_seat
	if seat == 0 and trustee:
		return
	if seat != 0 and not (net_role == "host"
			and net_human_seats.has(seat)
			and not net_trustee_seats.has(seat)):
		return # AI 由思考计时出牌
	if not last_play.is_empty() and int(last_play["seat"]) != seat:
		if seat == 0:
			for i in selected.size():
				selected[i] = false
		no_beat = false
		_do_pass(seat)
		broadcast = "考虑超时，自动不出"
	else:
		var lead := Guandan.timeout_lead(hands[seat], round_level)
		if not lead.is_empty():
			if seat == 0:
				for i in selected.size():
					selected[i] = false
			_do_play(seat, lead)
			broadcast = "考虑超时，系统帮你出了最小的牌"



func _activate(id: String) -> void:
	match id:
		"quick", "full":
			if sound: sound.click()
			_haptic()
			particles.clear()
			_start_game(id)
		"lan":
			if sound: sound.click()
			_haptic()
			_open_overlay("lan")
		"app_tip":
			if sound: sound.click()
			_haptic()
			_open_overlay("apptip")
		"settings":
			if sound: sound.click()
			if state == "table": _haptic()
			_open_overlay("settings")
			settings_scroll = 0.0
		"rules":
			if sound: sound.click()
			if state == "table": _haptic()
			_open_overlay("rules")
			rules_scroll = 0.0
		"changelog":
			if sound: sound.click()
			_haptic()
			_open_overlay("changelog")
			changelog_scroll = 0.0
		"licenses":
			if sound: sound.click()
			_haptic()
			_open_overlay("licenses")
			licenses_scroll = 0.0
		"licenses_back":
			if sound: sound.click()
			_haptic()
			_close_overlay() # 开源许可入口在首页，返回首页
		"close_overlay":
			if sound: sound.click()
			_haptic()
			_close_overlay()
		"open_github":
			if sound: sound.click()
			_haptic()
			_open_url("https://github.com/qianboss1337/guan-dan")
		"announce_ok":
			if sound: sound.click()
			_haptic()
			seen_version = APP_VERSION
			_save_settings()
			announce_show = false
		"update_later":
			if sound: sound.click()
			_haptic()
			update_seen_tag = update_tag
			_save_settings()
			update_show = false
		"update_go":
			if sound: sound.click()
			_haptic()
			update_seen_tag = update_tag
			_save_settings()
			update_show = false
			_open_url(update_url if update_url != "" else
				"https://github.com/qianboss1337/guan-dan/releases/latest")
		"check_update":
			# 设置页手动检查：已知有新版时直接去下载；
			# 检查中/重试等待中点按忽略，其余立即开查并显示结果
			if sound: sound.click()
			_haptic()
			if update_status == "newer" and _is_newer_version(update_tag):
				update_seen_tag = update_tag
				_save_settings()
				update_pending = false
				update_show = false
				_open_url(update_url if update_url != "" else
					"https://github.com/qianboss1337/guan-dan/releases/latest")
			elif not update_inflight and update_retry_wait < 0.0:
				_check_update(true)
		"home":
			if sound: sound.click()
			_haptic()
			var was_quick := mode == "quick" and phase == "settlement"
			var note := settlement_title
			_go_home()
			if was_quick and note != "":
				quick_note = "快速开始结果：" + note
				quick_note_until = time + 4.0
		"restart":
			if sound: sound.click()
			_haptic()
			_restart_round()
		"next_round":
			if sound: sound.click()
			_haptic()
			_next_round()
		"play_again":
			if net_role != "none":
				broadcast = "等待房主结束房间" if net_role == "guest" \
					else "联机对局请点回到首页结束房间"
				return
			if sound: sound.click()
			_haptic()
			_start_game("quick")
		"play":
			_haptic()
			_play_mine()
		"pass":
			_haptic()
			_pass_mine()
		"hint":
			_haptic()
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
			_haptic()
			_save_settings()
		"set_sfx":
			set_sfx = not set_sfx
			if sound:
				sound.set_sfx(set_sfx)
				sound.click()
			_haptic()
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
			_haptic()
			_save_settings()
		"set_btn_guofeng", "set_btn_esport":
			set_btn_style = id.trim_prefix("set_btn_")
			if sound: sound.click()
			_haptic()
			_save_settings()
		"lan_create", "lan_join", "lan_ready", "lan_start", "lan_leave", "lan_selftest":
			if sound: sound.click()
			_haptic()
			_lan_activate(id)
		_:
			if id.begins_with("lan_ai_add_") or id.begins_with("lan_ai_remove_"):
				if sound: sound.click()
				_haptic()
				_lan_activate(id)
			elif id.begins_with("suit_"):
				_suit_pick(id.trim_prefix("suit_"))
			elif id.begins_with("bg_"):
				set_bg = id.trim_prefix("bg_")
				if sound: sound.click()
				_haptic()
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
	if _web_portrait():
		return # 竖屏旋转提示页：不响应任何点按，转横屏后恢复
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
	if phase == "settlement" and overlay == "":
		settlement_scroll = clampf(settlement_scroll + dy, 0,
			_settlement_max_scroll())
		return
	match overlay:
		"settings":
			settings_scroll = clampf(settings_scroll + dy, 0,
				float(_settings_metrics()["max_scroll"]))
		"rules":
			var view_h := _safe_h() - 36 - 62 - 78
			rules_scroll = clampf(rules_scroll + dy, 0,
				maxf(0.0, _rules_content_h() - view_h))
		"licenses":
			var view_h2 := _safe_h() - 36 - 62 - 78
			licenses_scroll = clampf(licenses_scroll + dy, 0,
				maxf(0.0, _licenses_content_h() - view_h2))
		"changelog":
			var ph3 := minf(458.0, _safe_h() - 32)
			var view_h3 := ph3 - 72 - 88
			changelog_scroll = clampf(changelog_scroll + dy, 0,
				maxf(0.0, _changelog_content_h() - view_h3))


func _overlay_panel_rect() -> Rect2:
	match overlay:
		"settings":
			return _settings_panel()
		"rules", "licenses":
			var pw := minf(720.0, wp - 48)
			var ph := _safe_h() - 36
			return Rect2((wp - pw) / 2, (_safe_h() - ph) / 2, pw, ph)
		"changelog":
			var pw2 := minf(680.0, wp - 56)
			var ph2 := minf(458.0, _safe_h() - 32)
			return Rect2((wp - pw2) / 2, (_safe_h() - ph2) / 2, pw2, ph2)
		"apptip":
			var pw4 := minf(640.0, wp - 56)
			var ph4 := minf(300.0, _safe_h() - 32)
			return Rect2((wp - pw4) / 2, (_safe_h() - ph4) / 2, pw4, ph4)
		"lan":
			var pw3 := minf(836.0, wp - 28)
			var ph3 := minf(412.0, _safe_h() - 12)
			return Rect2((wp - pw3) / 2, (_safe_h() - ph3) / 2, pw3, ph3)
	return Rect2()


func _press(pos: Vector2) -> void:
	_start_bgm() # 浏览器要求手势后出声
	if not intro_done:
		return # 入场动画不可跳过：播完自动进首页，期间吞掉点按
	if state == "table" and phase == "dealing":
		return # 发牌不可跳过：吞掉全部点按（DealCanvasView.hitTest）
	press_pos = pos
	press_time = time
	press_long_done = false
	press_group_col = -1
	press_card_idx = -1
	press_kind = "blank"
	press_button = ""
	if announce_show:
		for b in overlay_buttons:
			if b["id"] == "announce_ok" and (b["rect"] as Rect2).has_point(pos):
				press_kind = "button"
				press_button = "announce_ok"
				return
		return # 公告不可点遮罩关闭
	if update_show:
		for b in overlay_buttons:
			if b["id"] in ["update_later", "update_go"] \
					and (b["rect"] as Rect2).has_point(pos):
				press_kind = "button"
				press_button = b["id"]
				return
		return # 新版本提示不可点遮罩关闭
	if overlay != "":
		for b in overlay_buttons:
			if (b["rect"] as Rect2).has_point(pos):
				press_kind = "button"
				press_button = b["id"]
				if press_button == "scale_slider":
					press_kind = "slider"
					_slider_to(pos)
				return
		if not _overlay_panel_rect().has_point(pos):
			_close_overlay()
			press_kind = ""
			return
		press_kind = "scroll"
		scroll_last_y = pos.y
		return
	if state == "table" and phase == "settlement":
		for b in buttons:
			if b["id"] in ["next_round", "play_again", "home"] \
					and (b["rect"] as Rect2).has_point(pos):
				press_kind = "button"
				press_button = b["id"]
				return
		press_kind = "scroll"
		scroll_last_y = pos.y
		return
	if state == "home":
		# 更新日志按钮在漂浮牌之上先拦截
		for b in dyn_buttons:
			if (b["rect"] as Rect2).has_point(pos):
				press_kind = "button"
				press_button = b["id"]
				return
		# 漂浮牌在模式按钮之上：旋转牌面矩形命中
		var cw := _float_card_w()
		var ch := cw * 1.42
		for i in range(float_cards.size() - 1, -1, -1):
			var c: Dictionary = float_cards[i]
			if not c["placed"]:
				continue
			var local := (pos - (c["pos"] as Vector2)).rotated(-float(c["rot"]))
			if absf(local.x) <= cw / 2 and absf(local.y) <= ch / 2:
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
		for b in buttons:
			if (b["rect"] as Rect2).has_point(pos):
				press_kind = "button"
				press_button = b["id"]
				return
		return
	for b in dyn_buttons + buttons:
		if (b["rect"] as Rect2).has_point(pos):
			if b["id"] == "play" and not _can_play_selected():
				continue
			if str(b["id"]).begins_with("suit_") and not _is_my_turn():
				continue
			press_kind = "button"
			press_button = b["id"]
			return
	if state == "table" and phase != "dealing" and phase != "settlement":
		if trustee:
			if pos.y > _hand_top() and pos.y < _safe_h() - 46:
				press_kind = "trustee_hand"
			peek = phase in ["my", "ai"]
			return
		var idx := _hand_index_at(pos)
		if idx >= 0 and no_beat and _is_my_turn():
			no_beat = false
			for i in selected.size():
				selected[i] = false
			if net_role == "guest":
				lan.guest_send_pass()
			else:
				_do_pass(0)
			press_kind = ""
			return
		if idx >= 0 and phase in ["my", "ai", "tribute"]:
			press_card_idx = idx
			press_kind = "group" if grouped else "hand"
			if grouped:
				press_group_col = _group_col_at(pos)
				var groups := _groups()
				press_group_was_all = false
				press_group_visited = {}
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
		# 任意空白按下即透明化（全覆盖含底栏/按钮间隙，仅出牌阶段）
		peek = phase in ["my", "ai"]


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
		"group":
			# 理牌滑动逐列：起点列全选则划过取消，否则划过选中；
			# 第一列等滑到别的列才应用，visited 去重
			if press_long_done:
				return
			var col := _group_col_at(pos)
			if col >= 0 and press_group_col >= 0 and col != press_group_col:
				var groups := _groups()
				var changed := false
				for cc in range(mini(press_group_col, col),
						maxi(press_group_col, col) + 1):
					if cc < 0 or cc >= groups.size() or press_group_visited.has(cc):
						continue
					press_group_visited[cc] = true
					for i in groups[cc]:
						if selected[i] == press_group_was_all:
							selected[i] = not press_group_was_all
							changed = true
				if changed:
					if sound: sound.click()
					_haptic()
					hint_step = 0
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
			if not press_long_done and held < 0.4 \
					and pos.distance_to(press_pos) < 24:
				var groups := _groups()
				if press_group_col >= 0 and press_group_col < groups.size():
					var grp: Array = groups[press_group_col]
					if grp.size() == 1:
						selected[grp[0]] = not press_group_was_all
					elif press_group_was_all and press_card_idx >= 0:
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
					if net_role == "guest":
						lan.guest_send_pass()
					else:
						_do_pass(0)
				else:
					for i in selected.size():
						selected[i] = false
					hint_step = 0
	peek = false
	press_kind = ""
	slide_last = -1


func _float_card_w() -> float:
	return minf(64.0, maxf(42.0, _safe_w() * 0.075))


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
	var avail := wp - 24 - safe_m * 2
	var step: float = minf(cw * 0.64, (avail - cw) / float(n - 1)) if n > 1 else 0.0
	var total := cw + step * float(n - 1)
	var x0 := (wp - total) / 2
	var bottom := _hand_top() + _hand_h() - 6
	for i in n:
		var lift := float(sel_lift[i]) if i < sel_lift.size() else (12.0 if selected[i] else 0.0)
		rects.append(Rect2(x0 + step * i, bottom - ch - lift, cw, ch))
	return rects


func _grouped_layout() -> Dictionary:
	# groupedHand：列间距3整排居中，列内步距 min(0.40w, 封顶自适应)，选中上移8
	var groups := _groups()
	var cols := maxi(groups.size(), 1)
	var cw := _card_w()
	var ch := cw * 1.42
	var avail := wp - 24 - safe_m * 2
	var gap := 3.0
	if cols > 1:
		gap = minf(3.0, maxf(-cw * 0.38, (avail - cols * cw) / float(cols - 1)))
	var total := cols * cw + maxf(0, cols - 1) * gap
	var x0 := safe_m + 12 + (avail - total) / 2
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
			var idx: int = grp[row] # 底牌最小，往上渐大
			var lift := float(sel_lift[idx]) if idx < sel_lift.size() else (8.0 if selected[idx] else 0.0)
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
	var ph := minf(470.0, _safe_h() - 24)
	return Rect2((wp - pw) / 2, (_safe_h() - ph) / 2, pw, ph)


# ---------------- 每帧更新 ----------------

func _process(delta: float) -> void:
	time += delta
	status_poll_t -= delta
	if status_poll_t <= 0.0:
		status_poll_t = 2.0
		_poll_status()
	fps_smooth = lerpf(fps_smooth, Engine.get_frames_per_second(),
		minf(1.0, delta * 4.0))
	fps_value = int(round(fps_smooth))
	var vp := get_viewport_rect().size
	W = vp.x
	H = vp.y
	if _web_portrait():
		# 网页版竖屏：旋转提示页按 440pt 逻辑宽布局
		s = W / 440.0
		wp = 440.0
		hp = H / s
		safe_m = 0.0
		safe_b = 0.0
	else:
		# 横屏布局与原来一致（网页版/App 版都不动）
		s = minf(W / 956.0, H / 440.0) if W >= H else W / 956.0
		wp = W / s
		hp = H / s
		safe_m = 0.0
		safe_b = 0.0
	if wp > hp:
		var sa := DisplayServer.get_display_safe_area()
		var win := DisplayServer.window_get_size()
		if win.x > 0 and win.y > 0 and sa.size.x > 0 and sa.size.x <= win.x:
			# sa/win 是窗口物理像素，换算 pt 用窗口像素/pt（非视口 s）
			var ppx := float(win.x) / wp
			var ppy := float(win.y) / hp
			var l := float(sa.position.x) / ppx
			var r := float(win.x - sa.position.x - sa.size.x) / ppx
			safe_m = clampf(maxf(l, r), 0.0, 59.0)
			safe_b = clampf(float(win.y - sa.position.y - sa.size.y) / ppy,
				0.0, 34.0)
	if shot_mode.begins_with("table") or shot_mode == "lan":
		# 截图同角度对照：模拟 Hayden iPhone 16 Pro Max 安全区
		safe_m = 59.0
		safe_b = 21.0
	if _web_portrait():
		# 竖屏只显示旋转提示页：冻结游戏逻辑与倒计时，转横屏自动恢复
		if frost:
			frost.visible = false
		_layout_lan_inputs()
		if shot_mode != "" and shot_t > 0.0:
			shot_t -= delta
			if shot_t <= 0.0:
				await RenderingServer.frame_post_draw
				var img := get_viewport().get_texture().get_image()
				img.save_png(shot_path)
				print("SHOT_SAVED ", shot_path, " ", img.get_size())
				get_tree().quit()
		if bg_viewport and bg_viewport.size != Vector2i(int(W), int(H)):
			bg_viewport.size = Vector2i(int(W), int(H))
			bg_sig = ""
		if bg_rect:
			bg_rect.position = Vector2.ZERO
			bg_rect.modulate.a = 1.0
		if dyn_node:
			dyn_node.position = Vector2.ZERO
		var psig := _bg_signature()
		if psig != bg_sig:
			bg_sig = psig
			if bg_node:
				bg_node.queue_redraw()
			if bg_viewport:
				bg_viewport.render_target_update_mode = SubViewport.UPDATE_ONCE
		if dyn_node:
			dyn_node.queue_redraw() # 手机旋转动画每帧重绘
		var posig := _overlay_signature()
		if overlay_node and posig != overlay_sig:
			overlay_sig = posig
			overlay_node.queue_redraw()
		return
	if sel_lift.size() != hand.size():
		sel_lift.resize(hand.size())
		for i in sel_lift.size():
			if sel_lift[i] == null:
				sel_lift[i] = 0.0
	for i in hand.size():
		var target := (8.0 if grouped else 12.0) if i < selected.size() and selected[i] else 0.0
		sel_lift[i] = move_toward(float(sel_lift[i]), target,
			12.0 * delta / 0.14)
	if overlay != "":
		if overlay_closing:
			overlay_t -= delta / 0.22
			if overlay_t <= 0.0:
				overlay = ""
				overlay_closing = false
				overlay_t = 0.0
		else:
			overlay_t = minf(1.0, overlay_t + delta / 0.30)
	if announce_show:
		announce_t = minf(1.0, announce_t + delta / 0.45)
	elif announce_wait >= 0.0:
		announce_wait -= delta
		if announce_wait < 0.0 and launch_done and state == "home" \
				and overlay == "" and seen_version != APP_VERSION:
			announce_show = true
			announce_t = 0.0
	else:
		_maybe_announce()
	if quick_note != "" and time >= quick_note_until:
		quick_note = ""
	# 自动检测新版本：只 App 版检测，网页版不检测不弹窗；
	# 进首页后后台查，全部数据源失败按递增间隔重试 3 次，
	# 仍失败静默（设置页手动检查会显示失败）；回前台允许重查
	if update_retry_wait >= 0.0 and not update_inflight:
		update_retry_wait -= delta
		if update_retry_wait < 0.0:
			_update_try_source()
	if not _is_web() and not update_checked and shot_mode == "" \
			and launch_done and state == "home" and wp > hp:
		update_wait += delta
		if update_wait >= 1.5:
			update_checked = true
			_check_update(false)
	if update_pending and not update_show and not announce_show \
			and overlay == "" and state == "home" and wp > hp:
		update_pending = false
		update_show = true
		update_t = 0.0
	if update_show:
		update_t = minf(1.0, update_t + delta / 0.45)


	if not intro_done:
		intro_t += delta
		# 启动动画期间锁定左横屏：周期重申，不切 sensor，
		# 避免传感器在动画中途把界面切往右来回翻
		if orient_state == "locked" and shot_mode == "":
			orient_lock_poll -= delta
			if orient_lock_poll <= 0.0:
				orient_lock_poll = 0.25
				_force_left_landscape()
		if intro_t >= 2.3:
			intro_done = true
			home_enter_t = 0.0
			# 不放开：锁左一直保持，用户主动翻右才解锁（_orient_tick）
	elif home_enter_t < 1.0:
		home_enter_t = minf(1.0, home_enter_t + delta / 0.45)
	# 方向状态机：锁左保持，用户持续右姿态才解锁，竖屏永不触发
	if intro_done and shot_mode == "" and not OS.has_feature("web"):
		_orient_tick(delta, Input.get_gravity())
	# 首页元素顺滑入场：静态层淡入上浮（入场动画淡出时同步显现）
	if bg_rect:
		var he := 1.0 - pow(1.0 - home_enter_t, 3.0)
		bg_rect.modulate.a = he if intro_done else 0.0
		bg_rect.position.y = (1.0 - he) * 26.0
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
		selected[press_card_idx] = not selected[press_card_idx]
		hint_step = 0
		if sound:
			sound.click()
	if state == "table":
		if phase == "dealing":
			if not shot_freeze:
				deal_prev_t = deal_t
				deal_t += delta * (4.7 if _selftest_fast_active() else 1.0)
				_deal_schedule(deal_prev_t, deal_t)
				_update_deal_counts()
				if deal_t >= 2.82:
					_finish_deal()
		elif phase == "tribute":
			tribute_t -= delta
			if tribute_t <= 0.0:
				if net_role == "guest":
					phase = "my" if current_seat == 0 and not trustee else "ai"
					if current_seat == 0 and not trustee:
						_check_no_beat()
				else:
					_begin_playing(pending_leader)
		elif phase == "settling":
			settle_delay -= delta
			if settle_delay <= 0.0:
				phase = "settlement"
				_net_broadcast()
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
						_speak(seat, u[0], u[1]) # 催促只语音不气泡
			if phase == "ai" and net_role == "host" \
					and net_human_seats.has(current_seat) \
					and not net_trustee_seats.has(current_seat) \
					and countdown <= 0.0:
				_on_timeout()
			elif phase == "ai":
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
			elif countdown <= 0.0 and net_role != "guest":
				_on_timeout()
	if fx_t >= 0.0:
		fx_t += delta
		if fx_t > 1.15:
			fx_t = -1.0

	_layout_lan_inputs()
	if not pending_guest_snapshot.is_empty() and phase == "dealing":
		var remain := 2.82 - float(Time.get_ticks_msec()
			- guest_deal_started_msec) / 1000.0
		if remain <= 0.01:
			var snap := pending_guest_snapshot
			pending_guest_snapshot = {}
			_net_apply_snapshot(snap, true)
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

	if shot_mode != "" and shot_t > 0.0:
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
	var shake_x := 0.0
	if fx_t >= 0.0 and fx_t < 0.42 and fx_kind in ["bomb", "jokerBomb"]:
		var amp := 9.0 if fx_kind == "jokerBomb" else minf(8.0, 3.0 + fx_count * 0.7)
		shake_x = sin(fx_t * 55.0) * amp * (1.0 - fx_t / 0.42) * s
	if bg_rect:
		bg_rect.position = Vector2(shake_x, 0)
	if dyn_node:
		dyn_node.position = Vector2(shake_x, 0)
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
		card_tex_ready, set_btn_style, int(countdown) if phase == "my" else 0,
		int(safe_m), int(safe_b), str(sel_lift), quick_note, avatar_keys, net_role,
		home_bg_idx])


func _overlay_signature() -> String:
	return str([int(W), int(H), overlay, int(settings_scroll),
		int(rules_scroll), int(changelog_scroll), int(licenses_scroll), set_bgm, set_sfx,
		set_vib, set_fps, set_scale, set_bg, set_btn_style, card_tex_ready,
		int(overlay_t * 20), overlay_closing, announce_show,
		int(announce_t * 20), phase, int(settlement_scroll),
		int(safe_m), int(safe_b), _lan_sig(),
		# 更新弹窗/设置页检查结果必须进签名，否则签名不变覆盖层不重绘，
		# 弹窗查到了也画不出来（此前无弹窗的隐藏原因之一）
		update_show, int(update_t * 20), update_status, update_tag,
		update_inflight])


func _dyn_active() -> bool:
	if hp > wp:
		return true
	if state == "home":
		return overlay == "" or drag_card >= 0 or set_fps
	return true # 牌桌：倒计时/首出脉冲/思考点/状态栏在动态层


func _gyro_drift() -> Vector2:
	# 倾斜手机漂浮牌跟着晃：相对校准（进首页姿态为零点），
	# 避免绝对重力把牌压墙（安卓版踩过）。无传感器（网页/桌面）静默零漂移。
	if OS.has_feature("web"):
		return Vector2.ZERO
	var g := Input.get_gravity()
	if g.length() < 1.0:
		return Vector2.ZERO
	if not gyro_calibrated:
		gyro_base = g
		gyro_calibrated = true
		return Vector2.ZERO
	var d := g - gyro_base
	# 横屏映射：倾斜量转屏幕漂移力。Hayden 要求速度加快、响应更快：
	# 增益 14->42（3 倍）、封顶 90->260，轻倾就有明显漂移
	var f := Vector2(d.y, d.x) * 42.0
	if f.length() > 260.0:
		f = f.normalized() * 260.0
	return f


func _step_float_cards(delta: float) -> void:
	# 进首页重新校准零点
	var in_home := state == "home" and intro_done
	if in_home and not gyro_was_home:
		gyro_calibrated = false
	gyro_was_home = in_home
	var drift := _gyro_drift() if in_home else Vector2.ZERO
	# HomeView.step 物理：随机转向、目标速度、中央排斥、牌间分离、边界柔和转向
	var cw := _float_card_w()
	var margin := cw * 0.72
	# 漂浮牌全屏自由飘（初始避开人物脸即可），可拖到任意位置
	for i in float_cards.size():
		var c: Dictionary = float_cards[i]
		if not c["placed"]:
			c["pos"] = Vector2(safe_m + (c["rel"] as Vector2).x * _safe_w(),
				(c["rel"] as Vector2).y * _safe_h())
			c["placed"] = true
		if i == drag_card:
			continue
		var pos: Vector2 = c["pos"]
		var vel: Vector2 = c["vel"]
		vel += drift * delta
		# 漫游目标弱转向：每张牌朝全屏随机目标飘，到达/超时换目标，
		# 避免随机游走长期聚在一边；拖动松手后继续按目标飘
		c["wander_t"] = float(c.get("wander_t", 0.0)) - delta
		var wt: Vector2 = c.get("wander", Vector2(0.47, 0.55))
		var wpos := Vector2(safe_m + wt.x * _safe_w(), wt.y * _safe_h())
		var wdist := pos.distance_to(wpos)
		if wdist < 70.0 or float(c["wander_t"]) <= 0.0:
			c["wander"] = _random_wander()
			c["wander_t"] = rng.randf_range(6.0, 12.0)
		elif wdist > 1.0:
			vel += (wpos - pos) / wdist * 26.0 * delta
		vel = vel.rotated(rng.randf_range(-1, 1) * 1.9 * delta)
		if rng.randf() < delta * 0.22:
			c["target"] = rng.randf_range(30, 52)
		var speed := vel.length()
		if speed > 0.01:
			# 陀螺仪倾斜时目标速度同步抬高，不然速度归一化会把漂移压回去，
			# 倾斜越明显牌飘得越快（最高约 +140），松平后回落常规速度
			var eff_target := float(c["target"]) + drift.length() * 0.55
			var ns := speed + (eff_target - speed) * minf(1.0, delta * 2.2)
			vel = vel / speed * ns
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
		if pos.x < safe_m + margin + soft:
			vel.x += (safe_m + margin + soft - pos.x) * 2.6 * delta
		if pos.x > wp - safe_m - margin - soft:
			vel.x -= (pos.x - (wp - safe_m - margin - soft)) * 2.6 * delta
		if pos.y < margin + soft:
			vel.y += (margin + soft - pos.y) * 2.6 * delta
		if pos.y > _safe_h() - margin - soft:
			vel.y -= (pos.y - (_safe_h() - margin - soft)) * 2.6 * delta
		pos += vel * delta
		if pos.x < safe_m + margin:
			pos.x = safe_m + margin
			vel.x = absf(vel.x) * 0.85
		if pos.x > wp - safe_m - margin:
			pos.x = wp - safe_m - margin
			vel.x = -absf(vel.x) * 0.85
		if pos.y < margin:
			pos.y = margin
			vel.y = absf(vel.y) * 0.85
		if pos.y > _safe_h() - margin:
			pos.y = _safe_h() - margin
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
		if not _web_portrait():
			_draw_overlay()
		return
	if layer == 2:
		dyn_buttons.clear()
		if _web_portrait():
			_draw_rotate()
		else:
			_draw_dyn()
		return
	buttons.clear()
	if _web_portrait():
		# 静态层只铺深蓝渐变底，旋转提示卡片在动态层（手机图标动画）
		_grad_rect(Rect2(0, 0, wp, hp), NAVY_LIGHT, NAVY_DEEP, 0)
		return
	if state == "home":
		_draw_home()
	else:
		_draw_table()
	if overlay == "settings" and hp <= wp:
		_grad_rect(Rect2(0, 0, wp, hp), Color(0.01, 0.10, 0.12, 0.55),
			Color(0, 0, 0, 0.42), 0)


func _draw_dyn() -> void:
	# 动态层：每帧只重绘动画元素，静态画面在 bg 层保留
	if not intro_done:
		launch_t = intro_t
		_draw_launch()
		return
	if state == "home":
		_draw_float_cards()
		_draw_changelog_btn()
		_draw_status_bar()
		_draw_orient_diag()
	else:
		if phase != "dealing" and phase != "settlement":
			_draw_badge_dynamics(2, _seat_center(2), false)
			_draw_badge_dynamics(1, _seat_center(1), false)
			_draw_badge_dynamics(3, _seat_center(3), false)
			_draw_badge_dynamics(0, Vector2(safe_m + 12 + 47, _safe_h() - 23), true)
		if phase == "tribute":
			_draw_tribute_panel()
		if phase == "ai" and not peek and not (trustee and current_seat == 0):
			_draw_clock(_clock_pos(current_seat), countdown,
				set_scale / 100.0)
		if phase == "my" and not trustee and not peek and overlay == "":
			var scale := set_scale / 100.0
			var pos := _action_pos()
			var clock_c: Vector2
			if no_beat:
				clock_c = Vector2(pos.x - 192 * scale / 2 + 26 * scale, pos.y)
			else:
				clock_c = Vector2(pos.x - 472 * scale / 2 + 166 * scale, pos.y)
			_draw_clock(clock_c, countdown, scale)
		if first_mark_seat >= 0 and phase != "settlement" and (phase != "dealing"
				or deal_t >= DEAL_FIRST_MARK):
			_draw_first_mark()
		if phase == "dealing":
			_draw_dealing()
		_draw_bubbles()
		_draw_status_bar()


func _draw_orient_diag() -> void:
	# 临时诊断版（方向未修复，真机录屏读数定符号，修好后整段删）：
	# 首页左下实时显示 gravity、方向状态机、界面方向原始读数。
	# 全 ASCII 避免子集字体缺字；safeL/safeR 为安全区左右原始内缩 pt，
	# 灵动岛在哪侧哪侧内缩大，可判界面实际横屏侧。
	var g := Input.get_gravity()
	var iface := "?"
	match DisplayServer.screen_get_orientation():
		DisplayServer.SCREEN_LANDSCAPE:
			iface = "LANDSCAPE"
		DisplayServer.SCREEN_PORTRAIT:
			iface = "PORTRAIT"
		DisplayServer.SCREEN_REVERSE_LANDSCAPE:
			iface = "REV_LANDSCAPE"
		DisplayServer.SCREEN_REVERSE_PORTRAIT:
			iface = "REV_PORTRAIT"
		DisplayServer.SCREEN_SENSOR_LANDSCAPE:
			iface = "SENSOR_LAND"
		DisplayServer.SCREEN_SENSOR_PORTRAIT:
			iface = "SENSOR_PORT"
		DisplayServer.SCREEN_SENSOR:
			iface = "SENSOR"
	var safe_l := 0.0
	var safe_r := 0.0
	var sa := DisplayServer.get_display_safe_area()
	var win := DisplayServer.window_get_size()
	if win.x > 0 and wp > 0:
		var ppx := float(win.x) / wp
		safe_l = float(sa.position.x) / ppx
		safe_r = float(win.x - sa.position.x - sa.size.x) / ppx
	var lines := [
		"DIAG t=%.1f g.x=%+.2f g.y=%+.2f g.z=%+.2f" % [time, g.x, g.y, g.z],
		"state=%s intent=%.2f posture(ifR)=%s posture(ifL)=%s" % [
			orient_state, orient_intent_t,
			_orient_posture(g, true), _orient_posture(g, false)],
		"iface=%s win=%dx%d safeL=%.0f safeR=%.0f" % [
			iface, int(wp), int(hp), safe_l, safe_r],
		"last: " + orient_diag_log,
	]
	var fs := 12.5
	var pw := 0.0
	for ln in lines:
		pw = maxf(pw, _text_w(ln, fs))
	pw += 16
	var ph := lines.size() * 16.0 + 10.0
	var x0 := safe_m + 8.0
	var y0 := _safe_h() - ph - 6.0
	cv.draw_rect(R(x0, y0, pw, ph), Color(0, 0, 0, 0.72))
	cv.draw_rect(R(x0, y0, pw, ph), Color(0.4, 1.0, 0.5, 0.9), false, 1.2 * s)
	for i in lines.size():
		_text_left(x0 + 8, y0 + 13.0 + i * 16.0, lines[i], fs,
			Color(0.55, 1.0, 0.6) if i == 0 else Color(1, 1, 0.75))


func _draw_changelog_btn() -> void:
	# 首页右上角：开源许可（左）+ 更新日志（右），风格跟随设置按钮风格
	var fg := _home_fg()
	var log_w := 16 * 2 + 16 + 6 + _text_w("更新日志", 14)
	var log_r := Rect2(wp - safe_m - 14 - log_w, 6, log_w, 33)
	var lic_w := 16 * 2 + 16 + 6 + _text_w("开源许可", 14)
	var lic_r := Rect2(log_r.position.x - 10 - lic_w, 6, lic_w, 33)
	if overlay == "":
		_add_btn("licenses", lic_r)
		_add_btn("changelog", log_r)
	_home_btn(lic_r, false,
		press_button == "licenses" and press_kind == "button")
	_icon("doc", Vector2(lic_r.position.x + 16 + 8, lic_r.position.y + 16.5), 14, fg)
	_text_left(lic_r.position.x + 16 + 16 + 6, lic_r.position.y + 16.5, "开源许可", 14, fg)
	_home_btn(log_r, false,
		press_button == "changelog" and press_kind == "button")
	_icon("doc", Vector2(log_r.position.x + 16 + 8, log_r.position.y + 16.5), 14, fg)
	_text_left(log_r.position.x + 16 + 16 + 6, log_r.position.y + 16.5, "更新日志", 14, fg)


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
	# 冷启动随机一张：动漫美女持牌占左半屏，右半屏场景留标题按钮
	if home_bg_idx >= 0 and home_bg_idx < tex_home_bgs.size() \
			and tex_home_bgs[home_bg_idx]:
		cv.draw_texture_rect(tex_home_bgs[home_bg_idx],
			R(0, 0, wp, hp), false)
		return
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
	# 人物占左半屏，标题按钮区移到右半屏居中：标题 + 模式卡上下排 +
	# 联机行（网页版为下载 App 提示横幅）+ 规则/设置
	var show_lan := not _is_web()
	var cx := wp * 0.735
	var title_h := 62.0 + 6 + 17
	var mode_h := 72.0
	var lan_h := 41.0
	var small_h := 39.0
	var total := title_h + mode_h * 2 + lan_h + small_h + 40.0
	var y := maxf(46.0, (_safe_h() - total) / 2)
	# 标题 52pt 金字深阴影（亮背景上靠阴影衬托）
	_text(cx, y + 34, "一起来掼蛋", 52, Color(0, 0, 0, 0.55))
	_text(cx, y + 33, "一起来掼蛋", 52, Color(GOLD.r, GOLD.g, GOLD.b, 0.45))
	_text_shadow(cx, y + 31, "一起来掼蛋", 52, GOLD_LIGHT,
		Color(0, 0, 0, 0.75), 3)
	var sub := "◆ 两副牌 · 逢人配 · 升级打 A ◆"
	var sub_y := y + 62 + 6 + 8.5
	var sub_w := _text_w(sub, 14)
	_ornament(cx - sub_w / 2 - 10 - 32, sub_y, 64, true)
	_text(cx, sub_y + 1, sub, 14, Color(0, 0, 0, 0.65))
	_text(cx, sub_y, sub, 14, Color(CREAM.r, CREAM.g, CREAM.b, 0.95))
	_ornament(cx + sub_w / 2 + 10 + 32, sub_y, 64, false)
	y += title_h + 10
	# 模式卡右半屏上下排，宽 360
	var bw := minf(360.0, wp * 0.40)
	var x0 := cx - bw / 2
	_mode_card(Rect2(x0, y, bw, mode_h), "quick", "轻松短局", "快速开始",
		"只打一副牌 · 打完立即结算", false)
	y += mode_h + 10
	_mode_card(Rect2(x0, y, bw, mode_h), "full", "经典长局", "完整对局",
		"升级打 A · 进贡还贡，一路打到过 A", true)
	y += mode_h + 10
	if show_lan:
		# 局域网联机一排：padding h30 v9，图标+19pt标题+12.5pt说明（网页版删除此入口）
		var lan_title := "局域网联机"
		var lan_desc := "同 WiFi · 可添加 AI"
		var lan_w := 30 * 2 + 20 + 8 + _text_w(lan_title, 19) + 8 + _text_w(lan_desc, 12.5)
		var lan_r := Rect2(cx - lan_w / 2, y, lan_w, lan_h)
		if overlay == "":
			_add_btn("lan", lan_r)
		_home_btn(lan_r, false, press_button == "lan" and press_kind == "button")
		var lx := lan_r.position.x + 30
		_icon("wifi", Vector2(lx + 10, y + lan_h / 2), 19, _home_fg())
		lx += 20 + 8
		_text_left(lx, y + lan_h / 2, lan_title, 19, _home_fg())
		lx += _text_w(lan_title, 19) + 8
		_text_left(lx, y + lan_h / 2, lan_desc, 12.5, _home_fg(false, 0.85))
		y += lan_h + 10
	else:
		# 网页版提示横幅：局域网联机请下载 App 版，点击看说明
		var tip_txt := "局域网联机请下载 App 版 · 同 WiFi 与好友同桌对局"
		var tip_w := 30 * 2 + 24 + 8 + _text_w(tip_txt, 16.5) + 8 + _text_w(">", 16.5)
		var tip_r := Rect2(cx - tip_w / 2, y, tip_w, lan_h)
		if overlay == "":
			_add_btn("app_tip", tip_r)
		_home_btn(tip_r, false,
			press_button == "app_tip" and press_kind == "button")
		var tx := tip_r.position.x + 30
		cv.draw_string(emoji_font, Vector2(tx * s, (y + lan_h / 2 + 8) * s),
			"🎨", HORIZONTAL_ALIGNMENT_LEFT, -1, int(round(21 * s)), Color.WHITE)
		tx += 24 + 8
		_text_left(tx, y + lan_h / 2, tip_txt, 16.5, _home_fg())
		tx += _text_w(tip_txt, 16.5) + 8
		_text_left(tx, y + lan_h / 2, ">", 16.5, _home_fg(false, 0.85))
		y += lan_h + 10
	# 规则/设置小按钮并排 spacing14，padding h26 v10，16pt
	var small_defs := [["rules", "规则", "book"], ["settings", "设置", "gear"]]
	var widths: Array = []
	var sw_total := 14.0
	for d in small_defs:
		var w2 := 26 * 2 + 17 + 6 + _text_w(d[1], 16)
		widths.append(w2)
		sw_total += w2
	var sx := cx - sw_total / 2
	for i in small_defs.size():
		var r := Rect2(sx, y, widths[i], small_h)
		if overlay == "":
			_add_btn(small_defs[i][0], r)
		_home_btn(r, false,
			press_button == small_defs[i][0] and press_kind == "button")
		_icon(small_defs[i][2], Vector2(sx + 26 + 8.5, y + small_h / 2), 16, _home_fg())
		_text_left(sx + 26 + 17 + 6, y + small_h / 2, small_defs[i][1], 16, _home_fg())
		sx += widths[i] + 14
	# 版本号右下 trailing16 bottom10，13pt goldLight0.85
	var vt := APP_VERSION
	_text_left(wp - safe_m - 16 - _text_w(vt, 13), _safe_h() - 9 - 6.5, vt, 13,
		Color(0, 0, 0, 0.65))
	_text_left(wp - safe_m - 16 - _text_w(vt, 13), _safe_h() - 10 - 6.5, vt, 13,
		Color(GOLD_LIGHT.r, GOLD_LIGHT.g, GOLD_LIGHT.b, 0.95))
	if quick_note != "":
		var qw := _text_w(quick_note, 15) + 36
		var qr := Rect2(cx - qw / 2, 14, qw, 36)
		_info_panel(qr)
		_text(qr.get_center().x, qr.get_center().y, quick_note, 15, GOLD_LIGHT)


func _mode_card(r: Rect2, id: String, tag: String, title: String,
		desc: String, prominent: bool) -> void:
	if overlay == "":
		_add_btn(id, r)
	_home_btn(r, prominent,
		press_button == id and press_kind == "button")
	var cy := r.position.y + 8
	_text(r.get_center().x, cy + 6, tag, 12, _home_fg(prominent, 0.85))
	_text(r.get_center().x, cy + 30, title, 26, _home_fg(prominent))
	_text(r.get_center().x, cy + 53, desc, 12.5,
		_home_fg(prominent, 0.85))


func _draw_float_cards() -> void:
	var cw := _float_card_w()
	var ch := cw * 1.42
	for i in float_cards.size():
		var c: Dictionary = float_cards[i]
		if not c["placed"]:
			c["pos"] = Vector2(safe_m + (c["rel"] as Vector2).x * _safe_w(),
				(c["rel"] as Vector2).y * _safe_h())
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
			1.0, i == drag_card, false, false)
		cv.draw_set_transform(Vector2.ZERO, 0.0, Vector2.ONE)


func _init_status() -> void:
	# Web：navigator.getBattery() 异步读真实电量（Safari 不支持则保持未知，
	# 只画电池外框不造假）；原生端 _poll_status 走 OS 电源接口
	if OS.has_feature("web") and Engine.has_singleton("JavaScriptBridge"):
		var js: Object = Engine.get_singleton("JavaScriptBridge")
		js.eval("window.__gd_batt={level:-1,charging:false};"
			+ "if(navigator.getBattery){navigator.getBattery().then(function(b){"
			+ "var u=function(){window.__gd_batt={level:Math.round(b.level*100),charging:b.charging};};"
			+ "u();b.onlevelchange=u;b.onchargingchange=u;}).catch(function(){});}")
	_poll_status()


func _poll_status() -> void:
	if OS.has_feature("web"):
		if Engine.has_singleton("JavaScriptBridge"):
			var js: Object = Engine.get_singleton("JavaScriptBridge")
			var v: Variant = js.eval("(window.__gd_batt?window.__gd_batt.level:-1)"
				+ "+','+(window.__gd_batt&&window.__gd_batt.charging?1:0)"
				+ "+','+(navigator.onLine?1:0)")
			var parts := str(v).split(",")
			if parts.size() == 3:
				batt_percent = clampi(int(parts[0]), -1, 100)
				batt_charging = parts[1] == "1"
				net_online = parts[2] == "1"
	else:
		# 原生端预留真实电量接口：Godot 4.4 无电源 API，
		# iOS/Android 打包阶段接原生插件后在此填真实值，现保持未知不造假
		var nb := _native_battery()
		batt_percent = int(nb[0])
		batt_charging = bool(nb[1])
		net_online = true


func _native_battery() -> Array:
	# 返回 [电量百分比(-1未知), 是否充电]。iOS 走 Battery 插件
	# （ios/plugins/battery，UIDevice 真实电量）；无插件时降级
	# 只画电池外框不崩、不造假。安卓后续再接。
	if Engine.has_singleton("Battery"):
		var b: Object = Engine.get_singleton("Battery")
		if b != null and b.has_method("get_level"):
			return [clampi(int(b.call("get_level")), -1, 100),
				bool(b.call("is_charging"))]
	return [-1, false]


func _draw_status_bar() -> void:
	# 左上状态栏照 iOS v2.1.8 StatusBarView：时间13粗 + WiFi图标/文字11.5
	# + 电量百分比11.5/电池图标24x12，间距7，胶囊黑0.45金边0.35，
	# 内边距横10竖4，位置 leading12 top6，首页牌桌都显示，帧率排右侧
	# 网页版不显示电量：电池图标和百分比整段去掉，胶囊宽度自适应
	var dt := Time.get_time_dict_from_system()
	var time_txt := "%02d:%02d" % [dt["hour"], dt["minute"]]
	var net_txt := "WiFi" if net_online else "无网络"
	var show_batt := not _is_web()
	var batt_txt := ("%d%%" % batt_percent) if batt_percent >= 0 else ""
	var cream := Color(CREAM.r, CREAM.g, CREAM.b, 0.95)
	var w := 20.0 + _text_w(time_txt, 13) + 7 + 13 + 3 + _text_w(net_txt, 11.5)
	if show_batt:
		w += 7 + (0.0 if batt_txt == "" else _text_w(batt_txt, 11.5) + 3) + 24 + 1 + 2
	var r := Rect2(safe_m + 12, 6, w, 24)
	_rrect(r, Color(0, 0, 0, 0.45), Color(GOLD.r, GOLD.g, GOLD.b, 0.35), 1, 12)
	var cy := r.get_center().y
	var x := r.position.x + 10
	_text_left(x, cy, time_txt, 13, cream)
	x += _text_w(time_txt, 13) + 7
	_icon("wifi", Vector2(x + 6.5, cy), 13, cream)
	if not net_online:
		cv.draw_line(P(x, cy + 5), P(x + 13, cy - 5), cream, 1.4 * s, true)
	x += 13 + 3
	_text_left(x, cy, net_txt, 11.5, cream)
	x += _text_w(net_txt, 11.5)
	if show_batt:
		x += 7
		if batt_txt != "":
			_text_left(x, cy, batt_txt, 11.5, cream)
			x += _text_w(batt_txt, 11.5) + 3
		# 电池图标照 iOS：外框24x12圆角3.5，填充宽20*电量高8左内边2，
		# 低电量红、正常绿，充电叠白色闪电，正极小凸起2x5
		var br := Rect2(x, cy - 6, 24, 12)
		_rrect(br, Color(0, 0, 0, 0), Color(CREAM.r, CREAM.g, CREAM.b, 0.8), 1, 3.5)
		if batt_percent > 0:
			var low := batt_percent <= 20 and not batt_charging
			_rrect(Rect2(x + 2, cy - 4, 20.0 * batt_percent / 100.0, 8),
				Color.RED if low else Color(0.35, 0.85, 0.45),
				Color(0, 0, 0, 0), 0, 2)
		if batt_charging:
			var bc := Vector2(x + 12, cy)
			cv.draw_colored_polygon(PackedVector2Array([
				P(bc.x + 1.5, bc.y - 4.5), P(bc.x - 2.5, bc.y + 0.5),
				P(bc.x - 0.2, bc.y + 0.5), P(bc.x - 1.5, bc.y + 4.5),
				P(bc.x + 2.5, bc.y - 0.5), P(bc.x + 0.2, bc.y - 0.5)]),
				Color.WHITE)
		_rrect(Rect2(x + 25, cy - 2.5, 2, 5),
			Color(CREAM.r, CREAM.g, CREAM.b, 0.8), Color(0, 0, 0, 0), 0, 1)
	if set_fps:
		var ft := str(fps_value) + " FPS"
		var fr := Rect2(r.position.x + r.size.x + 8, 6, _text_w(ft, 12) + 16, 22)
		_rrect(fr, Color(0, 0, 0, 0.45), Color(0, 0, 0, 0), 0, 11)
		_text(fr.get_center().x, fr.get_center().y, ft, 12, GOLD_LIGHT)

func _draw_launch() -> void:
	# LaunchView 约2.3s：扇形牌 + 标题 + 副标题 + 版本（横屏布局）
	_draw_home_bg()
	var t := launch_t
	var fan := [["小王", ""], ["A", "♠"], ["K", "♥"], ["Q", "♦"],
		["J", "♣"], ["10", "♥"], ["大王", ""]]
	var cw := minf(86.0, wp * 0.115)
	var ch := cw * 1.42
	var fan_y := _safe_h() * 0.37
	for i in fan.size():
		var spread := float(i - 3)
		var p := clampf((t - 0.15 - i * 0.07) / 0.75, 0.0, 1.0)
		p = 1.0 - pow(1.0 - p, 3.0)
		var center := Vector2(wp / 2 + spread * cw * 0.60 * p,
			fan_y + spread * spread * 3.2 + (1 - p) * 96)
		cv.draw_set_transform(center * s, deg_to_rad(spread * 13 * p),
			Vector2.ONE * (0.55 + 0.45 * p))
		_draw_card(Rect2(-cw / 2, -ch / 2, cw, ch), fan[i][0], fan[i][1],
			clampf((t - 0.15 - i * 0.07) / 0.3, 0.0, 1.0), fan[i][1] == "",
			false, false)
		cv.draw_set_transform(Vector2.ZERO, 0.0, Vector2.ONE)
	var ta := clampf((t - 0.85) / 0.5, 0.0, 1.0)
	_text_shadow(wp / 2, fan_y + ch * 0.5 + 58, "一起来掼蛋", 52,
		Color(GOLD_LIGHT.r, GOLD_LIGHT.g, GOLD_LIGHT.b, ta),
		Color(0, 0, 0, 0.6 * ta), 3)
	_text(wp / 2, fan_y + ch * 0.5 + 98, "◆ 两副牌 · 逢人配 · 升级打 A ◆", 14,
		Color(CREAM.r, CREAM.g, CREAM.b, 0.85 * clampf((t - 1.05) / 0.45, 0, 1)))
	_text(wp / 2, _safe_h() - 16, APP_VERSION, 13,
		Color(GOLD_LIGHT.r, GOLD_LIGHT.g, GOLD_LIGHT.b,
			0.85 * clampf((t - 1.2) / 0.5, 0, 1)))


func _draw_rotate() -> void:
	# 网页版竖屏旋转提示页：渐变底 + 卡片 padding36 圆角24 + 手机往左旋转动画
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
	var hint := "若旋转手机没反应，请关闭系统「方向锁定」后再旋转"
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
	if state != "table" or phase in ["dealing", "settlement"]:
		return
	var margin := safe_m + 12.0
	var positions := {
		2: Vector2(wp / 2 + 122, 84),
		1: Vector2(margin + 140, _safe_h() * 0.34 - 44),
		3: Vector2(wp - margin - 140, _safe_h() * 0.34 - 44),
		0: Vector2(margin + 118, _hand_top() - 22),
	}
	for seat in bubble.keys():
		var text := str(bubble[seat])
		if text == "":
			continue
		var pos: Vector2 = positions[seat]
		var w := _text_w(text, 13.5) + 24
		if seat == 2:
			# 对家倒计时在徽章正下方，气泡左缘避开倒计时圆环（中心+40）
			pos.x = maxf(pos.x, wp / 2 + 40.0 + w / 2)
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


func _draw_tribute_panel() -> void:
	# 发牌后中央深蓝金边面板（照 iOS TableView 进贡面板）
	var elapsed := 1.6 - tribute_t
	var a := 1.0 # iOS 无入场动画
	if tribute_t < 0.3:
		a = clampf(tribute_t / 0.3, 0.0, 1.0)
	var pw := minf(520.0, wp - 48)
	var lines: Array = []
	for part in tribute_note.replace("。", "，").split("，"):
		if str(part).strip_edges() != "":
			lines.append(str(part).strip_edges())
	if lines.is_empty():
		lines = [tribute_note]
	var ph := 18.0 + 30.0 + 8.0 + lines.size() * 22.0 + 18.0
	var r := Rect2((wp - pw) / 2, _safe_h() * 0.44 - ph / 2, pw, ph)
	_shadow(r, Color(0, 0, 0, 0.55 * a), 22, 10)
	_grad_rect(r, Color(NAVY_LIGHT.r, NAVY_LIGHT.g, NAVY_LIGHT.b, 0.96 * a),
		Color(NAVY_DEEP.r, NAVY_DEEP.g, NAVY_DEEP.b, 0.96 * a), 22)
	_rrect(r, Color(0, 0, 0, 0),
		Color(GOLD.r, GOLD.g, GOLD.b, 0.9 * a), 1.8, 22)
	_rrect(r.grow(-5), Color(0, 0, 0, 0),
		Color(GOLD_LIGHT.r, GOLD_LIGHT.g, GOLD_LIGHT.b, 0.35 * a), 1, 18)
	_text(r.get_center().x, r.position.y + 33, "进贡", 22,
		Color(GOLD_LIGHT.r, GOLD_LIGHT.g, GOLD_LIGHT.b, a))
	for i in lines.size():
		_text(r.get_center().x, r.position.y + 66 + i * 22, lines[i], 15.5,
			Color(CREAM.r, CREAM.g, CREAM.b, a))


func _settlement_lines() -> Array:
	var pw := minf(560.0, wp - 48)
	var out: Array = []
	for para in settlement_text.split("\n"):
		if para.strip_edges() == "":
			continue
		out.append_array(_wrap(para, 16, pw - 72))
	return out


func _settlement_max_scroll() -> float:
	var lines := _settlement_lines()
	return maxf(0.0, lines.size() * 25.0 - _safe_h() * 0.42)


func _draw_settlement() -> void:
	# 遮罩盖住全部按钮防点穿（命中层在 _press 单独守卫）
	cv.draw_rect(Rect2(0, 0, W, H), Color(0, 0, 0, 0.5))
	var pw := minf(560.0, wp - 48)
	var lines := _settlement_lines()
	var text_h := minf(lines.size() * 25.0, _safe_h() * 0.42)
	var ph := 28.0 + 40.0 + 14.0 + text_h + 14.0 + 50.0 + 28.0
	ph = minf(ph, _safe_h() - 24)
	var r := Rect2((wp - pw) / 2, (_safe_h() - ph) / 2, pw, ph)
	_shadow(r, Color(0, 0, 0, 0.6), 22, 10)
	_grad_rect(r, NAVY_LIGHT, NAVY_DEEP, 22)
	_rrect(r, Color(0, 0, 0, 0), GOLD, 1.8, 22)
	var title := settlement_title if settlement_title != "" else "本局结束"
	_text(r.get_center().x, r.position.y + 28 + 20, title, 32, GOLD_LIGHT)
	var ty := r.position.y + 28 + 40 + 14
	settlement_scroll = clampf(settlement_scroll, 0,
		maxf(0.0, lines.size() * 25.0 - text_h))
	for i in lines.size():
		var ly := ty + 12.5 + i * 25.0 - settlement_scroll
		if ly < ty + 6 or ly > ty + text_h - 4:
			continue
		_text(r.get_center().x, ly, lines[i], 16, CREAM)
	if lines.size() * 25.0 > text_h + 1:
		var sx := r.position.x + pw - 22
		var sy := ty + text_h / 2
		cv.draw_colored_polygon(PackedVector2Array([P(sx - 5, sy - 4),
			P(sx + 5, sy - 4), P(sx, sy - 11)]),
			Color(GOLD_LIGHT.r, GOLD_LIGHT.g, GOLD_LIGHT.b, 0.7))
		cv.draw_colored_polygon(PackedVector2Array([P(sx - 5, sy + 4),
			P(sx + 5, sy + 4), P(sx, sy + 11)]),
			Color(GOLD_LIGHT.r, GOLD_LIGHT.g, GOLD_LIGHT.b, 0.7))
	var by := r.position.y + ph - 28 - 50
	if net_role == "guest":
		var glabel := "回到首页" if mode == "quick" else "等待房主开始下一局"
		var gbw := _text_w(glabel, 20) + 104
		var gb := Rect2(r.get_center().x - gbw / 2, by, gbw, 50)
		_navy_gold_btn(gb, true)
		_text(gb.get_center().x, gb.get_center().y, glabel, 20,
			Color(0.25, 0.15, 0.0))
		_add_btn("home" if mode == "quick" else "next_round", gb)
	elif mode == "quick":
		var bw := minf(210.0, (pw - 72 - 16) / 2)
		var b1 := Rect2(r.get_center().x - bw - 8, by, bw, 50)
		var b2 := Rect2(r.get_center().x + 8, by, bw, 50)
		_navy_gold_btn(b1, true)
		_text(b1.get_center().x, b1.get_center().y, "再来一局", 20,
			Color(0.25, 0.15, 0.0))
		_add_btn("play_again", b1)
		_navy_gold_btn(b2, false)
		_text(b2.get_center().x, b2.get_center().y, "回到首页", 20, GOLD_LIGHT)
		_add_btn("home", b2)
	else:
		var label := "回到首页" if mode == "quick" else \
			("重新开赛" if match_over else "下一局")
		var bw2 := _text_w(label, 20) + 104
		var b3 := Rect2(r.get_center().x - bw2 / 2, by, bw2, 50)
		_navy_gold_btn(b3, true)
		_text(b3.get_center().x, b3.get_center().y, label, 20,
			Color(0.25, 0.15, 0.0))
		_add_btn("next_round", b3)

func _draw_table_bg() -> void:
	if not tex_bgs.has(set_bg) or tex_bgs[set_bg] == null:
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


func _info_panel(r: Rect2, alpha: float = 1.0) -> void:
	# 级牌框/播报栏/首出徽章与对局按钮同步风格：
	# A 玉石绿金边云纹，B 霓虹斜切，默认深蓝玻璃金边
	if set_btn_style == "guofeng":
		_rrect(Rect2(r.position + Vector2(0, 3), r.size),
			Color(0, 0, 0, 0.45 * alpha), Color(0, 0, 0, 0), 0, 14)
		_grad_rect(r, _a(GOLD_LIGHT, alpha), _a(GOLD_DARK, alpha), 14)
		var inner := r.grow(-2.0)
		_grad_rect(inner, _a(Color(0.07, 0.38, 0.28, 0.96), alpha),
			_a(Color(0.02, 0.20, 0.15, 0.97), alpha), 12)
		_rrect(inner.grow(-3.0), Color(0, 0, 0, 0),
			Color(0.98, 0.82, 0.45, 0.55 * alpha), 1.0, 9)
		var cc := Color(0.98, 0.82, 0.45, 0.9 * alpha)
		for corner in [r.position + Vector2(9, 9),
				r.position + Vector2(r.size.x - 9, 9),
				r.position + Vector2(9, r.size.y - 9),
				r.position + r.size - Vector2(9, 9)]:
			cv.draw_arc(P(corner.x, corner.y), 4.5 * s, 0, TAU * 0.78, 20,
				cc, 1.6 * s, true)
			cv.draw_arc(P(corner.x, corner.y), 2.0 * s, 0, TAU * 0.78, 14,
				cc, 1.3 * s, true)
	elif set_btn_style == "esport":
		var cut := minf(14.0, r.size.y * 0.32)
		var neon := Color(0.20, 0.85, 1.0)
		cv.draw_colored_polygon(_cut_poly(r.grow(3.5), cut + 3.5),
			Color(neon.r, neon.g, neon.b, 0.22 * alpha))
		cv.draw_colored_polygon(_cut_poly(
			Rect2(r.position + Vector2(0, 3), r.size), cut),
			Color(0, 0, 0, 0.5 * alpha))
		cv.draw_colored_polygon(_cut_poly(r, cut), _a(neon, alpha))
		cv.draw_colored_polygon(_cut_poly(r.grow(-1.8), cut - 1.8),
			_a(Color(0.05, 0.07, 0.16, 0.97), alpha))
		var e := r.position + r.size
		cv.draw_line(P(e.x - cut - 10, e.y - 1.8),
			P(e.x - 1.8, e.y - cut + 8), _a(neon, alpha), 2.2 * s, true)
	else:
		_rrect(Rect2(r.position + Vector2(0, 3), r.size),
			Color(0, 0, 0, 0.45 * alpha), Color(0, 0, 0, 0), 0, 14)
		_grad_rect(r, _a(GOLD_LIGHT, alpha), _a(GOLD_DARK, alpha), 14)
		var inner2 := r.grow(-1.5)
		_grad_rect(inner2, _a(Color(0.13, 0.24, 0.46, 0.94), alpha),
			_a(Color(0.03, 0.08, 0.20, 0.96), alpha), 12.5)
		var hl := Rect2(inner2.position + Vector2(14, 1.5),
			Vector2(inner2.size.x - 28, inner2.size.y * 0.38))
		_grad_rect(hl, Color(1, 1, 1, 0.14 * alpha),
			Color(1, 1, 1, 0.0), hl.size.y / 2.0)
		_rrect(inner2, Color(0, 0, 0, 0),
			Color(1, 1, 1, 0.16 * alpha), 0.8, 12.5)


func _draw_level_panel() -> void:
	# frame宽160 position(82,64)，padding h12 v9，两行13/12 spacing2
	var r := Rect2(safe_m + 2, 64 - 25.5, 160, 51)
	_info_panel(r)
	_text_left(safe_m + 2 + 12, 64 - 9, "我方 " + Guandan.rank_text(team_level_idx[0] + 2)
		+ " · 对方 " + Guandan.rank_text(team_level_idx[1] + 2), 13,
		_btn_fg("normal"))
	_text_left(safe_m + 2 + 12, 64 + 9, "本局打 " + Guandan.rank_text(round_level)
		+ " · 逢人配 ♥" + Guandan.rank_text(round_level), 12,
		_a(_btn_fg("normal"), 0.85))


func _draw_message_pill() -> void:
	if broadcast == "" or phase == "dealing":
		return
	# 宽176 position(254,62)，喇叭11 + 文字12.5 padding h12 v9
	var lines := _wrap(broadcast, 12.5, 176 - 24 - 11 - 7)
	var lh := 15.0 + 2.5
	var h := maxf(51.0, lines.size() * lh + 18)
	var r := Rect2(safe_m + 2 + 160 + 4, 62 - h / 2, 176, h)
	_info_panel(r)
	_icon("megaphone", Vector2(r.position.x + 12 + 5.5, r.position.y + 9 + 7),
		11, _btn_fg("normal"))
	for i in lines.size():
		_text_left(r.position.x + 12 + 11 + 7,
			r.position.y + 9 + lh * i + lh / 2, lines[i], 12.5,
			_btn_fg("normal"))


func _draw_top_right() -> void:
	# 规则/设置/首页/重开：圆形图标钮直径40 + 下方小字，右对齐安全区
	var defs := [["rules", "规则", "book"], ["settings", "设置", "gear"],
		["home", "首页", "house"], ["restart", "重开", "restart"]]
	var cell := 48.0
	var total := cell * 4 + 6.0 * 3
	var x := wp - safe_m - 12 - total
	for i in defs.size():
		var c := Vector2(x + cell / 2, 24)
		var r := Rect2(x, 6, cell, 54)
		if overlay == "":
			_add_btn(defs[i][0], r)
		var pressed: bool = press_button == defs[i][0] and press_kind == "button"
		var cc := c + Vector2(0, 1.5 if pressed else 0)
		var ring := GOLD
		var core := Color(0.08, 0.17, 0.38, 0.96)
		var fg2 := GOLD_LIGHT
		if set_btn_style == "guofeng":
			core = Color(0.04, 0.30, 0.22, 0.97)
			fg2 = Color(0.98, 0.88, 0.62)
		elif set_btn_style == "esport":
			ring = Color(0.20, 0.85, 1.0)
			core = Color(0.05, 0.07, 0.16, 0.97)
			fg2 = Color(0.75, 0.95, 1.0)
			cv.draw_circle(P(cc.x, cc.y), 23 * s,
				Color(0.20, 0.85, 1.0, 0.20))
		cv.draw_circle(P(cc.x, cc.y + 3), 20 * s, Color(0, 0, 0, 0.40))
		cv.draw_circle(P(cc.x, cc.y), 20 * s, ring)
		cv.draw_circle(P(cc.x, cc.y), 17 * s, core)
		cv.draw_arc(P(cc.x, cc.y), 17 * s, PI * 1.05, PI * 1.75, 28,
			Color(1, 1, 1, 0.35), 1.6 * s, true)
		_icon(defs[i][2], cc, 17, fg2)
		_text(c.x, 50, defs[i][1], 10.5, fg2)
		x += cell + 6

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
	var tx := r.position.x + (pad_h + avatar + 8) * scale
	var fi := finished.find(seat)
	if fi >= 0:
		var labels := ["头游", "二游", "三游", "末游"]
		var cols := [Color(0.92, 0.30, 0.18), Color(0.95, 0.55, 0.16),
			Color(0.25, 0.48, 0.85), Color(0.45, 0.48, 0.54)]
		var lw := _text_w(labels[fi], 11) + 14
		var lr := Rect2(ac.x - lw / 2, center.y - h * scale / 2 - 11 + (16.0 if seat == 2 else 0.0), lw, 20)
		_rrect(lr, cols[fi], GOLD_LIGHT, 1.0, 10)
		_text(lr.get_center().x, lr.get_center().y, labels[fi], 11, Color.WHITE)
	_text_left(tx, center.y - 8, names[seat], 14,
		GOLD_LIGHT if is_current else CREAM)
	_text_left(tx, center.y + 9,
		"已出完" if finished.has(seat) else "剩 " + str(counts[seat]) + " 张", 11.5,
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
		if finished.has(seat):
			var tw2 := _text_w("已出完", 15) + 28
			var r2 := Rect2(center.x - tw2 / 2, center.y - 15, tw2, 30)
			_rrect(r2, Color(0, 0, 0, 0.42),
				Color(GOLD.r, GOLD.g, GOLD.b, 0.55), 1, 15)
			_text(center.x, center.y, "已出完", 15, GOLD_LIGHT)
		return
	# miniCards cardW36 step19（>6张15），下方牌型名胶囊
	var cw := 36.0
	var ch := cw * 1.42
	var step := 15.0 if cards.size() > 6 else 19.0
	var total := cw + step * float(cards.size() - 1)
	var is_last := not last_play.is_empty() and int(last_play["seat"]) == seat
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


func _draw_clock(center: Vector2, value: float, scale: float) -> void:
	# ClockRingView size52*scale，深蓝底金边，进度环≤5变红脉冲
	var urgent := value <= 5.0
	var size := 52.0 * scale
	if urgent and int(ceil(value)) % 2 == 0:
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
	var frac := clampf(value / 15.0, 0.0, 1.0)
	cv.draw_arc(center * s, ring_r * s, -PI / 2, -PI / 2 + TAU * frac, 56,
		Color.RED if urgent else GOLD, 4.0 * scale * s, true)
	_icon("alarm", center + Vector2(0, -11 * scale), 10 * scale,
		Color.RED if urgent else GOLD)
	_text(center.x, center.y + 8 * scale, str(maxi(0, int(ceil(value)))), 20 * scale,
		Color(1.0, 0.45, 0.42) if urgent else CREAM)


func _draw_hand() -> void:
	var alpha := 0.4 if peek else 1.0
	var dim := trustee or no_beat
	if _viewing_partner():
		var cards: Array = hands[2]
		var cw := _card_w()
		var step: float = minf(cw * 0.64, (wp - 24 - safe_m * 2 - cw) / float(maxi(1, cards.size() - 1))) if cards.size() > 1 else 0.0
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
				var idx: int = grp[row]
				_draw_card(rects[idx], hand[idx]["rank"], hand[idx]["suit"],
					alpha, selected[idx], dim)
			# 竖排标签贴底牌左下角
			var tag := _group_tag(grp)
			if tag != "":
				var bottom_idx: int = grp[0]
				var lift := float(sel_lift[bottom_idx]) if bottom_idx < sel_lift.size() else 0.0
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
	if no_beat and not trustee:
		var cy := _hand_top() + _hand_h() - 6 - _card_w() * 0.71
		for off in [Vector2(1.6, 1.6), Vector2(-1.6, 1.6),
				Vector2(1.6, -1.6), Vector2(-1.6, -1.6)]:
			_text(wp / 2 + off.x, cy - 12 + off.y, "当前没有大过上家的牌", 25,
				Color(0.45, 0.22, 0.0))
			_text(wp / 2 + off.x, cy + 16 + off.y, "（点击空白处过牌）", 16,
				Color(0.45, 0.22, 0.0))
		_text(wp / 2, cy - 12, "当前没有大过上家的牌", 25, GOLD_LIGHT)
		_text(wp / 2, cy + 16, "（点击空白处过牌）", 16, GOLD_LIGHT)
	elif trustee:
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
	if tag == "钢板":
		return Color(0.35, 0.25, 0.75)
	if tag.contains("连对"):
		return Color(0.20, 0.35, 0.80)
	if tag == "三带二":
		return Color(0.85, 0.45, 0.08)
	if tag == "三张":
		return Color(0.05, 0.50, 0.55)
	if tag.contains("顺"):
		return Color(0.10, 0.55, 0.25)
	return Color(0.35, 0.38, 0.45)

func _draw_bottom_bar() -> void:
	# 底栏背景全宽高50（bottomBarH+4）顶部金线；控件高46
	var bar := Rect2(0, _safe_h() - 48, wp, 50)
	var bar_col := Color(0.03, 0.05, 0.10, 0.72)
	var bar_line := Color(GOLD.r, GOLD.g, GOLD.b, 0.45)
	if set_btn_style == "guofeng":
		bar_col = Color(0.02, 0.10, 0.08, 0.78)
	elif set_btn_style == "esport":
		bar_col = Color(0.04, 0.03, 0.10, 0.80)
		bar_line = Color(0.20, 0.85, 1.0, 0.55)
	cv.draw_rect(RR(bar), bar_col)
	cv.draw_rect(R(0, _safe_h() - 48, wp, 1), bar_line)
	# 己方紧凑徽章左下
	_draw_seat_badge(0, Vector2(safe_m + 12 + 47, _safe_h() - 23), true)
	if overlay != "":
		return
	# 花色圆形徽章按钮 直径42 spacing10：金环+深蓝芯+花色字
	var suits := ["♠", "♥", "♣", "♦"]
	var sx := wp / 2 - (42 * 4 + 10 * 3) / 2
	for i in 4:
		var r := Rect2(sx + i * 52, _safe_h() - 23 - 21, 42, 42)
		_add_btn("suit_" + suits[i], r)
		var has: bool = _suit_available(suits[i])
		var active := _is_my_turn()
		var alpha := 1.0 if active else 0.75
		var c := r.get_center()
		if press_button == "suit_" + suits[i] and press_kind == "button":
			c.y += 1.5
			alpha *= 0.88
		# 阴影 + 激活光环 + 金环 + 芯
		var glow_col := Color(1.0, 0.78, 0.25, 0.28 * alpha)
		var ring_col := GOLD if has else Color(0.35, 0.38, 0.43)
		var core_col := Color(0.10, 0.20, 0.42) if has \
			else Color(0.10, 0.12, 0.17)
		if set_btn_style == "guofeng" and has:
			core_col = Color(0.05, 0.34, 0.25)
		elif set_btn_style == "esport":
			glow_col = Color(0.72, 0.30, 1.0, 0.32 * alpha)
			if has:
				ring_col = Color(0.20, 0.85, 1.0)
				core_col = Color(0.05, 0.07, 0.16)
		cv.draw_circle(P(c.x, c.y + 3), 21 * s, Color(0, 0, 0, 0.40 * alpha))
		if has:
			cv.draw_circle(P(c.x, c.y), 24.5 * s, glow_col)
		cv.draw_circle(P(c.x, c.y), 21 * s, _a(ring_col, alpha))
		cv.draw_circle(P(c.x, c.y), 17.5 * s, _a(core_col, alpha))
		cv.draw_arc(P(c.x, c.y), 17.5 * s, PI * 1.05, PI * 1.75, 24,
			Color(1, 1, 1, 0.35 * alpha), 1.6 * s, true)
		var red := i == 1 or i == 3
		_text(c.x, c.y, suits[i], 20,
			(Color(1.0, 0.36, 0.42) if red else CREAM) if has
			else Color(0.42, 0.45, 0.50, alpha))
	# 右下托管 + 理牌/还原 spacing8，14.5pt padding h15 v8
	var labels := [["trustee", "托管中" if trustee else "托管"],
		["sort", "还原" if grouped else "理牌"]]
	var widths: Array = []
	var total := 8.0
	for d in labels:
		var w2 := 15 * 2 + _text_w(d[1], 14.5)
		widths.append(w2)
		total += w2
	var x := wp - safe_m - 12 - total
	for i in labels.size():
		var r := Rect2(x, _safe_h() - 23 - 18, widths[i], 36)
		_add_btn(labels[i][0], r)
		_game_btn(r, "primary" if labels[i][0] == "trustee" and trustee
			else "normal",
			press_button == labels[i][0] and press_kind == "button")
		_text(r.get_center().x, r.get_center().y, labels[i][1], 14.5,
			_btn_fg("primary" if labels[i][0] == "trustee" and trustee
				else "normal"))
		x += widths[i] + 8


func _draw_action_cluster() -> void:
	# 胶囊操作组：不出128 - 倒计时52 - 提示128 - 出牌128（三按钮等大）
	var scale := set_scale / 100.0
	var pos := _action_pos()
	var can_pass := not last_play.is_empty() and int(last_play["seat"]) != 0
	var can_play := _can_play_selected()
	if no_beat:
		var total := (52 + 12 + 128) * scale
		var r := Rect2(pos.x - total / 2 + 64 * scale,
			pos.y - 27 * scale, 128 * scale, 54 * scale)
		_add_btn("pass", r)
		_game_btn(r, "normal",
			press_button == "pass" and press_kind == "button")
		_btn_icon("pass", Vector2(r.position.x + 30 * scale, pos.y),
			26 * scale, _btn_fg("normal"))
		_text(r.position.x + 78 * scale, pos.y, "不出", 21 * scale,
			_btn_fg("normal"))
		return
	var defs := [["pass", "不出", 128.0, 54.0, can_pass],
		["hint", "提示", 128.0, 54.0, true],
		["play", "出牌", 128.0, 54.0, can_play]]
	var total2 := 472.0 * scale
	var x2 := pos.x - total2 / 2
	for i in 3:
		if i == 1:
			x2 += 64 * scale # 倒计时圆环在动态层画
		var bw: float = defs[i][2] * scale
		var bh: float = defs[i][3] * scale
		var r := Rect2(x2, pos.y - bh / 2, bw, bh)
		_add_btn(defs[i][0], r)
		# 操作组三按钮同款同色同尺寸，仅禁用时变灰
		var variant := "dim" if not defs[i][4] else "normal"
		_game_btn(r, variant,
			press_button == defs[i][0] and press_kind == "button",
			1.0 if defs[i][4] else 0.72)
		var fg := _btn_fg(variant, defs[i][4])
		var icon_x := r.position.x + 32.0 * scale
		_btn_icon(defs[i][0], Vector2(icon_x, pos.y),
			27.0 * scale, fg)
		_text(r.position.x + bw - 40.0 * scale, pos.y,
			defs[i][1], 21.0 * scale, fg)
		x2 += bw + 12 * scale

func _draw_first_mark() -> void:
	# 首出徽章宽98 position(w-64,92)，下移避开右上按钮小字，光圈收小
	# 入场（FirstMarkView）：2.48s 起右侧滑入 + 弹跳缩放 + 轻旋回正，
	# spring(response 0.48, damping 0.55) 近似 easeOutBack；之后呼吸光晕
	var center := Vector2(wp - safe_m - 64, 92)
	var enter := 1.0
	if phase == "dealing":
		enter = clampf((deal_t - DEAL_FIRST_MARK) / 0.48, 0.0, 1.0)
	var e := _ease_out_back(enter)
	var alpha := clampf(enter * 3.0, 0.0, 1.0)
	var scale := lerpf(0.3, 1.0, e)
	var offset_x := 52.0 * (1.0 - e)
	var rot := deg_to_rad(8.0 * (1.0 - e))
	var pulse := 0.5 + 0.5 * sin(time * 6.0)
	cv.draw_set_transform((center + Vector2(offset_x, 0)) * s, rot,
		Vector2(scale, scale))
	var r := Rect2(-49, -23, 98, 46)
	var accent := GOLD
	if set_btn_style == "esport":
		accent = Color(0.20, 0.85, 1.0)
	_rrect(r.grow(3), Color(accent.r, accent.g, accent.b,
		(0.10 + 0.08 * pulse) * alpha), Color(0, 0, 0, 0), 0, 18)
	_info_panel(r, alpha)
	var ac := Vector2(-49 + 10 + 15, 0)
	cv.draw_circle(ac * s, 15 * s, _a(accent, alpha))
	cv.draw_arc(ac * s, 15 * s, 0, TAU, 40,
		Color(1.0, 0.95, 0.75, alpha), 1.4 * s, true)
	# 箭头指向座位：右家向下、对家左上、左家向左、自己左下
	var dirs := {0: Vector2(-0.7, 0.7), 1: Vector2(-1, 0),
		2: Vector2(-0.7, -0.7), 3: Vector2(0, 1)}
	var d: Vector2 = dirs.get(first_mark_seat, Vector2(-0.7, 0.7))
	var tip := ac + d * 8
	var perp := Vector2(-d.y, d.x)
	cv.draw_line((ac - d * 7) * s, tip * s,
		Color(0.35, 0.20, 0.0, alpha), 2.6 * s, true)
	cv.draw_colored_polygon(PackedVector2Array([
		(tip + d * 4) * s, (tip + perp * 4.5) * s, (tip - perp * 4.5) * s]),
		Color(0.35, 0.20, 0.0, alpha))
	_text_left(-49 + 47, -8, "首 出", 17, _a(_btn_fg("normal"), alpha))
	_text_left(-49 + 47, 10, names[first_mark_seat], 11,
		_a(_btn_fg("normal"), 0.92 * alpha))
	for i in 7:
		var pts := [Vector2(-52, -22), Vector2(-30, -30), Vector2(6, -32),
			Vector2(40, -26), Vector2(54, -4), Vector2(34, 26), Vector2(-44, 24)]
		var a := (0.3 + 0.7 * absf(sin(time * 4.2 + i * 0.9))) * alpha
		_text(pts[i].x, pts[i].y, "★", 9,
			Color(accent.r, accent.g, accent.b, a))
	cv.draw_set_transform(Vector2.ZERO, 0.0, Vector2.ONE)


# ---------------- 发牌动画（DealAnimationView.swift 逐项搬） ----------------

func _ease_out_cubic(v: float) -> float:
	var t := clampf(v, 0.0, 1.0)
	return 1.0 - pow(1.0 - t, 3.0)


func _ease_in_out(v: float) -> float:
	var t := clampf(v, 0.0, 1.0)
	return t * t * (3.0 - 2.0 * t)


func _ease_out_back(v: float) -> float:
	var t := clampf(v, 0.0, 1.0)
	var c := 1.70158
	return 1.0 + (c + 1.0) * pow(t - 1.0, 3.0) + c * pow(t - 1.0, 2.0)


func _bezier(from: Vector2, control: Vector2, to: Vector2,
		t: float) -> Vector2:
	var u := 1.0 - t
	return from * (u * u) + control * (2.0 * u * t) + to * (t * t)


func _kf(t: float, values: Array, times: Array) -> float:
	# CAKeyframeAnimation 线性插值（values/times 等长，times 升序）
	if t <= float(times[0]):
		return float(values[0])
	for i in range(1, times.size()):
		if t <= float(times[i]):
			var span := float(times[i]) - float(times[i - 1])
			var p := 0.0 if span <= 0.0 else (t - float(times[i - 1])) / span
			return lerpf(float(values[i - 1]), float(values[i]), p)
	return float(values[values.size() - 1])


func _pile_pos(seat: int) -> Vector2:
	# pilePosition：左右内移避徽章，对家顶中
	var side_x := minf(198.0, _safe_w() * 0.27)
	match seat:
		1:
			return Vector2(safe_m + side_x, _safe_h() * 0.38)
		2:
			return Vector2(wp / 2, maxf(130.0, _safe_h() * 0.26))
		3:
			return Vector2(wp - safe_m - side_x, _safe_h() * 0.38)
	return Vector2(wp / 2, _hand_top() - 66)


func _draw_deal_card_centered(center: Vector2, cw: float, rot: float,
		scale: float, alpha: float, rank: String, suit: String) -> void:
	# 牌面贴预渲染纹理（_draw_card 缓存命中一次贴图），rank 空=牌背
	if alpha <= 0.003:
		return
	cv.draw_set_transform(center * s, rot, Vector2(scale, scale))
	if rank == "":
		_draw_card_back(Rect2(-cw / 2, -cw * 0.71, cw, cw * 1.42), alpha)
	else:
		_draw_card(Rect2(-cw / 2, -cw * 0.71, cw, cw * 1.42),
			rank, suit, alpha)
	cv.draw_set_transform(Vector2.ZERO, 0.0, Vector2.ONE)


func _draw_dealing() -> void:
	# 中央牌堆 (w/2, h*0.40) 逆时针连发己方→右→对→左，
	# 己方牌面飞入抬高底排→理牌滑入， 三家落摞，级牌提示+首出标记
	var deck := Vector2(wp / 2, _safe_h() * 0.40)
	var t := deal_t
	# 三家落摞（飞牌之下）：8 张牌背 36 宽随落牌逐张出现
	for seat in [1, 2, 3]:
		var center := _pile_pos(seat)
		var rotation := deg_to_rad(-90.0 if seat == 1
			else (90.0 if seat == 3 else 0.0))
		for i in 8:
			var needed := i * 4 + 1
			var flight_index := (needed + 1) / 2 - 1
			var appear := DEAL_START \
				+ float(flight_index * 4 + seat) * DEAL_EMIT \
				+ DEAL_FLIGHT + 0.03
			var alpha := clampf((t - appear) / 0.08, 0.0, 1.0)
			if alpha <= 0.0:
				continue
			var offset := float(i) - 3.5
			var pos := center + Vector2(
				offset * 2.0 if seat == 2 else offset * 10.0,
				offset * 9.0 if seat == 2 else offset * 1.5)
			_draw_deal_card_centered(pos, 36.0, rotation, 1.0, alpha, "", "")
	# 飞牌 56 手：先算己方（z 50+index），再三家（z 60+emission*0.1）
	var rects := _hand_rects()
	var cw := _card_w()
	for emission in DEAL_EMISSIONS:
		var seat: int = [0, 3, 2, 1][emission % 4]
		if seat != 0:
			continue
		var flight_index := emission / 4
		for pair in 2:
			var index := flight_index * 2 + pair
			if index >= hand.size():
				continue
			var start := DEAL_START + emission * DEAL_EMIT + pair * 0.035
			if t < start:
				continue
			var final_pos: Vector2 = (rects[index] as Rect2).get_center()
			var raised := Vector2(wp / 2 + (final_pos.x - wp / 2) * 0.97,
				final_pos.y - 28)
			var control := Vector2(
				(deck.x + raised.x) / 2 + float(index % 3 - 1) * 26,
				minf(deck.y, raised.y) - 46)
			var tilt := deg_to_rad(float(index % 5 - 2) * 2.2)
			var flight_end := start + DEAL_FLIGHT
			var pos: Vector2
			if t < flight_end:
				pos = _bezier(deck, control, raised,
					_ease_out_cubic((t - start) / DEAL_FLIGHT))
			elif t < DEAL_SETTLE_START:
				pos = raised
			elif t < DEAL_SETTLE_END:
				pos = raised.lerp(final_pos, _ease_in_out(
					(t - DEAL_SETTLE_START)
					/ (DEAL_SETTLE_END - DEAL_SETTLE_START)))
			else:
				pos = final_pos
			var rot := _kf(t,
				[deg_to_rad(-16.0), tilt, tilt, 0.0],
				[start, flight_end, DEAL_SETTLE_START, DEAL_SETTLE_END])
			var scale := _kf(t, [0.78, 1.17, 1.07, 1.07, 1.0],
				[start, start + DEAL_FLIGHT / 2, flight_end,
					DEAL_SETTLE_START, DEAL_SETTLE_END])
			var dur := DEAL_SETTLE_END - start
			var alpha := _kf(t, [0.0, 1.0, 1.0],
				[start, start + dur * 0.02, DEAL_SETTLE_END])
			_draw_deal_card_centered(pos, cw, rot, scale, alpha,
				hand[index]["rank"], hand[index]["suit"])
	for emission in DEAL_EMISSIONS:
		var seat: int = [0, 3, 2, 1][emission % 4]
		if seat == 0:
			continue
		var flight_index := emission / 4
		var pair_count := 2 if flight_index < 13 else 1
		for pair in pair_count:
			var start := DEAL_START + emission * DEAL_EMIT + pair * 0.03
			var dur := DEAL_FLIGHT + 0.04
			if t < start or t > start + dur:
				continue
			var pile := _pile_pos(seat)
			var fan := float(flight_index % 5 - 2) * 5.0
			var target := pile + Vector2(
				fan * 0.4 if seat == 2 else fan,
				fan if seat == 2 else fan * 0.15)
			var control := Vector2((deck.x + target.x) / 2,
				minf(deck.y, target.y) - 52)
			var end_rot := deg_to_rad(-90.0 if seat == 1
				else (90.0 if seat == 3 else 0.0))
			var flight_end := start + DEAL_FLIGHT
			var pos := target
			if t < flight_end:
				pos = _bezier(deck, control, target,
					_ease_out_cubic((t - start) / DEAL_FLIGHT))
			var rot := _kf(t, [deg_to_rad(-18.0), end_rot, end_rot],
				[start, flight_end, start + dur])
			var scale := _kf(t, [0.80, 1.12, 1.0, 1.0],
				[start, start + DEAL_FLIGHT / 2, flight_end, start + dur])
			var alpha := _kf(t, [0.0, 1.0, 1.0, 0.0],
				[start, start + dur * 0.05, flight_end, start + dur])
			_draw_deal_card_centered(pos, 36.0, rot, scale, alpha, "", "")
	# 中央牌堆：金色呼吸光圈 + 三层牌背 46 宽 ±5°，连发渐缩理牌淡出
	var deck_alpha := _kf(t, [0.0, 1.0, 1.0, 0.0],
		[0.0, 0.18, DEAL_SETTLE_START, DEAL_SETTLE_END])
	if deck_alpha > 0.003:
		var deck_scale := _kf(t, [0.7, 1.0, 0.86, 0.86],
			[0.0, 0.18, DEAL_SETTLE_START, DEAL_SETTLE_END])
		var pulse_p := fposmod(t / 0.52, 2.0)
		if pulse_p > 1.0:
			pulse_p = 2.0 - pulse_p
		var ring_scale := lerpf(1.0, 1.07, _ease_in_out(pulse_p))
		cv.draw_arc(deck * s, 45.0 * ring_scale * deck_scale * s, 0, TAU,
			64, Color(GOLD.r, GOLD.g, GOLD.b, 0.45 * 0.75 * deck_alpha),
			2.0 * deck_scale * s, true)
		for i in 3:
			var pos := deck + Vector2(float(i - 1) * 3.0,
				float(1 - i) * 3.0) * deck_scale
			_draw_deal_card_centered(pos, 46.0,
				deg_to_rad(float(i - 1) * 5.0), deck_scale, deck_alpha,
				"", "")
	# 「发牌中…」胶囊：牌堆下方 +64，0.25 淡入、理牌前 0.25 淡出
	var pill_alpha := _kf(t, [0.0, 1.0, 1.0, 0.0],
		[0.0, 0.25, DEAL_SETTLE_START - 0.25, DEAL_SETTLE_START])
	if pill_alpha > 0.003:
		var tw := _text_w("发牌中…", 15)
		var th := 15.0 * 1.25
		var pill := Rect2(wp / 2 - (tw + 32) / 2,
			_safe_h() * 0.40 + 64 - (th + 12) / 2, tw + 32, th + 12)
		_rrect(pill, Color(0, 0, 0, 0.45 * pill_alpha),
			Color(GOLD.r, GOLD.g, GOLD.b, 0.55 * pill_alpha),
			1.0, pill.size.y / 2)
		_text(wp / 2, _safe_h() * 0.40 + 64, "发牌中…", 15,
			Color(GOLD_LIGHT.r, GOLD_LIGHT.g, GOLD_LIGHT.b, pill_alpha))
	# 中央级牌提示：2.14 浮现放大，2.60 后淡出至 2.82
	if t >= DEAL_LEVEL_START:
		var p_alpha := _kf(t, [0.0, 1.0, 1.0, 0.0],
			[DEAL_LEVEL_START, DEAL_LEVEL_START + 0.24, 2.60, DEAL_TOTAL])
		var p_scale := _kf(t, [0.72, 1.0, 1.0],
			[DEAL_LEVEL_START, DEAL_LEVEL_START + 0.24, DEAL_TOTAL])
		if p_alpha > 0.003:
			_draw_level_prompt(Vector2(wp / 2, _safe_h() * 0.42), p_scale, p_alpha)


func _draw_level_prompt(center: Vector2, scale: float, alpha: float) -> void:
	# levelPrompt 整图 308x124：深蓝面板金边 + 左白牌大红级牌 + 右文字
	var rank_text := Guandan.rank_text(round_level)
	cv.draw_set_transform(center * s, 0.0, Vector2(scale, scale))
	var panel := Rect2(-154, -62, 308, 124)
	_rrect(panel, Color(NAVY.r, NAVY.g, NAVY.b, 0.92 * alpha),
		_a(GOLD, alpha), 1.6, 18)
	var card := Rect2(-154 + 24, -62 + 18, 62, 88)
	_grad_rect(card, Color(1, 1, 1, alpha),
		Color(0.96, 0.94, 0.88, alpha), 10)
	_rrect(card, Color(0, 0, 0, 0), _a(GOLD, alpha), 1.6, 10)
	_text(card.get_center().x, card.position.y + 8 + 20, rank_text, 40,
		Color(0.85, 0.10, 0.16, alpha))
	_text(card.get_center().x, card.position.y + 52 + 11, "♥", 22,
		Color(0.85, 0.10, 0.16, alpha))
	var bw := _text_w("级牌", 11) + 14
	var badge := Rect2(card.position.x + card.size.x - bw + 6,
		card.position.y - 6, bw, 11 * 1.25 + 4)
	_rrect(badge, Color(0.96, 0.45, 0.07, alpha), Color(0, 0, 0, 0),
		0, badge.size.y / 2)
	_text(badge.get_center().x, badge.get_center().y, "级牌", 11,
		Color(1, 1, 1, alpha))
	_text_left(-154 + 104, -62 + 32 + 13, "本局打 " + rank_text, 26,
		_a(GOLD_LIGHT, alpha))
	_text_left(-154 + 104, -62 + 72 + 8, "逢人配 ♥" + rank_text, 16,
		_a(CREAM, alpha))
	cv.draw_set_transform(Vector2.ZERO, 0.0, Vector2.ONE)


# ---------------- 覆盖层 ----------------

func _draw_overlay() -> void:
	if hp > wp:
		return
	if overlay != "":
		cv.draw_rect(Rect2(0, 0, W, H), Color(0, 0, 0, 0.45))
		var e := _ease_out_cubic(clampf(overlay_t, 0.0, 1.0))
		var sc := lerpf(0.92, 1.0, e) if not overlay_closing \
			else lerpf(0.96, 1.0, e)
		var center := Vector2(wp / 2, hp / 2)
		cv.modulate.a = clampf(overlay_t * 1.6, 0.0, 1.0)
		cv.draw_set_transform(center * s * (1.0 - sc), 0.0,
			Vector2(sc, sc))
		match overlay:
			"settings":
				_draw_settings()
			"rules":
				_draw_rules()
			"licenses":
				_draw_licenses()
			"changelog":
				_draw_changelog()
			"lan":
				_draw_lan()
			"apptip":
				_draw_apptip()
		cv.draw_set_transform(Vector2.ZERO, 0.0, Vector2.ONE)
		cv.modulate.a = 1.0
	if announce_show:
		_draw_announce()
	if update_show:
		_draw_update_prompt()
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


func _version_parts(v: String) -> Array:
	var out: Array = []
	for part in v.trim_prefix("V").trim_prefix("v").split("."):
		out.append(int(part))
	return out


func _is_newer_version(tag: String) -> bool:
	var a := _version_parts(tag)
	var b := _version_parts(APP_VERSION)
	for i in range(maxi(a.size(), b.size())):
		var x: int = a[i] if i < a.size() else 0
		var y: int = b[i] if i < b.size() else 0
		if x != y:
			return x > y
	return false


func _notification(what: int) -> void:
	# App 回到前台允许重查：发布前打开过、或首次因网络失败没查到时，
	# 切回来不用杀掉重开。60 秒内只重查一次防来回切换刷请求；
	# 本会话还没查过时不抢跑（交给进首页 1.5 秒的自动检测）。
	if what != NOTIFICATION_APPLICATION_FOCUS_IN \
			and what != NOTIFICATION_APPLICATION_RESUMED:
		return
	if _is_web() or shot_mode != "" or not update_checked \
			or update_inflight or update_retry_wait >= 0.0 \
			or update_show or update_pending:
		return
	if Time.get_ticks_msec() - update_last_start_ms < 60000:
		return
	_check_update(false)


func _check_update(manual: bool) -> void:
	# 只 App 版检测新版本，网页版直接返回不发请求
	if _is_web():
		return
	if update_inflight or update_retry_wait >= 0.0:
		if manual:
			update_status = "checking"
		return
	update_manual = manual
	update_attempt = 0
	update_source_idx = 0
	update_status = "checking"
	update_last_start_ms = Time.get_ticks_msec()
	_update_try_source()


func _update_try_source() -> void:
	# 依次试 UPDATE_SOURCES，任一返回可解析的版本号即判定；
	# 全部失败才算本轮失败，进入递增间隔重试
	if update_source_idx >= UPDATE_SOURCES.size():
		_update_round_failed()
		return
	# version.json 加时间戳防 CDN/中间缓存返回旧版本
	var url: String = UPDATE_SOURCES[update_source_idx] \
		+ "?t=" + str(int(Time.get_unix_time_from_system()))
	var http := HTTPRequest.new()
	http.timeout = UPDATE_TIMEOUT
	add_child(http)
	http.request_completed.connect(_on_update_checked.bind(http))
	update_inflight = true
	var err := http.request(url,
		["Accept: application/json",
		"User-Agent: YiQiLaiGuanDan"])
	if err != OK:
		update_inflight = false
		http.queue_free()
		update_source_idx += 1
		_update_try_source()


func _update_round_failed() -> void:
	if update_attempt < UPDATE_RETRY_DELAYS.size():
		update_retry_wait = float(UPDATE_RETRY_DELAYS[update_attempt])
		update_attempt += 1
		update_source_idx = 0
		update_status = "checking"
	else:
		# 重试用完：自动检测静默，手动检查在设置页显示失败可点重试
		update_status = "failed"
		update_manual = false
		update_retry_wait = -1.0


func _parse_update_data(data: Dictionary) -> Dictionary:
	# 兼容两种格式：version.json 的 version/notes/url，
	# GitHub API 的 tag_name/body/html_url
	var tag := str(data.get("version", data.get("tag_name", ""))).strip_edges()
	return {
		"tag": tag,
		"notes": str(data.get("notes", data.get("body", ""))).strip_edges(),
		"url": str(data.get("url", data.get("html_url", ""))).strip_edges(),
	}


func _handle_update_data(data: Dictionary) -> void:
	var parsed := _parse_update_data(data)
	var tag: String = parsed["tag"]
	update_checked = true
	if _is_newer_version(tag):
		update_tag = tag
		update_notes = parsed["notes"]
		update_url = parsed["url"]
		update_status = "newer"
		# 自动检测同版本只提示一次；手动检查忽略已提示记录照样弹
		if update_manual or tag != update_seen_tag:
			update_pending = true
	else:
		update_status = "latest"
	update_manual = false


func _on_update_checked(result: int, code: int, _headers: PackedStringArray,
		body: PackedByteArray, http: HTTPRequest) -> void:
	http.queue_free()
	update_inflight = false
	if result == HTTPRequest.RESULT_SUCCESS and code == 200:
		var data: Variant = JSON.parse_string(body.get_string_from_utf8())
		if data is Dictionary and _parse_update_data(data)["tag"] != "":
			_handle_update_data(data)
			return
	# 本源失败（连不上/超时/限流/404/解析不了），换下一个源
	update_source_idx += 1
	_update_try_source()


func _strip_emoji(txt: String) -> String:
	# 更新说明里的表情不可控、子集字体未必有，过滤掉防方块
	var out := ""
	for ch in txt:
		var c := ch.unicode_at(0)
		if c >= 0x1F000 or c == 0xFE0F or (c >= 0x2600 and c <= 0x27BF):
			continue
		out += ch
	return out


func _draw_update_prompt() -> void:
	# 新版本提示弹窗跟随按钮风格：国风金玉=玉石绿金边云纹，
	# 现代电竞=深色斜切霓虹青光边；按钮与局内同一绘制
	cv.draw_rect(Rect2(0, 0, W, H), Color(0, 0, 0, 0.62))
	var e := _ease_out_back(clampf(update_t, 0.0, 1.0))
	var sc := lerpf(0.82, 1.0, e)
	var center := Vector2(wp / 2, hp / 2)
	cv.modulate.a = clampf(update_t * 1.8, 0.0, 1.0)
	cv.draw_set_transform(center * s * (1.0 - sc), 0.0, Vector2(sc, sc))
	var pw := minf(600.0, wp - 56)
	var ph := minf(320.0, _safe_h() - 32)
	var panel := Rect2((wp - pw) / 2, (_safe_h() - ph) / 2, pw, ph)
	_shadow(panel, Color(0, 0, 0, 0.65), 26, 12)
	_info_panel(panel)
	var esport := set_btn_style == "esport"
	var title_c := Color(0.55, 0.95, 1.0) if esport else GOLD_LIGHT
	var body_c := Color(0.88, 0.97, 1.0) if esport else CREAM
	var sub_c := Color(body_c.r, body_c.g, body_c.b, 0.8)
	_text(panel.get_center().x, panel.position.y + 46,
		"发现新版本 " + update_tag, 25, title_c)
	_text(panel.get_center().x, panel.position.y + 74,
		"当前版本 " + APP_VERSION, 13.5, sub_c)
	var ny := panel.position.y + 108
	var shown := 0
	for raw in update_notes.split("\n"):
		var line := _strip_emoji(raw.strip_edges()
			.trim_prefix("- ").trim_prefix("* ")).strip_edges()
		if line == "" or shown >= 4:
			continue
		var first := true
		for ln in _wrap(line, 15.5, pw - 130):
			if shown >= 4:
				break
			if first:
				_text(panel.position.x + 62, ny, "◆", 10, title_c)
				first = false
			_text_left(panel.position.x + 78, ny, ln, 15.5, body_c)
			ny += 27
			shown += 1
	var go_text := "去下载"
	var bw := 150.0
	var bh := 46.0
	var by := panel.position.y + ph - 24 - bh
	var later := Rect2(panel.get_center().x - bw - 14, by, bw, bh)
	var go := Rect2(panel.get_center().x + 14, by, bw, bh)
	_game_btn(later, "normal", press_button == "update_later")
	_text(later.get_center().x, later.get_center().y, "稍后", 17,
		_btn_fg("normal"))
	_game_btn(go, "primary", press_button == "update_go")
	_text(go.get_center().x, go.get_center().y, go_text, 17,
		_btn_fg("primary"))
	_add_btn("update_later", later)
	_add_btn("update_go", go)
	cv.draw_set_transform(Vector2.ZERO, 0.0, Vector2.ONE)
	cv.modulate.a = 1.0


func _draw_announce() -> void:
	# 更新公告（照 iOS：遮罩不可点关、大小王、金粒子、知道了）
	cv.draw_rect(Rect2(0, 0, W, H), Color(0, 0, 0, 0.62))
	var e := _ease_out_back(clampf(announce_t, 0.0, 1.0))
	var sc := lerpf(0.82, 1.0, e)
	var center := Vector2(wp / 2, hp / 2)
	cv.modulate.a = clampf(announce_t * 1.8, 0.0, 1.0)
	cv.draw_set_transform(center * s * (1.0 - sc) + Vector2(0, (1.0 - e) * 28 * s),
		0.0, Vector2(sc, sc))
	var pw := minf(660.0, wp - 56)
	var ph := minf(344.0, _safe_h() - 32)
	var panel := Rect2((wp - pw) / 2, (_safe_h() - ph) / 2, pw, ph)
	_shadow(panel, Color(0, 0, 0, 0.65), 26, 12)
	_grad_rect(panel, NAVY_LIGHT, NAVY_DEEP, 26)
	# 顶部金色光晕呼吸
	var glow_a := 0.22 + 0.12 * (0.5 + 0.5 * sin(time * TAU / 3.2))
	cv.draw_circle(P(panel.get_center().x, panel.position.y + 10), 150 * s,
		Color(GOLD.r, GOLD.g, GOLD.b, glow_a * 0.16))
	_rrect(panel, Color(0, 0, 0, 0), GOLD, 2.4, 26)
	_rrect(panel.grow(-6), Color(0, 0, 0, 0),
		Color(GOLD.r, GOLD.g, GOLD.b, 0.45), 1, 20)
	for corner in [Vector2(14, 14), Vector2(pw - 14, 14),
			Vector2(14, ph - 14), Vector2(pw - 14, ph - 14)]:
		_text(panel.position.x + corner.x, panel.position.y + corner.y,
			"◆", 13, GOLD_LIGHT)
	# 30 颗确定性金粒子
	for i in 30:
		var px := panel.position.x + 24 + fmod(i * 173.31, pw - 48)
		var py := panel.position.y + 20 + fmod(i * 97.77, ph - 40)
		var tw := 0.35 + 0.65 * (0.5 + 0.5 * sin(time * 2.2 + i * 1.7))
		cv.draw_circle(P(px, py), (1.4 + fmod(i * 0.9, 1.8)) * s,
			Color(GOLD_LIGHT.r, GOLD_LIGHT.g, GOLD_LIGHT.b, 0.55 * tw))
	var hy := panel.position.y + 52
	for side in [-1, 1]:
		var c := Vector2(panel.get_center().x + side * (pw / 2 - 58), hy)
		cv.draw_set_transform((c + Vector2(0, 4)) * s * sc
			+ center * s * (1.0 - sc) + Vector2(0, (1.0 - e) * 28 * s),
			deg_to_rad(11.0 * side), Vector2(sc, sc))
		_draw_card(Rect2(-23, -32.7, 46, 65.3),
			"大王" if side > 0 else "小王", "", 1.0, true, false, false)
		cv.draw_set_transform(center * s * (1.0 - sc)
			+ Vector2(0, (1.0 - e) * 28 * s), 0.0, Vector2(sc, sc))
	_text(panel.get_center().x, hy - 8,
		"一起来掼蛋 " + APP_VERSION + " 更新公告", 25, GOLD_LIGHT)
	var cap_w := _text_w(APP_VERSION, 13) + 24
	var cap := Rect2(panel.get_center().x - cap_w - 8, hy + 14, cap_w, 22)
	_grad_rect(cap, GOLD_LIGHT, GOLD, 11)
	_text(cap.get_center().x, cap.get_center().y, APP_VERSION, 13,
		Color(0.35, 0.20, 0.0))
	_text_left(cap.position.x + cap_w + 8, hy + 25, "新版本来啦", 13.5, CREAM)
	# 条目：日志两句
	var announce_items := [["🧭", "修复APP启动方向"],
		["🌀", "首页添加陀螺仪，漂浮牌可根据手机倾斜移动（漂浮牌可按住拖动）"]]
	for idx in announce_items.size():
		var iy := panel.position.y + 140 + idx * 44
		cv.draw_circle(P(panel.position.x + 51, iy), 21 * s,
			Color(GOLD.r, GOLD.g, GOLD.b, 0.20))
		cv.draw_arc(P(panel.position.x + 51, iy), 21 * s, 0, TAU, 40,
			Color(GOLD.r, GOLD.g, GOLD.b, 0.65), 1.2 * s, true)
		cv.draw_string(emoji_font, Vector2((panel.position.x + 40) * s, (iy + 8) * s),
			announce_items[idx][0], HORIZONTAL_ALIGNMENT_LEFT, -1,
			int(round(21 * s)), Color.WHITE)
		_text_left(panel.position.x + 86, iy, announce_items[idx][1], 15.5, CREAM)
		_text(panel.position.x + pw - 40, iy, "◆", 8, GOLD)
	_text(panel.get_center().x, panel.position.y + ph - 92,
		"祝打牌愉快，头游常伴！", 15, GOLD_LIGHT)
	_text(panel.get_center().x, panel.position.y + ph - 72,
		"◆  ◆  ◆", 12, CREAM)
	var breathe := 1.0 + 0.03 * (0.5 + 0.5 * sin(time * TAU / 3.2))
	var btn_w := (64 * 2 + _text_w("知道了", 19)) * breathe
	var br := Rect2((wp - btn_w) / 2, panel.position.y + ph - 58, btn_w, 46)
	_navy_gold_btn(br, true)
	_text(br.get_center().x, br.get_center().y, "知道了", 19,
		Color(0.25, 0.15, 0.0))
	_add_btn("announce_ok", br)
	cv.draw_set_transform(Vector2.ZERO, 0.0, Vector2.ONE)
	cv.modulate.a = 1.0

func _draw_fx() -> void:
	if fx_t < 0.0 or fx_t > 1.15:
		return
	var t := fx_t
	var center := Vector2(wp / 2, _safe_h() * 0.38)
	var fade := clampf(1.0 - maxf(0.0, t - 0.72) / 0.43, 0.0, 1.0)
	var grow := _ease_out_back(clampf(t / 0.30, 0.0, 1.0))
	match fx_kind:
		"jokerBomb":
			# 全屏金光 + 12 放射线
			cv.draw_rect(R(0, 0, wp, hp),
				Color(1.0, 0.82, 0.30, 0.30 * fade * clampf(t / 0.15, 0, 1)))
			for i in 12:
				var ang := TAU * i / 12.0 + t * 0.6
				var len := lerpf(60.0, 560.0, _ease_out_cubic(clampf(t / 0.5, 0, 1)))
				cv.draw_line(PV(center), PV(center + Vector2(cos(ang), sin(ang)) * len),
					Color(1.0, 0.85, 0.35, 0.75 * fade), 5.0 * s, true)
			_fx_ring(center, t, fade, Color(1.0, 0.85, 0.35))
		"bomb":
			# 火光冲击波
			var fr := lerpf(30.0, 190.0 + fx_count * 14.0,
				_ease_out_cubic(clampf(t / 0.45, 0, 1)))
			for i in 3:
				cv.draw_circle(PV(center), (fr - i * 26.0) * s,
					Color(1.0, 0.45 - i * 0.08, 0.10, (0.30 - i * 0.08) * fade))
			_fx_ring(center, t, fade, Color(1.0, 0.55, 0.15))
			_fx_ring(center, maxf(0.0, t - 0.12), fade, Color(1.0, 0.80, 0.30))
		"sflush":
			# 金色流光带 + 花色升腾
			_fx_band(center, t, fade, Color(1.0, 0.80, 0.25))
			var glyph: String = {"spade": "♠", "heart": "♥",
				"club": "♣", "diamond": "♦"}.get(fx_suit, "★")
			for i in 9:
				var x := center.x + (i - 4) * 44.0
				var y := center.y + 70.0 - _ease_out_cubic(clampf(t / 0.9, 0, 1)) * (120.0 + (i % 3) * 26.0)
				_text(x, y, glyph, 26, Color(1.0, 0.84, 0.35,
					0.85 * fade))
		"straight":
			_fx_band(center, t, fade, Color(0.35, 0.85, 0.80))
		"trioSeq":
			# 金属板砸落
			var drop := _ease_out_cubic(clampf(t / 0.34, 0, 1))
			var plate_w := minf(wp * 0.46, 380.0)
			var plate := Rect2(center.x - plate_w / 2, center.y - 59 - (1.0 - drop) * 120.0,
				plate_w, 118)
			_shadow(plate, Color(0, 0, 0, 0.5 * fade), 14, 8)
			_grad_rect(plate, Color(0.72, 0.76, 0.82, 0.96 * fade),
				Color(0.38, 0.42, 0.50, 0.96 * fade), 14)
			_rrect(plate, Color(0, 0, 0, 0),
				Color(1.0, 0.82, 0.35, 0.95 * fade), 3.0, 18)
			for bx in [-168.0, 168.0]:
				for by in [-34.0, 34.0]:
					cv.draw_circle(PV(Vector2(center.x + bx, plate.get_center().y + by)),
						5.0 * s, Color(0.25, 0.28, 0.34, fade))
			if t > 0.34:
				_fx_ring(Vector2(center.x, center.y + 52), t - 0.34, fade,
					Color(0.80, 0.85, 0.92))
		"pairSeq":
			# 三色光弧
			var cols := [Color(1.0, 0.78, 0.28), Color(0.55, 0.90, 1.0),
				Color(1.0, 0.55, 0.65)]
			for i in 3:
				var rr := (86.0 + i * 30.0) * grow
				cv.draw_arc(PV(center), rr * s, PI * 1.05 + t * 0.5,
					PI * 1.95 + t * 0.5, 48,
					Color(cols[i].r, cols[i].g, cols[i].b, 0.9 * fade),
					7.0 * s, true)
				cv.draw_arc(PV(center), rr * s, PI * 0.05 + t * 0.5,
					PI * 0.95 + t * 0.5, 48,
					Color(cols[i].r, cols[i].g, cols[i].b, 0.55 * fade),
					7.0 * s, true)
	# 大字（字号照 iOS：天王炸76/同花顺64/钢板三连对60/顺子52/炸弹公式）
	var size := 52.0
	match fx_kind:
		"jokerBomb": size = 76.0
		"sflush": size = 64.0
		"trioSeq", "pairSeq": size = 60.0
		"straight": size = 52.0
		"bomb": size = 58.0 + minf(22.0, fx_count * 3.0)
	size *= grow
	if size > 4:
		var ink := Color(1.0, 0.86, 0.38, fade)
		if fx_kind == "straight":
			ink = Color(0.55, 0.95, 0.88, fade)
		elif fx_kind == "trioSeq":
			ink = Color(0.16, 0.18, 0.24, fade)
		_text(center.x + 2, center.y + 2, fx_text, size,
			Color(0.35, 0.05, 0.02, 0.75 * fade))
		_text(center.x, center.y, fx_text, size, ink)


func _fx_ring(center: Vector2, t: float, fade: float, col: Color) -> void:
	var rr := lerpf(40.0, 330.0, _ease_out_cubic(clampf(t / 0.55, 0, 1)))
	cv.draw_arc(PV(center), rr * s, 0, TAU, 72,
		Color(col.r, col.g, col.b, 0.8 * fade * clampf(1.0 - t / 0.8, 0, 1)),
		6.0 * s, true)


func _fx_band(center: Vector2, t: float, fade: float, col: Color) -> void:
	# 横贯流光带：斜带扫过 + 上下细线
	var sweep := lerpf(-wp * 0.6, wp * 0.6, _ease_out_cubic(clampf(t / 0.65, 0, 1)))
	for i in 5:
		var off := sweep - i * 46.0
		var pts := PackedVector2Array([
			PV(Vector2(center.x + off - 130, center.y + 66)),
			PV(Vector2(center.x + off + 60, center.y - 66)),
			PV(Vector2(center.x + off + 130, center.y - 66)),
			PV(Vector2(center.x + off - 60, center.y + 66))])
		cv.draw_colored_polygon(pts,
			Color(col.r, col.g, col.b, (0.30 - i * 0.05) * fade))
	for dy in [-58.0, 58.0]:
		cv.draw_line(PV(Vector2(60, center.y + dy)),
			PV(Vector2(wp - 60, center.y + dy)),
			Color(col.r, col.g, col.b, 0.65 * fade), 2.5 * s, true)

func _shadow(r: Rect2, col: Color, radius: float, dy: float) -> void:
	for i in 3:
		var rr := Rect2(r.position + Vector2(0, dy * (0.4 + i * 0.3)),
			r.size).grow(i * 3.0)
		_rrect(rr, Color(col.r, col.g, col.b, col.a * (0.35 - i * 0.1)),
			Color(0, 0, 0, 0), 0, radius + i * 3.0)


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


func _clip_y(r: Rect2, top: float, bot: float) -> Rect2:
	var y0 := maxf(r.position.y, top)
	var y1 := minf(r.position.y + r.size.y, bot)
	return Rect2(r.position.x, y0, r.size.x, maxf(0.0, y1 - y0))


func _draw_settings() -> void:
	# 遮罩压住首页漂浮牌
	cv.draw_rect(Rect2(0, 0, W, H), Color(0.01, 0.08, 0.12, 0.55))
	var m := _settings_metrics()
	var panel: Rect2 = m["panel"]
	settings_scroll = clampf(settings_scroll, 0, float(m["max_scroll"]))
	var ix := panel.position.x + 18
	var iw: float = m["iw"]
	var view_top := panel.position.y + 14 + 30 + 10
	var view_h: float = m["view_h"]
	var view_bot := view_top + view_h
	# 内容（滚动，视口外靠上下遮罩裁切，不整行显隐）
	var cy := view_top + 2 - settings_scroll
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
			if r.position.y + 52 > view_top and r.position.y < view_bot:
				_glass_row(_clip_y(r, view_top, view_bot), 26)
				_settings_icon(Vector2(r.position.x + 30, cy + 26), d[3])
				_text_left(r.position.x + 56, cy + 19, d[1], 16, CREAM)
				_text_left(r.position.x + 56, cy + 38, d[2], 11,
					Color(CREAM.r, CREAM.g, CREAM.b, 0.6))
				_toggle(Vector2(r.position.x + col_w - 39.5, cy + 26), d[4])
				if r.get_center().y > view_top and r.get_center().y < view_bot:
					_add_btn(d[0], r)
		cy += 62
	# 按钮风格切换：国风金玉 / 现代电竞，两段式选择，持久保存
	var br2 := Rect2(ix, cy, iw, 52)
	if br2.position.y + 52 > view_top and br2.position.y < view_bot:
		_glass_row(_clip_y(br2, view_top, view_bot), 26)
		_settings_icon(Vector2(ix + 30, cy + 26), "sparkle")
		_text_left(ix + 56, cy + 19, "按钮风格", 16, CREAM)
		_text_left(ix + 56, cy + 38, "首页 · 对局按钮 · 首出 · 信息框", 11,
			Color(CREAM.r, CREAM.g, CREAM.b, 0.6))
		var seg_w := 118.0
		var seg_x := ix + iw - 14 - seg_w * 2 - 8
		for i in 2:
			var sid: String = ["guofeng", "esport"][i]
			var sr2 := Rect2(seg_x + i * (seg_w + 8), cy + 9, seg_w, 34)
			var sel2 := set_btn_style == sid
			# 选项小样跟随各自风格，一眼区分：
			# 国风金玉=玉石绿底+金边金字；现代电竞=深色斜切+霓虹青光边青字
			if sid == "guofeng":
				_grad_rect(sr2, Color(0.07, 0.38, 0.28, 1.0 if sel2 else 0.55),
					Color(0.02, 0.20, 0.15, 1.0 if sel2 else 0.55), 10)
				_rrect(sr2, Color(0, 0, 0, 0),
					GOLD if sel2 else Color(GOLD.r, GOLD.g, GOLD.b, 0.45),
					2.0 if sel2 else 1.2, 10)
				_text(sr2.get_center().x, sr2.get_center().y, "国风金玉", 14,
					GOLD_LIGHT if sel2
					else Color(GOLD_LIGHT.r, GOLD_LIGHT.g, GOLD_LIGHT.b, 0.75))
			else:
				var neon := Color(0.20, 0.85, 1.0)
				# 霓虹外发光（选中更亮，未选也保留青光边与国风区分）
				for grow in [5.0, 2.5]:
					cv.draw_colored_polygon(_cut_poly(sr2.grow(grow), 10 + grow),
						Color(neon.r, neon.g, neon.b,
							(0.20 if sel2 else 0.08) if grow > 2.5
							else (0.38 if sel2 else 0.16)))
				cv.draw_colored_polygon(_cut_poly(sr2, 10),
					Color(neon.r, neon.g, neon.b, 1.0 if sel2 else 0.75))
				cv.draw_colored_polygon(_cut_poly(sr2.grow(-1.8), 8.2),
					Color(0.05, 0.07, 0.16, 1.0 if sel2 else 0.82))
				# 右下斜切 accent 短线，与对局电竞按钮一致
				var se := sr2.position + sr2.size
				cv.draw_line(P(se.x - 20, se.y - 1.8), P(se.x - 1.8, se.y - 8),
					Color(0.72, 0.30, 1.0, 1.0 if sel2 else 0.7), 2.2 * s, true)
				_text(sr2.get_center().x, sr2.get_center().y, "现代电竞", 14,
					Color(0.75, 0.95, 1.0, 1.0 if sel2 else 0.8))
			if sr2.get_center().y > view_top and sr2.get_center().y < view_bot:
				_add_btn("set_btn_" + sid, sr2)
	cy += 62
	var sr := Rect2(ix, cy, iw, 52)
	if sr.position.y + 52 > view_top and sr.position.y < view_bot:
		_glass_row(_clip_y(sr, view_top, view_bot), 26)
		_settings_icon(Vector2(ix + 30, cy + 26), "slider")
		_text_left(ix + 56, cy + 19, "出牌按钮与闹钟大小", 16, CREAM)
		_text_left(ix + 56, cy + 38, "70% – 130%", 11,
			Color(CREAM.r, CREAM.g, CREAM.b, 0.6))
		var track := _slider_rect()
		track.position.y = cy + 26
		cv.draw_line(P(track.position.x, cy + 26),
			P(track.position.x + track.size.x, cy + 26),
			Color(1, 1, 1, 0.3), 4 * s, true)
		var tt := (set_scale - 70.0) / 60.0
		cv.draw_line(P(track.position.x, cy + 26),
			P(track.position.x + track.size.x * tt, cy + 26), GOLD, 4 * s, true)
		cv.draw_circle(P(track.position.x + track.size.x * tt, cy + 26),
			13 * s, Color.WHITE)
		_text(ix + iw - 42, cy + 26, str(int(set_scale)) + "%", 17, GOLD_LIGHT)
		if sr.get_center().y > view_top and sr.get_center().y < view_bot:
			_add_btn("scale_slider", Rect2(track.position.x - 14, cy + 6,
				track.size.x + 28, 40))
	cy += 62
	# 检查更新（只 App 版）：手动入口，结果直接显示在副标题；
	# 已知有新版时按钮变「去下载」，按钮跟随两套按钮风格
	if not _is_web():
		var ur := Rect2(ix, cy, iw, 52)
		if ur.position.y + 52 > view_top and ur.position.y < view_bot:
			_glass_row(_clip_y(ur, view_top, view_bot), 26)
			_settings_icon(Vector2(ix + 30, cy + 26), "restart")
			_text_left(ix + 56, cy + 19, "检查更新", 16, CREAM)
			var sub := "当前版本 " + APP_VERSION
			var btn_txt := "检查更新"
			match update_status:
				"checking":
					sub += " · 正在检查"
					btn_txt = "检查中"
				"latest":
					sub += " · 已是最新版本"
					btn_txt = "重新检查"
				"failed":
					sub += " · 检查失败，请确认网络后重试"
					btn_txt = "重新检查"
				"newer":
					sub += " · 发现新版本 " + update_tag
					btn_txt = "去下载"
			_text_left(ix + 56, cy + 38, sub, 11,
				Color(CREAM.r, CREAM.g, CREAM.b, 0.6))
			var ub := Rect2(ix + iw - 14 - 118, cy + 9, 118, 34)
			_game_btn(ub, "primary" if update_status == "newer" else "normal",
				press_button == "check_update")
			_text(ub.get_center().x, ub.get_center().y, btn_txt, 14,
				_btn_fg("primary" if update_status == "newer" else "normal"))
			if ur.get_center().y > view_top and ur.get_center().y < view_bot:
				_add_btn("check_update", ur)
		cy += 62
	# 牌桌背景：4 列网格，行数按 bg_options 数据自适应
	var bg_h: float = m["bg_h"]
	var br := Rect2(ix, cy, iw, bg_h)
	if br.position.y + bg_h > view_top and br.position.y < view_bot:
		_glass_row(_clip_y(br, view_top, view_bot), 26)
		if cy + 12 > view_top:
			_settings_icon(Vector2(ix + 30, cy + 28), "photo")
			_text_left(ix + 56, cy + 23, "牌桌背景", 16, CREAM)
		var cur_name := ""
		for o in bg_options:
			if o[0] == set_bg:
				cur_name = o[1]
		if cy + 12 > view_top:
			_text_left(ix + 56, cy + 39, "当前：" + cur_name, 11,
				Color(CREAM.r, CREAM.g, CREAM.b, 0.6))
		var grid_y := cy + 52
		var col_w2: float = m["col_w"]
		var thumb_h: float = m["thumb_h"]
		var cell_h: float = m["cell_h"]
		for i in bg_options.size():
			var col := i % 4
			var rowi := i / 4
			var tr := Rect2(ix + 14 + col * (col_w2 + 8),
				grid_y + rowi * (cell_h + 8), col_w2, thumb_h)
			if tr.position.y + cell_h < view_top or tr.position.y > view_bot - 6:
				continue
			var tr_draw := _clip_y(tr, view_top, view_bot)
			var oid: String = bg_options[i][0]
			if not tex_bgs.has(oid) or tex_bgs[oid] == null:
				_grad_rect(tr_draw, NAVY_LIGHT, NAVY_DEEP, 8)
			else:
				_draw_tex_fill(tex_bgs[oid], tr_draw, 1.0, 8)
			var sel := oid == set_bg
			_rrect(tr_draw, Color(0, 0, 0, 0),
				GOLD if sel else Color(1, 1, 1, 0.22), 2.5 if sel else 1, 8)
			if sel:
				cv.draw_circle(P(tr.position.x + tr.size.x - 11,
					tr.position.y + 11), 8 * s, Color(0, 0, 0, 0.55))
				_text(tr.position.x + tr.size.x - 11, tr.position.y + 11,
					"✓", 11, GOLD_LIGHT)
			if tr.position.y + thumb_h + 18 < view_bot:
				_text(tr.get_center().x, tr.position.y + thumb_h + 4 + 7,
					bg_options[i][1], 11, GOLD_LIGHT if sel
					else Color(CREAM.r, CREAM.g, CREAM.b, 0.75))
			if tr.get_center().y > view_top and tr.get_center().y < view_bot:
				_add_btn("bg_" + oid,
					Rect2(tr.position, Vector2(col_w2, cell_h)))
	cy += bg_h + 10
	for ln in _wrap("滑杆同时缩放出牌操作组和四位玩家的倒计时闹钟，操作组固定居中、己方回合才显示。",
			12, iw - 16):
		if cy + 8 > view_top and cy < view_bot:
			_text(panel.get_center().x, cy + 8, ln, 12,
				Color(CREAM.r, CREAM.g, CREAM.b, 0.65))
		cy += 15
	# 开源许可入口已移到首页右上角（更新日志左边），设置页不再放
	# 视口上下裁切遮罩（面板底色近似），再画边框/标题/关闭
	cv.draw_rect(R(panel.position.x + 3, panel.position.y + 3,
		panel.size.x - 6, view_top - panel.position.y - 3),
		Color(0.03, 0.10, 0.20, 0.97))
	cv.draw_rect(R(panel.position.x + 3, view_bot,
		panel.size.x - 6, panel.position.y + panel.size.y - view_bot - 3),
		Color(0.03, 0.10, 0.20, 0.97))
	_rrect(panel, Color(0, 0, 0, 0),
		Color(1.0, 0.88, 0.50, 0.95), 1.5, 30)
	_rrect(panel.grow(-2), Color(0, 0, 0, 0),
		Color(1, 1, 1, 0.14), 1, 28)
	var hy := panel.position.y + 29
	var seg := iw / 2 - 54
	_ornament(ix + seg / 2, hy, seg, true)
	_text(panel.get_center().x - 42, hy, "◆", 10, GOLD)
	_text(panel.get_center().x, hy, "设置", 24, GOLD_LIGHT)
	_text(panel.get_center().x + 42, hy, "◆", 10, GOLD)
	_ornament(ix + iw - seg / 2, hy, seg, false)
	var close_r := Rect2(ix, panel.position.y + panel.size.y - 56, iw, 42)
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
	var tw := _text_w(title, 24)
	var cx := panel.get_center().x
	var seg_l := cx - tw / 2 - 34 - (panel.position.x + 28)
	var seg_r := panel.position.x + panel.size.x - 28 - (cx + tw / 2 + 34)
	if seg_l > 20:
		_ornament(panel.position.x + 28 + seg_l / 2, hy, seg_l, true)
	if seg_r > 20:
		_ornament(cx + tw / 2 + 34 + seg_r / 2, hy, seg_r, false)
	_text(cx - tw / 2 - 18, hy, "◆", 10, GOLD)
	_text(cx, hy, title, 24, GOLD_LIGHT)
	_text(cx + tw / 2 + 18, hy, "◆", 10, GOLD)

func _rules_sections() -> Array:
	var sections := [
		["基本玩法", "person", ["四人两副牌（108 张），对家为一队，每人 27 张。",
			"轮流出牌，逆时针进行，下家在右手边；先出完者为头游，其后依次二游、三游、末游。",
			"快速开始只打一副牌立即结算；完整对局从打 2 开始升级，一路打到过 A 分胜负。"]],
		["牌型", "stack", ["单张 / 对子 / 三张 / 三带二（三带二要整手出）。",
			"顺子：5 张连续，A 可作最大，也可作最小（如 A 2 3 4 5）。",
			"连对：3 对连续；钢板：2 组连续三张。",
			"普通牌型只能管同类型、同张数的牌，比大小看主牌点数；炸弹可以管一切普通牌型。"]],
		["大小顺序", "sort", ["单张大小：大王 > 小王 > 级牌 > A > K > Q > J > 10 > … > 3 > 2（级牌除外时）。",
			"炸弹大小：4 张炸弹 < 5 张 < 同花顺 < 6 张 < 7 张 < 8 张 < 天王炸（4 张王）。",
			"同张数炸弹之间比点数；同花顺按主牌点数比大小。"]],
		["逢人配", "sparkle", ["红桃级牌是「逢人配」，是百搭牌，可以代替除大小王外的任意一张牌，凑对子、顺子、炸弹都可以。",
			"逢人配单独打出时按级牌本身计算。"]],
		["进贡与抗贡", "gift", ["上一局末游向头游进贡一张最大的牌（逢人配除外）；双下时两名输家各进一张最大的牌，大牌给头游、小牌给二游。",
			"赢家回一张不大于 10 的小牌给进贡者（还贡）；没有不大于 10 的牌时回最小的一张。",
			"进贡方手中有两张大王可以抗贡（双下时两名输家合计两张大王也可抗贡），免除进贡；无人进贡时由头游先出。",
			"进贡的人先出牌（双贡时进大牌的人先出）。"]],
		["升级与打 A", "chart", ["双下（包揽头游、二游）：升 3 级；头游 + 三游：升 2 级；头游 + 末游：升 1 级。",
			"从打 2 开始逐级上升，打到 A 时必须拿到头游且对家不是末游才能过 A 获胜，否则继续打 A。",
			"三把不过 A 则退回打 2 重新开始（以游戏内结算提示为准）。"]],
		["接风", "wind", ["头游出完最后一手牌无人管得起时，由其对家接风领出下一轮。",
			"若对家也已出完，则由下家领出。"]],
		["操作小贴士", "hand", ["滑动手牌可连续选牌，点按切换，点空白处取消选择。",
			"按住牌桌空白处不放，手牌变半透明、倒计时和操作按钮隐藏，方便看牌桌，松开恢复。",
			"花色按钮一键选取该花色的同花顺；「理牌」按牌型分组显示。",
			"出牌操作组固定居中、己方回合才显示，大小在设置里调整；每回合 15 秒，超时自动处理。",
			"托管后由 AI 代打，点中央「取消托管」大字或右下「托管中」按钮随时接管。"]],
	]
	if not _is_web():
		# 局域网联机章仅原生端显示，网页版已删除联机入口
		sections.append(["局域网联机", "wifi", ["和朋友连同一个 WiFi，一人点「创建房间」，把页面上的房间地址（IP:端口）告诉朋友。",
			"朋友点「局域网联机」，输入房间地址即可加入；第一次联机时记得允许「本地网络」权限。",
			"空座位旁点「+ AI」可手动添加 AI 陪打，不想要了点「移除」；真人进房后点「准备」。",
			"四个座位都满了，房主点「开始游戏」开打；联机固定完整对局，升级打 A。",
			"中途掉线不用慌，会自动托管代打，重新进房就能回到自己的座位。"]])
	return sections


func _draw_rules() -> void:
	cv.draw_rect(R(0, 0, wp, hp), Color(0, 0, 0, 0.55))
	var pw := minf(720.0, wp - 48)
	var ph := _safe_h() - 36
	var panel := Rect2((wp - pw) / 2, (_safe_h() - ph) / 2, pw, ph)
	_grad_rect(panel, NAVY_LIGHT, NAVY_DEEP, 22)
	_rrect(panel, Color(0, 0, 0, 0), GOLD, 1.8, 22)
	_panel_header(panel, "掼蛋规则")
	var sections := _rules_sections()
	var y := panel.position.y + 62 - rules_scroll
	for sec in sections:
		if y > panel.position.y + 50 and y < panel.position.y + ph - 70:
			cv.draw_circle(P(panel.position.x + 22 + 15, y), 15 * s,
				Color(GOLD.r, GOLD.g, GOLD.b, 0.16))
			cv.draw_arc(P(panel.position.x + 22 + 15, y), 15 * s, 0, TAU, 36,
				Color(GOLD.r, GOLD.g, GOLD.b, 0.5), 1.0 * s, true)
			_icon(sec[1], Vector2(panel.position.x + 22 + 15, y), 15, GOLD_LIGHT)
			_text_left(panel.position.x + 22 + 30 + 9, y, sec[0], 18, GOLD_LIGHT)
		y += 26
		for line in sec[2]:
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


func _licenses_sections() -> Array:
	return [
		["Godot Engine", "MIT License", [
			"This game uses Godot Engine, available under the following license:",
			"Copyright (c) 2014-present Godot Engine contributors (see AUTHORS.md). Copyright (c) 2007-2014 Juan Linietsky, Ariel Manzur.",
			"Permission is hereby granted, free of charge, to any person obtaining a copy of this software and associated documentation files (the \"Software\"), to deal in the Software without restriction, including without limitation the rights to use, copy, modify, merge, publish, distribute, sublicense, and/or sell copies of the Software, and to permit persons to whom the Software is furnished to do so, subject to the following conditions:",
			"The above copyright notice and this permission notice shall be included in all copies or substantial portions of the Software.",
			"THE SOFTWARE IS PROVIDED \"AS IS\", WITHOUT WARRANTY OF ANY KIND, EXPRESS OR IMPLIED, INCLUDING BUT NOT LIMITED TO THE WARRANTIES OF MERCHANTABILITY, FITNESS FOR A PARTICULAR PURPOSE AND NONINFRINGEMENT. IN NO EVENT SHALL THE AUTHORS OR COPYRIGHT HOLDERS BE LIABLE FOR ANY CLAIM, DAMAGES OR OTHER LIABILITY, WHETHER IN AN ACTION OF CONTRACT, TORT OR OTHERWISE, ARISING FROM, OUT OF OR IN CONNECTION WITH THE SOFTWARE OR THE USE OR OTHER DEALINGS IN THE SOFTWARE.",
			"Godot Engine 内含第三方组件，相关声明见 godotengine.org/license。",
		]],
		["Noto Sans CJK SC", "SIL Open Font License 1.1", [
			"Copyright (c) 2014-2021 Adobe (http://www.adobe.com/).",
			"This Font Software is licensed under the SIL Open Font License, Version 1.1.",
			"可免费使用、研究、复制、合并、嵌入、修改、再分发及销售字体软件的修改或未修改副本；字体软件及其组成部分不得单独出售，随软件再分发或销售时，每份副本须包含版权声明与本许可。",
			"修改版不得在未经版权持有人书面许可时使用保留字体名称（如有），也不得使用作者或版权持有人名称推广修改版。字体软件按原样提供，不附带任何明示或默示担保。",
			"游戏内为字体子集版本，仍遵循上述许可。完整文本：http://scripts.sil.org/OFL",
		]],
		["Noto Color Emoji", "SIL Open Font License 1.1", [
			"Copyright 2022 Google Inc.",
			"This Font Software is licensed under the SIL Open Font License, Version 1.1.",
			"可免费使用、研究、复制、合并、嵌入、修改、再分发及销售字体软件的修改或未修改副本；字体软件及其组成部分不得单独出售，随软件再分发或销售时，每份副本须包含版权声明与本许可。",
			"修改版不得在未经版权持有人书面许可时使用保留字体名称（如有），也不得使用作者或版权持有人名称推广修改版。字体软件按原样提供，不附带任何明示或默示担保。",
			"游戏内为字体子集版本，仍遵循上述许可。完整文本：http://scripts.sil.org/OFL",
		]],
	]


func _wrap_words(txt: String, size: float, max_w: float) -> Array:
	# 英文按词换行，避免许可长句把单词从中间截断；无空格长串退回逐字
	var lines: Array = []
	var cur := ""
	for word in txt.split(" "):
		var trial := word if cur == "" else cur + " " + word
		if _text_w(trial, size) <= max_w or cur == "":
			cur = trial
		else:
			lines.append(cur)
			cur = word
	if cur != "":
		lines.append(cur)
	var out: Array = []
	for ln in lines:
		if _text_w(ln, size) <= max_w:
			out.append(ln)
		else:
			out.append_array(_wrap(ln, size, max_w))
	return out


func _licenses_content_h() -> float:
	var pw := minf(720.0, wp - 48)
	var total := 28.0
	for sec in _licenses_sections():
		total += 26.0
		for para in sec[2]:
			total += _wrap_words(para, 13.5, pw - 64).size() * 19.0 + 8.0
		total += 14.0
	return total


func _draw_licenses() -> void:
	cv.draw_rect(R(0, 0, wp, hp), Color(0, 0, 0, 0.55))
	var pw := minf(720.0, wp - 48)
	var ph := _safe_h() - 36
	var panel := Rect2((wp - pw) / 2, (_safe_h() - ph) / 2, pw, ph)
	_grad_rect(panel, NAVY_LIGHT, NAVY_DEEP, 22)
	var view_top := panel.position.y + 54
	var view_bot := panel.position.y + ph - 72
	var max_scroll := maxf(0.0, _licenses_content_h() - (view_bot - view_top - 8))
	licenses_scroll = clampf(licenses_scroll, 0.0, max_scroll)
	var y := view_top + 8 - licenses_scroll
	if y > view_top - 10 and y < view_bot:
		_text_left(panel.position.x + 32, y,
			"本游戏使用以下开源软件与字体，感谢开源社区。", 13.5,
			Color(CREAM.r, CREAM.g, CREAM.b, 0.75))
	y += 28
	for sec in _licenses_sections():
		if y > view_top - 12 and y < view_bot:
			cv.draw_circle(P(panel.position.x + 37, y), 15 * s,
				Color(GOLD.r, GOLD.g, GOLD.b, 0.16))
			cv.draw_arc(P(panel.position.x + 37, y), 15 * s, 0, TAU, 36,
				Color(GOLD.r, GOLD.g, GOLD.b, 0.5), 1.0 * s, true)
			_icon("doc", Vector2(panel.position.x + 37, y), 15, GOLD_LIGHT)
			_text_left(panel.position.x + 61, y, sec[0], 18, GOLD_LIGHT)
			_text_left(panel.position.x + 61 + _text_w(sec[0], 18) + 12, y,
				sec[1], 12, Color(CREAM.r, CREAM.g, CREAM.b, 0.65))
		y += 26
		for para in sec[2]:
			for ln in _wrap_words(para, 13.5, pw - 64):
				if y > view_top - 8 and y < view_bot:
					_text_left(panel.position.x + 32, y, ln, 13.5,
						Color(CREAM.r, CREAM.g, CREAM.b, 0.92))
				y += 19
			y += 8
		y += 14
	# 上下遮罩裁切滚动内容，再画边框/标题/返回按钮
	cv.draw_rect(R(panel.position.x + 3, panel.position.y + 3,
		panel.size.x - 6, view_top - panel.position.y - 3), NAVY_DEEP)
	cv.draw_rect(R(panel.position.x + 3, view_bot,
		panel.size.x - 6, panel.position.y + panel.size.y - view_bot - 3),
		NAVY_DEEP)
	_rrect(panel, Color(0, 0, 0, 0), GOLD, 1.8, 22)
	_panel_header(panel, "开源许可")
	var btn_w := 54 * 2 + _text_w("返回首页", 17)
	var br := Rect2((wp - btn_w) / 2, panel.position.y + ph - 16 - 46, btn_w, 46)
	_navy_gold_btn(br, true)
	_text(br.get_center().x, br.get_center().y, "返回首页", 17,
		Color(0.25, 0.15, 0.0))
	_add_btn("licenses_back", br)


func _changelog_sections() -> Array:
	# 版本条目（Hayden 定稿）：新版在上、旧版保留在下
	return [
		["V1.1.3", true, [["🧭", "修复APP启动方向"],
			["🌀", "首页添加陀螺仪，漂浮牌可根据手机倾斜移动（漂浮牌可按住拖动）"]]],
		["V1.1.2", false, [["🖼️", "加入了3套首页主题"]]],
		["V1.1.1", false, [["🎨", "加入了2套局内按钮风格"], ["🛠️", "本次更新修复了一些已知bug"]]],
		["V1.1", false, [["📶", "局域网联机上线，同 WiFi 建房与好友同桌"]]],
		["V1.0", false, [["🎉", "一起来掼蛋 V1.0 首发"]]],
	]


func _changelog_content_h() -> float:
	var total := 12.0
	for sec in _changelog_sections():
		total += 50.0 + sec[2].size() * 34.0
	return total


func _draw_changelog() -> void:
	cv.draw_rect(R(0, 0, wp, hp), Color(0, 0, 0, 0.62))
	var pw := minf(680.0, wp - 56)
	var ph := minf(458.0, _safe_h() - 32)
	var panel := Rect2((wp - pw) / 2, (_safe_h() - ph) / 2, pw, ph)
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
	# 版本条目（Hayden 定稿，每版一句）：金胶囊版本标题 + 条目，
	# 排版照 iOS 日志页 versionSection/itemRow；新版在上、旧版保留在下
	var sections := _changelog_sections()
	var view_top := hy + 40
	var view_bot := panel.position.y + ph - 72
	changelog_scroll = clampf(changelog_scroll, 0.0,
		maxf(0.0, _changelog_content_h() - (view_bot - view_top)))
	var sec_y := view_top + 12 - changelog_scroll
	for sec in sections:
		var sec_visible := sec_y > view_top - 16 and sec_y < view_bot + 16
		var cap_w := _text_w(sec[0], 14) + 24
		var cap := Rect2(panel.position.x + 30, sec_y - 11, cap_w, 22)
		var cur_x := cap.position.x + cap_w + 8
		if sec_visible:
			_grad_rect(cap, GOLD_LIGHT, GOLD, 11)
			_rrect(cap, Color(0, 0, 0, 0), GOLD_LIGHT, 1, 11)
			_text(cap.get_center().x, cap.get_center().y, sec[0], 14,
				Color(0.35, 0.20, 0.0))
			if sec[1]:
				_text_left(cur_x, sec_y, "当前版本", 12, GOLD_LIGHT)
				cur_x += _text_w("当前版本", 12) + 8
			cv.draw_line(Vector2(cur_x * s, sec_y * s),
				Vector2((panel.position.x + pw - 30) * s, sec_y * s),
				Color(GOLD.r, GOLD.g, GOLD.b, 0.55), 1.2 * s, true)
		# 表情单独放大绘制（彩色位图字形同字号偏小），文案一字不改
		var item_y := sec_y + 38
		for item in sec[2]:
			if item_y <= view_top - 16 or item_y >= view_bot + 16:
				item_y += 34
				continue
			if item[0] != "":
				cv.draw_string(emoji_font,
					Vector2((panel.position.x + 30) * s, (item_y + 7) * s),
					item[0], HORIZONTAL_ALIGNMENT_LEFT, -1, int(round(21 * s)),
					Color.WHITE)
			else:
				_text(panel.position.x + 30 + 10, item_y, "◆", 11, GOLD_LIGHT)
			_text_left(panel.position.x + 30 + 27, item_y, item[1], 16, CREAM)
			item_y += 34
		sec_y = item_y + 12
	# 上下遮罩裁切滚动内容（渐变与面板底一致），面板外溢出恢复遮罩暗色
	_grad_rect(Rect2(panel.position.x + 3, panel.position.y + 3,
		panel.size.x - 6, view_top - panel.position.y - 3),
		NAVY_LIGHT, NAVY_LIGHT.lerp(NAVY_DEEP, 0.35), 0)
	_grad_rect(Rect2(panel.position.x + 3, view_bot,
		panel.size.x - 6, panel.position.y + panel.size.y - view_bot - 3),
		NAVY_LIGHT.lerp(NAVY_DEEP, 0.82), NAVY_DEEP, 0)
	cv.draw_rect(R(0, panel.position.y + panel.size.y, wp,
		hp - panel.position.y - panel.size.y), Color(0, 0, 0, 0.62))
	cv.draw_rect(R(0, view_bot, panel.position.x, hp - view_bot),
		Color(0, 0, 0, 0.62))
	cv.draw_rect(R(panel.position.x + panel.size.x, view_bot,
		wp - panel.position.x - panel.size.x, hp - view_bot),
		Color(0, 0, 0, 0.62))
	_rrect(panel, Color(0, 0, 0, 0), GOLD, 2.4, 26)
	_rrect(panel.grow(-6), Color(0, 0, 0, 0),
		Color(GOLD.r, GOLD.g, GOLD.b, 0.45), 1, 20)
	for side in [-1, 1]:
		var c2 := Vector2(panel.get_center().x + side * (pw / 2 - 30 - 21), hy)
		cv.draw_set_transform(c2 * s, deg_to_rad(11.0 * side), Vector2.ONE)
		_draw_card(Rect2(-21, -29.8, 42, 59.6),
			"大王" if side > 0 else "小王", "", 1.0, true)
		cv.draw_set_transform(Vector2.ZERO, 0.0, Vector2.ONE)
	_text(panel.get_center().x, hy - 12, "更新日志", 26, GOLD_LIGHT)
	_text(panel.get_center().x, hy + 14, "一起来掼蛋 · " + APP_VERSION, 13.5,
		Color(CREAM.r, CREAM.g, CREAM.b, 0.85))
	var btn_w := 58 * 2 + _text_w("关闭", 18)
	var br := Rect2((wp - btn_w) / 2, panel.position.y + ph - 18 - 46, btn_w, 46)
	_navy_gold_btn(br, true)
	_text(br.get_center().x, br.get_center().y, "关闭", 18,
		Color(0.25, 0.15, 0.0))
	_add_btn("close_overlay", br)


func _draw_apptip() -> void:
	# 网页版下载 App 说明面板（深蓝金边，照更新日志面板样式）
	cv.draw_rect(R(0, 0, wp, hp), Color(0, 0, 0, 0.62))
	var pw := minf(640.0, wp - 56)
	var ph := minf(300.0, _safe_h() - 32)
	var panel := Rect2((wp - pw) / 2, (_safe_h() - ph) / 2, pw, ph)
	_grad_rect(panel, NAVY_LIGHT, NAVY_DEEP, 26)
	_rrect(panel, Color(0, 0, 0, 0), GOLD, 2.4, 26)
	_rrect(panel.grow(-6), Color(0, 0, 0, 0),
		Color(GOLD.r, GOLD.g, GOLD.b, 0.45), 1, 20)
	for corner in [Vector2(14, 14), Vector2(pw - 14, 14),
			Vector2(14, ph - 14), Vector2(pw - 14, ph - 14)]:
		_text(panel.position.x + corner.x, panel.position.y + corner.y,
			"◆", 13, GOLD_LIGHT)
	var title := "局域网联机请下载 App 版"
	var tw := _text_w(title, 24)
	cv.draw_string(emoji_font,
		Vector2((panel.get_center().x - tw / 2 - 34) * s,
			(panel.position.y + 46 + 9) * s),
		"🎨", HORIZONTAL_ALIGNMENT_LEFT, -1, int(round(24 * s)), Color.WHITE)
	_text(panel.get_center().x + 14, panel.position.y + 46, title, 24, GOLD_LIGHT)
	var lines := [
		"网页版受浏览器限制，不能连接局域网。",
		"App 版支持同 WiFi 创建房间、输入地址加入，与好友同桌对局。",
		"空座位可手动添加 AI 陪打，掉线自动托管、重连回座位。",
	]
	var ly := panel.position.y + 92
	for line in lines:
		_text_left(panel.position.x + 44, ly, "◆", 9, GOLD)
		_text_left(panel.position.x + 44 + 18, ly, line, 15.5,
			Color(CREAM.r, CREAM.g, CREAM.b, 0.95))
		ly += 34
	# 第四条：金色下划线链接，居中，点击打开 GitHub 仓库下载
	var link := "点击这里去下载"
	var link_w := _text_w(link, 16.5)
	_text(panel.get_center().x, ly, link, 16.5, GOLD_LIGHT)
	cv.draw_line(P(panel.get_center().x - link_w / 2, ly + 11),
		P(panel.get_center().x + link_w / 2, ly + 11), GOLD_LIGHT, 1.4 * s, true)
	_add_btn("open_github", Rect2(panel.get_center().x - link_w / 2 - 16,
		ly - 16, link_w + 32, 34))
	var ok_w := 58 * 2 + _text_w("知道了", 18)
	var by := panel.position.y + ph - 18 - 46
	var br := Rect2((wp - ok_w) / 2, by, ok_w, 46)
	_navy_gold_btn(br, false)
	_text(br.get_center().x, br.get_center().y, "知道了", 18, GOLD_LIGHT)
	_add_btn("close_overlay", br)


func _lan_sig() -> String:
	if overlay != "lan" or lan == null:
		return ""
	return str([lan.state, lan.status_text, lan.error_text, lan.mode,
		lan.my_seat, lan.my_ready, lan.in_game, lan.host_address,
		str(lan.seats), lan.selftest_running, str(lan.selftest_lines),
		lan.nickname])


func _make_lan_inputs() -> void:
	for spec in [["nick", "输入昵称"], ["ip", "主机 IP:端口"]]:
		var le := LineEdit.new()
		le.placeholder_text = spec[1]
		le.max_length = 24 if spec[0] == "nick" else 32
		le.visible = false
		le.z_index = 100 # 盖在 overlay 绘制层之上，否则被面板遮住
		le.add_theme_font_override("font", font)
		var sb := StyleBoxFlat.new()
		sb.bg_color = Color(0, 0, 0, 0.35)
		sb.border_color = Color(GOLD.r, GOLD.g, GOLD.b, 0.5)
		sb.set_border_width_all(1)
		sb.set_corner_radius_all(10)
		sb.content_margin_left = 12
		sb.content_margin_right = 12
		le.add_theme_stylebox_override("normal", sb)
		le.add_theme_stylebox_override("focus", sb)
		le.add_theme_color_override("font_color", CREAM)
		le.add_theme_color_override("font_placeholder_color",
			Color(CREAM.r, CREAM.g, CREAM.b, 0.45))
		add_child(le)
		if spec[0] == "nick":
			lan_nick_input = le
			le.text = lan.nickname
		else:
			lan_ip_input = le


func _lan_panel() -> Rect2:
	return _overlay_panel_rect()


func _layout_lan_inputs() -> void:
	var show := overlay == "lan" and not OS.has_feature("web") \
		and wp > hp and launch_done
	if lan_nick_input == null:
		return
	lan_nick_input.visible = show
	lan_ip_input.visible = show and lan.state == "idle"
	if not show:
		return
	var panel := _lan_panel()
	lan_nick_input.position = Vector2(panel.position.x + 86,
		panel.position.y + 70) * s
	lan_nick_input.size = Vector2(214, 38) * s
	lan_nick_input.add_theme_font_size_override("font_size", int(16 * s))
	lan_nick_input.editable = lan.state == "idle"
	lan_ip_input.position = Vector2(panel.position.x + 356,
		panel.position.y + 70) * s
	lan_ip_input.size = Vector2(panel.size.x - 356 - 150, 38) * s
	lan_ip_input.add_theme_font_size_override("font_size", int(15 * s))


func _lan_activate(id: String) -> void:
	if OS.has_feature("web"):
		return
	lan.nickname = lan_nick_input.text.strip_edges()
	match id:
		"lan_create":
			lan.create_room()
		"lan_join":
			lan.join_manual(lan_ip_input.text)
		"lan_ready":
			lan.toggle_ready()
		"lan_start":
			if lan.can_start():
				overlay = ""
				overlay_closing = false
				lan.host_start_game()
			else:
				lan.host_start_game() # 座位未满只提示，不开局
		"lan_leave":
			lan.leave_room()
		"lan_selftest":
			lan.run_self_test()
		_:
			if id.begins_with("lan_ai_add_"):
				lan.host_add_ai(int(id.trim_prefix("lan_ai_add_")))
			elif id.begins_with("lan_ai_remove_"):
				lan.host_remove_ai(int(id.trim_prefix("lan_ai_remove_")))


func _lan_btn(id: String, r: Rect2, label: String, prominent: bool,
		disabled: bool = false, font_size: float = 16) -> void:
	_navy_gold_btn(r, prominent and not disabled, false, disabled,
		press_button == id and press_kind == "button" and not disabled)
	_text(r.get_center().x, r.get_center().y, label, font_size,
		Color(CREAM.r, CREAM.g, CREAM.b, 0.45) if disabled
		else (Color(0.25, 0.15, 0.0) if prominent else GOLD_LIGHT))
	if not disabled:
		_add_btn(id, r)


func _dashed_rrect(r: Rect2, col: Color, radius: float = 16.0) -> void:
	# 空座位虚线框：沿圆角矩形周长分段描边
	var pts := _rounded_pts(r.grow(-1.0), radius)
	pts.append(pts[0])
	var acc := 0.0
	for i in range(pts.size() - 1):
		var a := pts[i] / s
		var b := pts[i + 1] / s
		var seg := a.distance_to(b)
		var t := 0.0
		while t < seg:
			var t2 := minf(seg, t + 7.0)
			if int((acc + t) / 7.0) % 2 == 0:
				cv.draw_line(a.lerp(b, t / maxf(seg, 0.01)) * s,
					a.lerp(b, t2 / maxf(seg, 0.01)) * s, col, 1.6 * s, true)
			t = t2
		acc += seg


func _draw_crown(c: Vector2) -> void:
	# 房主皇冠：金色三尖冠 + 红宝石点
	var pts := PackedVector2Array()
	for off in [Vector2(-11, 5), Vector2(-11, -4), Vector2(-5, 1),
			Vector2(0, -8), Vector2(5, 1), Vector2(11, -4), Vector2(11, 5)]:
		pts.append((c + off) * s)
	cv.draw_colored_polygon(pts, GOLD_LIGHT)
	cv.draw_circle((c + Vector2(0, 2)) * s, 2.2 * s, CARD_RED)


func _draw_lan_seat_card(seat: int, cr: Rect2) -> void:
	var info: Dictionary = lan.seats[seat] if seat < lan.seats.size() else {}
	var kind := str(info.get("kind",
		"human" if bool(info.get("human", false)) else "empty"))
	var is_me: bool = seat == lan.my_seat and lan.state != "idle"
	_shadow(cr, Color(0, 0, 0, 0.55), 16, 5)
	if kind == "empty":
		_rrect(cr, Color(0.02, 0.05, 0.12, 0.55), Color(0, 0, 0, 0), 0, 16)
		_dashed_rrect(cr, Color(GOLD.r, GOLD.g, GOLD.b, 0.55), 16)
	else:
		_grad_rect(cr, Color(NAVY_LIGHT.r, NAVY_LIGHT.g, NAVY_LIGHT.b, 0.96),
			Color(NAVY_DEEP.r, NAVY_DEEP.g, NAVY_DEEP.b, 0.97), 16)
		_rrect(cr, Color(0, 0, 0, 0),
			GOLD_LIGHT if is_me else GOLD, 2.0 if is_me else 1.4, 16)
		_rrect(cr.grow(-3.5), Color(0, 0, 0, 0),
			Color(GOLD.r, GOLD.g, GOLD.b, 0.35), 0.8, 13)
	var ac := Vector2(cr.position.x + 32, cr.position.y + 36)
	if kind != "empty":
		var akey := _avatar_key_from_net(str(info.get("avatar", "")))
		var tex: Texture2D = tex_avatar_options.get(akey,
			tex_avatar_options.get("male1"))
		cv.draw_circle(ac * s, 23 * s, GOLD_LIGHT)
		if tex != null:
			cv.draw_texture_rect(tex,
				Rect2((ac - Vector2(22, 22)) * s, Vector2(44, 44) * s), false)
		cv.draw_arc(ac * s, 23 * s, 0, TAU, 48, GOLD_LIGHT, 2.0 * s, true)
		if seat == 0:
			_draw_crown(ac + Vector2(0, -27))
	else:
		# 虚线圆 + 大加号
		for i in 24:
			if i % 2 == 0:
				cv.draw_arc(ac * s, 22 * s, TAU * i / 24.0,
					TAU * (i + 1) / 24.0, 6,
					Color(GOLD.r, GOLD.g, GOLD.b, 0.6), 1.6 * s, true)
		_text(ac.x, ac.y - 1, "+", 30, GOLD_LIGHT)
	var nick := str(info.get("nickname", ""))
	_text_left(cr.position.x + 64, cr.position.y + 25,
		nick if kind != "empty" and nick != "" else "空座位", 16,
		CREAM if kind != "empty" else Color(CREAM.r, CREAM.g, CREAM.b, 0.7))
	var sub := "房主" if seat == 0 and kind == "human" else (
		"AI 电脑" if kind == "ai" else (
		"等待加入" if kind == "empty" else
		("已准备" if bool(info.get("ready", false)) else "未准备")))
	if kind == "human" and not bool(info.get("online", true)):
		sub = "掉线托管"
	_text_left(cr.position.x + 64, cr.position.y + 48, sub, 12.5,
		GOLD_LIGHT if kind != "empty" else Color(CREAM.r, CREAM.g, CREAM.b, 0.6))
	# 准备状态绿色徽章
	if kind != "empty" and bool(info.get("ready", false)):
		var bw := _text_w("已准备", 11) + 18
		var br2 := Rect2(cr.position.x + cr.size.x - bw - 8,
			cr.position.y + 7, bw, 20)
		_rrect(br2, Color(0.13, 0.55, 0.28, 0.95), Color(0.45, 0.95, 0.55), 1, 10)
		cv.draw_circle(Vector2(br2.position.x + 10, br2.get_center().y) * s,
			3.2 * s, Color(0.65, 1.0, 0.72))
		_text(br2.get_center().x + 5, br2.get_center().y, "已准备", 11, Color.WHITE)
	# 房主添加/移除 AI 按钮（座位卡右侧，醒目金边）；客人只看状态
	if lan.state == "hosting" and not lan.in_game and seat > 0:
		var br := Rect2(cr.position.x + cr.size.x - 72,
			cr.position.y + cr.size.y - 40, 64, 32)
		if kind == "empty":
			_lan_btn("lan_ai_add_%d" % seat, br, "+ AI", true, false, 14)
		elif kind == "ai":
			_lan_btn("lan_ai_remove_%d" % seat, br, "移除", false, false, 13)


func _draw_lan() -> void:
	var panel := _lan_panel()
	_shadow(panel, Color(0, 0, 0, 0.65), 24, 12)
	# 背景：当前牌桌背景打底 + 深蓝罩层，与游戏同主题
	if tex_bgs.has(set_bg) and tex_bgs[set_bg] != null:
		_draw_tex_fill(tex_bgs[set_bg], panel, 0.85, 24)
	_grad_rect(panel, Color(NAVY_LIGHT.r, NAVY_LIGHT.g, NAVY_LIGHT.b, 0.78),
		Color(NAVY_DEEP.r, NAVY_DEEP.g, NAVY_DEEP.b, 0.92), 24)
	_rrect(panel, Color(0, 0, 0, 0), GOLD, 2.0, 24)
	_rrect(panel.grow(-4), Color(0, 0, 0, 0),
		Color(GOLD.r, GOLD.g, GOLD.b, 0.35), 0.9, 20)
	var x := panel.position.x + 26
	# 标题金字 + 装饰菱形
	_text_left(x, panel.position.y + 34, "◆ 局域网联机 ◆", 27, GOLD_LIGHT)
	_text_left(x, panel.position.y + 58,
		"同一 WiFi 建房 · 手动输 IP 加入 · 空座位可添加 AI，满 4 座开始",
		12.5, Color(CREAM.r, CREAM.g, CREAM.b, 0.85))
	var close_r := Rect2(panel.position.x + panel.size.x - 54,
		panel.position.y + 16, 38, 38)
	_navy_gold_btn(close_r, false)
	_text(close_r.get_center().x, close_r.get_center().y, "×", 17, GOLD_LIGHT)
	_add_btn("close_overlay", close_r)
	if OS.has_feature("web"):
		_text(panel.get_center().x, panel.position.y + 190,
			"局域网联机请安装 App", 22, GOLD_LIGHT)
		_text(panel.get_center().x, panel.position.y + 224,
			"网页版受浏览器限制不能连局域网，iOS / 安卓 App 版可同 WiFi 建房对局",
			13.5, Color(CREAM.r, CREAM.g, CREAM.b, 0.85))
		return
	# 昵称行 + 房间地址/加入行（输入框为 LineEdit 覆盖层；联机固定完整对局，无模式切换）
	_text_left(x, panel.position.y + 89, "昵称", 15, GOLD_LIGHT)
	if lan.state == "hosting":
		_text_left(panel.position.x + 330, panel.position.y + 89,
			"房间 " + lan.host_address, 15, GOLD_LIGHT)
	elif lan.state == "idle":
		_lan_btn("lan_join", Rect2(panel.position.x + panel.size.x - 26 - 104,
			panel.position.y + 70, 104, 38), "加入房间", false)
	else:
		_text_left(panel.position.x + 330, panel.position.y + 89,
			"正在连接房间…" if lan.state == "connecting"
			else "已加入房间 · 等待房主开始",
			14, Color(CREAM.r, CREAM.g, CREAM.b, 0.9))
	# 围桌布局：椭圆牌桌 + 上下左右四座位（对家上、右家右、左家左、房主下）
	var cx := panel.get_center().x
	var cy := panel.position.y + 218
	# 桌影与椭圆桌（多层金边）
	for layer in 3:
		var rr := Vector2(262 - layer * 7, 92 - layer * 4)
		var pts := PackedVector2Array()
		for i in 64:
			var a := TAU * i / 64.0
			pts.append(Vector2(cx + cos(a) * rr.x, cy + 4 + sin(a) * rr.y) * s)
		cv.draw_colored_polygon(pts,
			Color(0, 0, 0, 0.35) if layer == 0 else
			(Color(GOLD.r, GOLD.g, GOLD.b, 0.5) if layer == 1
			else Color(0.03, 0.14, 0.20, 0.92)))
	var ring := PackedVector2Array()
	for i in 65:
		var a := TAU * i / 64.0
		ring.append(Vector2(cx + cos(a) * 238, cy + 4 + sin(a) * 80) * s)
	cv.draw_polyline(ring, Color(GOLD.r, GOLD.g, GOLD.b, 0.45), 1.4 * s, true)
	_text(cx, cy - 12, "掼 蛋", 30, Color(GOLD.r, GOLD.g, GOLD.b, 0.55))
	var center_note := ""
	if lan.state == "hosting":
		center_note = lan.host_address
		if lan.host_candidates.size() > 1:
			center_note += "（" + "、".join(lan.host_candidates.slice(1)) + "）"
	elif lan.state == "idle":
		center_note = "创建房间或输入 IP 加入"
	elif lan.state == "connecting":
		center_note = "正在连接…"
	else:
		center_note = "等待房主开始"
	_text(cx, cy + 18, center_note, 13,
		Color(CREAM.r, CREAM.g, CREAM.b, 0.85))
	var card := Vector2(196, 74)
	var seat_rects := {
		0: Rect2(cx - card.x / 2, panel.position.y + 250, card.x, card.y),
		1: Rect2(panel.position.x + panel.size.x - 22 - card.x,
			cy - card.y / 2, card.x, card.y),
		2: Rect2(cx - card.x / 2, panel.position.y + 112, card.x, card.y),
		3: Rect2(panel.position.x + 22, cy - card.y / 2, card.x, card.y),
	}
	for seat in [2, 3, 1, 0]:
		_draw_lan_seat_card(seat, seat_rects[seat])
	# 底部操作行
	var by := panel.position.y + panel.size.y - 72
	if lan.state == "idle":
		_lan_btn("lan_create", Rect2(cx - 230, by, 210, 44), "创建房间", true)
		if not lan.selftest_running:
			_lan_btn("lan_selftest", Rect2(cx + 20, by, 210, 44),
				"联机自测", false)
	elif lan.state == "hosting" and not lan.in_game:
		var missing: int = lan.empty_count()
		_lan_btn("lan_start", Rect2(cx - 250, by, 240, 44),
			"开始游戏" if missing == 0 else "开始游戏（还差 %d 座）" % missing,
			true, missing > 0)
		_lan_btn("lan_leave", Rect2(cx + 10, by, 170, 44), "解散房间", false)
		if missing > 0:
			_text_left(cx + 196, by + 22, "座位满了才能开始", 13,
				Color(CREAM.r, CREAM.g, CREAM.b, 0.8))
	elif lan.state == "guest" and not lan.in_game:
		_lan_btn("lan_ready", Rect2(cx - 250, by, 240, 44),
			"取消准备" if lan.my_ready else "准备", true)
		_lan_btn("lan_leave", Rect2(cx + 10, by, 170, 44), "离开房间", false)
	elif lan.in_game:
		_text(cx, by + 22, "对局进行中，关闭大厅回牌桌", 14, GOLD_LIGHT)
	# 状态/错误/自测日志（底部一行，不压按钮）
	var ty := panel.position.y + panel.size.y - 16
	if lan.error_text != "":
		_text(cx, ty, lan.error_text, 13, Color(1.0, 0.6, 0.5))
	elif not lan.selftest_lines.is_empty():
		_text(cx, ty, str(lan.selftest_lines.back()), 12.5,
			Color(CREAM.r, CREAM.g, CREAM.b, 0.9))
	elif lan.status_text != "":
		_text(cx, ty, lan.status_text, 13,
			Color(CREAM.r, CREAM.g, CREAM.b, 0.9))
	elif lan.state == "idle":
		_text(cx, ty, "首次联机请允许「本地网络」权限；误拒后到系统设置开启再重进",
			12, Color(CREAM.r, CREAM.g, CREAM.b, 0.65))


# ---------------- 局域网联机（房主权威 / 客人镜像） ----------------

func _selftest_fast_active() -> bool:
	return net_selftest_fast and lan != null and lan.selftest_running


func _apply_avatar_keys() -> void:
	tex_avatars = []
	for k in avatar_keys:
		tex_avatars.append(tex_avatar_options.get(k,
			tex_avatar_options["male1"]))


static func _avatar_key_from_net(name: String) -> String:
	match name:
		"AvatarSelf": return "self"
		"AvatarMale1": return "male1"
		"AvatarMale2": return "male2"
		"AvatarMale3": return "male3"
		"AvatarMale4": return "male4"
		"AvatarFemale1": return "female1"
		"AvatarFemale2": return "female2"
		"AvatarFemale3": return "female3"
		"AvatarFemale4": return "female4"
		_: return "male1"


static func _avatar_net_name(key: String) -> String:
	match key:
		"self": return "AvatarSelf"
		"male1": return "AvatarMale1"
		"male2": return "AvatarMale2"
		"male3": return "AvatarMale3"
		"male4": return "AvatarMale4"
		"female1": return "AvatarFemale1"
		"female2": return "AvatarFemale2"
		"female3": return "AvatarFemale3"
		"female4": return "AvatarFemale4"
		_: return "AvatarMale1"


func _net_reset() -> void:
	net_selftest_fast = false
	pending_guest_snapshot = {}
	net_role = "none"
	net_human_seats = []
	net_trustee_seats = []
	net_my_seat = 0
	last_net_event = {}
	recent_net_voices = []
	guest_last_event_seq = 0
	guest_last_voice_seq = 0
	guest_deal_seq = -1
	settlement_info = {}


func _net_broadcast() -> void:
	if net_role == "host" and lan != null:
		lan.broadcast_snapshot()


func _net_lobby_changed() -> void:
	overlay_sig = ""


func _net_host_start(m: String, human_names: Dictionary,
		human_avatars: Dictionary, selftest: bool,
		ai_names: Dictionary = {}, ai_avatars: Dictionary = {}) -> void:
	net_selftest_fast = selftest
	pending_guest_snapshot = {}
	net_role = "host"
	net_human_seats = []
	for seat in human_names:
		net_human_seats.append(int(seat))
	net_human_seats.sort()
	net_trustee_seats = []
	net_my_seat = 0
	mode = m
	team_level_idx = [0, 0]
	round_level = 2
	last_finish = []
	match_over = false
	trustee = false
	# AI 座位名字/头像随机，真人座位用昵称/头像
	var male_pool := ["male1", "male2", "male3", "male4"]
	male_pool.shuffle()
	var female_pool := ["female1", "female2", "female3", "female4"]
	female_pool.shuffle()
	for seat in 4:
		if human_names.has(seat):
			names[seat] = str(human_names[seat])
			avatar_keys[seat] = _avatar_key_from_net(
				str(human_avatars.get(seat, "AvatarSelf" if seat == 0
					else "AvatarMale1")))
		elif seat > 0:
			# 大厅里手动添加的 AI 沿用其名字/头像；无则随机（兼容旧流程）
			if ai_names.has(seat) and str(ai_names[seat]) != "":
				names[seat] = str(ai_names[seat])
			else:
				var pool: Array = NAME_POOLS[seat]
				var choices := pool.filter(func(n): return n != names[seat])
				names[seat] = choices[rng.randi_range(0, choices.size() - 1)] \
					if not choices.is_empty() else pool[0]
			if ai_avatars.has(seat) and str(ai_avatars[seat]) != "":
				avatar_keys[seat] = _avatar_key_from_net(
					str(ai_avatars[seat]))
				male_pool.erase(avatar_keys[seat])
				female_pool.erase(avatar_keys[seat])
			else:
				avatar_keys[seat] = male_pool.pop_back() if seat in [1, 2] \
					else female_pool.pop_back()
	_apply_avatar_keys()
	if sound:
		sound.set_voice_speakers([0, 1, 2, 3])
		sound.set_bgm(set_bgm)
	state = "table"
	overlay = ""
	_start_round(true)


func _net_selftest_host_trustee() -> void:
	# 自测房主托管 AI 代打 seat0（发牌中先置位，开打后 _begin_turn 调度）
	trustee = true
	if phase in ["my", "ai"] and current_seat == 0:
		phase = "ai"
		_schedule_ai(0)


func _net_selftest_done() -> void:
	net_selftest_fast = false
	trustee = false
	_net_reset()
	_go_home()
	overlay = "lan"
	overlay_t = 1.0
	overlay_closing = false


func _net_remote_play(seat: int, card_ids: Array) -> String:
	if net_role != "host" or phase not in ["my", "ai"]:
		return "现在不能出牌"
	if current_seat != seat:
		return "还没轮到你"
	var hand_ids := {}
	for c in hands[seat]:
		hand_ids[int(c.get("id", -1))] = c
	var seen := {}
	var cards: Array = []
	for id in card_ids:
		var cid := int(id)
		if not hand_ids.has(cid) or seen.has(cid):
			return "手牌数据不对"
		seen[cid] = true
		cards.append(hand_ids[cid])
	if cards.is_empty():
		return "手牌数据不对"
	var info := Guandan.classify(cards, round_level)
	if not bool(info.get("valid", false)):
		return "这不是合法牌型"
	if not last_play.is_empty() and int(last_play["seat"]) != seat \
			and not Guandan.can_beat(cards, last_play["info"], round_level):
		return "管不住上家的" + str(last_play["info"]["name"])
	_do_play(seat, cards)
	return ""


func _net_remote_pass(seat: int) -> String:
	if net_role != "host" or phase not in ["my", "ai"]:
		return "现在不能不出"
	if current_seat != seat:
		return "还没轮到你"
	if last_play.is_empty() or int(last_play["seat"]) == seat:
		return "这一轮由你先出，不能不出"
	_do_pass(seat)
	return ""


func _net_set_trustee(seat: int, on: bool) -> void:
	if net_role != "host":
		return
	if on:
		if not net_trustee_seats.has(seat):
			net_trustee_seats.append(seat)
		if phase in ["my", "ai"] and current_seat == seat:
			phase = "ai"
			_schedule_ai(seat)
	else:
		net_trustee_seats.erase(seat)
		if phase in ["my", "ai"] and current_seat == seat:
			ai_thinking_seat = -1
			ai_has_pending = false
			countdown = 15.0
			turn_seq += 1
	_net_broadcast()


func _net_seat_disconnected(seat: int) -> void:
	if net_role != "host":
		return
	if not net_trustee_seats.has(seat):
		net_trustee_seats.append(seat)
	broadcast = names[seat] + " 掉线，AI 托管继续"
	if phase in ["my", "ai"] and current_seat == seat:
		phase = "ai"
		_schedule_ai(seat)
	_net_broadcast()


func _net_seat_reconnected(seat: int) -> void:
	if net_role != "host":
		return
	net_trustee_seats.erase(seat)
	broadcast = names[seat] + " 已重连"
	if phase in ["my", "ai"] and current_seat == seat:
		ai_thinking_seat = -1
		ai_has_pending = false
		countdown = 15.0
		turn_seq += 1
	_net_broadcast()


func _net_make_snapshot(seat: int, online_seats: Array) -> Dictionary:
	var partner := (seat + 2) % 4
	var partner_ids: Array = []
	if finished.has(seat) and not finished.has(partner):
		for c in hands[partner]:
			partner_ids.append(int(c.get("id", -1)))
	var phase_text := "playing"
	match phase:
		"dealing": phase_text = "dealing"
		"tribute": phase_text = "tribute"
		"settlement", "settling": phase_text = "settlement"
		_: phase_text = "playing"
	var bubble_dict := {}
	for s in bubble:
		bubble_dict[str(int(s))] = bubble[s]
	var table_plays: Array = []
	for s in played:
		var ids: Array = []
		for c in played[s]:
			ids.append(int(c.get("id", -1)))
		table_plays.append({"seat": int(s), "cardIds": ids})
	var hand_ids: Array = []
	for c in hands[seat]:
		hand_ids.append(int(c.get("id", -1)))
	var counts_arr: Array = []
	for h in hands:
		counts_arr.append(h.size())
	var avatars: Array = []
	for k in avatar_keys:
		avatars.append(_avatar_net_name(k))
	var snap := {
		"phase": phase_text, "mode": mode, "yourSeat": seat,
		"handIds": hand_ids, "partnerHandIds": partner_ids,
		"counts": counts_arr, "names": names.duplicate(),
		"avatars": avatars,
		"humanSeats": net_human_seats.duplicate(),
		"trusteeSeats": net_trustee_seats.duplicate(),
		"onlineSeats": online_seats,
		"currentSeat": current_seat, "firstMarkSeat": first_mark_seat,
		"aiThinkingSeat": ai_thinking_seat,
		"lastPlaySeat": int(last_play.get("seat", -1)),
		"lastPlayIds": [],
		"tablePlays": table_plays,
		"finished": finished.duplicate(),
		"roundLevel": round_level,
		"teamLevelIdx": team_level_idx.duplicate(),
		"countdown": int(ceil(countdown)),
		"message": broadcast, "tributeNote": tribute_note,
		"bubble": bubble_dict,
		"matchOver": match_over,
		"voices": recent_net_voices.duplicate(),
		"dealSeq": deal_seq_counter,
	}
	if not last_play.is_empty():
		var lids: Array = []
		for c in last_play["cards"]:
			lids.append(int(c.get("id", -1)))
		snap["lastPlayIds"] = lids
	if not settlement_info.is_empty():
		snap["settlement"] = settlement_info
	if not last_net_event.is_empty():
		snap["event"] = last_net_event
	return snap


func _net_room_ended(text: String) -> void:
	_net_reset()
	_go_home()
	broadcast = text


func _net_apply_snapshot(snap: Dictionary, bypass_deal_hold := false) -> void:
	if not bypass_deal_hold:
		var elapsed := float(Time.get_ticks_msec()
			- guest_deal_started_msec) / 1000.0
		var local_deal_running := phase == "dealing" \
			and int(snap.get("dealSeq", -1)) == guest_deal_seq \
			and elapsed < DEAL_TOTAL - 0.02
		if local_deal_running and str(snap.get("phase", "")) != "dealing":
			pending_guest_snapshot = snap
			return
		if int(snap.get("dealSeq", -1)) != guest_deal_seq \
				and str(snap.get("phase", "")) != "dealing":
			var fresh := (snap.get("finished", []) as Array).is_empty() \
				and (snap.get("handIds", []) as Array).size() >= 21
			for c in snap.get("counts", []):
				if int(c) < 21:
					fresh = false
			if fresh:
				var dealing_snap := snap.duplicate(true)
				dealing_snap["phase"] = "dealing"
				dealing_snap["tablePlays"] = []
				dealing_snap["lastPlaySeat"] = -1
				dealing_snap["lastPlayIds"] = []
				dealing_snap.erase("event")
				dealing_snap["voices"] = []
				dealing_snap.erase("settlement")
				dealing_snap["aiThinkingSeat"] = -1
				dealing_snap["countdown"] = 15
				dealing_snap["message"] = "发牌中…"
				_net_apply_snapshot(dealing_snap, true)
				pending_guest_snapshot = snap
				return
		if str(snap.get("phase", "")) == "dealing":
			pending_guest_snapshot = {}
	net_role = "guest"
	var r := int(snap.get("yourSeat", 0))
	net_my_seat = r
	var rot := func(seat: int) -> int:
		return -1 if seat < 0 else (seat - r + 4) % 4
	var by_id: Dictionary = {}
	for c in Guandan.make_deck():
		by_id[int(c["id"])] = c
	var cards_of := func(ids: Array) -> Array:
		var out: Array = []
		for id in ids:
			if by_id.has(int(id)):
				out.append(by_id[int(id)])
		return out
	mode = str(snap.get("mode", "full"))
	round_level = int(snap.get("roundLevel", 2))
	var tli: Array = snap.get("teamLevelIdx", [0, 0])
	if tli.size() == 2:
		team_level_idx = [int(tli[r % 2]), int(tli[1 - r % 2])]
	var snap_names: Array = snap.get("names", names)
	var snap_avatars: Array = snap.get("avatars", [])
	for local in 4:
		names[local] = str(snap_names[(r + local) % 4]) \
			if snap_names.size() == 4 else names[local]
		avatar_keys[local] = _avatar_key_from_net(
			str(snap_avatars[(r + local) % 4])) \
			if snap_avatars.size() == 4 else avatar_keys[local]
	avatar_keys[0] = "self"
	_apply_avatar_keys()
	net_human_seats = []
	for s in snap.get("humanSeats", []):
		net_human_seats.append(rot.call(int(s)))
	match_over = bool(snap.get("matchOver", false))
	broadcast = str(snap.get("message", ""))
	tribute_note = str(snap.get("tributeNote", ""))
	finished = []
	for s in snap.get("finished", []):
		finished.append(rot.call(int(s)))
	current_seat = rot.call(int(snap.get("currentSeat", 0)))
	first_mark_seat = rot.call(int(snap.get("firstMarkSeat", -1)))
	ai_thinking_seat = rot.call(int(snap.get("aiThinkingSeat", -1)))
	countdown = float(int(snap.get("countdown", 15)))
	# 手牌镜像
	var my_hand: Array = cards_of.call(snap.get("handIds", []))
	var old_ids := {}
	for c in hands[0]:
		old_ids[int(c.get("id", -1))] = true
	var hand_changed := old_ids.size() != my_hand.size()
	if not hand_changed:
		for c in my_hand:
			if not old_ids.has(int(c.get("id", -2))):
				hand_changed = true
	var snap_counts: Array = snap.get("counts", [0, 0, 0, 0])
	var new_hands: Array = [[], [], [], []]
	for local in 4:
		var host_seat := (r + local) % 4
		var count := int(snap_counts[host_seat]) \
			if snap_counts.size() == 4 else 0
		if local == 0:
			new_hands[0] = my_hand
		elif local == 2 and not (snap.get("partnerHandIds", []) as Array).is_empty():
			new_hands[2] = cards_of.call(snap["partnerHandIds"])
		else:
			var placeholders: Array = []
			for i in count:
				placeholders.append({"rank": "2", "suit": "♠",
					"id": -1000 - local * 100 - i})
			new_hands[local] = placeholders
	hands = new_hands
	if hand_changed:
		var keep_sel := {}
		for i in hand.size():
			if i < selected.size() and selected[i]:
				keep_sel[int(hand[i].get("id", -1))] = true
		if grouped:
			grouped_groups = Guandan.group_hand(hands[0], round_level)
			var flat: Array = []
			for g in grouped_groups:
				flat.append_array(g["cards"])
			hands[0] = flat
		else:
			hands[0] = Guandan.sort_hand(hands[0], round_level)
		hand = hands[0]
		selected.clear()
		for c in hand:
			selected.append(keep_sel.has(int(c.get("id", -2))))
	else:
		hand = hands[0]
	counts = [hands[0].size(), hands[1].size(), hands[2].size(),
		hands[3].size()]
	# 桌面出牌
	played.clear()
	pass_flag.clear()
	combo_name.clear()
	for tp in snap.get("tablePlays", []):
		var local: int = rot.call(int(tp.get("seat", 0)))
		var cs: Array = cards_of.call(tp.get("cardIds", []))
		played[local] = cs
		pass_flag[local] = cs.is_empty()
		combo_name[local] = str(Guandan.classify(cs, round_level)["name"]) \
			if not cs.is_empty() else ""
	if int(snap.get("lastPlaySeat", -1)) >= 0 \
			and not (snap.get("lastPlayIds", []) as Array).is_empty():
		var cs: Array = cards_of.call(snap["lastPlayIds"])
		last_play = {"seat": rot.call(int(snap["lastPlaySeat"])),
			"cards": cs, "info": Guandan.classify(cs, round_level)}
	else:
		last_play = {}
	# 阶段与发牌动画
	var snap_phase := str(snap.get("phase", "playing"))
	if int(snap.get("dealSeq", -1)) != guest_deal_seq:
		guest_deal_seq = int(snap.get("dealSeq", -1))
		grouped = false
		grouped_groups = []
		selected.clear()
		for i in hand.size():
			selected.append(false)
		trustee = false
		guest_alarm_seats.clear()
		alarm_seats.clear()
		deal_t = 0.0
		deal_prev_t = 0.0
		guest_deal_started_msec = Time.get_ticks_msec()
		hint_step = 0
		fx_t = -1.0
		particles.clear()
	match snap_phase:
		"dealing":
			phase = "dealing"
		"tribute":
			if phase != "tribute":
				tribute_t = 1.6
			phase = "tribute"
		"settlement":
			phase = "settlement"
		_:
			phase = "my" if current_seat == 0 and not trustee else "ai"
	trustee = (snap.get("trusteeSeats", []) as Array).has(r)
	if snap_phase == "playing":
		phase = "my" if current_seat == 0 and not trustee else "ai"
	state = "table"
	overlay = ""
	# 结算文案按客人视角
	if snap.has("settlement"):
		settlement_info = snap["settlement"]
		_guest_settlement_strings(settlement_info, r)
	# 气泡
	var snap_bubble: Dictionary = snap.get("bubble", {})
	for key in snap_bubble:
		var local: int = rot.call(int(key))
		if str(bubble.get(local, "")) != str(snap_bubble[key]):
			_set_bubble(local, str(snap_bubble[key]))
	# 语音去重
	var voices: Array = snap.get("voices", []).duplicate()
	voices.sort_custom(func(a, b): return int(a["seq"]) < int(b["seq"]))
	for v in voices:
		if int(v.get("seq", 0)) > guest_last_voice_seq:
			guest_last_voice_seq = int(v["seq"])
			if sound:
				sound.speak(rot.call(int(v.get("seat", 0))),
					str(v.get("key", "")))
	# 出牌事件音效/特效去重
	var ev: Dictionary = snap.get("event", {})
	if not ev.is_empty() and int(ev.get("seq", 0)) > guest_last_event_seq:
		guest_last_event_seq = int(ev["seq"])
		var local: int = rot.call(int(ev.get("seat", 0)))
		if str(ev.get("kind", "")) == "play":
			var cs: Array = cards_of.call(ev.get("cardIds", []))
			if sound:
				sound.play_cards()
			var info := Guandan.classify(cs, round_level)
			if bool(info.get("valid", false)):
				if info["type"] in ["bomb", "jokerBomb"] and sound:
					sound.bomb(cs.size())
					if set_vib:
						sound.haptic(60)
				_show_fx(info, cs, local)
		else:
			if sound:
				sound.pass_sound()
	# 剩 10 张警报
	if snap_phase == "playing":
		for local in 4:
			if hands[local].size() == 10 \
					and not guest_alarm_seats.has(local):
				guest_alarm_seats[local] = true
				if sound:
					sound.alarm()
		turn_seq += 1
		no_beat = false
		if current_seat == 0 and not trustee:
			_check_no_beat()
	bg_sig = ""


func _guest_settlement_strings(info: Dictionary, r: int) -> void:
	var win := int(info.get("winTeam", 0)) == r % 2
	var rank_names := ["头游", "二游", "三游", "末游"]
	var rank_line := ""
	var fin: Array = info.get("finished", [])
	for i in fin.size():
		var local := (int(fin[i]) - r + 4) % 4
		rank_line += rank_names[i] + " " + names[local] \
			+ ("（我方）" if local % 2 == 0 else "（对方）")
		if i < 3:
			rank_line += " · "
	var mult := mini(32, int(pow(2.0, float(int(info.get("bombCount", 0))))))
	if bool(info.get("matchWin", false)):
		settlement_title = "🏆 " + ("我方" if win else "对方") + " 赢下整场！"
		settlement_text = "打 A 成功，全场结束。点击下一局重新从打 2 开始。"
	else:
		settlement_title = "我方获胜" if win else "对方获胜"
		settlement_text = ("我方" if win else "对方") + "头游，队友第 " \
			+ str(int(info.get("partnerRank", 4))) + " 名，升 " \
			+ str(int(info.get("up", 0))) + " 级。下一局打 " \
			+ Guandan.rank_text(int(info.get("roundLevelAfter", 2))) + "。"
	settlement_text += " 本局倍数 ×" + str(mult) + "（炸弹 " \
		+ str(int(info.get("bombCount", 0))) + " 个）。\n" + rank_line
	if mode == "quick":
		var first_local := (int(fin[0]) - r + 4) % 4 if not fin.is_empty() else 0
		settlement_text = "快速开始结果：" + ("我方获胜" if win else "对方获胜") \
			+ " · 头游 " + names[first_local] + " · " \
			+ ("我方" if win else "对方") + "升 " \
			+ str(int(info.get("up", 0))) \
			+ " 级。快速开始到此结束，点下面按钮回首页看结果。\n" + rank_line
	broadcast = settlement_title
