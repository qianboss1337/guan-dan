class_name GuandanLan
extends Node
## 局域网联机一期：与正式版同协议（TCP + 每行一个 JSON）。
## 房主权威、客人发意图、按收件人快照、5 秒心跳 20 秒判死、
## token 重连。一期手动输 IP:端口加入，自动发现不做。
## 本类只管传输与房间状态，游戏逻辑通过 game 回调进 main.gd：
##   game._net_host_start(mode, human_names, human_avatars, selftest)
##   game._net_remote_play(seat, card_ids) -> String 错误文案（""=成功）
##   game._net_remote_pass(seat) -> String
##   game._net_set_trustee(seat, on)
##   game._net_seat_disconnected(seat) / _net_seat_reconnected(seat)
##   game._net_make_snapshot(seat, online_seats) -> Dictionary
##   game._net_apply_snapshot(snap)
##   game._net_room_ended(text)   # 客人侧房间结束回首页
##   game._net_lobby_changed()    # 大厅状态变化，刷新 UI

const Guandan := preload("res://scripts/engine.gd")
const LanSelf := preload("res://scripts/lan.gd")
const BASE_PORT := 39127
const HEARTBEAT_SEC := 5.0
const DEAD_SEC := 20.0
const MAX_LINE_BYTES := 1024 * 1024
const GUIDANCE := "没有本地网络权限：请打开 设置 → 隐私与安全性 → 本地网络 → 打开「一起来掼蛋」，再回来重试。确认与朋友连同一 WiFi（访客网络/AP 隔离会导致连不上）。"


class Conn:
	var peer: StreamPeerTCP
	var buffer := PackedByteArray()
	var seat := -1
	var last_seen_msec := 0
	var closed := false
	var join_sent := false

	func _init(p: StreamPeerTCP) -> void:
		peer = p
		last_seen_msec = Time.get_ticks_msec()
		peer.set_no_delay(true)

	func send_msg(msg: Dictionary) -> void:
		if closed or peer == null:
			return
		peer.put_data(LanSelf.encode_msg(msg))

	## 轮询收包，返回本帧收到的消息数组；连接断开置 closed。
	func poll_msgs() -> Array:
		var out: Array = []
		if closed or peer == null:
			return out
		peer.poll()
		var status := peer.get_status()
		if status == StreamPeerTCP.STATUS_ERROR \
				or status == StreamPeerTCP.STATUS_NONE:
			closed = true
			return out
		if status != StreamPeerTCP.STATUS_CONNECTED:
			return out
		var avail := peer.get_available_bytes()
		if avail > 0:
			var res := peer.get_data(avail)
			if int(res[0]) == OK:
				buffer.append_array(res[1])
				last_seen_msec = Time.get_ticks_msec()
		if buffer.size() > LanSelf.MAX_LINE_BYTES:
			buffer.clear()
		while true:
			var nl := buffer.find(10) # \n
			if nl < 0:
				break
			var line := buffer.slice(0, nl)
			buffer = buffer.slice(nl + 1)
			if line.is_empty():
				continue
			var msg := LanSelf.decode_line(line)
			if not msg.is_empty():
				out.append(msg)
		return out

	func is_connected_peer() -> bool:
		if closed or peer == null:
			return false
		peer.poll()
		return peer.get_status() == StreamPeerTCP.STATUS_CONNECTED

	func close() -> void:
		closed = true
		if peer != null:
			peer.disconnect_from_host()
			peer = null


# ---------- 协议编解码（静态，供单测） ----------

static func encode_msg(msg: Dictionary) -> PackedByteArray:
	return (JSON.stringify(msg) + "\n").to_utf8_buffer()


static func decode_line(line: PackedByteArray) -> Dictionary:
	var text := line.get_string_from_utf8().strip_edges()
	if text.is_empty():
		return {}
	var parsed: Variant = JSON.parse_string(text)
	if typeof(parsed) != TYPE_DICTIONARY:
		return {}
	return normalize(parsed)


## JSON 数字全是 float，整数值递归归一为 int，避免座位/牌 id 对不上。
static func normalize(v: Variant) -> Variant:
	match typeof(v):
		TYPE_FLOAT:
			var f := float(v)
			return int(f) if f == floorf(f) and absf(f) < 9007199254740992.0 else f
		TYPE_ARRAY:
			var out: Array = []
			for item in v:
				out.append(normalize(item))
			return out
		TYPE_DICTIONARY:
			var out := {}
			for k in v:
				out[k] = normalize(v[k])
			return out
		_:
			return v


static func local_ipv4_candidates() -> Array:
	var out: Array = []
	for addr in IP.get_local_addresses():
		var a := str(addr)
		if a.contains(":") or a.begins_with("127.") \
				or a.begins_with("169.254.") or a == "0.0.0.0":
			continue
		var parts := a.split(".")
		if parts.size() != 4:
			continue
		var score := 3
		if a.begins_with("192.168."):
			score = 0
		elif a.begins_with("10."):
			score = 1
		elif a.begins_with("172."):
			var second := int(parts[1])
			score = 2 if second >= 16 and second <= 31 else 3
		out.append([score, a])
	out.sort_custom(func(x, y): return int(x[0]) < int(y[0]))
	var res: Array = []
	for item in out:
		if not res.has(item[1]):
			res.append(item[1])
	return res


# ---------- 房间状态 ----------

var game: Node = null
var state := "idle" # idle / hosting / connecting / guest
var nickname := ""
var mode := "full" # 联机固定完整对局（升级打 A），无模式切换；协议照发此值兼容正式版
var my_seat := -1
var my_ready := false
var in_game := false
var status_text := ""
var error_text := ""
var host_address := ""
var host_candidates: Array = []
var seats: Array = [] # NetSeatInfo 字典数组（主机坐标）
var selftest_running := false
var _selftest_temp_nick := false
var selftest_lines: Array = []

var _token := ""
var _server: TCPServer = null
var _port := 0
var _host_conns: Dictionary = {} # seat -> Conn
var _pending: Array = [] # 未 join 的 Conn
var _seat_tokens: Dictionary = {}
var _seat_names: Dictionary = {}
var _seat_avatars: Dictionary = {}
var _seat_ready: Dictionary = {}
var _seat_ai: Dictionary = {} # seat -> {nickname, avatar}，房主手动添加的 AI
var _guest_conn: Conn = null
var _guest_host := ""
var _guest_port := 0
var _reconnect_tries := 0
var _reconnect_at_msec := 0
var _heartbeat_at_msec := 0
var _selftest: Dictionary = {}


func setup(parent: Node, game_node: Node) -> void:
	game = game_node
	if get_parent() == null and parent != null:
		parent.add_child(self)
	_load_identity()
	_refresh_seats_preview()
	set_process(true)


func is_host() -> bool:
	return state == "hosting"


func is_guest() -> bool:
	return state == "guest" or state == "connecting"


func _load_identity() -> void:
	var cfg := ConfigFile.new()
	if cfg.load("user://lan.cfg") == OK:
		nickname = str(cfg.get_value("lan", "nickname", ""))
	if nickname == "自测房主":
		nickname = "" # 旧版自测临时昵称误落盘，清理掉
		_save_identity()
		_token = str(cfg.get_value("lan", "token", ""))
	if _token.is_empty():
		_token = _make_uuid()
		_save_identity()


func _save_identity() -> void:
	var cfg := ConfigFile.new()
	cfg.set_value("lan", "nickname", nickname)
	cfg.set_value("lan", "token", _token)
	cfg.save("user://lan.cfg")


static func _make_uuid() -> String:
	var rng := RandomNumberGenerator.new()
	rng.randomize()
	var hex := ""
	for i in 32:
		hex += "0123456789abcdef"[rng.randi_range(0, 15)]
	return "%s-%s-4%s-%s%s-%s" % [hex.substr(0, 8), hex.substr(8, 4),
		hex.substr(13, 3), "89ab"[rng.randi_range(0, 3)],
		hex.substr(17, 3), hex.substr(20, 12)]


func _refresh_seats_preview() -> void:
	if state != "idle":
		return
	seats = []
	for seat in 4:
		# 未建房四座全空，不预填自己（曾显示「自测房主 已准备 房主」误导）
		seats.append({"seat": seat, "nickname": "", "avatar": "",
			"human": false, "ready": false, "online": false,
			"kind": "empty"})


func _lobby_changed() -> void:
	if game != null and game.has_method("_net_lobby_changed"):
		game._net_lobby_changed()


# ---------- 建房（房主） ----------

func create_room() -> bool:
	if state != "idle":
		return false
	mode = "full" # 联机固定完整对局
	error_text = ""
	var name := nickname.strip_edges()
	if name.is_empty():
		error_text = "先填个昵称"
		_lobby_changed()
		return false
	nickname = name
	_save_identity()
	_server = TCPServer.new()
	_port = 0
	for p in range(BASE_PORT, BASE_PORT + 50):
		if _server.listen(p) == OK:
			_port = p
			break
	if _port == 0:
		error_text = "建房失败。" + GUIDANCE
		_server = null
		_lobby_changed()
		return false
	state = "hosting"
	my_seat = 0
	in_game = false
	_seat_tokens = {0: _token}
	_seat_names = {0: name}
	_seat_avatars = {0: "AvatarSelf"}
	_seat_ready = {0: true}
	_seat_ai = {}
	_host_conns = {}
	_pending = []
	host_candidates = []
	for ip in local_ipv4_candidates():
		host_candidates.append("%s:%d" % [ip, _port])
	host_address = host_candidates[0] if not host_candidates.is_empty() \
		else "本机IP:%d" % _port
	status_text = "房间已创建：还差 3 个座位，等朋友加入或点「添加 AI」"
	_heartbeat_at_msec = Time.get_ticks_msec() + int(HEARTBEAT_SEC * 1000)
	_publish_lobby()
	return true


func seat_kind(seat: int) -> String:
	# 本地座位状态：human / ai / empty（客人侧以广播 seats 为准）
	if is_host():
		if _seat_names.has(seat):
			return "human"
		if _seat_ai.has(seat):
			return "ai"
		return "empty"
	for info in seats:
		if int(info.get("seat", -1)) == seat:
			return str(info.get("kind",
				"human" if bool(info.get("human", false)) else "ai"))
	return "empty"


func occupied_count() -> int:
	var n := 0
	for seat in 4:
		if seat_kind(seat) != "empty":
			n += 1
	return n


func empty_count() -> int:
	return 4 - occupied_count()


func can_start() -> bool:
	return is_host() and not in_game and empty_count() == 0


func host_add_ai(seat: int) -> bool:
	if not is_host() or in_game or seat < 1 or seat > 3 \
			or seat_kind(seat) != "empty":
		return false
	_seat_ai[seat] = {"nickname": _pick_ai_name(seat),
		"avatar": _pick_ai_avatar(seat)}
	error_text = ""
	_publish_lobby()
	return true


func host_remove_ai(seat: int) -> bool:
	if not is_host() or in_game or not _seat_ai.has(seat):
		return false
	_seat_ai.erase(seat)
	error_text = ""
	_publish_lobby()
	return true


func _pick_ai_name(seat: int) -> String:
	# 与 main.gd NAME_POOLS 同池（座位1/2男名、座位3女名），避开已用名
	var pools := {
		1: ["大壮", "铁牛", "老根", "大山", "石头", "虎子", "刚子",
			"大强", "雷子", "山哥", "老黑", "铁山", "洪亮", "大海"],
		2: ["阿哲", "子轩", "明轩", "浩宇", "文博", "俊熙", "晨阳",
			"嘉言", "书航", "润泽", "天宇", "子睿", "景明", "怀远"],
		3: ["小花", "小雪", "朵朵", "小月", "晴晴", "小雨", "甜甜",
			"小琳", "梦琪", "晓彤", "欣怡", "婉儿", "小桃", "灵儿"],
	}
	var used: Array = []
	for s in _seat_names:
		used.append(str(_seat_names[s]))
	for s in _seat_ai:
		used.append(str((_seat_ai[s] as Dictionary).get("nickname", "")))
	var choices: Array = (pools[seat] as Array).filter(
		func(n): return not used.has(n))
	if choices.is_empty():
		choices = pools[seat]
	return str(choices[randi() % choices.size()])


func _pick_ai_avatar(seat: int) -> String:
	var pool := ["AvatarMale1", "AvatarMale2", "AvatarMale3", "AvatarMale4"] \
		if seat in [1, 2] else \
		["AvatarFemale1", "AvatarFemale2", "AvatarFemale3", "AvatarFemale4"]
	var used: Array = []
	for s in _seat_avatars:
		used.append(str(_seat_avatars[s]))
	for s in _seat_ai:
		used.append(str((_seat_ai[s] as Dictionary).get("avatar", "")))
	var choices: Array = pool.filter(func(a): return not used.has(a))
	if choices.is_empty():
		choices = pool
	return str(choices[randi() % choices.size()])


func host_start_game(selftest := false) -> bool:
	if not is_host() or in_game or game == null:
		return false
	if empty_count() > 0:
		error_text = "还差 %d 个座位：等朋友加入，或点空座位旁的「添加 AI」" \
			% empty_count()
		_publish_lobby()
		return false
	error_text = ""
	in_game = true
	_publish_lobby()
	var names: Dictionary = {}
	var avatars: Dictionary = {}
	for seat in _seat_names:
		names[int(seat)] = _seat_names[seat]
	for seat in _seat_avatars:
		avatars[int(seat)] = _seat_avatars[seat]
	var ai_names: Dictionary = {}
	var ai_avatars: Dictionary = {}
	for seat in _seat_ai:
		ai_names[int(seat)] = (_seat_ai[seat] as Dictionary).get("nickname", "")
		ai_avatars[int(seat)] = (_seat_ai[seat] as Dictionary).get("avatar", "")
	game._net_host_start(mode, names, avatars, selftest, ai_names, ai_avatars)
	return true


func broadcast_snapshot() -> void:
	if not is_host() or not in_game or game == null:
		return
	for seat in _host_conns:
		_send_snapshot_to(int(seat))


func _send_snapshot_to(seat: int) -> void:
	if game == null or not _host_conns.has(seat):
		return
	var snap: Dictionary = game._net_make_snapshot(seat, _online_seats())
	(_host_conns[seat] as Conn).send_msg({"type": "snapshot", "snapshot": snap})


func _online_seats() -> Array:
	var out := [0]
	for seat in range(1, 4):
		if _host_conns.has(seat):
			out.append(seat)
	return out


func end_room_as_host() -> void:
	if not is_host():
		return
	for seat in _host_conns:
		(_host_conns[seat] as Conn).send_msg({"type": "hostClosed"})
	_teardown_host()


func _teardown_host() -> void:
	if _server != null:
		_server.stop()
		_server = null
	for seat in _host_conns:
		(_host_conns[seat] as Conn).close()
	for c in _pending:
		(c as Conn).close()
	_host_conns = {}
	_pending = []
	_seat_tokens = {}
	_seat_names = {}
	_seat_avatars = {}
	_seat_ready = {}
	_seat_ai = {}
	state = "idle"
	my_seat = -1
	in_game = false
	host_address = ""
	host_candidates = []
	_refresh_seats_preview()
	_lobby_changed()


func _publish_lobby() -> void:
	if not is_host():
		return
	# 本地 seats 恒 4 张卡（空座也显示）；广播只发已占座位，
	# 空座位不发假玩家。AI 座位按正式版字段发（human=false），
	# 另加 kind 供新版客人区分，正式版 Codable 忽略未知字段。
	seats = []
	var wire: Array = []
	for seat in 4:
		var info: Dictionary
		if _seat_names.has(seat):
			info = {"seat": seat, "nickname": _seat_names[seat],
				"avatar": str(_seat_avatars.get(seat, "")),
				"human": true, "ready": bool(_seat_ready.get(seat, false)),
				"online": seat == 0 or _host_conns.has(seat),
				"kind": "human"}
		elif _seat_ai.has(seat):
			var ai: Dictionary = _seat_ai[seat]
			info = {"seat": seat, "nickname": str(ai.get("nickname", "AI")),
				"avatar": str(ai.get("avatar", "")),
				"human": false, "ready": true, "online": true,
				"kind": "ai"}
		else:
			info = {"seat": seat, "nickname": "", "avatar": "",
				"human": false, "ready": false, "online": false,
				"kind": "empty"}
		seats.append(info)
		if info["kind"] != "empty":
			wire.append(info)
	if not in_game:
		status_text = "座位已满，房主可以开始游戏" if empty_count() == 0 \
			else "还差 %d 个座位：等朋友加入，或点空座位旁的「添加 AI」" \
				% empty_count()
	var msg := {"type": "lobby", "seats": wire, "mode": mode,
		"started": in_game}
	for seat in _host_conns:
		(_host_conns[seat] as Conn).send_msg(msg)
	_lobby_changed()


func _host_handle(c: Conn, msg: Dictionary) -> void:
	match str(msg.get("type", "")):
		"join":
			_host_join(c, msg)
		"ready":
			if c.seat >= 0:
				_seat_ready[c.seat] = bool(msg.get("ready", false))
				_publish_lobby()
		"play":
			if c.seat >= 0 and game != null:
				var err := str(game._net_remote_play(c.seat,
					msg.get("cardIds", [])))
				if err != "":
					c.send_msg({"type": "error", "error": err})
		"pass":
			if c.seat >= 0 and game != null:
				var err := str(game._net_remote_pass(c.seat))
				if err != "":
					c.send_msg({"type": "error", "error": err})
		"trustee":
			if c.seat >= 0 and game != null:
				game._net_set_trustee(c.seat, bool(msg.get("on", false)))
		"leave":
			_host_conn_closed(c)
			c.close()
		"ping":
			c.send_msg({"type": "pong"})


func _host_join(c: Conn, msg: Dictionary) -> void:
	var name := str(msg.get("nickname", "玩家")).strip_edges()
	var token := str(msg.get("token", ""))
	if token.is_empty():
		token = _make_uuid()
	# 重连：token 对上已分配座位则接回
	for seat in _seat_tokens:
		if int(seat) != 0 and str(_seat_tokens[seat]) == token:
			var s := int(seat)
			if _host_conns.has(s):
				(_host_conns[s] as Conn).close()
			_host_conns[s] = c
			c.seat = s
			_pending.erase(c)
			if not name.is_empty():
				_seat_names[s] = name
			c.send_msg({"type": "welcome", "seat": s, "proto": 1})
			_publish_lobby()
			if in_game and game != null:
				game._net_seat_reconnected(s)
				_send_snapshot_to(s)
			return
	if in_game:
		c.send_msg({"type": "error", "error": "对局已开始，无法加入"})
		c.close()
		return
	var seat := -1
	for s in range(1, 4):
		if seat_kind(s) == "empty":
			seat = s
			break
	if seat < 0:
		c.send_msg({"type": "error",
			"error": "座位已满，请房主移除一个 AI 后再加入"})
		c.close()
		return
	_seat_tokens[seat] = token
	_seat_names[seat] = name if not name.is_empty() else "玩家%d" % seat
	_seat_avatars[seat] = _guest_avatar(seat, str(msg.get("avatar", "")))
	_seat_ready[seat] = false
	_host_conns[seat] = c
	c.seat = seat
	_pending.erase(c)
	c.send_msg({"type": "welcome", "seat": seat, "proto": 1})
	_publish_lobby()


static func _guest_avatar(seat: int, requested: String) -> String:
	# 客人头像按座位性别池：1/2 男、3 女。Godot 客人可自报池内头像，
	# 正式版客人不报，按座位固定分配（与语音性别对应）。
	var pool := ["AvatarMale1", "AvatarMale2", "AvatarMale3", "AvatarMale4"] \
		if seat in [1, 2] else \
		["AvatarFemale1", "AvatarFemale2", "AvatarFemale3", "AvatarFemale4"]
	if requested in pool:
		return requested
	return pool[0] if seat != 2 else pool[1]


func _host_conn_closed(c: Conn) -> void:
	_pending.erase(c)
	if c.seat < 0 or not _host_conns.has(c.seat) \
			or _host_conns[c.seat] != c:
		return
	var seat := c.seat
	_host_conns.erase(seat)
	if in_game:
		if game != null:
			game._net_seat_disconnected(seat)
	else:
		_seat_tokens.erase(seat)
		_seat_names.erase(seat)
		_seat_avatars.erase(seat)
		_seat_ready.erase(seat)
	_publish_lobby()


# ---------- 加入房间（客人） ----------

func join_manual(text: String) -> bool:
	var parts := text.strip_edges().split(":")
	if parts.size() != 2 or not parts[1].is_valid_int():
		error_text = "格式不对，填主机显示的 IP:端口，如 192.168.1.5:%d" % BASE_PORT
		_lobby_changed()
		return false
	return join_host_port(parts[0].strip_edges(), int(parts[1]))


func join_host_port(host: String, port: int) -> bool:
	var name := nickname.strip_edges()
	if name.is_empty():
		error_text = "先填个昵称"
		_lobby_changed()
		return false
	if host.is_empty() or port <= 0 or port > 65535:
		error_text = "格式不对，填主机显示的 IP:端口，如 192.168.1.5:%d" % BASE_PORT
		_lobby_changed()
		return false
	nickname = name
	_save_identity()
	_guest_host = host
	_guest_port = port
	_reconnect_tries = 0
	_connect_guest()
	return true


func _connect_guest() -> void:
	error_text = ""
	status_text = "正在连接房间…"
	if _guest_conn != null:
		_guest_conn.close()
	var peer := StreamPeerTCP.new()
	var err := peer.connect_to_host(_guest_host, _guest_port)
	_guest_conn = Conn.new(peer)
	if err != OK:
		_guest_conn.closed = true
	state = "connecting" if my_seat < 0 else "guest"
	_heartbeat_at_msec = Time.get_ticks_msec() + int(HEARTBEAT_SEC * 1000)
	_lobby_changed()


func toggle_ready() -> void:
	if state != "guest" or _guest_conn == null:
		return
	my_ready = not my_ready
	_guest_conn.send_msg({"type": "ready", "ready": my_ready})


func guest_send_play(card_ids: Array) -> void:
	if _guest_conn != null:
		_guest_conn.send_msg({"type": "play", "cardIds": card_ids})


func guest_send_pass() -> void:
	if _guest_conn != null:
		_guest_conn.send_msg({"type": "pass"})


func guest_send_trustee(on: bool) -> void:
	if _guest_conn != null:
		_guest_conn.send_msg({"type": "trustee", "on": on})


func leave_room() -> void:
	if selftest_running:
		_cancel_selftest()
	if is_host():
		end_room_as_host()
		status_text = "房间已解散"
		_lobby_changed()
	elif state in ["guest", "connecting"]:
		if _guest_conn != null:
			_guest_conn.send_msg({"type": "leave"})
		_guest_room_ended("已离开房间")


func _guest_handle(msg: Dictionary) -> void:
	match str(msg.get("type", "")):
		"welcome":
			my_seat = int(msg.get("seat", -1))
			state = "guest"
			_reconnect_tries = 0
			status_text = "已重连回对局" if in_game else "已加入房间，点准备等房主开始"
			_lobby_changed()
		"lobby":
			if msg.has("seats"):
				seats = _normalize_wire_seats(msg["seats"])
			if msg.has("mode"):
				mode = str(msg["mode"])
			if bool(msg.get("started", false)) and not in_game:
				in_game = true
			for s in seats:
				if int(s.get("seat", -1)) == my_seat:
					my_ready = bool(s.get("ready", false))
			_lobby_changed()
		"snapshot":
			if msg.has("snapshot") and game != null:
				if not in_game:
					in_game = true
				game._net_apply_snapshot(msg["snapshot"])
		"error":
			error_text = str(msg.get("error", "操作被拒绝"))
			if game != null:
				game.broadcast = error_text
			if state == "connecting":
				status_text = ""
				if _guest_conn != null:
					_guest_conn.close()
					_guest_conn = null
				state = "idle"
				my_seat = -1
				_refresh_seats_preview()
			_lobby_changed()
		"hostClosed":
			_guest_room_ended("房主已结束房间")
		"ping":
			if _guest_conn != null:
				_guest_conn.send_msg({"type": "pong"})


static func _normalize_wire_seats(wire: Array) -> Array:
	# 广播只含已占座位；客人侧补齐 4 张卡，缺席即空座位。
	# 正式版房主 4 座全发（AI 补位 human=false），按 ai 识别。
	var by_seat: Dictionary = {}
	for info in wire:
		if info is Dictionary:
			by_seat[int(info.get("seat", -1))] = info
	var out: Array = []
	for seat in 4:
		if by_seat.has(seat):
			var info: Dictionary = (by_seat[seat] as Dictionary).duplicate()
			if not info.has("kind"):
				info["kind"] = "human" if bool(info.get("human", false)) \
					else "ai"
			out.append(info)
		else:
			out.append({"seat": seat, "nickname": "", "avatar": "",
				"human": false, "ready": false, "online": false,
				"kind": "empty"})
	return out


func _guest_disconnected() -> void:
	_guest_conn = null
	if in_game and state == "guest":
		_reconnect_tries += 1
		if _reconnect_tries <= 6:
			if game != null:
				game.broadcast = "与主机断开，正在重连（第 %d 次）…" % _reconnect_tries
			_reconnect_at_msec = Time.get_ticks_msec() + 2000
			return
		_guest_room_ended("主机已断开，对局结束")
	elif state == "guest":
		_guest_room_ended("与房间断开连接")
	else:
		state = "idle"
		my_seat = -1
		status_text = ""
		if error_text.is_empty():
			error_text = "连接失败，确认同一 WiFi 且房主已建房"
		_refresh_seats_preview()
		_lobby_changed()


func _guest_room_ended(text: String) -> void:
	if _guest_conn != null:
		_guest_conn.close()
		_guest_conn = null
	state = "idle"
	my_seat = -1
	my_ready = false
	in_game = false
	status_text = text
	_refresh_seats_preview()
	if game != null:
		game._net_room_ended(text)
	_lobby_changed()


# ---------- 轮询驱动 ----------

func _process(_delta: float) -> void:
	var now := Time.get_ticks_msec()
	if is_host() and _server != null:
		while _server.is_connection_available():
			var peer := _server.take_connection()
			if peer != null:
				_pending.append(Conn.new(peer))
		for c in _pending.duplicate():
			var conn := c as Conn
			for msg in conn.poll_msgs():
				_host_handle(conn, msg)
			if conn.closed:
				_pending.erase(conn)
			elif now - conn.last_seen_msec > int(DEAD_SEC * 1000):
				conn.close()
				_pending.erase(conn)
		for seat in _host_conns.keys().duplicate():
			var conn := _host_conns[seat] as Conn
			for msg in conn.poll_msgs():
				_host_handle(conn, msg)
			if conn.closed:
				_host_conn_closed(conn)
	if _guest_conn != null:
		var conn := _guest_conn
		if not conn.join_sent and conn.is_connected_peer():
			conn.join_sent = true
			conn.send_msg({"type": "join", "nickname": nickname,
				"token": _token, "proto": 1, "client": "godot",
				"avatar": _my_avatar_request()})
		for msg in conn.poll_msgs():
			_guest_handle(msg)
		if _guest_conn == conn and conn.closed:
			_guest_disconnected()
	elif _reconnect_at_msec > 0 and now >= _reconnect_at_msec:
		_reconnect_at_msec = 0
		if state == "guest":
			_connect_guest()
	# 心跳：每 5 秒 ping，20 秒无消息判死
	if state != "idle" and now >= _heartbeat_at_msec:
		_heartbeat_at_msec = now + int(HEARTBEAT_SEC * 1000)
		if is_host():
			for seat in _host_conns.keys().duplicate():
				var conn := _host_conns[seat] as Conn
				conn.send_msg({"type": "ping"})
				if now - conn.last_seen_msec > int(DEAD_SEC * 1000):
					conn.close()
					_host_conn_closed(conn)
		elif state == "guest" and _guest_conn != null:
			_guest_conn.send_msg({"type": "ping"})
			if now - _guest_conn.last_seen_msec > int(DEAD_SEC * 1000):
				_guest_conn.close()
				_guest_disconnected()
	if selftest_running:
		_selftest_poll(now)


func _my_avatar_request() -> String:
	# Godot 客人自报头像：座位未分配前按昵称哈希在男/女池各选一，
	# 房主按实际座位性别池校验，不合池则用座位默认头像。
	var h := absi(nickname.hash())
	return "AvatarMale%d" % (h % 4 + 1) if h % 2 == 0 \
		else "AvatarFemale%d" % (h % 4 + 1)


# ---------- 联机自测：3 虚拟客户端回环打一局 ----------

func run_self_test() -> void:
	if selftest_running:
		return
	if state != "idle":
		error_text = "先离开当前房间再自测"
		_lobby_changed()
		return
	if nickname.strip_edges().is_empty():
		nickname = "自测房主"
		_selftest_temp_nick = true # 自测临时昵称不落盘，结束恢复为空
	selftest_running = true
	selftest_lines = ["开始自测：本机建房 + 3 个虚拟客户端回环加入…"]
	mode = "full"
	if not create_room():
		_selftest_finish(false, "建房失败")
		return
	_selftest = {"clients": [], "joined": {}, "hands_ok": {},
		"events": 0, "last_seq": 0, "settled": {}, "sync_checked": false,
		"sync_ok": false, "deadline": Time.get_ticks_msec() + 240000,
		"started": false}
	_selftest_log("✓ 本机建房成功，端口 %d" % _port)
	for i in range(1, 4):
		var peer := StreamPeerTCP.new()
		peer.connect_to_host("127.0.0.1", _port)
		var conn := Conn.new(peer)
		_selftest["clients"].append({"conn": conn, "index": i,
			"seat": -1, "acted_key": "", "act_at": 0, "pending": {}})


func _selftest_log(line: String) -> void:
	selftest_lines.append(line)
	_lobby_changed()


func _selftest_poll(now: int) -> void:
	if _selftest.is_empty():
		return
	if now > int(_selftest["deadline"]):
		_selftest_log("× 自测超时（240 秒未打完）")
		_selftest_finish(false, "超时")
		return
	for vc in _selftest["clients"]:
		var conn := vc["conn"] as Conn
		if not conn.join_sent and conn.is_connected_peer():
			conn.join_sent = true
			conn.send_msg({"type": "join",
				"nickname": "自测%d" % int(vc["index"]),
				"token": _make_uuid(), "proto": 1, "client": "selftest"})
		for msg in conn.poll_msgs():
			_selftest_handle(vc, msg)
		if not (vc["pending"] as Dictionary).is_empty() \
				and now >= int(vc["act_at"]):
			conn.send_msg(vc["pending"])
			vc["pending"] = {}


func _selftest_handle(vc: Dictionary, msg: Dictionary) -> void:
	var conn := vc["conn"] as Conn
	match str(msg.get("type", "")):
		"welcome":
			vc["seat"] = int(msg.get("seat", -1))
			_selftest["joined"][vc["seat"]] = true
			conn.send_msg({"type": "ready", "ready": true})
			if (_selftest["joined"] as Dictionary).size() == 3 \
					and not bool(_selftest["started"]):
				_selftest["started"] = true
				_selftest_log("✓ 3 个虚拟客户端加入成功（座位 %s）"
					% str((_selftest["joined"] as Dictionary).keys()))
				_selftest_log("✓ 全员准备，房主开局（完整对局，房主托管 AI 代打）")
				host_start_game(true)
				if game != null:
					game._net_selftest_host_trustee()
		"snapshot":
			_selftest_snapshot(vc, msg.get("snapshot", {}))
		"error":
			_selftest_log("× 虚拟客户端被拒：" + str(msg.get("error", "")))
		"ping":
			conn.send_msg({"type": "pong"})


func _selftest_snapshot(vc: Dictionary, snap: Dictionary) -> void:
	var my_seat := int(vc["seat"])
	var phase := str(snap.get("phase", ""))
	var hand_ids: Array = snap.get("handIds", [])
	if phase in ["dealing", "playing"] and hand_ids.size() == 27 \
			and not (_selftest["hands_ok"] as Dictionary).has(my_seat):
		_selftest["hands_ok"][my_seat] = true
		if (_selftest["hands_ok"] as Dictionary).size() == 3:
			_selftest_log("✓ 发牌同步：3 个客户端各收到自己 27 张手牌")
	var ev: Dictionary = snap.get("event", {})
	if not ev.is_empty() and int(ev.get("seq", 0)) > int(_selftest["last_seq"]):
		_selftest["last_seq"] = int(ev["seq"])
		_selftest["events"] = int(_selftest["events"]) + 1
		if int(_selftest["events"]) == 1:
			_selftest_log("✓ 出牌广播正常（首手事件已同步到客户端）")
	if not bool(_selftest["sync_checked"]) and phase == "playing" \
			and game != null:
		_selftest["sync_checked"] = true
		var host_counts: Array = []
		for h in game.hands:
			host_counts.append(h.size())
		_selftest["sync_ok"] = snap.get("counts", []) == host_counts
		_selftest_log("✓ 张数同步：客户端快照与主机一致 %s" % str(snap.get("counts", []))
			if bool(_selftest["sync_ok"])
			else "× 张数同步不一致：快照 %s" % str(snap.get("counts", [])))
	if phase == "settlement":
		_selftest["settled"][my_seat] = true
		if (_selftest["settled"] as Dictionary).size() == 3:
			_selftest_log("✓ 结算同步：3 个客户端都收到结算（共 %d 手出牌/不出事件）"
				% int(_selftest["events"]))
			var ok := (_selftest["hands_ok"] as Dictionary).size() == 3 \
				and bool(_selftest["sync_ok"]) \
				and int(_selftest["events"]) > 10
			_selftest_finish(ok, "" if ok else "部分检查未通过")
		return
	if phase != "playing" or int(snap.get("currentSeat", -1)) != my_seat:
		return
	var key := "%d-%d-%d-%s" % [int(ev.get("seq", 0)), hand_ids.size(),
		my_seat, phase]
	if key == str(vc["acted_key"]):
		return
	vc["acted_key"] = key
	var deck := Guandan.make_deck()
	var by_id: Dictionary = {}
	for c in deck:
		by_id[int(c["id"])] = c
	var hand: Array = []
	for id in hand_ids:
		if by_id.has(int(id)):
			hand.append(by_id[int(id)])
	var level := int(snap.get("roundLevel", 2))
	var prev: Variant = null
	var last_seat := int(snap.get("lastPlaySeat", -1))
	var last_ids: Array = snap.get("lastPlayIds", [])
	if last_seat >= 0 and last_seat != my_seat and not last_ids.is_empty():
		var last_cards: Array = []
		for id in last_ids:
			if by_id.has(int(id)):
				last_cards.append(by_id[int(id)])
		var info := Guandan.classify(last_cards, level)
		if bool(info.get("valid", false)):
			prev = info
	var counts: Array = snap.get("counts", [27, 27, 27, 27])
	var partner := (my_seat + 2) % 4
	var decision := Guandan.decide(hand, prev, level, {
		"partner_winning": last_seat == partner,
		"partner_remaining": int(counts[partner]),
		"opponent_min_remaining": mini(int(counts[(my_seat + 1) % 4]),
			int(counts[(my_seat + 3) % 4])),
	})
	var cards: Array = decision.get("cards", [])
	if cards.is_empty():
		vc["pending"] = {"type": "pass"}
	else:
		var ids: Array = []
		for c in cards:
			ids.append(int(c["id"]))
		vc["pending"] = {"type": "play", "cardIds": ids}
	vc["act_at"] = Time.get_ticks_msec() + 30


func _cancel_selftest() -> void:
	if not _selftest.is_empty():
		for vc in _selftest.get("clients", []):
			(vc["conn"] as Conn).close()
	_selftest = {}
	selftest_running = false
	if _selftest_temp_nick:
		_selftest_temp_nick = false
		nickname = ""
		_save_identity()
	if game != null:
		game.net_selftest_fast = false


func _selftest_finish(ok: bool, reason: String) -> void:
	if not selftest_running:
		return
	_selftest_log("✅ 联机自测通过：连接/加入/发牌/出牌同步/结算全流程正常"
		if ok else "❌ 联机自测未通过：" + reason)
	_cancel_selftest()
	mode = "full"
	if is_host():
		end_room_as_host()
	if game != null:
		game._net_selftest_done()
	_lobby_changed()
