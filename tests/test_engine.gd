extends SceneTree
## 规则引擎 + AI 测试：godot --headless --path project --script tests/test_engine.gd
## 失败退出码非 0。用例对照 iOS Swift Engine.swift/GameState.swift 与
## ios-native/tests/test_engine.py、test_group_hint.py、test_rules_flow.py。
const E := preload("res://scripts/engine.gd")
const AI := preload("res://scripts/ai.gd")

var passed := 0
var failed := 0
var next_id := 1000

func check(cond: bool, msg: String) -> void:
	if cond:
		passed += 1
	else:
		failed += 1
		print("FAIL: ", msg)

## Python 测试同款构造：P(点数2..14, 花色0♠1♥2♣3♦)，每张 id 唯一。
func P(rank: int, suit: int = 0) -> Dictionary:
	next_id += 1
	return {"rank": E.rank_text(rank), "suit": E.SUITS[suit], "id": next_id}

func XW() -> Dictionary:
	next_id += 1
	return {"rank": "小王", "suit": "", "id": next_id}

func DW() -> Dictionary:
	next_id += 1
	return {"rank": "大王", "suit": "", "id": next_id}

func W(level: int = 2) -> Dictionary: # 逢人配 = 红桃级牌
	return P(level, 1)

## classify 期望：type/main/power（power -1 表示不查）；type="" 期望非法。
func eq(cards: Array, level: Variant, type: String, main_rank: int,
		power: float, msg: String) -> void:
	var info := E.classify(cards, level)
	if type == "":
		check(not bool(info["valid"]), msg + " 应非法，实际 " + str(info))
		return
	check(bool(info["valid"]) and str(info["type"]) == type
		and int(info["main_rank"]) == main_rank
		and (power < 0.0 or is_equal_approx(float(info["power"]), power)),
		"%s 期望 %s/%d/%s 实际 %s" % [msg, type, main_rank, str(power), str(info)])

func ranks_of(cards: Array) -> Array:
	return cards.map(func(c): return E.card_rank_int(c))

func types_of(groups: Array) -> Array:
	return groups.map(func(g): return str(g["type"]))

func _init() -> void:
	test_deck_and_strength()
	test_classify()
	test_can_beat()
	test_sort_and_order()
	test_group_hand()
	test_hint()
	test_suit_sflush()
	test_tribute()
	test_settle_and_flow()
	test_timeout_lead()
	test_ai_units()
	test_ai_simulation()
	print("TEST_ENGINE_DONE passed=%d failed=%d total=%d" % [passed, failed, passed + failed])
	quit(1 if failed > 0 else 0)

func test_deck_and_strength() -> void:
	var deck := E.make_deck()
	check(deck.size() == 108, "两副牌 108 张")
	var ids := {}
	var comp := {}
	for c in deck:
		ids[int(c["id"])] = true
		var k := str(c["rank"]) + str(c["suit"])
		comp[k] = int(comp.get(k, 0)) + 1
	check(ids.size() == 108, "牌 id 唯一")
	check(comp.size() == 54 and comp.values().all(func(v): return int(v) == 2),
		"每种牌恰 2 张")
	var rng := RandomNumberGenerator.new()
	rng.seed = 42
	var hands := E.deal("2", rng)
	check(hands.size() == 4 and hands.all(func(h): return h.size() == 27),
		"发牌四家各 27")
	var all_ids := {}
	for h in hands:
		for c in h:
			all_ids[int(c["id"])] = true
	check(all_ids.size() == 108, "发牌不重不漏")
	var rng2 := RandomNumberGenerator.new()
	rng2.seed = 42
	check(E.deal("2", rng2)[0].map(func(c): return int(c["id"]))
		== hands[0].map(func(c): return int(c["id"])), "同种子洗牌可复现")
	# 排序：强度降序
	var sorted_ok := true
	for h in hands:
		for i in range(h.size() - 1):
			if E.strength(h[i], "2") < E.strength(h[i + 1], "2"):
				sorted_ok = false
	check(sorted_ok, "发牌后手牌强度降序")
	# strength / 级牌大小（test_engine.py）
	check(E.strength(DW(), "2") == 100, "大王 100")
	check(E.strength(XW(), "2") == 99, "小王 99")
	check(E.strength(P(2, 0), "2") == 90, "级牌 90")
	check(E.strength(P(14), "2") == 14, "A=14")
	check(E.strength(P(2, 0), "5") == 2, "非级牌 2 最小")
	check(E.rank_strength(5, "5") == 90 and E.rank_strength(14, "5") == 14,
		"rank_strength")
	check(E.is_wild(P(2, 1), "2") and not E.is_wild(P(2, 0), "2")
		and not E.is_wild(P(3, 1), "2"), "逢人配=红桃级牌")
	check(E.level_to_int("A") == 14 and E.level_to_int(7) == 7
		and E.level_to_int("10") == 10, "level_rank 换算")

func test_classify() -> void:
	var L := "2"
	# 单/对/三
	eq([P(3)], L, "single", 3, 0, "单张3")
	eq([W()], L, "single", 90, 0, "单张逢人配")
	eq([XW()], L, "single", 99, 0, "单张小王")
	eq([DW()], L, "single", 100, 0, "单张大王")
	eq([P(5), P(5, 2)], L, "pair", 5, 0, "对5")
	eq([P(5), W()], L, "pair", 5, 0, "逢人配补对子")
	eq([W(), W()], L, "pair", 90, 0, "两逢人配对子")
	eq([P(2, 0), P(2, 2)], L, "pair", 90, 0, "对级牌")
	eq([XW(), XW()], L, "pair", 99, 0, "对小王")
	eq([DW(), DW()], L, "pair", 100, 0, "对大王")
	eq([P(7), P(7, 2), P(7, 3)], L, "trio", 7, 0, "三张7")
	eq([P(7), P(7, 2), W()], L, "trio", 7, 0, "逢人配补三张")
	eq([P(7), W(), W()], L, "trio", 7, 0, "两逢人配补三张")
	eq([P(2, 0), P(2, 2), P(2, 3)], L, "trio", 90, 0, "三张级牌")
	# 三带二（含歧义取大、带王对）
	eq([P(8), P(8, 2), P(8, 3), P(4), P(4, 2)], L, "full", 8, 0, "三带二88844")
	eq([P(8), P(8, 2), W(), P(4), P(4, 2)], L, "full", 8, 0, "88+44+逢人配=88844")
	eq([P(8), P(8, 2), P(8, 3), P(4), W()], L, "full", 8, 0, "逢人配补对子组")
	eq([P(8), P(8, 2), P(8, 3), W(), W()], L, "bomb", 8, 5, "888+两逢人配是5炸")
	eq([P(2, 0), P(2, 2), P(2, 3), P(4), P(4, 2)], L, "full", 90, 0, "级牌三带二")
	eq([P(3), P(3, 2), P(5), P(5, 2), W()], L, "full", 5, 0, "双对+逢人配取大点")
	eq([P(8), P(8, 2), P(8, 3), DW(), DW()], L, "full", 8, 0, "888+双大王")
	eq([P(8), P(8, 2), W(), DW(), DW()], L, "full", 8, 0, "88+逢人配+双大王")
	eq([P(8), P(8, 2), P(8, 3), DW(), XW()], L, "", 0, -1, "大小王不能作对子组")
	eq([P(8), P(8, 2), DW(), DW(), P(4)], L, "", 0, -1, "88+双王+单张非法")
	# 顺子/同花顺（main 自然点数、歧义取大）
	eq([P(3), P(4, 2), P(5, 3), P(6), P(7, 2)], L, "straight", 7, 0, "顺子34567")
	eq([P(3), P(4), P(5), P(6), P(7)], L, "sflush", 7, 5.5, "同花顺34567")
	eq([P(14), P(2, 2), P(3, 3), P(4), P(5, 2)], "7", "straight", 5, 0, "A2345 main=5")
	eq([P(10), P(11, 2), P(12, 3), P(13), P(14, 2)], L, "straight", 14, 0, "10JQKA main=14")
	eq([P(3), P(4, 2), P(6, 3), P(7), W()], L, "straight", 7, 0, "逢人配补顺子缺口")
	eq([P(3), P(4), P(6), P(7), W()], L, "sflush", 7, 5.5, "逢人配补齐同花顺")
	eq([P(3, 1), P(4, 1), P(5, 1), P(6, 1), W()], L, "sflush", 7, 5.5, "红桃同花顺+逢人配取最大")
	eq([P(3), P(4, 2), P(5, 3), P(6), W()], L, "straight", 7, 0, "3456+逢人配=34567")
	eq([P(3), P(4, 2), P(5, 3), P(6), P(7, 0)], "7", "straight", 7, 0, "顺子顶张级牌main自然点数")
	check(not E.can_beat([P(3), P(4, 2), P(5, 3), P(6), P(7, 0)],
		[P(10), P(11, 2), P(12, 3), P(13), P(14, 2)], "7"),
		"打7时34567压不过10JQKA")
	eq([P(3), P(4), P(5), P(6), P(7)], "7", "sflush", 7, 5.5, "同花顺顶张级牌main=7")
	eq([P(7, 0)], "7", "single", 90, 0, "单张级牌main=90")
	# 连对/钢板
	eq([P(3), P(3, 2), P(4), P(4, 2), P(5), P(5, 2)], L, "pairSeq", 5, 0, "连对334455")
	eq([P(14), P(14, 2), P(2, 0), P(2, 2), P(3), P(3, 2)], "7", "pairSeq", 3, 0, "A23连对main=3")
	eq([P(12), P(12, 2), P(13), P(13, 2), P(14), P(14, 2)], L, "pairSeq", 14, 0, "QKA连对")
	eq([P(3), P(3, 2), P(4), P(4, 2), P(5), W()], L, "pairSeq", 5, 0, "逢人配补连对")
	eq([P(3), P(3, 2), P(3, 3), P(4), P(4, 2), P(4, 3)], L, "trioSeq", 4, 0, "钢板333444")
	eq([P(14), P(14, 2), P(14, 3), P(2, 0), P(2, 2), P(2, 3)], "7", "trioSeq", 2, 0, "A2钢板main=2")
	eq([P(13), P(13, 2), P(13, 3), P(14), P(14, 2), P(14, 3)], L, "trioSeq", 14, 0, "KA钢板")
	eq([P(3), P(3, 2), P(3, 3), P(4), P(4, 2), W()], L, "trioSeq", 4, 0, "逢人配补钢板")
	eq([P(5), P(5, 2), P(6), P(6, 2), P(7, 0), P(7, 2)], "7", "pairSeq", 7, 0, "连对顶张级牌main=7")
	eq([P(6), P(6, 2), P(6, 3), P(7, 0), P(7, 2), P(7, 3)], "7", "trioSeq", 7, 0, "钢板顶张级牌main=7")
	# 炸弹/天王炸
	eq([P(6), P(6, 1), P(6, 2), P(6, 3)], L, "bomb", 6, 4, "4张炸弹")
	eq([P(6), P(6, 1), P(6, 2), P(6, 3), P(6)], L, "bomb", 6, 5, "5张炸弹")
	eq([P(6), P(6), P(6), P(6), P(6), P(6)], L, "bomb", 6, 6, "6张炸弹")
	eq([P(6), P(6), P(6), P(6), P(6), P(6), P(6), P(6), P(6), P(6)],
		L, "bomb", 6, 10, "10张炸弹")
	eq([P(6), P(6, 2), P(6, 3), W()], L, "bomb", 6, 4, "逢人配补炸弹")
	eq([P(6), P(6, 2), W(), W()], L, "bomb", 6, 4, "两逢人配补炸弹")
	eq([P(2, 0), P(2, 2), P(2, 3), W()], L, "bomb", 90, 4, "级牌炸弹main=90")
	eq([XW(), DW(), XW(), DW()], L, "jokerBomb", 1000, 100, "天王炸")
	check(str(E.classify([P(6), P(6), P(6), P(6)], L)["name"]) == "4 张炸弹",
		"炸弹名与Swift一致")
	# 非法牌型
	eq([], L, "", 0, -1, "空牌非法")
	eq([W(), DW()], L, "", 0, -1, "逢人配+大王对子非法")
	eq([W(), XW()], L, "", 0, -1, "逢人配+小王对子非法")
	eq([XW(), DW()], L, "", 0, -1, "大小王对子非法")
	eq([P(3), P(4), P(5)], L, "", 0, -1, "3张顺子非法")
	eq([P(3), P(4, 2), P(5, 3), P(6), P(7, 2), P(8, 3)], L, "", 0, -1, "6张顺子非法")
	eq([P(3), P(5)], L, "", 0, -1, "两张不同点非法")
	eq([P(3), P(3, 2), P(5)], L, "", 0, -1, "对+单非法")
	eq([P(3), P(3, 2), P(3, 3), P(5)], L, "", 0, -1, "三带一非法")
	eq([P(3), P(4, 2), P(5, 3), P(6), P(8, 2)], L, "", 0, -1, "断顺非法")
	eq([P(3), P(3, 2), P(4), P(4, 2), P(6), P(6, 2)], L, "", 0, -1, "断连对非法")
	eq([XW(), XW(), XW()], L, "", 0, -1, "三张小王非法")
	eq([P(6), P(6, 2), P(6, 3), DW()], L, "", 0, -1, "三张+王非炸弹")
	eq([P(11), P(12, 2), P(13, 3), P(14), P(2, 0)], "7", "", 0, -1, "JQKA2不是顺子")
	eq([P(3), P(3, 2), P(3, 3), P(4), P(4, 2), P(5)], L, "", 0, -1, "333445非法")

func test_can_beat() -> void:
	var L := "2"
	check(E.can_beat([P(5)], [P(3)], L), "单5压单3")
	check(not E.can_beat([P(3)], [P(5)], L), "单3不压单5")
	check(not E.can_beat([P(5)], [P(5, 2)], L), "同点单张不压")
	check(E.can_beat([P(2, 0)], [P(14)], L), "级牌单压A")
	check(E.can_beat([XW()], [P(2, 0)], L), "小王压级牌")
	check(E.can_beat([DW()], [XW()], L), "大王压小王")
	check(E.can_beat([P(9), P(9, 2)], [P(8), P(8, 2)], L), "对9压对8")
	check(not E.can_beat([P(9), P(9, 2)], [P(8)], L), "对子不能压单张")
	check(E.can_beat([P(9), P(9, 2), P(9, 3), P(3), P(3, 2)],
		[P(8), P(8, 2), P(8, 3), P(14), P(14, 2)], L), "三带二比三张组")
	check(E.can_beat([P(4), P(5, 2), P(6, 3), P(7), P(8, 2)],
		[P(14), P(2, 2), P(3, 3), P(4, 3), P(5, 3)], "7"), "45678压A2345")
	check(E.can_beat([P(3)], [], L), "领出恒可")
	check(not E.can_beat([P(3), P(5)], [], L), "非法牌领出不可")
	# 炸弹压制序：4炸<5炸<同花顺(5.5)<6炸<天王炸
	var bomb4 := [P(3), P(3), P(3), P(3)]
	var bomb5 := [P(3), P(3), P(3), P(3), P(3)]
	var bomb6 := [P(3), P(3), P(3), P(3), P(3), P(3)]
	var sflush := [P(3), P(4), P(5), P(6), P(7)]
	var jb := [XW(), DW(), XW(), DW()]
	check(E.can_beat(bomb4, [DW()], L), "4炸压大王单张")
	check(not E.can_beat([DW()], bomb4, L), "单张不压炸弹")
	check(E.can_beat(sflush, bomb4, L), "同花顺压4炸")
	check(not E.can_beat(bomb4, sflush, L), "4炸不压同花顺")
	check(E.can_beat(sflush, bomb5, L), "同花顺压5炸")
	check(not E.can_beat(bomb5, sflush, L), "5炸不压同花顺")
	check(E.can_beat(bomb6, sflush, L), "6炸压同花顺")
	check(E.can_beat(bomb6, bomb5, L), "6炸压5炸")
	check(E.can_beat(jb, bomb6, L), "天王炸最大")
	check(not E.can_beat(bomb6, jb, L), "6炸不压天王炸")
	check(E.can_beat([P(9), P(9), P(9), P(9)], bomb4, L), "同张数炸弹比点数")
	check(E.can_beat([P(4), P(5), P(6), P(7), P(8)], sflush, L), "同花顺比main")
	check(E.can_beat([P(2, 0), P(2, 0), P(2, 0), P(2, 0)],
		[P(14), P(14), P(14), P(14)], L), "级牌4炸压A4炸")
	# compare（含 classify 结果混用）
	check(E.compare([P(9)], [P(8)], L) == 1, "compare 大")
	check(E.compare([P(8)], [P(9)], L) == -1, "compare 小")
	check(E.compare([P(9)], [P(9, 2)], L) == 0, "compare 同大")
	check(E.compare([P(9), P(9, 2)], [P(8)], L) == 0, "compare 不可比")
	check(E.compare(E.classify(bomb4, L), [DW()], L) == 1, "compare 接受classify结果")

func test_sort_and_order() -> void:
	var L := "2"
	var hand := [P(3), DW(), P(2, 1), P(14), P(2, 0), XW(), P(13)]
	check(ranks_of(E.sort_hand(hand, L)) == [0, 0, 2, 2, 14, 13, 3],
		"sort_hand 王>级牌>A>K>3: %s" % str(ranks_of(E.sort_hand(hand, L))))
	# 组内顺序（test_group_hint.py 顺序1-8）
	var g := E.ordered_group([W(), P(14), P(5, 1), P(4), P(3, 2)], L)
	check(ranks_of(g) == [14, 2, 3, 4, 5] and E.is_wild(g[1], L),
		"A2345升序逢人配在2的位置")
	g = E.ordered_group([W(), P(13, 2), P(6), P(6, 2), P(6, 1)], L)
	check(ranks_of(g) == [6, 6, 6, 13, 2] and E.is_wild(g[4], L),
		"三带二三前对后逢人配跟K")
	g = E.ordered_group([P(14), P(13), P(10), P(12), P(11)], L)
	check(ranks_of(g) == [10, 11, 12, 13, 14], "10JQKA升序")
	g = E.ordered_group([P(7, 0), P(3, 0), W(), P(6, 0), P(4, 0)], L)
	check(ranks_of(g) == [3, 4, 2, 6, 7] and E.is_wild(g[2], L),
		"同花顺逢人配在5的位置")
	g = E.ordered_group([P(5), P(3), P(4), P(5, 2), W(), P(3, 2)], L)
	check(ranks_of(g) == [3, 3, 4, 2, 5, 5] and E.is_wild(g[3], L),
		"三连对升序逢人配跟4")
	g = E.ordered_group([P(4), P(3), P(4, 2), P(3, 2), P(4, 3), P(3, 3)], L)
	check(ranks_of(g) == [3, 3, 3, 4, 4, 4], "钢板升序")
	g = E.ordered_group([W(), P(8, 3), P(8, 0), P(8, 2)], L)
	check(g.map(func(c): return E.card_suit_int(c)) == [0, 2, 3, 1]
		and E.is_wild(g[3], L), "炸弹花色序逢人配在后")
	g = E.ordered_group([W(), P(13, 2)], L)
	check(ranks_of(g) == [13, 2], "对子逢人配跟K")
	g = E.ordered_group([P(12), W(), P(13), P(12, 2), P(13, 2)], L)
	check(ranks_of(g) == [13, 13, 2, 12, 12], "KKQQ+逢人配摆KKKQQ")
	g = E.ordered_group([DW(), P(8, 2), DW(), P(8), P(8, 3)], L)
	check(ranks_of(g) == [8, 8, 8, 0, 0], "888+双大王摆三前王后")
	g = E.ordered_group([P(3), P(4, 2), P(5, 3), P(6), W()], L)
	check(ranks_of(g) == [3, 4, 5, 6, 2] and E.is_wild(g[4], L),
		"3456+逢人配摆34567末位")
	g = E.ordered_group([P(8), P(8, 2), W(), P(4), P(4, 2)], L)
	check(ranks_of(g) == [8, 8, 2, 4, 4], "88+44+逢人配摆88844")

func test_group_hand() -> void:
	var L := "2"
	# 理牌1：炸弹不被普通顺子拆走
	var hand := [P(4), P(4, 2), P(4, 3), P(4, 1), P(3, 2), P(5, 3),
		P(6, 2), P(7, 3), P(9), P(9, 2)]
	var g := E.group_hand(hand, L)
	check("bomb" in types_of(g), "理牌保炸弹: %s" % str(types_of(g)))
	check(g.reduce(func(a, x): return a + int(x["count"]), 0) == hand.size(),
		"理牌不丢牌")
	# 理牌2：逢人配补同花顺
	hand = [P(3), P(4), P(6), P(7), W(), P(9), P(9, 2), P(13)]
	check("sflush" in types_of(E.group_hand(hand, L)), "逢人配补同花顺")
	# 理牌3/4/5：钢板/连对/天王炸排前
	hand = [P(3), P(3, 2), P(3, 3), P(4), P(4, 2), P(4, 3), P(14), P(14, 2)]
	check(types_of(E.group_hand(hand, L))[0] == "trioSeq", "钢板成型排前")
	hand = [P(3), P(3, 2), P(4), P(4, 2), P(5), P(5, 2), P(8)]
	check("pairSeq" in types_of(E.group_hand(hand, L)), "连对成型")
	hand = [XW(), DW(), XW(), DW(), P(3), P(3, 2), P(5)]
	g = E.group_hand(hand, L)
	check(types_of(g)[0] == "jokerBomb" and str(g[0]["label"]) == "天王炸",
		"天王炸整组排最前带标签")
	# 理牌6：两组三带二只剩单张
	hand = [P(8), P(8, 2), P(8, 3), P(4), P(4, 2), P(6), P(6, 2), P(6, 3),
		P(11), P(11, 2), P(13)]
	g = E.group_hand(hand, L)
	check(types_of(g).count("full") == 2 and types_of(g).count("single") == 1,
		"两组三带二+单张: %s" % str(types_of(g)))
	# 理牌7：逢人配补炸弹
	hand = [P(3), P(3, 2), P(3, 3), W(), P(9), P(9, 2)]
	check("bomb" in types_of(E.group_hand(hand, L)), "逢人配补炸弹")
	# 同花顺不被小炸弹拆（v2.0.21）
	hand = [P(3), P(4), P(5), P(6), P(7), P(5, 1), P(5, 2), P(5, 3),
		P(9), P(9, 2)]
	g = E.group_hand(hand, L)
	check("sflush" in types_of(g) and "bomb" not in types_of(g),
		"4炸不拆同花顺: %s" % str(types_of(g)))
	hand = [P(3), P(4), P(5), P(6), P(7), P(5, 1), P(5, 2), P(5, 3),
		P(5, 1), P(9)]
	g = E.group_hand(hand, L)
	check("sflush" in types_of(g)
		and g.any(func(x): return str(x["type"]) == "bomb" and int(x["count"]) == 4)
		and types_of(g).find("sflush") < types_of(g).find("bomb"),
		"5炸不拆同花顺剩4炸且同花顺在左")
	hand = [P(3), P(4), P(6), P(7), W(), P(8), P(8, 2), P(8, 3), P(13)]
	g = E.group_hand(hand, L)
	check("sflush" in types_of(g) and "bomb" not in types_of(g),
		"逢人配优先补同花顺不凑4炸")
	hand = [P(3), P(4), P(5), P(6), P(7), P(5, 1), P(5, 2), P(5, 3),
		P(5, 1), P(5, 2), P(9)]
	g = E.group_hand(hand, L)
	check(types_of(g)[0] == "bomb" and int(g[0]["count"]) == 6,
		"6炸优先于同花顺提取")
	# 标签：五炸/三连对/顺子/钢板/三带二/三张，单对无标签
	hand = [P(9), P(9, 1), P(9, 2), P(9, 3), P(9), P(3), P(3, 2), P(13)]
	g = E.group_hand(hand, L)
	check(g.any(func(x): return str(x["label"]) == "五炸"), "五炸标签")
	check(g.all(func(x): return str(x["label"]) != "" or str(x["type"]) in ["single", "pair"]),
		"单张对子无标签")
	hand = [P(3), P(3, 2), P(4), P(4, 2), P(5), P(5, 2)]
	check(str(E.group_hand(hand, L)[0]["label"]) == "连对", "三连对标签为连对(Swift原码)")
	# 27 张随机手牌：不丢牌、每组合法、组内有序（性能打印）
	var rng := RandomNumberGenerator.new()
	rng.seed = 42
	var h27: Array = E.deal(L, rng)[0]
	var t0 := Time.get_ticks_msec()
	g = E.group_hand(h27, L)
	var ms := Time.get_ticks_msec() - t0
	print("group_hand 27张耗时 %d ms，分 %d 组" % [ms, g.size()])
	check(g.reduce(func(a, x): return a + int(x["count"]), 0) == 27,
		"27张理牌不丢牌")
	check(g.all(func(x): return bool(E.classify(x["cards"], L)["valid"])),
		"27张每组合法")
	check(g.all(func(x): return ranks_of(x["cards"]) == ranks_of(E.ordered_group(x["cards"], L))), "27张组内有序")
	var seen := {}
	for x in g:
		for c in x["cards"]:
			seen[int(c["id"])] = true
	check(seen.size() == 27, "27张理牌 id 守恒")

func test_hint() -> void:
	var L := "2"
	# 提示1：最小管牌对9，轮换由小到大，非必要不提示炸弹
	var hand := [P(9), P(9, 2), P(14), P(14, 2), P(3), P(3, 2), P(3, 3),
		P(3, 1), P(6)]
	var advice := E.hint_advice(hand, [P(8), P(8, 2)], L)
	var combos: Array = advice["combos"]
	check(not combos.is_empty()
		and str(E.classify(combos[0], L)["type"]) == "pair"
		and int(E.classify(combos[0], L)["main_rank"]) == 9, "最小管牌对9")
	var mains := combos.filter(func(c): return str(E.classify(c, L)["type"]) == "pair") \
		.map(func(c): return int(E.classify(c, L)["main_rank"]))
	var sorted_mains := mains.duplicate()
	sorted_mains.sort()
	check(mains == sorted_mains, "提示轮换由小到大: %s" % str(mains))
	check(combos.all(func(c): return not bool(E.classify(c, L)["is_bomb"])),
		"非必要不提示炸弹")
	check(ranks_of(E.find_hint(hand, [P(8), P(8, 2)], L, 0)) == [9, 9],
		"find_hint 第0组对9")
	check(E.find_hint(hand, [P(8), P(8, 2)], L, combos.size())
		== combos[0], "find_hint 轮换取模")
	# 提示3：无牌可管
	advice = E.hint_advice([P(3), P(4), P(5)], [DW()], L)
	check(advice["combos"].is_empty() and "不出" in str(advice["pass_advice"]),
		"无牌可管提示不出")
	# 提示4：只有炸弹能管且对手剩1张提示炸弹
	hand = [P(3), P(3, 2), P(3, 3), P(3, 1), P(6), P(7)]
	advice = E.hint_advice(hand, [DW()], L, {"opponent_min_remaining": 1})
	check(not advice["combos"].is_empty()
		and str(E.classify(advice["combos"][0], L)["type"]) == "bomb",
		"残局必要提示炸弹")
	# 提示5：队友正赢快走完提示不出
	advice = E.hint_advice([P(14), P(14, 2), P(9), P(10)], [P(8), P(8, 2)], L,
		{"partner_winning": true, "partner_remaining": 5})
	check(advice["combos"].is_empty() and "队友" in str(advice["pass_advice"]),
		"队友正赢提示不出")
	# 提示6：领出成型优先不提示炸弹
	hand = [P(3), P(4, 2), P(5, 3), P(6), P(7, 2), P(9), P(9, 2), P(9, 3),
		P(9, 1), P(13)]
	advice = E.hint_advice(hand, [], L)
	check(str(E.classify(advice["combos"][0], L)["type"])
		in ["straight", "full", "pairSeq", "trioSeq"], "领出成型组合优先")
	check(advice["combos"].all(func(c): return not bool(E.classify(c, L)["is_bomb"])),
		"领出不提示炸弹")
	# 提示7：对手剩1张不领单张
	advice = E.hint_advice([P(3), P(9), P(9, 2), P(13), P(14)], [], L,
		{"opponent_min_remaining": 1})
	check(str(E.classify(advice["combos"][0], L)["type"]) != "single"
		and "封堵" in str(advice["note"]), "对手剩1张不领单张封堵")
	# 提示8：队友剩2张送最小单张
	advice = E.hint_advice([P(3), P(9), P(9, 2), P(13), P(14), P(6), P(7)],
		[], L, {"partner_remaining": 2})
	check(ranks_of(advice["combos"][0]) == [3] and "队友" in str(advice["note"]),
		"送队友最小单张")
	# 提示9：一手走完优先
	advice = E.hint_advice([P(3), P(3, 2), P(3, 3), P(4), P(4, 2)], [], L)
	check(advice["combos"][0].size() == 5
		and str(E.classify(advice["combos"][0], L)["type"]) == "full",
		"一手走完优先")
	# 提示10：不浪费逢人配
	hand = [P(9), P(9, 2), P(5), W(), P(13), P(12), P(11), P(10), P(6), P(7)]
	advice = E.hint_advice(hand, [P(8), P(8, 2)], L)
	check(advice["combos"][0].all(func(c): return not E.is_wild(c, L)),
		"提示首选不浪费逢人配")
	# 提示11（v2.0.32 截图）：出10选散牌K♣不拆同花顺选J
	hand = [P(10, 0), P(11, 0), P(12, 0), P(13, 0), P(14, 0),
		P(10, 3), P(11, 3), P(12, 3), P(13, 3), P(14, 3),
		P(3), P(3, 2), P(3, 3), W(),
		P(9), P(9, 2), P(6, 1), P(6, 3), XW(), P(13, 2), P(10, 2)]
	advice = E.hint_advice(hand, [P(10, 1)], L)
	combos = advice["combos"]
	check(ranks_of(combos[0]) == [13] and E.card_suit_int(combos[0][0]) == 2,
		"出10提示选散牌K不拆同花顺: %s" % str(combos[0]))
	var single_ranks := combos.filter(
		func(c): return str(E.classify(c, L)["type"]) == "single") \
		.map(func(c): return E.card_rank_int(c[0]))
	check(single_ranks.find(13) < single_ranks.find(11),
		"轮换散牌K在拆同花顺J之前")
	# 提示12：散牌管不上才拆同花顺且拆最小K
	hand = [P(10, 0), P(11, 0), P(12, 0), P(13, 0), P(14, 0),
		P(6), P(6, 2), P(3)]
	advice = E.hint_advice(hand, [P(12, 1)], L)
	check(ranks_of(advice["combos"][0]) == [13], "散牌管不上拆同花顺最小K")
	# 提示13：跟对子整对列不拆三张
	hand = [P(9), P(9, 2), P(10), P(10, 2), P(10, 3), P(3), P(4)]
	advice = E.hint_advice(hand, [P(8), P(8, 2)], L)
	check(ranks_of(advice["combos"][0]) == [9, 9], "跟对8用整对9不拆三张10")
	# 提示14：领出不拆同花顺
	hand = [P(3, 0), P(4, 0), P(5, 0), P(6, 0), P(7, 0), P(9), P(9, 2), P(13)]
	var sf_ids := {}
	for c in hand.slice(0, 5):
		sf_ids[int(c["id"])] = true
	advice = E.hint_advice(hand, [], L)
	check(advice["combos"][0].all(func(c): return not sf_ids.has(int(c["id"]))),
		"领出首选不拆同花顺")
	# 三带二优先带小对不带王对
	hand = [P(8), P(8, 2), P(8, 3), P(4), P(4, 2), DW(), DW(), P(9), P(11, 1)]
	advice = E.hint_advice(hand, [], L)
	var fulls: Array = advice["combos"].filter(
		func(c): return str(E.classify(c, L)["type"]) == "full")
	check(not fulls.is_empty() and fulls[0].all(
		func(c): return str(c["rank"]) != "大王"), "提示三带二不优先带王对")
	# gen_combos 能生成 888+双大王
	hand = [P(8), P(8, 2), P(8, 3), DW(), DW(), P(3), P(5, 1)]
	var gen_ok := false
	for c in E.gen_combos(hand, L):
		if str(E.classify(c, L)["type"]) == "full" and c.filter(func(x): return str(x["rank"]) == "大王").size() == 2:
			gen_ok = true
	check(gen_ok, "gen_combos 生成888+双大王")

func test_suit_sflush() -> void:
	var L := "2"
	var hand := [P(3), P(4), P(5), P(6), P(7), P(9, 1), P(11, 2), P(13, 3)]
	check(E.SUITS.map(func(s): return E.suit_sflush_available(hand, s, L))
		== [true, false, false, false], "仅黑桃有同花顺")
	hand = [P(3, 2), P(4, 2), P(6, 2), P(7, 2), W(), P(9), P(13, 3)]
	check(E.SUITS.map(func(s): return E.suit_sflush_available(hand, s, L))
		== [false, false, true, false], "逢人配补梅花同花顺")
	hand = [P(14, 1), P(3, 1), P(4, 1), P(5, 1), W(), P(9), P(11, 2)]
	check(E.suit_sflush_available(hand, "♥", L), "红桃逢人配作本点凑A2345")
	hand = [P(10, 3), P(11, 3), P(12, 3), P(13, 3), P(14, 3), P(3), P(8, 1)]
	check(E.SUITS.map(func(s): return E.suit_sflush_available(hand, s, L))
		== [false, false, false, true], "方块10JQKA")
	hand = [P(3), P(5, 1), P(8, 2), P(11, 3), P(13), DW(), XW()]
	check(E.SUITS.map(func(s): return E.suit_sflush_available(hand, s, L))
		== [false, false, false, false], "散牌四花色全灰")
	# 多组轮换按 main 升序
	hand = [P(3), P(4), P(5), P(6), P(7), P(8), P(9), P(13, 2)]
	var groups := E.find_suit_sflushes(hand, "♠", L)
	check(groups.size() >= 2
		and int(E.classify(groups[0], L)["main_rank"])
			< int(E.classify(groups[1], L)["main_rank"]),
		"同花顺多组按main升序: %d组" % groups.size())
	check(E.find_suit_sflush(hand, "♠", L, 1) == groups[1], "花色同花顺轮换")
	check(E.find_suit_sflush(hand, "♦", L).is_empty(), "无同花顺返回空")

func test_tribute() -> void:
	var L := "2"
	# 单贡：末游3进A给头游0，末游先出（test_rules_flow.py）
	var hands := [[P(3)], [P(4)], [P(5)], [P(14), P(6)]]
	var plan := E.tribute_plan([0, 1, 2, 3], hands, L)
	check(int(plan["leader"]) == 3 and plan["transfers"].size() == 1
		and int(plan["transfers"][0]["giver"]) == 3
		and int(plan["transfers"][0]["receiver"]) == 0
		and E.card_rank_int(plan["transfers"][0]["gift"]) == 14,
		"单贡末游进A给头游并先出")
	# 双下：大牌给头游小牌给二游，进大牌者先出
	hands = [[P(3)], [P(13), P(6)], [P(5)], [P(14), P(6, 2)]]
	plan = E.tribute_plan([0, 2, 3, 1], hands, L)
	check(plan["transfers"].size() == 2
		and int(plan["transfers"][0]["giver"]) == 3
		and int(plan["transfers"][0]["receiver"]) == 0
		and int(plan["transfers"][1]["giver"]) == 1
		and int(plan["transfers"][1]["receiver"]) == 2
		and int(plan["leader"]) == 3, "双贡大牌给头游小牌给二游")
	# 双下贡牌同大：末游的给头游
	hands = [[P(3)], [P(14), P(6)], [P(5)], [P(14, 2), P(6, 2)]]
	plan = E.tribute_plan([0, 2, 3, 1], hands, L)
	check(int(plan["transfers"][0]["giver"]) == 1
		and int(plan["transfers"][0]["receiver"]) == 0
		and int(plan["leader"]) == 1, "双贡同大末游给头游并先出")
	# 双下抗贡合计两大王
	hands = [[P(3)], [DW(), P(13)], [P(5)], [DW(), P(14)]]
	plan = E.tribute_plan([0, 2, 3, 1], hands, L)
	check(bool(plan["anti_tribute"]) and plan["transfers"].is_empty()
		and int(plan["leader"]) == 0, "双下合计两大王抗贡头游先出")
	# 双下合计一张大王正常双贡（大王是贡牌）
	hands = [[P(3)], [DW(), P(13)], [P(5)], [P(14), P(6)]]
	plan = E.tribute_plan([0, 2, 3, 1], hands, L)
	check(not bool(plan["anti_tribute"]) and plan["transfers"].size() == 2
		and str(plan["transfers"][0]["gift"]["rank"]) == "大王"
		and int(plan["leader"]) == 1, "双下合计一张大王不抗贡")
	# 单贡抗贡两大王
	hands = [[P(3)], [P(4)], [P(5)], [DW(), DW(), P(14)]]
	plan = E.tribute_plan([0, 1, 2, 3], hands, L)
	check(bool(plan["anti_tribute"]) and int(plan["leader"]) == 0,
		"单贡两大王抗贡")
	# 贡牌不进逢人配
	check(E.card_rank_int(E.gift_card([W(), P(13)], L)) == 13, "贡牌除外逢人配")
	# 还贡选牌
	check(E.card_rank_int(E.back_card([P(11), P(4), P(13)], L)) == 4,
		"还贡还≤10最小")
	check(E.card_rank_int(E.back_card([P(11), P(13), P(14)], L)) == 11,
		"无≤10兜底还最小J")
	check(E.card_rank_int(E.back_card([DW(), P(12), W()], L)) == 12,
		"兜底不还王不还逢人配")
	check(E.card_rank_int(E.back_card([P(2, 0), P(11), P(4)], L)) == 4,
		"≤10池按强度取最小级牌不优先")
	# apply_tribute：张数守恒、还贡不还刚收到的牌、入参不被改
	var rng := RandomNumberGenerator.new()
	rng.seed = 7
	hands = E.deal(L, rng)
	var before_ids := {}
	for h in hands:
		for c in h:
			before_ids[int(c["id"])] = true
	var applied := E.apply_tribute(hands, [0, 1, 2, 3], L)
	check(applied["hands"].all(func(h): return h.size() == 27),
		"进贡后各家仍27张")
	var after_ids := {}
	for h in applied["hands"]:
		for c in h:
			after_ids[int(c["id"])] = true
	check(after_ids.size() == 108 and before_ids.keys().all(
		func(id): return after_ids.has(id)), "进贡牌守恒")
	check(hands.all(func(h): return h.size() == 27), "apply_tribute 不改入参")
	# 双下 apply 同样守恒
	applied = E.apply_tribute(hands, [0, 2, 3, 1], L)
	check(applied["hands"].all(func(h): return h.size() == 27),
		"双贡后各家仍27张")

func test_settle_and_flow() -> void:
	# 升级：队友第2/3/4名升3/2/1
	var s := E.settle_round([0, 2, 1, 3], [0, 0], 0)
	check(int(s["up"]) == 3 and bool(s["double_down"])
		and int(s["win_team"]) == 0 and str(s["round_level_rank"]) == "5",
		"双扣升3级打5")
	s = E.settle_round([0, 1, 2, 3], [0, 0], 0)
	check(int(s["up"]) == 2 and str(s["round_level_rank"]) == "4", "队友第3升2级")
	s = E.settle_round([1, 0, 3, 2], [0, 0], 0)
	check(int(s["win_team"]) == 1 and int(s["partner_rank"]) == 3
		and int(s["up"]) == 2, "对方头游队友第3升2")
	s = E.settle_round([0, 1, 3, 2], [0, 0], 0)
	check(int(s["up"]) == 1 and str(s["round_level_rank"]) == "3", "队友末游升1级")
	# 打A：队友非末游整场获胜，末游保级
	s = E.settle_round([0, 1, 2, 3], [12, 5], 0)
	check(bool(s["match_win"]) and int(s["round_level"]) == 14, "打A成功整场获胜")
	s = E.settle_round([0, 1, 3, 2], [12, 5], 0)
	check(not bool(s["match_win"]) and int(s["up"]) == 0
		and int(s["round_level"]) == 14, "打A队友末游保级")
	# 级别封顶A、倍数
	s = E.settle_round([0, 2, 1, 3], [11, 0], 0)
	check(int(s["round_level"]) == 14 and not bool(s["match_win"]),
		"升过A封顶打A")
	check(int(E.settle_round([0, 2, 1, 3], [0, 0], 3)["multiplier"]) == 8,
		"3个炸弹倍数x8")
	check(int(E.settle_round([0, 2, 1, 3], [0, 0], 9)["multiplier"]) == 32,
		"倍数封顶x32")
	# 座位方向：逆时针下家右手边
	check(E.next_seat(0) == 3 and E.prev_seat(0) == 1 and E.partner_seat(0) == 2,
		"下家3上家1对家2")
	check(E.next_alive(0, [3]) == 2, "next_alive 跳过已走完")
	# 红桃3先出取座位小者
	var hands := [[P(4)], [P(3, 1)], [P(3, 1)], [P(5)]]
	check(E.first_leader_hearts3(hands) == 1, "红桃3先出座位小者")
	# 接风：赢家走完全不出对家接风；对家也走完取下家；赢家未走完自己领
	var rl := E.round_leader(0, [0])
	check(int(rl["leader"]) == 2 and bool(rl["is_jiefeng"]), "头游走完对家接风")
	rl = E.round_leader(0, [0, 2])
	check(int(rl["leader"]) == 3 and not bool(rl["is_jiefeng"]),
		"对家也走完下家领出")
	rl = E.round_leader(1, [0])
	check(int(rl["leader"]) == 1 and not bool(rl["is_jiefeng"]), "赢家未走完自己领")
	check(E.passes_needed(0, [0]) == 3 and E.passes_needed(1, [0]) == 2,
		"passes_needed")
	# 局终：双下立即结算剩余按座位补齐；3人走完补末游
	var end := E.check_round_end([0, 2])
	check(bool(end["ended"]) and end["finish_order"] == [0, 2, 1, 3],
		"双下立即结算补齐")
	end = E.check_round_end([0, 1, 2])
	check(bool(end["ended"]) and end["finish_order"] == [0, 1, 2, 3],
		"3人走完补末游")
	check(not bool(E.check_round_end([0, 1])["ended"]), "未双下不结束")

func test_timeout_lead() -> void:
	var L := "2"
	var hand := [P(3), P(3, 1), P(3, 2), P(3, 3), P(9)]
	check(ranks_of(E.timeout_lead(hand, L)) == [9], "超时领出不拆炸弹出单9")
	hand = [P(3), P(3, 1), P(3, 2), P(3, 3)]
	check(E.timeout_lead(hand, L).size() == 4, "只剩炸弹整组领出")
	hand = [P(3), P(4), P(5), P(6), P(7), P(8, 2)]
	check(ranks_of(E.timeout_lead(hand, L)) == [8], "超时领出不拆同花顺")

func test_ai_units() -> void:
	var L := "2"
	# 一手走完
	var hand := [P(3), P(3, 2), P(3, 3), P(4), P(4, 2)]
	check(AI.choose_move(hand, [], L).size() == 5, "AI一手走完")
	# 队友剩2张领最小单张
	hand = [P(3), P(9), P(9, 2), P(13), P(14), P(6), P(7)]
	check(ranks_of(AI.choose_move(hand, [], L,
		{"partner_remaining": 2})) == [3], "AI送队友最小单张")
	# 首出不甩炸弹（有非炸弹可选）
	hand = [P(9), P(9, 2), P(9, 3), P(9, 1), P(3), P(13), P(6), P(7)]
	var move := AI.choose_move(hand, [], L)
	check(not bool(E.classify(move, L)["is_bomb"]), "AI首出不甩炸弹")
	# 队友正赢不压
	hand = [P(14), P(14, 2), P(9), P(10), P(6), P(7)]
	check(AI.choose_move(hand, [P(8), P(8, 2)], L,
		{"partner_winning": true, "partner_remaining": 5}).is_empty(),
		"AI队友正赢不压")
	# 最小管牌
	hand = [P(9), P(9, 2), P(14), P(14, 2), P(6), P(7), P(10), P(11)]
	check(ranks_of(AI.choose_move(hand, [P(8), P(8, 2)], L)) == [9, 9],
		"AI最小管牌对9")
	# 只有炸弹能管：对手不告急忍住，告急才炸
	hand = [P(3), P(3, 2), P(3, 3), P(3, 1), P(6), P(7), P(8), P(9),
		P(10), P(11)]
	check(AI.choose_move(hand, [DW()], L,
		{"opponent_min_remaining": 20}).is_empty(), "AI只有炸弹能管不告急忍住")
	move = AI.choose_move(hand, [DW()], L, {"opponent_min_remaining": 1})
	check(str(E.classify(move, L)["type"]) == "bomb", "AI对手剩1张炸弹封堵")
	# 截图局面：跟单10选散牌K不拆同花顺
	hand = [P(10, 0), P(11, 0), P(12, 0), P(13, 0), P(14, 0),
		P(10, 3), P(11, 3), P(12, 3), P(13, 3), P(14, 3),
		P(3), P(3, 2), P(3, 3), W(),
		P(9), P(9, 2), P(6, 1), P(6, 3), XW(), P(13, 2), P(10, 2)]
	move = AI.choose_move(hand, [P(10, 1)], L)
	check(ranks_of(move) == [13] and E.card_suit_int(move[0]) == 2,
		"AI跟10选散牌K不拆同花顺: %s" % str(move))
	# decide 元信息
	var d := AI.decide(hand, [P(10, 1)], L)
	check(int(d["evaluated"]) > 10 and not d["cards"].is_empty(),
		"decide 枚举候选: %d" % int(d["evaluated"]))
	# 对手剩1张 AI 领出不送单张
	hand = [P(3), P(9), P(9, 2), P(13), P(14), P(6), P(7)]
	move = AI.choose_move(hand, [], L, {"opponent_min_remaining": 1})
	check(str(E.classify(move, L)["type"]) != "single", "AI对手剩1张不领单张")
	# think_ms 采样迭代加深（Swift decide 思考预算口径）
	hand = [P(9), P(9, 2), P(14), P(14, 2), P(6), P(7), P(10), P(11)]
	d = AI.decide(hand, [P(8), P(8, 2)], L, {"think_ms": 150})
	check(int(d["passes"]) >= 1 and int(d["elapsed_ms"]) >= 140
		and ranks_of(d["cards"]) == [9, 9],
		"think_ms采样做满预算: passes=%d elapsed=%d" % [int(d["passes"]), int(d["elapsed_ms"])])
	# context 推导：seat/last_seat/remaining_counts
	hand = [P(14), P(14, 2), P(9), P(10), P(6), P(7)]
	check(AI.choose_move(hand, [P(8), P(8, 2)], L,
		{"seat": 0, "last_seat": 2,
			"remaining_counts": [6, 20, 5, 20]}).is_empty(),
		"context推导队友正赢不压")

func test_ai_simulation() -> void:
	# AI 对 AI 随机多局打完一局：合法性 + 牌数守恒 + 耗时量级
	var levels := ["2", "5", "9", "A"]
	var total_moves := 0
	var total_ms := 0
	var max_ms := 0
	for gi in levels.size():
		var level: String = levels[gi]
		var rng := RandomNumberGenerator.new()
		rng.seed = 1000 + gi * 77
		var hands := E.deal(level, rng)
		var current := E.first_leader_hearts3(hands)
		var finished: Array = []
		var last_seat := -1
		var last_cards: Array = []
		var passes := 0
		var played_ids := {}
		var turns := 0
		var finish_order: Array = []
		while turns < 3000:
			turns += 1
			var prev: Array = last_cards if last_seat != -1 \
				and last_seat != current else []
			var counts := hands.map(func(h): return h.size())
			var t0 := Time.get_ticks_msec()
			var move := AI.choose_move(hands[current], prev, level, {
				"seat": current, "last_seat": last_seat,
				"remaining_counts": counts, "finished": finished})
			var dt := Time.get_ticks_msec() - t0
			total_moves += 1
			total_ms += dt
			max_ms = maxi(max_ms, dt)
			if prev.is_empty():
				check(not move.is_empty(),
					"模拟局%d 领出必须出牌 seat%d" % [gi, current])
			if move.is_empty():
				check(not prev.is_empty(), "模拟局%d 只有跟牌可不出" % gi)
				passes += 1
			else:
				check(bool(E.classify(move, level)["valid"]),
					"模拟局%d 出牌合法 %s" % [gi, str(move)])
				check(E.can_beat(move, prev, level),
					"模拟局%d 出牌能管上家" % gi)
				var hand_ids := {}
				for c in hands[current]:
					hand_ids[int(c["id"])] = true
				check(move.all(func(c): return hand_ids.has(int(c["id"]))),
					"模拟局%d 出牌在手牌内" % gi)
				var move_ids := {}
				for c in move:
					move_ids[int(c["id"])] = true
					check(not played_ids.has(int(c["id"])),
						"模拟局%d 不重复出牌" % gi)
					played_ids[int(c["id"])] = true
				hands[current] = hands[current].filter(
					func(c): return not move_ids.has(int(c["id"])))
				last_seat = current
				last_cards = move
				passes = 0
				if hands[current].is_empty() and not finished.has(current):
					finished.append(current)
			var end := E.check_round_end(finished)
			if bool(end["ended"]):
				finish_order = end["finish_order"]
				break
			if last_seat != -1 and passes >= E.passes_needed(last_seat, finished):
				current = int(E.round_leader(last_seat, finished)["leader"])
				last_seat = -1
				last_cards = []
				passes = 0
			else:
				var nxt := E.next_alive(current, finished)
				if nxt == last_seat and passes > 0:
					nxt = E.next_alive(nxt, finished)
				current = nxt
		check(finish_order.size() == 4,
			"模拟局%d 打完一局 turns=%d finish=%s" % [gi, turns, str(finish_order)])
		var remaining := 0
		var remain_ids := {}
		for h in hands:
			remaining += h.size()
			for c in h:
				remain_ids[int(c["id"])] = true
		check(played_ids.size() + remaining == 108
			and remain_ids.keys().all(func(id): return not played_ids.has(id)),
			"模拟局%d 牌数守恒 played=%d remain=%d" % [gi, played_ids.size(), remaining])
		var s := E.settle_round(finish_order, [0, 0], 0)
		check(int(s["up"]) >= 1 and int(s["up"]) <= 3, "模拟局%d 结算升级" % gi)
		print("模拟局%d level=%s turns=%d finish=%s" % [gi, level, turns, str(finish_order)])
	print("AI决策 %d 次，平均 %.1f ms，最大 %d ms" % [
		total_moves, float(total_ms) / maxi(1, total_moves), max_ms])
