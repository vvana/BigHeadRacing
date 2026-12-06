class_name Car
extends RigidBody3D
## Аркадная машина в духе Rock'n'Roll Racing — и игрок, и ИИ-соперник.
## Физика: RigidBody3D + 4 луча-«колеса» с пружинной подвеской.
## Настройка «как в RnRR»: резкий разгон, быстрый руль почти без потери
## на скорости, высокое сцепление (снос только с ручником), прыжок,
## упругие отскоки от стен и машин.
## Бой: снаряды вперёд (fire), мины назад (drop), HP, взрыв и возрождение.

@export_group("Движение")
@export var engine_power := 150.0       # разгон «в пол» ~2.3 с до сотни
@export var brake_power := 100.0
@export var max_speed := 34.0
@export var steer_speed := 3.4          # руль быстрый — аркада
@export var steer_speed_min := 2.6      # и на скорости почти не тупеет
@export var steer_full_speed := 10.0    # к этой скорости руль набирает полную силу
@export var air_steer_speed := 2.2      # рысканье в полёте (можно рулить в воздухе)

@export_group("Сцепление")
@export var grip := 14.0                # высокое: машина едет куда смотрит
@export var grip_handbrake := 2.0       # ручник — дрифт

@export_group("Подвеска")
@export var suspension_rest := 0.55     # длина покоя пружины, м
@export var suspension_strength := 90.0 # жёсткость пружины
@export var suspension_damping := 11.0  # демпфер

@export_group("Прочее")
# Взлётная скорость прыжка, м/с (фишка RnRR). 7.5 при прижиме в полёте
# (см. _physics_process) даёт высоту ~1.9 м — ниже ограждения (2.6):
# с ровного места стену не перепрыгнуть, только с трамплина.
@export var jump_impulse := 7.5
@export var max_track_angle_deg := 80.0 # предел разворота поперёк оси трассы
@export var wall_align_speed := 7.0     # скорость доворота вдоль ограждения, 1/с
@export var bump_spin := 0.25           # закрутка от нецентрального удара машиной
@export var is_player := true

@export_group("Бой")
# Длительности эффектов оружия, с.
@export var ghost_time := 2.0           # «призрак» после уничтожения
@export var respawn_delay := 0.5        # пауза между взрывом и появлением
@export var boost_duration := 2.5      # ускорение
@export var slip_duration := 2.6        # занос от масляного пятна
@export var slip_grip := 0.15           # сцепление на масле (обычное 14)
@export var slip_thrust := 0.25         # доля тяги на масле — колёса буксуют

# Значок действующего эффекта над крышей.
const STATUS_ICON_SIZE := 1.7           # ширина значка, м
const STATUS_ICON_Y := 2.35             # высота над центром машины, м
const STATUS_ICON_PLAYER_Y := 3.25      # у игрока — выше маркера-стрелки

# Пристенок (см. _wall_slide). Ограждение ведёт вдоль себя без потери
# хода, но доворачивает кузов лишь пока нос стоит поперёк — по изгибам
# трассы вдоль борта машина сама не едет, рулить надо.
const WALL_ALIGN_FREE := deg_to_rad(10.0)  # угол к оси, который стена не правит
## Доля хода, которую съедает КАЖДЫЙ радиан доворота носа стеной (09.09:
## «машина едет по изгибу борта сама» на скорости с бустом — стена
## доворачивала нос вслед за изгибом даром, дальше шины везли по дуге
## без руля; теперь такой поворот платный: 90° у борта — минус ~половина
## хода). Скольжение вдоль ПРЯМОГО борта по-прежнему ход не теряет
## (просьба 07.09), руль прочь от стены доворота не получает вовсе.
const WALL_TURN_LOSS := 0.5
const WALL_SPARK_PERIOD := 0.07         # искры о стену: сноп раз в столько с
var _hap_wall_ms := -100000             # последнее касание борта (вибрация), мс
var _hap_weapon := -1                   # оружие в руках в прошлый кадр (вибрация подбора)
# Потолок визуального подъёма кузова (см. _animate_wheels и _body_lift).
# 0.25 м хватает на самую глубокую просадку подвески; выше поднимать
# нельзя — машина «поплывёт» над дорогой, а приседание на приземлении
# должно оставаться видимым.
const BODY_LIFT_MAX := 0.25

# Откуда вылетает оружие (см. muzzle_at): передняя кромка машины.
const MUZZLE_AHEAD := 1.6               # нос от центра, м (длина модели 3.2)
const MUZZLE_UP := 0.45                 # высота ствола над центром, м

# Точки подвески в локальных координатах (x — вправо, z — назад).
const WHEEL_POINTS: Array[Vector3] = [
	Vector3(-0.85, 0.0, -1.3),  # перед-лево
	Vector3(0.85, 0.0, -1.3),   # перед-право
	Vector3(-0.85, 0.0, 1.3),   # зад-лево
	Vector3(0.85, 0.0, 1.3),    # зад-право
]

# Состояние боя/гонки.
var weapon := -1                # текущее оружие (Weapons.*), -1 — пусто
## Сколько раз эта машина применила каждый вид за заезд (вид → счёт).
## Только учёт для метрик (Main отправляет на финише) — на бой не влияет.
var weapon_uses := {}
## Ступени оружия ХОЗЯИНА машины (магазин, 08.09): байт на вид, см.
## Weapons.STEPS. Игроку ставит Main из GameState.weapon_steps() (оффлайн и
## своей машине на клиенте), на сервере — из hello; у ботов пусто (нули).
var weapon_steps := PackedByteArray()
var alive := true
## Отладка замеров (21.09): свою машину ведёт ИИ — веб-сборка с «?autodrive=1»
## в адресе или ключ --autodrive. Нужен, чтобы тестовый клиент сам проехал круг.
static var debug_autodrive := false
var controls_enabled := false   # включает менеджер гонки после отсчёта
var race_over := false          # финиш: газа нет, машина плавно тормозит
var track: TrackBuilder = null  # ставит Main: маршрут ИИ и точки респавна
var race: Node = null           # ставит Main: доступ к лидеру (авиаудар)
var soccer_brain: Node = null   # футбол (Soccer.gd): ведёт ботов вместо трассы
## Множитель тяги и потолка скорости, пока машина ВЕДЁТ мяч (футбол,
## ставит SoccerBall при захвате/отпускании): ведущий чуть медленнее
## остальных — иначе догнать его нельзя, и первый, кто примагнитил мяч
## на кикоффе, закатывал его без сопротивления (жалоба 15.09).
var carry_slow := 1.0
var ai_rubber := 1.0            # «резинка»: множитель тяги/скорости ИИ
# «Класс» ИИ: постоянный множитель темпа бота (< 1 — едет слабее игрока).
# Вкладывается в ai_rubber менеджером гонки (Main), сам по себе не читается.
var ai_skill := 1.0

# Эффекты оружия (таймеры, с).
var _ghost_time := 0.0          # после уничтожения: не трогает машины, мигает
# Сколько «призрак» уже длится. Отдельно от _ghost_time, потому что фазу
# мигания по остатку считать НЕЛЬЗЯ: марионетке остаток подливают по 0.3 c
# каждым снимком (Main._rx_state), и «прошло = ghost_time − остаток» давало
# вечное 1.7 из 2.0 — последнюю фазу, то есть «всегда видна». Из-за этого
# уничтоженный соперник не мигал вовсе и выглядел как ни в чём не бывало
# едущий (жалоба 31.08).
var _ghost_age := 0.0
# Пауза между взрывом и появлением (respawn_delay): машину не видно, физика
# выключена, ни во что не упирается. Куда её поставить, решено ещё в
# destroy() — _respawn_xf (то самое место, где уничтожили).
var _respawn_wait := 0.0
var _respawn_xf := Transform3D.IDENTITY
var _respawn_own := false       # ставить машину сами (не марионетка)
var _freeze_time := 0.0         # замедление от ледышки (дебаф заразен)
var _boost_time := 0.0          # ускорение
var _slip_time := 0.0           # занос от масляного пятна
var _scramble_time := 0.0       # глушилка: лево и право поменяны местами
# Лазер бьёт всё время жизни луча (см. _use_laser): остаток времени и
# отмотка целей, замеренная в момент выстрела.
const LASER_RANGE := 70.0
var _laser_left := 0.0
var _laser_lag := 0.0
# Клиент предсказал гибель этой марионетки от СВОЕГО лазера (взрыв уже
# показан) — подтверждение сервера (_rx_destroy_fx) второй раз не рисует.
var _predicted_dead := false
# «Усталость» от магнита: каждый рывок в окне _magnet_worn_time режет силу
# следующего (жалоба 31.08: «несколько машин применили — выкидывает с
# трассы с огромной силой»). Окно истекло — счёт с нуля.
var _magnet_worn := 0.0
var _magnet_worn_time := 0.0
## Кто ведёт эту машину. LOCAL — как в одиночной игре (игрок за клавиатурой
## или бот). PUPPET — здесь её физику НЕ считают, а тянут к присланным
## снимкам: на клиенте это все чужие машины, на сервере — машины живых
## игроков (они КЛИЕНТ-АВТОРИТЕТНЫ: состояние присылает клиент владельца).
## OWNED — своя машина на клиенте: физика полностью локальная, сервер её
## НЕ подправляет вовсе. Раньше сервер считал её сам и «мягко подтягивал»
## клиентскую копию — на реальном канале серверное состояние отстаёт на
## пинг, подтяжка тянула машину назад каждый снимок, а при невязке больше
## 5 м телепортировала: те самые «рывки, играть невозможно».
enum NetRole { LOCAL, PUPPET, OWNED }
var net_role := NetRole.LOCAL
var net_fire := false           # сервер: клиент просил выстрел (гасится сразу)
## Эффекты оружия, пересылаемые сервером владельцу машины (Main._rx_fx):
## физику эффекта (толчок, разворот, телепорт) применяет клиент-владелец.
enum NetFx { DESTROY, BLAST, FREEZE, OIL, BOOST, SLOW, SHOVE, SCRAMBLE,
	OIL_SLOW,    # масло ниже II ступени: только замедление
	SHIELD,      # щит включён: [уровень, длительность] (см. apply_shield)
	SHIELD_SLOW }   # коснулся жёлтого щита II: потеря скорости
var _oil_slow_time := 0.0       # замедление от масла без заноса (ступени < II)
## ЩИТ (бонус Weapons.SHIELD, 08.09): сфера вокруг машины, пока
## _shield_time > 0 чужое оружие и бонусы на машину не действуют (см.
## is_shielded и проверки в узлах оружия). Уровень щита — по ступени
## владельца: 1 — только защита (голубой), 2 — коснувшийся соперник теряет
## скорость (жёлтый), 3 — коснувшийся соперник уничтожен (красный).
## Марионетке по сети уровень и остаток привозит снимок (net_set_shield).
var _shield_time := 0.0
var _shield_level := 1
var _shield_age := 0.0          # для пульсации сферы
var _shield_mesh: MeshInstance3D = null
var _shield_mat: StandardMaterial3D = null
var _shield_base := Transform3D.IDENTITY   # сфера в осях машины (top_level)
var _shield_fx_mute := {}       # id соперника -> мс последней вспышки блока о сферу
const SHIELD_COLORS := [Color(0.35, 0.75, 1.0), Color(0.35, 0.75, 1.0),
		Color(1.0, 0.82, 0.2), Color(1.0, 0.2, 0.15)]
var has_marker := false         # над машиной висит стрелка-указатель
## Отметка машины на оси трассы, м. Считается с оглядкой на предыдущую
## (TrackBuilder.closest_offset_near): улетевшая за ограждение машина
## оказывается ближе к ЧУЖОМУ витку кольца, и «ближайшая точка вообще»
## отправляла её респавн, прогресс, прицел ИИ и кламп курса на другой конец
## трассы. Обновляется раз за кадр физики (sync_track_offset), после
## телепортов сбрасывается (reset_track_offset).
var track_offset := 0.0
# В каком кадре физики отметка уже посчитана; −1 — ещё ни разу.
var _offset_frame := -1
# Последний снимок с сервера и его возраст. Марионетка тянется к нему,
# ЭКСТРАПОЛИРУЯ по присланной скорости, — см. _follow_snapshot.
var _snap_pos := Vector3.ZERO
var _snap_rot := Quaternion.IDENTITY
var _snap_vel := Vector3.ZERO
var _snap_age := 0.0
var _snap_seen := false
var _snap_stamp := -1.0   # тик ЧАСОВ АВТОРА состояния (сервер/владелец)
# Предыдущий снимок (протокол 18): сервер прикладывает его к текущему
# историей в _rx_state — потерянный пакет восстанавливается из следующего.
var _snap_prev_pos := Vector3.ZERO
var _snap_prev_rot := Quaternion.IDENTITY
var _snap_prev_vel := Vector3.ZERO
var _snap_prev_stamp := -1.0
# Модель (CarModel) — кэш ссылки, чтобы не искать узел по имени каждый кадр.
var _model: Node3D = null
# Пятно неона под днищем (Underglow/Glow модели) — его каждый кадр
# кладут на дорогу, см. _fit_underglow. Нет неона — null.
var _underglow: Node3D = null
var _underglow_rest := Vector3.ZERO   # штатное место пятна в модели (см. _fit_underglow)
# Мои недавние ЛОКАЛЬНЫЕ рикошеты о марионеток: instance id -> ticks_msec.
# Приехавший следом толчок-событие (_rx_fx SHOVE) о том же контакте
# отбрасывается — иначе при тёрке бок-о-бок машину било бы дважды (свой
# рикошет + событие соперника).
var _touch_mute := {}
# Зеркальная защита: id марионетки → мс, когда от её владельца ПРИШЁЛ толчок.
# Мой контакт с этой марионеткой в ближайшие 0.7 c — тот же самый таран,
# доехавший до меня с опозданием буфера: без защиты жертву било дважды
# (событие + свой рикошет), отсюда «моя машина разворачивается легко».
var _shove_rx := {}
# История позиций на СЕРВЕРЕ (~0.7 c, кадр физики): по ней лазер игрока
# отматывает цели назад — стрелявший целится в картину, отстающую на
# буфер воспроизведения (~0.35 c) и полёт пакета, и без отмотки «попал на
# экране — сервер промахнулся». Заполняется только на сервере.
var _pos_hist: Array[Vector3] = []
## Сервер: на сколько ОТСТАЁТ картинка у владельца этой машины (его
## Car.net_buf_delay + полёт пакета). Присылается в состоянии владельца
## (протокол 13). По этой величине сервер отматывает цели, когда владелец
## стреляет: он целился в то, что видел. Раньше стояла догадка 0.4 c для
## лазера, а снаряды не отматывались вовсе.
var net_client_lag := 0.0
## Сервер: ПОЛПУТИ от владельца этой машины до сервера, с (Net.half_rtt по
## его peer_id; у ботов 0). Стрелявший видел цель ещё и на эту величину
## позже, чем цель себя, — сервер добавляет её к отмотке (см. aim_lag).
var net_wire_lag := 0.0
# Буфер снимков КЛИЕНТСКОЙ марионетки (см. _follow_buffered): каждый снимок
# получает время на СИНТЕТИЧЕСКОЙ шкале (+1/60 к прошлому) — пачка,
# слипшаяся в канале, раскладывается обратно в ритм отправки сервера.
var _buf: Array[Dictionary] = []
var _buf_t := 0.0        # время последнего снимка на этой шкале
var _play_t := -1.0      # часы воспроизведения (<0 — ещё не начаты)
var _play_vel := Vector3.ZERO  # скорость ВОСПРОИЗВОДИМОГО куска записи
# Сглаженные скорость и темп разворота для УПРЕЖДЕНИЯ картинки
# (см. net_view_lead): по сырым числам из снимков упреждение дрожало бы.
var _lead_vel := Vector3.ZERO
var _lead_yaw := 0.0
# ПРЕДСКАЗАНИЕ КАРТИНКИ ПО СОБЫТИЮ (09.09): сдвиг марионетки, которого
# запись ещё не содержит, — старт по GO и рывок от моего магнита. Запись
# соперника приходит с отставанием буфер + пинг, и с места он трогался
# позже меня, а от магнита дёргался через секунду. Сдвиг растёт по кривой
# до _pred_dist за _pred_rise с и ВЫЧИТАЕТ то, что запись уже показала
# (see _follow_buffered): когда правда доезжает, добавка сама сходит на
# нет; не доехала (соперник не газовал) — тает через PRED_HOLD.
var _pred_t := -1.0             # с от события (<0 — предсказания нет)
var _pred_dir := Vector3.ZERO   # куда сдвигаем (горизонталь, единичный)
var _pred_from := Vector3.ZERO  # где была картинка в момент события
var _pred_dist := 0.0           # полный путь предсказания, м
var _pred_rise := 0.3           # за сколько с набирается
var _pred_pow := 2.0            # форма кривой: 2 — разгон с места, <1 — рывок
# Темп воспроизведения: 1.0 — как записано; <1 — время РАСТЯНУТО (запас
# буфера кончается, растягиваем вместо замирания), >1 — догоняем пачку.
var _play_rate := 1.0
# Визуальная интерполяция марионетки: тело шагает с частотой ФИЗИКИ (60 Гц),
# и на реальном рендере (fps плавает, вертикалка, просадки) марионетки
# видимо дёргались — даже при идеальном потоке снимков. Модель (CarModel)
# отвязывается от тела (top_level) и каждый кадр рендера ставится МЕЖДУ
# двумя последними положениями тела по Engine.get_physics_interpolation_
# fraction() — классическая интерполяция фиксированного шага. Физика,
# оружие и снимки по-прежнему видят тело; глаз видит модель.
var _vis_prev := Transform3D.IDENTITY   # тело на предыдущем кадре физики
var _vis_cur := Transform3D.IDENTITY    # тело на текущем кадре физики
var _vis_base := Transform3D.IDENTITY   # локальная центровка модели (build)
var _vis_on := false                    # пара _vis_prev/_vis_cur валидна
var _status_icon: Sprite3D = null  # значок действующего эффекта над крышей
var _status_kind := -1          # разовый значок (магнит): какой показываем
var _status_time := 0.0         # и сколько ему осталось
var _status_shown := -2         # что сейчас лежит в текстуре (-2 = ничего)
var _status_age := 0.0          # возраст показа: «выпрыгивание» и покачивание
var _ice_shell: MeshInstance3D  # визуал заморозки (голубая скорлупа)
var _ice_shell_base := Transform3D.IDENTITY   # её место в осях машины (см. _process)
# Фары ночного города. Держатель top_level — как модель, стрелка и значок:
# ставится по ВИДИМОМУ положению машины (см. _process). Списки — по паре
# [левая, правая], нужны для посадки на нос конкретной модели.
var _headlights: Node3D = null
var _lamps: Array[MeshInstance3D] = []

var _grounded_wheels := 0
# Откат прыжка, с. Таймер-поле: прежний SceneTreeTimer с лямбдой на self
# срабатывал по уже освобождённой машине (перезапуск заезда).
var _jump_cd := 0.0
var _wall_align_time := 0.0     # окно доворота после касания стены, с
var _wall_spark_time := 0.0     # до следующего снопа искр о стену, с
var _death_xf := Transform3D.IDENTITY   # место взрыва: тело держим тут всю паузу
var _wall_near := false         # кузов у грани ограждения (аналитически)
var _wall_touch := false        # то же с ГИСТЕРЕЗИСОМ (см. _wall_slide)
var _wall_body: Node3D = null   # тело стен, с которым снято столкновение
var _bump_spin_time := 0.0      # окно после тарана: руль не глушит закрутку
var _jump_time := 0.0           # после прыжка клапан вертикали у стены отключён
var _air_time := 0.0            # сколько уже летим, с (для нарастания прижима)
var _ground_time := 0.0         # сколько уже едем по земле без отрыва, с
var _ground_normal := Vector3.UP  # средняя нормаль опоры под колёсами
var _yaw_cmd_sign := 0.0        # знак рысканья, которое сейчас просит руль
# «Недавняя» горизонтальная скорость: максимум с медленным затуханием
# (30 м/с²). Устойчива к одному кадру, где решатель уже съел скорость, —
# мгновенное значение в такой кадр затирало бы память уже потерянным.
var _recent_hspeed := 0.0
var _recent_hdir := Vector3.ZERO  # направление на пике скорости (для защиты)
var _land_protect := 0.0        # окно защиты скорости после приземления, с
var _touch_cars := {}           # машины в контакте на прошлом кадре (рикошет)
# Для капа боковых «пинков» о рёбра полотна на ровной езде:
var _prev_hvel := Vector3.ZERO  # горизонтальная скорость прошлого кадра
var _ext_push_time := 0.0       # окно после честного толчка (таран/взрыв)
# Защита от «депенетрации» марионетки (см. кап в _physics_process):
var _puppet_touch := false      # на прошлом кадре касались машины-марионетки
var _post_vel := Vector3.ZERO   # скорость в КОНЦЕ прошлого кадра (после правок)
var _blast_time := 0.0          # окно после взрыва: кап марионетки отключён
var _track_ang_abs := 0.0       # |угол носа к оси трассы|, ставит _clamp_heading
var _side_speed := 0.0          # боковой снос с последнего кадра езды (дым)
var _on_sand := false           # на песчаной трассе съехал с полотна на песок
var _smoke: Array[CPUParticles3D] = []  # дым из-под задних колёс (занос)
var _smoke_prev := PackedVector3Array()  # где точки эмиттеров были в прошлом кадре (_spread_smoke)
var _smoke_prev_ok := false     # _smoke_prev набран (не первый кадр)
var _smoke_spread := true       # клубы кадра размазывать по пути (--no-smoke-spread — как было)
var _smoking := false           # дымят ли колёса по расчёту физики (и без эмиттеров)
var _smoke_color := ""          # цвет дыма/пламени из тюнинга ("" — обычный), apply_fx
var debug_smoke := false        # стенды: дымить и гореть выхлопом без заноса
var debug_skid := false         # стенды: чертить следы шин без заноса
var _skid_active := false       # сильный занос: задние колёса чертят следы
var _skid_trails := {}          # пивот заднего колеса -> текущая SkidTrail
var _boost_flame: CPUParticles3D        # огонь из выхлопа при ускорении
var _boost_flame_base := Transform3D.IDENTITY   # сопло в осях машины (top_level)
var _boost_from_pad := false    # текущий буст — с плиты (см. apply_boost)
var _shock_fx: Node3D           # волна перед носом — III ступень буста (_build_shock_fx)
var _shock_rings: Array[MeshInstance3D] = []   # кольца ударной волны, в противофазе
var _shock_cone: MeshInstance3D                # конус уплотнения остриём вперёд
var _shock_cloud: CPUParticles3D               # облако конденсата у основания конуса
var _shock_left := 0.0          # сколько ещё длится вспышка волны, с (0 — нет)
var _shock_was_on := false      # буст III горел на прошлом кадре (фронт для марионетки)
var _wheel_pivots: Array[Node3D] = []
var _steer_visual := 0.0
# Насколько КАРТИНКА кузова приподнята над телом (см. _animate_wheels):
# спасает от «машина ушла под текстуру» на прожатой подвеске.
var _body_lift := 0.0
var _ai_fire_cd := 2.0


func _ready() -> void:
	mass = 250.0  # тяжёлая — увереннее толкается и стабильнее на скорости
	center_of_mass_mode = RigidBody3D.CENTER_OF_MASS_MODE_CUSTOM
	center_of_mass = Vector3(0, -0.3, 0)  # низкий центр масс — меньше переворотов
	can_sleep = false
	# Стены — тонкий ConcavePolygonShape3D: без непрерывной коллизии
	# на скорости можно протуннелировать внутрь и застрять.
	continuous_cd = true
	# Материальная упругость ОТКЛЮЧЕНА: bounce работал не только между
	# машинами, но и о дорогу — кузов скакал на стыках полотна («подскоки»)
	# и отбрасывался при нырке носом. Рикошет машина-машина теперь вручную
	# в _bounce_off_cars().
	physics_material_override = PhysicsMaterial.new()
	physics_material_override.bounce = 0.0
	# Трение корпуса почти нулевое: сцепление с дорогой — отдельная аркадная
	# сила в _drive, а трение материала работает при ЧИРКАНИИ корпуса о
	# землю/стену (ворует скорость — жалоба «замедляется при приземлении»)
	# и МЕЖДУ МАШИНАМИ (корпуса в контакте цеплялись и ехали вместе —
	# жалоба «прилипают друг к другу»).
	physics_material_override.friction = 0.05
	# Нужно для get_colliding_bodies() в _wall_slide.
	contact_monitor = true
	max_contacts_reported = 8
	# Машины живут на СВОЁМ слое 4: мир — слой 1, ограждения — слой 2.
	# Так «призрак» после уничтожения отключает только контакты с
	# машинами (лучи подвески видят слой 1 — по стене/машине не ездим),
	# а снаряды/мины/боксы ловят машины по маске 0b100.
	collision_layer = 0b100
	collision_mask = 0b111
	add_to_group("cars")
	_build_collision()
	# Форма корпуса нужна всегда (физика), а скорлупа льда, дым и значок
	# эффекта — только там, где есть экран. См. Main._set_car_model.
	if Net.is_server():
		return
	_build_ice_shell()
	_build_shield()
	_build_smoke()
	_build_boost_flame()
	_build_shock_fx()
	_build_status_icon()
	# Фары — только на тёмных трассах: ночной город и космос (track
	# ставит Main ДО add_child, как и для пыли на песке).
	if track != null and (track.kind == TrackBuilder.KIND_NEON
			or track.kind == TrackBuilder.KIND_SPACE):
		_build_headlights()


## Значок действующего эффекта над крышей (магнит, ускорение). top_level
## ОБЯЗАТЕЛЕН: значок не должен наследовать поворот кузова — иначе при
## закрутке от масла и кувырке он ездит вокруг машины и уходит под землю.
## Позиция ставится каждый кадр в _tick_status_icon.
func _build_status_icon() -> void:
	_status_icon = Sprite3D.new()
	_status_icon.name = "StatusIcon"
	_status_icon.billboard = BaseMaterial3D.BILLBOARD_ENABLED
	_status_icon.shaded = false
	_status_icon.double_sided = true
	_status_icon.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
	_status_icon.top_level = true
	_status_icon.visible = false
	add_child(_status_icon)


## Фары для ночного города: два узких спота вперёд (-Z), чуть вниз, С
## тенями — иначе луч просвечивает сквозь ограждения и стены (споты
## узкие и короткие, тени для них дёшевы). Плюс светящиеся «лампы» на
## носу — саму фару видно и сбоку.
##
## Всё это живёт в держателе Headlights с top_level. Детьми ТЕЛА фары
## держать нельзя: тело шагает с частотой физики (60 Гц), а видимая
## машина каждый кадр рендера ставится МЕЖДУ двумя его положениями
## (см. _process), — фары отставали от собственного кузова на шаг тела
## (на 25 м/с это ~0.4 м) и болтались на нём. Держатель каждый кадр
## встаёт ровно туда же, куда модель, — свет прибит к машине намертво.
## (Та же история, что со стрелкой и значком эффекта 26.08.)
##
## Стартовые смещения — грубые: настоящее место фарам ищет
## fit_headlights по носу конкретной модели (её ставят уже после _ready).
## ЛУЧЕЙ фар нет (05.10, решение игрока): 16 прожекторов с тенями давали
## на телефоне 5 к/с на ночных трассах, а трасса теперь и так освещена
## обычным светом (Main._setup_environment). Остались лампы — эмиссия и
## свечение, по ним видно, куда смотрит машина.
func _build_headlights() -> void:
	_headlights = Node3D.new()
	_headlights.name = "Headlights"
	_headlights.top_level = true
	add_child(_headlights)
	_headlights.global_transform = global_transform
	for sx: float in [-0.45, 0.45]:
		var lamp := MeshInstance3D.new()
		lamp.name = "HeadlightLamp"
		var lamp_mesh := BoxMesh.new()
		lamp_mesh.size = Vector3(0.22, 0.12, 0.06)
		var mat := StandardMaterial3D.new()
		mat.shading_mode = BaseMaterial3D.SHADING_MODE_UNSHADED
		mat.albedo_color = Color(1.0, 0.95, 0.8)
		mat.emission_enabled = true
		mat.emission = Color(1.0, 0.93, 0.7)
		mat.emission_energy_multiplier = 2.0
		lamp.mesh = lamp_mesh
		lamp.material_override = mat
		lamp.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
		lamp.position = Vector3(sx, 0.1, -1.56)
		_headlights.add_child(lamp)
		_lamps.append(lamp)


## Сажает фары на НОС конкретной модели. Машин в паках 41, и они очень
## разные: высота кузова гуляет от 0.57 м (wildthing) до 1.88 м
## (redbaron), ширина носа — от 0.28 до 0.88 м. Одно смещение на всех
## (было x=±0.55, y=0.42) подходило только средней: у низких лампы
## висели ВЫШЕ крыши, у узких — по бокам в воздухе.
##
## Вызывать после того, как модель добавлена в машину (см.
## Main._set_car_model): в _ready модели ещё нет.
func fit_headlights(model: Node3D) -> void:
	if _headlights == null or _lamps.size() < 2 or model == null:
		return
	# Положение модели В ОСЯХ МАШИНЫ считаем через глобальные: model.transform
	# годится, только пока модель не стала top_level (это делает _process), а
	# у top_level-узла в transform лежит уже МИРОВОЕ положение — соблазн взять
	# его напрямую уводит фары на другой конец трассы.
	var a := headlight_anchor(model,
			global_transform.affine_inverse() * model.global_transform)
	if a.is_empty():
		return
	var x: float = a["x"]
	var y: float = a["y"]
	var z: float = a["z"]
	var w: float = a["w"]
	for i in 2:
		var sx: float = -x if i == 0 else x
		var mesh := _lamps[i].mesh as BoxMesh
		mesh.size = Vector3(w, w * 0.5, 0.08)
		# Лампа сидит в кузове по самую «стекляшку»: наружу 2 см, остальные
		# 6 утоплены. Совсем впритык её съедает скошенный капот, а вылези
		# она целиком — читается как наклейка перед машиной.
		_lamps[i].position = Vector3(sx, y, z + 0.02)


## Куда садить ПРАВУЮ фару модели: {x, y, z кромки, w — ширина лампы} в
## осях машины; пустой словарь — не получилось (пустая модель).
## model_xf — положение модели в осях машины.
##
## Меряем вершины модели БЕЗ КОЛЁС. Порядок важен: сначала высота фары по
## носу, потом ширина носа НА ЭТОЙ ВЫСОТЕ и только потом кромка возле
## самой лампы. Мерить ширину по всему носу нельзя — он почти всегда
## сужается кверху и к передку, и лампы уезжали наружу, в воздух
## (видно на wildthing/sharky).
##
## Отдельной функцией — чтобы отладочный дамп (tools/DbgCarBox.tscn)
## считал ровно то же самое, что игра.
static func headlight_anchor(model: Node3D, model_xf: Transform3D) -> Dictionary:
	# Советский пак (04.09): у него фары НАРИСОВАНЫ — светятся клеткой
	# эмиссии, и лампу можно посадить ровно на них, а не по эвристике
	# «55 % высоты носа», которая ставила её на бампер/решётку («фары
	# впереди от машины или сбоку» — Пятёрка Спорт, Нива, Волга).
	var lit := _emissive_anchor(model, model_xf)
	if not lit.is_empty():
		return lit
	var pts := model_points(model, model_xf)
	if pts.size() < 8:
		return {}
	var tip_z := pts[0].z
	for p in pts:
		tip_z = minf(tip_z, p.z)
	# Нос — передние 30 см кузова (все машины пака приведены к длине 3.2 м).
	var y_min := 1e9
	var y_max := -1e9
	for p in pts:
		if p.z > tip_z + 0.30:
			continue
		y_min = minf(y_min, p.y)
		y_max = maxf(y_max, p.y)
	if y_min > y_max:
		return {}
	# Чуть выше середины носа: у грузовика фара окажется высоко, у
	# «плоской» машины низко — доля работает на обеих.
	# Доли — общие, у аркадных машин с нарисованными круглыми фарами —
	# свои (ARCADE_BODIES["lamp"]): id модели лежит в мета car_id.
	var fy := 0.55
	var fx := 0.60
	if model.has_meta("car_id"):
		var geo: Dictionary = CarModelLibrary.ARCADE_BODIES.get(
				CarModelLibrary.base_id(str(model.get_meta("car_id"))), {})
		if geo.has("lamp"):
			fx = (geo["lamp"] as Vector2).x
			fy = (geo["lamp"] as Vector2).y
	var lamp_y := y_min + (y_max - y_min) * fy
	# Полуширина носа на высоте фары.
	var half := 0.0
	for p in pts:
		if p.z > tip_z + 0.30 or absf(p.y - lamp_y) > 0.14:
			continue
		half = maxf(half, absf(p.x))
	if half < 0.12:
		return {}
	# Лампа целиком внутри этой полуширины: центр на 0.60, половина
	# ширины 0.275 — край на 0.875 полуширины, до борта ещё есть запас.
	var lamp_x := half * fx
	var lamp_w := minf(half * 0.55, 0.26)
	# Кромка кузова у ВНЕШНЕГО края лампы, а не в середине носа: нос
	# скруглён, к краям поверхность уходит назад, и по середине лампа
	# садилась на 5-10 см впереди борта — висела в воздухе (wildthing).
	# Если у самого края вершин не нашлось (модель низкополигональная) —
	# расширяем окно и в крайнем случае берём кончик носа.
	var front_z := tip_z
	for tol: float in [0.06, 0.12, 0.24]:
		var z := _front_z(pts, lamp_x + lamp_w * 0.5, tol,
				lamp_y, maxf(lamp_w * 0.3, 0.06))
		if z < 1e8:
			front_z = z
			break
	return {"x": lamp_x, "y": lamp_y, "z": front_z, "w": lamp_w}


## Якорь фары по СВЕТЯЩИМСЯ треугольникам модели: у мешей с текстурой
## эмиссии (советский пак) берём треугольники, чей UV-центроид попадает в
## клетку фары (жёлтая (255,229,112) в emission.png; красная — стоп-сигналы,
## их отсекаем и по цвету, и по положению: только передняя половина).
## Возвращает {x, y, z, w} в осях машины или пустой словарь.
static func _emissive_anchor(model: Node3D, model_xf: Transform3D) -> Dictionary:
	var xs := PackedFloat32Array()
	var ys := PackedFloat32Array()
	var zs := PackedFloat32Array()
	var stack: Array = [[model, model_xf]]
	var z_min := 1e9
	var z_max := -1e9
	while not stack.is_empty():
		var item: Array = stack.pop_back()
		var node: Node3D = item[0]
		var xf: Transform3D = item[1]
		if node.has_meta("wheel_radius") or CarModelLibrary.is_tuning_part(node) \
				or _is_decoration(node):
			continue
		for child in node.get_children():
			if child is Node3D:
				stack.append([child, xf * (child as Node3D).transform])
		var mi := node as MeshInstance3D
		if mi == null or mi.mesh == null:
			continue
		var mat := mi.material_override as BaseMaterial3D
		if mat == null or not mat.emission_enabled or mat.emission_texture == null:
			continue
		var img := (mat.emission_texture as Texture2D).get_image()
		if img == null:
			continue
		if img.is_compressed():
			img.decompress()
		var w := img.get_width()
		var h := img.get_height()
		for si in mi.mesh.get_surface_count():
			var arr := mi.mesh.surface_get_arrays(si)
			var verts: PackedVector3Array = arr[Mesh.ARRAY_VERTEX]
			var uvs: PackedVector2Array = arr[Mesh.ARRAY_TEX_UV]
			var idx: PackedInt32Array = arr[Mesh.ARRAY_INDEX]
			if uvs.is_empty():
				continue
			var n := idx.size() / 3 if idx.size() > 0 else verts.size() / 3
			for t in n:
				var i0 := idx[t * 3] if idx.size() > 0 else t * 3
				var i1 := idx[t * 3 + 1] if idx.size() > 0 else t * 3 + 1
				var i2 := idx[t * 3 + 2] if idx.size() > 0 else t * 3 + 2
				var c := xf * ((verts[i0] + verts[i1] + verts[i2]) / 3.0)
				z_min = minf(z_min, c.z)
				z_max = maxf(z_max, c.z)
				var uv := (uvs[i0] + uvs[i1] + uvs[i2]) / 3.0
				var px := Vector2i(posmod(int(uv.x * w), w), posmod(int(uv.y * h), h))
				var col := img.get_pixelv(px)
				# Жёлтая клетка фар: яркая, с заметной долей синего; красная
				# (стопы) отсеивается по g/b.
				if col.r > 0.8 and col.g > 0.7 and col.b > 0.3:
					xs.append(c.x)
					ys.append(c.y)
					zs.append(c.z)
	if xs.size() < 2:
		return {}
	# Только передняя половина кузова (нос в -Z).
	var mid := (z_min + z_max) * 0.5
	var n_f := 0
	for i in xs.size():
		if zs[i] <= mid:
			n_f += 1
	if n_f < 1:
		return {}
	# Светящихся пятен спереди бывает НЕСКОЛЬКО (фара + подфарник/
	# габарит на крыле у Нивы vz08/vz09): среднее по всем ложилось между
	# ними, в воздух на 12 см от кузова («фары висят в воздухе», жалоба
	# 07.09). Берём главное пятно: медоид (точку с наименьшей суммой
	# расстояний до остальных) и всё в 15 см вокруг него, — и центр, и
	# кромку считаем по нему.
	var best_i := -1
	var best_sum := 1e18
	for i in xs.size():
		if zs[i] > mid:
			continue
		var sum := 0.0
		for j in xs.size():
			if zs[j] > mid:
				continue
			sum += Vector3(absf(xs[i]), ys[i], zs[i]).distance_to(
					Vector3(absf(xs[j]), ys[j], zs[j]))
		if sum < best_sum:
			best_sum = sum
			best_i = i
	var med := Vector3(absf(xs[best_i]), ys[best_i], zs[best_i])
	var cx := 0.0
	var cy := 0.0
	var cz := 0.0
	var c_lo := 1e9
	var c_hi := -1e9
	var n_c := 0
	for i in xs.size():
		if zs[i] > mid:
			continue
		var q := Vector3(absf(xs[i]), ys[i], zs[i])
		if q.distance_to(med) > 0.15:
			continue
		cx += q.x
		cy += q.y
		# Кромка — СРЕДНЯЯ z пятна, а не самая передняя: на скошенной
		# фаре (Нива, Копейка) передний край пятна на 5-6 см впереди его
		# середины, и лампа, посаженная по краю, торчала из кузова.
		cz += q.z
		c_lo = minf(c_lo, q.x)
		c_hi = maxf(c_hi, q.x)
		n_c += 1
	var lamp_w := clampf((c_hi - c_lo) + 0.06, 0.14, 0.34)
	return {"x": cx / n_c, "y": cy / n_c, "z": cz / n_c, "w": lamp_w}


## Кромка кузова в окошке вокруг точки (|x| = x_at, y = y_at): средняя z
## вершин окошка в первых 10 см от самой передней. Брали ровно минимум:
## на скошенном носу единственная вершина у края окошка выносила лампу на
## 5-8 см перед поверхностью — «фара в воздухе» (07.09). Окошко тянется
## вдоль всего борта, поэтому усреднять можно только у самого носа.
## 1e9 — в окошке пусто.
static func _front_z(pts: PackedVector3Array, x_at: float, x_tol: float,
		y_at: float, y_tol: float) -> float:
	var zs := PackedFloat32Array()
	var z_min := 1e9
	for p in pts:
		if absf(absf(p.x) - x_at) > x_tol or absf(p.y - y_at) > y_tol:
			continue
		zs.append(p.z)
		z_min = minf(z_min, p.z)
	if zs.is_empty():
		return 1e9
	var sum := 0.0
	var n := 0
	for z in zs:
		if z <= z_min + 0.10:
			sum += z
			n += 1
	return sum / n


## Приставные детали тюнинга (мотор на капоте, спойлер, выхлоп) в замер
## фар не входят — см. CarModelLibrary.is_tuning_part: у Стрелы (ac1) мотор
## №5 торчал перед бампером, «нос» считался по нему, и лампы висели
## впереди машины (жалоба 07.09).
## Вершины модели в осях МАШИНЫ, без колёс (колесо в пивоте с мета
## wheel_radius — его целиком пропускаем, иначе «нос» ловит переднее
## колесо и лампы уезжают вниз и вбок).
## Украшения, которые НЕ кузов и в замер фар не входят (08.09): неоновая
## подсветка — квад 2.7 × 4.3 м ПОД машиной (кузов 3.2 м), он выступал на
## полметра перед бампером, «нос» считался по нему на высоте пола, и лампы
## Малыша с неоном лежали на дороге перед машиной («фары по-прежнему
## впереди машины»); дубль кузова с полосой ("<кузов>_line") — тот же
## кузов, вынесенный по нормали, кромку он лишь чуть сдвигает.
static func _is_decoration(node: Node) -> bool:
	var n := String(node.name)
	return n == "Underglow" or n == "Glow" or n == "NeonLight" \
			or n.ends_with("_line")


static func model_points(model: Node3D, model_xf: Transform3D
		) -> PackedVector3Array:
	var out := PackedVector3Array()
	var stack: Array = [[model, model_xf]]
	while not stack.is_empty():
		var item: Array = stack.pop_back()
		var node: Node3D = item[0]
		var xf: Transform3D = item[1]
		if node.has_meta("wheel_radius") or CarModelLibrary.is_tuning_part(node) \
				or _is_decoration(node):
			continue
		var mi := node as MeshInstance3D
		if mi != null and mi.mesh != null:
			for v in mi.mesh.get_faces():
				out.append(xf * v)
		for child in node.get_children():
			if child is Node3D:
				stack.append([child, xf * (child as Node3D).transform])
	return out


## Форма корпуса — «санки»: плоское днище-упор (не даёт провалиться под
## дорогу при пробое подвески) со скошенными носом и кормой (чтобы не
## втыкаться в трамплины, а заезжать на них).
func _build_collision() -> void:
	var col := CollisionShape3D.new()
	col.name = "BodyShape"
	var shape := ConvexPolygonShape3D.new()
	var pts := PackedVector3Array()
	for sx: float in [-0.85, 0.85]:
		for sz: float in [-1.5, 1.5]:
			pts.append(Vector3(sx, 0.70, sz))  # верхняя плита
			pts.append(Vector3(sx, 0.05, sz))  # нижняя кромка носа/кормы
		for sz: float in [-1.1, 1.1]:
			# Днище (короче корпуса). Было -0.28: при рабочем прогибе
			# подвески (~0.25) клиренс оставался ~13 см, и на любом
			# переносе веса днище чиркало по полотну, ловя внутренние
			# рёбра тримеша, — серийные «прыжки на ровном» с потерей
			# скорости. -0.12 даёт ~29 см: при обычной езде кузов НЕ
			# касается дороги вовсе (урок из WaterSlides: не давать телу
			# трогать фасеточный меш); упор от провала под дорогу
			# по-прежнему срабатывает раньше полного пробоя пружин.
			pts.append(Vector3(sx, -0.12, sz))
	shape.points = pts
	col.shape = shape
	add_child(col)


## Голубая полупрозрачная «скорлупа льда» — видна, пока действует
## заморозка (машина «синеет»).
func _build_ice_shell() -> void:
	_ice_shell = MeshInstance3D.new()
	_ice_shell.name = "IceShell"
	var box := BoxMesh.new()
	box.size = Vector3(2.0, 1.1, 3.4)
	_ice_shell.mesh = box
	_ice_shell.position.y = 0.45
	_ice_shell_base = _ice_shell.transform
	# Едет с КАРТИНКОЙ машины, а не с телом (см. _process).
	_ice_shell.top_level = true
	var mat := StandardMaterial3D.new()
	mat.albedo_color = Color(0.45, 0.7, 1.0, 0.45)
	mat.transparency = BaseMaterial3D.TRANSPARENCY_ALPHA
	mat.emission_enabled = true
	mat.emission = Color(0.3, 0.55, 1.0)
	mat.emission_energy_multiplier = 0.7
	_ice_shell.material_override = mat
	_ice_shell.visible = false
	add_child(_ice_shell)


## Сфера ЩИТА (08.09): полупрозрачный пузырь вокруг машины, виден, пока
## действует щит; цвет — по уровню (SHIELD_COLORS, см. _tick_shield).
## Как скорлупа льда — top_level и едет с картинкой машины (_process).
func _build_shield() -> void:
	_shield_mesh = MeshInstance3D.new()
	_shield_mesh.name = "Shield"
	var sphere := SphereMesh.new()
	sphere.radius = 2.3
	sphere.height = 4.6
	sphere.radial_segments = 32
	sphere.rings = 16
	_shield_mesh.mesh = sphere
	_shield_mesh.position.y = 0.55
	# Кузов 3.2 × 1.7 м: пузырь чуть вытянут по курсу и приплюснут.
	_shield_mesh.scale = Vector3(0.95, 0.72, 1.15)
	_shield_base = _shield_mesh.transform
	_shield_mesh.top_level = true
	_shield_mesh.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
	_shield_mat = StandardMaterial3D.new()
	_shield_mat.transparency = BaseMaterial3D.TRANSPARENCY_ALPHA
	_shield_mat.shading_mode = BaseMaterial3D.SHADING_MODE_UNSHADED
	_shield_mat.cull_mode = BaseMaterial3D.CULL_DISABLED
	_shield_mat.emission_enabled = true
	_shield_mat.emission_energy_multiplier = 1.2
	_shield_mesh.material_override = _shield_mat
	_shield_mesh.visible = false
	add_child(_shield_mesh)
	_tick_shield_look()


## Цвет и прозрачность сферы по уровню щита и остатку времени: пульсирует
## и гаснет в последние полсекунды.
func _tick_shield_look() -> void:
	if _shield_mat == null:
		return
	var c: Color = SHIELD_COLORS[clampi(_shield_level, 0, 3)]
	var pulse := 0.22 + 0.08 * sin(_shield_age * 9.0)
	var fade: float = clampf(_shield_time / 0.5, 0.0, 1.0)
	_shield_mat.albedo_color = Color(c.r, c.g, c.b, pulse * fade)
	_shield_mat.emission = c * (0.6 + 0.4 * fade)


## Дым из-под задних колёс — виден при сильном заносе (ручник в повороте,
## масло). Два CPUParticles3D у задних колёс; включаются в _physics_process.
## Клуб — билборд с мультяшной текстурой облачка (Epic Toon FX, атлас
## 2×2: каждой частице достаётся случайный кадр — клубы разной формы).
## Случайный поворот и рост клуба со временем жизни.
const SMOKE_TEX: Texture2D = preload("res://assets/fx/smoke_cloud_2x2.png")
const FIRE_TEX: Texture2D = preload("res://assets/fx/fire_6x3.png")
const RING_TEX: Texture2D = preload("res://assets/fx/ring_shockwave.png")


## Точки дыма в осях машины: строго ЗА задними колёсами, внутри колеи
## (x ±0.55) — на краю корпуса (±0.85) крупные клубы торчали по бокам.
const SMOKE_POINTS: Array[Vector3] = [Vector3(-0.55, 0.12, 1.5), Vector3(0.55, 0.12, 1.5)]


func _build_smoke() -> void:
	# На песчаной трассе пыль песочная (track ставится Main ДО add_child,
	# так что в _ready он уже известен; без track — обычный серый дым).
	var sand := track != null and track.kind == TrackBuilder.KIND_SAND
	var snow := track != null and track.kind == TrackBuilder.KIND_SNOW
	_smoke_spread = not OS.get_cmdline_user_args().has("--no-smoke-spread")
	for pt: Vector3 in SMOKE_POINTS:
		var p := make_smoke()
		tint_smoke(p, _smoke_color, sand, snow)
		p.position = pt
		add_child(p)
		_smoke.append(p)
	_smoke_prev.resize(_smoke.size())
	_smoke_prev_ok = false


## Клубы ОДНОГО КАДРА — вдоль пути, который колесо прошло за этот кадр
## (22.09, телефон: «дым выглядит иначе, пробелы между облачками слишком
## большие»). CPUParticles3D рождает все клубы кадра в ОДНОЙ точке — где
## эмиттер стоит сейчас; при 60 кадрах/с на 20 м/с это шаг 0,33 м, и
## клубы (0,7 м × рост) перекрываются, а телефон рисует 25–30 кадров/с:
## по 4–5 клубов кучкой через каждые 0,7–0,8 м — «тучки с пробелами».
## Лечение: область рождения — коробка от прошлого положения точки до
## нынешнего (эмиттер повёрнут вдоль отрезка), так что клубы кадра ложатся
## по пути равномерно при любой частоте кадров. Отрезок длиннее 4 м —
## телепорт (спавн, ресинк марионетки), не размазываем.
func _spread_smoke(xf: Transform3D) -> void:
	if not _smoke_spread or _smoke.is_empty():
		return
	for i in _smoke.size():
		var p := _smoke[i]
		var cur := xf * SMOKE_POINTS[i]
		var seg := cur - _smoke_prev[i] if _smoke_prev_ok else Vector3.ZERO
		_smoke_prev[i] = cur
		if not p.emitting:
			continue
		var len := seg.length()
		if len > 4.0:
			seg = Vector3.ZERO
			len = 0.0
		var basis := Basis.IDENTITY
		var flat := Vector3(seg.x, 0.0, seg.z)
		if flat.length() > 0.02:
			basis = Basis.looking_at(flat.normalized(), Vector3.UP)
		p.global_transform = Transform3D(basis, cur - seg * 0.5)
		p.emission_shape = CPUParticles3D.EMISSION_SHAPE_BOX
		p.emission_box_extents = Vector3(0.04, 0.02, maxf(len * 0.5, 0.02))
	_smoke_prev_ok = true


## Эмиттер дыма из-под колеса (без цвета — см. tint_smoke). Статический:
## им же дымит машина на подиуме гаража (CarSelect), когда куплен или
## примерен цветной дым. Шлейф короткий: жизнь 0.5 с и слабый разлёт.
static func make_smoke() -> CPUParticles3D:
	# Клуб рождается небольшим, быстро набухает и слегка дорастает.
	var growth := Curve.new()
	growth.add_point(Vector2(0.0, 0.5))
	growth.add_point(Vector2(0.3, 1.0))
	growth.add_point(Vector2(1.0, 1.45))
	var p := CPUParticles3D.new()
	p.emitting = false
	# 04.09 (утро): было 16 клубов по 0.5 с и одного размера — читалось как
	# ряд одинаковых картинок; крупные и разные оставили, но их стало 7 на
	# 0.8 с, и на скорости (эмиттер мировой, машина уезжает) клубы легли с
	# метровыми промежутками — «маленькие тучки с большими промежутками»
	# (жалоба 04.09, вечер). Частота вернулась (18 на 0.6 с ≈ 30 клубов в
	# секунду — как было), но клубы остались КРУПНЫМИ и разными: след
	# сплошной. Жизнь короче — шлейф не растягивается на пол-трассы.
	# 08.09 («между облачками большой зазор»): 18 → 40 на те же 0.6 с
	# (≈ 67 клубов/с на колесо) — на 20 м/с между соседними клубами 0.3 м
	# вместо 0.67, клубы (0.7 м × рост) перекрываются с рождения.
	# Тем же днём «ещё плотнее»: 40 → 70 (≈ 117 клубов/с, шаг 0.17 м) и
	# клуб рождается крупнее (кривая роста стартует с 0.5, а не 0.35).
	# 09.09 («след от дыма слишком длинный»): жизнь 0.6 → 0.35 с — шлейф
	# на 20 м/с укоротился с 12 до 7 м; число клубов срезано в той же
	# пропорции (70 → 41), чтобы плотность (≈117 клубов/с) не изменилась.
	# 28.09 («дым поплотнее — не больше клубов, а ближе друг к другу»):
	# число то же (41), жизнь 0.35 → 0.28 с — те же клубы на более коротком
	# шлейфе (на 20 м/с 5.6 м вместо 7, шаг 0.14 м вместо 0.17); разлёт
	# вбок/вверх меньше (spread 35 → 20°, скорость до 0.9 вместо 1.4) —
	# клубы держатся линией и не расходятся; клуб 0.7 → 0.8 м и держит
	# непрозрачность до середины жизни (см. tint_smoke).
	p.amount = 41
	p.lifetime = 0.28
	p.local_coords = false   # клубы остаются позади машины
	p.direction = Vector3.UP
	p.spread = 20.0
	p.gravity = Vector3(0.0, 1.0, 0.0)
	p.initial_velocity_min = 0.3
	p.initial_velocity_max = 0.9
	p.angle_min = 0.0        # случайный поворот билборда
	p.angle_max = 360.0
	p.angular_velocity_min = -40.0
	p.angular_velocity_max = 40.0
	p.scale_amount_min = 0.8
	p.scale_amount_max = 1.7
	p.scale_amount_curve = growth
	# Случайный кадр атласа 2×2 на всю жизнь частицы (анимация не
	# крутится — у частицы случайный anim_offset).
	p.anim_offset_min = 0.0
	p.anim_offset_max = 1.0
	var quad := QuadMesh.new()
	quad.size = Vector2(0.8, 0.8)
	var mat := StandardMaterial3D.new()
	mat.transparency = BaseMaterial3D.TRANSPARENCY_ALPHA
	mat.shading_mode = BaseMaterial3D.SHADING_MODE_UNSHADED
	mat.billboard_mode = BaseMaterial3D.BILLBOARD_PARTICLES
	mat.particles_anim_h_frames = 2
	mat.particles_anim_v_frames = 2
	mat.particles_anim_loop = false
	mat.vertex_color_use_as_albedo = true
	mat.albedo_texture = SMOKE_TEX
	quad.material = mat
	p.mesh = quad
	return p


## Цвет дыма: купленный в тюнинге цвет (имя из CarModelLibrary.ARCADE_COLORS
## — светлый клуб, гаснущий в чистый цвет), иначе песочная пыль (sand) или
## обычный серый дым.
static func tint_smoke(p: CPUParticles3D, color: String, sand: bool,
		snow := false) -> void:
	var grad := Gradient.new()
	if CarModelLibrary.FX_COLORS.has(color):
		var c := CarModelLibrary.fx_color(color)
		# Белый и чёрный (04.09): белый — чуть плотнее обычного серого,
		# чёрный — копоть: тёмное ядро, гаснет в чёрный.
		var light := c.lerp(Color.WHITE, 0.35)
		if color == "black":
			light = Color(0.16, 0.16, 0.16)
		grad.set_color(0, Color(light.r, light.g, light.b, 0.9))
		grad.set_color(1, Color(c.r, c.g, c.b, 0.0))
	elif sand:
		grad.set_color(0, Color(0.87, 0.74, 0.5, 0.8))
		grad.set_color(1, Color(0.84, 0.72, 0.5, 0.0))
	elif snow:
		# Зима: из-под колёс летит снежная пыль — белая, плотнее дыма.
		grad.set_color(0, Color(0.97, 0.98, 1.0, 0.9))
		grad.set_color(1, Color(0.9, 0.94, 1.0, 0.0))
	else:
		grad.set_color(0, Color(0.92, 0.92, 0.92, 0.85))
		grad.set_color(1, Color(0.85, 0.85, 0.85, 0.0))
	# Плотность (28.09): клуб не тает с рождения, а держит почти всю
	# непрозрачность до середины жизни и гаснет во второй половине.
	var c0 := grad.get_color(0)
	var mid := c0.lerp(grad.get_color(1), 0.35)
	grad.add_point(0.5, Color(mid.r, mid.g, mid.b, c0.a * 0.85))
	p.color_ramp = grad


## Жизнь языка пламени выхлопа: без цвета — бело-жёлтое ядро у сопла →
## оранжевый → тёмно-красный гаснущий кончик (при ADD тёмный цвет сам
## сходит на нет); с купленным цветом дыма — светлое ядро того же цвета
## → чистый цвет → тёмный кончик.
static func flame_ramp(color: String) -> Gradient:
	var grad := Gradient.new()
	if CarModelLibrary.FX_COLORS.has(color):
		var c := CarModelLibrary.fx_color(color)
		var core := c.lerp(Color.WHITE, 0.6)
		var dark := c.darkened(0.6)
		if color == "black":
			# Аддитивно чёрный невидим — «чёрное пламя» рисуем тёмно-серым
			# с тусклым серым ядром: читается как копоть из трубы.
			core = Color(0.55, 0.55, 0.55)
			c = Color(0.3, 0.3, 0.3)
			dark = Color(0.12, 0.12, 0.12)
		grad.set_color(0, Color(core.r, core.g, core.b, 1.0))
		grad.set_color(1, Color(dark.r, dark.g, dark.b, 0.0))
		grad.add_point(0.3, Color(c.r, c.g, c.b, 1.0))
		grad.add_point(0.65, Color(dark.r, dark.g, dark.b, 0.6))
		return grad
	grad.set_color(0, Color(1.0, 0.97, 0.75, 1.0))
	grad.set_color(1, Color(0.55, 0.08, 0.01, 0.0))
	grad.add_point(0.3, Color(1.0, 0.62, 0.12, 1.0))
	grad.add_point(0.65, Color(0.95, 0.3, 0.03, 0.6))
	return grad


## Косметика из id машины (Main._set_car_model): цвет дыма из-под колёс и
## пламени выхлопа — из токена "-m<цвет>". Неон под днищем — часть
## модели (CarModelLibrary.build), тут не нужен.
func apply_fx(id: String) -> void:
	_smoke_color = str(CarModelLibrary.parse_cfg(id).get("smoke", ""))
	var sand := track != null and track.kind == TrackBuilder.KIND_SAND
	var snow := track != null and track.kind == TrackBuilder.KIND_SNOW
	for p in _smoke:
		tint_smoke(p, _smoke_color, sand, snow)
	if _boost_flame:
		_boost_flame.color_ramp = flame_ramp(_smoke_color)


## Огонь из выхлопа — бьёт из кормы, пока действует ускорение (бонус BOOST
## или плита-ускоритель). Языки пламени — АНИМИРОВАННЫЕ кадры огня из
## Epic Toon FX (атлас 6×3: у частицы случайный стартовый кадр, дальше
## листается по жизни — пламя «пляшет»). Аддитивное смешивание оставлено:
## перекрывающиеся языки высветляются до жёлто-белого и «светятся».
func _build_boost_flame() -> void:
	var tex: Texture2D = FIRE_TEX

	var shrink := Curve.new()
	shrink.add_point(Vector2(0.0, 1.0))
	shrink.add_point(Vector2(1.0, 0.05))
	var p := CPUParticles3D.new()
	p.emitting = false
	# 04.09 (утро): 30 языков по 0.13 с выстраивались в цепочку одинаковых
	# картинок; их сделали крупнее и оставили 10 — и на скорости струя
	# рассыпалась на отдельные тучки с промежутками (жалоба 04.09, вечер:
	# эмиттер мировой, за 0.02 с между языками машина уезжает на полметра).
	# 08.09 («выхлоп плотнее и короче»): струя теперь В ОСЯХ МАШИНЫ
	# (local_coords) — при мировых координатах на ходу 25 м/с хвост
	# тянулся на 0.18 с × 25 = 4.5 м и на скорости редел; в осях машины
	# длина струи — только собственная скорость языков (≈ 0.7-1 м) и от
	# хода не зависит. Узел top_level и едет за КАРТИНКОЙ машины (см.
	# _process, как фары), иначе на теле он бы дрожал на шаг физики.
	p.amount = 36
	p.lifetime = 0.16
	p.local_coords = true
	# Почти горизонтально назад (+Z): струя из выхлопной трубы, а не костёр
	# на бампере — подъём убран, конус узкий.
	p.direction = Vector3(0.0, 0.04, 1.0)
	p.spread = 4.0
	p.gravity = Vector3.ZERO
	p.initial_velocity_min = 3.5
	p.initial_velocity_max = 5.5
	# Кадры огня в атласе направленные (языки вверх): случайный поворот
	# превращал струю в россыпь «осколков» — поворот не трогаем, пляшет
	# сама анимация кадров и разброс размера.
	p.angle_min = -12.0
	p.angle_max = 12.0
	p.scale_amount_min = 0.5
	p.scale_amount_max = 0.8
	p.scale_amount_curve = shrink
	# Атлас fire_6x3 — анимация ДОГОРАНИЯ: крупные языки только в верхнем
	# ряду (кадры 0-5), два нижних ряда — мелкие крошки. Раньше кадры
	# листались по всему атласу (offset 0..1, скорость 1-2), и 2/3 времени
	# каждый язык был крошкой — струя выходила рваной. Теперь язык живёт
	# в верхнем ряду: старт в кадрах 0-1, за жизнь доходит до кадра 5-6
	# (offset + speed × жизнь ≈ 0.33 — ровно ряд).
	p.anim_offset_min = 0.0
	p.anim_offset_max = 0.05
	p.anim_speed_min = 0.24
	p.anim_speed_max = 0.3
	var quad := QuadMesh.new()
	quad.size = Vector2(0.6, 0.6)
	var mat := StandardMaterial3D.new()
	mat.transparency = BaseMaterial3D.TRANSPARENCY_ALPHA
	# 08.09: смешивание вместо аддитивного — на светлом дне (трава,
	# асфальт в солнце) аддитивный оранжевый просвечивал и выглядел
	# жидким; непрозрачные языки читаются как плотное мультяшное пламя.
	mat.blend_mode = BaseMaterial3D.BLEND_MODE_MIX
	mat.shading_mode = BaseMaterial3D.SHADING_MODE_UNSHADED
	mat.billboard_mode = BaseMaterial3D.BILLBOARD_PARTICLES
	mat.particles_anim_h_frames = 6
	mat.particles_anim_v_frames = 3
	mat.particles_anim_loop = true   # offset+speed листают атлас по кругу
	mat.vertex_color_use_as_albedo = true
	mat.albedo_texture = tex
	quad.material = mat
	p.mesh = quad
	# Жизнь клуба — flame_ramp (обычное пламя или в цвет купленного дыма).
	p.color_ramp = flame_ramp(_smoke_color)
	# Ниже и ЗА бампером (кузов 3.2 м, корма на 1.6): при сопле на самом
	# бампере половина струи в изометрии ложилась на багажник — «зад горит».
	# 08.09: сопло опущено 0.3 → 0.2 м («огонь при ускорении пониже»).
	p.position = Vector3(0.0, 0.2, 1.85)
	_boost_flame_base = p.transform
	add_child(p)
	# За картинкой машины, а не за телом — ставится в _process.
	p.top_level = true
	_boost_flame = p


## Волна уплотнения перед носом — только III ступень турбины (08.09:
## «эффект, типа перед носом машины образуется волна как при переходе
## на гиперзвук»). Как конус Прандтля-Глоерта у самолёта: полупрозрачный
## белёсый конус остриём вперёд, и сквозь него от носа назад раз за
## разом уходят растущие кольца ударной волны (ring_shockwave из Epic
## Toon FX). Смешивание MIX, не аддитивное: белая волна на светлом
## полотне (песок, снег) аддитивно пропала бы вовсе. Узел top_level и,
## как пламя и фары, едет за КАРТИНКОЙ машины (см. _process); включает и
## гонит кольца _tick_effects. С плиты-ускорителя волны нет — плита не
## оружие игрока (см. apply_boost).
## 09.09 («эффект должен быть визуально больше и короче, полсекунды»):
## это ВСПЫШКА на SHOCK_TOTAL с в момент включения буста III, а не
## постоянный нимб на весь буст: крупный конус (основание 2.6 м, длина
## 1.6 м) и два кольца до 4.6 м, за полсекунды всё тает. Владелец
## запускает её из apply_boost, марионетка — по фронту значка буста.
## 09.09 («конус побольше, поближе к передку, и облако, как в реале»):
## конус 2.4 м длиной с основанием 3.8 м, основание отодвинуто НАЗАД на
## SHOCK_BACK — накрывает капот, а не висит перед бампером; у основания
## одноразовый выброс белёсых клубов (облако Прандтля-Глоерта — конденсат
## на скачке уплотнения), они сносятся назад вдоль кузова и тают за
## вспышку. Клубы в осях узла (local_coords) — облако едет с машиной.
const SHOCK_TOTAL := 0.5     # с — вся вспышка
const SHOCK_LEN := 2.4       # м — длина конуса
const SHOCK_BACK := 0.7      # м — основание конуса позади плоскости бампера
const SHOCK_NOSE := Vector3(0.0, 0.55, -1.7)   # нос: кузова пака 3.2 м (-1.6)

func _build_shock_fx() -> void:
	var root := Node3D.new()
	root.name = "ShockWave"
	root.visible = false
	add_child(root)
	root.top_level = true
	# Конус: CylinderMesh стоит вдоль Y, остриё (top_radius 0) — вверх;
	# поворот на -90° по X кладёт остриё на -Z, вперёд по ходу.
	var cone := MeshInstance3D.new()
	var cm := CylinderMesh.new()
	cm.top_radius = 0.0
	cm.bottom_radius = 1.9
	cm.height = SHOCK_LEN
	cm.radial_segments = 24
	cm.rings = 1
	cm.cap_bottom = false
	var cmat := StandardMaterial3D.new()
	cmat.transparency = BaseMaterial3D.TRANSPARENCY_ALPHA
	cmat.blend_mode = BaseMaterial3D.BLEND_MODE_MIX
	cmat.shading_mode = BaseMaterial3D.SHADING_MODE_UNSHADED
	cmat.cull_mode = BaseMaterial3D.CULL_DISABLED
	cmat.albedo_color = Color(0.8, 0.95, 1.0, 0.2)
	cm.material = cmat
	cone.mesh = cm
	cone.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
	# Весь конус ПЕРЕД машиной: основание на плоскости бампера, остриё в
	# SHOCK_LEN впереди — машина «толкает» волну носом. Первый вариант (база
	# 0.95 м, конус до середины капота) на снимке читался куполом над
	# кабиной, а не волной перед носом.
	cone.position = SHOCK_NOSE + Vector3(0.0, 0.0, SHOCK_BACK - cm.height * 0.5)
	cone.rotation_degrees = Vector3(-90.0, 0.0, 0.0)
	root.add_child(cone)
	_shock_cone = cone
	# Облако конденсата у основания конуса: кольцо клубов (атлас дыма),
	# разовый выброс назад вдоль кузова, рост и таяние за вспышку.
	var cloud := CPUParticles3D.new()
	cloud.emitting = false
	cloud.one_shot = true
	cloud.explosiveness = 1.0
	# Первый вариант (16 клубов × 1.6-2.6, альфа 0.8) на снимке был серой
	# копной, накрывшей и машину, и конус: клубы мельче, белее, реже и
	# летят назад быстрее — облако-«воротник» у основания конуса, кузов
	# и конус сквозь него читаются.
	cloud.amount = 12
	cloud.lifetime = SHOCK_TOTAL
	cloud.local_coords = true
	cloud.emission_shape = CPUParticles3D.EMISSION_SHAPE_RING
	cloud.emission_ring_axis = Vector3(0.0, 0.0, 1.0)
	cloud.emission_ring_radius = 1.7
	cloud.emission_ring_inner_radius = 1.2
	cloud.emission_ring_height = 0.2
	cloud.direction = Vector3(0.0, 0.15, 1.0)   # назад по ходу (+Z)
	cloud.spread = 25.0
	cloud.gravity = Vector3.ZERO
	cloud.initial_velocity_min = 5.0
	cloud.initial_velocity_max = 8.0
	cloud.angle_min = 0.0
	cloud.angle_max = 360.0
	cloud.scale_amount_min = 1.0
	cloud.scale_amount_max = 1.7
	var puff := Curve.new()
	puff.add_point(Vector2(0.0, 0.5))
	puff.add_point(Vector2(0.35, 1.0))
	puff.add_point(Vector2(1.0, 1.5))
	cloud.scale_amount_curve = puff
	cloud.anim_offset_min = 0.0
	cloud.anim_offset_max = 1.0
	var ramp := Gradient.new()
	# Цвет > 1: атлас дыма серый, множитель 1.8 выбеливает клуб до
	# конденсата (после умножения канал режется единицей).
	ramp.set_color(0, Color(1.8, 1.8, 1.8, 0.0))
	ramp.add_point(0.15, Color(1.8, 1.8, 1.85, 0.6))
	ramp.set_color(1, Color(1.6, 1.7, 1.8, 0.0))
	cloud.color_ramp = ramp
	var cq := QuadMesh.new()
	cq.size = Vector2(1.0, 1.0)
	var cmm := StandardMaterial3D.new()
	cmm.transparency = BaseMaterial3D.TRANSPARENCY_ALPHA
	cmm.shading_mode = BaseMaterial3D.SHADING_MODE_UNSHADED
	cmm.billboard_mode = BaseMaterial3D.BILLBOARD_PARTICLES
	cmm.particles_anim_h_frames = 2
	cmm.particles_anim_v_frames = 2
	cmm.particles_anim_loop = false
	cmm.vertex_color_use_as_albedo = true
	cmm.albedo_texture = SMOKE_TEX
	cq.material = cmm
	cloud.mesh = cq
	cloud.position = SHOCK_NOSE + Vector3(0.0, 0.0, SHOCK_BACK)
	root.add_child(cloud)
	_shock_cloud = cloud
	# Два кольца в противофазе — волна идёт непрерывно, без пауз.
	for i in 2:
		var ring := MeshInstance3D.new()
		var quad := QuadMesh.new()
		quad.size = Vector2(2.0, 2.0)   # квад в XY — поперёк хода
		var mat := StandardMaterial3D.new()
		mat.transparency = BaseMaterial3D.TRANSPARENCY_ALPHA
		mat.blend_mode = BaseMaterial3D.BLEND_MODE_MIX
		mat.shading_mode = BaseMaterial3D.SHADING_MODE_UNSHADED
		mat.cull_mode = BaseMaterial3D.CULL_DISABLED
		mat.albedo_texture = RING_TEX
		mat.albedo_color = Color(0.85, 0.96, 1.0, 0.0)
		quad.material = mat
		ring.mesh = quad
		ring.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
		ring.position = SHOCK_NOSE
		root.add_child(ring)
		_shock_rings.append(ring)
	_shock_fx = root


## Запустить вспышку волны (буст III включился). Повторный вызов во
## время вспышки начинает её заново.
func _start_shock() -> void:
	_shock_left = SHOCK_TOTAL
	if _shock_cloud != null:
		_shock_cloud.restart()


## Гонит вспышку: конус вспыхивает и тает, два кольца одно за другим от
## острия к бамперу, растут и тают. Вызывается из _tick_effects, пока
## _shock_left > 0.
func _tick_shock(delta: float) -> void:
	_shock_left = maxf(0.0, _shock_left - delta)
	var t := 1.0 - _shock_left / SHOCK_TOTAL   # 0 — начало, 1 — конец
	for i in _shock_rings.size():
		# Второе кольцо стартует на трети вспышки, оба гаснут к её концу.
		var ti := clampf((t - 0.3 * i) / (1.0 - 0.3 * i), 0.0, 1.0)
		var ring := _shock_rings[i]
		# Кольцо рождается у острия конуса 0.8 м, к бамперу дорастает до
		# 4.6 м — волна идёт по конусу назад.
		ring.scale = Vector3.ONE * (0.5 + 2.3 * ti)
		ring.position = SHOCK_NOSE + Vector3(0.0, 0.1 * ti,
				SHOCK_BACK - SHOCK_LEN * (1.0 - ti))
		var mat := (ring.mesh as QuadMesh).material as StandardMaterial3D
		mat.albedo_color.a = 0.0 if (i > 0 and ti <= 0.0) else (1.0 - ti) * (1.0 - 0.4 * ti)
	# Конус: быстрый всплеск (0.1 с) и плавное таяние до конца вспышки.
	var cmat := (_shock_cone.mesh as CylinderMesh).material as StandardMaterial3D
	cmat.albedo_color.a = 0.38 * minf(1.0, t * 5.0) * (1.0 - t)


## Подвинуть отметку на оси вслед за машиной. Раз за кадр физики: её просит
## и Main (ему нужен прогресс), и сама машина (ведение у стены, кламп курса,
## линия ИИ), а на «прыжке» поиск не бесплатный.
func sync_track_offset() -> void:
	if track == null:
		return
	# Ни одной отметки ещё не было (машину только что создали и поставили) —
	# сравнивать с прошлой нечего, берём её как после телепорта.
	if _offset_frame < 0:
		reset_track_offset()
		return
	var frame := Engine.get_physics_frames()
	if frame == _offset_frame:
		return
	_offset_frame = frame
	track_offset = track.closest_offset_near(global_position, track_offset)


## Запомнить положение тела этого кадра физики (см. _process: между ним и
## предыдущим и ставится картинка). Телепорт — сдвиг больше 4 м за тик —
## НЕ интерполируем: машина должна мигнуть на новое место, а не проехать
## призраком пол-трассы (респавн, догон дальнего снимка, «призрак»).
func _track_visual() -> void:
	_vis_prev = _vis_cur if _vis_on else global_transform
	_vis_cur = global_transform
	if _vis_prev.origin.distance_to(_vis_cur.origin) > 4.0:
		_vis_prev = _vis_cur
	_vis_on = true


## Где машина ВИДНА в этом кадре рендера (интерполированное положение тела).
## За телом тянутся не только модель, но и стрелка-указатель, значок эффекта
## и камера: если оставить их на теле, они поедут ступеньками 60 Гц, и
## машина будет «плыть» относительно собственной стрелки.
func visual_origin() -> Vector3:
	if not _vis_on:
		return global_position
	return _vis_prev.origin.lerp(
			_vis_cur.origin, Engine.get_physics_interpolation_fraction())


## После ТЕЛЕПОРТА (спавн, респавн, первый снимок марионетки) непрерывности
## нет — отметку берём глобальным поиском: машина в этот момент стоит на
## полотне, и он не ошибётся.
func reset_track_offset() -> void:
	if track == null:
		return
	track_offset = track._curve.get_closest_offset(global_position)
	_offset_frame = Engine.get_physics_frames()


func _physics_process(delta: float) -> void:
	if race != null and race.has_method("_wd_mark"):
		race._wd_mark("машина")
	sync_track_offset()
	# История позиций для отмотки лазера (см. past_position). До ранних
	# выходов: пишется и марионеткам, и ботам. 44 кадра ≈ 0.7 c.
	if Net.is_server():
		_pos_hist.push_back(global_position)
		if _pos_hist.size() > 44:
			_pos_hist.pop_front()
	# Пара положений тела для визуальной интерполяции (см. _process). Ведём
	# её для ВСЕХ машин, а не только для марионеток: тело шагает 60 раз в
	# секунду, а кадры рендера идут своим темпом, и на равных частотах эти
	# два ритма плывут друг относительно друга — то за кадр рендера пройдёт
	# два шага физики, то ни одного. Глаз читает это как дрожание ВСЕГО
	# кадра; своя машина стоит в центре и потому кажется ровной, а вот
	# соперники и трасса «дёргаются» — ровно та жалоба, что осталась после
	# кэша моделей и потока снимков 60/с.
	_track_visual()
	if net_role == NetRole.PUPPET:
		# Таймеры эффектов тикают и у марионетки: серверу нужен живой
		# «призрак» для снимков, а марионетке на клиенте — его мигание.
		_tick_effects(delta)
		# Сервер: выстрел живого игрока. Его машина здесь марионетка
		# (клиент-авторитетна), но оружие по-прежнему применяет сервер —
		# иначе снаряд бил бы по-разному на каждом экране.
		if net_fire:
			net_fire = false
			use_weapon()
		# Искры о борт у чужой машины (09.09): её _wall_slide не идёт,
		# рисуем по положению — на клиенте, где есть экран.
		if not Net.is_server():
			_puppet_wall_sparks(delta)
		# Движение к снимку — здесь, в ФИЗИКЕ. Перенос в _process (ради
		# плавности на мониторах >60 Гц) ПРОБОВАН и ОТКАЧЕН: метрика
		# стенда в headless рухнула с 2.6% до 57% с 40 рывками назад —
		# на реальный рендер это не переносится один в один, но выпускать
		# путь, который собственный стенд не может проверить, нельзя.
		# Если жалобы на дрожание на высокогерцовых мониторах останутся —
		# правильное решение это встроенная интерполяция физики Godot 4.4+.
		_follow_snapshot(delta)
		return
	# Пауза перед появлением: тело заморожено и спрятано, ни подвеска, ни
	# управление, ни клампы ему сейчас не нужны — тикают только таймеры
	# (в них же и обратный отсчёт появления).
	if _respawn_wait > 0.0:
		_tick_effects(delta)
		# Тело — ЖЁСТКО на месте взрыва (07.09). Замороженное тело всё же
		# сдвигалось: сетевой стенд TestNetCam ловил уходы своей машины на
		# 0.5–12 м за паузу (частью — отбросы решателя, частью — не
		# найденный источник), камера уезжала за невидимой машиной и потом
		# прыгала обратно к точке появления — «камера прыгает на того, кто
		# уничтожил, и возвращается». Пин снимает все варианты разом.
		if _respawn_own:
			global_transform = _death_xf
			linear_velocity = Vector3.ZERO
			angular_velocity = Vector3.ZERO
		return
	# Кап «депенетрации» от марионетки. Чужая машина по сети — замороженное
	# кинематическое тело, которое ТЕЛЕПОРТИРУЕТСЯ к снимкам; шагнув в наш
	# кузов (особенно на рывке канала), решатель выдавливает нас диким
	# разовым импульсом — тот самый «огромный импульс ускорения при ударе».
	# Всё, что физика добавила к скорости сверх конца нашего прошлого кадра,
	# ограничиваем 5 м/с. Честный рикошет машин добавляется НАШИМ импульсом
	# в _bounce_off_cars (кап его не трогает — тот идёт позже в этом же
	# кадре), а толчок взрыва защищён окном _blast_time.
	# Касание марионетки смотрим ПО ТЕКУЩЕМУ списку контактов, а не по
	# флагу с прошлого кадра (_puppet_touch): флаг взводился на кадр ПОЗЖЕ
	# удара, и самый первый — самый дикий — импульс от прыгнувшей в нас
	# марионетки проходил мимо капа. Ровно это игрок и ловил: «при рывке
	# врезаются в меня — огромный импульс, вылетаю за трассу».
	if _blast_time <= 0.0:
		var puppet_now := false
		for body in get_colliding_bodies():
			var oc := body as Car
			if oc != null and oc.net_role == NetRole.PUPPET:
				puppet_now = true
				break
		if puppet_now or _puppet_touch:
			var dv_solver := linear_velocity - _post_vel
			if dv_solver.length() > 5.0:
				linear_velocity = _post_vel + dv_solver.limit_length(5.0)
	_puppet_touch = false   # заново выставит _bounce_off_cars этим кадром
	_clamp_inside_walls()
	_apply_suspension(delta)
	var on_ground := _grounded_wheels >= 2
	var hh := linear_velocity
	hh.y = 0.0
	# В окне защиты приземления память затухает еле-еле: иначе серия
	# кадров-«укусов» при скрежете корпуса сползает и память, и скорость.
	var decay := 5.0 if _land_protect > 0.0 else 30.0
	_recent_hspeed = maxf(0.0, _recent_hspeed - decay * delta)
	if hh.length() >= _recent_hspeed:
		_recent_hspeed = hh.length()
		# Направление запоминаем на пике — ДО удара: если удар развернёт
		# скорость, восстанавливать надо прежний курс, а не задний ход.
		if _recent_hspeed > 1.0:
			_recent_hdir = hh / _recent_hspeed
	# Песчаная трасса: за кромкой полотна — рыхлый песок. Тяга и потолок
	# скорости режутся в _drive, из-под колёс всегда идёт песчаная пыль.
	_on_sand = alive and on_ground and track != null \
			and track.kind == TrackBuilder.KIND_SAND \
			and track.distance_from_axis_at(global_position, track_offset) \
			> track.half_width_at_offset(track_offset)
	if alive and controls_enabled:
		if is_player and not debug_autodrive:
			_player_control(delta, on_ground)
		else:
			_ai_control(delta, on_ground)
	elif alive and race_over and on_ground:
		# После финиша машина плавно тормозит до полной остановки:
		# тормозной силой против хода, остаток скорости ниже 0.5 м/с
		# обнуляем (иначе на уклоне машина ползла бы вечно).
		var brake_h := linear_velocity
		brake_h.y = 0.0
		if brake_h.length() > 0.5:
			apply_central_force(
					-brake_h.normalized() * brake_power * mass * 0.1)
		else:
			linear_velocity.x = 0.0
			linear_velocity.z = 0.0
		angular_velocity.y = lerpf(angular_velocity.y, 0.0, 10.0 * delta)
	_jump_time = maxf(0.0, _jump_time - delta)
	_jump_cd = maxf(0.0, _jump_cd - delta)
	_bump_spin_time = maxf(0.0, _bump_spin_time - delta)
	_protect_landing_speed(on_ground, delta)
	if alive:
		_bounce_off_cars()
	# Приземление после настоящего прыжка (не подскока на кочке).
	if on_ground and alive and _air_time > 0.45:
		_haptic(int(40.0 + minf(_air_time, 1.5) * 50.0),
				0.35 + minf(_air_time, 1.5) * 0.35)
	_air_time = 0.0 if on_ground else _air_time + delta
	_ground_time = _ground_time + delta if on_ground else 0.0
	if alive and not on_ground:
		# Прижим в полёте: тяжёлая машина быстро возвращается на асфальт —
		# чувство массы. Вниз сильнее, чем вверх, чтобы прыжок не задушить
		# (высота прыжка считается от «вверх»-ветки: g_up ≈ 14.8).
		# Сила НАРАСТАЕТ за 0.3 с полёта: микро-подлёты на стыках полотна
		# прижима не чувствуют — иначе он вбивал машину в асфальт на каждом
		# стыке, и серия ударов заметно съедала скорость.
		var ramp_t: float = clampf(_air_time / 0.3, 0.0, 1.0)
		var extra := (14.0 if linear_velocity.y < 0.0 else 5.0) * ramp_t
		apply_central_force(Vector3.DOWN * extra * mass)
	if alive and on_ground:
		# Отскок от земли РАЗРЕШЁН (аркадный подскок после жёсткой посадки),
		# но ограничен 3 м/с — депенетрация кузова иногда даёт дикие
		# выбросы. Главное, чтобы подскок был ПАРАЛЛЕЛЬНО земле — за это
		# отвечает выравнивание ниже и «нормаль-память» в полётной ветке.
		# Подъёмы/трамплины не страдают (там v·n ≈ 0), после прыжка —
		# клапан _jump_time.
		if _jump_time <= 0.0:
			var vn := linear_velocity.dot(_ground_normal)
			# Сразу после посадки разрешаем 3 м/с (аркадный отскок), а при
			# УСТОЯВШЕЙСЯ езде по ровному — только 1 м/с: днище, чиркая по
			# полотну, ловит внутренние рёбра треугольников коллизии, и
			# машина «подпрыгивала на ровном месте». На склонах и
			# трамплинах (нормаль наклонена) строгий клапан не применяем —
			# там vn законно растёт на переломах профиля.
			var allowed := 3.0
			if _ground_time > 0.35 and _ground_normal.y > 0.995:
				allowed = 0.6
				# Фантомный удар о ребро бьёт в угол днища и даёт
				# мгновенный ТАНГАЖ («подбрасывает перед на ровном»).
				# На установившейся ровной езде резких крена/тангажа
				# быть не может — жёстко ограничиваем. Наезд на трамплин
				# не задет: там нормаль опоры наклоняется, и ветка
				# выключается (порог 0.995 выше cos 9° = 0.988).
				var spin_h := angular_velocity
				spin_h.y = 0.0
				if spin_h.length() > 1.2:
					spin_h = spin_h.limit_length(1.2)
					angular_velocity = Vector3(
							spin_h.x, angular_velocity.y, spin_h.z)
				# Фантомный удар о ребро может дать и БОКОВОЙ пинок —
				# курс машины «внезапно меняет угол» на ровном месте.
				# Честная физика (грип 14, руль) меняет боковую скорость
				# максимум на ~0.3 м/с за кадр — режем всё, что выше 0.6.
				# Исключения: недавний честный толчок (таран, взрыв,
				# мина — _ext_push_time) и пристенок (там своё ведение
				# и свои капы).
				if _ext_push_time <= 0.0 and _wall_align_time <= 0.0 \
						and not _touching_wall():
					var h_flat := linear_velocity
					h_flat.y = 0.0
					if _prev_hvel.length() > 5.0 and h_flat.length() > 5.0:
						var prev_dir := _prev_hvel.normalized()
						var dv := h_flat - _prev_hvel
						var lat := dv - prev_dir * dv.dot(prev_dir)
						if lat.length() > 0.6:
							linear_velocity -= lat - lat.limit_length(0.6)
			if vn > allowed:
				linear_velocity -= _ground_normal * (vn - allowed)
		# Кузов активно выравнивается к плоскости дороги + сильное гашение
		# качки (закидывало нос при неравном сжатии пружин). Рысканье
		# не трогаем — руль работает.
		var up := global_transform.basis.y
		var spin := angular_velocity
		spin.y = 0.0
		apply_torque(
				(up.cross(_ground_normal) * 10.0 - spin * 4.0) * mass * 0.1)
	if alive:
		_wall_slide(delta)
		_clamp_heading(delta)
	_tick_effects(delta)
	# Дым из-под задних колёс: только СИЛЬНОЕ боковое скольжение (ручник
	# в повороте на скорости, занос от масла) — лёгкое подруливание и
	# небольшие сносы дымить не должны.
	var smoking := alive and on_ground and (
			(absf(_side_speed) > 5.0 and hh.length() > 8.0)
			or (_slip_time > 0.0 and hh.length() > 3.0)
			or (_on_sand and hh.length() > 3.0)
			or debug_smoke)
	# Признак храним отдельно от эмиттеров: на выделенном сервере их нет
	# (_build_smoke не зовётся), а в снимок дым ботов класть надо.
	_smoking = smoking
	for p in _smoke:
		p.emitting = smoking
	# Следы шин на асфальте: пороги ВЫШЕ дымовых — дым идёт от любого
	# сильного скольжения, а резина чертит только по-настоящему злой
	# занос, иначе трасса зарастала полосами везде, где дымило. Рисуем
	# только на полотне классической трассы (на песке след резины не
	# рисуем, на траве за трассой — тоже). Сами ленты тянет
	# _animate_wheels: у него уже есть лучи к дороге под каждым колесом.
	# Марионетке на клиенте признак приезжает в снимке (net_set_skid) —
	# сюда она не доходит; на сервере бот считает его здесь, а марионетку
	# живого игрока судит skid_bit() по присланной скорости.
	_skid_active = alive and on_ground and (debug_skid
			or (((absf(_side_speed) > 6.5 and hh.length() > 11.0)
				or (_slip_time > 0.0 and hh.length() > 6.0))
			and _skid_surface_ok(global_position)))
	_ext_push_time = maxf(0.0, _ext_push_time - delta)
	_blast_time = maxf(0.0, _blast_time - delta)
	# Память для капов — в самом конце, после всех правок скорости.
	_prev_hvel = linear_velocity
	_prev_hvel.y = 0.0
	_post_vel = linear_velocity


## Таймеры эффектов оружия: заморозка, ускорение, занос, «призрак».
func _tick_effects(delta: float) -> void:
	if _respawn_wait > 0.0:
		_respawn_wait -= delta
		if _respawn_wait <= 0.0:
			_finish_respawn_wait()
	_freeze_time = maxf(0.0, _freeze_time - delta)
	# Таймер значка эффекта живёт ЗДЕСЬ, а не в _tick_status_icon: на
	# выделенном сервере спрайта-значка нет, _tick_status_icon выходит сразу,
	# и таймер там не гас бы никогда — а именно по нему сервер пакует значок
	# в снимок (status_icon_kind).
	_status_time = maxf(0.0, _status_time - delta)
	_boost_time = maxf(0.0, _boost_time - delta)
	_slip_time = maxf(0.0, _slip_time - delta)
	_oil_slow_time = maxf(0.0, _oil_slow_time - delta)
	_scramble_time = maxf(0.0, _scramble_time - delta)
	_shield_time = maxf(0.0, _shield_time - delta)
	_shield_age += delta
	if _shield_mesh:
		_shield_mesh.visible = alive and _shield_time > 0.0
	# Щит II/III бьёт коснувшихся: касания ищет ДЕРЖАТЕЛЬ капсулами, где
	# бы он ни считался (сервер, оффлайн), — см. _shield_sweep. Клиент не
	# считает вовсе: попадания решает сервер.
	if not Net.is_client() and shield_level() >= 2:
		_shield_sweep()
	# Лазер жжёт, пока виден луч: коридор перепроверяется каждый тик от
	# ТЕКУЩЕГО носа (луч едет со стрелявшим — LaserFx._process делает то же
	# с картинкой). Взводится только там, где применяли оружие (сервер или
	# оффлайн), у марионетки на клиенте _laser_left всегда 0.
	if _laser_left > 0.0:
		_laser_left -= delta
		if alive:
			var lfwd := -global_transform.basis.z
			lfwd.y = 0.0
			if lfwd.length_squared() > 1e-6:
				_laser_sweep(lfwd.normalized())
		else:
			_laser_left = 0.0
	_magnet_worn_time = maxf(0.0, _magnet_worn_time - delta)
	if _magnet_worn_time <= 0.0:
		_magnet_worn = 0.0
	if _ice_shell:
		_ice_shell.visible = _freeze_time > 0.0
	# Огонь ускорения. У марионетки по сети свой _boost_time не тикает —
	# признак буста приезжает в снимке значком эффекта (_status_kind).
	if _boost_flame:
		# С плиты — узкий короткий язык, от турбины — полный.
		var narrow := _boost_from_pad and _boost_time > 0.0
		_boost_flame.scale_amount_min = 0.36 if narrow else 0.5
		_boost_flame.scale_amount_max = 0.55 if narrow else 0.8
		_boost_flame.spread = 3.0 if narrow else 4.0
		_boost_flame.emitting = alive and (_boost_time > 0.0
				or (_status_time > 0.0 and _status_kind == Weapons.BOOST)
				or debug_smoke)
	# Волна перед носом — только турбина III ступени (у марионетки ступени
	# хозяина приезжают в hello, а признак буста — тем же значком).
	if _shock_fx:
		var boost3 := alive and not _boost_from_pad \
				and wstep(Weapons.BOOST) >= 3 and (_boost_time > 0.0
				or (_status_time > 0.0 and _status_kind == Weapons.BOOST))
		# Фронт «буст III включился» — для марионетки (у владельца вспышку
		# запускает apply_boost, здесь она лишь перезапустится тем же кадром).
		if boost3 and not _shock_was_on:
			_start_shock()
		_shock_was_on = boost3
		# Вспышка короткая (SHOCK_TOTAL), но с концом буста гаснет сразу.
		var shock_on := boost3 and _shock_left > 0.0
		_shock_fx.visible = shock_on
		if shock_on:
			_tick_shock(delta)
		elif not boost3:
			_shock_left = 0.0
	if _ghost_time > 0.0:
		_ghost_age += delta
		_ghost_time -= delta
		if _ghost_time <= 0.0:
			_end_ghost()


## Анимация колёс — в _process, а не _physics_process: кадр рисуется ПОСЛЕ
## решателя физики, и кламп колёс к полотну должен видеть уже конечное
## положение кузова (иначе на жёсткой посадке кузов доседал после клампа
## и колёса на кадр-два всё же ныряли под асфальт).
func _process(delta: float) -> void:
	# Вибрация подбора бонуса: оружие в руках сменилось на новое (так ловится
	# и оффлайн-бокс, и подбор по сети — оружие своей машины приходит снимком).
	if weapon != _hap_weapon:
		if weapon >= 0 and is_player:
			_haptic(30, 0.4)
		_hap_weapon = weapon
	# Тело шагает в физике (60 Гц), а МОДЕЛЬ каждый кадр рендера встаёт
	# между двумя последними положениями тела — движение гладкое на любом
	# fps (см. комментарий у _vis_prev). Раньше так вели только марионеток,
	# и это было полдела: камера и своя машина по-прежнему ходили
	# ступеньками, а на ступеньке дрожит ВЕСЬ кадр — соперники вместе с ним.
	# Пара положений ещё не набрана (первый кадр, только что был телепорт) —
	# ставим картинку прямо на тело, иначе она на кадр зависла бы на старом
	# месте: она top_level и сама за телом не едет.
	var xf := global_transform
	if _vis_on:
		xf = _vis_prev.interpolate_with(
				_vis_cur, Engine.get_physics_interpolation_fraction())
	if _model == null or not is_instance_valid(_model) \
			or _model.get_parent() != self:
		_model = get_node_or_null("CarModel") as Node3D
		# Пятно неона ищем ровно тогда, когда сменилась модель (у машин
		# без неона узла нет — искать его каждый кадр незачем).
		_underglow = null
		if _model != null:
			_underglow = _model.get_node_or_null("Underglow/Glow") as Node3D
			if _underglow != null:
				_underglow_rest = _underglow.position
	var model := _model
	if model != null:
		if not model.top_level:
			_vis_base = model.transform
			model.top_level = true
		model.global_transform = xf * _vis_base
	# Фары — в то же самое место: висели бы на теле, отставали бы от
	# собственного кузова на шаг физики (см. _build_headlights).
	if _headlights != null:
		_headlights.global_transform = xf
	# Струя выхлопа — в осях машины (local_coords), и тоже за картинкой:
	# на теле она на ходу дрожала бы относительно кузова на шаг физики.
	if _boost_flame != null:
		_boost_flame.global_transform = xf * _boost_flame_base
	if _shock_fx != null:
		_shock_fx.global_transform = xf
	# Дым из-под колёс: клубы кадра — вдоль пути за кадр (см. _spread_smoke).
	_spread_smoke(xf)
	# Скорлупа льда — тоже с картинкой, а не с телом: ребёнком тела она
	# отставала от собственного кузова на шаг физики и ехала «отдельно
	# от машины» (жалоба 07.09).
	if _ice_shell != null and _ice_shell.visible:
		_ice_shell.global_transform = xf * _ice_shell_base
	# Сфера щита — там же, за картинкой, и с пульсацией цвета.
	if _shield_mesh != null and _shield_mesh.visible:
		_shield_mesh.global_transform = xf * _shield_base
		_tick_shield_look()
	_animate_wheels(delta)
	_tick_status_icon(delta)
	if _respawn_wait > 0.0:
		# Машины ещё нет: взрыв был, появление впереди.
		visible = false
	elif _ghost_time > 0.0:
		# Три моргания за время призрака: полпериода погашен — полпериода
		# виден (последний отрезок всегда «виден» — не застрять невидимым).
		# Считаем по ПРОЖИТОМУ времени (_ghost_age), а не по остатку: у
		# марионетки остаток подливается снимками и «прожитое» из него не
		# выводится (см. _ghost_age).
		var phase := int(_ghost_age / (ghost_time / 6.0))
		visible = phase % 2 == 1 or phase >= 5


## Приземление не должно замедлять: 0.25 с после касания не даём модулю
## горизонтальной скорости просесть ниже «недавней» (_recent_hspeed) —
## удар о землю и трение угла кузова съедали заметную часть.
## Направление не трогаем — руль работает.
func _protect_landing_speed(on_ground: bool, delta: float) -> void:
	# «Касание» шире, чем «2 колеса на земле»: при жёсткой посадке корпус
	# чиркает о дорогу раньше, чем встанут колёса, — эти кадры тоже защищаем.
	var contact := on_ground
	if not contact:
		for body in get_colliding_bodies():
			if body is StaticBody3D and not body.is_in_group("walls"):
				contact = true
				break
	if not contact:
		_land_protect = 0.25
		return
	if _land_protect <= 0.0 or not alive:
		return
	_land_protect -= delta
	var h := linear_velocity
	h.y = 0.0
	var s := h.length()
	if _recent_hspeed > 2.0 and s < _recent_hspeed:
		# Куда восстанавливать: если удар РАЗВЕРНУЛ скорость (нырок носом —
		# машину отталкивало и она уезжала задним ходом), берём запомненный
		# курс; если направление живо — текущее (руль работает).
		var dir := _recent_hdir
		if s > 0.5 and h.dot(_recent_hdir) > 0.0:
			dir = h / s
		var v := dir * _recent_hspeed
		linear_velocity.x = v.x
		linear_velocity.z = v.z


## Рикошет машина-машина вручную: материальная упругость отключена (она
## заставляла кузов скакать и от дороги), поэтому в момент НОВОГО контакта
## с другой машиной даём разовый толчок от неё, пропорциональный скорости
## сближения — упругие столкновения в духе RnRR без подскоков о полотно.
func _bounce_off_cars() -> void:
	var now := {}
	var partners: Array[Car] = []
	for body in get_colliding_bodies():
		var other := body as Car
		if other != null:
			partners.append(other)
	# Марионетки с 27.08 снова твёрдые (см. net_make_puppet), но их «касание»
	# ДОПОЛНИТЕЛЬНО меряем капсулами вдоль кузова: замороженное тело
	# телепортируется к снимкам, и solver-контакт на рывке канала может
	# мигнуть мимо кадра. Машина ~3.2×1.7 м → отрезок ±0.9 м по курсу,
	# контакт при сближении осей ближе 1.7 м; дубль солверного контакта
	# отсеет now[id]. Толчок дальше идёт общим кодом — рикошет один для всех.
	if not is_ghost():
		for node in get_tree().get_nodes_in_group("cars"):
			var other := node as Car
			if other == null or other == self \
					or other.net_role != NetRole.PUPPET:
				continue
			if absf(other.global_position.y - global_position.y) > 1.3:
				continue
			if _capsule_gap(other) < 1.7:
				partners.append(other)
	for other in partners:
		if other == null or not other.alive or other.is_ghost():
			continue
		var id := other.get_instance_id()
		if now.has(id):
			continue
		now[id] = true
		# Владелец этой марионетки только что прислал толчок об этом же
		# таране (см. _shove_rx): удар уже учтён событием, свой импульс и
		# закрутка были бы ВТОРЫМ ударом от того же столкновения — жертву
		# «разворачивало легко». Выдавливание и расталкивание ниже оставляем.
		var shoved_already: bool = other.net_role == NetRole.PUPPET \
				and Time.get_ticks_msec() \
				- float(_shove_rx.get(id, -1.0e12)) < 700.0
		if other.net_role == NetRole.PUPPET:
			_puppet_touch = true
			# НЕПРОНИЦАЕМОСТЬ марионетки — вручную (решатель эту пару не
			# видит, см. net_make_puppet: его «твёрдая» версия вешала
			# GodotPhysics на 300+ мс). Перекрытие капсул выдавливает НАШУ
			# машину наружу ПОЗИЦИОННО, скорость не трогаем вовсе — толчок
			# и закрутку даёт общий рикошет ниже, и стенд PuppetPush следит,
			# чтобы жертва не разгонялась дичее 12 м/с. Шаг выдавливания
			# держит темп сближения (иначе полный ход 34 м/с протуннеливал
			# бы кузов между кадрами — TestPuppetSolid ловил проезд на 12 м
			# за центр соперника), но не меньше 0.25 м/кадр.
			var overlap := 1.7 - _capsule_gap(other)
			if overlap > 0.0:
				var away_o := global_position - other.global_position
				away_o.y = 0.0
				if away_o.length() > 0.01:
					away_o = away_o.normalized()
					var toward := -(linear_velocity
							- other.contact_velocity()).dot(away_o)
					var step_out := maxf(0.25, toward / 60.0)
					global_position += away_o * minf(overlap, step_out)
		# Заморозка заразна: коснулся «синей» машины — перенял остаток
		# её дебафа (и дальше передаёшь сам).
		if other._freeze_time > 0.2 and _freeze_time <= 0.0 \
				and not is_shielded():
			_freeze_time = other._freeze_time
			FxKit.snow_burst(get_parent(), global_position + Vector3.UP * 0.6)
		# Щит II/III (08.09) касания здесь больше НЕ судит — только
		# _shield_sweep из _tick_effects (09.09, «красная сфера не убивает
		# при касании»): на сервере бот, наехав на марионетку-держателя,
		# в этом же цикле ВЫДАВЛИВАЛ себя из неё позиционно (см. ниже), и к
		# моменту проверки держателя капсулы уже не пересекались — щит
		# живого игрока не срабатывал никогда. Теперь держатель меряет
		# касание по СФЕРЕ (SHIELD_TOUCH_GAP), а не по кузову.
		var away := global_position - other.global_position
		away.y = 0.0
		var dist := away.length()
		if dist < 0.01:
			continue
		away /= dist
		# Контакт с машиной — честный источник боковых сил: кап боковых
		# пинков (см. _physics_process) на это окно отключаем.
		_ext_push_time = maxf(_ext_push_time, 0.3)
		# Пока корпуса соприкасаются — лёгкое расталкивание (7 м/с²):
		# без него прижатые машины «слипались» и ехали вместе. Активный
		# таран всё равно продавливает (движок даёт 15 м/с²).
		apply_central_force(away * 70.0 * mass * 0.1)
		if _touch_cars.has(id):
			continue
		# Скорость соперника — через contact_velocity(): у марионетки
		# linear_velocity врёт (Godot считает её по сдвигу замороженного
		# трансформа и на рывке канала выдаёт десятки м/с). Плюс кап 20:
		# рикошет от любого мусора в данных не превысит толчка 8 м/с.
		var other_vel := other.contact_velocity()
		var closing := minf((other_vel - linear_velocity).dot(away), 20.0)
		if closing > 0.5 and not shoved_already:
			apply_central_impulse(away * closing * 0.4 * mass)
			_haptic_hit(closing)
			if other.net_role == NetRole.PUPPET:
				# Помечаем контакт: если соперник пришлёт толчок-событие об
				# этом же касании, apply_net_shove его отбросит как дубль.
				_touch_mute[id] = float(Time.get_ticks_msec())
				# А машину ЖИВОГО ИГРОКА моя половина рикошета не сдвинет —
				# она клиент-авторитетна. Отправляем ЕМУ толчок через сервер:
				# все величины — с его стороны той же формулы (dir от меня к
				# нему, темп сближения симметричен, закрутка — его плечо).
				if net_role == NetRole.OWNED and race != null \
						and race.has_method("net_report_shove"):
					var rel_v := (linear_velocity - other_vel).limit_length(15.0)
					var lever_v := away * minf(dist * 0.5, 1.5)
					var spin_v := lever_v.cross(rel_v).y * bump_spin
					race.net_report_shove(other, -away, closing, spin_v)
			# Искры в точке удара. Обе машины видят один и тот же контакт —
			# спавнит только одна из пары (меньший instance id), не обе.
			# Мультяшных звёзд при таране больше нет (просьба 31.08: «искры
			# должны быть в виде искр, а не звёздочек») — крепкий удар просто
			# даёт сноп погуще (power и так растёт со скоростью сближения).
			if closing > 2.0 and get_instance_id() < id:
				var mid := (global_position + other.global_position) * 0.5
				SparksFx.spawn(get_parent(), mid + Vector3.UP * 0.45, closing)
		# Нецентральный удар ЗАКРУЧИВАЕТ: точка контакта — у соперника,
		# плечо — от центра к нему (не длиннее полукорпуса), момент =
		# плечо × относительная скорость соперника. Продольный таран мимо
		# центра «поддевает» корму/нос — машину доворачивает, как в RnRR.
		# Центральный импульс выше момента не даёт (проходит через центр).
		var rel := other_vel - linear_velocity
		rel.y = 0.0
		var lever := -away * minf(dist * 0.5, 1.5)
		var spin := lever.cross(rel.limit_length(15.0)).y * bump_spin
		if absf(spin) > 0.15 and not shoved_already:
			# Итог клампится: серия контактов (удар — отскок — снова удар)
			# не должна раскручивать волчком.
			angular_velocity.y = clampf(angular_velocity.y + spin, -3.0, 3.0)
			# Без окна руление в _drive съело бы закрутку за пару кадров.
			_bump_spin_time = 0.6
	_touch_cars = now


## На сколько отматывать цели при выстреле ЭТОЙ машины. Не ноль только на
## сервере и только для машины живого игрока: он целился по своему экрану,
## где соперники отстают на его буфер (net_client_lag приходит в состоянии
## владельца, протокол 13). Боты и оффлайн стреляют по текущему миру — их
## картина и есть правда.
func net_shot_lag() -> float:
	if not (Net.is_server() and net_role == NetRole.PUPPET):
		return 0.0
	# Пока владелец не доложил своё отставание — скромная догадка вместо
	# прежних 0.4: перекомпенсация бьёт по тем, в кого стреляют.
	# ЭТО ТОЛЬКО ЕГО ПОЛОВИНА (буфер + дорога от сервера к нему за вычетом
	# упреждения, протокол 19). Полпути ВЛАДЕЛЬЦА ЦЕЛИ до сервера
	# добавляет aim_lag — без него отмотка была короче правды, и выстрел
	# «перед соперником» всё равно попадал.
	return net_client_lag if net_client_lag > 0.0 else 0.12


## Где машина была age секунд назад (по серверной истории _pos_hist).
## Нет истории — текущая позиция.
func past_position(age: float) -> Vector3:
	if _pos_hist.is_empty():
		return global_position
	var back := clampi(int(round(age * 60.0)), 0, _pos_hist.size() - 1)
	return _pos_hist[_pos_hist.size() - 1 - back]


## Толчок от машины ЖИВОГО ИГРОКА, доставленный сервером (_rx_fx SHOVE).
## Свой рикошет соперник о мою марионетку считает у себя, но МОЮ машину
## подвинуть не может — она клиент-авторитетна: без события таран игрока
## игроком «не сдвигал и не поддевал» (жалоба 28.08). dir — куда толкать
## (от агрессора ко мне), closing — темп сближения (как в рикошете),
## spin — закрутка. Все величины считает агрессор ПО СВОЕЙ картине —
## именно её он и видел в момент удара.
func apply_net_shove(attacker: Car, dir: Vector3, closing: float,
		spin: float) -> void:
	if not alive or is_ghost():
		return
	# Этот контакт я уже отработал сам (тёрка бок-о-бок видна на обоих
	# экранах): событие — дубль, пропускаем.
	if attacker != null:
		var t: float = _touch_mute.get(attacker.get_instance_id(), -1.0e12)
		if Time.get_ticks_msec() - t < 400.0:
			return
	dir.y = 0.0
	if not dir.is_finite() or dir.length() < 0.5:
		return
	dir = dir.normalized()
	# Зеркальная защита от двойного удара: свой рикошет об ЭТУ марионетку в
	# ближайшее окно — дубль этого же тарана (её тело доедет до контакта
	# позже на буфер воспроизведения). Отмечаем только ПРИМЕНЁННЫЙ толчок.
	if attacker != null:
		_shove_rx[attacker.get_instance_id()] = float(Time.get_ticks_msec())
	# Каппы те же, что у собственного рикошета: сближение ≤ 20 (толчок
	# ≤ 8 м/с), закрутка в пределах ±3.
	_ext_push_time = maxf(_ext_push_time, 0.3)
	apply_central_impulse(dir * clampf(closing, 0.0, 20.0) * 0.4 * mass)
	_haptic_hit(clampf(closing, 0.0, 20.0))
	if absf(spin) > 0.15:
		angular_velocity.y = clampf(
				angular_velocity.y + clampf(spin, -3.0, 3.0), -3.0, 3.0)
		_bump_spin_time = 0.6


## Зазор между осевыми отрезками двух кузовов в плане (капсулы): 0 —
## отрезки пересекаются. Отрезок = позиция ± курс×0.9 (полукузов без
## бамперов, радиус капсулы добирает остальное).
func _capsule_gap(other: Car) -> float:
	var fa := -global_transform.basis.z
	fa.y = 0.0
	fa = fa.normalized() * 0.9 if fa.length_squared() > 1e-6 else Vector3.ZERO
	var fb := -other.global_transform.basis.z
	fb.y = 0.0
	fb = fb.normalized() * 0.9 if fb.length_squared() > 1e-6 else Vector3.ZERO
	var pa := global_position
	var pb := other.global_position
	pa.y = 0.0
	pb.y = 0.0
	# Ближайшие точки двух отрезков — перебором по 5 точкам каждого:
	# для аркадного «коснулись/нет» точности хватает, а кода на порядок
	# меньше, чем у точного сегмент-сегмент решения.
	var best := 1e9
	for i in 5:
		var qa := pa + fa * (i * 0.5 - 1.0)
		for j in 5:
			best = minf(best, qa.distance_to(pb + fb * (j * 0.5 - 1.0)))
	return best


## Сброс памяти скорости. Звать при телепорте/респавне: иначе защита
## приземления «вернёт» скорость, которой у машины уже нет.
## Скорость машины для расчётов столкновений. У марионетки linear_velocity
## брать нельзя: Godot пересчитывает её по сдвигу замороженного трансформа
## (завышает вдвое, а на рывке канала — многократно), берём присланную.
func contact_velocity() -> Vector3:
	if net_role != NetRole.PUPPET:
		return linear_velocity
	# У клиентской марионетки — скорость воспроизводимого КУСКА ЗАПИСИ с
	# поправкой на ТЕМП (при недоборе буфера время растягивается, и на
	# экране машина едет медленнее записи); у серверной — последний снимок.
	return _play_vel * _play_rate \
			if Net.is_client() and _play_t >= 0.0 else _snap_vel


func reset_speed_memory() -> void:
	_recent_hspeed = 0.0
	_land_protect = 0.0
	# И память капа марионетки: после телепорта (взрыв, респавн) стакан
	# «скорость конца прошлого кадра» протух — кап мог бы «вернуть» до
	# 5 м/с только что обнулённой скорости.
	_post_vel = Vector3.ZERO
	_puppet_touch = false


func _player_control(delta: float, on_ground: bool) -> void:
	var throttle := Input.get_axis("brake", "accelerate")
	# Автоматический газ (настройки, 29.09): газ в пол всегда, тормоз его
	# снимает и тормозит как обычно.
	if GameState.auto_gas:
		var brake := Input.get_action_strength("brake")
		throttle = -brake if brake > 0.0 else 1.0
	var steer := Input.get_axis("steer_right", "steer_left")
	var handbraking := Input.is_action_pressed("handbrake")
	var jumping := Input.is_action_just_pressed("jump")
	_drive(delta, on_ground, throttle, steer, handbraking, jumping)
	# Ехать своей машиной клиент считает сам (отклик руля без пинга), а
	# вот СТРЕЛЯТЬ — нет: оружие тратит сервер. Локальный выстрел породил
	# бы вторую ракету и списал бокс дважды. Клиент шлёт нажатие в
	# Main._client_tick.
	if net_role != NetRole.LOCAL:
		return
	if Input.is_action_just_pressed("fire") \
			or Input.is_action_just_pressed("drop"):
		# Футбол: с мячом у носа кнопка оружия — УДАР (Soccer.try_kick).
		if race != null and race.has_method("try_kick") and race.try_kick(self):
			return
		use_weapon()


## Пришёл снимок этой машины: с сервера — для марионеток на клиенте,
## с клиента-владельца — для машины живого игрока на сервере.
## stamp — номер тика ЧАСОВ АВТОРА состояния (для бота — сервер, для машины
## живого игрока — её владелец; сервер ретранслирует метку владельца как
## есть). По меткам клиентский буфер строит шкалу воспроизведения: у потока
## машины игрока состояния то пропускаются в ретрансляции (два пакета
## владельца между тиками сервера), то дублируются — счёт «+1/60 на снимок»
## для него врал, и соперник-игрок дёргался даже на локалхосте (13.5%
## против 3.5-6% у ботов). stamp < 0 — вызов без метки (стенды, старый
## путь): дубликаты ловятся по равенству позиций, шкала — счётом.
func net_apply_snapshot(pos: Vector3, rot: Quaternion, vel: Vector3,
		stamp := -1.0) -> void:
	# ДУБЛИКАТ (та же метка / состояние не изменилось) не обнуляет
	# возраст: сброс возраста на копии останавливал экстраполяцию —
	# марионетка шла «стоп-скачок». Пусть возраст растёт.
	# ВАЖНО: дубликат — только РАВНАЯ метка. Метка МЕНЬШЕ прошлой — это не
	# «старый пакет» (канал ordered, внутри одного автора метки не убывают),
	# а СМЕНА АВТОРА состояния: у сервера и владельца свои счётчики тиков.
	# 27.08 здесь стояло `stamp <= _snap_stamp`, и ветка «метка прыгнула
	# назад — буфер в печку» ниже была недостижима: часы VDS (работает
	# часами) много больше часов свежезапущенного клиента, ПЕРВЫЙ снимок
	# слота метится часами сервера (владелец ещё не прислал ни одного
	# состояния — см. Main._pack_state), и ВСЕ последующие состояния живого
	# игрока отбрасывались тут как дубликаты — «друг у друга стоим на месте».
	# На локалхосте не ловилось: сервер стартует на секунды раньше клиента,
	# разрыв часов крошечный, и владелец «догонял» метку сервера за секунды.
	if stamp >= 0.0:
		if _snap_seen and stamp == _snap_stamp:
			return
	elif _snap_seen and pos.is_equal_approx(_snap_pos) \
			and vel.is_equal_approx(_snap_vel):
		return
	if _snap_seen:
		_snap_prev_pos = _snap_pos
		_snap_prev_rot = _snap_rot
		_snap_prev_vel = _snap_vel
		_snap_prev_stamp = _snap_stamp
	_snap_pos = pos
	_snap_rot = rot
	_snap_vel = vel
	_snap_age = 0.0
	# Клиентская марионетка ведётся по БУФЕРУ (сервер — по экстраполяции,
	# ему отставание вредно: по позициям марионеток бьёт оружие).
	if Net.is_client():
		var t: float
		if stamp >= 0.0:
			# Честная шкала по часам автора. Метка прыгнула назад ИЛИ далеко
			# вперёд — у слота сменился автор (бот <-> игрок: у сервера и у
			# владельца свои счётчики тиков) либо дыра больше двух секунд,
			# которую всё равно не сгладить. Запись с чужой шкалой — в печку,
			# иначе пара «старое время -> новое» растягивалась на минуты и
			# машина ползла (пойман хвост 203% в замере при выходе водителя).
			if _snap_stamp >= 0.0 and (stamp < _snap_stamp
					or stamp - _snap_stamp > 120.0):
				_buf.clear()
				_play_t = -1.0
				_lead_vel = Vector3.ZERO
				_lead_yaw = 0.0
			t = stamp / 60.0
		else:
			# Без метки — счёт «+1/60» с перепривязкой, если плеер обогнал
			# запись (пауза дубликатов, дыра аплинка): без неё буфер жил в
			# вечном недоборе, темп расползался на 0.6-1.4 — те самые рывки.
			t = maxf(_buf_t + 1.0 / 60.0, _play_t + 0.001)
		_buf_t = t
		_buf.append({"pos": pos, "rot": rot, "vel": vel, "t": t})
		if _buf.size() > 90:   # полторы секунды истории за глаза
			_buf.pop_front()
	_snap_stamp = stamp
	if not _snap_seen:
		_snap_seen = true
		global_position = pos
		global_transform.basis = Basis(rot)
		# Первый снимок — телепорт куда угодно (машина могла уехать полкруга,
		# пока мы её не видели): непрерывность отметки тут ни при чём.
		reset_track_offset()


## Марионетка: свою физику не считаем вовсе, тянемся к снимку. Снимки идут
## реже кадров, поэтому цель ЭКСТРАПОЛИРУЕТСЯ по присланной скорости —
## между пакетами машина продолжает ехать, а не ждёт следующего.
##
## ИСТОРИЯ ВОПРОСА (чтобы не переделывать это в третий раз). Жалобу на
## «дёрганое движение» я сперва списал на эту функцию и переписал её дважды:
## сначала на «едем от текущего места к последнему присланному», потом на
## учебный буфер снимков с отставанием. Обе версии оказались ХУЖЕ исходной.
## Замер «насколько пройденный за кадр путь сходится с присланной скоростью»
## (см. tools/test_net.gd): исходная экстраполяция 1.7%, «от текущего места»
## ~50%, буфер с отставанием 20.8%. Эталон одиночной игры — 0.3%.
## Так что здесь всё в порядке, и трогать это не надо. Дёргало из-за подтяжки
## СВОЕЙ машины к серверному состоянию — она удалена вовсе: своя машина
## теперь клиент-авторитетна (см. NetRole.OWNED).
##
## Большая невязка (респавн, телепорт после уничтожения) — не догоняем, а
## переставляем.
# Насколько далеко вперёд разрешено угадывать положение марионетки, пока
# нет свежего снимка. Подобрано ЗАМЕРАМИ НА ЖИВОМ СЕРВЕРЕ, двумя клиентами
# (метрика — «шаг против присланной скорости», см. tools/test_net.gd):
#   0.05 с → 42%   мало: в паузе между пакетами машина замирает и догоняет
#   0.12 с → 25%   лучше всего
#   0.22 с → 39%   много: уезжает вперёд и потом подолгу стоит
# Локалхост даёт 2-5% при любом значении — там пакеты идут ровно, и подобрать
# по нему было НЕЛЬЗЯ. Учебный буфер снимков с отставанием пробовал тоже:
# 60% на интернете и 21% на локалхосте, то есть хуже везде.
#
# 27.08 ПЕРЕСМОТРЕНО с 0.12 до 0.40. Те замеры делались, когда сервер сам
# вставал на 0.3-0.4 с (зависание решателя, вылечено в net_make_puppet), и
# «уезжает вперёд, потом стоит» было про догон после ЕГО фризов. Канал до
# VDS ведёт себя иначе: пакеты не теряются (поток 59.8/с из 60), а приходят
# ПАЧКАМИ — за 16 с замера 11 дыр по 100-400 мс (см. печать `[gap]` в
# Main._rx_state). На коротком капе марионетка в каждую дыру замирала и
# догоняла — это и есть «боты дёргаются». Замер картинки на живом рендере
# (tools/DbgVisualJitter, доля кадров, где картинка проехала меньше пятой
# части положенного):
#   0.12 с → 13.4% дрожания, 8-10 замираний на 600 кадров
#   0.40 с →  7.8% дрожания, 0-3 замирания      ← берём
#   0.70 с →  8.7% дрожания, 1-2 замирания (не лучше, а рассинхрон вдвое)
# Рывков назад при 0.40 стенд не ловит: от них защищает правило «против
# своего хода не едем» ниже.
const MAX_EXTRAP := 0.40
# Упреждение цели по скорости из снимка — компенсация хвоста усиленного
# сглаживания (tau ~ 83 мс, см. k ниже). Подобрано замером DbgVisualJitter:
# 0.06 (полная компенсация) раскачивало картинку обратно до 9.8% — скачки
# СКОРОСТИ в снимках упреждение умножает; 0.03 держит 7.2% при вдвое
# меньшем запаздывании, чем без компенсации вовсе.
const LEAD := 0.03
func _follow_snapshot(delta: float) -> void:
	if not _snap_seen:
		return
	# Клиент рисует марионетку ПО ЗАПИСИ (см. _follow_buffered), экстраполяция
	# ниже остаётся серверу и страховкой на пустой буфер.
	if Net.is_client() and not _buf.is_empty():
		_follow_buffered(delta)
		return
	# Возраст снимка ОГРАНИЧЕН. Без ограничения запоздавший пакет уводил
	# цель далеко вперёд, а следующий снимок возвращал её назад — машину
	# дёргало. На одном клиенте по локалхосту этого не видно (пакеты идут
	# ровно), а на двух уже ловится: замер показывал 4 рывка назад за 419
	# кадров у второго игрока.
	_snap_age = minf(_snap_age + delta, MAX_EXTRAP)
	# LEAD компенсирует отставание сглаживания: подтяжка с постоянной
	# времени ~5 кадров держала бы марионетку на vel*tau (до 2 м) позади
	# истинного места — целимся на столько же ВПЕРЁД по присланной скорости.
	var target := _snap_pos + _snap_vel * (_snap_age + LEAD)
	# Коэффициент подтяжки независим от частоты кадров. 27.08 сглаживание
	# усилено 0.35 -> 0.2 на кадре 60 Гц (основание 0.65 -> 0.80): жалоба
	# «боты по сети дёргаются» осталась при ровном потоке 60/с, и замер
	# КАРТИНКИ (tools/DbgVisualJitter, живой рендер) показал, что дрожание
	# идёт от неровности шагов самого тела — 10.5%% при 0.65 против 6.8%%
	# при 0.80; дальше (0.88) выигрыш копеечный, а хвост запаздывания растёт.
	var k := 1.0 - pow(0.80, delta * 60.0)
	if global_position.distance_to(target) > 8.0:
		global_position = target
	else:
		var next := global_position.lerp(target, k)
		# И вторая страховка: НАЗАД против собственного хода не едем вовсе.
		# Лучше замереть на кадр (этого глаз не ловит), чем откатиться —
		# откат читается как рывок.
		var step := next - global_position
		if _snap_vel.length() > 1.0 and step.dot(_snap_vel) < 0.0:
			next = global_position
		global_position = next
	var cur := global_transform.basis.get_rotation_quaternion()
	global_transform.basis = Basis(cur.slerp(_snap_rot, k))
	linear_velocity = _snap_vel


# Насколько позади свежайшего снимка идёт воспроизведение. Это плата за
# честность: дыры канала короче этой величины заполняются НАСТОЯЩИМИ
# снимками (интерполяция между соседними), а не гаданием по скорости —
# гадание на повороте врёт вбок, и приехавшая пачка дёргала машину
# («боты движутся с рывками» после всех прочих правок).
# Подбор по замерам DbgVisualJitter против ЖИВОГО VDS (дрожание картинки /
# замираний на 600 кадров, 4-7 прогонов на вариант):
#   только экстраполяция 0.40:  5-13% / 1-16   (гадание + рывки коррекции)
#   буфер 0.20:                 7-14% / 3-11   (дыры канала 350-420 мс
#                                              длиннее отставания)
#   буфер 0.35:                2.6-7.4% / 0-1  ← берём
# Плата: соперник на экране позади себя настоящего на ~0.35 с (до 7 м на
# полном ходу). Для аркады с клиент-авторитетными машинами это честно:
# толчки на экране считаются от ВИДИМЫХ положений (contact_velocity), а
# оружие и подборы боксов и так решает сервер по своей картине.
#
# 28.08 СТАЛО АДАПТИВНЫМ. Разбор жалобы «друг у меня чуть позади» показал,
# что 0.35 — это ХУДШИЙ СЛУЧАЙ канала, применявшийся ВСЕГДА, в том числе
# когда канал чист. Замеры (клиент печатает «ПРИРОДА ДЫР»):
#   VDS шлёт 60.0 тиков/с и ОТПРАВЛЯЕТ их ровно (tcpdump на eth0: интервалы
#     13.7/20.7 мс, дыр по 100-300 мс на выходе НЕТ ВОВСЕ);
#   до клиента доходит 54-59 из 60, с провалами до 330 мс;
#   зонд главного цикла сервера (порог 50 мс) не сработал ни разу.
# То есть рвёт ПОСЛЕДНЯЯ МИЛЯ, а не игра и не сервер — прежний вывод
# «сервер фризит» (26.08) и «так себя ведёт канал, буфер должен покрывать
# худшее» (27.08) верны лишь наполовину: покрывать надо СТОЛЬКО, СКОЛЬКО
# рвёт ПРЯМО СЕЙЧАС. Стандарт индустрии — адаптивное отставание (Unity
# Netcode for Entities, Overwatch; у Valve фиксированные 100 мс считаются
# наследием эпохи модемов). Держим худший разрыв за недавнее окно: растём
# мгновенно (дыра — сразу закладываемся), спадаем медленно (BUF_DECAY,
# ~5 c с потолка до пола). На локальной сети и в тихие минуты отставание
# схлопывается к 60 мс — соперник вместо 7 м позади себя настоящего идёт
# в метре.
const BUF_MIN := 0.06     # 3-4 снимка: меньше — дыра в один пакет уже рвёт
const BUF_MAX := 0.35     # прежняя константа как ПОТОЛОК
const BUF_START := 0.12   # с чего начинаем, пока канал не измерен
# На столько секунд в секунду опускаем «худшее». Подбор 28.08 на живом VDS
# (замираний картинки на 600 кадров, 3 прогона на вариант):
#   x1.25 + 0.025, спад 0.06, пол 60 мс — 0 / 0 / 0   ← берём
#   x1.0  + 0.03,  спад 0.12, пол 50 мс — 0 / 1 / 0
#   x0.8  + 0.03,  спад 0.20, пол 40 мс — 0 / 2 / 1
# Требование «не допускать дрожания» выполняет только первый набор.
const BUF_DECAY := 0.06
## Плеер позади записи больше чем на буфер + столько секунд — перепривязка
## (см. _follow_buffered). Дыры канала сюда не попадают: они короче 0.4 с.
const RESYNC_AHEAD := 0.5
## Потолок «худшего разрыва»: секундные фризы СВОЕГО кадра (браузер) иначе
## держали бы отставание на потолке целую минуту (спад 0.06 с/с с 4 с).
const GAP_CAP := 0.6
## УПРЕЖДЕНИЕ КАРТИНКИ (08.09). Соперник на экране идёт в прошлом: буфер
## воспроизведения (net_buf_delay) плюс дорога владелец → сервер → я. На
## полном ходу это 3-10 м, и оба игрока честно видели СЕБЯ первыми — при
## том что место HUD считает по своей картине (Main._place_of). Лечим не
## HUD, а картинку: сдвигаем марионетку ВПЕРЁД по её же записи —
## по скорости и скорости поворота из снимков (модель постоянного
## разворота, то есть по дуге, а не по хорде: в повороте прямая
## экстраполяция уводит в стену).
##
## Компенсируем НЕ ВСЁ: доля LEAD_SHARE от буфера (остаток — честный
## запас на дыры канала) плюс свои полпути до сервера (это чистая
## задержка, гадать нечего). Потолок LEAD_MAX: чем дальше заглядываем,
## тем сильнее промах на торможении и ударе (соперник «резинит»).
## Скорость для упреждения берём СГЛАЖЕННОЙ — иначе скачки скорости в
## снимках умножались бы на упреждение и картинка задрожала бы (ровно на
## это наступили с константой LEAD выше).
##
## Доля буфера, которую компенсируем. 0.75 подобрана стендом
## TestViewLead: отставание картинки 6.9 -> 2.8 м на канале 0.25 c, а
## дальше растёт цена ошибки предсказания (соперник резко тормозит или
## врезается — картинка на мгновение убегает вперёд и ждёт, пока правда
## догонит).
const VIEW_LEAD_SHARE := 0.75
## Потолок упреждения: дальше цена ошибки предсказания перевешивает.
const VIEW_LEAD_MAX := 0.25
## Текущее упреждение (с), общее на все марионетки — как и буфер.
static var net_view_lead := 0.0
## Текущее отставание воспроизведения — ОДНО на все машины: рвёт канал, а
## не отдельную марионетку. Ведёт Main._rx_state через net_note_gap.
static var net_buf_delay := BUF_START
static var _buf_worst := 0.0
static var _buf_sum := 0.0    # для замеров: среднее отставание за прогон
static var _buf_n := 0


## Среднее отставание за прогон (читают стенды).
static func buf_avg() -> float:
	return _buf_sum / float(_buf_n) if _buf_n > 0 else net_buf_delay


## Пришёл снимок через gap секунд после прошлого — пересчитать отставание.
## Запас 1.25 и полтора кадра сверху: интерполяции нужна пара снимков ПО
## ОБЕ стороны от плеера, впритык к худшему разрыву буфер пустеет.
static func net_note_gap(gap: float) -> void:
	gap = minf(gap, GAP_CAP)
	_buf_worst = maxf(gap, _buf_worst - gap * BUF_DECAY)
	net_buf_delay = clampf(_buf_worst * 1.25 + 0.025, BUF_MIN, BUF_MAX)
	_buf_sum += net_buf_delay
	_buf_n += 1
	# Упреждение ползёт к цели плавно (снимков ~60/с, доля 0.05 — около
	# трети секунды на переход): скачок упреждения — это скачок картинки.
	var want := clampf(net_buf_delay * VIEW_LEAD_SHARE + Net.half_rtt(1),
			0.0, VIEW_LEAD_MAX)
	net_view_lead = lerpf(net_view_lead, want, 0.05)


## Сколько картинка соперников У МЕНЯ отстаёт от их «сейчас» ПОСЛЕ
## упреждения: буфер + дорога от сервера ко мне − упреждение. Едет серверу
## 13-м числом состояния (протокол 19), и по ней он отматывает цели моих
## выстрелов. Полпути ВЛАДЕЛЬЦА цели до сервера добавит сам сервер
## (Car.net_wire_lag) — этой половины клиенту неоткуда знать.
static func net_view_lag() -> float:
	return maxf(0.0, net_buf_delay + Net.half_rtt(1) - net_view_lead)


## Полная отмотка ДЛЯ КОНКРЕТНОЙ ЦЕЛИ: то, что доложил стрелявший, плюс
## полпути владельца цели до сервера. base == 0 (бот, оффлайн) — не
## отматываем вовсе: их картина и есть правда.
static func aim_lag(base: float, target: Car) -> float:
	if base <= 0.0 or target == null:
		return 0.0
	return base + target.net_wire_lag


## Новый заезд/переподключение: канал меряем заново.
static func net_reset_buf_delay() -> void:
	_buf_worst = 0.0
	net_buf_delay = BUF_START
	net_view_lead = 0.0
	_buf_sum = 0.0
	_buf_n = 0


## Воспроизведение записи снимков с отставанием net_buf_delay и адаптивной
## скоростью: буфер разбухает (пачка приехала) — плеер идёт до 15% быстрее,
## буфер тает (дыра канала) — до 15% медленнее, растягивая остаток настоящих
## данных на дыру. Кончился буфер совсем — короткая экстраполяция и, если
## дыра затянулась, честное замирание (см. историю в _follow_snapshot:
## далеко угадывать хуже, чем стоять).
## Точка марионетки, зажатая внутри ограждений трассы (см. _follow_buffered).
## Без трассы или без стен (футбол) — как есть. Не путать с
## _clamp_inside_walls() — страховкой ФИЗИКИ тела ниже.
func _clamp_view_inside_walls(p: Vector3) -> Vector3:
	if track == null or not track.has_walls or track._curve == null:
		return p
	var length: float = track._curve.get_baked_length()
	if length <= 0.0:
		return p
	var off := fposmod(track_offset, length)
	var axis: Vector3 = track._curve.sample_baked(off)
	var right: Vector3 = track.right_at_offset(off)
	right.y = 0.0
	if right.length_squared() < 1e-6:
		return p
	right = right.normalized()
	var rel := p - axis
	rel.y = 0.0
	var side := rel.dot(right)
	# Полкузова 0.85 м плюс щепотка: картинка бортом касается стены, но
	# не входит в неё.
	var limit: float = track.half_width_at_offset(off) \
			- TrackBuilder.WALL_THICKNESS * 0.5 - 0.95
	if limit <= 0.0 or absf(side) <= limit:
		return p
	return p - right * (side - signf(side) * limit)


func _follow_buffered(delta: float) -> void:
	if _play_t < 0.0:
		_play_t = _buf_t - net_buf_delay
	# Сколько НАСТОЯЩЕЙ записи ещё впереди плеера.
	var ahead := _buf_t - _play_t
	# ПЛЕЕР ОТСТАЛ НА СЕКУНДЫ (21.09, браузер): наш собственный кадр стоял
	# (компиляция шейдеров, прогрев — 1–9 с), снимки ждали в сокете и приехали
	# пачкой. Нагонять такое темпом +15% — это десятки секунд, и всё это время
	# соперник на экране жил в прошлом: на старте «стоял», пока предсказание
	# разгона таяло («отъезжают назад»), а потом разом прыгал, когда его
	# снаряды уже летели. Из записи к тому же остаются последние 1,5 с (90
	# снимков) — плееру и показывать-то нечего. Перепривязываем часы сразу:
	# один скачок картинки после НАШЕГО же фриза честнее секунд вранья.
	if ahead > net_buf_delay + RESYNC_AHEAD:
		_play_t = _buf_t - net_buf_delay
		ahead = net_buf_delay
	var err := ahead - net_buf_delay
	var rate := 1.0 + clampf(err * 0.5, -0.15, 0.15)
	# ЗАПАС КОНЧАЕТСЯ — РАСТЯГИВАЕМ ВРЕМЯ, а не замираем (28.08). Приём из
	# джиттер-буферов телефонии (time-scale modification): вместо того чтобы
	# встать колом и потом рвануть догонять, соперник на доли секунды едет
	# медленнее — глаз этого почти не ловит, а замирание ловит сразу.
	# Замер на живом VDS (замираний картинки на 600 кадров, 3 прогона на
	# вариант; чем агрессивнее буфер, тем чаще он пустеет):
	#   буфер ~150 мс (текущие константы): 0 / 0 / 0 замираний
	#   буфер ~90 мс:  без растяжения 2/0/0, с растяжением 0/1/0
	#   буфер ~70 мс:  без растяжения 0/10/1, с растяжением 0/2/1
	# То есть растяжение заметно спасает агрессивные настройки, но НЕ даёт
	# опустить буфер безнаказанно — константы оставлены консервативными
	# («не допускать дрожания»), а растяжение работает страховкой на
	# случайные провалы канала.
	# Порог STRETCH_AT — примерно три снимка: ниже этого запаса дыра уже
	# рвёт интерполяцию.
	const STRETCH_AT := 0.05
	const RATE_MIN := 0.35
	if ahead < STRETCH_AT:
		rate = minf(rate, maxf(RATE_MIN, ahead / STRETCH_AT))
	_play_rate = rate
	_play_t += delta * rate
	# Выкинуть прожитое, оставив одну запись ПЕРЕД плеером (левый конец пары).
	while _buf.size() > 1 and (_buf[1]["t"] as float) <= _play_t:
		_buf.pop_front()
	var a: Dictionary = _buf[0]
	var target: Vector3
	var target_rot: Quaternion
	if _buf.size() >= 2:
		var b: Dictionary = _buf[1]
		var span := (b["t"] as float) - (a["t"] as float)
		var u := clampf((_play_t - (a["t"] as float)) / maxf(span, 0.001),
				0.0, 1.0)
		target = (a["pos"] as Vector3).lerp(b["pos"] as Vector3, u)
		target_rot = (a["rot"] as Quaternion).slerp(b["rot"] as Quaternion, u)
		_play_vel = (a["vel"] as Vector3).lerp(b["vel"] as Vector3, u)
	else:
		# Плеер догнал запись: чуть-чуть угадываем по скорости. Кап нарочно
		# короткий — буфер уже съел типичную дыру, дальше лучше замереть.
		var over := minf(_play_t - (a["t"] as float), MAX_EXTRAP)
		target = (a["pos"] as Vector3) + (a["vel"] as Vector3) * over
		target_rot = a["rot"] as Quaternion
		_play_vel = a["vel"] as Vector3
	# УПРЕЖДЕНИЕ: сдвигаем цель вперёд по ДУГЕ — на скорости из записи и с
	# её же темпом разворота. Прямая экстраполяция в повороте уводит
	# соперника наружу, в ограждение; дуга держит его на своей траектории.
	# По высоте не упреждаем вовсе: на трамплине это выглядело бы
	# «подпрыгнул раньше времени».
	if net_view_lead > 0.0:
		var k_lead := 1.0 - pow(0.80, delta * 60.0)
		var vh := _play_vel
		vh.y = 0.0
		_lead_vel = _lead_vel.lerp(vh, k_lead)
		if _buf.size() >= 2:
			var span_r := maxf((_buf[1]["t"] as float)
					- (_buf[0]["t"] as float), 0.001)
			var w := angle_difference(_yaw_of(_buf[0]["rot"]),
					_yaw_of(_buf[1]["rot"])) / span_r
			_lead_yaw = lerpf(_lead_yaw, clampf(w, -3.0, 3.0), k_lead)
		var ang := clampf(_lead_yaw * net_view_lead, -1.0, 1.0)
		var span_t := net_view_lead
		if absf(_lead_yaw) > 0.05:
			span_t = 2.0 * sin(ang * 0.5) / _lead_yaw
		target += _lead_vel.rotated(Vector3.UP, ang * 0.5) * span_t
		target_rot = Quaternion(Vector3.UP, ang) * target_rot
	# ВНУТРИ ОГРАЖДЕНИЙ (08.09): упреждение и догадка по скорости на пустом
	# буфере в повороте уводят цель НАРУЖУ, за борт, а следующий снимок
	# возвращает её обратно — «боты и соперник по сети на поворотах частично
	# вылетают за ограждения и сразу возвращаются». Настоящая машина за
	# борт не проходит (её держит физика у автора состояния), так что цель
	# картинки зажимаем в полотне: боковое смещение от оси не больше
	# полуширины минус стенка и полкузова. Отметка на оси — по
	# непрерывности (track_offset), как у всех расчётов от полотна.
	# ПРЕДСКАЗАНИЕ ПО СОБЫТИЮ (см. _pred_t): добавка = предсказанный путь
	# минус то, что запись (с упреждением) уже показала вдоль него.
	if _pred_t >= 0.0:
		_pred_t += delta
		var want := _pred_dist * pow(clampf(_pred_t / _pred_rise, 0.0, 1.0),
				_pred_pow)
		var got := (target - _pred_from).dot(_pred_dir)
		var fade := 1.0 - clampf((_pred_t - _pred_rise - PRED_HOLD) / PRED_FADE,
				0.0, 1.0)
		target += _pred_dir * maxf(0.0, want - got) * fade
		if fade <= 0.0:
			_pred_t = -1.0
	target = _clamp_view_inside_walls(target)
	# Тело к цели: телепорт при большой невязке, иначе быстрая подтяжка
	# (запись сама гладкая — сглаживание лишь прячет стыки после недоборов)
	# и страховка «назад против хода не едем».
	var k := 1.0 - pow(0.5, delta * 60.0)
	if global_position.distance_to(target) > 8.0:
		global_position = target
		_pred_t = -1.0   # телепорт — предсказание больше не о том месте
	else:
		var next := global_position.lerp(target, k)
		var step := next - global_position
		if _play_vel.length() > 1.0 and step.dot(_play_vel) < 0.0:
			next = global_position
		global_position = next
	var cur := global_transform.basis.get_rotation_quaternion()
	global_transform.basis = Basis(cur.slerp(target_rot, k))
	# Скорость — ВИДИМАЯ, то есть с поправкой на темп воспроизведения: при
	# растяжении времени машина на экране едет медленнее записи, и толчки от
	# неё (contact_velocity) должны считаться от того, что видно. Заодно это
	# делает честными сами замеры: без поправки растянутый кусок выглядел бы
	# «замиранием» на фоне неизменившейся эталонной скорости.
	linear_velocity = _play_vel * _play_rate


## Сколько предсказание держится в полную силу после набора и за сколько
## тает, с (см. _pred_t).
const PRED_HOLD := 0.3
const PRED_FADE := 0.4
## Разгон с места по GO: ускорение своей машины замерено стендом
## TestStartNet (~9 м/с²), окно — типичное отставание записи соперника
## (буфер до 0.35 с + пинг): 0.45 с → 0.9 м.
const PRED_LAUNCH_ACC := 9.0
const PRED_LAUNCH_TIME := 0.45
## Рывок от магнита: сколько метров и за сколько показываем сразу.
const PRED_MAGNET_DIST := 2.0
const PRED_MAGNET_TIME := 0.3


## Клиент: предсказать сдвиг марионетки по событию (см. _pred_t). dir —
## куда (горизонталь), dist — путь, rise — за сколько набирается, curve —
## показатель кривой (2 — разгон с места, 0.6 — рывок с затуханием).
func net_predict_move(dir: Vector3, dist: float, rise: float,
		curve := 2.0) -> void:
	if net_role != NetRole.PUPPET or not alive or is_ghost():
		return
	dir.y = 0.0
	if dir.length_squared() < 1e-6:
		return
	_pred_dir = dir.normalized()
	_pred_from = global_position
	_pred_dist = dist
	_pred_rise = maxf(rise, 0.05)
	_pred_pow = curve
	_pred_t = 0.0


## Клиент, «GO!»: соперник тоже газует с места — показываем его разгон,
## не дожидаясь записи (жалоба 09.09 «я всегда стартую первым, другие
## отстают — все же сразу жмут на газ»).
func net_predict_start() -> void:
	net_predict_move(-global_transform.basis.z,
			0.5 * PRED_LAUNCH_ACC * PRED_LAUNCH_TIME * PRED_LAUNCH_TIME,
			PRED_LAUNCH_TIME, 2.0)


## Клиент, мой магнит: жертву дёргает ко мне сразу (жалоба 09.09 «после
## магнита видимая задержка где-то в секунду»). Сервер решит то же самое
## (Car._use_magnet), запись довезёт настоящий рывок.
func net_predict_magnet_pull(to: Vector3) -> void:
	net_predict_move(to - global_position, PRED_MAGNET_DIST,
			PRED_MAGNET_TIME, 0.6)


## Курс кватерниона в плане, рад.
static func _yaw_of(q: Quaternion) -> float:
	var f := Basis(q) * Vector3.FORWARD
	return atan2(f.x, f.z)


## Перевод машины в марионетку: своя физика выключается, позиция тянется
## к присланным снимкам. На клиенте это все чужие машины, на сервере —
## машины живых игроков (клиент-авторитетность).
## ВАЖНО: подтяжки СВОЕЙ машины клиента к серверному состоянию больше нет
## (был net_correct): серверная копия отстаёт на пинг, и любая подтяжка к
## ней — от lerp до шагов по 8 см — на реальном канале ощущалась рывками,
## а невязка больше 5 м давала телепорт. Теперь свою машину клиент считает
## сам и САМ шлёт её состояние серверу (Main._client_tick → _rx_pstate).
func net_make_puppet() -> void:
	net_role = NetRole.PUPPET
	is_player = false
	freeze_mode = RigidBody3D.FREEZE_MODE_KINEMATIC
	freeze = true
	# Исключения решателя с марионетками СТОЯТ, и это выстрадано ДВАЖДЫ:
	# 26.08 без исключений решатель выдавливал машины диким импульсом, а
	# 27.08 попытка «сделать твёрдо, дикость держит кап» кончилась хуже —
	# GodotPhysics ЗАВИСАЛ на 300-430 мс на паре «телепортирующаяся
	# кинематика в контакте с динамикой» (вачдог: «машина -> рендер: 324 мс»,
	# у клиентов это выглядело дырами потока снимков в КАЖДОМ заезде и
	# жалобой «теперь ещё больше дёргаются»). Непроницаемость решателем НЕ
	# делается вовсе: сквозной проезд закрывает ручное выдавливание в
	# _bounce_off_cars (см. там), решатель марионеток не видит.
	_set_solid_to_cars(false)
	for p in _smoke:
		p.emitting = false
	if _boost_flame:
		_boost_flame.emitting = false
	if _shock_fx:
		_shock_fx.visible = false


## Твёрдость к ДРУГИМ МАШИНАМ в решателе физики (дорога и стены не
## трогаются). Исключение действует на пару, если стоит хотя бы у одной
## стороны, поэтому достаточно править список у себя.
func _set_solid_to_cars(solid: bool) -> void:
	for node in get_tree().get_nodes_in_group("cars"):
		if node == self or not (node is PhysicsBody3D):
			continue
		if solid:
			remove_collision_exception_with(node)
		else:
			add_collision_exception_with(node)


## Смена роли машины — это ТЕЛЕПОРТ (клиент пересаживается в свою машину,
## сервер возвращает слот боту): пара положений от прошлой роли врёт, и
## интерполяция протащила бы модель через пол-трассы. Гасим её на кадр —
## _track_visual наберёт новую пару, а _process до тех пор ставит модель
## прямо на тело. Саму отвязку модели (top_level) НЕ отменяем: с 26.08
## интерполируются все машины, а не только марионетки.
func net_visual_reset() -> void:
	_vis_on = false


## Обратно под бота (сервер: игрок вышел). Снимки владельца больше не
## придут — без сброса _snap_seen машина зависла бы марионеткой навсегда.
func net_make_local() -> void:
	net_role = NetRole.LOCAL
	is_player = false
	freeze = false
	_snap_seen = false
	_snap_stamp = -1.0
	_snap_prev_stamp = -1.0
	_buf.clear()
	_play_t = -1.0
	net_fire = false
	_set_solid_to_cars(true)
	net_visual_reset()


## Сервер: эффект оружия по машине живого игрока пересылается её клиенту —
## машина клиент-авторитетна, и физику эффекта (толчок, закрутку, телепорт)
## обязан применить владелец, иначе он его просто не почувствует.
## Локальную часть (таймеры «призрака»/заморозки для снимков) сервер всё
## равно ведёт у себя — поэтому вызывающий код после пересылки НЕ выходит.
func _forward_fx(kind: int, args: Array = []) -> void:
	if net_role == NetRole.PUPPET and race != null \
			and race.has_method("net_forward_fx"):
		race.net_forward_fx(self, kind, args)


## ИИ: едет к точке на оси трассы впереди себя, стреляет по машине в прицеле,
## кидает мину под соперника сзади.
func _ai_control(delta: float, on_ground: bool) -> void:
	# Футбол: цели ботам считает менеджер матча (роль, мяч, ворота) —
	# трасса не нужна, оружие в футболе не применяется.
	if soccer_brain != null:
		var cmd: Vector2 = soccer_brain.ai_drive(self)
		_drive(delta, on_ground, cmd.x, cmd.y, false, false)
		return
	if track == null:
		return
	var curve: Curve3D = track._curve
	var length := curve.get_baked_length()
	var my_off := track_offset
	var look := 6.0 + linear_velocity.length() * 0.45
	var target := curve.sample_baked(fposmod(my_off + look, length))

	var to_target := target - global_position
	to_target.y = 0.0
	var fwd := -global_transform.basis.z
	fwd.y = 0.0
	var angle := fwd.signed_angle_to(to_target, Vector3.UP)
	var steer := clampf(angle * 2.0, -1.0, 1.0)
	var throttle := 1.0 if absf(angle) < 0.9 else 0.45
	# Умное торможение: скорость сбрасывается ЗАРАНЕЕ перед крутым
	# поворотом или кромкой обрыва, а не когда уже вылетел за ограждение.
	var allowed := _ai_allowed_speed(curve, length, my_off)
	var speed := linear_velocity.length()
	if speed > allowed + 1.5:
		throttle = -1.0
	elif speed > allowed:
		throttle = 0.0
	_drive(delta, on_ground, throttle, steer, false, false)

	_ai_fire_cd -= delta
	if _ai_fire_cd <= 0.0 and weapon >= 0:
		_ai_fire_cd = randf_range(1.6, 3.2)
		match weapon:
			Weapons.ROCKET, Weapons.LASER, Weapons.FREEZE, Weapons.SCRAMBLE:
				if _enemy_ahead():
					use_weapon()
			Weapons.MINE, Weapons.OIL:
				if _enemy_behind() and randf() < 0.6:
					use_weapon()
			Weapons.MAGNET:
				if _enemy_near(12.0):
					use_weapon()
			Weapons.AIRSTRIKE:
				use_weapon()
			Weapons.BOOST:
				if throttle > 0.5:
					use_weapon()
			Weapons.SHIELD:
				# Щит — когда соперник рядом (есть от кого закрываться и
				# кого задеть), иначе изредка просто так.
				if _enemy_near(10.0) or randf() < 0.2:
					use_weapon()


## Сколько ИИ можно ехать прямо сейчас, чтобы вписаться во всё, что впереди.
## Идём по оси трассы сэмплами, два предела скорости:
## 1) Поворот В ПЛАНЕ: нос крутится максимум steer_speed_min рад/с, значит
##    при кривизне κ вписаться можно лишь на v = ω/κ (с запасом 0.8).
## 2) ГРЕБЕНЬ (выпуклый перелом профиля — вершина подъёма, кромка обрыва):
##    быстрее v²·κ_верт = g машина ВЗЛЕТАЕТ — а в полёте она не рулит по
##    трассе и выше кромки ограждения не ведётся: летит по прямой и падает
##    за трассой, если трасса в это время поворачивает. Держим скорость у
##    предела отрыва (×1.35 — лёгкий подскок можно, дальний полёт нельзя).
## Дальним точкам разрешается быть быстрее на тормозной путь: v² = v_т²+2ad.
func _ai_allowed_speed(curve: Curve3D, length: float, my_off: float) -> float:
	var allowed := max_speed * ai_rubber
	var step := 4.0
	var prev := _axis_dir(curve, length, my_off)
	for i in range(1, 16):
		var d := step * i
		var dir := _axis_dir(curve, length, my_off + d)
		var prev_h := Vector3(prev.x, 0.0, prev.z)
		var dir_h := Vector3(dir.x, 0.0, dir.z)
		if prev_h.length_squared() > 1e-6 and dir_h.length_squared() > 1e-6:
			var bend_h := prev_h.normalized().angle_to(dir_h.normalized())
			if bend_h > 0.02:
				var v_corner: float = clampf(
						0.8 * steer_speed_min * step / bend_h, 10.0, max_speed)
				allowed = minf(allowed,
						sqrt(v_corner * v_corner + 2.0 * 8.0 * d))
		var pitch_drop := asin(clampf(prev.y, -1.0, 1.0)) \
				- asin(clampf(dir.y, -1.0, 1.0))
		if pitch_drop > 0.03:
			var v_crest: float = clampf(
					1.35 * sqrt(9.8 * step / pitch_drop), 10.0, max_speed)
			allowed = minf(allowed, sqrt(v_crest * v_crest + 2.0 * 8.0 * d))
		prev = dir
	return allowed


## Направление оси трассы (3D, с высотой) у отметки off.
func _axis_dir(curve: Curve3D, length: float, off: float) -> Vector3:
	var a := curve.sample_baked(fposmod(off, length))
	var b := curve.sample_baked(fposmod(off + 1.5, length))
	var d := b - a
	return d.normalized() if d.length_squared() > 1e-6 else Vector3.FORWARD


## Общая аркадная езда для игрока и ИИ.
func _drive(
	delta: float, on_ground: bool,
	throttle: float, steer: float, handbraking: bool, jumping: bool
) -> void:
	# Глушилка: лево и право поменяны местами. Именно здесь, а не на чтении
	# ввода — инверсия достаётся и игроку, и боту одной строкой.
	if _scramble_time > 0.0:
		steer = -steer
	_steer_visual = lerpf(_steer_visual, steer * 0.45, 9.0 * delta)
	_yaw_cmd_sign = 0.0

	var forward := -global_transform.basis.z
	var speed := linear_velocity.dot(forward)
	# Эффекты оружия: заморозка режет предел скорости и тягу, буст — растит.
	var fx_mult := 1.0
	if _freeze_time > 0.0:
		fx_mult = 0.55
	elif _oil_slow_time > 0.0:
		fx_mult = 0.6   # масло без заноса (ступень < II): только тише
	elif _boost_time > 0.0:
		# III ступень ускорения — сильнее (спецификация игрока 04.09;
		# 08.09: 1.65 → 1.55, «третий уровень чуть поменьше»).
		fx_mult = 1.55 if wstep(Weapons.BOOST) >= 3 else 1.45
	# Рыхлый песок за полотном (песчаная трасса): тяга и потолок скорости
	# заметно ниже — срезать по песку невыгодно, ограждений там нет.
	# 0.55 -> 0.40 (31.08: «пески нужно сделать более замедляющими»).
	if _on_sand:
		fx_mult *= 0.40
	fx_mult *= carry_slow   # ведение мяча в футболе (см. carry_slow)
	var eff_max := max_speed * ai_rubber * fx_mult

	if on_ground:
		# Рыхлый песок не только режет тягу и потолок — он активно ТОРМОЗИТ
		# уже разогнавшуюся машину до песчаного потолка (01.09: «песок должен
		# тормозить сильнее»: один множитель 0.40 скорость ВЫШЕ потолка не
		# гасил вовсе — тяга просто отключалась, и машина неслась по песку
		# накатом, теряя ход лишь трением).
		if _on_sand:
			var sand_h := linear_velocity
			sand_h.y = 0.0
			if sand_h.length() > eff_max:
				apply_central_force(
						-sand_h.normalized() * brake_power * 1.3 * mass * 0.1)
		# Тяга/тормоз. На масле колёса буксуют: и разогнаться, и оттормозиться
		# почти нельзя — машину просто несёт юзом, пока занос не кончится.
		if absf(speed) < eff_max or signf(throttle) != signf(speed):
			var power := engine_power if throttle > 0.0 else brake_power
			if _slip_time > 0.0:
				power *= slip_thrust
			apply_central_force(
					forward * throttle * power * ai_rubber * fx_mult * mass * 0.1)

		# Руль: почти не слабеет на скорости (RnRR-манёвренность).
		# После тарана (_bump_spin_time) руль слабый: жёсткий lerp съел бы
		# закрутку от удара за пару кадров, а машину должно довернуть.
		var yaw_rate := 2.5 if _bump_spin_time > 0.0 else 10.0
		if absf(speed) > 0.5:
			var speed_t: float = clampf(absf(speed) / max_speed, 0.0, 1.0)
			var turn_rate: float = lerpf(steer_speed, steer_speed_min, speed_t)
			# Скорость поворота коррелирует со скоростью машины: почти
			# стоя не развернёшься, полная сила руля — от steer_full_speed.
			# НО: если нос сильно поперёк трассы (после перпендикулярного
			# удара в отбойник машина почти стоит) — руль работает и на
			# малой скорости, иначе не развернуться, не разогнавшись в стену.
			var speed_factor := clampf(absf(speed) / steer_full_speed, 0.0, 1.0)
			if _track_ang_abs > deg_to_rad(35.0):
				speed_factor = maxf(speed_factor, 0.6)
			turn_rate *= speed_factor
			# Задний ход — руль зеркалится, как в жизни.
			var direction := signf(speed)
			_yaw_cmd_sign = signf(steer) * direction
			angular_velocity.y = lerpf(
				angular_velocity.y,
				steer * turn_rate * direction,
				yaw_rate * delta
			)
		else:
			# Стоя руль не крутит, но случайную закрутку (от толчков,
			# приземлений на угол) гасим — сама разворачиваться не должна.
			angular_velocity.y = lerpf(angular_velocity.y, 0.0, yaw_rate * delta)

		# Гашение бокового сноса (аркадное сцепление).
		var right := global_transform.basis.x
		var side_speed := linear_velocity.dot(right)
		_side_speed = side_speed  # для дыма из-под колёс на заносе
		var current_grip := grip_handbrake if handbraking else grip
		# Зимняя трасса: укатанный снег держит хуже (TrackBuilder.SNOW_GRIP).
		if track != null:
			current_grip *= track.road_grip()
		# Масляное пятно: сцепления почти нет — машину несёт юзом.
		if _slip_time > 0.0:
			current_grip = slip_grip
		apply_central_force(-right * side_speed * current_grip * mass * 0.1)

		# Прыжок — фирменная механика Rock'n'Roll Racing.
		if jumping and _jump_cd <= 0.0:
			# Импульс разовый: mass * скорость (без 0.1 — это не сила за кадр).
			apply_central_impulse(Vector3.UP * jump_impulse * mass)
			_jump_time = 0.6
			_jump_cd = 0.8
	else:
		_side_speed = 0.0  # в полёте колёса не скользят — дыма нет
		# В полёте руль тоже работает: рысканье как на земле, но мягче.
		# Без руля цель — ноль: случайная закрутка на взлёте/приземлении
		# гасится, машина не разворачивается сама.
		var direction := 1.0 if speed >= 0.0 else -1.0
		if absf(steer) > 0.01:
			_yaw_cmd_sign = signf(steer) * direction
		angular_velocity.y = lerpf(
			angular_velocity.y,
			steer * air_steer_speed * direction,
			(2.0 if _bump_spin_time > 0.0 else 6.0) * delta
		)
		# В воздухе активно выравниваем корпус (и гасим кувырок), чтобы
		# приземляться на колёса. Первые полсекунды полёта цель — НОРМАЛЬ
		# последней опоры (подскок от земли идёт параллельно склону, нос
		# не задирается), дальше плавно переходим к горизонту (дальний
		# полёт — место посадки неизвестно).
		var target_up := _ground_normal.lerp(
				Vector3.UP, clampf(_air_time / 0.5, 0.0, 1.0)).normalized()
		var up := global_transform.basis.y
		var torque := up.cross(target_up) * 14.0 * mass * 0.1
		# Демпфируем вращение по крену/тангажу, рысканье не трогаем.
		var spin := angular_velocity
		spin.y = 0.0
		torque -= spin * 2.5 * mass * 0.1
		apply_torque(torque)


## У ограждения машина не тормозится и не отскакивает, а НАПРАВЛЯЕТСЯ
## вдоль стены без потери скорости: в полосе ~1.4 м до стены вся
## горизонтальная скорость перенаправляется вдоль касательной трассы
## с сохранением модуля. Именно ДО контакта: решатель столкновений
## успевает съесть нормальную составляющую раньше нашего кадра, и
## отредактированная задним числом скорость уже была бы потеряна.
## Всё направленно: движение и руление ОТ стены свободные. Доворот
## держится ещё 0.35 с после схода — закрутку от касания углом гасим.
func _wall_slide(delta: float) -> void:
	# На трассе без ограждений (футбол, стенды) вести не вдоль чего.
	# (До 14.09 такой была и песчаная: съезд на песок был легален, его
	# наказывал сам песок — см. _on_sand; теперь и там отбойники.)
	if track == null or not track.has_walls:
		_wall_touch = false
		_wall_near = false
		return
	# Кузов больше НЕ сталкивается с тримешем ограждения в решателе: стыки
	# сегментов — «рёбра», о которые машину то отбрасывало, то тормозило,
	# то разворачивало (жалобы 28.08–01.09, капы ниже лечили лишь следствия).
	# Стена для машин теперь целиком аналитическая: ведение направляет
	# скорость вдоль ГЛАДКОЙ осевой кривой, кламп в конце функции держит
	# кузов внутри грани. Исключение действует только на пару машина-стена:
	# снаряды, волна глушилки и мяч сталкиваются со стеной как раньше.
	if _wall_body == null or not is_instance_valid(_wall_body):
		for wnode in get_tree().get_nodes_in_group("walls"):
			_wall_body = wnode
			add_collision_exception_with(wnode)
	var curve: Curve3D = track._curve
	var length := curve.get_baked_length()
	var off := track_offset
	var axis_pos := curve.sample_baked(off)
	var tangent := curve.sample_baked(fposmod(off + 0.5, length)) - axis_pos
	tangent.y = 0.0
	# Наружу — от оси трассы к стене (работает для обоих бортов).
	var n := global_position - axis_pos
	n.y = 0.0
	var dist := n.length()
	if tangent.length_squared() < 1e-6 or dist < 0.01:
		_wall_touch = false
		_wall_near = false
		return
	tangent = tangent.normalized()
	n /= dist

	# Выше кромки ограждения ведение выключено — стену можно перелетать.
	# Ниже кромки оно работает ВСЕГДА, в том числе в полёте и сразу после
	# прыжка: раньше тут стоял таймер прыжка, и задев стену в полёте,
	# машина втыкалась в неё как в невидимую — контакт без перехвата
	# мгновенно съедал скорость.
	if global_position.y - 0.3 > axis_pos.y + TrackBuilder.WALL_HEIGHT:
		_wall_align_time = 0.0
		_wall_touch = false
		_wall_near = false
		return

	var h := linear_velocity
	h.y = 0.0
	var v_out := h.dot(n)
	# Просит ли руль прямо сейчас рысканье ПРОЧЬ от стены.
	var fwd := -global_transform.basis.z
	fwd.y = 0.0
	if fwd.length_squared() < 1e-6:
		_wall_touch = false
		_wall_near = false
		return
	fwd = fwd.normalized()
	var into_sign := signf(fwd.signed_angle_to(n, Vector3.UP))
	var steering_away := _yaw_cmd_sign != 0.0 and _yaw_cmd_sign == -into_sign
	# Зона ведения — динамическая: по вылету кузова В СТОРОНУ стены
	# (нос 1.5 м + борт 0.85 м, проекции на нормаль). Упреждение — ровно
	# ОДИН кадр сближения: перехватить надо до решателя (иначе он съест
	# скорость), но не раньше — машина должна ВИЗУАЛЬНО КАСАТЬСЯ
	# ограждения, когда подруливает вдоль него, а не отталкиваться от
	# невидимой стенки в полуметре.
	var reach := 1.5 * absf(fwd.dot(n))
	var right_h := global_transform.basis.x
	right_h.y = 0.0
	if right_h.length_squared() > 1e-6:
		reach += 0.85 * absf(right_h.normalized().dot(n))
	# Полотно переменной ширины — грань ограждения берём в ТЕКУЩЕЙ точке
	# трассы, иначе в узких местах (шпилька) ведение включалось бы уже
	# внутри стены, а на широких — в нескольких метрах от неё.
	var wall_face := track.half_width_at_offset(off) \
			- TrackBuilder.WALL_THICKNESS * 0.5
	# «Касание» — аналитическое (кузов дотянулся до грани), а не контакт
	# решателя: с исключением выше солвер стену для машин не видит вовсе.
	# Дальше пары метров за гранью — это не пристенок, а вылет (телепорт
	# стенда, перелёт): там track_offset может быть протухшим, и «касание»
	# врало бы (см. ту же оговорку в _clamp_inside_walls).
	# ГИСТЕРЕЗИС порога (08.09). С одним порогом состояние «касается»
	# трещало: депенетрация ставит кузов ровно на грань, и каждые
	# 8-16 кадров касание на кадр пропадало. В такой кадр ведение молчит,
	# шины успевают довернуть скорость в стену, а на следующем кадре
	# ведение возвращает её на касательную разом — рывок 45 м/с² при
	# ровных 16 (стенд TestWallLeave). Отпускаем, только отойдя на 0.35 м.
	var touching := dist + reach > wall_face - (0.35 if _wall_touch else 0.05) \
			and dist < wall_face + 0.3
	_wall_touch = touching
	_wall_near = touching
	# ЦЕНТР за гранью — это НЕ пристенок: либо машина снаружи (перелёт,
	# телепорт стенда — её возвращает автовозврат «Вне трассы», тянуть
	# сквозь стену было бы телепортом), либо track_offset протух и dist
	# меряется к чужой точке оси. И вести, и клампить тут нельзя. Допуск
	# 0.3: в норме кламп ниже держит центр на face-reach, за кадр наружу
	# не пройти и полуметра — глубже центр честно не заходит.
	if dist > wall_face + 0.3:
		_wall_align_time = 0.0
		return
	var guiding := touching or (
			v_out > 0.05 and dist + reach + v_out * delta * 1.2 > wall_face)
	if guiding:
		_wall_align_time = 0.35
	if _wall_align_time <= 0.0:
		return
	_wall_align_time -= delta

	# Перенаправляем на «рельс» только при СБЛИЖЕНИИ со стеной. Если
	# скорость уже от стены/вдоль — НЕ трогаем вовсе: раньше здесь
	# направление бралось из мгновенной скорости (которую решатель мог
	# только что развернуть ударом о ребро), а величина накачивалась из
	# памяти до полной — машину «выстреливало» в случайную сторону
	# («внезапно меняет направление»). Фантомные броски гасят капы ниже.
	if guiding and (v_out > 0.0 or h.length() < 0.1):
		# Вся горизонтальная скорость — вдоль стены, БЕЗ потери хода:
		# ограждение только направляет и гасит сам удар (40% скорости
		# сближения при перехвате; скользящий удар почти не теряет,
		# перпендикулярный — ощутимо). Скрежета вдоль стены НЕТ — просьба
		# 07.09 «пусть скорость об стену вообще не снижается, только
		# искры» (вариант с торможением у борта показался слишком
		# жёстким); чтобы у борта нельзя было ехать без руля, стена
		# больше не доворачивает кузов по кривизне полотна — см. ниже.
		# Перепрыгнуть стену по-прежнему можно: выше кромки ведение
		# отключается (см. проверку высоты выше).
		var s := maxf(h.length(), _recent_hspeed)
		s -= 0.4 * maxf(v_out, 0.0)
		s = maxf(s, 0.0)
		# Память скорости срезаем вслед — иначе она вернёт штраф обратно.
		_recent_hspeed = minf(_recent_hspeed, s)
		# Знак «вдоль»: мгновенная продольная скорость может быть ~0 или
		# искажена ударом — при слабом сигнале берём память направления,
		# затем нос (он ограничен ±80° к оси и назад не смотрит).
		var along := h.dot(tangent)
		if absf(along) < 2.0 and _recent_hdir != Vector3.ZERO:
			along = _recent_hdir.dot(tangent) * maxf(_recent_hspeed, 1.0)
		if absf(along) < 0.5:
			along = fwd.dot(tangent)
		var dir := tangent * (1.0 if along >= 0.0 else -1.0)
		if steering_away:
			# Руль просит прочь от стены — выпускаем ПОД УГЛОМ от
			# ограждения, а не строго вдоль. Иначе не оторваться:
			# кривизна трассы каждый кадр даёт новое сближение, ведение
			# снова ставит скорость «на рельс» и стирает всё, что руль
			# наработал, а довернуть нос мешает корма, упёртая в стену.
			var esc := dir.rotated(Vector3.UP, deg_to_rad(22.0))
			if esc.dot(n) > 0.0:
				esc = dir.rotated(Vector3.UP, -deg_to_rad(22.0))
			dir = esc
		linear_velocity = dir * s + Vector3.UP * linear_velocity.y
	# Стена — тримеш из сотен сегментов, и кузов-коробка, скользя вдоль,
	# иногда цепляет ВНУТРЕННЕЕ ребро стыка — решатель швыряет машину к
	# оси («еду вдоль ограждения и будто на что-то наезжаю») или вверх.
	# Кап скорости ОТ стены теперь ВСЕГДА в пристенке: без руля прочь —
	# 1.2 м/с (скорости от стены взяться неоткуда, фантомные отбросы
	# решателя режем), с рулём прочь — 3.0 м/с (отойти от стены можно,
	# «выстрелить» — нет: раньше выпуск под 22° на полной памяти скорости
	# и отбросы депенетрации при нажатом руле не капались вовсе — машина
	# ОТЛЕТАЛА от ограждения). Подскок режем в том же окне.
	if touching or _wall_align_time > 0.0:
		var out_cap := 3.0 if steering_away else 1.2
		var h_now := linear_velocity
		h_now.y = 0.0
		var out_now := h_now.dot(n)
		# ...НО не режем уход, который объясняет САМ НОС машины. Едешь прямо
		# вдоль загнутого борта — трасса уходит вбок, и машина честно
		# отделяется от стены со скоростью v·sin(угол к касательной): на
		# 25 м/с и 10° это 4.3 м/с, вчетверо больше капа. Кап держал её
		# у борта, а через 0.35 с окна отпускал — «в момент отрыва машину
		# подёргивает в сторону борта» (жалоба 08.09). Отброс решателя от
		# ребра, ради которого кап и стоит, носом не объясняется: он всегда
		# ВБОК от того, куда машина смотрит.
		var nose_out := fwd.dot(n) * h_now.length()
		out_cap = maxf(out_cap, -nose_out)
		if out_now < -out_cap:
			linear_velocity -= n * (out_now + out_cap)
	# Депенетрация — вручную: солвер стену не видит, кузов держит этот
	# кламп. Грань считается от гладкой осевой кривой — никаких рёбер,
	# машина скользит вдоль ограждения без отбросов и подскоков.
	# Шаг ограничен — никаких рывков (случай «центр за гранью» отсеян
	# ранним выходом выше).
	var over := dist + reach - wall_face
	if over > 0.0:
		global_position -= n * minf(over, 1.5)
		var out_v := linear_velocity.dot(n)
		if out_v > 0.0:
			linear_velocity -= n * out_v
	if _jump_time <= 0.0 and (touching or _wall_align_time > 0.0):
		# Клапан подскока: депенетрация вклиненного угла/ребра не должна
		# закидывать кузов на стену (после прыжка отключён).
		linear_velocity.y = minf(linear_velocity.y, 1.0)
		# И не должна крутить кузов: удар о ребро сегмента у стены даёт
		# мгновенный крен/тангаж — режем жёстко (мягкое гашение торкой
		# ниже не успевает за разовым импульсом).
		var wall_spin := angular_velocity
		wall_spin.y = 0.0
		if wall_spin.length() > 1.5:
			wall_spin = wall_spin.limit_length(1.5)
			angular_velocity = Vector3(
					wall_spin.x, angular_velocity.y, wall_spin.z)
	if touching:
		# Царапание стены не должно опрокидывать: держим корпус к
		# горизонту и гасим крен/тангаж (как в полёте).
		var up := global_transform.basis.y
		var spin := angular_velocity
		spin.y = 0.0
		apply_torque((up.cross(Vector3.UP) * 14.0 - spin * 2.5) * mass * 0.1)
		# Искры о борт (просьба 07.09): снопы из точки касания на грани
		# ограждения, пока машина трётся о него на ходу. Сила — от
		# скорости; на сервере FxKit их и так не рисует.
		_wall_spark_time -= delta
		var hspeed := h.length()
		# Вибрация — на ВЪЕЗД в борт (касания не было 0,35 с), а не всю
		# тёрку: сила от скорости вдоль нормали к стене.
		var now_ms := Time.get_ticks_msec()
		if now_ms - _hap_wall_ms > 350:
			_haptic_hit(maxf(absf(h.dot(n)) * 2.0, hspeed * 0.4))
		_hap_wall_ms = now_ms
		if _wall_spark_time <= 0.0 and hspeed > 3.0:
			_wall_spark_time = WALL_SPARK_PERIOD
			var at := axis_pos + n * wall_face
			at.y = global_position.y + 0.25
			# Сноп — от стены на полотно (вверх с грани он уходил в борт).
			SparksFx.spawn(get_parent(), at, hspeed * 0.35,
					(-n + Vector3.UP * 0.7).normalized())

	# Если руль прямо сейчас просит рысканье ПРОЧЬ от стены — не мешаем:
	# ни доворота, ни гашения (иначе у стены нельзя отрулить). Занос от
	# масла тоже не гасим: доворот и обнуление рысканья съедали закрутку,
	# и наезд на пятно у ограждения выглядел лёгким тычком (просьба 02.09
	# — машину должно ЗАМЕТНО разворачивать в ограждение).
	if steering_away or _slip_time > 0.0:
		return
	# Доворот — только пока кузов ДЕЙСТВИТЕЛЬНО у грани. Раньше он жил ещё
	# 0.35 с после схода (_wall_align_time), и оторвавшуюся машину стена
	# продолжала «вести» вслед за своим изгибом, обнуляя рысканье, — а по
	# истечении окна руль возвращался разом: тот самый рывок в сторону
	# борта при отрыве (жалоба 08.09). Гасить закрутку от касания углом
	# после схода больше незачем: кузов со стеной в решателе не
	# сталкивается вовсе (исключение выше), закручивать нечему.
	if not touching:
		return
	# Иначе — доворот вдоль стены, но ТОЛЬКО пока нос заметно поперёк:
	# ограждение разворачивает уткнувшийся кузов вдоль себя и на этом
	# останавливается (WALL_ALIGN_FREE). Раньше доворот шёл до нуля, до
	# самой касательной — а она в повороте поворачивается вместе с
	# трассой: машина у борта ехала по изгибам сама, без руля (жалоба
	# 04.09). Теперь у стены руль по-прежнему нужен.
	var ang := fwd.signed_angle_to(tangent, Vector3.UP)
	if absf(ang) <= WALL_ALIGN_FREE:
		return
	var turn := (ang - signf(ang) * WALL_ALIGN_FREE) \
			* minf(1.0, wall_align_speed * delta)
	rotate(Vector3.UP, turn)
	angular_velocity.y = 0.0
	# Доворот стеной — платный (WALL_TURN_LOSS): в повороте касательная
	# уходит вместе с трассой, и без этого нос тянулся за ней даром, а
	# шины везли машину по дуге сами. Память скорости режем вслед, иначе
	# ведение вернёт ход обратно (см. _recent_hspeed в перенаправлении).
	var keep := maxf(0.0, 1.0 - WALL_TURN_LOSS * absf(turn))
	linear_velocity.x *= keep
	linear_velocity.z *= keep
	_recent_hspeed *= keep


## Кузов у грани ограждения. Раньше — контакт решателя; теперь стена для
## машин аналитическая (см. _wall_slide), и «касание» — вылет кузова до
## грани, посчитанный там же на этом кадре физики.
func _touching_wall() -> bool:
	return _wall_near


## Не даёт кузову развернуться больше max_track_angle_deg поперёк направления
## трассы в ближайшей точке (как в RnRR — задом наперёд не поедешь).
## Лишний угол снимается сразу, а рысканье урезается предиктивно: клампы
## выполняются ДО интеграции физики, и без предикции машина каждый кадр
## проскакивала бы за предел и дёргалась на границе.
func _clamp_heading(delta: float) -> void:
	if track == null:
		return
	var curve: Curve3D = track._curve
	var length := curve.get_baked_length()
	var off := track_offset
	var tangent := curve.sample_baked(fposmod(off + 0.5, length)) \
			- curve.sample_baked(off)
	tangent.y = 0.0
	var fwd := -global_transform.basis.z
	fwd.y = 0.0
	if tangent.length_squared() < 1e-6 or fwd.length_squared() < 1e-6:
		return
	var ang := tangent.signed_angle_to(fwd, Vector3.UP)
	# Занос от масла: лимит поперечного угла ОТПУЩЕН — машину честно
	# разворачивает (хоть задом наперёд), иначе эффект пятна был незаметен
	# (просьба 02.09). Когда занос кончается, перебор снимает штатный
	# мгновенный кламп ниже — для закрученной машины это резкий доворот,
	# но он совпадает с моментом, когда игрок снова получает управление.
	if _slip_time > 0.0:
		_track_ang_abs = absf(ang)
		return
	var limit := deg_to_rad(max_track_angle_deg)
	if absf(ang) > limit:
		rotate(Vector3.UP, -(ang - signf(ang) * limit))
		ang = signf(ang) * limit
	# Помощь развороту после перпендикулярного удара в отбойник: машина
	# почти стоит носом поперёк трассы, руль на нулевой скорости бессилен
	# (turn_rate ~ скорости) — раньше приходилось биться в стену ещё
	# несколько раз. Пока нос сильно поперёк (> 40°) и скорость мала,
	# корпус сам плавно доворачивается вдоль трассы.
	var h := linear_velocity
	h.y = 0.0
	if _grounded_wheels >= 2 and absf(ang) > deg_to_rad(35.0) \
			and h.length() < 8.0:
		var step := minf(2.4 * delta, absf(ang) - deg_to_rad(35.0))
		rotate(Vector3.UP, -signf(ang) * step)
		ang -= signf(ang) * step
	_track_ang_abs = absf(ang)
	# Положительное рысканье крутит нос туда же, куда растёт ang.
	var next := ang + angular_velocity.y * delta
	if absf(next) > limit:
		angular_velocity.y = (signf(next) * limit - ang) / delta


func _apply_suspension(_delta: float) -> void:
	_grounded_wheels = 0
	var normal_sum := Vector3.ZERO
	var space := get_world_3d().direct_space_state

	for point in WHEEL_POINTS:
		var start := global_transform * point
		var end := start + (-global_transform.basis.y) * suspension_rest

		var query := PhysicsRayQueryParameters3D.create(start, end)
		query.collision_mask = 1  # стены (слой 2) — не опора для колёс
		var hit := space.intersect_ray(query)
		if hit.is_empty():
			continue

		_grounded_wheels += 1
		normal_sum += hit["normal"]
		var hit_pos: Vector3 = hit["position"]
		var compression := 1.0 - start.distance_to(hit_pos) / suspension_rest

		# Пружина + демпфер вдоль оси корпуса вверх. Пружина прогрессивная:
		# при сильном сжатии (жёсткое приземление) жёсткость резко растёт,
		# чтобы подвеска не пробивалась «в пол». Член c⁶ — жёсткий «упор»
		# у дна хода: в ложбинах профиля на скорости прожатие доходило до
		# 0.97-0.99, кузов проседал до касания днищем полотна (машина
		# скребла и притормаживала), а визуальные колёса уходили под
		# асфальт до 40 см. У прожатия покоя (~0.25) добавка ничтожна —
		# обычная езда не меняется.
		var up := global_transform.basis.y
		var point_velocity := linear_velocity + angular_velocity.cross(start - global_position)
		var c2 := compression * compression
		var progressive := 1.0 + 2.0 * c2 + 12.0 * c2 * c2 * c2
		var spring_force := compression * suspension_strength * progressive
		var damp_force := -up.dot(point_velocity) * suspension_damping
		var force := up * (spring_force + damp_force) * mass * 0.1

		apply_force(force, start - global_position)

	_ground_normal = normal_sum.normalized() \
			if normal_sum.length_squared() > 1e-4 else Vector3.UP


# ---------- Бой ----------

## «Призрак» — и пока машины нет вовсе (пауза перед появлением), и мигание
## после него: обе фазы неуязвимы и ни для кого не мишень, поэтому все
## проверки оружия и контактов спрашивают одно это.
func is_ghost() -> bool:
	return _ghost_time > 0.0 or _respawn_wait > 0.0


## Машина сейчас «в паузе появления» — её нет на трассе. Автовозврат
## (Main._check_recovery, Soccer._check_recovery) в это время молчит:
## замороженное тело он принял бы за упавшее или застрявшее и переставил
## бы его мимо места, где машину уничтожили.
func is_respawning() -> bool:
	return _respawn_wait > 0.0


## Сообщить менеджеру гонки «по этой машине применили оружие» — для ленты
## событий в HUD («Player 1 [иконка] → Player 2»). Зовут снаряды, мины,
## пятна и разовые эффекты (магнит, лазер, авиаудар). Самопопадания и
## машины вне гонки менеджер отсеет сам (report_weapon_hit).
func notify_hit_by(attacker: Car, kind: int) -> void:
	if race != null and race.has_method("report_weapon_hit"):
		race.report_weapon_hit(attacker, self, kind)


## ВИБРАЦИЯ телефона от событий СВОЕЙ машины (06.12, autoload Haptics).
## Боты, марионетки и сервер не вибрируют; стенды без автозагрузок — тоже
## (узла /root/Haptics там нет). По сети эффекты оружия доходят до своей
## машины через Main._rx_fx теми же apply_*, поэтому хватает вызовов в них.
func _haptic(ms: int, amp: float) -> void:
	if not is_player or net_role == NetRole.PUPPET:
		return
	var h := get_node_or_null("/root/Haptics")
	if h != null:
		h.buzz(ms, amp)


## Удар силой closing (м/с сближения): толчок машин, борт.
func _haptic_hit(closing: float) -> void:
	if closing < 2.0:
		return
	var k := clampf((closing - 2.0) / 14.0, 0.0, 1.0)
	_haptic(int(lerpf(25.0, 110.0, k)), lerpf(0.3, 0.9, k))


## Откуда вылетает оружие: ПЕРЕДНЯЯ КРОМКА машины, а не её середина
## (просьба 04.09 — «выстрелы должны выходить от переднего края»). Все
## модели приведены к длине 3.2 м (CarModelLibrary.build), значит нос —
## в 1.6 м от центра; высота — по фарам, чуть выше бампера.
## from — «середина», от которой считаем: тело (стрельба) или ВИДИМОЕ
## положение машины (картинка луча, LaserFx).
static func muzzle_at(from: Vector3, fwd: Vector3) -> Vector3:
	return from + fwd * MUZZLE_AHEAD + Vector3.UP * MUZZLE_UP


## Точка вылета оружия у этой машины (по телу — так считает выстрел).
func muzzle_point(fwd: Vector3) -> Vector3:
	return muzzle_at(global_position, fwd)


## Применить текущее оружие (у машины в руках всегда не больше одного;
## новое берётся из боксов на трассе). Оружие тратится при использовании.
func use_weapon() -> void:
	if not alive or weapon < 0:
		return
	var _wd0 := Time.get_ticks_msec()
	var kind := weapon
	weapon = -1
	_hap_weapon = -1
	_haptic(35, 0.45)
	# По сети выстрел считает сервер, но клиенты должны его УВИДЕТЬ:
	# просим менеджера гонки разослать событие (вне сети — пустышка).
	if race != null and race.has_method("net_broadcast_weapon"):
		race.net_broadcast_weapon(self, kind)
	# Откуда и куда стреляем — по СЫРЫМ данным владельца (true_position /
	# true_forward), а не по телу: на сервере машина живого игрока —
	# сглаженная марионетка, в повороте её курс отстаёт от настоящего на
	# буфер подтяжки, и ракета уходила на градусы в сторону от того, куда
	# игрок целился, — «пролетела сквозь машину противника» (жалоба 07.09).
	# Вне сети и у ботов это то же самое тело.
	var origin := true_position()
	var fwd := true_forward()
	# Ступень этого вида у хозяина машины (магазин, 08.09) — см. Weapons.
	var step := wstep(kind)
	weapon_uses[kind] = int(weapon_uses.get(kind, 0)) + 1
	match kind:
		Weapons.MINE:
			# II ступень — ДВЕ мины, под левое и правое колесо (спецификация
			# игрока 04.09); I — взрыв шире на 15 %.
			var right := Vector3(-fwd.z, 0.0, fwd.x)
			# Смещения по ступеням — общая таблица Weapons.mine_offsets (та же
			# у клиентской копии в Main._spawn_weapon_visual): III — три мины
			# в ряд, пошире (просьба 10.09).
			for sx: float in Weapons.mine_offsets(step):
				var m := Mine.new()
				m.dropper = self
				m.radius_mult = 1.15 if step >= 1 else 1.0
				get_parent().add_child(m)
				m.global_position = origin - fwd * 2.4 + right * sx \
						+ Vector3.UP * 0.1
		Weapons.ROCKET, Weapons.FREEZE:
			var p := Projectile.new()
			p.shooter = self
			p.direction = fwd
			# Снаряд живого игрока проверяет попадание по ОТМОТАННЫМ целям —
			# как лазер: он целился в то, что видел на своём экране.
			p.lag = net_shot_lag()
			p.freeze = kind == Weapons.FREEZE
			# Ступени: I — снаряд крупнее (ракета) / заморозка дольше
			# (ледышка); II — самонаведение (ракета) / быстрее (ледышка).
			if p.freeze:
				# Заморозка: I — на 15 % дольше, II и III добавляют ПО
				# СЕКУНДЕ (спецификация игрока 09.09): 3.0 / 3.45 / 4.45 / 5.45.
				p.freeze_time = (3.45 if step >= 1 else 3.0) \
						+ (1.0 if step >= 2 else 0.0) \
						+ (1.0 if step >= 3 else 0.0)
				p.speed_mult = 1.2 if step >= 2 else 1.0
			else:
				p.hit_mult = 1.15 if step >= 1 else 1.0
				p.homing = step >= 2
				# III (просьба 09.09): ракета идёт за ЛИДЕРОМ гонки, а если
				# лидер — ты сам, за вторым. Цель назначаем при выстреле,
				# чтобы она не «переезжала» на встречных по пути.
				if step >= 3:
					p.life_mult = 1.8
					if race != null and race.has_method("chase_target"):
						p.hunt = race.chase_target(self)
			get_parent().add_child(p)
			p.global_position = muzzle_at(origin, fwd)
			FxKit.muzzle_flash(get_parent(), p.global_position,
					Color(0.6, 0.85, 1.0) if p.freeze else Color(1.0, 0.8, 0.35))
		Weapons.OIL:
			var oil := OilSlick.new()
			oil.dropper = self
			# I — пятно крупнее; заносить и крутить масло начинает со II
			# ступени, ниже — только замедляет (спецификация игрока 04.09).
			# III — пятно ещё больше (×1.4, просьба 09.09).
			oil.size_mult = 1.4 if step >= 3 else (1.15 if step >= 1 else 1.0)
			oil.slow_only = step < 2
			get_parent().add_child(oil)
			oil.global_position = origin - fwd * 3.0 + Vector3.UP * 0.12
		Weapons.MAGNET:
			_use_magnet()
		Weapons.LASER:
			_use_laser(fwd)
		Weapons.SCRAMBLE:
			var w := ScrambleWave.new()
			w.shooter = self
			w.direction = fwd
			# Отмотка целей — как у снарядов: стрелявший целился по своему
			# экрану (протокол 13).
			w.lag = net_shot_lag()
			# Ступени: I — сбитое управление дольше, II — волна быстрее.
			# III — ещё на 1 с дольше (просьба 09.09).
			w.stun_time = ScrambleWave.SCRAMBLE_TIME * (1.15 if step >= 1 else 1.0) \
					+ (1.0 if step >= 3 else 0.0)
			w.speed_mult = 1.3 if step >= 2 else 1.0
			get_parent().add_child(w)
			w.global_position = muzzle_at(origin, fwd)
			FxKit.muzzle_flash(get_parent(), w.global_position,
					Color(0.4, 0.95, 1.0))
			# Горизонтальная волна от машины в момент выстрела — сразу видно
			# радиус действия (просьба 31.08).
			FxKit.ring(get_parent(), global_position, ScrambleWave.HIT_R,
					Color(0.4, 0.95, 1.0))
		Weapons.AIRSTRIKE:
			_use_airstrike()
		Weapons.BOOST:
			apply_boost()
			FlashFx.spawn(get_parent(),
					global_position + Vector3.UP * 0.5, 1.2,
					Color(0.3, 0.9, 1.0))
			FxKit.ring(get_parent(), global_position, 2.2,
					Color(0.3, 0.9, 1.0))
		Weapons.SHIELD:
			apply_shield()
			var sc: Color = SHIELD_COLORS[clampi(_shield_level, 0, 3)]
			FlashFx.spawn(get_parent(),
					global_position + Vector3.UP * 0.5, 1.6, sc)
			FxKit.ring(get_parent(), global_position, 3.0, sc)
	var _wd := Time.get_ticks_msec() - _wd0
	if _wd > 100:
		print("[slow] use_weapon(%d) занял %d мс" % [kind, _wd])


## Ступень вида оружия у хозяина этой машины (0..Weapons.STEPS).
func wstep(kind: int) -> int:
	return Weapons.step_of(weapon_steps, kind)


## Дальность лазера по ступени: со II — через всю трассу (без предела;
## 400 м покрывают любую нашу трассу по прямой).
static func laser_range_for(step: int) -> float:
	return 400.0 if step >= 2 else LASER_RANGE


## Сколько держится луч (и жжёт): III ступень — в полтора раза дольше.
static func laser_lifetime_for(step: int) -> float:
	return LaserFx.LIFETIME * (1.5 if step >= 3 else 1.0)


## Магнит: ВСЕ машины заезда разово получают импульс к этой машине —
## магнит достаёт всю трассу (так и задумано игроком). Вблизи рывок сильный
## (сносит с траектории и разворачивает), с расстоянием слабеет до
## MAGNET_FAR и дальше уже не спадает.
## ДАЛЬНИХ ТЯНЕТ ВДОЛЬ ТРАССЫ, а не по прямой (см. _magnet_pull_dir): рывок
## по хорде к сопернику за поворотом уводил жертву в поле — жалоба 31.08
## «магнитит куда-то за пределы трассы, где никого нет». Подброса почти
## нет: магнит волочит по земле. Тем, кто ВПЕРЕДИ по гонке, магнит вдобавок
## режет скорость (осаживает); задних — только притягивает.
## Повторные рывки СЛАБЕЮТ (см. Car.magnet_wear): пара соперников, применив
## магнит подряд, выкидывала жертву с трассы суммой импульсов.
func _use_magnet() -> void:
	const MAGNET_PULL := 22.0     # импульс вблизи, м/с
	const MAGNET_FAR := 8.0       # к чему сходит на дальней дистанции
	const MAGNET_RANGE := 55.0    # дистанция, на которой спад завершён
	const MAGNET_SPIN := 2.6      # закрутка от рывка, рад/с
	const MAGNET_STOP_DELAY := 0.4 # III: через столько после рывка жертва встаёт
	const MAGNET_ICON_TIME := 1.5 # сколько над жертвой висит значок магнита
	FlashFx.spawn(get_parent(), global_position + Vector3.UP * 0.5, 3.2,
			Color(0.8, 0.3, 1.0))
	FxKit.ring(get_parent(), global_position, 5.0, Color(0.8, 0.3, 1.0))
	FxKit.lightning_burst(get_parent(), global_position + Vector3.UP * 0.8,
			Color(0.85, 0.4, 1.0), 7, 1.4)
	for node in get_tree().get_nodes_in_group("cars"):
		var other := node as Car
		if other == self or not other.alive or other.is_ghost():
			continue
		# Щит (08.09): магнит защищённого не тянет и не осаживает.
		if other.is_shielded():
			other.shield_block_fx()
			continue
		# ДАЛЬНОСТЬ мерим по картине стрелявшего (он видит соперников с
		# отставанием своего буфера, протокол 13), а НАПРАВЛЕНИЕ рывка — по
		# нынешним положениям: тянуть надо туда, где магнит есть сейчас.
		# Раньше вектор шёл из ОТМОТАННОЙ точки жертвы, и после её телепорта
		# (взрыв, респавн) история давала точку в другом конце трассы —
		# машину рвало в сторону от всех.
		var dist := global_position.distance_to(
				other.past_position(aim_lag(net_shot_lag(), other)))
		var dir := global_position - other.global_position
		dir.y = 0.0
		var len_now := dir.length()
		if len_now < 0.1:
			continue
		dir /= len_now
		# Дальних тянем ПО ТРАССЕ, а не сквозь неё.
		dir = _magnet_pull_dir(other, dir, dist)
		# И с полотна не сдёргиваем: у края рывок разворачивается вдоль
		# трассы, а если и вдоль некуда — магнит эту машину не трогает.
		var pull_dir := _magnet_guard(other, dir)
		if pull_dir.length_squared() < 1e-4:
			continue
		var t: float = clampf(dist / MAGNET_RANGE, 0.0, 1.0)
		var wear := other.magnet_wear()
		# Ступени магнита (08.09): I — рывок сильнее на 15 %; II — жертвы
		# теряют ВСЮ скорость (спецификация игрока 04.09).
		# III — ОТДЁРГИВАЕТ И ОСТАНАВЛИВАЕТ (просьба 09.09): рывок к магниту
		# в полтора раза сильнее, а через MAGNET_STOP_DELAY скорость жертвы
		# обнуляется — её дёрнуло назад, и она встала.
		var mstep := wstep(Weapons.MAGNET)
		var power: float = lerpf(MAGNET_PULL, MAGNET_FAR, t) * wear \
				* (1.5 if mstep >= 3 else (1.15 if mstep >= 1 else 1.0))
		var spin := MAGNET_SPIN * (1.0 - t) * wear \
				* (1.0 if randf() < 0.5 else -1.0)
		# Впередиедущих осаживаем ДО рывка: срежь скорость после — порезался
		# бы и сам импульс притяжения.
		if mstep >= 2:
			other.apply_speed_cut(0.0)
		elif _rival_is_ahead(other):
			other.apply_speed_cut(lerpf(0.65, 1.0, 1.0 - wear))
		other.push_from_blast(pull_dir, power, spin, 0.12)
		if mstep >= 3:
			get_tree().create_timer(MAGNET_STOP_DELAY).timeout.connect(
					func() -> void:
						if is_instance_valid(other) and other.alive:
							other.apply_speed_cut(0.0))
		other.show_effect_icon(Weapons.MAGNET, MAGNET_ICON_TIME)
		other.notify_hit_by(self, Weapons.MAGNET)
		# Разряд над жертвой — видно, кого дёрнуло.
		FxKit.lightning_burst(get_parent(),
				other.global_position + Vector3.UP * 0.9,
				Color(0.85, 0.4, 1.0), 4, 0.9)


## Куда магнит тянет жертву. Вблизи (до MAGNET_NEAR) — прямо к магниту, как
## и должно тянуть магнит. Дальше прямая перестаёт быть путём: соперник за
## поворотом стоит «через поле», и рывок по хорде уносил жертву с трассы —
## жалоба 31.08 «магнитит куда-то за пределы трассы, где никого нет».
## Поэтому с расстоянием направление плавно переходит в КАСАТЕЛЬНУЮ К
## ТРАССЕ, повёрнутую в сторону магнита по КРАТЧАЙШЕМУ пути по кольцу:
## дальнего волочёт по полотну — вперёд или назад по трассе.
func _magnet_pull_dir(victim: Car, straight: Vector3, dist: float) -> Vector3:
	const MAGNET_NEAR := 18.0   # ближе — тянем строго по прямой
	const MAGNET_ALONG := 45.0  # дальше — строго вдоль трассы
	if track == null or dist <= MAGNET_NEAR:
		return straight
	var curve: Curve3D = track._curve
	var length := curve.get_baked_length()
	var along := _axis_dir(curve, length, victim.track_offset)
	along.y = 0.0
	if along.length_squared() < 1e-6:
		return straight
	along = along.normalized()
	# Кратчайший ход по кольцу: положительный — магнит впереди по разметке.
	var delta := wrapf(track_offset - victim.track_offset,
			-length * 0.5, length * 0.5)
	if absf(delta) < 0.5:
		return straight
	along *= signf(delta)
	var t: float = clampf((dist - MAGNET_NEAR) / (MAGNET_ALONG - MAGNET_NEAR),
			0.0, 1.0)
	var mixed := straight.lerp(along, t)
	# Прямая и трасса могут смотреть строго навстречу (шпилька): смесь
	# схлопывается в ноль — тогда правда за трассой.
	return mixed.normalized() if mixed.length_squared() > 1e-4 else along


## Множитель силы для СЛЕДУЮЩЕГО рывка магнита по этой машине и отметка
## самого рывка. Пока рывки идут в окне MAGNET_WEAR_TIME, каждый следующий
## слабее: 1.0, 0.55, 0.38, 0.29… Жалоба 31.08: «несколько машин применили
## магнит — и тебя выкидывает с трассы с огромной силой»; сумма трёх полных
## импульсов и правда выносила за ограждение.
func magnet_wear() -> float:
	const MAGNET_WEAR_TIME := 3.0
	var mult := 1.0 / (1.0 + 0.8 * _magnet_worn)
	_magnet_worn += 1.0
	_magnet_worn_time = MAGNET_WEAR_TIME
	return mult


## Не выдёргивать жертву С ПОЛОТНА: составляющую рывка НАРУЖУ от оси трассы
## гасим по мере приближения к краю. Магнит соперника за поворотом тянет по
## хорде — «мимо трассы», и на песчаной трассе (до 14.09 — без ограждений)
## это заканчивалось полётом в пески. У края рывок остаётся, но идёт ВДОЛЬ
## трассы, а не в сторону от неё; если и вдоль некуда (магнит ровно сбоку
## за ограждением) — возвращаем ноль, и рывка не будет вовсе.
func _magnet_guard(victim: Car, dir: Vector3) -> Vector3:
	const EDGE_MARGIN := 2.0   # ближе этого к грани борта наружу не тянем
	const EDGE_FADE := 5.0     # на каком запасе гашение начинается
	if victim.track == null:
		return dir
	var curve: Curve3D = victim.track._curve
	var length := curve.get_baked_length()
	var off := fposmod(victim.track_offset, length)
	var axis_pos := curve.sample_baked(off)
	var n := victim.global_position - axis_pos
	n.y = 0.0
	var from_axis := n.length()
	if from_axis < 0.01:
		return dir
	n /= from_axis
	var outward := dir.dot(n)
	if outward <= 0.0:
		return dir  # тянет К оси трассы — пусть тянет
	var room: float = victim.track.half_width_at_offset(off) \
			- EDGE_MARGIN - from_axis
	var keep: float = clampf(room / EDGE_FADE, 0.0, 1.0)
	var fixed := dir - n * outward * (1.0 - keep)
	if fixed.length_squared() > 1e-4:
		return fixed.normalized()
	# Рывок был СТРОГО наружу — разворачиваем его вдоль трассы, в ту
	# сторону, куда он и «смотрел».
	var tangent := curve.sample_baked(fposmod(off + 1.0, length)) - axis_pos
	tangent.y = 0.0
	if tangent.length_squared() < 1e-6:
		return Vector3.ZERO
	tangent = tangent.normalized()
	var along := dir.dot(tangent)
	return tangent * signf(along) if absf(along) > 0.05 else Vector3.ZERO


## «Соперник впереди?» для магнита — по прогрессу ГОНКИ (накопленный путь
## вдоль оси, как считает места Main), а не по геометрии: на петлях трассы
## машина «перед носом» может по заезду быть позади. Вне заезда (стенды
## без Main) — фолбэк по геометрии, перед носом = впереди.
func _rival_is_ahead(other: Car) -> bool:
	if race != null and race.has_method("progress_of"):
		return race.progress_of(other) > race.progress_of(self)
	var fwd := -global_transform.basis.z
	return fwd.dot(other.global_position - global_position) > 0.0


## Лазер: луч вперёд, уничтожает ВСЕ машины на пути. Урон действует ВСЁ
## время жизни луча (LaserFx.LIFETIME, ~полсекунды), а не один кадр
## выстрела: луч едет с носом стрелявшего, и машина, ВЪЕХАВШАЯ в видимый
## луч, раньше оставалась цела — «проезжают сквозь лазер не уничтожаясь»
## (жалоба 31.08). Проверка повторяется каждый тик в _tick_effects.
func _use_laser(fwd: Vector3) -> void:
	# Отмотка целей для выстрела ЖИВОГО ИГРОКА (на сервере его машина —
	# марионетка): стрелявший целился в картину своего экрана, где соперник
	# отстаёт на буфер воспроизведения (~0.35 c, Car.BUF_DELAY) и полёт
	# пакета. Сервер меряет попадание по позициям НА ТОТ МОМЕНТ (история
	# _pos_hist) — «попал в то, что видел». Боты и оффлайн стреляют по
	# текущему миру: их картина и есть правда.
	_laser_lag = net_shot_lag()
	# Ступени лазера (08.09): II — через всю трассу, III — луч дольше.
	var lstep := wstep(Weapons.LASER)
	_laser_left = laser_lifetime_for(lstep)
	LaserFx.spawn(get_parent(), muzzle_point(fwd), fwd, laser_range_for(lstep),
			self, laser_lifetime_for(lstep))
	_laser_sweep(fwd)


## Один тик урона лазера: все живые машины в коридоре луча гибнут.
## Жертва после destroy — «призрак», повторные тики её не трогают.
func _laser_sweep(fwd: Vector3) -> void:
	# Полуширина коридора поражения. Было 1.6 м при полуширине кузова
	# 0.85 и толщине луча 0.11: машина гибла, когда луч проходил в
	# полуметре ОТ неё — «лазер его не касается, но уничтожает» (жалоба
	# 08.09). Теперь коридор равен геометрическому касанию плюс щепотка
	# на разницу картинок.
	const HALF_WIDTH := 1.15
	# Ступени лазера: I — коридор шире на 15 %, II — без предела дальности.
	var lstep := wstep(Weapons.LASER)
	var half := HALF_WIDTH * (1.15 if lstep >= 1 else 1.0)
	var reach := laser_range_for(lstep)
	for node in get_tree().get_nodes_in_group("cars"):
		var other := node as Car
		if other == self or not other.alive or other.is_ghost():
			continue
		# Кузов — ОТРЕЗОК, а не точка (как у снаряда): машина 3.2 м длиной,
		# и по одному центру луч, прошивший нос или корму, не считался
		# попаданием. Три пробы с узким коридором честнее одной с широким.
		var center := other.past_position(aim_lag(_laser_lag, other))
		var body_f := other.true_forward()
		var hit := false
		for k: float in [0.0, 1.1, -1.1]:
			var to := center + body_f * k - global_position
			to.y = 0.0
			var along := to.dot(fwd)
			if along < 0.0 or along > reach:
				continue
			if (to - fwd * along).length() <= half:
				hit = true
				break
		if hit and other.is_shielded():
			# Щит (08.09): луч упирается в сферу — вспышка, машина цела.
			other.shield_block_fx()
			continue
		if hit:
			other.notify_hit_by(self, Weapons.LASER)
			# Разряд на жертве — луч «прошивает» её электричеством.
			FxKit.lightning_burst(get_parent(),
					other.global_position + Vector3.UP * 0.7,
					Color(1.0, 0.5, 0.4), 6, 1.2)
			other.destroy()


## Авиаудар: цель — ЛИДЕР гонки (спрашиваем у менеджера Main; без него —
## тесты/стенды — бьём по себе).
func _use_airstrike() -> void:
	var target: Car = self
	if race != null and race.has_method("leader_car"):
		target = race.leader_car()
	var strike := Airstrike.new()
	strike.track = track
	strike.target = target
	strike.attacker = self
	# Ступени авиаудара (спецификация игрока 09.09): без ступеней — две
	# ракеты; I — ЧЕТЫРЕ (и воронки шире); II — пять с упреждением по
	# едущим впереди; III — шесть с упреждением.
	var astep := wstep(Weapons.AIRSTRIKE)
	strike.hit_mult = 1.15 if astep >= 1 else 1.0
	strike.rockets = 3 + astep if astep >= 1 else 2
	strike.lead = astep >= 2
	get_parent().add_child(strike)
	# Клиентам — точки падения (протокол 18): копия у них больше не гадает.
	if race != null and race.has_method("net_broadcast_airstrike"):
		race.net_broadcast_airstrike(self, PackedVector3Array(strike._spots))


## Уничтожение (ракета/лазер/авиаудар): вспышка, машина исчезает, через
## respawn_delay появляется ТАМ ЖЕ, где её уничтожили, с нулевой скоростью
## и на ghost_time становится «призраком» — мигает, не взаимодействует с
## другими машинами, но может ехать и набирать скорость. Потом всё как
## раньше.
## 03.09: появление было МГНОВЕННЫМ и на 6 м впереди места взрыва («машинки
## появляются немного впереди») — обе половины лечатся здесь: место берём
## с нулевым выносом, а между взрывом и появлением держим паузу.
func destroy() -> void:
	if not alive or is_ghost():
		return
	# Под щитом машина не гибнет (08.09): узлы оружия сами обходят
	# защищённых, это страховка на путь через сеть (эффект владельцу
	# долетает позже, чем у него самого включился щит).
	if is_shielded():
		shield_block_fx()
		return
	var _wd0 := Time.get_ticks_msec()
	_forward_fx(NetFx.DESTROY)
	_haptic(400, 1.0)
	# И ВСЕМ ОСТАЛЬНЫМ — чтобы взрыв увидел не только владелец машины.
	# Раньше третьи игроки не видели ни вспышки, ни мигания: у них машина
	# просто «переставлялась» снимками и как будто ехала дальше.
	if Net.is_server() and race != null \
			and race.has_method("net_broadcast_destroy"):
		race.net_broadcast_destroy(self)
	_boom_fx(global_position)
	# Куда машина вернётся через паузу. Отметка СВОЯ (по непрерывности):
	# уничтоженную у ограждения машину глобальный поиск мог вернуть на
	# чужой виток кольца. Вынос вперёд НУЛЕВОЙ — появление ровно там, где
	# уничтожили.
	if track:
		# С сохранением бокового смещения (07.09): появление на оси полотна
		# уводило машину до 7-8 м вбок от места взрыва — см. TrackBuilder.
		_respawn_xf = track.respawn_transform_keep_side(track_offset,
				global_position)
	else:
		# Футбол: трассы нет, поднимаем машину на колёса на месте взрыва.
		var fwd := -global_transform.basis.z
		fwd.y = 0.0
		var basis := Basis.IDENTITY if fwd.length_squared() < 1e-6 \
				else Basis.looking_at(fwd.normalized())
		_respawn_xf = Transform3D(basis, global_position + Vector3.UP * 0.3)
	linear_velocity = Vector3.ZERO
	angular_velocity = Vector3.ZERO
	_death_xf = global_transform   # где стоять на паузе (см. _physics_process)
	reset_speed_memory()
	_freeze_time = 0.0
	_slip_time = 0.0
	_oil_slow_time = 0.0
	_boost_time = 0.0
	_scramble_time = 0.0
	_shield_time = 0.0
	# Свой лазер гаснет: машина уходит с трассы до появления, и добивать
	# соперников «хвостом» луча было бы нечестно.
	_laser_left = 0.0
	_begin_respawn_wait()
	var _wd := Time.get_ticks_msec() - _wd0
	if _wd > 100:
		print("[slow] destroy() занял %d мс" % _wd)


## Пауза между взрывом и появлением: машины не видно, физика выключена,
## столкновений нет вовсе (слой и маска сняты) — она не мешает другим и не
## считается ни мишенью, ни препятствием (is_ghost на паузе тоже true).
## Марионетку по сети ведут снимки: ей только прячем картинку, тело не
## трогаем (оно и так заморожено), а поставит её владелец у себя.
func _begin_respawn_wait() -> void:
	_respawn_wait = maxf(respawn_delay, 0.01)
	visible = false
	if net_role == NetRole.PUPPET:
		return
	_respawn_own = true
	freeze = true
	collision_layer = 0
	collision_mask = 0


## Пауза кончилась — машина появляется на сохранённом месте и начинает
## мигать «призраком» (неуязвимость отсчитывается ОТ ПОЯВЛЕНИЯ, а не от
## взрыва: иначе полсекунды её съедали бы).
func _finish_respawn_wait() -> void:
	_respawn_wait = 0.0
	_predicted_dead = false
	visible = true
	if not _respawn_own:
		return
	_respawn_own = false
	freeze = false
	global_transform = _respawn_xf
	linear_velocity = Vector3.ZERO
	angular_velocity = Vector3.ZERO
	reset_speed_memory()
	if track:
		reset_track_offset()
	# Появление — это телепорт: пару положений для интерполяции гасим,
	# иначе модель протащило бы через полтрассы (см. net_visual_reset).
	net_visual_reset()
	_start_ghost()


## Взрыв машины — одной строкой (зовут destroy и сетевая копия события).
func _boom_fx(at: Vector3) -> void:
	FlashFx.spawn(get_parent(), at, 2.4, Color(1.0, 0.45, 0.1))
	FxKit.ring(get_parent(), at, 3.4, Color(1.0, 0.55, 0.15))
	FxKit.smoke_burst(get_parent(), at + Vector3.UP * 0.4, 12, 1.2)
	SparksFx.spawn(get_parent(), at + Vector3.UP * 0.5, 10.0)
	FxKit.fire_burst(get_parent(), at + Vector3.UP * 0.3)
	FxKit.scorch(get_parent(), at)


## Начало «призрака»: мигание с нуля и никаких контактов с машинами
## (слой 4 убран с обеих сторон); дорога (1) и стены (2) остаются.
## Сам призрак живёт на слое 8: машины (маска 0b111) его не видят, а зоны
## БОНУСОВ — бокс с оружием и плита ускорения (маска 0b1100) — видят
## (03.09: с нулевым слоем призрак 2 с после взрыва проезжал сквозь
## боксы и плиты, «проезжаешь сквозь бонус, не собирая»). Мины, масло и
## снаряды ловят только слой 4 — призрак для них по-прежнему неуязвим.
func _start_ghost() -> void:
	_ghost_time = ghost_time
	_ghost_age = 0.0
	collision_layer = 0b1000
	collision_mask = 0b011


## Страховка от продавливания СКВОЗЬ ограждение (жалоба 31.08: «много
## машин может продавить тебя сквозь ограждения»): в куче из 6-8 машин
## суммарная депенетрация за кадр проносит центр кузова за грань тонкой
## (0.5 м) стены, и дальше решатель выдавливает машину уже НАРУЖУ.
## Пока машина ниже верха стены, центр жёстко удерживается не дальше
## внутренней грани, скорость наружу гасится — обычная депенетрация
## выталкивает корпус обратно на полотно. Выше кромки (прыжок, подброс
## взрывом) не трогаем: перелёт через стену ловит автовозврат Main.
func _clamp_inside_walls() -> void:
	if track == null or not track.has_walls or not alive:
		return
	var length: float = track._curve.get_baked_length()
	if length <= 0.0:
		return
	var limit: float = track.half_width_at_offset(track_offset) \
			- TrackBuilder.WALL_THICKNESS * 0.5
	var here: Vector3 = track._curve.sample_baked(fposmod(track_offset, length))
	if global_position.y > here.y + TrackBuilder.WALL_HEIGHT:
		return
	var lat := global_position - here
	lat.y = 0.0
	var d := lat.length()
	if d <= limit or d < 0.01:
		return
	# Далеко за стеной — это НЕ продавливание этого кадра (перелетел и
	# приземлился снаружи): тянуть сквозь стену не надо, вернёт
	# автовозврат «Вне трассы». Продавливание кламп режет каждый кадр,
	# глубже метра за грань оно зайти не успевает (стена для машин теперь
	# аналитическая, и «войны» с солвером, маскировавшей широкий допуск,
	# больше нет — машина, ПОСТАВЛЕННАЯ за стеной в паре метров, должна
	# достаться автовозврату, а не втягиваться сквозь стену).
	if d > limit + 1.2:
		return
	var out := lat / d
	global_position = Vector3(here.x, global_position.y, here.z) + out * limit
	var v_out := linear_velocity.dot(out)
	if v_out > 0.0:
		linear_velocity -= out * v_out


## Конец «призрака»: контакты и видимость возвращаются.
func _end_ghost() -> void:
	_ghost_time = 0.0
	_ghost_age = 0.0
	collision_layer = 0b100
	collision_mask = 0b111
	visible = true


## КЛИЕНТ: соперника уничтожили (Main._rx_destroy_fx). Физику и переезд к
## месту появления привезут снимки — здесь только то, что игрок должен
## УВИДЕТЬ: взрыв там, где машина видна ЕМУ (картинка марионетки отстаёт
## на буфер, и взрыв по «серверному сейчас» вспыхнул бы в стороне), и
## мигание неуязвимости.
func net_show_destroy() -> void:
	# Взрыв уже предсказан у стрелявшего (net_predict_destroy) — только
	# «призрак», иначе жертва рванула бы дважды.
	if _predicted_dead:
		_predicted_dead = false
		net_set_ghost(true)
		return
	_boom_fx(visual_origin())
	# Пауза появления — и на чужих экранах: без неё соперник полсекунды
	# стоял бы на месте взрыва, а потом прыгал (снимки-то идут всегда).
	_begin_respawn_wait()
	net_set_ghost(true)


## КЛИЕНТ, предсказание (04.09): моя машина выстрелила лазером, и эта
## марионетка стоит в коридоре луча НА МОЁМ ЭКРАНЕ — показать её взрыв
## сразу, не дожидаясь, пока сервер посчитает попадание (он это делает с
## отмоткой к моей картине — см. _use_laser, поэтому совпадение почти
## всегда) и пришлёт _rx_destroy_fx через пинг + буфер марионетки. Раньше
## жертва «проезжала через луч и взрывалась чуть позже». Если сервер не
## подтвердит, машина сама появится по концу паузы (снимки идут всегда).
func net_predict_destroy() -> void:
	if net_role != NetRole.PUPPET or not alive or is_ghost() \
			or _respawn_wait > 0.0:
		return
	_predicted_dead = true
	FxKit.lightning_burst(get_parent(), visual_origin() + Vector3.UP * 0.7,
			Color(1.0, 0.5, 0.4), 6, 1.2)
	_boom_fx(visual_origin())
	_begin_respawn_wait()


## Признак «призрака» из снимка (Main._rx_state): пока сервер его шлёт,
## таймер подливается, а кончился флаг — призрак сразу снимается.
## Через эту дверь, а не прямой записью в _ghost_time: начало призрака
## обнуляет фазу мигания и снимает контакты, конец — возвращает их.
func net_set_ghost(active: bool) -> void:
	if active:
		if _ghost_time <= 0.0:
			_start_ghost()
		_ghost_time = maxf(_ghost_time, 0.3)
	elif _ghost_time > 0.0:
		_end_ghost()


## Значок эффекта над машиной: что показывать и как он живёт.
## Два источника: РАЗОВЫЕ эффекты (магнит — его applier зовёт
## show_effect_icon) и ДЛЯЩИЕСЯ (ускорение — читаем прямо _boost_time,
## а не заводим свой таймер: destroy() обнуляет буст, и отдельный таймер
## оставил бы значок висеть над машиной, которую уже отбросило).
## Магнит важнее буста: «по тебе только что применили» — новость.
func _tick_status_icon(delta: float) -> void:
	if _status_icon == null:
		return
	var kind := status_icon_kind()
	# Разовый эффект приоритетнее буста (см. status_icon_kind) — остаток
	# времени берём той же веткой.
	var left := _status_time
	if left <= 0.0:
		left = _shield_time if kind == Weapons.SHIELD else _boost_time
	if kind < 0:
		_status_icon.visible = false
		_status_shown = -2
		return
	if kind != _status_shown:
		_status_shown = kind
		_status_age = 0.0
		var tex := Weapons.icon(kind)
		_status_icon.texture = tex
		if tex != null:
			_status_icon.pixel_size = STATUS_ICON_SIZE / float(tex.get_width())
	_status_age += delta
	_status_icon.visible = true
	# Где висит стрелка-указатель (Main, высота 2.4 + конус 0.6), значок
	# поднимаем над ней. Смотрим на ФАКТ маркера, а не на is_player: по
	# сети маркеры есть у обоих живых игроков, а is_player там только у
	# своей машины.
	var height := STATUS_ICON_PLAYER_Y if has_marker else STATUS_ICON_Y
	# От ВИДИМОГО положения машины, а не от тела: тело идёт ступеньками
	# 60 Гц, и значок отрывался бы от машины на каждом кадре рендера.
	_status_icon.global_position = visual_origin() \
			+ Vector3.UP * (height + 0.09 * sin(_status_age * 4.5))
	# «Выпрыгивание» при появлении и затухание в последние 0.3 с.
	var pop: float = clampf(_status_age / 0.16, 0.0, 1.0)
	_status_icon.scale = Vector3.ONE * (1.0 + 0.6 * (1.0 - pop))
	_status_icon.modulate.a = clampf(left / 0.3, 0.0, 1.0)


## Какой значок эффекта действует на машину сейчас (-1 — никакой). БЕЗ
## побочных эффектов: этим же числом СЕРВЕР заполняет снимок
## (Main._pack_state) — у него Sprite3D-значка нет вовсе, и прежняя
## упаковка по _status_shown (обновляется только при живом спрайте)
## означала «по сети значков не видно никому».
func status_icon_kind() -> int:
	if not alive:
		return -1
	if _status_time > 0.0:
		return _status_kind
	# Щит важнее буста: он же и пакуется в снимок значком (сфера
	# марионетки берёт уровень и остаток отдельным байтом, net_set_shield).
	if _shield_time > 0.0:
		return Weapons.SHIELD
	if _boost_time > 0.0 and not _boost_from_pad:
		return Weapons.BOOST
	return -1


## Показать над машиной значок РАЗОВОГО эффекта (магнит). Длящиеся
## эффекты значок берёт сам, см. _tick_status_icon.
func show_effect_icon(kind: int, duration: float) -> void:
	if not alive:
		return
	_status_kind = kind
	_status_time = maxf(_status_time, duration)


## Ускорение (бонус BOOST). Вынесено из use_weapon ради сети: на сервере
## машина живого игрока — марионетка, тягу считает клиент-владелец, и без
## пересылки буст не действовал бы вовсе.
## from_pad: буст с плиты-ускорителя — плиты срабатывают каждые несколько
## секунд, поэтому без таблички над машиной и с узким языком огня
## (полная помпа со значком — только у турбины-бонуса).
func apply_boost(from_pad := false) -> void:
	if not alive:
		return
	_forward_fx(NetFx.BOOST, [from_pad])
	_boost_from_pad = from_pad
	_haptic(50 if from_pad else 90, 0.5 if from_pad else 0.65)
	# Ступени ускорения (08.09): I — дольше на 15 %, II и III — в полтора
	# раза дольше (III вдобавок сильнее — см. fx_mult в _drive). Плита-
	# ускоритель — без ступеней: это трасса, а не оружие игрока.
	var bstep := 0 if from_pad else wstep(Weapons.BOOST)
	_boost_time = boost_duration * (1.5 if bstep >= 2 else (1.15 if bstep == 1 else 1.0))
	# Турбина III: вспышка волны перед носом (и при повторном бусте поверх
	# идущего — фронт в _tick_effects её бы не увидел).
	if bstep >= 3:
		_start_shock()


## Разовый срез скорости (магнит осаживает впередиедущих). По сети машина
## живого игрока клиент-авторитетна — эффект пересылается владельцу
## (NetFx.SLOW), иначе он его не почувствует. Память скорости
## (_recent_hspeed) срезается вслед — иначе защита приземления или ведение
## у стены вернули бы срезанное обратно.
func apply_speed_cut(factor: float) -> void:
	if not alive or is_shielded():
		return
	_forward_fx(NetFx.SLOW, [factor])
	_haptic(120, 0.7)
	linear_velocity.x *= factor
	linear_velocity.z *= factor
	_recent_hspeed *= factor


## Заморозка: машина «синеет» и едет медленнее. Дебаф ЗАРАЗЕН — при
## контакте машин передаётся остаток времени (см. _bounce_off_cars).
func apply_freeze(duration: float) -> void:
	if not alive or is_shielded():
		return
	_forward_fx(NetFx.FREEZE, [duration])
	_haptic(150, 0.6)
	_freeze_time = maxf(_freeze_time, duration)
	FxKit.snow_burst(get_parent(), global_position + Vector3.UP * 0.6)


## Глушилка (звуковая волна): на duration секунд лево и право меняются
## местами — руль инвертируется в _drive. Машина едет как ехала, но каждый
## поворот выходит в другую сторону.
## По сети машина живого игрока клиент-авторитетна: рулит её ВЛАДЕЛЕЦ, и
## без пересылки (NetFx.SCRAMBLE) эффекта он бы не почувствовал вовсе.
func apply_scramble(duration: float) -> void:
	if not alive or is_shielded():
		return
	_forward_fx(NetFx.SCRAMBLE, [duration])
	_haptic(140, 0.6)
	_scramble_time = maxf(_scramble_time, duration)
	show_effect_icon(Weapons.SCRAMBLE, duration)
	FxKit.ring(get_parent(), global_position, 3.0, Color(0.4, 0.95, 1.0))


## Сколько глушилки осталось (стенды и HUD).
func scramble_left() -> float:
	return _scramble_time


## Масло НИЖЕ II ступени (магазин, 08.09; спецификация игрока 04.09: «масло
## I — только замедляет»): скорость сразу режется до 60 % и на OIL_SLOW_TIME
## тяга и потолок скорости придушены (fx_mult в _drive), без закрутки и
## потери сцепления. По сети — владельцу (NetFx.OIL_SLOW), как занос.
func apply_oil_slow() -> void:
	const OIL_SLOW_TIME := 1.8
	if not alive or _oil_slow_time > 0.0 or is_shielded():
		return
	_forward_fx(NetFx.OIL_SLOW)
	_haptic(100, 0.5)
	_oil_slow_time = OIL_SLOW_TIME
	linear_velocity.x *= 0.6
	linear_velocity.z *= 0.6
	_recent_hspeed *= 0.6
	show_effect_icon(Weapons.OIL, OIL_SLOW_TIME)


func oil_slow_left() -> float:
	return _oil_slow_time


# ════════════════════ ЩИТ (бонус Weapons.SHIELD, 08.09) ════════════════════
## Включить щит. Уровень — по ступени щита у хозяина (0 и I — 1: только
## защита; II — 2: коснувшийся теряет скорость; III — 3: коснувшийся
## уничтожен), длительность Weapons.SHIELD_TIME (I ступень — на 15 %
## дольше). По сети применяет сервер на марионетке и пересылает владельцу
## (NetFx.SHIELD с готовыми уровнем и длительностью) — как буст: своя
## машина клиент-авторитетна, и без пересылки владелец щита не увидел бы.
func apply_shield(level := -1, duration := -1.0) -> void:
	if not alive:
		return
	if level < 0:
		var step := wstep(Weapons.SHIELD)
		level = maxi(1, step)
		duration = Weapons.SHIELD_TIME * (1.15 if step >= 1 else 1.0)
	level = clampi(level, 1, 3)
	duration = clampf(duration, 0.0, 10.0)
	_forward_fx(NetFx.SHIELD, [level, duration])
	_shield_level = level
	_shield_time = maxf(_shield_time, duration)
	_shield_age = 0.0
	if _shield_mesh:
		_shield_mesh.visible = true
		_tick_shield_look()


## Машина сейчас под щитом: чужое оружие и бонусы на неё не действуют.
func is_shielded() -> bool:
	return alive and _shield_time > 0.0


## Уровень действующего щита (0 — щита нет).
func shield_level() -> int:
	return _shield_level if is_shielded() else 0


func shield_left() -> float:
	return _shield_time


## Дымят ли колёса — для снимка (сервер, протокол 22). До этого чужие
## машины по сети не дымили вовсе (жалоба 09.09): на клиенте все соперники
## — марионетки, а дым считает только локальная физика. Бот на сервере —
## как посчитала его физика; марионетка живого игрока физики не имеет —
## судим по присланной скорости: сильный боковой снос на ходу (те же
## пороги, что в _physics_process) или песок за полотном, не в полёте.
## ВАЖНО: не по эмиттерам — на выделенном сервере (VDS, «--server») их
## нет вовсе, и первая версия (09.09 утро) возвращала false для всех:
## «дыма у соперников по-прежнему нет». Стенд в одном процессе этого не
## ловил — там эмиттеры были.
func smoke_bit() -> bool:
	if not alive:
		return false
	if net_role != NetRole.PUPPET:
		return _smoking
	if not _snap_seen or absf(_snap_vel.y) > 2.0:
		return false
	var hv := Vector3(_snap_vel.x, 0.0, _snap_vel.z)
	var right := Basis(_snap_rot).x
	right.y = 0.0
	if right.length_squared() < 0.01:
		return false
	var side := absf(hv.dot(right.normalized()))
	if side > 5.0 and hv.length() > 8.0:
		return true
	if track != null and track.kind == TrackBuilder.KIND_SAND \
			and hv.length() > 3.0 \
			and track.distance_from_axis_at(_snap_pos, track_offset) \
				> track.half_width_at_offset(track_offset):
		return true
	return false


## Дым ПРИЕХАЛ В СНИМКЕ (Main._rx_state) — марионетке на клиенте. Её
## _physics_process до расчёта дыма не доходит, эмиттеры ставим отсюда.
func net_set_smoke(on: bool) -> void:
	_smoking = on and alive
	for p in _smoke:
		p.emitting = _smoking


## Где резина чертит: полотно классической трассы (на песке следа нет, на
## траве за трассой — тоже). Без трассы (футбол, стенды) — везде.
func _skid_surface_ok(at: Vector3) -> bool:
	return track == null or (track.kind != TrackBuilder.KIND_SAND
			and track.distance_from_axis_at(at, track_offset)
				< TrackBuilder.TRACK_HALF_WIDTH + 0.3)


## Бит СЛЕДА ШИН для снимка (протокол 22, бит 8 второго байта; жалоба
## 09.09 «след от шин других машин нужно тоже отображать»). Как smoke_bit:
## бот — по своей физике (_skid_active), марионетка живого игрока на
## сервере — по присланной скорости теми же порогами, что у своей машины
## (снос > 6.5 м/с на ходу > 11 м/с, либо занос от масла на ходу > 6).
func skid_bit() -> bool:
	if not alive:
		return false
	if net_role != NetRole.PUPPET:
		return _skid_active
	if not _snap_seen or absf(_snap_vel.y) > 2.0:
		return false
	var hv := Vector3(_snap_vel.x, 0.0, _snap_vel.z)
	var right := Basis(_snap_rot).x
	right.y = 0.0
	if right.length_squared() < 0.01:
		return false
	var side := absf(hv.dot(right.normalized()))
	if not ((side > 6.5 and hv.length() > 11.0)
			or (_slip_time > 0.0 and hv.length() > 6.0)):
		return false
	return _skid_surface_ok(_snap_pos)


## След шин ПРИЕХАЛ В СНИМКЕ — марионетке на клиенте. Ленты тянет
## _animate_wheels по этому признаку, как у своей машины.
func net_set_skid(on: bool) -> void:
	_skid_active = on and alive


## Искры о стену у МАРИОНЕТКИ (клиент, жалоба 09.09 «искр от соперников
## нет»): её _wall_slide не идёт, трение о борт судим по положению тем же
## аналитическим правилом, что у своей машины (кузов дотянулся до грани
## ограждения, ниже кромки, на ходу). Косметика локальная — в снимке
## ничего нового не едет.
func _puppet_wall_sparks(delta: float) -> void:
	_wall_spark_time -= delta
	if _wall_spark_time > 0.0 or not alive or not _snap_seen:
		return
	if track == null or not track.has_walls:
		return
	var h := Vector3(_snap_vel.x, 0.0, _snap_vel.z)
	var hspeed := h.length()
	if hspeed < 3.0:
		return
	var curve: Curve3D = track._curve
	var off := track_offset
	var axis_pos := curve.sample_baked(off)
	if global_position.y - 0.3 > axis_pos.y + TrackBuilder.WALL_HEIGHT:
		return
	var n := global_position - axis_pos
	n.y = 0.0
	var dist := n.length()
	if dist < 0.01:
		return
	n /= dist
	var reach := 0.0
	var fwd := -global_transform.basis.z
	fwd.y = 0.0
	if fwd.length_squared() > 1e-6:
		reach += 1.5 * absf(fwd.normalized().dot(n))
	var right_h := global_transform.basis.x
	right_h.y = 0.0
	if right_h.length_squared() > 1e-6:
		reach += 0.85 * absf(right_h.normalized().dot(n))
	var wall_face := track.half_width_at_offset(off) \
			- TrackBuilder.WALL_THICKNESS * 0.5
	# Допуск шире, чем у хозяина (−0.05): положение приезжает с шагом
	# буфера, кузов у грани «дышит» на десятки сантиметров.
	if dist + reach < wall_face - 0.2 or dist > wall_face + 0.3:
		return
	_wall_spark_time = WALL_SPARK_PERIOD
	var at := axis_pos + n * wall_face
	at.y = global_position.y + 0.25
	SparksFx.spawn(get_parent(), at, hspeed * 0.35,
			(-n + Vector3.UP * 0.7).normalized())


## Байт снимка (протокол 21): уровень в старших двух битах, остаток в
## десятых секунды (с округлением вверх — щит на последних сотых не должен
## «мигать» отсутствием) в младших шести (потолок 6.3 с при щите ≤ 5.75).
func shield_byte() -> int:
	if _shield_time <= 0.0:
		return 0
	var tenths := clampi(ceili(_shield_time * 10.0), 1, 63)
	return (clampi(_shield_level, 1, 3) << 6) | tenths


## Щит ПРИЕХАЛ В СНИМКЕ (Main._rx_state) — марионетке. Как net_set_freeze:
## автор состояния один (сервер), его значение — замена, не максимум.
func net_set_shield(b: int) -> void:
	var was := _shield_time
	_shield_level = clampi(b >> 6, 1, 3)
	_shield_time = float(b & 63) * 0.1
	if _shield_time > 0.0 and was <= 0.0:
		_shield_age = 0.0
	if _shield_mesh:
		_shield_mesh.visible = alive and _shield_time > 0.0


## Оружие упёрлось в щит: вспышка на сфере, чтобы было видно, что блок
## сработал (машина цела). Зовут узлы оружия вместо попадания.
func shield_block_fx() -> void:
	var c: Color = SHIELD_COLORS[clampi(_shield_level, 0, 3)]
	FlashFx.spawn(get_parent(), global_position + Vector3.UP * 0.8, 1.3, c)
	FxKit.ring(get_parent(), global_position, 2.6, c)


## Соперник коснулся МОЕГО щита II/III. Возвращает true, если он
## уничтожен (рикошет с призраком дальше не считать). Оба под щитом —
## ничего: щиты друг друга не пробивают.
func _shield_touch(other: Car) -> bool:
	var lvl := shield_level()
	if lvl < 2 or other == null or other == self or not other.alive:
		return false
	# Неуязвимых (призрак после появления, чужой щит) сфера не трогает —
	# но ПОКАЗЫВАЕТ блок вспышкой, не чаще раза в 0.4 с на соперника: без
	# неё игрок читал это как «сфера не всегда действует» (09.09).
	if other.is_ghost() or other.is_shielded():
		var now := Time.get_ticks_msec()
		var id := other.get_instance_id()
		if now - int(_shield_fx_mute.get(id, -100000)) > 400:
			_shield_fx_mute[id] = now
			if other.is_shielded():
				other.shield_block_fx()
			else:
				shield_block_fx()
		return false
	if lvl >= 3:
		other.notify_hit_by(self, Weapons.SHIELD)
		FxKit.lightning_burst(get_parent(),
				other.global_position + Vector3.UP * 0.7,
				Color(1.0, 0.35, 0.3), 6, 1.2)
		other.destroy()
		return true
	other.apply_shield_slow()
	return false


## Полуоси сферы щита В ПЛАНЕ: SphereMesh r 2.3 × scale (0.95 вбок,
## 1.15 по курсу) — см. _build_shield. Касание меряется ПО ЭТОМУ ЭЛЛИПСУ,
## расширенному на полкузова соперника (SHIELD_BODY_R): первый вариант
## 09.09 (зазор осей < 2.4) вбок требовал въехать в сферу на 0.6 м
## (сфера выступает за кузов на 1.3 м + полкузова 0.85 = 3.0), а
## навстречу срабатывал раньше касания — «сферы не всегда действуют».
const SHIELD_RX := 2.19
const SHIELD_RZ := 2.65
const SHIELD_BODY_R := 0.85

## Кузов соперника (отрезок ±0.9 м по его курсу, 5 проб) задел сферу:
## проба в моих осях внутри эллипса SHIELD_RX/RZ + полкузова. at — где
## считать центр соперника (по умолчанию — где он сейчас; держатель-
## марионетка на сервере подставляет отмотанное место, см. _shield_sweep).
func _touches_shield(other: Car, at := Vector3.INF, me := Vector3.INF) -> bool:
	var f := true_forward()
	var r := Vector3(-f.z, 0.0, f.x)
	var of := other.true_forward() * 0.9
	var rx := SHIELD_RX + SHIELD_BODY_R
	var rz := SHIELD_RZ + SHIELD_BODY_R
	var center := other.global_position if at == Vector3.INF else at
	var mine := global_position if me == Vector3.INF else me
	for i in 5:
		var p := center + of * (i * 0.5 - 1.0) - mine
		p.y = 0.0
		var x := p.dot(r) / rx
		var z := p.dot(f) / rz
		if x * x + z * z <= 1.0:
			return true
	return false


## Держатель щита II/III ищет коснувшихся сферы — единственный путь
## удара щитом, для бота, своей машины оффлайн и марионетки живого игрока
## на сервере (её _bounce_off_cars не идёт). Раз за тик из _tick_effects.
func _shield_sweep() -> void:
	if is_ghost():
		return
	# Держатель — марионетка ЖИВОГО ИГРОКА на сервере (22.09, «красная
	# сфера не уничтожила машину, которая долго была в контакте»): касание
	# судим по ЕГО КАРТИНЕ, как выстрел (net_shot_lag). На сервере марионетка
	# отстаёт от настоящего места игрока на путь до сервера (net_wire_lag),
	# а соперники на его экране — на буфер + путь от сервера
	# (net_client_lag): бот, прижатый к бамперу НА ЭКРАНЕ, здесь едет на
	# (буфер + пинг) × скорость впереди марионетки — вне сферы, сколько ни
	# толкай. И наоборот: бот в 6 м позади на экране здесь налезал на
	# марионетку, и сфера «убивала на расстоянии». Соперника отматываем на
	# это отставание по серверной истории (past_position); у марионетки
	# другого игрока вычитаем её собственное отставание — она на сервере
	# тоже позади своего владельца.
	var lag := net_shot_lag()
	for node in get_tree().get_nodes_in_group("cars"):
		var other := node as Car
		if other == null or other == self:
			continue
		var at := other.global_position
		var me := global_position
		if lag > 0.0:
			at = other.past_position(maxf(0.0,
					lag + net_wire_lag - other.net_wire_lag))
		elif Net.is_server() and other.net_role == NetRole.PUPPET:
			# Зеркало (22.09): держатель — БОТ, коснувшийся — марионетка
			# живого игрока. На его экране бот отстаёт на буфер + путь от
			# сервера (net_client_lag) плюс его же путь до сервера
			# (net_wire_lag): бот, к которому он на экране не прикоснулся,
			# здесь налезал на марионетку — «сфера бота убила без касания»,
			# и наоборот. Себя отматываем по своей истории на его отставание.
			var view := (other.net_client_lag if other.net_client_lag > 0.0
					else 0.12) + other.net_wire_lag
			me = past_position(view)
		if absf(at.y - me.y) > 1.3:
			continue
		if _touches_shield(other, at, me):
			_shield_touch(other)


## Коснулся жёлтого щита (II): скорость сразу режется вдвое и на
## SHIELD_SLOW_TIME тяга и потолок придушены — тем же путём, что масло
## ниже II ступени (_oil_slow_time / fx_mult в _drive). Повторное касание
## во время замедления ничего не продлевает. По сети — владельцу
## (NetFx.SHIELD_SLOW).
func apply_shield_slow() -> void:
	const SHIELD_SLOW_TIME := 1.8
	if not alive or _oil_slow_time > 0.0 or is_shielded():
		return
	_forward_fx(NetFx.SHIELD_SLOW)
	_haptic(100, 0.6)
	_oil_slow_time = SHIELD_SLOW_TIME
	linear_velocity.x *= 0.5
	linear_velocity.z *= 0.5
	_recent_hspeed *= 0.5
	show_effect_icon(Weapons.SHIELD, SHIELD_SLOW_TIME)
	FxKit.ring(get_parent(), global_position, 2.4, Color(1.0, 0.82, 0.2))


## Сколько заморозки осталось. Наружу — для сети: этим числом сервер
## пакует снимок, а владелец докладывает своё состояние (протокол 12).
func freeze_left() -> float:
	return _freeze_time


## Заморозка ПРИЕХАЛА ПО СЕТИ (снимок сервера — Main._rx_state, состояние
## владельца — Main._rx_pstate). Локальный таймер тут не «максимум», а
## ЗАМЕНА: автор состояния один, и его отпустило — значит отпустило.
## Своя машина сюда не попадает (клиент-авторитетна, ей шлют NetFx.FREEZE).
func net_set_freeze(left: float) -> void:
	var was := _freeze_time
	_freeze_time = maxf(0.0, left)
	if _freeze_time > 0.0 and was <= 0.0:
		FxKit.snow_burst(get_parent(), global_position + Vector3.UP * 0.6)


## Масляное пятно: занос — закрутка + почти нулевое сцепление (slip_grip)
## + буксующие колёса (slip_thrust) на slip_duration. Окно
## _bump_spin_time не даёт рулю мгновенно съесть закрутку, окно
## _ext_push_time — капу боковых пинков её срезать. Повторный наезд на
## пятно во время заноса ничего не продлевает — занос и так тяжёлый.
## Сторона закрутки — В СТОРОНУ ограждения (просьба 02.09: «масло должно
## сильнее разворачивать машину в ограждение, эффект не заметен»), на
## свободном полотне — случайная. Раньше крутило носом ОТ стены, а
## _clamp_heading и ведение у стены съедали остаток закрутки — выходил
## еле заметный вильон. Теперь на время заноса лимит поперечного угла и
## гашение рысканья у стены ОТПУЩЕНЫ (см. _clamp_heading, _wall_slide):
## машину честно разворачивает и утыкает в отбойник.
func apply_oil_slip() -> void:
	if not alive or _slip_time > 0.0 or is_shielded():
		return
	_forward_fx(NetFx.OIL)
	_haptic(180, 0.7)
	_slip_time = slip_duration
	_bump_spin_time = slip_duration
	_ext_push_time = slip_duration
	# _spin_away_from_wall отдаёт сторону ОТ стены — берём противоположную.
	var side := -_spin_away_from_wall()
	if side == 0.0:
		side = 1.0 if randf() < 0.5 else -1.0
	var spin := randf_range(4.6, 6.0) * side
	angular_velocity.y = clampf(angular_velocity.y + spin, -6.5, 6.5)


## Разрешённая сторона закрутки у ограждения: 0.0 — стена далеко, крути
## куда угодно; иначе знак рысканья, который уводит нос ОТ стены.
## Стена «близко» — если кузов со своим вылетом в её сторону уже в
## SPIN_WALL_MARGIN от грани отбойника (полотно переменной ширины, грань
## берём в ТЕКУЩЕЙ точке трассы — как в _wall_slide).
func _spin_away_from_wall() -> float:
	const SPIN_WALL_MARGIN := 3.0
	if track == null or not track.has_walls:
		return 0.0
	var curve: Curve3D = track._curve
	var off := track_offset
	var axis_pos := curve.sample_baked(off)
	# Наружу — от оси трассы к ближнему борту (работает для обоих).
	var n := global_position - axis_pos
	n.y = 0.0
	var dist := n.length()
	if dist < 0.01:
		return 0.0
	n /= dist
	var fwd := -global_transform.basis.z
	fwd.y = 0.0
	if fwd.length_squared() < 1e-6:
		return 0.0
	fwd = fwd.normalized()
	var wall_face: float = track.half_width_at_offset(off) 			- TrackBuilder.WALL_THICKNESS * 0.5
	if dist + SPIN_WALL_MARGIN < wall_face:
		return 0.0
	# Знак рысканья «в стену» — тот же, что у _wall_slide (into_sign);
	# разрешённая сторона противоположна.
	return -signf(fwd.signed_angle_to(n, Vector3.UP))


## Разовый толчок от взрыва мины/магнита: горизонтальный импульс, подброс
## и закрутка. На окно толчка снимаются ВСЕ страховки, которые иначе
## съели бы удар за пару кадров:
##  - кап боковых пинков (_ext_push_time) — толчок честный, не «фантом»;
##  - клапан отскока от земли (_jump_time) — иначе на ровном полотне
##    вертикальная скорость режется до 0.6 м/с и подброса не видно;
##  - жёсткий lerp рысканья (_bump_spin_time) — иначе руль гасит
##    закрутку в тот же кадр, и разворота от взрыва не будет.
func push_from_blast(dir: Vector3, power: float, spin := 0.0,
		lift := 0.35) -> void:
	if not alive or is_shielded():
		return
	_forward_fx(NetFx.BLAST, [dir, power, spin, lift])
	_haptic(220, 1.0)
	_ext_push_time = maxf(_ext_push_time, 0.7)
	_blast_time = maxf(_blast_time, 0.4)  # кап марионетки толчок не съедает
	apply_central_impulse((dir + Vector3.UP * lift).normalized()
			* power * mass)
	if lift > 0.05:
		_jump_time = maxf(_jump_time, 0.4)
	if absf(spin) > 0.01:
		_bump_spin_time = maxf(_bump_spin_time, 0.8)
		angular_velocity.y = clampf(angular_velocity.y + spin, -4.0, 4.0)


func _enemy_near(radius: float) -> bool:
	for node in get_tree().get_nodes_in_group("cars"):
		var other := node as Car
		if other == self or not other.alive:
			continue
		if (other.global_position - global_position).length() < radius:
			return true
	return false


func _enemy_ahead() -> bool:
	var fwd := -global_transform.basis.z
	for node in get_tree().get_nodes_in_group("cars"):
		var other := node as Car
		if other == self or not other.alive:
			continue
		var to := other.global_position - global_position
		if to.length() < 22.0 and fwd.angle_to(to) < 0.22:
			return true
	return false


func _enemy_behind() -> bool:
	var back := global_transform.basis.z
	for node in get_tree().get_nodes_in_group("cars"):
		var other := node as Car
		if other == self or not other.alive:
			continue
		var to := other.global_position - global_position
		if to.length() < 10.0 and back.angle_to(to) < 0.6:
			return true
	return false


# ---------- Улучшения ----------
# Их БОЛЬШЕ НЕТ (03.09): тюнинг в гараже — чистая косметика, машина
# игрока едет на стоковых характеристиках, как боты и соперники по сети
# (был apply_upgrades с множителями от GameState.upgrade_multipliers).
# Улучшать можно будет только оружие и бонусы — ЭКОНОМИКА.md, раздел 7.


# ---------- Визуал ----------

## Регистрирует пивоты колёс модели (создаёт CarModelLibrary.build).
## Вызывать после добавления визуальной модели в машину.
func collect_wheels(model: Node) -> void:
	_wheel_pivots.clear()
	for child in model.get_children():
		if child is Node3D and child.has_meta("wheel_radius"):
			child.set_meta("rest_pos", (child as Node3D).position)
			child.set_meta("lift", 0.0)
			_wheel_pivots.append(child)


## Вращение колёс по скорости качения и поворот передних по рулю.
## Плюс кламп к полотну: кузов — жёсткое тело, при прожатии подвески он
## опускается, и колёса (запечённые в модель) уходили бы под асфальт.
## Каждый кадр луч вниз от ступицы ищет дорогу: если низ колеса оказался
## бы под ней — пивот приподнимается ровно на глубину утопания (вверх
## мгновенно, вниз плавно, чтобы колесо не дёргалось на стыках).
func _animate_wheels(delta: float) -> void:
	if _wheel_pivots.is_empty():
		return
	var forward := -global_transform.basis.z
	var speed := linear_velocity.dot(forward)
	var space := get_world_3d().direct_space_state
	# Заодно собираем высоту ДОРОГИ под колёсами — по ней ложится пятно
	# неона (см. _fit_underglow).
	var road_sum := 0.0
	var road_hits := 0
	# Замеры первого прохода: утопание, ступица и радиус каждого колеса.
	var pens: Array[float] = []
	var hubs: Array[Vector3] = []
	var radii: Array[float] = []
	var all_on_road := true
	# Машины луч не ловит и так: они на слое 0b100, маска — 1 (дорога).
	for pivot in _wheel_pivots:
		var radius: float = pivot.get_meta("wheel_radius")
		var sign_: float = pivot.get_meta("spin_sign")
		# Базис — из накопленного угла качения и руля НАПРЯМУЮ, а не через
		# rotation.x += / rotation.y =. Эйлер (YXZ) при |x| > 90° раскладывает
		# базис как x' = 180° − x, y + 180°, z + 180°: у задних Y и Z вместе
		# дают то же самое, а у передних Y каждый кадр перезаписывался
		# рулём, Z = 180° оставался — колесо переворачивалось диском внутрь
		# (жалоба 15.09 «еду вправо — передний диск чёрный»; в статике не
		# ловилось — без качения угол не уходит за 90°).
		var spin: float = float(pivot.get_meta("spin", 0.0)) + sign_ * (speed / maxf(radius, 0.05)) * delta
		spin = fposmod(spin, TAU)
		pivot.set_meta("spin", spin)
		var steer: float = _steer_visual if pivot.get_meta("is_front") else 0.0
		pivot.basis = Basis(Vector3.UP, steer) * Basis(Vector3.RIGHT, spin)
		pivot.position = pivot.get_meta("rest_pos")
		var hub: Vector3 = pivot.global_position
		var query := PhysicsRayQueryParameters3D.create(
				hub + Vector3.UP * 1.0, hub + Vector3.DOWN * 2.0)
		query.collision_mask = 1  # стены — не дорога
		var hit := space.intersect_ray(query)
		# След шины: в сильном заносе задние колёса чертят ленту по точке
		# касания с дорогой (луч уже есть). Кончился занос/контакт — лента
		# закрывается и дальше тает сама.
		if not pivot.get_meta("is_front"):
			if _skid_active and not hit.is_empty():
				var trail: SkidTrail = _skid_trails.get(pivot)
				if trail == null:
					trail = SkidTrail.start(get_parent())
					_skid_trails[pivot] = trail
				if not trail.add_point(hit["position"], hit["normal"]):
					# Лента набрала лимит или точка ускакала (телепорт):
					# закрываем, новую начнёт следующий кадр.
					trail.finish()
					_skid_trails.erase(pivot)
			else:
				_end_skid(pivot)
		var pen := 0.0
		if hit.is_empty():
			all_on_road = false
		else:
			pen = (hit["position"] as Vector3).y - (hub.y - radius)
			road_sum += (hit["position"] as Vector3).y
			road_hits += 1
		# Упреждение на пару шагов решателя: точка колеса сближается с
		# опорой ещё ПОСЛЕ нашего замера. Считаем по НОРМАЛИ опоры, а не
		# только по vy: при посадке носом колесо ныряет быстрее центра
		# (тангаж), а при заезде на наклон (трамплин) поверхность
		# «набегает» под колесо горизонтально (v·sin наклона). Перелёт
		# (колесо на пару см выше дороги один кадр) незаметен, недолёт —
		# виден.
		if not hit.is_empty():
			var point_v := linear_velocity \
					+ angular_velocity.cross(hub - global_position)
			var approach := -point_v.dot(hit["normal"])
			pen += maxf(0.0, approach) * delta * 2.0
		pens.append(pen)
		hubs.append(hub)
		radii.append(radius)

	# КУЗОВ ПОДНИМАЕТСЯ ВМЕСТЕ С КОЛЁСАМИ (11.09). Колёса запечены в модель,
	# и кламп выше поднимал только их — а корпус на прожатой подвеске
	# оставался там, где его держит тело. На подножии горки подвеска
	# доседает почти до упора (замер DbgUphill: 0.77 хода), и низ модели
	# уходил под асфальт на два десятка сантиметров: «на подъёме машина
	# немного уходит под текстуру». Теперь, когда ВСЕ колёса разом ушли
	# под полотно (равномерная просадка, а не кочка под одним колесом),
	# картинка машины целиком поднимается на глубину самого мелкого из
	# утоплений — кузов остаётся над дорогой, колёса встают на неё.
	# Вверх — сразу, вниз — плавно, иначе кузов дрожал бы на стыках.
	# 15.09 — ПО ОСЯМ, а не по всем четырём: при клевке носом (торможение,
	# посадка) тонули только передние, кузов не поднимался, и передние
	# колёса уезжали В АРКУ на 10-13 см — с изокамеры сверху крыло их
	# закрывало целиком: «передние диски иногда пропадают» (третья причина
	# после тёмной краски и тени крыла, стенд ShotWheelLift). Теперь
	# кузов поднимается на глубину той ОСИ, что утонула глубже (по
	# мелкому из двух её колёс: кочка под одним колесом кузов по-прежнему
	# не дёргает), а задняя ось при клевке честно «вывешивается» — как
	# подвеска настоящей машины.
	var lift_target := 0.0
	if all_on_road and not pens.is_empty() \
			and global_transform.basis.y.y > 0.5:
		var least_f := INF
		var least_r := INF
		for i in pens.size():
			if _wheel_pivots[i].get_meta("is_front"):
				least_f = minf(least_f, pens[i])
			else:
				least_r = minf(least_r, pens[i])
		var axle := maxf(least_f if least_f < INF else 0.0,
				least_r if least_r < INF else 0.0)
		lift_target = clampf(axle, 0.0, BODY_LIFT_MAX)
	_body_lift = lift_target if lift_target > _body_lift \
			else lerpf(_body_lift, lift_target, 12.0 * delta)
	if _model != null and is_instance_valid(_model) and _body_lift > 0.001:
		_model.global_position.y += _body_lift

	for i in _wheel_pivots.size():
		var pivot: Node3D = _wheel_pivots[i]
		var radius: float = radii[i]
		var hub: Vector3 = hubs[i]
		# Потолок подъёма колеса — доля РАДИУСА: при жёсткой посадке pen с
		# упреждением доходил до десятков сантиметров, пивот взлетал и колесо
		# вылезало НАД кузовом («колёса поверх машины»). К потолку добавлен
		# подъём кузова: арка уехала вверх вместе с ним, и настолько же выше
		# может встать колесо, не вылезая из неё. Относительно кузова колесо
		# уходит в арку не глубже 35 % радиуса (было 60 %: с камеры сверху
		# такое колесо пропадало под крылом) — остаток утопания невидим,
		# полотно непрозрачно.
		var target := clampf(pens[i], 0.0, radius * 0.35 + _body_lift)
		var lift: float = pivot.get_meta("lift")
		lift = target if target > lift else lerpf(lift, target, 12.0 * delta)
		pivot.set_meta("lift", lift)
		# Место колеса — АБСОЛЮТНОЕ (от замера до подъёма кузова): колесо
		# стоит на дороге независимо от того, куда уехала картинка кузова.
		if lift > 0.001 or _body_lift > 0.001:
			pivot.global_position = hub + Vector3.UP * lift
	if road_hits > 0:
		_fit_underglow(road_sum / float(road_hits))


## Пятно неона кладём НА ДОРОГУ, а не на низ модели: кузов — жёсткое
## тело, на прожатой подвеске он оседает, а колёса остаются на асфальте
## (см. кламп выше). Пятно, прибитое к модели, гуляло вместе с кузовом и
## резало колёса поперёк на уровне ступицы (жалоба 04.09 «опустить неон
## до нижней грани колёс»). Теперь оно всегда на 2 см над полотном —
## ровно там, где колёса его касаются. Наклон пятна остаётся от кузова:
## по крену видно, что подсветка едет с машиной.
func _fit_underglow(road_y: float) -> void:
	if _underglow == null or not is_instance_valid(_underglow):
		return
	# Каждый кадр — ОТ ШТАТНОГО места (_underglow_rest), а не от того, где
	# пятно оказалось в прошлый раз. Правка global_position меняет ЛОКАЛЬНОЕ
	# смещение пятна в кузове, и при крене/перевороте вертикальный сдвиг
	# раскладывался в боковой: за кувырок сдвиги копились, и после
	# возврата на колёса пятно ехало позади и сбоку от машины (жалоба
	# 07.09 «после переворота пятно неона не под машиной»).
	_underglow.position = _underglow_rest
	# На крыше/боку дорога «сверху» относительно кузова — пятно на неё не
	# тянем, пусть остаётся у днища.
	if global_transform.basis.y.y < 0.5:
		return
	var p := _underglow.global_position
	# Не дальше полуметра от штатного места: пятно на дороге, а не в яме
	# рядом с трамплином.
	var dy := clampf(road_y + 0.02 - p.y, -0.5, 0.5)
	_underglow.global_position = Vector3(p.x, p.y + dy, p.z)


## Закрыть текущую ленту следа колеса (если была): дальше она лежит,
## тает и удаляется сама.
func _end_skid(pivot: Node3D) -> void:
	var trail: SkidTrail = _skid_trails.get(pivot)
	if trail != null:
		trail.finish()
		_skid_trails.erase(pivot)


## Есть ли под машиной земля вплотную. Луч идёт строго вниз по миру
## (не по оси кузова) — поэтому работает и когда машина на крыше,
## где лучи подвески смотрят в небо.
func is_near_ground(max_dist := 1.4) -> bool:
	var space := get_world_3d().direct_space_state
	var query := PhysicsRayQueryParameters3D.create(
		global_position, global_position + Vector3.DOWN * max_dist)
	query.collision_mask = 1  # стены — не «земля»
	return not space.intersect_ray(query).is_empty()


## Текущая скорость в км/ч — для HUD.
func speed_kmh() -> float:
	return linear_velocity.length() * 3.6


## Где эта машина находится ПО СЫРЫМ ДАННЫМ её хозяина — для проверок,
## которым важна точность, а не гладкость картинки (подбор боксов).
## У марионетки сервер ведёт СГЛАЖЕННОЕ тело (_follow_snapshot: подтяжка
## с постоянной времени и упреждением), и на поворотах оно уходит вбок от
## настоящего пути на десятки сантиметров. Куб бонуса всего 1.3 м, поэтому
## игрок «задевал куб, а он не подбирался» (жалоба 28.08). Сырое состояние
## владельца такого сдвига не имеет.
func true_position() -> Vector3:
	return _snap_pos if net_role == NetRole.PUPPET and _snap_seen \
			else global_position


## Курс по тем же сырым данным (для «капсулы» кузова при подборе бокса).
func true_forward() -> Vector3:
	var b := Basis(_snap_rot) if net_role == NetRole.PUPPET and _snap_seen \
			else global_transform.basis
	var f := -b.z
	f.y = 0.0
	return f.normalized() if f.length_squared() > 1e-6 else Vector3.FORWARD
