class_name GuandanAI
extends RefCounted
## 「一起来掼蛋」AI 入口（移植 iOS Swift Engine.swift 的 AI）。
##
## 实现核心在 engine.gd（GuandanEngine 的 gen_combos/代价评估/
## find_lead/find_follow/hint_advice/decide），因为提示与理牌共用同一套
## 候选生成+拆牌代价；本文件是 AI 专用薄封装，避免两脚本循环引用。
## 数据约定同 engine.gd：牌 {"rank","suit","id"?}，level_rank String/int，
## prev 牌数组/classify 结果/空数组=领出，context 见 engine.gd 头注释。
##
## 行为（与现版一致）：候选生成完备（逢人配补缺口、各种张数炸弹、
## 三带二带王对）+ 按理牌分组计拆牌代价（不拆同花顺/炸弹、散牌先行）
## + 前瞻剩余手牌结构选优；队友正赢不压、队友剩 ≤2 张领小单张送、
## 对手剩 1 张不领单张、只有炸弹能管时残局才炸、桌面不大不甩级牌/王、
## 首出不无故拆/甩炸弹、一手走完优先。
## 默认立即返回（不烧思考时间）；context.think_ms>0 时按 Swift 做
## 未来局面采样迭代加深，会阻塞调用线程，见 GuandanEngine.decide。

const EngineScript := preload("res://scripts/engine.gd")

## AI 出牌：返回要出的牌数组（已按组内顺序排好），空数组 = 不出。
## prev 空 = 领出。context: {partner_winning, partner_remaining,
## opponent_min_remaining} 或 {seat, last_seat, remaining_counts,
## finished}，可选 think_ms。
static func choose_move(hand: Array, prev: Variant, level_rank: Variant,
		context: Dictionary = {}) -> Array:
	return EngineScript.choose_move(hand, prev, level_rank, context)

## 同 choose_move，另返回 {cards, evaluated, passes, elapsed_ms}。
static func decide(hand: Array, prev: Variant, level_rank: Variant,
		context: Dictionary = {}) -> Dictionary:
	return EngineScript.decide(hand, prev, level_rank, context)

## AI 领出（partner_remaining ≤2 时出最小单张送队友）。
static func find_lead(hand: Array, level_rank: Variant,
		partner_remaining: int = 27) -> Array:
	return EngineScript.find_lead(hand, level_rank, partner_remaining)

## AI 跟牌：空数组 = 不出（战略性忍住也返回空）。
static func find_follow(hand: Array, prev: Variant, level_rank: Variant,
		context: Dictionary = {}) -> Array:
	return EngineScript.find_follow(hand, prev, level_rank, context)

## 智能提示第 hint_step 组（连点轮换）；无可提示返回空数组。
static func find_hint(hand: Array, prev: Variant, level_rank: Variant,
		hint_step: int = 0, context: Dictionary = {}) -> Array:
	return EngineScript.find_hint(hand, prev, level_rank, hint_step, context)
