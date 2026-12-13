extends SceneTree
## 帧率基准：xvfb-run godot --path project --resolution 1704x786 --max-fps 0 --disable-vsync --script tests/bench.gd
func _init() -> void:
	call_deferred("run")
func measure(m, label: String, frames: int) -> void:
	for i in 90:
		await process_frame
	var t0 := Time.get_ticks_usec()
	for i in frames:
		await process_frame
	var dt := float(Time.get_ticks_usec() - t0) / 1000.0
	print("BENCH ", label, " frames=", frames, " avg_ms=", snappedf(dt / frames, 0.01),
		" fps=", snappedf(frames * 1000.0 / dt, 0.1), " vp=", m.get_viewport_rect().size)
func run() -> void:
	var scene: PackedScene = load("res://main.tscn")
	var m = scene.instantiate()
	root.add_child(m)
	await process_frame
	m.launch_done = true
	await measure(m, "home", 60)
	m.rng.seed = 20261213
	m._start_game("full")
	m._finish_deal()
	await measure(m, "table", 60)
	m.overlay = "settings"
	await measure(m, "settings", 40)
	m.overlay = ""
	m._go_home()
	await measure(m, "home2", 60)
	print("BENCH_DONE")
	quit(0)
