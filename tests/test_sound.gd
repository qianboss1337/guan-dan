extends SceneTree
## 声音系统自检：godot --headless --path project --script tests/test_sound.gd
## 验证 VoiceData 4×106=424 条、key 集合一致、抽样 clip 可解码为
## MP3 流、合成音效流非空且时长/采样率正确、分帧切块与队列续播。
var fails := 0


func check(name: String, cond: bool) -> void:
	print(("PASS " if cond else "FAIL ") + name)
	if not cond:
		fails += 1


func _init() -> void:
	call_deferred("run")


func run() -> void:
	# ---- VoiceData 结构 ----
	var text := FileAccess.get_file_as_string("res://assets/VoiceData.json")
	check("VoiceData.json 可读且约1.9MB", text.length() > 1_800_000)
	var t0 := Time.get_ticks_usec()
	var data: Variant = JSON.parse_string(text)
	var whole_ms := float(Time.get_ticks_usec() - t0) / 1000.0
	print("INFO 整表 JSON.parse_string 耗时 %.1f ms（桌面 headless，Web 手机更慢）" % whole_ms)
	check("顶层为 4 组数组", data is Array and (data as Array).size() == 4)
	var total := 0
	var key_sets_ok := true
	var entries_ok := true
	var decoded_bytes := 0
	if data is Array:
		var ref_keys: Array = (data[0] as Dictionary).keys()
		ref_keys.sort()
		for g in data:
			var group: Dictionary = g
			total += group.size()
			var keys: Array = group.keys()
			keys.sort()
			if keys != ref_keys:
				key_sets_ok = false
			for k in group:
				var entry: Array = group[k]
				if entry.size() < 2 or String(entry[0]).is_empty() or int(entry[1]) <= 0:
					entries_ok = false
				else:
					decoded_bytes += Marshalls.base64_to_raw(String(entry[0])).size()
	check("每组 106 条、共 424 条", total == 424)
	check("4 组 key 集合一致", key_sets_ok)
	check("每条为 [base64, 毫秒>0]", entries_ok)
	print("INFO 424 条解码后 MP3 总字节 %d（约 %.2f MB）" % [decoded_bytes, decoded_bytes / 1048576.0])

	# ---- 分帧切块（sound.gd 的 Web 加载策略）----
	var chunks: Array = GuandanSound._split_voice_chunks(text)
	check("切成 16 个小块（4 组×4）", chunks.size() == 16)
	var merged: Array = [{}, {}, {}, {}]
	var worst_chunk_ms := 0.0
	for item in chunks:
		var ct := Time.get_ticks_usec()
		var parsed: Variant = JSON.parse_string(String(item[1]))
		worst_chunk_ms = maxf(worst_chunk_ms, float(Time.get_ticks_usec() - ct) / 1000.0)
		if parsed is Dictionary:
			(merged[int(item[0])] as Dictionary).merge(parsed)
	var chunk_ok := chunks.size() == 16
	for g in merged:
		if (g as Dictionary).size() != 106:
			chunk_ok = false
	check("16 小块合并后每组 106 条", chunk_ok)
	print("INFO 单小块 parse 最慢 %.1f ms（分帧后单帧阻塞上限）" % worst_chunk_ms)

	# ---- 抽样 clip 解码为 MP3 流（固定种子伪随机抽 8 条）----
	var rng := RandomNumberGenerator.new()
	rng.seed = 20261213
	var clip_ok := true
	if data is Array:
		var keys0: Array = (data[0] as Dictionary).keys()
		for i in 8:
			var speaker := rng.randi_range(0, 3)
			var key := String(keys0[rng.randi_range(0, keys0.size() - 1)])
			var entry: Array = (data[speaker] as Dictionary)[key]
			var raw := Marshalls.base64_to_raw(String(entry[0]))
			var stream := AudioStreamMP3.new()
			stream.data = raw
			# ID3 头或 MP3 帧同步头，且 Godot 能读出时长
			var header_ok := raw.size() > 100 and (
				(raw[0] == 0x49 and raw[1] == 0x44 and raw[2] == 0x33)
				or (raw[0] == 0xFF and (raw[1] & 0xE0) == 0xE0))
			if not header_ok or stream.get_length() <= 0.0:
				clip_ok = false
				print("  clip 异常 speaker=%d key=%s bytes=%d len=%.3f" % [speaker, key, raw.size(), stream.get_length()])
	check("抽样 8 条 clip 可解码为 MP3 流且时长>0", clip_ok)

	# ---- 合成音效流 ----
	var sound := GuandanSound.new()
	sound.setup(root)
	var expected := {
		"click": 0.05, "error": 0.24, "play_cards": 0.12, "pass": 0.16,
		"bomb4": 0.55, "bomb10": 0.73, "bomb_noise4": 0.5,
		"sflush": 0.58, "straight": 0.44, "steel": 0.38, "pair_seq": 0.5,
		"win": 0.72, "lose": 0.7, "alarm": 0.47,
		"deal_whoosh": 0.11, "deal_land": 0.045,
	}
	var synth_ok := true
	var gen_total_ms := 0.0
	var gen_worst_ms := 0.0
	var gen_worst_name := ""
	for name in expected:
		var gt := Time.get_ticks_usec()
		var stream: AudioStreamWAV = sound._stream_for(String(name))
		var gms := float(Time.get_ticks_usec() - gt) / 1000.0
		gen_total_ms += gms
		if gms > gen_worst_ms:
			gen_worst_ms = gms
			gen_worst_name = name
		if stream == null or stream.data.is_empty() or stream.mix_rate != 22050 \
				or stream.format != AudioStreamWAV.FORMAT_16_BITS or stream.stereo:
			synth_ok = false
			print("  音效流异常 ", name)
			continue
		var dur := float(stream.data.size()) / 2.0 / 22050.0
		if absf(dur - float(expected[name])) > 0.01:
			synth_ok = false
			print("  音效时长异常 %s %.3f 期望 %.3f" % [name, dur, expected[name]])
		# 非全零（真有波形）
		var peak := 0
		for i in range(0, stream.data.size(), 2):
			peak = maxi(peak, absi(stream.data.decode_s16(i)))
		if peak < 1000:
			synth_ok = false
			print("  音效近乎静音 ", name, " peak=", peak)
	check("16 种合成音效流非空/22050Hz/16bit/时长正确/非静音", synth_ok)
	print("INFO 合成 16 种音效总耗时 %.1f ms，最慢 %s %.1f ms（实际分帧预热，每帧一种）"
			% [gen_total_ms, gen_worst_name, gen_worst_ms])

	# ---- API 冒烟：开关、映射、队列（headless 无声，只验状态机）----
	sound.set_voice_speakers([0, 2, 1, 3])
	check("说话人映射可换男1/男2", sound._speakers == [0, 2, 1, 3])
	sound.set_voice_speakers([0, 1, 2, 3])
	sound.speak(3, "buchu")
	sound.speak(1, "zha6")
	check("speak 入队且启动分帧加载", sound._voice_queue.size() == 2 and sound._voice_state == 1)
	var frames := 0
	while not sound.voice_ready() and frames < 600:
		await process_frame
		frames += 1
	check("语音分帧加载完成（%d 帧）" % frames, sound.voice_ready()
			and sound._voice_data.size() == 4
			and (sound._voice_data[3] as Dictionary).size() == 106)
	# 等队列播完/被看门狗推进（headless dummy 音频可能立即 finished）
	frames = 0
	while (sound._voice_playing or not sound._voice_queue.is_empty()) and frames < 600:
		await process_frame
		frames += 1
	check("语音队列串行播完两条", not sound._voice_playing and sound._voice_queue.is_empty())
	check("已解码 clip 入缓存", sound._voice_clip_cache.size() == 2)
	sound.set_sfx(false)
	sound.speak(0, "buchu")
	check("音效关时 speak 不入队", sound._voice_queue.is_empty())
	sound.set_sfx(true)
	sound.click()
	sound.bomb(6)
	sound.pass_sound()
	check("音效池已建（click/bomb6/pass）", sound._pools.has("click")
			and sound._pools.has("bomb6") and sound._pools.has("pass"))

	# ---- BGM 与头像素材 ----
	var bgm: Resource = load("res://assets/BGM.mp3")
	check("BGM.mp3 可加载为 AudioStreamMP3", bgm is AudioStreamMP3
			and (bgm as AudioStreamMP3).get_length() > 10.0)
	var avatar: Resource = load("res://assets/avatar_female2.png")
	check("avatar_female2.png 为 256x256 纹理", avatar is Texture2D
			and (avatar as Texture2D).get_size() == Vector2(256, 256))

	print("TEST_SOUND_DONE fails=", fails)
	quit(1 if fails > 0 else 0)
