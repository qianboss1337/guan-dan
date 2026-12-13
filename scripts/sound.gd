class_name GuandanSound
extends Node
## 「一起来掼蛋」声音系统移植，对照 iOS SoundManager.swift
## （合成参数逐项照搬）与安卓 Sound.kt（队列上限、震动）。
##
## 用法（main.gd 集成时）：
##   var sound := GuandanSound.new()
##   sound.setup(self)                 # 挂到主节点下并开始分帧预热音效
##   # 原生端 setup 后 BGM 自动播放；Web 端首次手势时 sound.start_bgm()
##   # 设置开关：sound.set_bgm(on) / sound.set_sfx(on) / sound.set_vib(on)
##   # 开新对局分配头像后：sound.set_voice_speakers([0, 1, 2, 3])
##   # 出牌等：sound.play_cards() / sound.bomb(6) / sound.speak(seat, "zha6")
##
## 说话人映射（与 GameState/SoundManager 一致）：VoiceData.json 共 4 组，
## 组下标 = 说话人索引：0=己方、1=男声1、2=男声2、3=女声。iOS 里
## speak(seat:) 直接以座位下标取组，默认座位→说话人即 [0,1,2,3]
## （座位1/2 男头像配男声、座位3 女头像配女声）。头像随机分配时若
## 男1/男2 头像互换，调用 set_voice_speakers([0,2,1,3]) 让声音跟头像；
## 女头像有女1/女2 两张但女声只有一组（组3），换女2 头像仍用组3。
##
## 语音加载策略（Web 单线程，variant/thread_support=false，无后台线程）：
## VoiceData.json 1.9MB 一次性 JSON.parse_string 会在单帧内阻塞
## （桌面实测见 tests/test_sound.gd 输出，手机浏览器只会更慢），
## 绝不能压在发牌/出牌帧上。因此：
##   1. 懒加载：setup() 不读语音文件；start_bgm()（首次手势、还在
##      首页）或首次 speak() 时才启动加载，且 speak() 只入队、
##      加载延到下一空闲帧，不在出牌帧同步解析。
##   2. 分帧解析：文件是紧凑 JSON [{...},{...},{...},{...}]，
##      base64 值不含 { } , 字符，可用原生 String.find 按 "},{"
##      切出 4 个说话人组、再按条目边界 "],\"" 每组切 4 小块，
##      共 16 块（每块约 0.12MB），每帧只 parse 一块并合并，
##      16 帧摊完；切分/解析失败（格式变化）回退整表解析。
##   3. 单条 clip 按需解码：base64→AudioStreamMP3 只在轮到播放时
##      做（单条约 3.6KB，Marshalls 原生解码），解码后缓存，
##      上限 256 条 FIFO 淘汰；不预解码全部 424 条。
##   4. 串行队列：一条播完（finished 信号）才播下一条，不互相
##      打断；另有 ms+1.5s 看门狗，解码失败/信号丢失时跳过续播。
## 合成音效同样分帧预热：setup() 后每帧预合成一种（发牌音优先），
## 约 17 帧内全部就绪；预热未轮到的音效若被先触发则当场合成一次
## 并缓存（单种最长约 0.58s 波形，桌面合成 <10ms 量级）。
## 所有资源缺失/解析失败时静默降级，绝不崩溃（同 iOS）。

const SAMPLE_RATE := 22050
const VOICE_PATH := "res://assets/VoiceData.json"
const BGM_PATH := "res://assets/BGM.mp3"
const VOICE_QUEUE_MAX := 24 ## 与安卓/联机语音队列一致，超限丢最旧
const VOICE_CACHE_MAX := 256
const POOL_SIZE := 3 ## 每种音效播放器池大小，同 iOS playPooled

var sfx_on := true
var bgm_on := true
var vib_on := true

var _speakers: Array[int] = [0, 1, 2, 3] ## 座位→说话人组下标
var _gesture_unlocked := false ## 仅 Web 自动播放策略：手势前不播 BGM；原生端 setup 即解锁
var _bgm_player: AudioStreamPlayer
var _bgm_stream: AudioStreamMP3
var _bgm_load_requested := false
var _bgm_was_playing_before_focus_loss := false

var _stream_cache: Dictionary = {} ## 音效名→AudioStreamWAV（已合成）
var _pools: Dictionary = {} ## 音效名→Array[AudioStreamPlayer]
var _pool_idx: Dictionary = {}
var _prewarm_queue: Array[String] = []
var _last_alarm_msec := -100000

var _voice_player: AudioStreamPlayer
var _voice_queue: Array[Dictionary] = [] ## {speaker:int, key:String}
var _voice_playing := false
var _voice_gen := 0 ## 看门狗代次，防旧定时器误杀新一条
var _voice_state := 0 ## 0未加载 1加载中(分帧) 2已加载 3失败
var _voice_data: Array = [] ## 4 组 Dictionary: key→[base64, ms]
var _voice_chunks: Array = [] ## 待解析小块：[说话人组下标, JSON文本]
var _voice_text := "" ## 解析完成前保留原文，供失败时整表回退
var _voice_clip_cache: Dictionary = {} ## "speaker:key"→AudioStreamMP3
var _voice_cache_order: Array[String] = []


## 挂到 parent 下并初始化。parent 应已在场景树中（或即将入树）。
## 可重复调用：已挂载时只补齐初始化，不重复添加。
func setup(parent: Node) -> GuandanSound:
	if get_parent() == null and parent != null:
		parent.add_child(self)
	elif parent != null and get_parent() != parent:
		push_warning("GuandanSound.setup: 已有父节点，忽略新的 parent")
	_ensure_players()
	# BGM 后台线程加载（Web 单线程下退化为分帧加载，不阻塞 setup 帧）
	if _bgm_stream == null and not _bgm_load_requested:
		_bgm_load_requested = true
		ResourceLoader.load_threaded_request(BGM_PATH)
	# 音效分帧预热：发牌音最先（同 iOS prepareDealSounds 的用意）
	if _prewarm_queue.is_empty() and _stream_cache.is_empty():
		_prewarm_queue.assign([
			"deal_whoosh", "deal_land", "click", "play_cards",
			"play_cards_tone", "pass", "error", "bomb4", "bomb_noise4",
			"sflush", "sflush_noise", "straight", "steel", "steel_knock",
			"pair_seq", "win", "lose", "alarm",
			# 炸弹各张数也提前合成，避免首个大炸弹在出牌帧现合成
			"bomb5", "bomb_noise5", "bomb6", "bomb_noise6",
			"bomb7", "bomb_noise7", "bomb8", "bomb_noise8",
			"bomb9", "bomb_noise9", "bomb10", "bomb_noise10",
		])
	set_process(true)
	if not OS.has_feature("web"):
		# 原生端无手势解锁限制：进首页自动播放 BGM 并预加载语音。
		# iOS 音频会话类别在 project.godot 设为 Playback(3)
		# （audio/general/ios/session_category，Godot 默认 Ambient
		# 会被静音开关静音），静音开关下仍出声，与正式版一致。
		_gesture_unlocked = true
		_maybe_start_bgm()
		preload_voice()
	return self


func _ready() -> void:
	_ensure_players()


func _ensure_players() -> void:
	if _bgm_player == null:
		_bgm_player = AudioStreamPlayer.new()
		_bgm_player.name = "BGMPlayer"
		_bgm_player.volume_db = linear_to_db(0.40) ## iOS BGM 音量 0.40
		_bgm_player.autoplay = false # 流加载完成后由 _maybe_start_bgm 显式 play
		add_child(_bgm_player)
	if _voice_player == null:
		_voice_player = AudioStreamPlayer.new()
		_voice_player.name = "VoicePlayer"
		_voice_player.volume_db = 0.0 ## iOS 语音音量 1.0
		_voice_player.finished.connect(_on_voice_finished)
		add_child(_voice_player)


func _process(_delta: float) -> void:
	# 每帧最多做一件重活：先推进语音分帧解析，其次预热一种音效
	if _voice_state == 1:
		_voice_parse_step()
	elif not _prewarm_queue.is_empty():
		_stream_for(_prewarm_queue.pop_front())
	# BGM 线程加载完成且开关/手势都满足时开播
	if _bgm_stream == null and _bgm_load_requested:
		if ResourceLoader.load_threaded_get_status(BGM_PATH) == ResourceLoader.THREAD_LOAD_LOADED:
			var res: Resource = ResourceLoader.load_threaded_get(BGM_PATH)
			if res is AudioStreamMP3:
				_bgm_stream = (res as AudioStreamMP3).duplicate()
				_bgm_stream.loop = true ## 无缝循环，同 iOS numberOfLoops=-1
				_bgm_player.stream = _bgm_stream
				_maybe_start_bgm()
	if _voice_state != 1 and _prewarm_queue.is_empty() and _bgm_stream != null:
		set_process(false)


func _notification(what: int) -> void:
	# 切后台暂停 BGM、回前台按开关恢复（同 iOS）；Web 切标签页同理
	if what == NOTIFICATION_APPLICATION_FOCUS_OUT or what == NOTIFICATION_WM_WINDOW_FOCUS_OUT:
		_bgm_was_playing_before_focus_loss = _bgm_player != null and _bgm_player.playing
		if _bgm_was_playing_before_focus_loss:
			_bgm_player.stream_paused = true
	elif what == NOTIFICATION_APPLICATION_FOCUS_IN or what == NOTIFICATION_WM_WINDOW_FOCUS_IN:
		if _bgm_was_playing_before_focus_loss and bgm_on and _bgm_player != null:
			_bgm_player.stream_paused = false
		_bgm_was_playing_before_focus_loss = false


# MARK: - 开关与 BGM

## 背景音乐开关。关=暂停（保留进度）；开=立即播（Web 端未过
## 手势解锁时等 start_bgm() 首次手势再播）。
func set_bgm(on: bool) -> void:
	bgm_on = on
	_ensure_players()
	if on:
		_maybe_start_bgm()
	elif _bgm_player.playing:
		_bgm_player.stream_paused = true


## Web 端首次手势后调用：解锁自动播放并开 BGM，同时趁还在
## 首页启动语音分帧预加载。原生端 setup 已自动解锁，重复调用无害。
func start_bgm() -> void:
	_gesture_unlocked = true
	_ensure_players()
	_maybe_start_bgm()
	preload_voice()


func _maybe_start_bgm() -> void:
	if not bgm_on or not _gesture_unlocked or _bgm_player == null:
		return
	if _bgm_stream == null:
		set_process(true) ## 等 _process 里线程加载完成再开播
		return
	if _bgm_player.stream == null:
		_bgm_player.stream = _bgm_stream
	_bgm_player.stream_paused = false
	if not _bgm_player.playing:
		_bgm_player.play()


func is_bgm_playing() -> bool:
	return _bgm_player != null and _bgm_player.playing and not _bgm_player.stream_paused


## 音效与人物语音总开关（同 iOS settings.sfx 一并管语音）。
## 关时只清排队句，当前句播完为止（照 iOS）；新句不再入队。
func set_sfx(on: bool) -> void:
	sfx_on = on
	if not on:
		_voice_queue.clear()


func set_vib(on: bool) -> void:
	vib_on = on


## 座位→说话人映射，array 为 4 个说话人组下标（0己方/1男1/2男2/3女）。
## 非法长度整体忽略，单个越界值回退为该座位默认组。
func set_voice_speakers(speakers: Array) -> void:
	if speakers.size() != 4:
		push_warning("GuandanSound.set_voice_speakers: 需要 4 个下标，忽略")
		return
	for seat in 4:
		var v := int(speakers[seat])
		_speakers[seat] = v if v >= 0 and v <= 3 else seat


# MARK: - 合成音效（参数逐项照 iOS SoundManager）

func click() -> void:
	_play("click")


func error() -> void:
	_play("error")


## 纸牌落桌：噪声摩擦 + 轻拍（两层同播，同 iOS）。
func play_cards() -> void:
	_play("play_cards")
	_play("play_cards_tone")


## 敲桌声：低频短促衰减。
func pass_sound() -> void:
	_play("pass")


## 炸弹：低频轰鸣 + 噪声 + 震动。iOS bombSound 不分张数；
## 这里按张数轻微加长/加重（4 张与 iOS 完全一致，10 张封顶），
## 张数播报仍走 speak(seat, "zha<count>")。
func bomb(count: int = 4) -> void:
	var bucket := clampi(count, 4, 10)
	_play("bomb%d" % bucket)
	_play("bomb_noise%d" % bucket)
	haptic(60)


## 同花顺：金色琶音上行 + 轻噪声。
func sflush() -> void:
	_play("sflush")
	_play("sflush_noise")


## 顺子：清风上行五音。
func straight() -> void:
	_play("straight")


## 钢板：金属铿锵 + 敲击低音。
func steel() -> void:
	_play("steel")
	_play("steel_knock")


## 三连对：三声节奏点亮。
func pair_seq() -> void:
	_play("pair_seq")


func win() -> void:
	_play("win")


func lose() -> void:
	_play("lose")


## 剩余 10 张警报：三连嘀，全局 1.2s 节流防多家叠音（同 iOS）。
func alarm() -> void:
	var now := Time.get_ticks_msec()
	if now - _last_alarm_msec <= 1200:
		return
	_last_alarm_msec = now
	_play("alarm")


## 发牌：牌飞出嗖声（预合成池化，连发不卡帧）。
func deal_whoosh() -> void:
	_play("deal_whoosh")


## 发牌：落桌轻响。
func deal_land() -> void:
	_play("deal_land")


## 轻震动。原生 Android/iOS 走 Input.vibrate_handheld；
## Web 上 Godot 该 API 无效，改走 navigator.vibrate
## （安卓 Chrome 有效，iOS Safari 不支持该 API、静默无震动）。
func haptic(duration_ms: int = 25) -> void:
	if not vib_on:
		return
	if OS.has_feature("web"):
		if Engine.has_singleton("JavaScriptBridge"):
			var js: Object = Engine.get_singleton("JavaScriptBridge")
			js.call("eval", "navigator.vibrate && navigator.vibrate(%d)" % duration_ms)
	else:
		Input.vibrate_handheld(duration_ms)


func _play(stream_name: String) -> void:
	if not sfx_on:
		return
	_ensure_players()
	var stream := _stream_for(stream_name)
	if stream == null:
		return
	if not _pools.has(stream_name):
		var pool: Array[AudioStreamPlayer] = []
		for i in POOL_SIZE:
			var p := AudioStreamPlayer.new()
			p.name = "Sfx_%s_%d" % [stream_name, i]
			p.stream = stream
			add_child(p)
			pool.append(p)
		_pools[stream_name] = pool
		_pool_idx[stream_name] = 0
	var pool: Array = _pools[stream_name]
	var idx: int = int(_pool_idx[stream_name]) % pool.size()
	_pool_idx[stream_name] = idx + 1
	var player: AudioStreamPlayer = pool[idx]
	player.stop()
	player.play()


## 取（或首次合成并缓存）某种音效的波形。合成参数与
## SoundManager.makeToneData / makeNoiseData 逐项一致：
## 采样率 22050、16-bit 单声道、attack 8ms、噪声一阶低通等。
func _stream_for(stream_name: String) -> AudioStreamWAV:
	if _stream_cache.has(stream_name):
		return _stream_cache[stream_name]
	var stream: AudioStreamWAV = null
	match stream_name:
		"click":
			stream = _tone([[880.0, 0.05]], 0.25, "sine")
		"error":
			stream = _tone([[220.0, 0.10], [185.0, 0.14]], 0.30, "square_soft")
		"play_cards":
			stream = _noise(0.12, 0.35, 0.35)
		"play_cards_tone":
			stream = _tone([[520.0, 0.06]], 0.15, "sine")
		"pass":
			stream = _tone([[120.0, 0.16]], 0.55, "knock")
		"sflush":
			stream = _tone([[659.25, 0.10], [783.99, 0.10], [987.77, 0.10],
					[1318.5, 0.28]], 0.30, "sine")
		"sflush_noise":
			stream = _noise(0.35, 0.10, 0.6)
		"straight":
			stream = _tone([[523.25, 0.07], [587.33, 0.07], [659.25, 0.07],
					[783.99, 0.07], [880.0, 0.16]], 0.22, "sine")
		"steel":
			stream = _tone([[1567.98, 0.16], [1174.66, 0.22]], 0.26, "square_soft")
		"steel_knock":
			stream = _tone([[140.0, 0.18]], 0.40, "knock")
		"pair_seq":
			stream = _tone([[587.33, 0.10], [0.0, 0.05], [739.99, 0.10],
					[0.0, 0.05], [880.0, 0.20]], 0.26, "sine")
		"win":
			stream = _tone([[523.25, 0.14], [659.25, 0.14], [783.99, 0.14],
					[1046.5, 0.30]], 0.32, "sine")
		"lose":
			stream = _tone([[392.0, 0.18], [329.63, 0.18], [261.63, 0.34]],
					0.30, "sine")
		"alarm":
			stream = _tone([[988.0, 0.10], [0.0, 0.07], [988.0, 0.10],
					[0.0, 0.07], [988.0, 0.13]], 0.26, "sine")
		"deal_whoosh":
			stream = _noise(0.11, 0.13, 0.16)
		"deal_land":
			stream = _noise(0.045, 0.12, 0.55)
		_:
			if stream_name.begins_with("bomb_noise"):
				var n := clampi(int(stream_name.trim_prefix("bomb_noise")), 4, 10)
				stream = _noise(0.5 + float(n - 4) * 0.03, 0.45, 0.08)
			elif stream_name.begins_with("bomb"):
				var n := clampi(int(stream_name.trim_prefix("bomb")), 4, 10)
				stream = _tone([[70.0, 0.55 + float(n - 4) * 0.03]], 0.65, "rumble")
	if stream != null:
		_stream_cache[stream_name] = stream
	return stream


## freqs: [[频率Hz, 时长秒], ...]，频率 0 为休止。wave 同 iOS 四种。
## 内循环做过针对性优化（预分配字节数组直写、衰减迭代乘法、
## square_soft 用恒等式 1.9s-1.2s^3 只算一次 sin、无逐样本 match），
## 桌面 headless 最长一种（win 0.72s）合成约数毫秒，见测试输出；
## 仍靠分帧预热摊开，手机 Web 上不压出牌帧。
func _tone(freqs: Array, volume: float, wave: String) -> AudioStreamWAV:
	var total := 0
	for pair in freqs:
		total += int(float(pair[1]) * SAMPLE_RATE)
	var data := PackedByteArray()
	data.resize(total * 2)
	var offset := 0
	var amp_scale := volume * 32767.0
	var attack_samples := 0.008 * SAMPLE_RATE ## attack 8ms，同 iOS
	# 波形分支提出内循环：0=sine/knock 1=square_soft 2=rumble
	var wave_code := 0
	if wave == "square_soft":
		wave_code = 1
	elif wave == "rumble":
		wave_code = 2
	for pair in freqs:
		var freq := float(pair[0])
		var dur := float(pair[1])
		var count := int(dur * SAMPLE_RATE)
		if freq <= 0.0:
			offset += count * 2 ## 休止段保持全零
			continue
		var decay_step: float
		if wave == "knock":
			decay_step = exp(-28.0 / SAMPLE_RATE)
		elif wave_code == 2:
			decay_step = exp(-4.5 / SAMPLE_RATE)
		else:
			decay_step = exp(-2.2 / (dur * SAMPLE_RATE))
		var decay := 1.0
		var phase_step := TAU * freq / SAMPLE_RATE
		for n in count:
			var attack := 1.0 if n >= attack_samples else float(n) / attack_samples
			var v: float
			if wave_code == 0:
				v = sin(phase_step * n)
			elif wave_code == 1:
				var s := sin(phase_step * n)
				v = 1.9 * s - 1.2 * s * s * s ## = sin + 0.3*sin(3x)
			else:
				var t := float(n) / SAMPLE_RATE
				var sweep := freq * (1.0 - 0.45 * t / dur)
				v = sin(TAU * sweep * t) + 0.5 * sin(PI * sweep * t)
			var iv := int(clampf(v * attack * decay * amp_scale, -32767.0, 32767.0))
			data[offset] = iv & 0xFF
			data[offset + 1] = (iv >> 8) & 0xFF
			offset += 2
			decay *= decay_step
	return _make_wav(data)


## 低通白噪声，包络与增益同 iOS makeNoiseData。
## 随机源用固定种子 xorshift32（iOS 为 xorshift64，听感等价、
## 每次启动波形一致，不引入外部音效文件）。
func _noise(duration: float, volume: float, lowpass: float) -> AudioStreamWAV:
	var count := int(duration * SAMPLE_RATE)
	var data := PackedByteArray()
	data.resize(count * 2)
	var amp_scale := volume * 32767.0 * 2.2
	var attack_samples := 0.012 * SAMPLE_RATE
	var env_step := exp(-3.2 / (duration * SAMPLE_RATE))
	var env := 1.0
	var last := 0.0
	var seed := 0x2545F491
	for n in count:
		seed ^= (seed << 13) & 0xFFFFFFFF
		seed ^= seed >> 17
		seed ^= (seed << 5) & 0xFFFFFFFF
		seed &= 0xFFFFFFFF
		var white := float(int(seed % 20001) - 10000) / 10000.0
		last += lowpass * (white - last)
		var attack := 1.0 if n >= attack_samples else float(n) / attack_samples
		var iv := int(clampf(last * attack * env * amp_scale, -32767.0, 32767.0))
		data[n * 2] = iv & 0xFF
		data[n * 2 + 1] = (iv >> 8) & 0xFF
		env *= env_step
	return _make_wav(data)


func _make_wav(data: PackedByteArray) -> AudioStreamWAV:
	var stream := AudioStreamWAV.new()
	stream.format = AudioStreamWAV.FORMAT_16_BITS
	stream.mix_rate = SAMPLE_RATE
	stream.stereo = false
	stream.data = data
	return stream


# MARK: - 人物语音（排队串行）

## 提前启动语音分帧加载（start_bgm 已自动调用；也可在进首页/
## 开局动画等空闲时机手动调用）。重复调用无副作用。
func preload_voice() -> void:
	if _voice_state != 0:
		return
	_voice_state = 1
	set_process(true) ## 下一帧起分帧解析，不占当前帧


func voice_ready() -> bool:
	return _voice_state == 2


## 播一句人物语音。seat 为座位 0..3，key 为 VoiceData 键
## （如 "buchu"、"zha6"、"tonghuashun"，与 GameState.voiceKey 一致）。
## 说话人在入队时按当前映射定格，排队期间换映射不影响已入队句。
func speak(seat: int, key: String) -> void:
	if not sfx_on or seat < 0 or seat > 3 or key.is_empty():
		return
	_ensure_players()
	_voice_queue.append({"speaker": _speakers[seat], "key": key})
	while _voice_queue.size() > VOICE_QUEUE_MAX:
		_voice_queue.pop_front()
	if _voice_state == 0:
		preload_voice() ## 只启动分帧加载，本帧不解析
	elif _voice_state == 2:
		_pump_voice()
	# 加载中：解析完成后 _voice_parse_step 会续播；失败则静默丢弃


func clear_voice_queue() -> void:
	_voice_queue.clear()


func _pump_voice() -> void:
	if _voice_playing or _voice_queue.is_empty() or _voice_state != 2:
		return
	var item: Dictionary = _voice_queue.pop_front()
	if not sfx_on:
		_voice_queue.clear()
		return
	var speaker := int(item["speaker"])
	var key := String(item["key"])
	var stream := _voice_clip(speaker, key)
	if stream == null:
		_pump_voice() ## 缺失/解码失败：跳过，继续下一条
		return
	_voice_playing = true
	_voice_gen += 1
	var gen := _voice_gen
	_voice_player.stream = stream
	_voice_player.play()
	# 看门狗：finished 丢失（解码异常等）时按标注时长+1.5s 跳过续播
	var ms := _voice_ms(speaker, key)
	if is_inside_tree():
		get_tree().create_timer(float(ms) / 1000.0 + 1.5).timeout.connect(
			func() -> void:
				if gen == _voice_gen and _voice_playing:
					_voice_playing = false
					_pump_voice())


func _on_voice_finished() -> void:
	_voice_playing = false
	_voice_gen += 1 ## 作废本条看门狗
	_pump_voice()


func _voice_ms(speaker: int, key: String) -> int:
	if speaker >= 0 and speaker < _voice_data.size():
		var group: Dictionary = _voice_data[speaker]
		if group.has(key):
			var entry: Array = group[key]
			if entry.size() >= 2:
				return int(entry[1])
	return 600


## 取一条语音 clip：缓存命中直接用；未命中 base64 解码成
## AudioStreamMP3 后入缓存（FIFO 上限 VOICE_CACHE_MAX）。
func _voice_clip(speaker: int, key: String) -> AudioStreamMP3:
	var cache_key := "%d:%s" % [speaker, key]
	if _voice_clip_cache.has(cache_key):
		return _voice_clip_cache[cache_key]
	if speaker < 0 or speaker >= _voice_data.size():
		return null
	var group: Dictionary = _voice_data[speaker]
	if not group.has(key):
		return null
	var entry: Array = group[key]
	if entry.is_empty():
		return null
	var raw := Marshalls.base64_to_raw(String(entry[0]))
	if raw.is_empty():
		return null
	var stream := AudioStreamMP3.new()
	stream.data = raw
	_voice_clip_cache[cache_key] = stream
	_voice_cache_order.append(cache_key)
	while _voice_cache_order.size() > VOICE_CACHE_MAX:
		_voice_clip_cache.erase(_voice_cache_order.pop_front())
	return stream


## 分帧解析一步：首帧读文件并切块，之后每帧 parse 一小块并合并。
func _voice_parse_step() -> void:
	if _voice_chunks.is_empty() and _voice_data.is_empty():
		_voice_text = FileAccess.get_file_as_string(VOICE_PATH)
		if _voice_text.is_empty():
			_voice_state = 3
			_voice_queue.clear()
			push_warning("GuandanSound: VoiceData.json 缺失或为空，语音静默降级")
			return
		_voice_chunks = _split_voice_chunks(_voice_text)
		if _voice_chunks.is_empty():
			_voice_fallback_parse()
		else:
			_voice_data = [{}, {}, {}, {}]
		return
	var item: Array = _voice_chunks.pop_front()
	var parsed: Variant = JSON.parse_string(String(item[1]))
	if parsed is Dictionary:
		(_voice_data[int(item[0])] as Dictionary).merge(parsed)
	else:
		_voice_chunks.clear()
		_voice_data.clear()
		_voice_fallback_parse()
		return
	if _voice_chunks.is_empty():
		_voice_text = ""
		_voice_state = 2
		_pump_voice() ## 加载期间排队的语音现在开始播


## 切分/小块解析失败时的兜底：整表一次性解析（仅格式变化时走）。
func _voice_fallback_parse() -> void:
	var parsed: Variant = JSON.parse_string(_voice_text)
	_voice_text = ""
	if parsed is Array and (parsed as Array).size() == 4:
		_voice_data = parsed
		_voice_state = 2
		_pump_voice()
	else:
		_voice_state = 3
		_voice_queue.clear()
		push_warning("GuandanSound: VoiceData.json 解析失败，语音静默降级")


## 把 [{...},{...},{...},{...}] 切成 16 个小块 [组下标, "{...}"]，
## 每组 4 块。依赖文件格式：紧凑 JSON、base64 值只含
## A-Za-z0-9+/=、键为字母数字，故 "},{" 只出现在组边界、
## "],\"" 只出现在条目边界。切分不合预期返回空数组，
## 调用方回退整表解析。
static func _split_voice_chunks(text: String) -> Array:
	var groups: Array[String] = []
	var start := text.find("{")
	if start < 0:
		return []
	while true:
		var boundary := text.find("},{", start)
		if boundary < 0:
			var last := text.rfind("}")
			if last <= start:
				return []
			groups.append(text.substr(start, last - start + 1))
			break
		groups.append(text.substr(start, boundary - start + 1))
		start = boundary + 2
	if groups.size() != 4:
		return []
	var chunks: Array = []
	for speaker in 4:
		var group := groups[speaker]
		# 条目边界位置（"],\"" 中逗号后引号处切开）
		var cuts: Array[int] = []
		var pos := group.find("],\"")
		while pos >= 0:
			cuts.append(pos + 2)
			pos = group.find("],\"", pos + 3)
		if cuts.size() < 3:
			return []
		# 取最接近 1/4、2/4、3/4 长度的 3 个切点
		var chosen: Array[int] = []
		for q in [0.25, 0.5, 0.75]:
			var target := int(group.length() * q)
			var best := cuts[0]
			for c in cuts:
				if absi(c - target) < absi(best - target):
					best = c
			if not chosen.is_empty() and best <= chosen[-1]:
				return []
			chosen.append(best)
		var bounds := [1, chosen[0], chosen[1], chosen[2], group.length() - 1]
		for i in 4:
			var seg := group.substr(bounds[i], bounds[i + 1] - bounds[i])
			# 去掉段尾逗号（切点在下一条目引号处，段尾为 "],")
			if seg.ends_with(","):
				seg = seg.left(seg.length() - 1)
			chunks.append([speaker, "{" + seg + "}"])
	return chunks
