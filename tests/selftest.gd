extends SceneTree
## 单机完整流程自测：godot --headless --path project --script tests/selftest.gd
const Guandan := preload("res://scripts/engine.gd")
var fails := 0
var total := 0

func check(name: String, cond: bool) -> void:
	total += 1
	print(("PASS " if cond else "FAIL ") + name)
	if not cond:
		fails += 1

func card(rank: String, suit: String, id: int) -> Dictionary:
	return {"rank": rank, "suit": suit, "id": id}

func _init() -> void:
	call_deferred("run")

func run() -> void:
	var scene: PackedScene = load("res://main.tscn")
	var m = scene.instantiate()
	root.add_child(m)
	await process_frame
	await process_frame
	m.launch_done = true
	m.intro_done = true
	m.home_enter_t = 1.0
	m.wp = 956.0
	m.hp = 440.0
	m.safe_m = 59.0
	m.safe_b = 21.0
	m.s = 2.0
	check("首页9张漂浮牌", m.float_cards.size() == 9)
	check("漂浮牌首张大王spec避开人物脸", m.float_cards[0]["rank"] == "大王"
		and m.float_cards[0]["rel"] == Vector2(0.38, 0.16))
	var float_right := 0
	var float_min_x := 1.0
	var float_max_x := 0.0
	for fc in m.float_cards:
		if (fc["rel"] as Vector2).x > 0.5:
			float_right += 1
		float_min_x = minf(float_min_x, (fc["rel"] as Vector2).x)
		float_max_x = maxf(float_max_x, (fc["rel"] as Vector2).x)
	check("漂浮牌初始全屏分散左右都有", float_right >= 4
		and float_min_x < 0.1 and float_max_x > 0.9)
	check("首页背景三套已加载", m.tex_home_bgs.size() == 3
		and m.tex_home_bgs[0] != null and m.tex_home_bgs[1] != null
		and m.tex_home_bgs[2] != null)
	check("冷启动随机背景下标合法", m.home_bg_idx >= 0 and m.home_bg_idx <= 2)
	check("牌宽58pt不缩小", absf(m._card_w() - 58.0) < 0.01)

	m.rng.seed = 20261213
	m._start_game("quick")
	check("快速开始进入发牌", m.state == "table" and m.phase == "dealing" and m.mode == "quick")
	var ids := {}
	var sizes_ok := true
	for h in m.hands:
		sizes_ok = sizes_ok and h.size() == 27
		for c in h:
			ids[int(c["id"])] = true
	check("四家各27张共108张不重复", sizes_ok and ids.size() == 108)
	m.deal_t = 2.81
	m._process(0.05)
	check("发牌结束进入出牌阶段", m.phase in ["my", "ai"])
	check("首出为红桃3持有者", m.current_seat == Guandan.first_leader_hearts3(m.hands))

	m._begin_turn(0)
	m.last_play = {}
	var before: int = m.hand.size()
	for i in m.selected.size():
		m.selected[i] = false
	var picked := 0
	var seen_rank := ""
	for i in m.hand.size():
		var r: String = m.hand[i]["rank"]
		if r != "大王" and r != "小王" and r != seen_rank:
			m.selected[i] = true
			seen_rank = r
			picked += 1
			if picked == 2:
				break
	m._play_mine()
	check("非法牌型被拦截", m.hand.size() == before and m.phase == "my")
	for i in m.selected.size():
		m.selected[i] = false
	m.hint_step = 0
	m._hint()
	var hint_cards: Array = m._selected_cards()
	check("提示选出合法牌型", not hint_cards.is_empty()
		and bool(Guandan.classify(hint_cards, m.round_level)["valid"]))
	m._play_mine()
	check("出牌后手牌减少", m.hand.size() == before - hint_cards.size())
	check("逆时针下家为右家3", m.current_seat == 3 and m.phase == "ai"
		and m.ai_thinking_seat == 3)
	var steps := 0
	while m.phase == "ai" and steps < 12:
		m.ai_timer = 0.0
		m._process(0.01)
		steps += 1
	check("AI轮转后回到己方或结算", m.phase in ["my", "settlement", "settling"])

	m._start_game("quick")
	m._finish_deal()
	m.hands[0] = [card("3", "♠", 900), card("4", "♣", 901), card("5", "♦", 902)]
	m.hand = m.hands[0]
	m.selected = [false, false, false]
	m.counts[0] = 3
	m.finished = []
	m.last_play = {"seat": 3, "cards": [card("大王", "", 903)],
		"info": Guandan.classify([card("大王", "", 903)], m.round_level)}
	m._begin_turn(0)
	check("无牌可管触发no_beat", m.no_beat and m.phase == "my")
	m.buttons.clear()
	m._press(Vector2(400, 120))
	check("空白按下即透明化", m.peek)
	m._release(Vector2(400, 120))
	check("无牌可管点空白过牌", not m.no_beat and bool(m.pass_flag.get(0, false)))

	m.hands[0] = [card("7", "♥", 910), card("8", "♥", 911), card("9", "♥", 912),
		card("10", "♥", 913), card("J", "♥", 914), card("K", "♠", 915),
		card("3", "♣", 916), card("4", "♦", 917)]
	m.hand = m.hands[0]
	m.selected = [false, false, false, false, false, false, false, false]
	m.round_level = 2
	m._suit_pick("♥")
	check("红桃按钮选同花顺5张", m._selected_cards().size() == 5
		and Guandan.classify(m._selected_cards(), 2)["type"] == "sflush")
	m.last_play = {"seat": 3, "cards": [card("J", "♠", 918)],
		"info": Guandan.classify([card("J", "♠", 918)], 2)}
	m.finished = []
	m._begin_turn(0)
	m.hint_step = 0
	m._hint()
	var hc: Array = m._selected_cards()
	check("提示不拆同花顺先用散牌K", hc.size() == 1 and hc[0]["rank"] == "K")

	m.rng.seed = 777
	m._start_game("full")
	m._finish_deal()
	m._activate("sort")
	var grouped_total := 0
	for g in m._groups():
		grouped_total += g.size()
	check("一键理牌分组覆盖27张", m.grouped and grouped_total == 27
		and m.grouped_groups.size() == m._groups().size())
	m._activate("sort")
	check("还原关闭理牌", not m.grouped)

	m._begin_turn(0)
	m._activate("trustee")
	check("托管开启AI代打", m.trustee and m.phase == "ai" and m.ai_thinking_seat == 0)
	m._activate("trustee")
	check("取消托管恢复手动", not m.trustee and m.phase == "my")

	m.set_bg = "oval1"
	m.set_scale = 115.0
	m.set_fps = true
	m._activate("set_btn_esport")
	m._save_settings()
	m.set_bg = "square1"
	m.set_scale = 100.0
	m.set_fps = false
	m.set_btn_style = "guofeng"
	m._load_settings()
	check("设置持久化背景/大小/帧率/按钮风格", m.set_bg == "oval1"
		and absf(m.set_scale - 115.0) < 0.01 and m.set_fps
		and m.set_btn_style == "esport")
	m.set_bg = "square1"
	m.set_scale = 100.0
	m.set_fps = false
	m.set_btn_style = "guofeng"
	m._save_settings()
	m._activate("settings")
	check("设置页打开", m.overlay == "settings")
	m._activate("close_overlay")
	m._process(0.3)
	m._activate("licenses")
	check("开源许可页打开且可滚动", m.overlay == "licenses"
		and m._licenses_content_h() > 300.0
		and m._licenses_sections().size() == 3)
	m._scroll_overlay(120)
	check("开源许可页滚动", m.licenses_scroll > 0.0)
	m._activate("licenses_back")
	m._process(0.3)
	check("开源许可返回首页", m.overlay == "")
	m._activate("rules")
	check("规则页打开", m.overlay == "rules")
	m._activate("close_overlay")
	m._activate("changelog")
	check("更新日志打开", m.overlay == "changelog")
	m._activate("close_overlay")
	check("新版本判定", m._is_newer_version("V9.9.9")
		and not m._is_newer_version(m.APP_VERSION)
		and not m._is_newer_version("V1.0"))
	# 更新检测：多数据源 + 15 秒超时 + 失败重试 3 次间隔递增
	check("更新检测多数据源", m.UPDATE_SOURCES.size() == 3
		and str(m.UPDATE_SOURCES[0]).contains("github.io")
		and str(m.UPDATE_SOURCES[1]).contains("jsdelivr")
		and not str(m.UPDATE_SOURCES).contains("api.github.com")
		and m.UPDATE_TIMEOUT == 15.0)
	check("更新重试间隔递增", m.UPDATE_RETRY_DELAYS.size() == 3
		and float(m.UPDATE_RETRY_DELAYS[0]) < float(m.UPDATE_RETRY_DELAYS[1])
		and float(m.UPDATE_RETRY_DELAYS[1]) < float(m.UPDATE_RETRY_DELAYS[2]))
	var parsed_v: Dictionary = m._parse_update_data(
		{"version": "V9.9.9", "notes": "说明", "url": "https://example.com"})
	var parsed_a: Dictionary = m._parse_update_data(
		{"tag_name": "V9.9.8", "body": "说明2", "html_url": "https://example.org"})
	check("更新数据两种格式解析", parsed_v["tag"] == "V9.9.9"
		and parsed_v["notes"] == "说明" and parsed_a["tag"] == "V9.9.8"
		and parsed_a["url"] == "https://example.org")
	# 自动检测同版本只提示一次，手动检查忽略已提示记录
	m.update_seen_tag = "V9.9.9"
	m.update_pending = false
	m.update_manual = false
	m._handle_update_data({"version": "V9.9.9", "notes": "x", "url": "u"})
	check("自动检测已提示版本不重复弹", not m.update_pending
		and m.update_status == "newer")
	m.update_manual = true
	m._handle_update_data({"version": "V9.9.9", "notes": "x", "url": "u"})
	check("手动检查发现新版弹窗", m.update_pending
		and m.update_status == "newer" and m.update_tag == "V9.9.9")
	m.update_pending = false
	m._handle_update_data({"version": m.APP_VERSION, "notes": "", "url": ""})
	check("手动检查已是最新显示结果", m.update_status == "latest"
		and not m.update_pending)
	# 全部数据源失败：重试 3 次后显示失败
	m.update_attempt = 0
	m.update_status = "checking"
	for i in 3:
		m._update_round_failed()
		check("更新失败安排重试" + str(i + 1), m.update_retry_wait > 0.0
			and m.update_status == "checking")
		m.update_retry_wait = -1.0
	m._update_round_failed()
	check("更新重试用完显示失败", m.update_status == "failed"
		and m.update_retry_wait < 0.0)
	m.update_status = ""
	m.update_tag = ""
	m.update_seen_tag = ""

	m._start_game("quick")
	m._finish_deal()
	m.finished = [0, 2, 1, 3]
	m._settle()
	check("结算进入延迟展示", m.phase == "settling" and m.settlement_title != "")
	m._process(0.7)
	check("结算页显示", m.phase == "settlement")
	m._activate("play_again")
	check("快速开始再来一局重开", m.phase == "dealing" and m.mode == "quick")

	m._start_game("full")
	m.last_finish = [0, 1, 2, 3]
	m.team_level_idx = [3, 0]
	m.round_level = 5
	m._start_round(false)
	m._finish_deal()
	var total_cards := 0
	for h in m.hands:
		total_cards += h.size()
	check("进贡后总牌数108且有播报", total_cards == 108 and m.tribute_note != "")
	if m.phase == "tribute":
		m._process(1.7)
	check("进贡阶段后进入出牌", m.phase in ["my", "ai"])

	m._activate("home")
	check("回首页", m.state == "home")

	# 方向状态机模拟（重力为 Godot iOS 界面调整后坐标，见 _orient_posture）
	m.orient_state = "locked"
	m.orient_intent_t = 0.0
	for i in 60:
		m._orient_tick(0.05, Vector3(-9.8, 0, 0)) # 界面岛左+竖屏姿态
	check("竖屏启动不解锁不翻右", m.orient_state == "locked")
	for i in 60:
		m._orient_tick(0.05, Vector3(0, 9.8, 0)) # 转到左横屏姿态
	check("转左后保持锁左", m.orient_state == "locked")
	for i in 4:
		m._orient_tick(0.05, Vector3(0, -9.8, 0)) # 右姿态仅0.2s
	check("短暂右姿态不解锁", m.orient_state == "locked")
	for i in 8:
		m._orient_tick(0.05, Vector3(0, -9.8, 0)) # 持续右姿态主动翻右
	check("持续右姿态解锁一次", m.orient_state == "unlocked")
	check("解锁后0.6秒静默期", m.orient_unlock_quiet_t > 0.3)
	for i in 60:
		m._orient_tick(0.05, Vector3(0, 9.8, 0)) # 界面已翻岛右，右姿态g.y转正
	check("解锁后保持自由态", m.orient_state == "unlocked")
	for i in 60:
		m._orient_tick(0.05, Vector3(9.8, 0, 0)) # 界面岛右+竖屏姿态
	check("解锁后竖屏不误翻", m.orient_state == "unlocked")
	for i in 8:
		m._orient_tick(0.05, Vector3(0, -9.8, 0)) # 界面岛右+左姿态
	check("翻回左不重锁不双翻", m.orient_state == "unlocked")
	for cycle in 3:
		for i in 20:
			m._orient_tick(0.05, Vector3(0, 9.8, 0))
		for i in 20:
			m._orient_tick(0.05, Vector3(0, -9.8, 0))
	check("反复左右翻永不重锁", m.orient_state == "unlocked")
	check("姿态判定符号", m._orient_posture(Vector3(-9.8, 0, 0), true) == "portrait"
		and m._orient_posture(Vector3(0, -9.8, 0), true) == "right"
		and m._orient_posture(Vector3(0, 9.8, 0), true) == "left"
		and m._orient_posture(Vector3(0, -9.8, 0), false) == "left")

	print("SELFTEST_DONE total=", total, " fails=", fails)
	quit(1 if fails > 0 else 0)
