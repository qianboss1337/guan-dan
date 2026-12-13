class_name GuandanEngine
extends RefCounted
## 「一起来掼蛋」规则引擎 + AI 核心（纯逻辑，无场景依赖）。
##
## 逐条移植 iOS Swift 版（Engine.swift 的 Rules/AI + GameState.swift 的
## 进贡/升级/接风/花色同花顺/超时领出），判定细节与 Swift 一致：
##  · 两副牌 108 张；级牌 strength=90，小王 99，大王 100，其余 = 点数
##    （2 在非级牌时最小）；逢人配 = 红桃级牌，万能但不能与王成对；
##  · 牌型 single/pair/trio/full/straight/pairSeq/trioSeq/bomb(4 张以上
##    同点，power=张数)/sflush(power=5.5，介于 5 炸与 6 炸之间)/
##    jokerBomb(power=100)；三带二可带王对（888+双大王合法）；
##  · 顺子/连对/钢板/同花顺 main 按自然点数（A2345 main=5、A23 连对
##    main=3、A2 钢板 main=2，顶张为级牌也不放大）；单/对/三/三带二/
##    炸弹 main 保留级牌强度 90；逢人配多种解释取 main 最大者；
##  · can_beat：炸弹类压非炸弹类，炸弹类先比 power 再比 main，
##    非炸弹类须同 type 同张数再比 main。
##
## 数据约定（与 main.gd 一致）：
##  · 牌 = Dictionary {"rank": "3".."10"/"J"/"Q"/"K"/"A"/"2"/"小王"/"大王",
##    "suit": "♠"/"♥"/"♣"/"♦" 或 ""（王）, "id": int（可选，区分两副牌同牌）}
##    返回的牌都是传入的原 Dictionary（不复制），可按 id 或引用追踪。
##    无 id 时按在手牌中的位置临时区分同牌，返回仍是原 Dictionary。
##  · level_rank 接受 String（"2".."10"/"J"/"Q"/"K"/"A"）或 int（2..14）。
##  · prev（桌面上一手）接受牌数组、classify() 返回的 Dictionary，
##    或空数组/null 表示领出。
##  · classify 返回 Dictionary：{valid, type, name, main_rank, main,
##    power, bomb_power, count, length, is_bomb}；power=bomb_power
##    （非炸弹类为 0，同花顺 5.5，天王炸 100）。非法牌 valid=false。
##  · context（AI/提示局势）Dictionary 键：partner_winning: bool、
##    partner_remaining: int、opponent_min_remaining: int；
##    也可给 seat + last_seat + remaining_counts(Array[4]) + finished
##    自动推导；think_ms: int 见 decide()。
##
## 全部为静态函数。集成建议 preload（全局 class_name 需编辑器导入
## 刷新类缓存后才可用）：const E := preload("res://scripts/engine.gd")
## 后 E.classify(...)。decide/hint/group 可在后台线程调用（分组缓存
## 已加锁），主线程调用时 27 张领出最坏约 0.2-0.3 秒（本地 VM 实测），
## 建议配合 AI 思考呈现放 WorkerThreadPool 或接受该量级。

const LEVELS: Array = [2, 3, 4, 5, 6, 7, 8, 9, 10, 11, 12, 13, 14]
const SUITS: Array = ["♠", "♥", "♣", "♦"] # suit 0♠ 1♥ 2♣ 3♦，与 Swift 一致

static var _group_cache: Dictionary = {}
static var _group_cache_mutex := Mutex.new()

# ---------------------------------------------------------------- 基础换算

## level_rank（String/int）-> 内部点数 2..14（A=14）。非法返回 2。
static func level_to_int(level_rank: Variant) -> int:
	if level_rank is int or level_rank is float:
		return clampi(int(level_rank), 2, 14)
	match str(level_rank):
		"J": return 11
		"Q": return 12
		"K": return 13
		"A": return 14
		_:
			var v := int(str(level_rank))
			return clampi(v, 2, 14) if v >= 2 else 2

## 内部点数 -> rank 文本（2..10/J/Q/K/A）。
static func rank_text(rank: int) -> String:
	match rank:
		11: return "J"
		12: return "Q"
		13: return "K"
		14: return "A"
		_: return str(rank)

static func make_card(rank: String, suit: String, id: int = -1) -> Dictionary:
	var c := {"rank": rank, "suit": suit}
	if id >= 0:
		c["id"] = id
	return c

## 单张牌的内部点数（王为 0）。
static func card_rank_int(card: Dictionary) -> int:
	var r := str(card.get("rank", ""))
	if r == "小王" or r == "大王":
		return 0
	return level_to_int(r)

## 单张牌的内部花色（0♠ 1♥ 2♣ 3♦，王/未知为 -1）。
static func card_suit_int(card: Dictionary) -> int:
	return SUITS.find(str(card.get("suit", "")))

static func is_wild(card: Dictionary, level_rank: Variant) -> bool:
	return card_suit_int(card) == 1 and card_rank_int(card) == level_to_int(level_rank)

## 单张强度：大王 100，小王 99，级牌 90，其余 = 点数。
static func strength(card: Dictionary, level_rank: Variant) -> int:
	var r := str(card.get("rank", ""))
	if r == "大王":
		return 100
	if r == "小王":
		return 99
	var level := level_to_int(level_rank)
	var rank := card_rank_int(card)
	return 90 if rank == level else rank

## 某点数作牌型主牌时的强度：级牌点数 90，其余 = 点数本身。
static func rank_strength(rank: int, level_rank: Variant) -> int:
	return 90 if rank == level_to_int(level_rank) else rank

# 内部牌表示：{id, rank:int(王0), suit:int(王-1), joker:0/1/2, orig}
static func _to_internal(cards: Array) -> Array:
	var out: Array = []
	var seen := {}
	for i in cards.size():
		var c: Dictionary = cards[i]
		var r := str(c.get("rank", ""))
		var joker := 0
		var rank := 0
		var suit := -1
		if r == "小王":
			joker = 1
		elif r == "大王":
			joker = 2
		else:
			rank = level_to_int(r)
			suit = card_suit_int(c)
			if suit < 0:
				suit = 0 # 约定外兜底：普通牌缺花色按 ♠，避免污染同花判定
		var id := int(c.get("id", -(i + 1)))
		if seen.has(id):
			id = -(100000 + i) # 重复 id 兜底，保证手内唯一
		seen[id] = true
		out.append({"id": id, "rank": rank, "suit": suit, "joker": joker, "orig": c})
	return out

static func _origs(internals: Array) -> Array:
	var out: Array = []
	for c in internals:
		out.append(c["orig"])
	return out

static func _is_wild_i(c: Dictionary, level: int) -> bool:
	return int(c["suit"]) == 1 and int(c["rank"]) == level

static func _strength_i(c: Dictionary, level: int) -> int:
	if int(c["joker"]) == 2:
		return 100
	if int(c["joker"]) == 1:
		return 99
	return 90 if int(c["rank"]) == level else int(c["rank"])

static func _rank_strength_i(rank: int, level: int) -> int:
	return 90 if rank == level else rank

static func _face_of_val(v: int) -> int:
	return 14 if v == 1 or v == 14 else v

## 稳定排序（Swift sorted 稳定；GDScript sort_custom 不保证），
## cmp(a, b) 返回 true 表示 a 应排在 b 前。
static func _stable_sorted(arr: Array, cmp: Callable) -> Array:
	if arr.size() <= 1:
		return arr.duplicate()
	var mid := arr.size() / 2
	var left := _stable_sorted(arr.slice(0, mid), cmp)
	var right := _stable_sorted(arr.slice(mid), cmp)
	var out: Array = []
	var i := 0
	var j := 0
	while i < left.size() and j < right.size():
		if cmp.call(right[j], left[i]):
			out.append(right[j])
			j += 1
		else:
			out.append(left[i])
			i += 1
	out.append_array(left.slice(i))
	out.append_array(right.slice(j))
	return out

# ---------------------------------------------------------------- 牌堆/发牌

## 两副牌 108 张，id 0..107。顺序与 Swift makeDeck 一致：每副按花色
## ♠♥♣♦、点数 2..A 生成，最后小王/大王交错追加各两张。
static func make_deck() -> Array:
	var deck: Array = []
	var seq := 0
	for _d in 2:
		for suit in SUITS:
			for r in range(2, 15):
				deck.append({"rank": rank_text(r), "suit": suit, "id": seq})
				seq += 1
	for _d in 2:
		deck.append({"rank": "小王", "suit": "", "id": seq})
		seq += 1
		deck.append({"rank": "大王", "suit": "", "id": seq})
		seq += 1
	return deck

## 真随机洗牌（返回新数组，不改原数组）。传 rng 可复现（测试用），
## 不传用 Godot 全局随机（Fisher-Yates 均匀洗牌）。
static func shuffle_deck(deck: Array, rng: RandomNumberGenerator = null) -> Array:
	var out := deck.duplicate()
	if rng == null:
		out.shuffle()
	else:
		for i in range(out.size() - 1, 0, -1):
			var j := rng.randi_range(0, i)
			var tmp = out[i]
			out[i] = out[j]
			out[j] = tmp
	return out

## shuffle_deck 的别名。
static func shuffle(deck: Array, rng: RandomNumberGenerator = null) -> Array:
	return shuffle_deck(deck, rng)

## 从给定牌堆轮流发四家（i%4，与 Swift startRound 一致），每家 27 张
## 并按 sort_hand 排序。deck 不足 108 张时按现有张数发。
static func deal_from_deck(deck: Array, level_rank: Variant = "2") -> Array:
	var hands: Array = [[], [], [], []]
	for i in deck.size():
		hands[i % 4].append(deck[i])
	for s in 4:
		hands[s] = sort_hand(hands[s], level_rank)
	return hands

## 洗牌 + 发牌：返回四家手牌（各 27 张，已排序）。
static func deal(level_rank: Variant = "2", rng: RandomNumberGenerator = null) -> Array:
	return deal_from_deck(shuffle_deck(make_deck(), rng), level_rank)

# ---------------------------------------------------------------- 牌型判定

## 内部牌型表示（小字典，热路径）：{type, main_rank, count, power,
## is_bomb}；公开 classify 再展开 valid/name/别名字段。
static func _info(type: String, main_rank: int, length: int, power: float, _name: String = "") -> Dictionary:
	return {
		"type": type, "main_rank": main_rank, "count": length,
		"power": power,
		"is_bomb": type == "bomb" or type == "sflush" or type == "jokerBomb",
	}

static func _combo_name(type: String, count: int) -> String:
	match type:
		"single": return "单张"
		"pair": return "对子"
		"trio": return "三张"
		"full": return "三带二"
		"straight": return "顺子"
		"pairSeq": return "连对"
		"trioSeq": return "钢板"
		"sflush": return "同花顺"
		"jokerBomb": return "天王炸"
		"bomb": return "%d 张炸弹" % count
		_: return ""

static func _invalid(count: int) -> Dictionary:
	return {
		"valid": false, "type": "", "name": "",
		"main_rank": 0, "main": 0, "power": 0.0, "bomb_power": 0.0,
		"count": count, "length": count, "is_bomb": false,
	}

## 判定一手牌的牌型（Swift Rules.analyze 逐条移植）。
static func classify(cards: Array, level_rank: Variant) -> Dictionary:
	var info := _classify_i(_to_internal(cards), level_to_int(level_rank))
	if info.is_empty():
		return _invalid(cards.size())
	return {
		"valid": true, "type": info["type"],
		"name": _combo_name(str(info["type"]), int(info["count"])),
		"main_rank": info["main_rank"], "main": info["main_rank"],
		"power": info["power"], "bomb_power": info["power"],
		"count": info["count"], "length": info["count"],
		"is_bomb": info["is_bomb"],
	}

## classify 的别名（与 Swift analyze 同名）。
static func analyze(cards: Array, level_rank: Variant) -> Dictionary:
	return classify(cards, level_rank)

static func is_valid_combo(cards: Array, level_rank: Variant) -> bool:
	return bool(classify(cards, level_rank)["valid"])

static func _classify_i(cards: Array, level: int) -> Dictionary:
	if cards.is_empty():
		return {}
	var n := cards.size()
	var w := 0
	var jokers: Array = []
	var counts := {} # rank -> 张数（非王、非逢人配）
	for c in cards:
		if int(c["suit"]) == 1 and int(c["rank"]) == level:
			w += 1
		elif int(c["joker"]) != 0:
			jokers.append(c)
		else:
			counts[int(c["rank"])] = int(counts.get(int(c["rank"]), 0)) + 1
	var ranks: Array = counts.keys()
	ranks.sort()

	if n == 4 and jokers.size() == 4:
		return _info("jokerBomb", 1000, 4, 100.0, "天王炸")

	# 三带二带王对：5 张含一对同种王也放行三带二判定（v2.1.7）
	var joker_pair := n == 5 and jokers.size() == 2 \
		and int(jokers[0]["joker"]) == int(jokers[1]["joker"])
	if jokers.is_empty() or (n <= 3 and jokers.size() == n) or joker_pair:
		# 炸弹：4 张以上同点（逢人配可加入）；含王不是炸弹
		if n >= 4 and jokers.is_empty():
			if ranks.size() == 1:
				return _info("bomb", _rank_strength_i(int(ranks[0]), level), n, float(n), "%d 张炸弹" % n)
			if ranks.is_empty():
				return _info("bomb", 90, n, float(n), "%d 张炸弹" % n)
		if n == 1:
			return _info("single", _strength_i(cards[0], level), 1, 0.0, "单张")
		if n == 2 and jokers.is_empty():
			if ranks.size() == 1:
				return _info("pair", _rank_strength_i(int(ranks[0]), level), 2, 0.0, "对子")
			if ranks.is_empty():
				return _info("pair", 90, 2, 0.0, "对子")
			if ranks.size() == 2 and w == 1:
				return _info("pair", _rank_strength_i(int(ranks[0]), level), 2, 0.0, "对子")
		if n == 2 and jokers.size() == 2 \
				and int(cards[0]["joker"]) == int(cards[1]["joker"]):
			return _info("pair", 100 if int(cards[0]["joker"]) == 2 else 99, 2, 0.0, "对子")
		if n == 3 and jokers.is_empty():
			if ranks.size() == 1:
				return _info("trio", _rank_strength_i(int(ranks[0]), level), 3, 0.0, "三张")
			if ranks.is_empty():
				return _info("trio", 90, 3, 0.0, "三张")
			if ranks.size() == 2 and w >= 1:
				for r in ranks:
					if int(counts[r]) == 2:
						return _info("trio", _rank_strength_i(int(r), level), 3, 0.0, "三张")
			if ranks.size() == 1 and w == 2:
				return _info("trio", _rank_strength_i(int(ranks[0]), level), 3, 0.0, "三张")
		if n == 5:
			var fh := _fullhouse_main(counts, ranks, w, jokers.size() == 2, level)
			if fh >= 0:
				return _info("full", fh, 5, 0.0, "三带二")
			if jokers.is_empty():
				var st := _straight_info(counts, ranks, w, cards, level)
				if not st.is_empty():
					if bool(st["flush"]):
						return _info("sflush", int(st["main"]), 5, 5.5, "同花顺")
					return _info("straight", int(st["main"]), 5, 0.0, "顺子")
		if n == 6 and jokers.is_empty():
			var ps := _seq_info(counts, ranks, w, 3, 2)
			if ps >= 0:
				return _info("pairSeq", ps, 6, 0.0, "连对")
			var ts := _seq_info(counts, ranks, w, 2, 3)
			if ts >= 0:
				return _info("trioSeq", ts, 6, 0.0, "钢板")
	# 逢人配+王 的对子无效等情形落到这里
	return {}

## 三带二主牌（-1 不成型）。逢人配歧义取 main 最大（88+44+逢人配=88844）。
## joker_pair 时对子组固定王对，逢人配不能代替王。
static func _fullhouse_main(counts: Dictionary, ranks: Array, w: int,
		joker_pair: bool, level: int) -> int:
	var cand: Array = ranks.duplicate()
	if w > 0 and not cand.has(level):
		cand.append(level)
	var best := -1
	var natural_total := 0
	for r in counts:
		natural_total += int(counts[r])
	for a in cand:
		var ca := int(counts.get(a, 0))
		if ca > 3:
			continue
		var need_a := maxi(0, 3 - ca)
		if joker_pair:
			if natural_total + w != 3:
				continue
			if need_a == w:
				best = maxi(best, _rank_strength_i(int(a), level))
			continue
		for b in cand:
			if a == b:
				continue
			var cb := int(counts.get(b, 0))
			if cb > 2:
				continue
			var need_b := maxi(0, 2 - cb)
			if ca + cb + w != 5:
				continue
			if need_a + need_b == w:
				best = maxi(best, _rank_strength_i(int(a), level))
	return best

## 顺子判定：{main, flush} 或 {}。main 自然点数，逢人配歧义取最大，
## 同花顺优先；逢人配视为本花色，其余牌同花即同花顺。
static func _straight_info(counts: Dictionary, ranks: Array, w: int,
		cards: Array, level: int) -> Dictionary:
	for r in counts:
		if int(counts[r]) > 1:
			return {}
	var suits := {}
	for c in cards:
		if not _is_wild_i(c, level):
			suits[int(c["suit"])] = true
	var flush := suits.size() <= 1
	var best := {}
	for s in range(1, 11):
		var faces: Array = []
		for i in 5:
			faces.append(_face_of_val(s + i))
		var ok := true
		var present := 0
		for r in ranks:
			if not faces.has(r):
				ok = false
				break
			present += 1
		if not ok or present + w != 5:
			continue
		var top_val := s + 4
		var main_rank := 14 if top_val == 14 else top_val
		if best.is_empty():
			best = {"main": main_rank, "flush": flush}
		elif flush != bool(best["flush"]):
			if flush:
				best = {"main": main_rank, "flush": flush}
		elif main_rank > int(best["main"]):
			best = {"main": main_rank, "flush": flush}
	return best

## 连对（3 组×2）/钢板（2 组×3）main（-1 不成型）。main 自然点数，
## A 低序列取最高非 A 序列值，逢人配歧义取最大。
static func _seq_info(counts: Dictionary, ranks: Array, w: int,
		groups: int, each: int) -> int:
	var best := -1
	var s := 1
	while s <= 15 - groups:
		var faces: Array = []
		for i in groups:
			faces.append(_face_of_val(s + i))
		var ok := true
		for r in ranks:
			if not faces.has(r):
				ok = false
				break
		var need := 0
		var used := 0
		if ok:
			for f in faces:
				var c := int(counts.get(f, 0))
				used += c
				if c > each:
					ok = false
					break
				need += maxi(0, each - c)
		if ok and used + w == groups * each and need == w:
			var top_val := s + groups - 1
			var mr := top_val if (s == 1 and top_val <= 5) else _face_of_val(top_val)
			best = maxi(best, mr)
		s += 1
	return best

# ---------------------------------------------------------------- 大小比较

## prev 归一化：牌数组 / classify 结果 / 空（领出）-> info 或 {}。
static func _prev_info(prev: Variant, level: int) -> Dictionary:
	if prev == null:
		return {}
	if prev is Dictionary:
		if prev.is_empty() or not bool(prev.get("valid", false)):
			return {}
		return prev
	if prev is Array:
		if prev.is_empty():
			return {}
		return _classify_i(_to_internal(prev), level)
	return {}

static func _can_beat_i(info: Dictionary, last: Dictionary) -> bool:
	if info.is_empty():
		return false
	if last.is_empty():
		return true
	var a_bomb := bool(info["is_bomb"])
	var b_bomb := bool(last["is_bomb"])
	if a_bomb and not b_bomb:
		return true
	if not a_bomb and b_bomb:
		return false
	if a_bomb and b_bomb:
		if float(info["power"]) != float(last["power"]):
			return float(info["power"]) > float(last["power"])
		return int(info["main_rank"]) > int(last["main_rank"])
	if str(info["type"]) != str(last["type"]) \
			or int(info["count"]) != int(last["count"]):
		return false
	return int(info["main_rank"]) > int(last["main_rank"])

## cards 能否压过 prev（prev 空 = 领出，合法恒可）。cards 非法返回 false。
static func can_beat(cards: Array, prev: Variant, level_rank: Variant) -> bool:
	var level := level_to_int(level_rank)
	var info := _classify_i(_to_internal(cards), level)
	if info.is_empty():
		return false
	# prev 非空但非法：视为不可压（调用方不应传入非法桌面牌）
	if prev is Array and not prev.is_empty() and _prev_info(prev, level).is_empty():
		return false
	return _can_beat_i(info, _prev_info(prev, level))

## 两手牌比较：1 = a 压 b，-1 = b 压 a，0 = 同大/不可比/任一非法。
## a、b 可为牌数组或 classify 结果（混用亦可）。
static func compare(a: Variant, b: Variant, level_rank: Variant) -> int:
	var level := level_to_int(level_rank)
	var ia := _prev_info(a, level)
	var ib := _prev_info(b, level)
	if ia.is_empty() or ib.is_empty():
		return 0
	if _can_beat_i(ia, ib):
		return 1
	if _can_beat_i(ib, ia):
		return -1
	return 0

# ---------------------------------------------------------------- 排序/组内顺序

static func _sort_i(hand: Array, level: int) -> Array:
	return _stable_sorted(hand, func(a: Dictionary, b: Dictionary) -> bool:
		var sa := _strength_i(a, level)
		var sb := _strength_i(b, level)
		if sa != sb:
			return sa > sb
		if int(a["suit"]) != int(b["suit"]):
			return int(a["suit"]) < int(b["suit"])
		return int(a["id"]) < int(b["id"]))

## 手牌排序：强度大到小，同强度花色 ♠♥♣♦ 升序（逢人配与级牌同列）。
static func sort_hand(hand: Array, level_rank: Variant) -> Array:
	return _origs(_sort_i(_to_internal(hand), level_to_int(level_rank)))

static func _by_suit_i(cs: Array) -> Array:
	return _stable_sorted(cs, func(a: Dictionary, b: Dictionary) -> bool:
		if int(a["suit"]) != int(b["suit"]):
			return int(a["suit"]) < int(b["suit"])
		return int(a["id"]) < int(b["id"]))

static func _lex_greater(a: Array, b: Array) -> bool:
	for i in mini(a.size(), b.size()):
		if int(a[i]) != int(b[i]):
			return int(a[i]) > int(b[i])
	return a.size() > b.size()

## 组内展示顺序（Swift AI.orderedGroup）：顺子/连对/钢板序列升序、
## 三带二三前对后、逢人配摆在所代表位置；非法组合退回强度排序。
static func ordered_group(cards: Array, level_rank: Variant) -> Array:
	var level := level_to_int(level_rank)
	return _origs(_ordered_i(_to_internal(cards), level))

static func _ordered_i(cards: Array, level: int) -> Array:
	var info := _classify_i(cards, level)
	if info.is_empty():
		return _sort_i(cards, level)
	var wilds: Array = []
	var naturals: Array = []
	for c in cards:
		if _is_wild_i(c, level):
			wilds.append(c)
		else:
			naturals.append(c)
	var ordered: Array = []
	match str(info["type"]):
		"straight", "sflush":
			ordered = _sequence_order(naturals, wilds, 5, 1)
		"pairSeq":
			ordered = _sequence_order(naturals, wilds, 3, 2)
		"trioSeq":
			ordered = _sequence_order(naturals, wilds, 2, 3)
		"full":
			ordered = _full_order(naturals, wilds, level)
		"jokerBomb":
			ordered = _stable_sorted(cards, func(a: Dictionary, b: Dictionary) -> bool:
				if int(a["joker"]) != int(b["joker"]):
					return int(a["joker"]) > int(b["joker"])
				return int(a["id"]) < int(b["id"]))
		"bomb", "pair", "trio":
			ordered = _by_suit_i(naturals) + wilds
		"single":
			ordered = cards.duplicate()
	if ordered.size() != cards.size():
		return _sort_i(cards, level)
	var want := {}
	for c in cards:
		want[int(c["id"])] = true
	for c in ordered:
		if not want.has(int(c["id"])):
			return _sort_i(cards, level)
		want.erase(int(c["id"]))
	return ordered if want.is_empty() else _sort_i(cards, level)

static func _sequence_order(naturals: Array, wilds: Array, groups: int, each: int) -> Array:
	var counts := {}
	for c in naturals:
		if int(c["joker"]) == 0:
			counts[int(c["rank"])] = int(counts.get(int(c["rank"]), 0)) + 1
	var best_out: Array = []
	var best_main := -1
	var s := 1
	while s <= 15 - groups:
		var faces: Array = []
		for i in groups:
			faces.append(_face_of_val(s + i))
		var ok := true
		var need := 0
		var used := 0
		for r in counts:
			if not faces.has(r) or int(counts[r]) > each:
				ok = false
				break
			used += int(counts[r])
		if ok:
			for f in faces:
				need += maxi(0, each - int(counts.get(f, 0)))
		if ok and used + wilds.size() == groups * each and need == wilds.size():
			var top_val := s + groups - 1
			var main_rank := top_val if (s == 1 and top_val <= 5) else _face_of_val(top_val)
			if main_rank > best_main:
				var out: Array = []
				var wi := 0
				for f in faces:
					var cs: Array = []
					for c in naturals:
						if int(c["rank"]) == int(f):
							cs.append(c)
					cs = _by_suit_i(cs)
					out.append_array(cs)
					for _k in range(each - cs.size()):
						out.append(wilds[wi])
						wi += 1
				best_out = out
				best_main = main_rank
		s += 1
	return best_out

static func _full_order(naturals: Array, wilds: Array, level: int) -> Array:
	var counts := {}
	var joker_pair: Array = []
	for c in naturals:
		if int(c["joker"]) != 0:
			joker_pair.append(c)
		else:
			counts[int(c["rank"])] = int(counts.get(int(c["rank"]), 0)) + 1
	var ranks: Array = counts.keys()
	ranks.sort()
	var cand_a: Array = ranks.duplicate()
	if not wilds.is_empty() and not cand_a.has(level):
		cand_a.append(level)
	var cand_b: Array = cand_a.duplicate()
	if wilds.size() >= 2:
		cand_b.append(-1) # 对子组是两张逢人配
	var has_joker_pair := joker_pair.size() == 2 \
		and int(joker_pair[0]["joker"]) == int(joker_pair[1]["joker"])
	if has_joker_pair:
		cand_b.append(-2) # 对子组是王对
	var best := {}
	for a in cand_a:
		for b in cand_b:
			if a == b:
				continue
			var ca := int(counts.get(a, 0))
			var cb := int(counts.get(b, 0)) if int(b) >= 0 else 0
			if ca > 3 or cb > 2:
				continue
			var joker_cards := 2 if int(b) == -2 else 0
			if ca + cb + wilds.size() + joker_cards != 5:
				continue
			var need_a := maxi(0, 3 - ca)
			var need_b := maxi(0, 2 - cb) if int(b) >= 0 else (2 if int(b) == -1 else 0)
			if need_a + need_b != wilds.size():
				continue
			var score := [_rank_strength_i(int(a), level), ca, cb]
			if best.is_empty() or _lex_greater(score, best["score"]):
				best = {"score": score, "a": int(a), "b": int(b), "need_a": need_a}
	if best.is_empty():
		return []
	var out: Array = []
	var trio_cs: Array = []
	for c in naturals:
		if int(c["rank"]) == int(best["a"]):
			trio_cs.append(c)
	out.append_array(_by_suit_i(trio_cs))
	out.append_array(wilds.slice(0, int(best["need_a"])))
	if int(best["b"]) >= 0:
		var pair_cs: Array = []
		for c in naturals:
			if int(c["rank"]) == int(best["b"]):
				pair_cs.append(c)
		out.append_array(_by_suit_i(pair_cs))
	elif int(best["b"]) == -2:
		out.append_array(joker_pair)
	out.append_array(wilds.slice(int(best["need_a"])))
	return out

# ---------------------------------------------------------------- 组合生成

## 生成手牌中所有值得考虑的组合（Swift AI.genCombos 移植）：单/对/三/
## 三带二（含带王对）/顺子（含同花顺）/连对/钢板/各种张数炸弹/天王炸，
## 逢人配可补任何缺口（王除外）。每组已按 ordered_group 排好。
static func gen_combos(hand: Array, level_rank: Variant) -> Array:
	var level := level_to_int(level_rank)
	var out: Array = []
	for entry in _gen_combos_i(_to_internal(hand), level, {}):
		out.append(_origs(_ordered_i(entry["cards"], level)))
	return out

## 返回 [{cards, info}]，info 为生成时已算好的牌型（免重复 classify）。
## prefer: id -> 拆损档位，同点数优先取档位小的牌（散牌优先于成型
## 组合里的牌，保证散牌候选真的生成出来，v2.0.32 提示不拆同花顺）。
static func _gen_combos_i(hand: Array, level: int, prefer: Dictionary) -> Array:
	var combos: Array = []
	var seen := {}
	var add := func(cs: Array) -> void:
		if cs.is_empty():
			return
		var ids: Array = []
		for c in cs:
			ids.append(int(c["id"]))
		ids.sort()
		var key := str(ids)
		if seen.has(key):
			return
		var info := _classify_i(cs, level)
		if info.is_empty():
			return
		seen[key] = true
		combos.append({"cards": cs, "info": info})

	var wilds: Array = []
	var jokers: Array = []
	var by_rank := {}
	for c in hand:
		if _is_wild_i(c, level):
			wilds.append(c)
		elif int(c["joker"]) != 0:
			jokers.append(c)
		else:
			var r := int(c["rank"])
			if not by_rank.has(r):
				by_rank[r] = []
			by_rank[r].append(c)
	for r in by_rank.keys():
		by_rank[r] = _stable_sorted(by_rank[r],
			func(a: Dictionary, b: Dictionary) -> bool:
				var pa := int(prefer.get(int(a["id"]), 0))
				var pb := int(prefer.get(int(b["id"]), 0))
				if pa != pb:
					return pa < pb
				if int(a["suit"]) != int(b["suit"]):
					return int(a["suit"]) < int(b["suit"])
				return int(a["id"]) < int(b["id"]))
	var ranks: Array = by_rank.keys()
	ranks.sort()

	# 单张：每种牌一张代表
	for r in ranks:
		add.call([by_rank[r][0]])
	if not wilds.is_empty():
		add.call([wilds[0]])
	for j in [1, 2]:
		for c in jokers:
			if int(c["joker"]) == j:
				add.call([c])
				break

	# 对子 / 三张（含逢人配补齐）
	for r in ranks:
		var cs: Array = by_rank[r]
		if cs.size() >= 2:
			add.call(cs.slice(0, 2))
		if cs.size() >= 3:
			add.call(cs.slice(0, 3))
		if not wilds.is_empty() and cs.size() == 1:
			add.call([cs[0], wilds[0]])
		if not wilds.is_empty() and cs.size() == 2:
			add.call([cs[0], cs[1], wilds[0]])
		if wilds.size() >= 2 and cs.size() == 1:
			add.call([cs[0], wilds[0], wilds[1]])
	for j in [1, 2]:
		var js: Array = []
		for c in jokers:
			if int(c["joker"]) == j:
				js.append(c)
		if js.size() >= 2:
			add.call(js.slice(0, 2))
	if wilds.size() >= 2:
		add.call([wilds[0], wilds[1]])
	if jokers.size() == 4:
		add.call(jokers.duplicate())

	# 炸弹：各种张数（自然牌 + 可选逢人配），跟牌能用最小的炸弹压
	for r in ranks:
		var cs: Array = by_rank[r]
		for use_wild in range(0, wilds.size() + 1):
			for natural in range(1, cs.size() + 1):
				if natural + use_wild >= 4 and (cs.size() >= 4 or use_wild > 0):
					add.call(cs.slice(0, natural) + wilds.slice(0, use_wild))

	# 三带二：三张组 × 对子组；对子组可为两张逢人配或一对同种王
	var trio_parts: Array = []
	var pair_parts: Array = []
	for r in ranks:
		var cs: Array = by_rank[r]
		if cs.size() >= 3:
			trio_parts.append({"rank": int(r), "natural": cs.slice(0, 3), "wild": 0})
		if cs.size() == 2 and not wilds.is_empty():
			trio_parts.append({"rank": int(r), "natural": cs.duplicate(), "wild": 1})
		if cs.size() == 1 and wilds.size() >= 2:
			trio_parts.append({"rank": int(r), "natural": cs.duplicate(), "wild": 2})
		if cs.size() >= 2:
			pair_parts.append({"rank": int(r), "natural": cs.slice(0, 2), "wild": 0})
		if cs.size() == 1 and not wilds.is_empty():
			pair_parts.append({"rank": int(r), "natural": cs.duplicate(), "wild": 1})
	if wilds.size() >= 2:
		pair_parts.append({"rank": -1, "natural": [], "wild": 2})
	for j in [1, 2]:
		var js: Array = []
		for c in jokers:
			if int(c["joker"]) == j:
				js.append(c)
		if js.size() >= 2:
			pair_parts.append({"rank": -1 - j, "natural": js.slice(0, 2), "wild": 0})
	for t in trio_parts:
		for p in pair_parts:
			if int(t["rank"]) == int(p["rank"]):
				continue
			var need_wild := int(t["wild"]) + int(p["wild"])
			if need_wild > wilds.size():
				continue
			add.call(t["natural"] + p["natural"] + wilds.slice(0, need_wild))

	# 顺子：逐窗口先按花色尝试（凑同花顺，异花色牌留手里），再通用顺子
	for s in range(1, 11):
		var faces: Array = []
		for i in 5:
			faces.append(_face_of_val(s + i))
		for suit in 4:
			var pick: Array = []
			var missing := 0
			for f in faces:
				var found: Dictionary = {}
				for c in by_rank.get(f, []):
					if int(c["suit"]) == suit:
						found = c
						break
				if not found.is_empty():
					pick.append(found)
				else:
					missing += 1
			if missing <= wilds.size():
				add.call(pick + wilds.slice(0, missing))
		var pick2: Array = []
		var missing2 := 0
		for f in faces:
			var cs: Array = by_rank.get(f, [])
			if not cs.is_empty():
				pick2.append(cs[0])
			else:
				missing2 += 1
		if missing2 <= wilds.size():
			add.call(pick2 + wilds.slice(0, missing2))

	# 连对 / 钢板：逐窗口每点取所需张数，缺口逢人配补
	for spec in [[3, 2], [2, 3]]:
		var groups := int(spec[0])
		var each := int(spec[1])
		var s := 1
		while s <= 15 - groups:
			var faces: Array = []
			for i in groups:
				faces.append(_face_of_val(s + i))
			var pick: Array = []
			var need := 0
			for f in faces:
				var cs: Array = by_rank.get(f, [])
				var take := mini(each, cs.size())
				pick.append_array(cs.slice(0, take))
				need += each - take
			if need <= wilds.size():
				add.call(pick + wilds.slice(0, need))
			s += 1
	return combos

# ---------------------------------------------------------------- 一键理牌

static func _group_score(cards: Array, info: Dictionary) -> int:
	var weight := 1000
	match str(info["type"]):
		"jokerBomb": weight = 10000
		"bomb": weight = 8000 + mini(cards.size(), 12) * 100
		"sflush": weight = 8550
		"trioSeq": weight = 7000
		"pairSeq": weight = 6000
		"full": weight = 5000
		"straight": weight = 4000
		"trio": weight = 3000
		"pair": weight = 2000
		"single": weight = 1000
	return weight * 100 + cards.size() * 100 + mini(int(info["main_rank"]), 100)

## 理牌列标签（TableView.groupTag）：单张/对子无标签（""），炸弹红
## 「炸弹/五炸…十炸」（11 张以上同 Swift 回到「炸弹」）、同花顺、
## 钢板、连对（三连对 cn[3] 为空故只写「连对」，四连对起带数字，
## 与 Swift groupTag 原码一致）、顺子、三带二、三张、天王炸。
static func group_label(info: Dictionary, count: int) -> String:
	if info.is_empty() or str(info.get("type", "")).is_empty():
		return ""
	var cn := ["", "", "", "", "四", "五", "六", "七", "八", "九", "十"]
	match str(info["type"]):
		"jokerBomb":
			return "天王炸"
		"bomb":
			return cn[count] + "炸" if count >= 5 and count < cn.size() else "炸弹"
		"sflush":
			return "同花顺"
		"straight":
			return "顺子"
		"trioSeq":
			return "钢板"
		"pairSeq":
			var pairs := count / 2
			return cn[pairs] + "连对" if pairs >= 3 and pairs < cn.size() else "连对"
		"full":
			return "三带二"
		"trio":
			return "三张"
		_:
			return ""

## 一键理牌：返回列数组，每列 {cards, label, type, name, main_rank,
## power, count, is_bomb}，强组合在左、单张在右，组内已排序。
## 提取优先级（v2.0.21）：天王炸 → 6+ 炸 → 同花顺 → 5 炸 → 4 炸 →
## 钢板 → 三连对 → 顺子 → 三带二 → 三张 → 对子 → 单张。
static func group_hand(hand: Array, level_rank: Variant) -> Array:
	var level := level_to_int(level_rank)
	var out: Array = []
	for g in _group_cards_i(_to_internal(hand), level):
		var info := _classify_i(g, level)
		out.append({
			"cards": _origs(g),
			"label": group_label(info, g.size()),
			"type": str(info.get("type", "")),
			"name": _combo_name(str(info.get("type", "")), g.size()),
			"main_rank": int(info.get("main_rank", 0)),
			"power": float(info.get("power", 0.0)),
			"count": g.size(),
			"is_bomb": bool(info.get("is_bomb", false)),
		})
	return out

static func _group_cards_i(hand: Array, level: int) -> Array:
	if hand.is_empty():
		return []
	var stages: Array = [
		["jokerBomb", 4, 4], ["bomb", 6, 12], ["sflush", 5, 5],
		["bomb", 5, 5], ["bomb", 4, 4], ["trioSeq", 6, 6],
		["pairSeq", 6, 6], ["straight", 5, 5], ["full", 5, 5],
		["trio", 3, 3], ["pair", 2, 2], ["single", 1, 1],
	]
	var pool: Array = hand.duplicate()
	var groups: Array = []
	# 与 Swift 等价的优化：牌池不变时不重复生成组合（Swift 每阶段
	# 都重新 genCombos，同一牌池结果相同）；提取一组后才重新生成。
	var combos := _gen_combos_i(pool, level, {})
	for stage in stages:
		while not pool.is_empty():
			var best: Array = []
			var best_info := {}
			var best_wilds := 0
			var best_score := -1
			for entry in combos:
				var cs: Array = entry["cards"]
				var info: Dictionary = entry["info"]
				if str(info["type"]) != str(stage[0]) \
						or cs.size() < int(stage[1]) or cs.size() > int(stage[2]):
					continue
				var wilds := 0
				for c in cs:
					if _is_wild_i(c, level):
						wilds += 1
				var score := _group_score(cs, info)
				if not best.is_empty():
					if score < best_score:
						continue
					if score == best_score and wilds >= best_wilds:
						continue
				best = cs
				best_info = info
				best_wilds = wilds
				best_score = score
			if best.is_empty():
				break
			groups.append(_ordered_i(best, level))
			var ids := {}
			for c in best:
				ids[int(c["id"])] = true
			pool = pool.filter(func(c: Dictionary) -> bool:
				return not ids.has(int(c["id"])))
			if not pool.is_empty():
				combos = _gen_combos_i(pool, level, {})
	for c in pool:
		groups.append([c])
	# 成列排序：评分降序（稳定，强组合在左）
	var scored: Array = []
	for g in groups:
		scored.append({"g": g, "score": _group_score(g, _classify_i(g, level))})
	scored = _stable_sorted(scored, func(a: Dictionary, b: Dictionary) -> bool:
		return int(a["score"]) > int(b["score"]))
	return scored.map(func(x: Dictionary) -> Array: return x["g"])

# ---------------------------------------------------------------- 代价评估

static func _break_tier(type: String, count: int) -> int:
	match type:
		"jokerBomb": return 6000
		"sflush": return 5500
		"bomb": return 4500 + count * 100
		"trioSeq": return 3500
		"pairSeq": return 3000
		"straight": return 2500
		"full": return 2000
		"trio": return 1000
		"pair": return 600
		_: return 0

## 理牌分组的拆损档位（带缓存）：
## {groups: [{ids, count, tier, type}], by_id: {牌id: 组下标}}
static func _grouped_tiers(hand: Array, level: int) -> Dictionary:
	var sigs: Array = []
	for c in hand:
		sigs.append("%d:%d:%d:%d" % [int(c["id"]), int(c["rank"]),
			int(c["suit"]), int(c["joker"])])
	sigs.sort()
	var key := str(level) + "|" + ",".join(PackedStringArray(sigs))
	_group_cache_mutex.lock()
	var hit: Dictionary = _group_cache.get(key, {})
	_group_cache_mutex.unlock()
	if not hit.is_empty():
		return hit
	var groups: Array = []
	var by_id := {}
	for g in _group_cards_i(hand, level):
		var info := _classify_i(g, level)
		var ids := {}
		for c in g:
			ids[int(c["id"])] = true
			by_id[int(c["id"])] = groups.size()
		groups.append({
			"ids": ids, "count": g.size(),
			"tier": _break_tier(str(info.get("type", "")), g.size()),
			"type": str(info.get("type", "")),
		})
	var out := {"groups": groups, "by_id": by_id}
	_group_cache_mutex.lock()
	if _group_cache.size() > 64:
		_group_cache.clear()
	_group_cache[key] = out
	_group_cache_mutex.unlock()
	return out

## 拆牌代价（v2.0.32）：候选部分动了某个成型组合列就按组合价值罚分；
## 整组出/整组拼组/散牌不罚。逢人配另计小价；三带二带王对计大价。
static func _break_penalty(cards: Array, grouped: Dictionary,
		info: Dictionary, level: int) -> int:
	var by_id: Dictionary = grouped["by_id"]
	var taken := {}
	for c in cards:
		var gi := int(by_id.get(int(c["id"]), -1))
		if gi >= 0:
			taken[gi] = int(taken.get(gi, 0)) + 1
	var penalty := 0
	for gi in taken:
		var g: Dictionary = grouped["groups"][gi]
		if int(g["count"]) > 1 and int(taken[gi]) < int(g["count"]):
			penalty += int(g["tier"])
	var wild_used := 0
	var joker_used := 0
	for c in cards:
		if _is_wild_i(c, level):
			wild_used += 1
		if int(c["joker"]) != 0:
			joker_used += 1
	var structured := str(info["type"]) in ["full", "straight", "pairSeq", "trioSeq", "sflush"]
	penalty += wild_used * (40 if structured else 120)
	if str(info["type"]) == "full":
		penalty += joker_used * 3000
	return penalty

static func _follow_cost(cards: Array, grouped: Dictionary,
		info: Dictionary, level: int) -> int:
	if bool(info["is_bomb"]):
		return 100000 + int(float(info["power"]) * 1000.0) + int(info["main_rank"])
	return int(info["main_rank"]) * 20 + cards.size() * 2 \
		+ _break_penalty(cards, grouped, info, level)

static func _lead_score(cards: Array, grouped: Dictionary,
		info: Dictionary, level: int) -> int:
	if bool(info["is_bomb"]):
		return 100000 + int(float(info["power"]) * 1000.0) + int(info["main_rank"])
	var pref := 5
	match str(info["type"]):
		"full", "pairSeq", "trioSeq": pref = 0
		"straight": pref = 1
		"trio": pref = 2
		"pair": pref = 3
		"single": pref = 4
	return pref * 10000 + int(info["main_rank"]) * 20 - cards.size() * 15 \
		+ _break_penalty(cards, grouped, info, level) * 3

## 候选组合 + 理牌分组：{cands: [{cards, info}], grouped}
static func _candidates_i(hand: Array, level: int) -> Dictionary:
	var grouped := _grouped_tiers(hand, level)
	var prefer := {}
	for g in grouped["groups"]:
		for id in g["ids"]:
			prefer[id] = int(g["tier"])
	return {"cands": _gen_combos_i(hand, level, prefer), "grouped": grouped}

static func _best_by_cost(cands: Array, grouped: Dictionary, level: int,
		lead: bool) -> Dictionary:
	var best := {}
	var best_cost := 0
	for c in cands:
		var cost := _lead_score(c["cards"], grouped, c["info"], level) if lead \
			else _follow_cost(c["cards"], grouped, c["info"], level)
		if best.is_empty() or cost < best_cost:
			best = c
			best_cost = cost
	return best

static func _dedup_sorted(cands: Array, grouped: Dictionary, level: int,
		lead: bool, extra: Callable = Callable()) -> Array:
	var scored: Array = []
	for c in cands:
		var score := _lead_score(c["cards"], grouped, c["info"], level) if lead \
			else _follow_cost(c["cards"], grouped, c["info"], level)
		if extra.is_valid():
			score += int(extra.call(c))
		scored.append({"cand": c, "score": score})
	scored = _stable_sorted(scored, func(a: Dictionary, b: Dictionary) -> bool:
		return int(a["score"]) < int(b["score"]))
	var out: Array = []
	var seen := {}
	for s in scored:
		var info: Dictionary = s["cand"]["info"]
		var sig := "%s|%d|%d|%s" % [str(info["type"]), int(info["main_rank"]),
			int(info["count"]), str(float(info["power"]))]
		if seen.has(sig):
			continue
		seen[sig] = true
		out.append(s["cand"]["cards"])
		if out.size() >= 40:
			break
	return out

# ---------------------------------------------------------------- 局势上下文

## context 归一化：{partner_winning, partner_remaining,
## opponent_min_remaining, think_ms}。支持 seat/last_seat/
## remaining_counts/finished 推导，及 camelCase 键别名。
static func _parse_context(context: Dictionary) -> Dictionary:
	var partner_winning := bool(context.get("partner_winning",
		context.get("partnerWinning", false)))
	var partner_remaining := int(context.get("partner_remaining",
		context.get("partnerRemaining", 27)))
	var opponent_min := int(context.get("opponent_min_remaining",
		context.get("opponentMinRemaining", 27)))
	if context.has("seat") and context.has("remaining_counts"):
		var seat := int(context["seat"])
		var counts: Array = context["remaining_counts"]
		var finished: Array = context.get("finished", [])
		if counts.size() == 4:
			var partner := (seat + 2) % 4
			partner_remaining = 0 if finished.has(partner) else int(counts[partner])
			var opp: Array = []
			for s in [(seat + 1) % 4, (seat + 3) % 4]:
				if not finished.has(s):
					opp.append(int(counts[s]))
			opponent_min = int(opp.min()) if not opp.is_empty() else 27
		if context.has("last_seat"):
			partner_winning = int(context["last_seat"]) == (seat + 2) % 4
	return {
		"partner_winning": partner_winning,
		"partner_remaining": partner_remaining,
		"opponent_min_remaining": opponent_min,
		"think_ms": int(context.get("think_ms", context.get("thinkMs", 0))),
	}

# ---------------------------------------------------------------- 领出/跟牌

static func _find_lead_i(hand: Array, level: int, partner_remaining: int) -> Array:
	var res := _candidates_i(hand, level)
	if res["cands"].is_empty():
		return [hand[0]] if not hand.is_empty() else []
	return _lead_from(res["cands"], res["grouped"], hand.size(), level,
		partner_remaining)

static func _lead_from(cands: Array, grouped: Dictionary, hand_size: int,
		level: int, partner_remaining: int) -> Array:
	var finishing := cands.filter(func(c: Dictionary) -> bool:
		return c["cards"].size() == hand_size)
	if not finishing.is_empty():
		return _best_by_cost(finishing, grouped, level, false)["cards"]
	if partner_remaining > 0 and partner_remaining <= 2:
		var singles := cands.filter(func(c: Dictionary) -> bool:
			return str(c["info"]["type"]) == "single")
		if not singles.is_empty():
			return _best_by_cost(singles, grouped, level, false)["cards"]
	var non_bomb := cands.filter(func(c: Dictionary) -> bool:
		return not bool(c["info"]["is_bomb"]))
	var pool := non_bomb if not non_bomb.is_empty() else cands
	return _best_by_cost(pool, grouped, level, true)["cards"]

## AI 领出（Swift AI.findLead）：一手走完优先；队友剩 ≤2 张出最小
## 单张送队友；否则成型组合优先、少拆炸弹，不轻易领炸弹。
static func find_lead(hand: Array, level_rank: Variant,
		partner_remaining: int = 27) -> Array:
	var level := level_to_int(level_rank)
	return _origs(_ordered_i(_find_lead_i(_to_internal(hand), level,
		partner_remaining), level))

static func _find_follow_i(hand: Array, last: Dictionary, level: int,
		partner_winning: bool, partner_remaining: int,
		opponent_min: int) -> Array:
	var res := _candidates_i(hand, level)
	return _follow_from(res["cands"], res["grouped"], hand.size(), last,
		level, partner_winning, partner_remaining, opponent_min)

static func _follow_from(all_cands: Array, grouped: Dictionary,
		hand_size: int, last: Dictionary, level: int,
		partner_winning: bool, partner_remaining: int,
		opponent_min: int) -> Array:
	var cands: Array = all_cands.filter(func(c: Dictionary) -> bool:
		return _can_beat_i(c["info"], last))
	if cands.is_empty():
		return []
	var finishing := cands.filter(func(c: Dictionary) -> bool:
		return c["cards"].size() == hand_size)
	if not finishing.is_empty():
		return _best_by_cost(finishing, grouped, level, false)["cards"]
	if partner_winning:
		if partner_remaining <= 10:
			return []
		if hand_size > 6:
			return []
		var cheap := cands.filter(func(c: Dictionary) -> bool:
			return not bool(c["info"]["is_bomb"]))
		if cheap.is_empty():
			return []
		return _best_by_cost(cheap, grouped, level, false)["cards"]
	var non_bomb := cands.filter(func(c: Dictionary) -> bool:
		return not bool(c["info"]["is_bomb"]))
	if not non_bomb.is_empty():
		var best := _best_by_cost(non_bomb, grouped, level, false)
		# 桌面不大却只能甩级牌/王、自己手牌还多、对手不告急：忍住
		if int(best["info"]["main_rank"]) >= 90 and int(last["main_rank"]) < 60 \
				and hand_size > 10 and opponent_min > 5:
			return []
		return best["cards"]
	# 只有炸弹能压：值得才炸
	var worth := opponent_min <= 2 or hand_size <= 6 \
		or (bool(last["is_bomb"]) and opponent_min <= 4)
	if not worth:
		return []
	return _best_by_cost(cands, grouped, level, false)["cards"]

## AI 跟牌（Swift AI.findFollow）：空数组 = 不出。队友正赢且牌不多
## 不压队友；有非炸弹用最小的压；只有炸弹能压时残局/手牌少才炸。
static func find_follow(hand: Array, prev: Variant, level_rank: Variant,
		context: Dictionary = {}) -> Array:
	var level := level_to_int(level_rank)
	var last := _prev_info(prev, level)
	if last.is_empty():
		return find_lead(hand, level_rank,
			int(_parse_context(context)["partner_remaining"]))
	var ctx := _parse_context(context)
	var picked := _find_follow_i(_to_internal(hand), last, level,
		bool(ctx["partner_winning"]), int(ctx["partner_remaining"]),
		int(ctx["opponent_min_remaining"]))
	return _origs(_ordered_i(picked, level)) if not picked.is_empty() else []

# ---------------------------------------------------------------- 提示

static func _hint_i(hand: Array, last: Dictionary, level: int) -> Array:
	var res := _candidates_i(hand, level)
	var cands: Array = res["cands"]
	if not last.is_empty():
		cands = cands.filter(func(c: Dictionary) -> bool:
			return _can_beat_i(c["info"], last))
	if cands.is_empty():
		return []
	return _dedup_sorted(cands, res["grouped"], level, last.is_empty())

## 可出组合列表由小到大（Swift AI.hint）：prev 空为领出建议，
## 否则只列能压过 prev 的（炸弹类垫底）。每组已排序。
static func hint_list(hand: Array, prev: Variant, level_rank: Variant) -> Array:
	var level := level_to_int(level_rank)
	var out: Array = []
	for cs in _hint_i(_to_internal(hand), _prev_info(prev, level), level):
		out.append(_origs(_ordered_i(cs, level)))
	return out

static func _hint_advice_i(hand: Array, last: Dictionary, level: int,
		partner_winning: bool, partner_remaining: int,
		opponent_min: int) -> Dictionary:
	var advice := {"combos": [], "pass_advice": "", "note": ""}
	var res := _candidates_i(hand, level)
	var all_cands: Array = res["cands"]
	var grouped: Dictionary = res["grouped"]
	if all_cands.is_empty():
		return advice
	var finishing := all_cands.filter(func(c: Dictionary) -> bool:
		return c["cards"].size() == hand.size() \
			and (last.is_empty() or _can_beat_i(c["info"], last)))

	if not last.is_empty():
		var beatable := all_cands.filter(func(c: Dictionary) -> bool:
			return _can_beat_i(c["info"], last))
		if beatable.is_empty():
			advice["pass_advice"] = "没有能管住的牌，建议点「不出」"
			return advice
		if finishing.is_empty() and partner_winning \
				and partner_remaining <= 10 and partner_remaining > 0:
			advice["pass_advice"] = "队友正赢，建议点「不出」让队友走"
			return advice
		var non_bomb := beatable.filter(func(c: Dictionary) -> bool:
			return not bool(c["info"]["is_bomb"]))
		var bomb_necessary := non_bomb.is_empty() or opponent_min <= 2 \
			or hand.size() <= 6 \
			or (bool(last["is_bomb"]) and opponent_min <= 4)
		var pool := beatable if bomb_necessary else non_bomb
		advice["combos"] = _dedup_sorted(pool, grouped, level, false)
		if opponent_min <= 2 and not advice["combos"].is_empty():
			advice["note"] = "对手只剩 %d 张，封堵！" % opponent_min
	else:
		if not finishing.is_empty():
			advice["combos"] = _dedup_sorted(finishing, grouped, level, false)
			advice["note"] = "可以一手出完！"
			return advice
		if partner_remaining > 0 and partner_remaining <= 2 and opponent_min != 1:
			var singles := all_cands.filter(func(c: Dictionary) -> bool:
				return str(c["info"]["type"]) == "single")
			var rest := all_cands.filter(func(c: Dictionary) -> bool:
				return str(c["info"]["type"]) != "single" \
					and not bool(c["info"]["is_bomb"]))
			advice["combos"] = _dedup_sorted(singles, grouped, level, false) \
				+ _dedup_sorted(rest, grouped, level, true)
			advice["note"] = "队友只剩 %d 张，出小牌送队友" % partner_remaining
			return advice
		var non_bomb := all_cands.filter(func(c: Dictionary) -> bool:
			return not bool(c["info"]["is_bomb"]))
		var pool := non_bomb if not non_bomb.is_empty() else all_cands
		advice["combos"] = _dedup_sorted(pool, grouped, level, true,
			func(c: Dictionary) -> int:
				var extra := 0
				if opponent_min == 1:
					if str(c["info"]["type"]) == "single":
						extra += 50000
					if str(c["info"]["type"]) == "pair":
						extra -= 5000
				if opponent_min == 2 and str(c["info"]["type"]) == "pair":
					extra += 3000
				return extra)
		if opponent_min == 1:
			advice["note"] = "对手只剩 1 张，不出单张封堵他"
	# 一手走完插到最前（跟牌时）
	if not finishing.is_empty():
		var f := _best_by_cost(finishing, grouped, level, false)
		var f_ids := {}
		for c in f["cards"]:
			f_ids[int(c["id"])] = true
		var combos: Array = advice["combos"].filter(func(cs: Array) -> bool:
			if cs.size() != f_ids.size():
				return true
			for c in cs:
				if not f_ids.has(int(c["id"])):
					return true
			return false)
		combos.insert(0, f["cards"])
		advice["combos"] = combos
		if str(advice["note"]).is_empty():
			advice["note"] = "可以一手出完！"
	return advice

## 智能提示（Swift AI.hintAdvice）：{combos: [牌组...] 由小到大,
## pass_advice: String（无组合时建议文案）, note: String}。
## 跟牌最小管牌、连点轮换、不轻易拆炸弹/同花顺（散牌先行）、
## 队友正赢建议不出、对手残局封堵、队友剩少牌送小牌、一手走完优先。
static func hint_advice(hand: Array, prev: Variant, level_rank: Variant,
		context: Dictionary = {}) -> Dictionary:
	var level := level_to_int(level_rank)
	var ctx := _parse_context(context)
	var advice := _hint_advice_i(_to_internal(hand), _prev_info(prev, level),
		level, bool(ctx["partner_winning"]), int(ctx["partner_remaining"]),
		int(ctx["opponent_min_remaining"]))
	var combos: Array = []
	for cs in advice["combos"]:
		combos.append(_origs(_ordered_i(cs, level)))
	return {"combos": combos, "pass_advice": advice["pass_advice"],
		"note": advice["note"]}

## 提示第 hint_step 组（连点轮换，超出取模）；无可提示返回空数组。
static func find_hint(hand: Array, prev: Variant, level_rank: Variant,
		hint_step: int = 0, context: Dictionary = {}) -> Array:
	var combos: Array = hint_advice(hand, prev, level_rank, context)["combos"]
	if combos.is_empty():
		return []
	return combos[hint_step % combos.size()]

# ---------------------------------------------------------------- AI 决策

## AI 真实思考决策（Swift AI.decide 移植）：战略门槛由 find_lead/
## find_follow 把关，前瞻只在同类战略池内选优（出掉后剩余手牌的
## 理牌结构：组数/单张数/保留炸弹类）。返回 {cards（空=不出）,
## evaluated: 候选数, passes: 采样轮次, elapsed_ms}。
## 与 Swift 的差异：Swift 必须烧满调用方给的思考预算（1.2–2.5 秒，
## 后台线程）；这里默认 think_ms=0 只做一轮前瞻立即返回（不阻塞
## 主线程，UI 层自行延迟呈现思考节奏）。context 给 think_ms>0 时
## 按 Swift 做未来局面采样迭代加深直到截止——会阻塞调用线程，
## 调用方应放后台线程或接受阻塞。
static func decide(hand: Array, prev: Variant, level_rank: Variant,
		context: Dictionary = {}) -> Dictionary:
	var t0 := Time.get_ticks_msec()
	var level := level_to_int(level_rank)
	var hand_i := _to_internal(hand)
	var last := _prev_info(prev, level)
	var ctx := _parse_context(context)
	var think_ms := int(ctx["think_ms"])
	var deadline := t0 + think_ms

	var res := _candidates_i(hand_i, level)
	var all_cands: Array = res["cands"]
	var grouped: Dictionary = res["grouped"]
	var base: Array
	if not last.is_empty():
		base = _follow_from(all_cands, grouped, hand_i.size(), last, level,
			bool(ctx["partner_winning"]), int(ctx["partner_remaining"]),
			int(ctx["opponent_min_remaining"]))
	elif all_cands.is_empty():
		base = [hand_i[0]] if not hand_i.is_empty() else []
	else:
		base = _lead_from(all_cands, grouped, hand_i.size(), level,
			int(ctx["partner_remaining"]))

	var base_cost := func(c: Dictionary) -> int:
		if not last.is_empty():
			return _follow_cost(c["cards"], grouped, c["info"], level)
		return _lead_score(c["cards"], grouped, c["info"], level)

	# 决定不出 / 一手走完 / 无候选 / 送队友小单张：直接定案
	# （送队友是 findLead 的战略门槛，前瞻池按领出评分会选成型组合
	# 覆盖它，这里保留门槛结论；think_ms>0 时评估做满思考时间）
	var partner_feed := last.is_empty() and base.size() == 1 \
		and hand_i.size() > 1 \
		and int(ctx["partner_remaining"]) >= 1 \
		and int(ctx["partner_remaining"]) <= 2
	if base.is_empty() or all_cands.is_empty() or base.size() >= hand_i.size() \
			or partner_feed:
		var passes := 0
		while think_ms > 0 and Time.get_ticks_msec() < deadline:
			passes += 1
			var best := 2147483647
			for c in all_cands:
				best = mini(best, int(base_cost.call(c)))
			if best == 2147483647:
				break
		return {
			"cards": _origs(_ordered_i(base, level)) if not base.is_empty() else [],
			"evaluated": all_cands.size(), "passes": passes,
			"elapsed_ms": Time.get_ticks_msec() - t0,
		}

	# 战略池：与门槛结论同类（炸弹/非炸弹），跟牌只看能管上的
	var base_info := _classify_i(base, level)
	var base_is_bomb := bool(base_info.get("is_bomb", false))
	var pool := all_cands.filter(func(c: Dictionary) -> bool:
		if bool(c["info"]["is_bomb"]) != base_is_bomb:
			return false
		return last.is_empty() or _can_beat_i(c["info"], last))
	if pool.is_empty():
		pool = all_cands
	# 对手剩 1 张领出不送单张封堵（与 hintAdvice 一致；有其他
	# 非单张可选时才排除单张）
	if last.is_empty() and int(ctx["opponent_min_remaining"]) == 1:
		var no_single := pool.filter(func(c: Dictionary) -> bool:
			return str(c["info"]["type"]) != "single")
		if not no_single.is_empty():
			pool = no_single

	# 同牌型/同 main/同张数只留代价最低，取靠前 16
	var scored_pool: Array = []
	for c in pool:
		scored_pool.append({"cand": c, "cost": int(base_cost.call(c))})
	scored_pool = _stable_sorted(scored_pool,
		func(a: Dictionary, b: Dictionary) -> bool:
			return int(a["cost"]) < int(b["cost"]))
	var seen := {}
	var shortlist: Array = []
	for entry in scored_pool:
		var c: Dictionary = entry["cand"]
		var info: Dictionary = c["info"]
		var sig := "%s|%d|%d|%s" % [str(info["type"]), int(info["main_rank"]),
			int(info["count"]), str(float(info["power"]))]
		if seen.has(sig):
			continue
		seen[sig] = true
		shortlist.append(c)
		if shortlist.size() >= 16:
			break

	# 前瞻：剩余手牌结构
	var totals: Array = []
	for c in shortlist:
		var ids := {}
		for card in c["cards"]:
			ids[int(card["id"])] = true
		var remaining := hand_i.filter(func(card: Dictionary) -> bool:
			return not ids.has(int(card["id"])))
		var look := 0
		if not remaining.is_empty():
			var groups: Array = _grouped_tiers(remaining, level)["groups"]
			var singles := 0
			var preserved := 0
			for g in groups:
				if int(g["count"]) == 1:
					singles += 1
				if str(g["type"]) in ["bomb", "sflush", "jokerBomb"]:
					preserved += 1
			look = groups.size() * 110 + singles * 170 - preserved * 260
		totals.append(float(int(base_cost.call(c)) + look))

	# 未来局面采样迭代加深（仅 think_ms>0，与 Swift 相同口径）
	var sample_mains := [5, 7, 9, 11, 13, 14]
	var future_sum: Array = []
	var future_n: Array = []
	for _i in shortlist.size():
		future_sum.append(0.0)
		future_n.append(0)
	var passes := 0
	while think_ms > 0 and Time.get_ticks_msec() < deadline:
		passes += 1
		for i in shortlist.size():
			var ids := {}
			for card in shortlist[i]["cards"]:
				ids[int(card["id"])] = true
			var remaining := hand_i.filter(func(card: Dictionary) -> bool:
				return not ids.has(int(card["id"])))
			if remaining.is_empty():
				continue
			var main_rank: int = sample_mains[(passes + i) % sample_mains.size()]
			var fake_last: Dictionary
			match (passes / sample_mains.size() + i) % 4:
				0: fake_last = _info("single", main_rank, 1, 0.0, "单张")
				1: fake_last = _info("pair", main_rank, 2, 0.0, "对子")
				2: fake_last = _info("full", main_rank, 5, 0.0, "三带二")
				_: fake_last = _info("straight", main_rank, 5, 0.0, "顺子")
			var rem_res := _candidates_i(remaining, level)
			var rem_grouped: Dictionary = rem_res["grouped"]
			var follows: Array = rem_res["cands"].filter(
				func(c: Dictionary) -> bool:
					return _can_beat_i(c["info"], fake_last) \
						and not bool(c["info"]["is_bomb"]))
			if not follows.is_empty():
				var best := _best_by_cost(follows, rem_grouped, level, false)
				future_sum[i] = float(future_sum[i]) + float(
					_follow_cost(best["cards"], rem_grouped, best["info"], level)) / 20.0
			else:
				future_sum[i] = float(future_sum[i]) + 90.0
			future_n[i] = int(future_n[i]) + 1

	var best_idx := 0
	var best_total := INF
	for i in shortlist.size():
		var future := float(future_sum[i]) / float(future_n[i]) \
			if int(future_n[i]) > 0 else 0.0
		var total := float(totals[i]) + future
		if total < best_total:
			best_total = total
			best_idx = i
	return {
		"cards": _origs(_ordered_i(shortlist[best_idx]["cards"], level)),
		"evaluated": all_cands.size(), "passes": passes,
		"elapsed_ms": Time.get_ticks_msec() - t0,
	}

## AI 出牌：空数组 = 不出，prev 空 = 领出。见 decide()。
static func choose_move(hand: Array, prev: Variant, level_rank: Variant,
		context: Dictionary = {}) -> Array:
	return decide(hand, prev, level_rank, context)["cards"]

# ---------------------------------------------------------------- 花色同花顺

## 某花色的全部同花顺组（Swift GameState.findSuitFlushes）：逢人配可补
## 缺口，红桃时逢人配也可作本点牌；按 main 升序。suit 接受
## "♠"/"♥"/"♣"/"♦" 或 int 0..3。组内顺序与 Swift 一致（序列面值序，
## 补缺口的逢人配在末尾；作本点时在该点位置）。
static func find_suit_sflushes(hand: Array, suit: Variant,
		level_rank: Variant) -> Array:
	var level := level_to_int(level_rank)
	var suit_i := int(suit) if (suit is int or suit is float) else SUITS.find(str(suit))
	if suit_i < 0 or suit_i > 3:
		return []
	var by_rank := {}
	var wilds: Array = []
	for c in _to_internal(hand):
		if int(c["joker"]) != 0:
			continue
		if _is_wild_i(c, level):
			wilds.append(c)
		elif int(c["suit"]) == suit_i:
			var r := int(c["rank"])
			if not by_rank.has(r):
				by_rank[r] = []
			by_rank[r].append(c)
	var groups: Array = []
	var seen := {}
	for s in range(1, 11):
		var faces: Array = []
		for i in 5:
			faces.append(_face_of_val(s + i))
		var pick: Array = []
		var missing := 0
		var wild_as_self := false
		for f in faces:
			var cs: Array = by_rank.get(f, [])
			if not cs.is_empty():
				pick.append(cs[0])
			elif suit_i == 1 and int(f) == level and not wilds.is_empty():
				pick.append(wilds[0])
				wild_as_self = true
			else:
				missing += 1
		if missing > wilds.size() - (1 if wild_as_self else 0):
			continue
		var combo: Array = pick.duplicate()
		var wi := 1 if wild_as_self else 0
		for _k in missing:
			combo.append(wilds[wi])
			wi += 1
		if combo.size() != 5:
			continue
		var info := _classify_i(combo, level)
		if info.is_empty() or str(info["type"]) != "sflush":
			continue
		var sig := str(faces) + "|w" + str(missing) + ("s" if wild_as_self else "")
		if seen.has(sig):
			continue
		seen[sig] = true
		groups.append({"cards": combo, "main": int(info["main_rank"])})
	groups = _stable_sorted(groups, func(a: Dictionary, b: Dictionary) -> bool:
		return int(a["main"]) < int(b["main"]))
	var out: Array = []
	for g in groups:
		out.append(_origs(g["cards"]))
	return out

## 某花色同花顺第 step 组（重复点同花色轮换）；没有返回空数组。
static func find_suit_sflush(hand: Array, suit: Variant,
		level_rank: Variant, step: int = 0) -> Array:
	var groups := find_suit_sflushes(hand, suit, level_rank)
	if groups.is_empty():
		return []
	return groups[step % groups.size()]

## 该花色当前能否组成同花顺（含逢人配补位）——花色按钮彩色/灰色判定。
static func suit_sflush_available(hand: Array, suit: Variant,
		level_rank: Variant) -> bool:
	return not find_suit_sflushes(hand, suit, level_rank).is_empty()

# ---------------------------------------------------------------- 进贡/还贡/抗贡

## 贡牌：最大牌（逢人配除外，按 strength；同大取手牌中先出现者，
## 与 Swift giftCard 一致）。无可选返回空 Dictionary。
static func gift_card(hand: Array, level_rank: Variant) -> Dictionary:
	var level := level_to_int(level_rank)
	var best: Dictionary = {}
	var best_strength := -1
	for c in _to_internal(hand):
		if _is_wild_i(c, level):
			continue
		var s := _strength_i(c, level)
		if best.is_empty() or s > best_strength:
			best = c
			best_strength = s
	return best["orig"] if not best.is_empty() else {}

## 还贡牌：≤10 的最小牌（非王非逢人配，按 strength 取最小）；无 ≤10
## 时兜底最小的非王非逢人配牌。无可选返回空 Dictionary。
## 注意在收到贡牌之前选（不会把刚收到的牌还回去），见 tribute_plan。
static func back_card(hand: Array, level_rank: Variant) -> Dictionary:
	var level := level_to_int(level_rank)
	var hand_i := _to_internal(hand)
	for limit in [10, 99]:
		var best: Dictionary = {}
		var best_strength := 0
		for c in hand_i:
			if int(c["joker"]) != 0 or _is_wild_i(c, level):
				continue
			if int(c["rank"]) > limit:
				continue
			var s := _strength_i(c, level)
			if best.is_empty() or s < best_strength:
				best = c
				best_strength = s
		if not best.is_empty():
			return best["orig"]
	return {}

## 进贡者座位（末游在前）：单贡 [末游]，双下 [末游, 三游]。
static func tribute_givers(last_finish: Array) -> Array:
	if last_finish.size() != 4:
		return []
	var double_down := int(last_finish[1]) % 2 == int(last_finish[0]) % 2
	return [int(last_finish[3]), int(last_finish[2])] if double_down \
		else [int(last_finish[3])]

## 抗贡判定：单贡进贡者 ≥2 张大王；双下两名输家合计 ≥2 张大王。
static func is_anti_tribute(last_finish: Array, hands: Array) -> bool:
	var big := 0
	for seat in tribute_givers(last_finish):
		for c in hands[seat]:
			if str(c.get("rank", "")) == "大王":
				big += 1
	return big >= 2

## 进贡计划（纯逻辑，不改 hands；Swift GameState.doTribute）：
## {valid, double_down, anti_tribute, givers, leader,
##  transfers: [{giver, receiver, gift, back}]}。
## 单贡末游→头游、末游先出；双下大牌给头游小牌给二游（同大末游的
## 给头游）、进大牌者先出；抗贡无人进贡、头游先出。
## last_finish 非 4 人名次时 valid=false、leader=红桃 3 所在座位。
static func tribute_plan(last_finish: Array, hands: Array,
		level_rank: Variant) -> Dictionary:
	var level := level_to_int(level_rank)
	if last_finish.size() != 4 or hands.size() != 4:
		return {"valid": false, "double_down": false, "anti_tribute": false,
			"givers": [], "leader": first_leader_hearts3(hands),
			"transfers": []}
	var double_down := int(last_finish[1]) % 2 == int(last_finish[0]) % 2
	var givers := tribute_givers(last_finish)
	if is_anti_tribute(last_finish, hands):
		return {"valid": true, "double_down": double_down,
			"anti_tribute": true, "givers": givers,
			"leader": int(last_finish[0]), "transfers": []}
	var planned: Array = [] # [{giver, gift}]，末游在前
	for giver in givers:
		var gift := gift_card(hands[giver], level_rank)
		if not gift.is_empty():
			planned.append({"giver": int(giver), "gift": gift})
	if planned.size() == 2:
		var s0 := strength(planned[0]["gift"], level_rank)
		var s1 := strength(planned[1]["gift"], level_rank)
		if s1 > s0:
			var tmp = planned[0]
			planned[0] = planned[1]
			planned[1] = tmp
	var receivers: Array = [int(last_finish[0]), int(last_finish[1])] \
		if double_down else [int(last_finish[0])]
	var transfers: Array = []
	var leader := int(last_finish[0])
	for idx in planned.size():
		var giver := int(planned[idx]["giver"])
		var recv := int(receivers[mini(idx, receivers.size() - 1)])
		# 还贡在收到贡牌之前从接收者原手牌选
		var back := back_card(hands[recv], level_rank)
		transfers.append({"giver": giver, "receiver": recv,
			"gift": planned[idx]["gift"], "back": back})
		if idx == 0:
			leader = giver
	return {"valid": true, "double_down": double_down,
		"anti_tribute": false, "givers": givers, "leader": leader,
		"transfers": transfers}

## 执行进贡：返回 {hands: 新四家手牌（已排序，不改入参）, leader,
## anti_tribute, double_down, transfers}。按 id 移除/加入牌；
## 无 id 的牌按 rank+suit 匹配移除一张。
static func apply_tribute(hands: Array, last_finish: Array,
		level_rank: Variant) -> Dictionary:
	var plan := tribute_plan(last_finish, hands, level_rank)
	var new_hands: Array = []
	for h in hands:
		new_hands.append(h.duplicate())
	for t in plan["transfers"]:
		_remove_one(new_hands[int(t["giver"])], t["gift"])
		if not t["back"].is_empty():
			_remove_one(new_hands[int(t["receiver"])], t["back"])
			new_hands[int(t["giver"])].append(t["back"])
		new_hands[int(t["receiver"])].append(t["gift"])
	for s in new_hands.size():
		new_hands[s] = sort_hand(new_hands[s], level_rank)
	return {"hands": new_hands, "leader": plan["leader"],
		"anti_tribute": plan["anti_tribute"],
		"double_down": plan["double_down"], "transfers": plan["transfers"]}

static func _remove_one(hand: Array, card: Dictionary) -> void:
	if card.has("id"):
		for i in hand.size():
			if int(hand[i].get("id", -999999)) == int(card["id"]):
				hand.remove_at(i)
				return
	for i in hand.size():
		if str(hand[i].get("rank", "")) == str(card.get("rank", "")) \
				and str(hand[i].get("suit", "")) == str(card.get("suit", "")):
			hand.remove_at(i)
			return

# ---------------------------------------------------------------- 升级结算

## 队友名次 -> 升级数：第 2 名升 3、第 3 名升 2、第 4 名升 1。
static func upgrade_for_partner_rank(partner_rank: int) -> int:
	return 3 if partner_rank == 2 else (2 if partner_rank == 3 else 1)

## 一局结算（Swift GameState.settle）：finish_order 为四人名次座位，
## team_level_idx 为两队当前级别下标（LEVELS 下标，0=打 2，12=打 A），
## bomb_count 为本局炸弹类个数（倍数 min(32, 2^bomb_count)）。
## 返回 {win_team, partner_rank, up, double_down（双扣）, match_win,
## team_level_idx: 新下标, round_level: 下一局级牌点数 int,
## round_level_rank: 文本, multiplier}。
## 打 A 时队友非末游整场获胜（up 保留名次对应值但级别不再升），
## 队友末游 up=0 保级；其余情况级别封顶 A。
static func settle_round(finish_order: Array, team_level_idx: Array,
		bomb_count: int = 0) -> Dictionary:
	var f: Array = finish_order.duplicate()
	var win_team := int(f[0]) % 2 if f.size() >= 1 else 0
	var partner_rank := 4
	if f.size() == 4:
		partner_rank = f.find((int(f[0]) + 2) % 4) + 1
	var up := upgrade_for_partner_rank(partner_rank)
	var idx: Array = [int(team_level_idx[0]), int(team_level_idx[1])] \
		if team_level_idx.size() == 2 else [0, 0]
	var match_win := false
	if idx[win_team] >= LEVELS.size() - 1:
		if partner_rank != 4:
			match_win = true
		else:
			up = 0
	if not match_win:
		idx[win_team] = mini(LEVELS.size() - 1, idx[win_team] + up)
	var round_level: int = LEVELS[idx[win_team]]
	return {
		"win_team": win_team, "partner_rank": partner_rank, "up": up,
		"double_down": partner_rank == 2, "match_win": match_win,
		"team_level_idx": idx, "round_level": round_level,
		"round_level_rank": rank_text(round_level),
		"multiplier": mini(32, int(pow(2.0, float(bomb_count)))),
	}

# ---------------------------------------------------------------- 流程辅助

## 对家座位。
static func partner_seat(seat: int) -> int:
	return (seat + 2) % 4

## 下家座位（逆时针出牌，下家在右手边）：座位 -1 mod 4。
static func next_seat(seat: int) -> int:
	return (seat + 3) % 4

## 上家座位（左手边）：座位 +1 mod 4。
static func prev_seat(seat: int) -> int:
	return (seat + 1) % 4

static func alive_seats(finished: Array) -> Array:
	var out: Array = []
	for s in 4:
		if not finished.has(s):
			out.append(s)
	return out

## 逆时针下一个未走完的座位。
static func next_alive(seat: int, finished: Array) -> int:
	var n := seat
	while true:
		n = (n + 3) % 4
		if not finished.has(n):
			return n
	return n

## 首局先出：红桃 3 所在座位（两张取座位号小者），找不到返回 0。
static func first_leader_hearts3(hands: Array) -> int:
	for seat in hands.size():
		for c in hands[seat]:
			if str(c.get("rank", "")) == "3" and str(c.get("suit", "")) == "♥":
				return seat
	return 0

## 本轮全不出后谁领出（接风，v2.1.7）：赢家未走完自己领出；赢家已
## 走完由其对家接风领出；对家也走完才取逆时针下家。
## 返回 {leader, is_jiefeng}。
static func round_leader(last_seat: int, finished: Array) -> Dictionary:
	if finished.has(last_seat):
		var partner := (last_seat + 2) % 4
		if not finished.has(partner):
			return {"leader": partner, "is_jiefeng": true}
		return {"leader": next_alive(last_seat, finished), "is_jiefeng": false}
	return {"leader": last_seat, "is_jiefeng": false}

## 本轮结束所需不出次数：赢家已走完需其余全不出，否则除赢家外全不出。
static func passes_needed(last_seat: int, finished: Array) -> int:
	var active := alive_seats(finished).size()
	return active if finished.has(last_seat) else active - 1

## 一局是否结束（Swift checkRoundEnd）：3 人走完补末游；一队两人
## 先走完（双下）立即结算，剩余名次按座位顺序补齐。
## 返回 {ended, finish_order}（未结束 finish_order 为入参原样）。
static func check_round_end(finished: Array) -> Dictionary:
	var f: Array = finished.duplicate()
	if f.size() >= 3:
		var rest := alive_seats(f)
		if not rest.is_empty():
			f.append(rest[0])
		return {"ended": true, "finish_order": f}
	if f.size() == 2 and int(f[0]) % 2 == int(f[1]) % 2:
		f.append_array(alive_seats(f))
		return {"ended": true, "finish_order": f}
	return {"ended": false, "finish_order": f}

## 领出超时自动出最小一手（Swift onCountdownTimeout，v2.1.7）：
## 不拆炸弹类整组、不甩炸弹（非炸弹类优先），main 最小、张数少优先；
## 手里只剩炸弹类时整组出。
static func timeout_lead(hand: Array, level_rank: Variant) -> Array:
	var level := level_to_int(level_rank)
	var hand_i := _to_internal(hand)
	var hints := _hint_i(hand_i, {}, level)
	if hints.is_empty():
		return []
	var bomb_groups: Array = []
	for g in _group_cards_i(hand_i, level):
		if bool(_classify_i(g, level).get("is_bomb", false)):
			var ids := {}
			for c in g:
				ids[int(c["id"])] = true
			bomb_groups.append(ids)
	var safe := hints.filter(func(cs: Array) -> bool:
		var ids := {}
		for c in cs:
			ids[int(c["id"])] = true
		for group in bomb_groups:
			var taken := 0
			for id in group:
				if ids.has(id):
					taken += 1
			if taken != 0 and taken != group.size():
				return false
		return true)
	var non_bomb := safe.filter(func(cs: Array) -> bool:
		return not bool(_classify_i(cs, level).get("is_bomb", false)))
	var pool := non_bomb if not non_bomb.is_empty() \
		else (safe if not safe.is_empty() else hints)
	var best: Array = []
	var best_main := 0
	for cs in pool:
		var main_rank := int(_classify_i(cs, level).get("main_rank", 0))
		if best.is_empty() or main_rank < best_main \
				or (main_rank == best_main and cs.size() < best.size()):
			best = cs
			best_main = main_rank
	return _origs(_ordered_i(best, level))
