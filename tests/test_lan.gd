extends SceneTree
## 局域网协议单测 + 回环自测：
## godot --headless --path project --script tests/test_lan.gd
const Lan := preload("res://scripts/lan.gd")
var fails := 0
var total := 0


func check(name: String, cond: bool) -> void:
	total += 1
	print(("PASS " if cond else "FAIL ") + name)
	if not cond:
		fails += 1


func _init() -> void:
	call_deferred("run")


func run() -> void:
	# 协议往返：正式版消息样本形状
	var samples := [
		{"type": "join", "nickname": "小明", "token": "abc-123",
			"proto": 1, "client": "godot", "avatar": "AvatarMale3"},
		{"type": "welcome", "seat": 2, "proto": 1},
		{"type": "ready", "ready": true},
		{"type": "play", "cardIds": [0, 13, 52, 104, 107]},
		{"type": "pass"},
		{"type": "trustee", "on": false},
		{"type": "lobby", "mode": "quick", "started": false, "seats": [
			{"seat": 0, "nickname": "房主", "avatar": "AvatarSelf",
				"human": true, "ready": true, "online": true},
			{"seat": 1, "nickname": "大壮", "avatar": "AvatarMale1",
				"human": false, "ready": true, "online": true,
				"kind": "ai"}]},
		{"type": "error", "error": "管不住上家的对子"},
		{"type": "hostClosed"},
		{"type": "ping"},
		{"type": "snapshot", "snapshot": {
			"phase": "playing", "mode": "full", "yourSeat": 3,
			"handIds": [1, 2, 3], "partnerHandIds": [],
			"counts": [27, 26, 27, 25],
			"names": ["甲", "乙", "丙", "丁"],
			"avatars": ["AvatarSelf", "AvatarMale1",
				"AvatarMale2", "AvatarFemale1"],
			"humanSeats": [0, 3], "trusteeSeats": [],
			"onlineSeats": [0, 3], "currentSeat": 3,
			"firstMarkSeat": 1, "aiThinkingSeat": -1,
			"lastPlaySeat": 2, "lastPlayIds": [40],
			"tablePlays": [{"seat": 2, "cardIds": [40]},
				{"seat": 3, "cardIds": []}],
			"finished": [], "roundLevel": 5, "teamLevelIdx": [3, 1],
			"countdown": 12, "message": "乙 出了 单张（1 张）",
			"tributeNote": "", "bubble": {"2": "大你，凯"},
			"matchOver": false,
			"event": {"seq": 7, "kind": "play", "seat": 2,
				"cardIds": [40], "bubble": "凯"},
			"voices": [{"seq": 3, "seat": 2, "key": "sK"}],
			"dealSeq": 2}},
	]
	for i in samples.size():
		var bytes := Lan.encode_msg(samples[i])
		check("往返样本%d行尾换行" % i, bytes[bytes.size() - 1] == 10)
		var back := Lan.decode_line(bytes.slice(0, bytes.size() - 1))
		check("往返样本%d内容一致" % i, back == samples[i])
	# 数字归一：float 整数 -> int，非整数保留
	var norm: Dictionary = Lan.normalize({"a": 5.0, "b": [1.0, 2.5],
		"c": {"d": 3.0}})
	check("数字归一int", typeof(norm["a"]) == TYPE_INT
		and typeof(norm["b"][0]) == TYPE_INT
		and typeof(norm["b"][1]) == TYPE_FLOAT
		and typeof(norm["c"]["d"]) == TYPE_INT)
	check("坏行跳过", Lan.decode_line("not json".to_utf8_buffer()).is_empty()
		and Lan.decode_line("[1,2]".to_utf8_buffer()).is_empty())
	check("本机IP候选为数组", Lan.local_ipv4_candidates() is Array)
	check("头像池校验", Lan._guest_avatar(1, "AvatarMale3") == "AvatarMale3"
		and Lan._guest_avatar(3, "AvatarMale3") == "AvatarFemale1"
		and Lan._guest_avatar(2, "") == "AvatarMale2")

	# 座位状态：广播补齐空座、正式版全发按 ai 识别
	var norm_seats: Array = Lan._normalize_wire_seats([
		{"seat": 0, "nickname": "房主", "avatar": "AvatarSelf",
			"human": true, "ready": true, "online": true},
		{"seat": 2, "nickname": "AI 补位", "avatar": "",
			"human": false, "ready": true, "online": true}])
	check("广播缺席补空座", norm_seats.size() == 4
		and norm_seats[1]["kind"] == "empty"
		and norm_seats[3]["kind"] == "empty")
	check("正式版AI座识别", norm_seats[0]["kind"] == "human"
		and norm_seats[2]["kind"] == "ai")

	# 房主手动添加/移除 AI：默认空座、满座才能开始
	var host = Lan.new()
	root.add_child(host)
	host.nickname = "座位测试"
	check("建房成功", host.create_room())
	check("建房默认3空座", host.empty_count() == 3
		and host.seat_kind(1) == "empty" and not host.can_start())
	check("添加AI", host.host_add_ai(1) and host.seat_kind(1) == "ai"
		and str(host.seats[1]["nickname"]) != ""
		and str(host.seats[1]["avatar"]) != "")
	check("AI座不能重复添加", not host.host_add_ai(1))
	check("房主座不能添加AI", not host.host_add_ai(0))
	check("移除AI回空座", host.host_remove_ai(1)
		and host.seat_kind(1) == "empty")
	host.host_add_ai(1)
	host.host_add_ai(2)
	check("未满不能开始", not host.can_start() and host.empty_count() == 1)
	host.host_add_ai(3)
	check("满座可开始", host.can_start() and host.occupied_count() == 4)
	host.end_room_as_host()
	host.queue_free()

	# 回环自测：真 TCP 建房 + 3 虚拟客户端占满座位打完快速开始
	var scene: PackedScene = load("res://main.tscn")
	var m = scene.instantiate()
	root.add_child(m)
	await process_frame
	await process_frame
	m.launch_done = true
	m.rng.seed = 20261213
	m.lan.nickname = "自测房主"
	m.lan.run_self_test()
	var waited := 0.0
	while m.lan.selftest_running and waited < 120.0:
		await create_timer(0.25).timeout
		waited += 0.25
	for line in m.lan.selftest_lines:
		print("SELFTEST ", line)
	check("联机自测打完一局", not m.lan.selftest_running
		and str(m.lan.selftest_lines.back()).begins_with("✅"))
	check("自测后回大厅待机", m.lan.state == "idle"
		and m.net_role == "none" and not m.net_selftest_fast)
	print("LANTEST_DONE total=%d fails=%d" % [total, fails])
	quit(1 if fails > 0 else 0)
