extends Node3D
## Режим «ФУТБОЛ»: 8 машин, 4 на 4, мяч нужно загнать в чужие ворота,
## матч 5 минут. Пока ТОЛЬКО оффлайн: игрок в команде СИНИХ + 7 ботов
## (сетевой футбол потребует нового протокола — см. план в PROGRESS.md).
## Оружие — из БОНУСОВ: они периодически падают с неба в случайные точки
## поля (SoccerDrop, одноразовые), стартуют все с пустыми руками.

const TEAM_SIZE := 4
const CAR_COUNT := 8
const MATCH_TIME := 300.0     # 5 минут
const GOAL_PAUSE := 2.8      # пауза-празднование после гола, с
const TEAM_NAMES := ["СИНИЕ", "КРАСНЫЕ"]

enum State { COUNTDOWN, PLAY, GOAL_PAUSE, OVER }

var _arena: SoccerArena
var _ball: SoccerBall
var _cars: Array[Car] = []
var _car: Car               # машина игрока (индекс 0, команда СИНИХ)
var _state := State.COUNTDOWN
var _score := [0, 0]
var _time_left := MATCH_TIME
var _pause_left := 0.0
var _player_goals := 0
var _last_minute_said := false
var _flip_time: Array[float] = []
# Имена по машинам: игрок — из профиля, боты — ники PlayerNames (анонсы
# голов подписываются ими — бот неотличим от живого игрока, 01.09).
var _names := PackedStringArray()

## Мяч вне игры (перелетел борт, застрял на крыше ворот): столько секунд
## вне игрового объёма — и вбрасывание в центре. Пара секунд, чтобы не
## дёргать мяч, честно скачущий по верхней кромке борта.
const BALL_OUT_TIME := 2.0
var _ball_out_time := 0.0

## Застревание ботов у стен/ворот (жалоба 31.08: «упираются и больше
## ничего не делают»): бот, который ХОЧЕТ ехать (_want_move из ai_drive),
## но стоит на месте дольше STUCK_TIME, на ESCAPE сдаёт назад, доворачивая
## нос на мяч, — и дальше едет как обычно.
const STUCK_TIME := 1.1       # сколько секунд стоим «в упоре», с
const STUCK_SPEED := 1.2      # ниже этой скорости считаем, что стоим, м/с
var _stuck_time: Array[float] = []
var _escape_time: Array[float] = []
var _want_move: Array[bool] = []

## Сцепление машин на поле (Car.grip; на трассе 14). См. _spawn_cars.
const FIELD_GRIP := 150.0
## Реакция ботов на свисток (15.09: «противники жмут газ вперёд и сразу
## закатывают мяч»): на кикоффе бот трогается не в тот же кадр, что и
## «ИГРА!», а через человеческую паузу — у игрока есть шанс первым
## дотянуться до мяча в центре.
const REACT_MIN := 0.35
const REACT_MAX := 0.9
var _react_time: Array[float] = []
## Ввод мяча по очереди (16.11, «достаточно давить вперёд»): раньше на
## КАЖДОМ кикоффе нападающий игрока стоял в 6 м от мяча, а боты трогались
## с задержкой REACT_* — игрок всегда первым забирал мяч и вёз его в
## ворота. Теперь вводит одна команда (первый раз — жребий, дальше —
## пропустившая гол), нападающий другой стоит за центральным кругом, а
## боты вводящей команды трогаются быстрее.
const KICKOFF_AWAY_X := 12.0      # нападающий НЕ вводящей команды (круг — 8.35 м)
const REACT_KICKOFF_MIN := 0.1
const REACT_KICKOFF_MAX := 0.3
var _kickoff_team := 0
## Удар ботов (см. SoccerBall.shoot): с какой дистанции до ворот бьют,
## насколько точно нос должен смотреть в угол и сколько секунд ведут мяч,
## прежде чем решиться (иначе бот бил бы в тот же кадр, что подхватил).
const SHOT_RANGE := 30.0
const SHOT_AIM_TOL := 0.22        # рад, ~13°
const SHOT_ERROR := 0.07          # разброс удара бота, рад (~4°)
const PRESS_DIST := 7.0           # соперник ближе — бот отдаёт мяч ударом
var _carry_time: Array[float] = []
var _shot_wait: Array[float] = []
# План команды на кадр: кто гонится за мячом, кто страхует (см. _team_plan).
var _plan_frame := -1
var _plan := {}

var _ball_arrow: BallArrow  # стрелка к мячу у края экрана, когда он за кадром
var _ball_marker: Node3D
var _player_marker: Node3D
var _marker_time := 0.0

## Бонусы с оружием: падают с неба в случайные точки поля.
const DROP_FIRST := 4.0       # первый бонус после старта, с
const DROP_PERIOD_MIN := 6.0
const DROP_PERIOD_MAX := 11.0
const DROP_MAX := 4           # больше на поле одновременно не держим
var _drop_timer := DROP_FIRST
var _drops_spawned := 0
var _fire_cd: Array[float] = []   # откаты стрельбы ботов

var _score_label: Label
var _timer_label: Label
var _speed_label: Label
var _count_label: Label
var _end_label: Label
var _weapon_icon: TextureRect
var _touch: TouchControls   # экранные кнопки телефона (null на столе)
var _weapon_name: Label
var _slot_empty_tex: Texture2D
var _last_weapon := -2
var _announcer: Announcer


## Стрелка к мячу (07.09): камера теперь держит СВОЮ машину (раньше —
## точку между машиной и мячом, и машина «уезжала» из центра), а если
## мяч ушёл за кадр, у края экрана в его сторону рисуется стрелка с
## кружком-мячом. Рисуем сами (_draw): треугольник + круг, без картинок.
class BallArrow extends Control:
	const MARGIN := 46.0        # отступ стрелки от края экрана, px
	var dir := Vector2.RIGHT    # куда показывает (единичный)
	var at := Vector2.ZERO      # где рисовать (центр кружка)

	func _draw() -> void:
		var tip := at + dir * 36.0
		var side := dir.orthogonal() * 15.0
		var back := at + dir * 14.0
		var shadow := Color(0, 0, 0, 0.55)
		# Тень (смещённая копия) — читается и на светлом газоне.
		draw_colored_polygon(PackedVector2Array([tip + Vector2(2, 2),
				back + side + Vector2(2, 2), back - side + Vector2(2, 2)]), shadow)
		draw_circle(at + Vector2(2, 2), 16.0, shadow)
		draw_colored_polygon(PackedVector2Array([tip, back + side, back - side]),
				Color(1.0, 0.95, 0.3))
		draw_circle(at, 16.0, Color.WHITE)
		# Пятиугольник футбольного мяча — чтобы кружок читался как мяч.
		var pent := PackedVector2Array()
		for i in 5:
			var a := -PI * 0.5 + TAU * i / 5.0
			pent.append(at + Vector2(cos(a), sin(a)) * 7.0)
		draw_colored_polygon(pent, Color(0.1, 0.1, 0.12))


func _ready() -> void:
	Music.play_race()
	_setup_environment()
	_arena = SoccerArena.new()
	_arena.name = "Arena"
	add_child(_arena)

	_ball = SoccerBall.new()
	_ball.name = "Ball"
	add_child(_ball)
	_ball.global_position = _arena.ball_spawn()

	_kickoff_team = randi() % 2   # первый ввод — жребий
	_spawn_cars()

	var cam := IsoCamera.new()
	cam.name = "IsoCamera"
	cam.ortho_size = 30.0
	# Камера — за СВОЕЙ машиной (просьба 07.09); мяч за кадром показывает
	# стрелка (_update_ball_arrow).
	cam.target = _car
	add_child(cam)
	cam.make_current()

	_setup_hud()
	_countdown()


func _setup_environment() -> void:
	# Дневное небо, как на травяной трассе (Main._setup_environment).
	var sun := DirectionalLight3D.new()
	sun.rotation_degrees = Vector3(-55, -30, 0)
	sun.shadow_enabled = GameState.gfx_shadows()   # браузер и НИЗКАЯ: без теней
	sun.light_energy = 1.2
	add_child(sun)

	var env := WorldEnvironment.new()
	var e := Environment.new()
	var sky_mat := ProceduralSkyMaterial.new()
	sky_mat.sky_top_color = Color(0.3, 0.55, 0.87)
	sky_mat.sky_horizon_color = Color(0.74, 0.85, 0.95)
	sky_mat.ground_horizon_color = Color(0.74, 0.85, 0.95)
	sky_mat.ground_bottom_color = Color(0.28, 0.4, 0.24)
	sky_mat.sun_angle_max = 15.0
	var sky := Sky.new()
	sky.sky_material = sky_mat
	e.background_mode = Environment.BG_SKY
	e.sky = sky
	e.ambient_light_source = Environment.AMBIENT_SOURCE_COLOR
	e.ambient_light_color = Color(0.65, 0.67, 0.72)
	e.ambient_light_energy = 0.8
	env.environment = e
	add_child(env)


func _spawn_cars() -> void:
	var ids := _pick_car_ids()
	for i in CAR_COUNT:
		var car := Car.new()
		car.is_player = i == 0
		car.name = "Car%d" % i
		car.race = self        # авиаудар (leader_car) и анонсы попаданий
		car.weapon = -1        # стартуем без оружия — оно из бонусов
		# Сцепление на ПОЛЕ выше трассового (15.09, «машины очень сильно
		# скользят по полю, как на льду»). Физика та же, что в гонке, но на
		# трассе снос прячут ограждения и кламп курса, а на открытом поле
		# при полном руле на 16 м/с машина ехала боком со сносом 13-15 м/с
		# (замер tools/DbgSoccerGrip). С FIELD_GRIP машина едет туда, куда
		# смотрит нос; ручник (grip_handbrake) по-прежнему даёт дрифт.
		car.grip = FIELD_GRIP
		# Тюнинг косметический — характеристики игрока стоковые (03.09).
		if i != 0:
			car.soccer_brain = self
			car.max_speed += randf_range(-1.0, 1.0)
			car.engine_power += randf_range(-6.0, 6.0)
			# Боты чуть медленнее игрока, но разрыв меньше прежнего
			# (0.9-0.99): от защиты, выехавшей навстречу, уже не уехать
			# по прямой (16.11).
			car.ai_rubber = randf_range(0.95, 1.0)
		car.transform = _kickoff_transform(i)
		add_child(car)
		_ball.team_of[car] = 0 if i < TEAM_SIZE else 1
		_carry_time.append(0.0)
		_shot_wait.append(0.0)
		_set_car_model(car, ids[i])
		_attach_team_ring(car, 0 if i < TEAM_SIZE else 1)
		_cars.append(car)
		_flip_time.append(0.0)
		_fire_cd.append(randf_range(1.5, 3.0))
		_stuck_time.append(0.0)
		_escape_time.append(0.0)
		_want_move.append(false)
		_react_time.append(0.0)
	# Имена: игрок (слот 0) — своё из профиля. Боты по сети — человеческие
	# ники (в анонсах голов бот выглядит как живой игрок), а в оффлайне
	# (футбол сетевым пока и не бывает) — честное «Бот N», просьба 10.09.
	if Net.is_online():
		_names = PlayerNames.pick(_cars.size())
	else:
		_names = PackedStringArray()
		for i in _cars.size():
			_names.append(PlayerNames.bot_label(i))
	_names[0] = GameState.display_name()
	_car = _cars[0]
	if not Net.is_server():
		_player_marker = _build_cone_marker(Color(0.15, 0.95, 0.25))
		_car.add_child(_player_marker)
		_player_marker.global_position = _car.global_position + Vector3.UP * 2.4
		_ball_marker = _build_cone_marker(Color(1.0, 0.85, 0.2))
		_ball.add_child(_ball_marker)
		_ball_marker.global_position = _ball.global_position + Vector3.UP * 2.6


## Модели: у игрока — выбранная в гараже, у ботов — случайные другие.
func _pick_car_ids() -> PackedStringArray:
	# Пул — полные id скинов (случайный цвет на машину); повторы
	# отсекаются по базе (см. Main._pick_car_ids).
	var pool := CarModelLibrary.shuffled_bot_pool()
	var res := PackedStringArray()
	var used := {}
	res.append(GameState.selected_car_id)
	used[CarModelLibrary.base_id(GameState.selected_car_id)] = true
	for id: String in pool:
		if res.size() >= CAR_COUNT:
			break
		var base := CarModelLibrary.base_id(id)
		if not used.has(base):
			res.append(id)
			used[base] = true
	return res


func _set_car_model(car: Car, id: String) -> void:
	if Net.is_server():
		return
	var model := CarModelLibrary.build(id)
	if model:
		model.name = "CarModel"
		car.add_child(model)
		car.collect_wheels(model)
	car.apply_fx(id)   # цвет дыма/пламени из тюнинга; неон — в модели
	GameState.gfx_strip_lights(model)   # неон без точечного света: НИЗКАЯ и телефон


## Цветное кольцо команды под машиной: свой/чужой виден с одного взгляда.
func _attach_team_ring(car: Car, team: int) -> void:
	if Net.is_server():
		return
	var ring := MeshInstance3D.new()
	ring.name = "TeamRing"
	var torus := TorusMesh.new()
	torus.inner_radius = 1.45
	torus.outer_radius = 1.75
	ring.mesh = torus
	ring.scale.y = 0.12
	ring.position.y = 0.12
	ring.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
	var col := SoccerArena.TEAM_COLORS[team]
	var mat := StandardMaterial3D.new()
	mat.albedo_color = col
	mat.shading_mode = BaseMaterial3D.SHADING_MODE_UNSHADED
	mat.emission_enabled = true
	mat.emission = col * 0.6
	ring.material_override = mat
	car.add_child(ring)


## Конус-указатель (как маркер игрока в гонке): top_level, ставится в _process.
func _build_cone_marker(color: Color) -> Node3D:
	var marker := MeshInstance3D.new()
	var cone := CylinderMesh.new()
	cone.top_radius = 0.34
	cone.bottom_radius = 0.0
	cone.height = 0.6
	marker.mesh = cone
	marker.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
	var mat := StandardMaterial3D.new()
	mat.albedo_color = color
	mat.shading_mode = BaseMaterial3D.SHADING_MODE_UNSHADED
	mat.emission_enabled = true
	mat.emission = color * 0.85
	marker.material_override = mat
	marker.top_level = true
	return marker


func _countdown() -> void:
	await get_tree().process_frame
	if not is_inside_tree():
		return
	if _count_label:
		_count_label.visible = true
	for txt in ["3", "2", "1"]:
		_pop_count(txt, UiKit.YELLOW)
		await get_tree().create_timer(0.8).timeout
		if not is_inside_tree():
			return
	_pop_count("GO!", UiKit.TEAL)
	_set_controls(true)
	_state = State.PLAY
	GameState.platform_gameplay(true)   # Яндекс Игры: геймплей начался
	await get_tree().create_timer(0.7).timeout
	if is_inside_tree() and _count_label:
		_count_label.visible = false


func _pop_count(txt: String, color: Color) -> void:
	if _count_label == null:
		return
	_count_label.text = txt
	_count_label.add_theme_color_override("font_color", color)
	_count_label.pivot_offset = _count_label.size * 0.5
	_count_label.scale = Vector2(1.6, 1.6)
	var tw := _count_label.create_tween()
	tw.tween_property(_count_label, "scale", Vector2.ONE, 0.3) \
			.set_trans(Tween.TRANS_BACK).set_ease(Tween.EASE_OUT)


func _set_controls(on: bool) -> void:
	for i in _cars.size():
		_cars[i].controls_enabled = on
		# Свисток: боты трогаются с человеческой задержкой (см. REACT_*),
		# вводящая мяч команда — быстрее (см. KICKOFF_*).
		if on and i != 0:
			var kicking := (0 if i < TEAM_SIZE else 1) == _kickoff_team
			_react_time[i] = randf_range(REACT_KICKOFF_MIN, REACT_KICKOFF_MAX) \
					if kicking else randf_range(REACT_MIN, REACT_MAX)


## Кикофф-точка машины i с учётом того, кто вводит мяч: нападающий
## НЕ вводящей команды отходит за центральный круг (KICKOFF_AWAY_X).
func _kickoff_transform(i: int) -> Transform3D:
	var xf := _arena.kickoff_car(i)
	var team := 0 if i < TEAM_SIZE else 1
	if i % TEAM_SIZE == 0 and team != _kickoff_team:
		xf.origin.x = -KICKOFF_AWAY_X if team == 0 else KICKOFF_AWAY_X
	return xf


## Удар игрока: кнопка оружия, пока мяч у носа (Car._player_control).
## true — удар состоялся, оружие не тратится.
func try_kick(car: Car) -> bool:
	if _state != State.PLAY or _ball == null:
		return false
	return _ball.shoot(car)


func _physics_process(delta: float) -> void:
	match _state:
		State.PLAY:
			_time_left = maxf(0.0, _time_left - delta)
			if _time_left <= 60.0 and not _last_minute_said:
				_last_minute_said = true
				if _announcer:
					_announcer.big(Loc.t("ПОСЛЕДНЯЯ МИНУТА"), "", "orange")
			if _time_left <= 0.0:
				_finish_match()
				return
			var scored := _arena.goal_at(_ball.global_position)
			if scored >= 0:
				_on_goal(scored)
				return
			_check_recovery(delta)
			_tick_stuck(delta)
			_tick_drops(delta)
			_tick_bot_weapons(delta)
			for i in range(1, _cars.size()):
				_react_time[i] = maxf(0.0, _react_time[i] - delta)
				# Сколько бот уже ведёт мяч; на новом захвате — своя пауза
				# перед ударом (см. SHOT_*).
				if _ball.carrier == _cars[i]:
					if _carry_time[i] == 0.0:
						_shot_wait[i] = randf_range(0.3, 1.0)
					_carry_time[i] += delta
				else:
					_carry_time[i] = 0.0
		State.GOAL_PAUSE:
			_pause_left -= delta
			if _pause_left <= 0.0:
				_kickoff()
		_:
			pass


## Стрелка к мячу: мяч спроецирован на экран; если он вне кадра (с
## запасом под размер самого мяча), стрелка встаёт у края экрана на луче
## «центр экрана → мяч» и смотрит на него. Считаем в кадре рендера, по
## видимому положению мяча — как и камера.
func _update_ball_arrow() -> void:
	if _ball_arrow == null or _ball == null:
		return
	var cam := get_viewport().get_camera_3d()
	if cam == null:
		_ball_arrow.visible = false
		return
	var rect := get_viewport().get_visible_rect()
	var p := cam.unproject_position(_ball.visual_origin())
	if not p.is_finite() or rect.grow(-24.0).has_point(p):
		_ball_arrow.visible = false
		return
	var center := rect.get_center()
	var d := (p - center).normalized()
	# Пересечение луча из центра с прямоугольником экрана минус отступ.
	var half := rect.size * 0.5 - Vector2.ONE * BallArrow.MARGIN
	var k := INF
	if absf(d.x) > 1e-4:
		k = minf(k, half.x / absf(d.x))
	if absf(d.y) > 1e-4:
		k = minf(k, half.y / absf(d.y))
	_ball_arrow.dir = d
	_ball_arrow.at = center + d * k
	_ball_arrow.visible = true
	_ball_arrow.queue_redraw()


func _on_goal(team: int) -> void:
	_score[team] += 1
	_kickoff_team = 1 - team   # вводит пропустившая команда
	_state = State.GOAL_PAUSE
	_pause_left = GOAL_PAUSE
	_set_controls(false)
	_update_score()

	var scorer := _ball.last_touch
	var sub := ""
	if scorer != null:
		var si := _cars.find(scorer)
		if si >= 0:
			var scorer_team := 0 if si < TEAM_SIZE else 1
			# Автор гола — по имени (бот подписан ником, как живой игрок).
			var scorer_name: String = Loc.t("вы") if si == 0 else _names[si]
			if scorer_team != team:
				sub = Loc.t("автогол! (%s)") % scorer_name
			else:
				sub = Loc.t("забил: %s") % scorer_name
				if si == 0:
					_player_goals += 1
	if _announcer:
		_announcer.big(Loc.t("ГОЛ! Счёт %d : %d") % [_score[0], _score[1]], sub,
				"teal" if team == 0 else "red")
	FxKit.confetti_burst(self, _ball.global_position + Vector3.UP * 2.0)
	# Вибрация: свой гол (команда 0 — команда игрока) сильнее, чужой слабее.
	var hap := get_node_or_null("/root/Haptics")
	if hap != null:
		hap.buzz(260 if team == 0 else 120, 1.0 if team == 0 else 0.6)


## Возврат к кикоффу после гола: все по местам, мяч в центр, сразу игра.
func _kickoff() -> void:
	for i in _cars.size():
		_respawn_car(i)
	_ball.reset_to(_arena.ball_spawn())
	_set_controls(true)
	_state = State.PLAY
	if _announcer:
		_announcer.small(Loc.t("ИГРА!"))


func _respawn_car(i: int) -> void:
	var car := _cars[i]
	car.transform = _kickoff_transform(i)
	car.linear_velocity = Vector3.ZERO
	car.angular_velocity = Vector3.ZERO
	car.reset_speed_memory()
	car.net_visual_reset()
	_flip_time[i] = 0.0
	_stuck_time[i] = 0.0
	_escape_time[i] = 0.0


## Страховка: перевёрнутую машину (2.5 с кверху колёсами), упавшую под
## арену или улетевшую за газон возвращаем на её кикофф-точку.
func _check_recovery(delta: float) -> void:
	for i in _cars.size():
		var car := _cars[i]
		# Пауза появления после взрыва: машины нет, возвращать нечего.
		if car.is_respawning():
			_flip_time[i] = 0.0
			continue
		var pos := car.global_position
		var out: bool = pos.y < -2.0 \
				or absf(pos.x) > SoccerArena.HALF_LEN + SoccerArena.GOAL_DEPTH + 10.0 \
				or absf(pos.z) > SoccerArena.HALF_WID + 10.0
		if out:
			_respawn_car(i)
			continue
		if car.global_transform.basis.y.y < 0.2:
			_flip_time[i] += delta
			if _flip_time[i] > 2.5:
				_respawn_car(i)
		else:
			_flip_time[i] = 0.0
	# Мяч вне игры: перелетел борт (лёг на газон ЗА ограждением, куда
	# машинам не доехать), застрял на крыше короба ворот или провалился
	# под пол. Раньше возврат срабатывал только за 6 м ЗА ареной — мяч в
	# паре метров за бортом попадал в «мёртвую зону» (земля тянется шире
	# арены) и лежал там до конца матча (жалоба 31.08). Правило теперь
	# прямое: НЕ в игровом объёме (поле в бортах или короб ворот) дольше
	# BALL_OUT_TIME — вбрасывание в центр. Провалился под пол — сразу.
	var bp := _ball.global_position
	var fell := bp.y < -1.0
	var in_field: bool = not fell \
			and absf(bp.x) <= SoccerArena.HALF_LEN \
			and absf(bp.z) <= SoccerArena.HALF_WID
	var in_goal: bool = not fell \
			and absf(bp.x) <= SoccerArena.HALF_LEN + SoccerArena.GOAL_DEPTH \
			and absf(bp.z) <= SoccerArena.GOAL_HALF_W \
			and bp.y <= SoccerArena.GOAL_H
	if in_field or in_goal:
		_ball_out_time = 0.0
	else:
		_ball_out_time += BALL_OUT_TIME if fell else delta
		if _ball_out_time >= BALL_OUT_TIME:
			_ball_out_time = 0.0
			_ball.reset_to(_arena.ball_spawn())
			if _announcer:
				_announcer.small(Loc.t("Мяч вылетел — вбрасывание в центре"))


func _finish_match() -> void:
	_state = State.OVER
	_time_left = 0.0
	GameState.platform_gameplay(false)   # Яндекс Игры: геймплей кончился
	_set_controls(false)
	for c in _cars:
		c.race_over = true   # плавное торможение, как после финиша гонки
	_update_score()

	var title: String
	var kind: String
	var xp: int
	var coins: int   # монеты за матч — победа как 1-е место гонки не платит:
	                 # футбол короче и без риска быть уничтоженным
	if _score[0] > _score[1]:
		title = Loc.t("ПОБЕДА СИНИХ %d : %d") % [_score[0], _score[1]]
		kind = "teal"
		xp = 100
		coins = 500
	elif _score[0] < _score[1]:
		title = Loc.t("ПОБЕДА КРАСНЫХ %d : %d") % [_score[1], _score[0]]
		kind = "red"
		xp = 20
		coins = 200
	else:
		title = Loc.t("НИЧЬЯ %d : %d") % [_score[0], _score[1]]
		kind = "orange"
		xp = 40
		coins = 300
	xp += _player_goals * 15
	coins += _player_goals * 50
	GameState.add_money(coins)
	GameState.add_xp(xp)
	# Статистика (09.09): матчи, победы, голы — в гараже (StatsPanel).
	GameState.record_soccer(signi(_score[0] - _score[1]), _player_goals)
	Analytics.soccer(signi(_score[0] - _score[1]), _player_goals,
			_score[0], _score[1], int((MATCH_TIME - _time_left) * 1000.0))
	if _announcer:
		_announcer.big(title, Loc.t("опыт +%d  ·  монеты +%d") % [xp, coins], kind)
	if _end_label:
		_end_label.visible = true


## Детектор упора: бот хочет ехать (см. _want_move), а скорости нет —
## значит, упёрся в борт, штангу или сетку ворот. Через STUCK_TIME даём
## ему ESCAPE: ai_drive на это время сдаёт назад. Вратарь, штатно
## стоящий на позиции, сюда не попадает — он ехать не хочет.
func _tick_stuck(delta: float) -> void:
	for i in range(1, _cars.size()):
		if _escape_time[i] > 0.0:
			_escape_time[i] -= delta
			continue
		var car := _cars[i]
		if _want_move[i] and car.controls_enabled and car.alive \
				and car.linear_velocity.length() < STUCK_SPEED:
			_stuck_time[i] += delta
			if _stuck_time[i] > STUCK_TIME:
				_stuck_time[i] = 0.0
				_escape_time[i] = randf_range(0.8, 1.3)
		else:
			_stuck_time[i] = 0.0


## ---- Бонусы с оружием ----

## Раз в DROP_PERIOD на поле падает золотой куб-бонус (просьба 31.08:
## «периодически на поле падают бонусы в случайное место, подбираешь и
## получаешь оружие»). Точка случайная, но не вплотную к бортам и воротам.
func _tick_drops(delta: float) -> void:
	_drop_timer -= delta
	if _drop_timer > 0.0:
		return
	_drop_timer = randf_range(DROP_PERIOD_MIN, DROP_PERIOD_MAX)
	var live := 0
	for node in get_children():
		if node is SoccerDrop:
			live += 1
	if live >= DROP_MAX:
		return
	var drop := SoccerDrop.new()
	add_child(drop)
	drop.position = Vector3(
			randf_range(-SoccerArena.HALF_LEN + 8.0, SoccerArena.HALF_LEN - 8.0),
			0.0,
			randf_range(-SoccerArena.HALF_WID + 5.0, SoccerArena.HALF_WID - 5.0))
	drop.position.y = SoccerDrop.GROUND_Y + drop.fall_from
	_drops_spawned += 1


## ---- Крючки Car (машины держат race = этот узел) ----

## Цель ракеты III (Car.use_weapon): в футболе — тот, кто у мяча, а если
## это сам стрелок, то ближайшая к мячу чужая машина.
func chase_target(shooter: Car) -> Car:
	var best: Car = null
	var best_d := 1e9
	for c in _cars:
		if c == shooter or not c.alive or c.is_ghost() or c.is_shielded():
			continue
		var d := c.global_position.distance_to(_ball.global_position)
		if d < best_d:
			best_d = d
			best = c
	return best


## «Лидер» для авиаудара: в футболе это машина, владеющая мячом, —
## ближайшая к нему.
func leader_car() -> Car:
	var best: Car = _cars[0]
	var best_d := 1e9
	for c in _cars:
		if not c.alive:
			continue
		var d := c.global_position.distance_to(_ball.global_position)
		if d < best_d:
			best_d = d
			best = c
	return best


## Попадание оружием: игроку объясняем, что с ним случилось (в гонке это
## делает лента событий Main — здесь достаточно короткого анонса).
func report_weapon_hit(_attacker: Car, victim: Car, kind: int) -> void:
	if victim != _car or _announcer == null:
		return
	match kind:
		Weapons.SCRAMBLE:
			_announcer.small(Loc.t("Управление сбито: лево и право поменялись!"), "red")
		Weapons.FREEZE:
			_announcer.small(Loc.t("Вас заморозили!"), "teal")
		Weapons.MAGNET:
			_announcer.small(Loc.t("Вас притянуло магнитом!"), "steel")
		Weapons.SHIELD:
			_announcer.small(Loc.t("Вас разбил красный щит!"), "red")


## Боты применяют подобранное оружие: прицельное — по сопернику в конусе
## перед носом, мину/масло — под соперника сзади, магнит — по ближнему,
## авиаудар и буст — сразу. Своих ботам жалко только прицельно: конус
## смотрит на ЧУЖИХ (случайные жертвы разлёта — как в гонке, часть хаоса).
func _tick_bot_weapons(delta: float) -> void:
	for i in range(1, _cars.size()):
		_fire_cd[i] -= delta
		if _fire_cd[i] > 0.0:
			continue
		_fire_cd[i] = randf_range(1.6, 3.2)
		var car := _cars[i]
		if car.weapon < 0 or not car.alive or car.is_ghost():
			continue
		var team := 0 if i < TEAM_SIZE else 1
		match car.weapon:
			Weapons.ROCKET, Weapons.LASER, Weapons.FREEZE, Weapons.SCRAMBLE:
				if _enemy_ahead_of(car, team):
					car.use_weapon()
			Weapons.MINE, Weapons.OIL:
				if _enemy_behind_of(car, team) and randf() < 0.6:
					car.use_weapon()
			Weapons.MAGNET:
				if _nearest_enemy_dist(car, team) < 14.0:
					car.use_weapon()
			Weapons.AIRSTRIKE:
				car.use_weapon()
			Weapons.BOOST:
				car.use_weapon()
			Weapons.SHIELD:
				if _nearest_enemy_dist(car, team) < 12.0 or randf() < 0.2:
					car.use_weapon()


func _enemy_cars(team: int) -> Array[Car]:
	var res: Array[Car] = []
	var from := TEAM_SIZE if team == 0 else 0
	for k in TEAM_SIZE:
		var c := _cars[from + k]
		if c.alive and not c.is_ghost():
			res.append(c)
	return res


## Соперник в конусе ~22° перед носом, не дальше 30 м (как ИИ гонки).
func _enemy_ahead_of(car: Car, team: int) -> bool:
	var fwd := -car.global_transform.basis.z
	fwd.y = 0.0
	for e in _enemy_cars(team):
		var to := e.global_position - car.global_position
		to.y = 0.0
		var d := to.length()
		if d < 1.0 or d > 30.0:
			continue
		if fwd.angle_to(to) < deg_to_rad(22.0):
			return true
	return false


func _enemy_behind_of(car: Car, team: int) -> bool:
	var back := car.global_transform.basis.z
	back.y = 0.0
	for e in _enemy_cars(team):
		var to := e.global_position - car.global_position
		to.y = 0.0
		var d := to.length()
		if d < 12.0 and back.angle_to(to) < deg_to_rad(45.0):
			return true
	return false


func _nearest_enemy_dist(car: Car, team: int) -> float:
	var best := 1e9
	for e in _enemy_cars(team):
		best = minf(best, car.global_position.distance_to(e.global_position))
	return best


## ---- ИИ ботов: вызывается из Car._ai_control (soccer_brain) ----
## Возвращает Vector2(газ, руль). Роль 3 — вратарь, остальные — полевые.
## Полевые делят работу по ПЛАНУ КОМАНДЫ (_team_plan, 15.09 — до того все
## трое, кому «мяч на своей половине», гнались за ним толпой, а остальные
## стояли столбами): за мячом гонится ОДИН — кому до него ближе (игрок
## тоже считается, если сам едет к мячу), второй страхует между мячом и
## своими воротами, третий идёт вперёд под подбор. Ведущего мяч
## соперника перехватывают С УПРЕЖДЕНИЕМ (по его скорости), свободный
## катящийся мяч ловят там, где он будет, а не где был.
func ai_drive(car: Car) -> Vector2:
	var i := _cars.find(car)
	if i < 0 or _ball == null:
		return Vector2.ZERO
	# Реакция на свисток: бот ещё «не увидел» мяч (см. REACT_*).
	if _react_time[i] > 0.0:
		_want_move[i] = false
		return Vector2.ZERO
	var team := 0 if i < TEAM_SIZE else 1
	var role := i % TEAM_SIZE
	var bpos := _ball.global_position
	var own_goal := _arena.goal_center(team)
	var enemy_goal := _arena.goal_center(1 - team)

	# Выезд из упора: сдаём назад, доворачивая нос на мяч (руль на заднем
	# ходу зеркалится в _drive сам). Дальше бот едет как обычно.
	if _escape_time[i] > 0.0:
		var to_ball := bpos - car.global_position
		to_ball.y = 0.0
		var fwd_e := -car.global_transform.basis.z
		fwd_e.y = 0.0
		var ang_e := fwd_e.signed_angle_to(to_ball, Vector3.UP)
		return Vector2(-1.0, -signf(ang_e))

	var dir := enemy_goal - bpos     # направление атаки (к чужим воротам)
	dir.y = 0.0
	dir = dir.normalized()
	var perp := Vector3(-dir.z, 0.0, dir.x)
	var holder: Car = _ball.carrier
	var hi := _cars.find(holder) if holder != null else -1
	var holder_team := -1 if hi < 0 else (0 if hi < TEAM_SIZE else 1)
	# Свободный мяч на ходу — ехать туда, где он БУДЕТ через полсекунды.
	var bpred := bpos
	if holder == null:
		var bvel := _ball.linear_velocity
		bvel.y = 0.0
		bpred = bpos + bvel * 0.45
	# Сторона «своего» фланга для страхующих: 1 — минус Z, 2 — плюс Z,
	# нападающий (0) — по оси.
	var flank := 0.0 if role == 0 else (-1.0 if role == 1 else 1.0)

	var target := bpos
	var attack := false
	var ram_target: Car = null   # чужой ведущий мяча: его таранить МОЖНО
	if role == 3:
		# Вратарь: держит створ; выезжает на мяч, когда тот подъехал к
		# воротам или чужой ведёт его сюда (24/30 м — раньше 20, ведущего
		# соперника вратарь не встречал вовсе).
		if holder == car:
			attack = true
		elif bpos.distance_to(own_goal) < 24.0 \
				or (holder_team == 1 - team
					and holder.global_position.distance_to(own_goal) < 30.0):
			attack = true
		else:
			target = Vector3(own_goal.x - signf(own_goal.x) * 4.0, 0.0,
					clampf(bpos.z, -SoccerArena.GOAL_HALF_W + 1.5,
							SoccerArena.GOAL_HALF_W - 1.5))
	else:
		var plan: Dictionary = _team_plan(team)
		if holder == car or plan["chaser"] == car or holder_team == team:
			# Гонюсь за мячом (или веду его, или эскортирую своего).
			attack = true
		elif plan["defender"] == car and _should_tackle(car, holder, team):
			# Чужой ведущий едет на страхующего — встречаем В ЛОБ (касание
			# мяча соперником срывает ведение, SoccerBall.STEAL_*). Раньше
			# страхующий пятился перед ведущим до самых ворот.
			attack = true
		elif plan["defender"] == car:
			# Страховка: между мячом и своими воротами, на своём фланге —
			# сорвавшийся мяч или прорыв встретим по дороге к воротам.
			var back := own_goal - bpos
			back.y = 0.0
			back = back.normalized()
			target = bpos + back * 14.0 + perp * flank * 7.0
		else:
			# Подбор: впереди по ходу атаки, сбоку от створа — отскок от
			# вратаря или борта достанется нам.
			target = bpos + dir * 15.0 + perp * flank * 10.0

	if attack:
		if holder == car:
			# Сам веду мяч — в дальний от вратаря угол чужих ворот.
			target = _aim_point(team)
			_bot_try_shot(car, i, team, target)
		elif holder_team == team:
			# Мяч ведёт СВОЙ: в корму его не таранить (паровозик заталкивал
			# впередистоящего вместе с мячом прямо в ворота — жалоба 01.09),
			# едем эскортом сбоку-впереди по ходу атаки.
			var eside := signf(
					(car.global_position - holder.global_position).dot(perp))
			if eside == 0.0:
				eside = 1.0 if role % 2 == 0 else -1.0
			target = holder.global_position + dir * 9.0 + perp * eside * 7.0
		elif hi >= 0:
			# Мяч ведёт ЧУЖОЙ: цель — САМ ведущий (любой удар по нему
			# отлипляет мяч), а не мяч у его носа: погоня за мячом сзади
			# ведущего и была тараном в корму с мячом впереди. Целимся с
			# УПРЕЖДЕНИЕМ — туда, где он будет, когда мы доедем.
			ram_target = holder
			var hv := holder.linear_velocity
			hv.y = 0.0
			var lead: float = clampf(
					car.global_position.distance_to(holder.global_position) / 20.0,
					0.0, 0.7)
			target = holder.global_position + hv * lead
		# Мы «за мячом» (мяч между нами и чужими воротами)? Тогда толкаем
		# сквозь него. Иначе объезжаем: точка позади мяча со смещением вбок,
		# чтобы не запихнуть мяч в свои ворота.
		elif (bpred - car.global_position).dot(dir) > 0.0:
			target = bpred + dir * 1.5
		else:
			var side_of := signf((car.global_position - bpred).dot(perp))
			if side_of == 0.0:
				side_of = 1.0
			target = bpred - dir * 6.0 + perp * side_of * 5.5

	# Цель — только ВНУТРИ поля: точка «позади мяча» у борта или в створе
	# ворот иначе оказывается ЗА стеной, и бот таранит её до бесконечности.
	target.x = clampf(target.x,
			-SoccerArena.HALF_LEN + 3.0, SoccerArena.HALF_LEN - 3.0)
	target.z = clampf(target.z,
			-SoccerArena.HALF_WID + 3.0, SoccerArena.HALF_WID - 3.0)

	# Чужой кузов на курсе ближе цели — ОБЪЕЗЖАЕМ сбоку, а не толкаем перед
	# собой (жалоба 01.09: «двое таранят друг друга и загоняют
	# впередистоящую машинку вместе с мячом сразу в ворота»). Чужого
	# ведущего мяч (ram_target) таранить можно — это перехват.
	var blocker := _car_blocking(car, target, ram_target)
	if blocker != null:
		var bto := target - car.global_position
		bto.y = 0.0
		if bto.length_squared() > 1e-4:
			var bdir := bto.normalized()
			var bperp := Vector3(-bdir.z, 0.0, bdir.x)
			var bside := signf(
					(car.global_position - blocker.global_position).dot(bperp))
			if bside == 0.0:
				bside = 1.0
			target = blocker.global_position + bperp * bside * 5.0
			target.x = clampf(target.x,
					-SoccerArena.HALF_LEN + 3.0, SoccerArena.HALF_LEN - 3.0)
			target.z = clampf(target.z,
					-SoccerArena.HALF_WID + 3.0, SoccerArena.HALF_WID - 3.0)

	var to := target - car.global_position
	to.y = 0.0
	var dist := to.length()
	var fwd := -car.global_transform.basis.z
	fwd.y = 0.0
	var angle := fwd.signed_angle_to(to, Vector3.UP)
	# Цель за спиной вплотную, скорости нет — быстрее развернуться задним
	# ходом (руль на заднем ходу зеркалится в _drive сам).
	if absf(angle) > 2.2 and dist < 9.0 and car.linear_velocity.length() < 4.0:
		_want_move[i] = true
		return Vector2(-1.0, -signf(angle))
	var steer := clampf(angle * 2.0, -1.0, 1.0)
	var throttle := 1.0
	if absf(angle) > 1.1:
		throttle = 0.35
	if not attack and dist < 3.5:
		throttle = clampf(dist / 3.5 - 0.25, -0.2, 1.0)
	# Вплотную к объезжаемому кузову газ сброшен: даже если нос ещё не
	# довернулся в объезд, вагоном паровозика не работаем.
	if blocker != null and car.global_position.distance_to(
			blocker.global_position) < 4.5:
		throttle = minf(throttle, 0.4)
	_want_move[i] = absf(throttle) > 0.3
	return Vector2(throttle, steer)


## План команды на этот кадр физики (общий для всех её ботов, считается
## один раз): «chaser» — кто гонится за мячом (полевой, кому до мяча
## ближе; стоящий ЗА мячом со стороны своих ворот в выигрыше — он толкнёт
## мяч вперёд, остальным штраф 8 м; игрок — кандидат, только если сам
## едет к мячу, иначе боты не ждут его вечно), «defender» — из остальных
## полевых ботов тот, кто ближе к своим воротам.
func _team_plan(team: int) -> Dictionary:
	var frame := Engine.get_physics_frames()
	if _plan_frame != frame:
		_plan.clear()
		_plan_frame = frame
	if _plan.has(team):
		return _plan[team]
	var from := 0 if team == 0 else TEAM_SIZE
	var bpos := _ball.global_position
	var own_goal := _arena.goal_center(team)
	var dir := _arena.goal_center(1 - team) - bpos
	dir.y = 0.0
	dir = dir.normalized()
	var chaser: Car = null
	var best := 1e9
	for k in TEAM_SIZE - 1:
		var c := _cars[from + k]
		if not c.alive or c.is_ghost():
			continue
		var to := bpos - c.global_position
		to.y = 0.0
		var d := to.length()
		if to.dot(dir) < 0.0:
			d += 8.0
		if c.is_player and d > 1.0:
			var v := c.linear_velocity
			v.y = 0.0
			if v.dot(to.normalized()) < 2.0:
				continue
		if d < best:
			best = d
			chaser = c
	var defender: Car = null
	var best_d := 1e9
	for k in TEAM_SIZE - 1:
		var c := _cars[from + k]
		if c == chaser or c.is_player or not c.alive:
			continue
		var d := c.global_position.distance_to(own_goal)
		if d < best_d:
			best_d = d
			defender = c
	_plan[team] = {"chaser": chaser, "defender": defender}
	return _plan[team]


## Страхующему пора встречать ведущего соперника: тот ближе 18 м и
## едет на нас, а мы — между ним и своими воротами (иначе это погоня
## сзади, её ведёт chaser).
func _should_tackle(car: Car, holder: Car, team: int) -> bool:
	if holder == null or _ball.team_of.get(holder, -1) == team:
		return false
	var to_car := car.global_position - holder.global_position
	to_car.y = 0.0
	if to_car.length() > 18.0:
		return false
	var to_goal := _arena.goal_center(team) - holder.global_position
	to_goal.y = 0.0
	return to_car.dot(to_goal) > 0.0


## Бот с мячом решает, бить ли (SoccerBall.shoot):
## - по воротам — ближе SHOT_RANGE, нос смотрит в угол (SHOT_AIM_TOL),
##   мяч ведёт уже дольше своей паузы _shot_wait;
## - «отдать» — соперник вплотную перед носом, а нос смотрит в сторону
##   чужих ворот: лучше выбить мяч вперёд, чем потерять в лоб.
## Удар с разбросом SHOT_ERROR — боты не снайперы.
func _bot_try_shot(car: Car, i: int, team: int, aim: Vector3) -> void:
	if _carry_time[i] < _shot_wait[i]:
		return
	var fwd := -car.global_transform.basis.z
	fwd.y = 0.0
	if fwd.length_squared() < 1e-6:
		return
	fwd = fwd.normalized()
	var to_aim := aim - car.global_position
	to_aim.y = 0.0
	var dist := to_aim.length()
	var err := randf_range(-SHOT_ERROR, SHOT_ERROR)
	if dist < SHOT_RANGE and absf(fwd.signed_angle_to(to_aim, Vector3.UP)) \
			< SHOT_AIM_TOL:
		_ball.shoot(car, to_aim.normalized().rotated(Vector3.UP, err))
		return
	var attack_dir := _arena.goal_center(1 - team) - car.global_position
	attack_dir.y = 0.0
	if fwd.dot(attack_dir.normalized()) < 0.5:
		return
	for e in _enemy_cars(team):
		var to_e := e.global_position - car.global_position
		to_e.y = 0.0
		if to_e.length() < PRESS_DIST and fwd.angle_to(to_e) < deg_to_rad(40.0):
			_ball.shoot(car, fwd.rotated(Vector3.UP, err))
			return


## Куда везти мяч команде team: в дальний от чужого вратаря угол створа
## (раньше — строго в центр ворот, прямо на вратаря).
func _aim_point(team: int) -> Vector3:
	var goal := _arena.goal_center(1 - team)
	var keeper: Car = _cars[(TEAM_SIZE if team == 0 else 0) + TEAM_SIZE - 1]
	var z := 0.0
	if keeper != null and keeper.alive:
		var kz := keeper.global_position.z
		z = -(1.0 if kz >= 0.0 else -1.0) * (SoccerArena.GOAL_HALF_W - 2.2)
	return Vector3(goal.x, 0.0, z)


## Живой кузов (кроме ignore) в узком коридоре по курсу к цели: ближе неё,
## не дальше 7 м, боковой промах меньше пары корпусов — кандидат стать
## «вагоном» паровозика, его надо объезжать, а не толкать.
func _car_blocking(car: Car, target: Vector3, ignore: Car) -> Car:
	var to := target - car.global_position
	to.y = 0.0
	var dist := to.length()
	if dist < 1.0:
		return null
	var dir := to / dist
	var best: Car = null
	var best_d := minf(dist - 0.5, 7.0)
	for c in _cars:
		if c == car or c == ignore or not c.alive or c.is_ghost():
			continue
		var toc := c.global_position - car.global_position
		toc.y = 0.0
		var along := toc.dot(dir)
		if along <= 0.5 or along >= best_d:
			continue
		if (toc - dir * along).length() < 2.4:
			best = c
			best_d = along
	return best


## ---- HUD и ввод ----

func _process(delta: float) -> void:
	_marker_time += delta
	var bob := 2.4 + 0.12 * sin(_marker_time * 3.0)
	if _player_marker and _car != null:
		_player_marker.global_position = _car.visual_origin() + Vector3.UP * bob
	if _ball_marker and _ball != null:
		_ball_marker.global_position = _ball.visual_origin() \
				+ Vector3.UP * (bob + 0.4)
	_update_ball_arrow()
	if _speed_label and _car != null:
		_speed_label.text = str(int(_car.speed_kmh()))
		# С мячом у носа кнопка оружия — удар (try_kick): слот так и пишет.
		var carrying: bool = _ball != null and _ball.carrier == _car
		var slot_key: int = -3 if carrying else _car.weapon
		if slot_key != _last_weapon:
			_last_weapon = slot_key
			if carrying:
				_weapon_icon.texture = _slot_empty_tex
				_weapon_name.text = Loc.t("с мячом: УДАР")
			elif _car.weapon >= 0:
				_weapon_icon.texture = Weapons.icon(_car.weapon)
				_weapon_name.text = Weapons.display_name(_car.weapon)
			else:
				_weapon_icon.texture = _slot_empty_tex
				_weapon_name.text = Loc.t("лови бонус")
			if _touch:
				_touch.set_bonus_icon(Weapons.icon(_car.weapon)
						if _car.weapon >= 0 and not carrying else null)
	if _timer_label:
		var t := int(ceilf(_time_left))
		_timer_label.text = "%d:%02d" % [t / 60, t % 60]

	if _touch:
		_touch.show_tap(Loc.t("В ГАРАЖ") if _state == State.OVER else "")
	if Input.is_action_just_pressed("ui_cancel"):
		get_tree().change_scene_to_file("res://scenes/CarSelect.tscn")
		return
	if _state == State.OVER and Input.is_action_just_pressed("ui_accept"):
		get_tree().change_scene_to_file("res://scenes/CarSelect.tscn")
		return
	if _state == State.PLAY and Input.is_action_just_pressed("respawn"):
		_respawn_car(0)


func _update_score() -> void:
	if _score_label:
		_score_label.text = "%d : %d" % [_score[0], _score[1]]


func _setup_hud() -> void:
	var canvas := CanvasLayer.new()
	add_child(canvas)

	# Табло по центру сверху: СИНИЕ 0 : 0 КРАСНЫЕ.
	var plate := UiKit.plate(canvas, "steel", Vector2.ZERO, Vector2(380, 64))
	plate.anchor_left = 0.5
	plate.anchor_right = 0.5
	plate.offset_left = -190
	plate.offset_right = 190
	plate.offset_top = 12
	plate.offset_bottom = 76

	var blue := UiKit.label(plate, Loc.t(TEAM_NAMES[0]), 20,
			SoccerArena.TEAM_COLORS[0].lightened(0.3), 5)
	blue.position = Vector2(14, 0)
	blue.size = Vector2(110, 64)
	blue.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
	blue.vertical_alignment = VERTICAL_ALIGNMENT_CENTER

	_score_label = UiKit.label(plate, "0 : 0", 30, Color.WHITE, 6)
	_score_label.position = Vector2(124, 0)
	_score_label.size = Vector2(132, 64)
	_score_label.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
	_score_label.vertical_alignment = VERTICAL_ALIGNMENT_CENTER

	var red := UiKit.label(plate, Loc.t(TEAM_NAMES[1]), 20,
			SoccerArena.TEAM_COLORS[1].lightened(0.25), 5)
	red.position = Vector2(256, 0)
	red.size = Vector2(110, 64)
	red.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
	red.vertical_alignment = VERTICAL_ALIGNMENT_CENTER

	# Таймер матча под табло.
	_timer_label = UiKit.label(canvas, "5:00", 26, UiKit.YELLOW, 6)
	_timer_label.anchor_left = 0.5
	_timer_label.anchor_right = 0.5
	_timer_label.offset_left = -60
	_timer_label.offset_right = 60
	_timer_label.offset_top = 80
	_timer_label.offset_bottom = 112
	_timer_label.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER

	# Скорость — слева внизу, как в гонке.
	var speed_plate := UiKit.plate(canvas, "steel", Vector2.ZERO,
			Vector2(150, 64))
	speed_plate.anchor_top = 1.0
	speed_plate.anchor_bottom = 1.0
	speed_plate.offset_left = 16
	speed_plate.offset_right = 166
	speed_plate.offset_top = -80
	speed_plate.offset_bottom = -16
	_speed_label = UiKit.label(speed_plate, "0", 30, Color.WHITE, 6)
	_speed_label.position = Vector2(10, 0)
	_speed_label.size = Vector2(84, 64)
	_speed_label.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
	_speed_label.vertical_alignment = VERTICAL_ALIGNMENT_CENTER
	var kmh := UiKit.label(speed_plate, Loc.t("км/ч"), 14, Color(1, 1, 1, 0.7))
	kmh.position = Vector2(94, 0)
	kmh.size = Vector2(50, 64)
	kmh.vertical_alignment = VERTICAL_ALIGNMENT_CENTER

	# Слот оружия над скоростью (как в гонке, только у левого края).
	_slot_empty_tex = load("res://assets/ui/garage/slot_empty.png")
	_weapon_icon = TextureRect.new()
	_weapon_icon.expand_mode = TextureRect.EXPAND_IGNORE_SIZE
	_weapon_icon.stretch_mode = TextureRect.STRETCH_KEEP_ASPECT_CENTERED
	_weapon_icon.anchor_top = 1.0
	_weapon_icon.anchor_bottom = 1.0
	_weapon_icon.offset_left = 40
	_weapon_icon.offset_right = 136
	_weapon_icon.offset_top = -210
	_weapon_icon.offset_bottom = -114
	_weapon_icon.texture = _slot_empty_tex
	canvas.add_child(_weapon_icon)
	_weapon_name = UiKit.label(canvas, Loc.t("лови бонус"), 14, UiKit.YELLOW, 4)
	_weapon_name.anchor_top = 1.0
	_weapon_name.anchor_bottom = 1.0
	_weapon_name.offset_left = 16
	_weapon_name.offset_right = 160
	_weapon_name.offset_top = -112
	_weapon_name.offset_bottom = -90
	_weapon_name.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER

	# Отсчёт 3-2-1-GO по центру.
	_count_label = UiKit.label(canvas, "", 96, UiKit.YELLOW, 10)
	_count_label.set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)
	_count_label.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
	_count_label.vertical_alignment = VERTICAL_ALIGNMENT_CENTER
	_count_label.visible = false

	# «Enter — в гараж» после финального свистка.
	_end_label = UiKit.label(canvas, Loc.t("Enter — в гараж"), 22, Color.WHITE, 6)
	_end_label.anchor_left = 0.5
	_end_label.anchor_right = 0.5
	_end_label.anchor_top = 0.62
	_end_label.anchor_bottom = 0.62
	_end_label.offset_left = -160
	_end_label.offset_right = 160
	_end_label.offset_bottom = 30
	_end_label.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
	_end_label.visible = false

	var help := UiKit.label(canvas,
			Loc.t("WASD/стрелки — езда  |  Ctrl/J — оружие, с мячом — удар  |  Shift — прыжок  |  Space — ручник  |  R — на место  |  Esc — в гараж"),
			14, Color(1, 1, 1, 0.7))
	help.set_anchors_preset(Control.PRESET_BOTTOM_WIDE)
	help.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
	help.position.y = -30
	help.mouse_filter = Control.MOUSE_FILTER_IGNORE

	# Телефон: экранные кнопки; ✕ в самом углу (мини-карты тут нет).
	if TouchControls.wanted():
		_touch = TouchControls.new(0.0)
		_touch.name = "Touch"
		add_child(_touch)
		help.visible = false
		# Подпись «В ГАРАЖ — кнопка внизу» убрана (22.09): внизу и так кнопка
		# «В ГАРАЖ», подпись её дублировала. Узел остаётся (его показывает
		# конец матча), но пустой.
		_end_label.text = ""

	_announcer = Announcer.new()
	canvas.add_child(_announcer)

	# Стрелка к мячу за кадром — поверх всего HUD, на весь экран.
	_ball_arrow = BallArrow.new()
	_ball_arrow.set_anchors_preset(Control.PRESET_FULL_RECT)
	_ball_arrow.mouse_filter = Control.MOUSE_FILTER_IGNORE
	_ball_arrow.visible = false
	canvas.add_child(_ball_arrow)


## Уход с арены — для Яндекс Игр геймплей закончился.
func _exit_tree() -> void:
	GameState.platform_gameplay(false)
	GameState.keep_materials(self)   # браузер: шейдеры переживают сцену
