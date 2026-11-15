extends Node3D
## Стенд БАЛАНСА футбола (16.11, жалоба «чтобы выиграть, достаточно давить
## вперёд»). Машину игрока (слот 0, СИНИЕ) ведёт тупой «таран»: едет в мяч,
## а с мячом — газ в пол прямо в центр чужих ворот, не бьёт и не обходит.
## Матч ускорен (MATCH секунд игрового времени), в конце печатается счёт.
## Режимы (после «--»): rush — таран (по умолчанию), bot — слот 0 ведёт
## обычный ИИ футбола (контроль: каков счёт «бот против ботов»).
## Запуск:
##   Godot_v4.7.2-stable_win64_console.exe --headless --fixed-fps 60
##       --path . res://tools/TestSoccerRush.tscn -- rush
## Ожидание после правок 16.11: таран НЕ выигрывает с разгромом — у
## него отбирают мяч в лоб (steals > 0), счёт близкий или в пользу ботов.

const MATCH := 180.0

var _soccer: Node3D
var _mode := "rush"
var _ready_done := false
var _steals := 0
var _last_carrier: Car = null


class RushBrain extends Node:
	var ball: SoccerBall
	var goal: Vector3

	func ai_drive(car: Car) -> Vector2:
		var target := ball.global_position
		if ball.carrier == car:
			target = goal
		var to := target - car.global_position
		to.y = 0.0
		var fwd := -car.global_transform.basis.z
		fwd.y = 0.0
		var ang := fwd.signed_angle_to(to, Vector3.UP)
		return Vector2(1.0, clampf(ang * 2.0, -1.0, 1.0))


func _ready() -> void:
	for a in OS.get_cmdline_user_args():
		if a in ["rush", "bot"]:
			_mode = a
	_soccer = (load("res://scenes/Soccer.tscn") as PackedScene).instantiate()
	add_child(_soccer)


func _physics_process(_d: float) -> void:
	if _soccer == null or _soccer._cars.is_empty():
		return
	var ball: SoccerBall = _soccer._ball
	var me: Car = _soccer._cars[0]
	if not _ready_done:
		_ready_done = true
		_soccer._time_left = MATCH
		Car.debug_autodrive = true
		if _mode == "rush":
			var brain := RushBrain.new()
			brain.ball = ball
			brain.goal = _soccer._arena.goal_center(1)
			add_child(brain)
			me.soccer_brain = brain
		else:
			me.soccer_brain = _soccer
		print("SOCCER RUSH: режим %s, матч %d с, первый ввод — %s"
				% [_mode, int(MATCH), "СИНИЕ" if _soccer._kickoff_team == 0
					else "КРАСНЫЕ"])
	# Сколько раз мяч у слота 0 перешёл к соперникам (последний ведущий —
	# слот 0, новый — красный; между ними мяч мог побыть свободным).
	if ball.carrier != null and ball.carrier != _last_carrier:
		if _last_carrier == me and _soccer._cars.find(ball.carrier) >= 4:
			_steals += 1
		_last_carrier = ball.carrier
	if _soccer._state == 3:   # State.OVER
		var s: Array = _soccer._score
		print("SOCCER RUSH: %s — СИНИЕ %d : %d КРАСНЫЕ, отборов у слота 0: %d"
				% [_mode, s[0], s[1], _steals])
		Car.debug_autodrive = false
		get_tree().quit(0)

