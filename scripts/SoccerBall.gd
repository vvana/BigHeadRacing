class_name SoccerBall
extends RigidBody3D
## Футбольный мяч: крупная упругая сфера, которую машины толкают корпусом.
## Слой 4 (как машины) — снаряды/зоны в футболе не живут, а вот машины по
## маске 0b111 честно сталкиваются с мячом решателем. Поверх физики —
## ручной «пинок» при контакте с машиной: комбинация материалов Годо
## (у машин bounce = 0) делала бы мяч вялым, а в аркаде мяч должен
## ощутимо улетать от удара.

const RADIUS := 1.1
const KICK_SPEED := 1.35      # доля скорости сближения, уходящая в пинок
const KICK_UP := 2.4          # подброс при сильном ударе, м/с
const KICK_COOLDOWN := 0.12   # окно тишины на машину, с (дребезг контакта)
const MAX_SPEED := 42.0       # мяч не быстрее машин с большим запасом

# Ведение мяча (просьба 01.09): «при врезании передом мяч примагничивается,
# чтобы перехватить — нужно ударить в машину, ведущую мяч; мяч отмагничивается
# и при повторном ударе передом снова примагничивается».
const GRAB_COS := 0.7         # конус «переда»: до ~45° от носа
const GRAB_DIST := 2.85       # якорь у носа: полукузов 1.6 + радиус + зазор
const NO_GRAB_TIME := 1.2     # экс-ведущему сразу липнуть нельзя, с
const FOLLOW_GAIN := 10.0     # жёсткость «магнита», 1/с
const FOLLOW_CAP := 24.0      # поправка магнита не быстрее, м/с
const DETACH_POP := 5.0       # пинок мячу при перехвате, м/с
## Ведущий мяч едет медленнее (Car.carry_slow, 15.09): иначе первого,
## кто примагнитил мяч, догнать было нельзя — он закатывал его без
## сопротивления. 0.8 — перехватчику на полном ходу хватает поля.
const CARRY_SLOW := 0.8

## Отбор В ЛОБ (16.11, «чтобы выиграть, достаточно давить вперёд»): раньше
## мяч у носа был ЩИТОМ — защитник, выехавший навстречу, бил в мяч, а мяч
## отлипал только от удара по кузову ведущего; серво-магнит продавливал
## защитника, и ведущий доезжал до ворот по прямой. Теперь касание мяча
## машиной СОПЕРНИКА срывает ведение (и соперник может тут же подхватить
## его своим носом). Сразу после захвата — короткая неприкосновенность,
## а машина, у которой только что отобрали мяч (_no_grab), отбирать в лоб
## не может: иначе мяч прыгал бы между двумя носами каждый кадр.
const STEAL_GUARD := 0.25     # после захвата мяч не отбирается касанием, с
const STEAL_POP := 4.0        # мяч от отбора отскакивает от ведущего, м/с

## Удар (16.11): у ведущего кнопка оружия БЬЁТ мячом по курсу — гол можно
## забить издалека, а не только завезти в сетку. Ударившему коротко
## липнуть нельзя, иначе он тут же поймал бы свой удар носом.
const SHOT_SPEED := 27.0      # скорость мяча после удара (плюс ход машины), м/с
const SHOT_UP := 1.6          # лёгкий подброс удара, м/с
const SHOT_NO_GRAB := 0.5

var last_touch: Car = null    # кто коснулся последним (автор гола)
var carrier: Car = null       # кто ведёт мяч (примагничен к его носу)
## Car -> номер команды (заполняет Soccer). Пусто — все чужие (стенды).
var team_of := {}
var _kick_mute := {}          # Car -> время до следующего пинка
var _no_grab := {}            # Car -> время запрета повторного захвата
var _guard := 0.0             # неприкосновенность свежего захвата, с

# Пара положений тела для гладкого рендера (как у Car): тело шагает 60 Гц,
# кадры рендера идут своим темпом — камера и метка держатся за visual_origin.
var _vis_prev := Vector3.ZERO
var _vis_cur := Vector3.ZERO
var _vis_on := false


func _ready() -> void:
	mass = 32.0
	collision_layer = 0b100
	collision_mask = 0b111
	continuous_cd = true
	can_sleep = false
	contact_monitor = true
	max_contacts_reported = 8
	linear_damp = 0.5       # мяч сам замедляется — не катится вечно
	angular_damp = 0.6
	physics_material_override = PhysicsMaterial.new()
	physics_material_override.bounce = 0.55   # упругий отскок от стен/земли
	physics_material_override.friction = 0.6  # и честное качение

	var shape := CollisionShape3D.new()
	var sphere := SphereShape3D.new()
	sphere.radius = RADIUS
	shape.shape = sphere
	add_child(shape)

	if not Net.is_server():
		_build_visual()


## Классический футбольный мяч: усечённый икосаэдр — 12 чёрных
## пятиугольников и 20 белых шестиугольников со швами. Текстура
## (равнопромежуточная, под UV-сферу Godot) запечена заранее скриптом
## tools/make_soccer_ball.py в assets/fx/soccer_ball.png (15.09: «мячу
## нужен нормальный футбольный рисунок» — прежние 12 круглых клякс двумя
## рядами читались как мяч для боулинга).
const TEX_PATH := "res://assets/fx/soccer_ball.png"


func _build_visual() -> void:
	var mesh := MeshInstance3D.new()
	mesh.name = "BallMesh"
	var sphere := SphereMesh.new()
	sphere.radius = RADIUS
	sphere.height = RADIUS * 2.0
	sphere.radial_segments = 48
	sphere.rings = 24
	mesh.mesh = sphere
	var mat := StandardMaterial3D.new()
	mat.albedo_texture = load(TEX_PATH)
	mat.roughness = 0.55
	mesh.material_override = mat
	add_child(mesh)


func _physics_process(delta: float) -> void:
	# Гладкий рендер (см. Car._track_visual): телепорт не интерполируем.
	_vis_prev = _vis_cur if _vis_on else global_position
	_vis_cur = global_position
	if _vis_prev.distance_to(_vis_cur) > 4.0:
		_vis_prev = _vis_cur
	_vis_on = true

	for c: Car in _kick_mute.keys():
		_kick_mute[c] -= delta
		if _kick_mute[c] <= 0.0:
			_kick_mute.erase(c)
	for c: Car in _no_grab.keys():
		_no_grab[c] -= delta
		if _no_grab[c] <= 0.0:
			_no_grab.erase(c)
	_guard = maxf(0.0, _guard - delta)

	if carrier != null:
		_drive_carried()
	else:
		# Ручной пинок от машины: решатель уже развёл тела, но упругости от
		# машин нет (у их материала bounce 0) — добавляем свою, по скорости
		# сближения. Удар ПЕРЕДОМ вместо пинка примагничивает мяч (ведение).
		for body in get_colliding_bodies():
			var car := body as Car
			if car == null or _kick_mute.has(car):
				continue
			if _try_grab(car):
				break
			_kick_mute[car] = KICK_COOLDOWN
			last_touch = car
			var away := global_position - car.global_position
			away.y = 0.0
			if away.length_squared() < 1e-4:
				continue
			away = away.normalized()
			var closing := maxf(0.0,
					(car.linear_velocity - linear_velocity).dot(away))
			if closing < 0.5:
				continue
			var kick := away * closing * KICK_SPEED
			if closing > 8.0:
				kick.y = KICK_UP * clampf((closing - 8.0) / 14.0, 0.0, 1.0)
			apply_central_impulse(kick * mass)

	if linear_velocity.length() > MAX_SPEED:
		linear_velocity = linear_velocity.limit_length(MAX_SPEED)


## Мяч в конусе перед носом машины — примагнитить (начать ведение).
## Экс-ведущему в окне NO_GRAB_TIME липнуть нельзя: перехвативший должен
## успеть увести мяч, иначе ведение возвращалось бы тем же касанием.
func _try_grab(car: Car) -> bool:
	if _no_grab.has(car) or not car.alive or car.is_ghost():
		return false
	var fw := -car.global_transform.basis.z
	fw.y = 0.0
	var to_ball := global_position - car.global_position
	to_ball.y = 0.0
	if fw.length_squared() < 1e-6 or to_ball.length_squared() < 1e-4:
		return false
	if fw.normalized().dot(to_ball.normalized()) < GRAB_COS:
		return false
	carrier = car
	car.carry_slow = CARRY_SLOW
	last_touch = car
	_guard = STEAL_GUARD
	FlashFx.spawn(get_parent(), global_position, 0.5, Color(0.55, 0.9, 1.0))
	return true


## Ведение: мяч держится у носа ведущего. Магнит — СЕРВОСКОРОСТЬЮ, а не
## телепортом: решатель продолжает честно отталкивать мяч от бортов и штанг.
## Перехват: любой удар другой машины ПО ВЕДУЩЕМУ отлипляет мяч.
func _drive_carried() -> void:
	if carrier == null or not is_instance_valid(carrier) \
			or not carrier.alive or carrier.is_ghost():
		_release()
		return
	for body in carrier.get_colliding_bodies():
		var hitter := body as Car
		# Свежий захват (_guard) и таран машиной, у которой мяч только что
		# отобрали (_no_grab), ведение не срывают: после отбора в лоб машины
		# стоят нос в нос, и без этого мяч прыгал бы туда-обратно.
		if hitter != null and hitter != carrier and _guard <= 0.0 \
				and not _no_grab.has(hitter):
			var fwd_c := -carrier.global_transform.basis.z
			fwd_c.y = 0.0
			var from_hitter := carrier.global_position - hitter.global_position
			from_hitter.y = 0.0
			var carrier_v := carrier.linear_velocity
			var pop := global_position - hitter.global_position
			pop.y = 0.0
			# Удар в КОРМУ ведущего — «таран-паровозик» (жалоба 01.09: двое
			# сцепившихся загоняли впередистоящего вместе с мячом прямо в
			# ворота): пинок «от бьющего» шёл ровно вдоль сцепки, и мяч
			# продолжал катиться в ворота перед толкаемой машиной. Теперь
			# при ударе сзади мяч СРЫВАЕТСЯ ВБОК с линии тарана, а его ход
			# вперёд режется — паровозик остаётся ни с чем.
			if fwd_c.length_squared() > 1e-6 \
					and from_hitter.length_squared() > 1e-4 \
					and from_hitter.normalized().dot(fwd_c.normalized()) > 0.6:
				fwd_c = fwd_c.normalized()
				var perp := Vector3(-fwd_c.z, 0.0, fwd_c.x)
				var side := signf(perp.dot(
						hitter.global_position - carrier.global_position))
				if side == 0.0:
					side = 1.0
				_release()
				linear_velocity = carrier_v * 0.5 \
						- perp * side * DETACH_POP * 2.0
				return
			_release()
			if pop.length_squared() > 1e-4:
				linear_velocity += pop.normalized() * DETACH_POP
			return
	# Отбор в лоб: соперник коснулся самого МЯЧА (см. STEAL_GUARD).
	if _guard <= 0.0:
		for body in get_colliding_bodies():
			var tackler := body as Car
			if tackler == null or tackler == carrier or _no_grab.has(tackler) \
					or not tackler.alive or tackler.is_ghost() \
					or not _is_rival(tackler, carrier):
				continue
			var carrier_v := carrier.linear_velocity
			_release()
			last_touch = tackler
			var away := global_position - tackler.global_position
			away.y = 0.0
			# Мяч гасит ход ведущего и отскакивает к отбирающему вбок-назад
			# от ведущего — дальше его подхватывает нос отбирающего.
			linear_velocity = carrier_v * 0.3
			var to_tackler := tackler.global_position - global_position
			to_tackler.y = 0.0
			if to_tackler.length_squared() > 1e-4:
				linear_velocity += to_tackler.normalized() * STEAL_POP
			elif away.length_squared() > 1e-4:
				linear_velocity += away.normalized() * STEAL_POP
			FlashFx.spawn(get_parent(), global_position, 0.6, Color(1.0, 0.6, 0.2))
			return
	var fwd := -carrier.global_transform.basis.z
	fwd.y = 0.0
	if fwd.length_squared() < 1e-6:
		return
	fwd = fwd.normalized()
	var anchor := carrier.global_position + fwd * GRAB_DIST
	anchor.y = maxf(RADIUS, carrier.global_position.y)
	# Магнит сорвался (мяч зажало у борта, ведущего отбросило далеко) —
	# отпускаем: тянуть мяч сквозь препятствия было бы читерством.
	if anchor.distance_to(global_position) > 6.0:
		_release()
		return
	last_touch = carrier
	var correction := (anchor - global_position) * FOLLOW_GAIN
	linear_velocity = carrier.linear_velocity + correction.limit_length(FOLLOW_CAP)


## Отлипание: экс-ведущий помечается в _no_grab — «при повторном ударе
## передом снова примагничивается», но не тем же самым касанием.
## Отпустить мяч от ведущего (зовёт и Projectile при попадании ракеты).
func release() -> void:
	_release()


## Машины разных команд? Без таблицы команд (стенды) — все соперники.
func _is_rival(a: Car, b: Car) -> bool:
	if not team_of.has(a) or not team_of.has(b):
		return true
	return team_of[a] != team_of[b]


## Удар ведущего по курсу машины (кнопка оружия с мячом, см. SHOT_*).
## dir_override — куда бить (боты целятся в угол), иначе — по носу.
## Возвращает false, если car мяч не ведёт.
func shoot(car: Car, dir_override := Vector3.ZERO) -> bool:
	if car == null or carrier != car:
		return false
	var fwd := -car.global_transform.basis.z
	fwd.y = 0.0
	if dir_override.length_squared() > 1e-4:
		fwd = dir_override
		fwd.y = 0.0
	if fwd.length_squared() < 1e-6:
		return false
	fwd = fwd.normalized()
	var car_v := car.linear_velocity
	car_v.y = 0.0
	_release()
	_no_grab[car] = SHOT_NO_GRAB
	_kick_mute[car] = SHOT_NO_GRAB
	last_touch = car
	# Ход машины вдоль удара добавляется (с разгона удар сильнее), боковой —
	# нет: мяч летит туда, куда смотрит нос.
	var v := fwd * (SHOT_SPEED + maxf(0.0, car_v.dot(fwd)) * 0.5)
	v.y = SHOT_UP
	# Мяч и так у носа (якорь магнита) — не телепортируем: у борта
	# телепорт мог бы засунуть его в стену.
	linear_velocity = v.limit_length(MAX_SPEED)
	FlashFx.spawn(get_parent(), global_position, 0.7, Color(1.0, 1.0, 0.6))
	return true


func _release() -> void:
	if carrier != null and is_instance_valid(carrier):
		_no_grab[carrier] = NO_GRAB_TIME
		carrier.carry_slow = 1.0
	carrier = null


## Где мяч ВИДЕН в этом кадре рендера (интерполяция между шагами физики).
func visual_origin() -> Vector3:
	if not _vis_on:
		return global_position
	return _vis_prev.lerp(_vis_cur, Engine.get_physics_interpolation_fraction())


## Телепорт на точку (кикофф): скорости и память визуала обнуляются.
func reset_to(pos: Vector3) -> void:
	global_position = pos
	linear_velocity = Vector3.ZERO
	angular_velocity = Vector3.ZERO
	_vis_on = false
	last_touch = null
	if carrier != null and is_instance_valid(carrier):
		carrier.carry_slow = 1.0
	carrier = null
	_no_grab.clear()
	_guard = 0.0
