extends Node3D
## Гонка в духе Rock'n'Roll Racing: трасса, игрок + 3 ИИ-соперника,
## отсчёт 3-2-1-GO, 4 круга, позиции, «резинка» ИИ, HUD (скорость, круг,
## позиция, HP, боезапас), финиш. Всё собирается из кода.

const LAPS := 4
# Машин в заезде — ВЫБИРАЕМОЕ число (гараж, 4..8). Оффлайн это игрок +
# (N−1) ботов (GameState.race_size); по сети размер текущего заезда диктует
# сервер (Net.race_size), и КАЖДЫЙ слот — для живого игрока: пустой до
# подключения ведёт бот.
func _car_count() -> int:
	return Net.race_size if Net.is_online() else GameState.race_size
# Снимков состояния в секунду — с частотой физики. На машину уходит 49 байт
# состояния + 44 байта истории (протокол 18): на восемь машин ~750 байт,
# то есть ~45 КБ/с на клиента — для игры по сети немного. А ровность
# движения от частоты зависит прямо: замер «насколько
# пройденный за кадр путь сходится с присланной скоростью» (tools/test_net.gd)
# даёт 5.0% при 30 снимках в секунду и 1.2% при 60 (эталон одиночной игры —
# 0.3%). Игрок жаловался как раз на дёрганое движение, так что берём 60.
const SNAP_HZ := 60.0
# Сколько ждать ОСТАЛЬНЫХ живых игроков после подключения первого.
# Не дождались — едем по старинке, пустые слоты берут боты.
# 27.08 по просьбе пользователя укорочено 20 -> 5 с. Былую проблему «у
# второго игра грузится дольше и первый уезжает с ботами» это не вернёт:
# старт всё равно ждёт hello от КАЖДОГО подключённого (_maybe_start), а
# подключение продлевает ожидание до JOIN_GRACE.
const LOBBY_WAIT := 5.0
# Сколько ждать ещё, когда в лобби заходит очередной игрок (см.
# _on_peer_joined): ожидание продлевается до этой отметки, если оставалось
# меньше, — чтобы зашедшие вразнобой всё равно стартовали вместе.
# Урезано вместе с LOBBY_WAIT (8 -> 5): продление длиннее самого ожидания
# выглядело бы как «зашёл второй — ждать стало ДОЛЬШЕ».
const JOIN_GRACE := 5.0
# Сколько лобби гарантированно ВИДНО игроку, у которого сцена появилась на
# экране уже после того, как таймер лобби вышел (21.09, браузер: сцена
# грузится дольше LOBBY_WAIT — «тупит в меню, а после сразу гонка»).
const READY_SHOW := 3.0
# Веб-ворота (--ws, игроки из браузера): лобби длиннее, и его часы идут уже с
# первого hello — чтобы загрузка сцены и прогрев шейдеров (Main._prewarm_fx,
# ~5 с замершего экрана лобби) шли В СЧЁТ ожидания, а не перед ним (просьба
# 21.09). Готовность по-прежнему обязательна для старта, и после неё игроку
# гарантированы READY_SHOW секунд живого лобби.
const LOBBY_WAIT_WS := 8.0
# ОЖИДАНИЕ ЛОББИ СЛУЧАЙНОЙ ДЛИНЫ (24.09, просьба игрока): когда живых
# соперников нет, лобби с одинаковым сроком каждый раз выдавало ботов —
# «кого-то ждём» должно длиться по-разному. Срок бросается при открытии
# лобби в окне LOBBY_WAIT..LOBBY_WAIT_MAX (веб: LOBBY_WAIT_WS..
# LOBBY_WAIT_WS_MAX, там в срок входят загрузка и прогрев), а после
# готовности игрока (_rx_ready шлётся ТОЛЬКО после Main._prewarm_fx) живого
# лобби остаётся не меньше случайных READY_SHOW..READY_SHOW_MAX секунд.
# Приход ботов (_plan_bots) растягивается на эту живую часть — последний
# «подключается» незадолго до конца, какой бы длины ни вышло ожидание.
const LOBBY_WAIT_MAX := 12.0
const LOBBY_WAIT_WS_MAX := 16.0
const READY_SHOW_MAX := 6.0
# Сколько лобби показывает «слоты заняли боты», прежде чем начать отсчёт.
# Без паузы игрок не успевает увидеть, с кем едет: отсчёт прячет лобби.
const BOTS_SHOW := 2.2
# Если к моменту старта все боты уже «подключились» по одному (см.
# _tick_bot_plan), долгий показ ни к чему — короткая пауза на «Все в сборе».
const BOTS_SHOW_SHORT := 1.0
# БОТЫ ПРИХОДЯТ ПО ОДНОМУ (07.09). Раньше все свободные слоты разом
# занимали боты в момент старта — было видно, что это боты. Теперь при
# открытии лобби для каждого свободного слота назначается случайный
# момент «подключения» в окне BOT_FIRST..LOBBY_WAIT−BOT_TAIL (слоты в
# случайном порядке, между приходами не меньше BOT_GAP), и слот с ником и
# машиной загорается в лобби, как будто зашёл живой игрок. Живой игрок,
# зашедший за это время, получает слот, где бота ещё нет, а если таких
# нет — слот бота (Net._free_slot): человек важнее.
const BOT_FIRST := 0.8
const BOT_TAIL := 0.6
const BOT_GAP := 0.35
# Ушёл игрок из лобби (другие остались) — его слот займёт бот через
# столько секунд (случайно в окне): как будто зашёл кто-то другой.
const BOT_REJOIN_MIN := 1.0
const BOT_REJOIN_MAX := 3.0
# НАЧАВШИЙСЯ ЗАЕЗД НОВЫХ НЕ БЕРЁТ (31.08). Раньше первые 25 секунд можно
# было «подсесть», забрав машину у бота, — и подсевший появлялся там, куда
# бот успел уехать, то есть далеко впереди уже играющих. Теперь опоздавшему
# поднимают ОТДЕЛЬНЫЙ заезд-комнату (Rooms.gd, см. _route_elsewhere): своё
# лобби, свой отсчёт, своя гонка с первого метра.
# На сколько метров позади самой отставшей машины сажаем того, кто был в
# лобби, но догрузился уже после старта (см. _seat_joiner_at_tail): его
# машину до этого вёл бот, и её место ему не отдаём.
const JOIN_TAIL_GAP := 8.0
const OFFTRACK_WAIT_PLAYER := 2.0
const OFFTRACK_WAIT_AI := 1.0
# Провал ПОД полотно: центр кузова ниже оси трассы. На дороге центр стоит
# на +0.5 м (подвеска), при полном пробое — не ниже +0.17 (днище-упор −0.12
# над полотном +0.05); под дорогой, колёсами на обочине (GROUND_DROP 1.2),
# кузов сидит на −0.65. Порог −0.3 с выдержкой 0.25 с: жёсткая посадка с
# депенетрацией на пару кадров возвратом не считается.
const UNDER_ROAD_DEPTH := 0.3
const UNDER_ROAD_WAIT := 0.25
# Падение: 8 м ниже оси — это пропасть (космос: пустота за бортом; классика:
# склон за ограждением). Возвращаем сразу, таймер «вне трассы» тут ни к чему.
const FALL_DEPTH := 8.0
# Переворот: «верх» кузова завалился больше чем на ~70° от вертикали.
const FLIP_DOT := 0.35
const FLIP_WAIT := 1.5
# Застревание: почти не движется, хотя гонка идёт.
const STALL_SPEED := 1.2
const STALL_WAIT := 5.0

var _car: Car                       # машина игрока (= _cars[0])
var _cars: Array[Car] = []
var _track: TrackBuilder
var _track_kind := TrackBuilder.KIND_GRASS  # вид трассы этого заезда
var _progress: Array[float] = []    # накопленный путь вдоль оси, м
var _last_offset: Array[float] = []
# Клетка стартовой решётки каждой машины: welcome возвращает на неё свою
# машину (пока ждали слот, её могла увезти марионетка со старым снимком).
var _grid_xf: Array[Transform3D] = []
var _laps_done: Array[int] = []
var _offtrack_time: Array[float] = []
var _under_time: Array[float] = []      # сколько подряд машина ПОД полотном
var _flip_time: Array[float] = []
var _stall_time: Array[float] = []
var _finished := false              # заезд окончен ЦЕЛИКОМ (все или таймаут)
var _my_finished := false           # моя машина пересекла финиш (баннер показан)
var _finish_order: Array[int] = []  # индексы машин в порядке пересечения финиша
var _first_finish_time := -1.0      # когда финишировал первый (для таймаута)
# Доезжать дают всем, но не вечно: спустя столько секунд после первого
# финишёра заезд закрывается принудительно (места — по текущему прогрессу).
const FINISH_TIMEOUT := 40.0
## Сервер (22.09): живой игрок, чья машина не сдвинулась на IDLE_MOVE м за
## IDLE_KICK с идущего заезда, выбрасывается из него (_tick_idle_kick).
const IDLE_KICK := 30.0
const IDLE_MOVE := 2.0
# Хронометраж (09.09, вечер): время гонки и лучший круг каждой машины —
# для таблицы мест на финише. Считает тот, кто судит (сервер/оффлайн),
# клиенту приходит в _rx_car_finished / _rx_finish. Мс от GO.
var _go_ms := 0                           # момент GO (мс тиков), 0 — старта ещё не было
var _lap_start_ms: Array[int] = []        # начало текущего круга каждой машины
var _best_lap_ms: Array[int] = []         # лучший круг (0 — нет)
var _finish_ms: Array[int] = []           # время гонки на финише (0 — не доехала)
# Рекорды трассы (файл GameState.records_path(), ключ — вид трассы):
# {lap_ms, lap_name, race_ms, race_name}. Только живые игроки — боты не
# считаются. Клиент получает их с сервера (_rx_records) при hello и при
# каждом новом рекорде; кто побил в ЭТОМ заезде — помечается в таблице.
var _records := {}
var _records_all := {}                    # весь файл (все виды трасс), у судьи
var _record_lap_new := false              # рекорд круга побит в этом заезде
var _record_race_new := false
# После заезда сервер перезапускает трассу, а участники ОТСОЕДИНЯЮТСЯ и
# остаются с таблицей мест до Enter/Esc (просьба 09.09: следующая гонка не
# начинается сама, все сперва попадают в гараж). _detached — сцена больше
# не сетевая и ничего не считает, только показывает итог.
var _detached := false
const POST_RACE_HOLD := 20.0              # сервер: секунд от конца заезда до перезапуска

var _player_marker: Node3D          # стрелка-указатель над своей машиной
var _marker_time := 0.0
# Голубые стрелки над машинами ТОВАРИЩЕЙ по команде друзей (Social, 09.09):
# слот → узел. Товарищ узнаётся по имени слота (имена единые на сервере).
var _mate_markers := {}
# Сервер: команды друзей в этом лобби. Слот → id команды (из hello),
# id → ожидаемая численность и секунда первого прибытия. Пока команда не
# в сборе (и место ещё есть), старт ждёт — не дольше PARTY_GRACE.
# 60 с (было 20, 10.09): игрок просил не начинать без всех членов команды,
# а первый вход с телефона (компиляция шейдеров, 8 машин) в 20 с не влезал.
var _party_of_slot := {}
var _party_size := {}
var _party_first := {}
const PARTY_GRACE := 60.0

var _net_started := false           # сервер: гонка идёт (иначе лобби)
# Комната-процесс (Net.is_room), простоявшая пустой без гонки столько
# секунд, гасится и освобождает память VDS — ворота поднимут новую при
# нужде (см. Rooms.gd).
const ROOM_IDLE_EXIT := 120.0
var _card_accum := 0.0              # сервер: до следующей визитки Rooms
var _room_idle := 0.0               # комната: сколько секунд стоит пустой
# Сервер: слоты, чей игрок подключился к УЖЕ ИДУЩЕМУ заезду слишком поздно
# и ждёт следующего. Их машины остаются за ботами, состояние от этих
# клиентов сервер не принимает (см. _rx_pstate) — иначе машина в гонке
# скакала бы между ботом и стоящим на решётке новичком.
var _late_slots := {}
var _snap_accum := 0.0              # накопитель до следующего снимка
# База меток тика (протокол 18). Метка едет во float32: целые точны лишь
# до 2^24, и абсолютный номер кадра сервера, живущего сутками, через ~78 ч
# аптайма сливал бы соседние тики в одно число — клиенты выбрасывали бы
# снимки ботов как дубликаты. Считаем от старта сцены (она перезагружается
# после каждого заезда).
var _tick_base := 0
# Метки идут по кругу через STAMP_WRAP тиков (~4.9 ч): переполнение видно
# клиенту как «метка прыгнула назад» — буфер очищается один раз, кадр
# незаметного шва. Метки СЕРВЕРА (боты) сдвинуты на STAMP_SERVER_BASE:
# диапазоны сервера и владельца не пересекаются, и смена автора
# состояния (бот <-> игрок) всегда читается как скачок, а не как
# продолжение записи (иначе при близких счётчиках сцен шкала уезжала на
# секунды вперёд и марионетка ползла).
const STAMP_WRAP := 1 << 20
const STAMP_SERVER_BASE := 1 << 21
var _net_lost := false              # клиент: связь пропала, уходим в гараж
var _kicked := false                # клиент: сервер отказал (версии и т.п.)
var _going_home := false            # клиент: комната молчит, едем к воротам
# Толчки игрок-игроку (протокол 11): на клиенте — время последнего доклада
# по жертве, на сервере — по паре (агрессор*100+жертва). Оба — антидребезг.
var _shove_sent := {}
# Разбор ПРИРОДЫ дыр в потоке снимков (см. _rx_state): метка часов сервера
# и номер нашего кадра на прошлом приходе.
var _srv_stamp_prev := -1.0
var _gap_frames_prev := 0
# Замер потерь по меткам (включают стенды): длина пропажи -> сколько раз.
# Клиент: места, присланные сервером (протокол 13). 0 — ещё не приходило.
var _net_place: Array[int] = []   # размер задаёт _spawn_cars
var _net_weapon: Array[int] = []  # оружие по ПРОШЛОМУ снимку (-2 — не было)
var _loss_probe := false
var _loss_prev := -1.0
var _loss_hist := {}
var _loss_total := 0
var _loss_got := 0


## Отчёт замера потерь: сколько снимков пропало и КАКИМИ СЕРИЯМИ. Серии по
## 1-3 лечатся избыточностью (прошлые состояния в том же пакете), длинные —
## только буфером.
func net_loss_report() -> String:
	if _loss_got <= 0:
		return "нет данных"
	var keys := _loss_hist.keys()
	keys.sort()
	var parts := PackedStringArray()
	for k: int in keys:
		parts.append("%d:%d" % [k, _loss_hist[k]])
	return "дошло %d, пропало %d (%.1f%%); серии пропаж %s" % [
			_loss_got, _loss_total,
			100.0 * float(_loss_total) / float(_loss_got + _loss_total),
			" ".join(parts)]
# Когда мы сами нарисовали свой выстрел, не дожидаясь сервера (см.
# _client_tick): эхо _rx_weapon_fx об этом же выстреле рисовать не надо.
# 08.09: было только для лазера, теперь для ЛЮБОГО оружия — kind того, что
# предсказали, и момент нажатия. Пока сервер не подтвердил, HUD показывает
# слот пустым (иначе значок висел ещё пинг после выстрела).
var _laser_predicted := -10.0
var _fx_predicted_kind := -1
# Клиент: прошлое отправленное состояние своей машины (см. _client_tick).
var _pstate_prev := PackedFloat32Array()
# Сервер: прошлый разосланный снимок — едет историей за текущим (_pack_state).
var _xf_prev := PackedFloat32Array()
# HUD: последние показанные числа — строки форматируем только при смене.
var _hud_speed := -1
var _hud_lap := -1
var _hud_place := -1
var _last_state_time := 0.0         # клиент: когда пришёл последний снимок
# Диагностика потока снимков (см. _rx_state и tools/test_net.gd): сколько
# снимков пришло, сумма и максимум интервалов между ними. Три сложения на
# снимок — по ним видно, ровно ли сервер шлёт, а это первое, что надо знать
# при жалобе «соперники едут дёргано».
var _state_seen := 0
var _state_gap_sum := 0.0
var _state_gap_max := 0.0
var _wd_last := 0                   # вачдог фризов: мс прошлого кадра физики
# Вачдог-«между чем»: имя и мс последней пройденной точки кадра. Если между
# двумя точками прошло >250 мс — печатаем, между какими: это делит фриз на
# «внутри физики» / «между физикой и рендером» / «в рендере+ОС».
var _wd_pt_name := ""
var _wd_pt_time := 0


func _wd_mark(pt: String) -> void:
	var now := Time.get_ticks_msec()
	if _wd_pt_time > 0 and now - _wd_pt_time > 250:
		print("[freeze-где] %s -> %s: %d мс" % [_wd_pt_name, pt, now - _wd_pt_time])
	_wd_pt_name = pt
	_wd_pt_time = now
var _lobby_wait := -1.0             # сервер: остаток ожидания, <0 — не идёт
# Сервер: синхронный старт. Гонку нельзя начинать, пока у подключённого
# игрока ещё грузится сцена (первый вход — компиляция шейдеров): он
# пропустил бы отсчёт и въехал в уже идущий заезд. «Загрузился» = прислал
# hello (клиент шлёт его из готовой сцены Main). _want_start — старт уже
# запрошен (Пробел или таймаут лобби), ждём только загрузки всех.
var _hello_done := {}               # слот → true: клиент прислал hello
var _uid_of_slot := {}              # сервер: слот → uid игрока (из hello, протокол 26+)
var _idle_pos := {}                 # сервер: слот → где машина игрока стояла (IDLE_KICK)
var _idle_since := {}               # сервер: слот → секунда, с которой стоит
var _idle_kick := IDLE_KICK         # порог бездействия (стенд укорачивает)
var _last_kick := ""                # сервер: причина последнего выброса (для стендов)
# Мало «прислал hello»: hello уходит из _ready сцены, когда трасса и машины
# только ПОСТРОЕНЫ, а ни одного кадра ещё не нарисовано — на телефоне между
# этим и первой картинкой уходят секунды (шейдеры, текстуры), и заезд
# начинался, пока человек смотрел на экран лобби (жалоба 11.09: «трое
# стояли на трассе, один был в лобби»). Плюс сцена могла отправиться на
# перестройку (чужой вид трассы, другой размер заезда) — тогда hello уже
# был, а мир строится заново. Поэтому клиент из СВОЕЙ окончательной сцены,
# отрисовав первые кадры, подтверждает готовность отдельным _rx_ready;
# только после этого его слот перестаёт держать старт (см. _all_loaded).
var _ready_done := {}               # слот → true: у клиента сцена на экране
var _join_time := {}                # слот → секунда подключения (для грейса)
var _want_start := false
var _want_by_timer := false         # старт запросил таймер лобби, не игрок
# Сервер: старт решён, но лобби ещё показывает ботов, занявших пустые
# слоты (_start_with_bots). Гонка ещё не идёт — второй раз стартовать нельзя.
var _starting := false
# Номер попытки старта: если во время показа ботов подключился живой игрок,
# попытка отменяется (номер меняется), и заезд снова ждёт людей.
var _start_gen := 0
var _loading_told := false          # статус «ждём загрузки» уже разослан
# Подключился, но hello так и не пришёл (старый клиент, зависшая загрузка) —
# спустя столько секунд перестаём ждать такого и стартуем без него.
const HELLO_GRACE := 25.0
var _roster := PackedStringArray()  # id моделей машин по слотам
# Имена по слотам: живые игроки — как представились в hello, боты — ники
# из PlayerNames (бот не должен отличаться от игрока — просьба 01.09).
# Сервер рассылает при каждом изменении (_rx_names), как ростер.
var _names := PackedStringArray()
var _lobby: Lobby                   # полноэкранное лобби на клиенте
# Клиент: какие слоты заняты живыми игроками (для экрана лобби).
# Размер задаёт _spawn_cars — слотов столько, сколько машин в заезде.
var _slot_taken: Array[bool] = []
# Битовая маска слотов, которые в лобби заняли боты. Сервер ведёт её
# (_tick_bot_plan, _set_bots) и рассылает клиентам (_rx_bots) — лобби
# показывает их машины и ники вместо «ждём игрока…».
var _bot_mask := 0
# Сервер: план прихода ботов в лобби — слот → секунда лобби (_lobby_clock),
# на которой он «подключится». Заполняется при открытии лобби
# (_plan_bots), слот живого игрока из плана вычёркивается.
var _bot_plan := {}
var _lobby_clock := 0.0             # сервер: секунд с открытия лобби
# RNG плана ботов — своя: глобальный поток случайных чисел не трогаем,
# иначе сдвинулись бы детерминированные раскладки регрессионных стендов.
var _bot_rng := RandomNumberGenerator.new()
# Клиент: слоты, занятые живым игроком, чьи машина и имя ещё не приехали
# (между _rx_slot_taken при подключении и ростером после его hello) —
# лобби показывает «Подключается…», а не чужую машину бота.
var _slot_pending := {}
# Уровень сложности ботов этого заезда 0..1 (BotSkill): оффлайн — по имени
# игрока, на сервере — среднее по живым игрокам на момент старта.
var _bot_level := 0.0
# Сервер: сколько живых игроков было на старте заезда. Итоги для
# BotSkill.record засчитываются только заездам «один против ботов».
var _race_humans := 0
# Клиент: сцена доживает последний кадр перед перестройкой (_rx_track с
# чужой трассой/размером, _rx_reset). Смена сцены случается в конце кадра,
# а RPC, приехавшие с нею в одном пакете, исполняются ещё В СТАРОЙ сцене:
# welcome записывал Net.my_slot в умирающую сцену, новая видела «слот уже
# есть», не представлялась заново (_say_hello выходит сразу) и оставалась
# без своей машины и стрелок. Гонка ЖИВАЯ: успел пакет в тот же кадр —
# зависли, пришёл кадром позже — RPC не нашёл узла и всё сходилось.
var _rebuilding := false
# Клиент: подтверждение готовности серверу уже отправлено (см. _say_ready).
var _ready_sent := false
# Сколько ОТРИСОВАННЫХ кадров ждём, прежде чем сказать серверу «я готов».
# Два: на первом появляется мир, на втором видно, что кадры идут дальше
# (а не встали на компиляции шейдеров). Потолок ожидания — READY_WAIT_MS:
# если картинка так и не пошла, держать заезд бесконечно нельзя (у
# остальных это выглядело бы как зависшее лобби), а отсчёт впереди даёт
# опоздавшему ещё три секунды.
const READY_FRAMES := 2
const READY_WAIT_MS := 5000
# Клиент: пришёл к УЖЕ ИДУЩЕМУ заезду и ждёт в лобби следующего. Запасной
# путь на случай, когда своей комнаты поднять не вышло (ROOMS_MAX):
# управление выключено, машину в его слоте ведёт бот сервера; дождётся
# _rx_reset — перезагрузится в новую гонку.
var _wait_next_race := false
var _feed_box: VBoxContainer        # лента «кто кого чем» (события оружия)
var _feed_pending: Array[Array] = []  # события, ждущие места в ленте

var _speed_label: Label
var _lap_label: Label
var _pos_label: Label
var _weapon_icon: TextureRect   # значок оружия (пустой слот — гекс EMPTY)
var _weapon_name: Label
var _slot_empty_tex: Texture2D  # гекс пустого слота (нарезан из референса)
var _last_weapon := -2          # чтобы не перезагружать иконку каждый кадр
var _touch: TouchControls       # экранные кнопки телефона (null на столе)
var _warn_panel: Control
var _warn_label: Label
var _minimap: Minimap           # мини-карта в правом верхнем углу
var _count_label: Label         # отсчёт 3-2-1-GO
var _finish_root: Control       # баннер финиша
var _finish_label: Label
# Итог заезда под таблицей мест (22.09: вместо четырёх жёлтых строк одного
# кегля — блоки с иерархией): три плашки наград (опыт / монеты / рейтинг),
# полоса уровня и две карточки рекордов трассы (круг / гонка).
var _reward_vals: Dictionary = {}   # "xp" | "coins" | "rating" → Label значения
var _level_label: Label             # «УРОВЕНЬ 21»
var _level_fill: Panel              # жёлтая заливка полосы уровня
var _level_bar_w := 0.0             # полная ширина полосы (для заливки)
var _level_text: Label              # «895 / 900»
var _rec_cards: Array = []          # [{card, caption, time, name, tag}] — 0 круг, 1 гонка
# Удвоение наград заезда за ролик (22.09): кнопка под плашками наград,
# один ролик на заезд — опыт и монеты этого заезда начисляются ещё раз.
var _hud_canvas: CanvasLayer        # слой HUD (под ним — заглушка ролика)
var _ad_x2_btn: Button              # «▶ ×2» в группе наград / «×2 ✓»
var _x2_group: Panel                # группа «опыт + монеты + ▶ ×2» (жёлтая подсветка)
var _x2_tags: Array = []            # ярлычки «×2» на плашках опыта и монет
var _ad_x2_done := false            # удвоение уже получено
var _ad_showing := false            # ролик идёт: Enter/Esc не действуют
var _finish_xp := 0                 # награды этого заезда (для удвоения)
var _finish_coins := 0
var _finish_rdelta := 0
var _result_rows: Array = []    # строки таблицы мест: {place, name, time, lap}
var _my_kills := 0              # мои уничтоженные соперники (опыт за заезд)
var _my_deaths := 0             # сколько раз уничтожили меня (статистика)
var _ui_font: FontFile          # Russo One — индустриальный, с кириллицей

# ---- Всплывающие анонсы (Announcer) и события, которые их порождают ----
var _announcer: Announcer
# Летальное оружие (жертву уничтожает с одного попадания) — только такие
# попадания считаются «убийствами» для серий и первой крови.
const LETHAL_KINDS := [Weapons.ROCKET, Weapons.LASER, Weapons.AIRSTRIKE,
		Weapons.MINE, Weapons.SHIELD]   # щит — только красный (III), см. Car._shield_touch
const KILL_STREAK_WINDOW := 1.2   # окно серии, с (лазер бьёт всех за кадр)
var _kill_streak := {}            # атакующий -> {count, time}
var _first_blood_done := false
var _last_lap_told := false
var _race_time := 0.0             # сколько моя машина уже гоняется (после GO)
var _lead_shown := false          # подтверждённое «я лидер» для анонсов
var _lead_flip_time := 0.0        # дебаунс смены лидерства


func _ready() -> void:
	_tick_base = Engine.get_physics_frames()
	# Выделенный сервер: тот же Main, но без камеры, HUD и своей машины.
	# Запуск: godot --headless --path . res://scenes/Main.tscn -- --server
	if Net.wants_server() and not Net.is_online():
		if not Net.start_server():
			get_tree().quit(1)
			return
	var _lt := Time.get_ticks_msec()
	# Браузер: материал каждого эффекта, появившегося в сцене (взрыв, снаряд,
	# пятно), — в вечные (GameState.keep_materials). Иначе эффект удалялся, его
	# шейдер умирал, и следующий такой же взрыв компилировал программы заново.
	if GameState.warm_gfx() and not Net.is_server():
		child_entered_tree.connect(func(n: Node) -> void:
			(func() -> void:
				if is_instance_valid(n):
					GameState.keep_materials(n)).call_deferred())
	if not Net.is_server():
		print("[load] Main._ready, t=%d мс" % _lt)
	Music.play_race()
	# Браузер: трассу сервера ещё не знаем — строим черновик без косметики
	# (см. TrackBuilder.bare), _rx_track перестроит сцену под настоящую.
	TrackBuilder.bare = Net.is_client() and GameState.warm_gfx() 			and not TrackBuilder.KINDS.has(GameState.track_kind)
	_track_kind = _pick_track_kind()
	if not Net.is_client():
		_load_records()
	Ads.preload_all()   # Android: ролик — заранее, к финишу (web — по требованию)
	_setup_environment()
	_lt = _load_mark("музыка+окружение", _lt)

	_track = TrackBuilder.new()
	_track.kind = _track_kind
	_track.name = "Track"
	add_child(_track)
	if not Net.is_server():
		GameState.gfx_strip_lights(_track)   # НИЗКАЯ: точечного света нет
	_lt = _load_mark("трасса", _lt)

	_spawn_cars()
	_lt = _load_mark("машины", _lt)
	_spawn_weapon_boxes()
	_lt = _load_mark("боксы", _lt)

	if not Net.is_server():
		var cam := IsoCamera.new()
		cam.name = "IsoCamera"
		cam.target = _car
		add_child(cam)
		cam.make_current()
		if _track_kind == TrackBuilder.KIND_SNOW:
			_snowfall = _make_snowfall()
			add_child(_snowfall)
			if _car != null:
				_snowfall.global_position = _car.global_position + Vector3.UP * 16.0
		_setup_hud()
		_lt = _load_mark("камера+HUD+лобби", _lt)

	if Net.is_server():
		Net.player_joined.connect(_on_peer_joined)
		Net.player_left.connect(_on_peer_left)
		# Сцена новая — ботов в лобби ещё нет (маска переживает перезапуск
		# сцены в автозагрузке Net, а план — нет).
		Net.bot_mask = 0
		_bot_rng.randomize()
		print("[net] трасса готова, ждём игроков%s" % _mem_note())
		# Сцена могла быть перестроена под БОЛЬШИЙ заезд (команда друзей
		# подключилась разом) — гостям без слота теперь есть место.
		Net.seat_guests()
		# Сцена могла быть перезагружена после прошлого заезда — тогда
		# игроки УЖЕ подключены, и peer_connected по ним больше не придёт.
		# Возвращаем их машины на присланный ввод руками.
		for pid: int in Net.slot_of_peer.keys():
			_on_peer_joined(pid, Net.slot_of_peer[pid])
	elif Net.is_client():
		print("[net] сцена гонки готова%s" % _mem_note())
		Social.report_status("race")
		# Клиент ничего не начинает сам: представляемся серверу и ждём
		# от него слот, ростер машин и команду отсчёта. Если рукопожатие
		# ещё не закончилось (сцену могли открыть сразу), ждём сигнала —
		# RPC, отправленный до соединения, просто пропадёт.
		Net.left.connect(_on_net_lost)
		# После перенаправления в комнату (_rx_redirect) сцена грузится, пока
		# соединение ещё устанавливается, — обрыв на этом этапе (комната
		# умерла) должен показать причину, а не молча висеть в лобби.
		Net.join_failed.connect(_on_join_failed_in_race, CONNECT_ONE_SHOT)
		if _lobby:
			_lobby.show_screen()
			# Своя машина — с первого кадра лобби: слот подсказан прошлой
			# сценой (Net.slot_hint), welcome лишь подтвердит.
			_update_lobby_slots()
		var peer := multiplayer.multiplayer_peer
		if peer != null and peer.get_connection_status() 				== MultiplayerPeer.CONNECTION_CONNECTED:
			_say_hello()
		else:
			Net.joined.connect(_say_hello, CONNECT_ONE_SHOT)
			# Соединение ещё устанавливается (мы после _rx_redirect). ENet
			# может молчать дольше, чем игрок готов ждать, — свой таймаут,
			# как в CarSelect: не ответили — судьбу решит
			# _on_join_failed_in_race (вернёт домой к воротам).
			_watch_join_timeout()
	else:
		Social.report_status("race")
		_countdown()
		# Оффлайн-заезд игрок не выбирал — гараж свёл его сюда сам, не
		# добившись сервера. Говорим об этом прямо (просьба 10.09), иначе
		# заезд с ботами выглядит как сетевой, где «все тормозят». Причину
		# гараж кладёт в Net.offline_reason; пусто (стенд, прямой запуск
		# сцены) — молчим.
		var why := Net.offline_reason
		Net.offline_reason = ""
		if _announcer and why != "":
			if why == "no_net":
				_announcer.big(Loc.t("СЕТИ НЕТ"), Loc.t("заезд с ботами"), "yellow")
			else:
				_announcer.big(Loc.t("НЕТ СВЯЗИ С СЕРВЕРОМ"), Loc.t("заезд с ботами"), "yellow")


## ПРОГРЕВ ШЕЙДЕРОВ ЭФФЕКТОВ (21.09, браузер). Каждый новый материал в WebGL —
## 4–5 шейдерных программ по 0,1–0,2 с СИНХРОННО; первый взрыв в заезде (вспышка,
## кольцо, дым, огонь, гарь, искры — шесть новых материалов разом) вешал кадр на
## 2 с. Поэтому, пока сцену целиком закрывает лобби и готовность серверу ещё не
## ушла (часы лобби стоят), рисуем у стартовой решётки по одному разу ВСЁ:
## инертные копии оружия (тот же путь, что у сетевых выстрелов), вспышки и
## частицы FxKit, а для спрятанных до поры узлов машин (лёд, щит, дым, пламя) —
## «двойников»: крошечный меш с тем же материалом. Материалы уходят в
## GameState.keep_materials — программы живут до конца сессии.
var _warm_done := false
var ready_at_ms := 0                # когда ушла готовность (читает tools/measure_net_start.gd)


func _prewarm_fx() -> void:
	if _warm_done or not GameState.warm_gfx() or _net_started 			or _cars.is_empty() or _lobby == null or not _lobby.visible:
		return
	_warm_done = true
	var t0 := Time.get_ticks_msec()
	var anchor: Car = _cars[clampi(Net.my_slot, 0, _cars.size() - 1)]
	var dir := -anchor.global_transform.basis.z
	dir.y = 0.0
	dir = dir.normalized() if dir.length_squared() > 1e-4 else Vector3.FORWARD
	var base := anchor.global_position + Vector3.UP * 0.3
	var before := get_children()
	var holder := Node3D.new()
	holder.name = "FxWarm"
	add_child(holder)
	var k := 0
	for kind: int in [Weapons.MINE, Weapons.ROCKET, Weapons.FREEZE, Weapons.OIL,
			Weapons.MAGNET, Weapons.LASER, Weapons.SCRAMBLE, Weapons.BOOST,
			Weapons.SHIELD]:
		k += 1
		_spawn_weapon_visual(kind, base + dir * (3.0 + k), dir, anchor, 2)
	var strike := Airstrike.new()
	strike.inert = true
	strike.track = _track
	strike.target = anchor
	strike.preset_spots = PackedVector3Array([base + dir * 14.0])
	holder.add_child(strike)
	var at := base + dir * 6.0
	anchor._boom_fx(at)
	FxKit.snow_burst(holder, at)
	FxKit.stars_burst(holder, at, 5)
	FxKit.lightning_burst(holder, at, Color(0.85, 0.4, 1.0), 7, 1.4)
	FxKit.confetti_burst(holder, at)
	FxKit.muzzle_flash(holder, at, Color(1.0, 0.6, 0.2))
	# След заноса (первый же старт с пробуксовкой) и крупные цифры отсчёта:
	# глифы 130-го кегля с обводкой растеризуются при первом показе.
	var trail := SkidTrail.start(holder)
	for ti in 3:
		trail.add_point(at + dir * (0.5 * ti), Vector3.UP)
	var count_was := ""
	if _count_label:
		count_was = _count_label.text
		_count_label.text = "321GO!"
		_count_label.visible = true
	# ДВОЙНИКИ ВСЕХ МАТЕРИАЛОВ СЦЕНЫ (21.09, вечер). Вариант шейдера под
	# освещение сцены компилируется при ПЕРВОМ ПОКАЗЕ материала, а декор трассы
	# входит в кадр постепенно — весь первый круг шёл с подёргиваниями по
	# 50–200 мс (жалоба игрока). Поэтому у решётки разом рисуем по крошечному
	# квадрату на каждую пару «шейдер × способ отрисовки» (обычный меш / пачка
	# MultiMesh / частицы с цветом и данными) — и спрятанные до поры узлы машин
	# (лёд, щит, дым, пламя) сюда попадают тоже. Чужие миры (подиумы лобби в
	# SubViewport) не трогаем: у них своё освещение — свои варианты.
	var quad := QuadMesh.new()
	quad.size = Vector2(0.05, 0.05)
	var seen := {}
	var stack: Array[Node] = [self]
	if GameState.debug_no_scene_warm:
		stack.clear()
	var n_twins := 0
	var n_seen := 0
	var n_geo := 0
	while not stack.is_empty():
		var nd: Node = stack.pop_back()
		if nd == holder or nd is Viewport:
			continue
		n_seen += 1
		stack.append_array(nd.get_children())
		if not (nd is GeometryInstance3D):
			continue
		n_geo += 1
		var gi := nd as GeometryInstance3D
		var mats: Array[Material] = []
		var mode := 0          # 0 — меш, 1 — MultiMesh, 2 — частицы
		var colors := false
		var custom := false
		var src_mesh: Mesh = null
		if nd is MeshInstance3D:
			src_mesh = (nd as MeshInstance3D).mesh
			if src_mesh != null:
				for si in src_mesh.get_surface_count():
					mats.append((nd as MeshInstance3D).get_active_material(si))
		elif nd is MultiMeshInstance3D:
			var smm := (nd as MultiMeshInstance3D).multimesh
			if smm != null:
				mode = 1
				colors = smm.use_colors
				custom = smm.use_custom_data
				src_mesh = smm.mesh
		elif nd is CPUParticles3D:
			mode = 2
			colors = true
			custom = true
			src_mesh = (nd as CPUParticles3D).mesh
		if mode != 0 and src_mesh != null:
			for si in src_mesh.get_surface_count():
				mats.append(gi.material_override if gi.material_override != null
						else src_mesh.surface_get_material(si))
		for m in mats:
			if m == null:
				continue
			var mk := GameState.material_key(m)
			var key := "%s/%d/%s/%s" % [mk, mini(mode, 1), colors, custom]
			if mk == "" or seen.has(key):
				continue
			seen[key] = true
			var twin: GeometryInstance3D
			if mode == 0:
				var tm := MeshInstance3D.new()
				tm.mesh = quad
				twin = tm
			else:
				var mm := MultiMesh.new()
				mm.transform_format = MultiMesh.TRANSFORM_3D
				mm.use_colors = colors
				mm.use_custom_data = custom
				mm.mesh = quad
				mm.instance_count = 1
				mm.set_instance_transform(0, Transform3D.IDENTITY)
				var tmm := MultiMeshInstance3D.new()
				tmm.multimesh = mm
				twin = tmm
			twin.material_override = m
			# Там, где тени есть (Windows/Android), двойник их отбрасывает —
			# иначе теневой проход этого материала остался бы непрогретым.
			if not GameState.gfx_shadows():
				twin.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
			holder.add_child(twin)
			twin.global_position = at + Vector3.UP * (0.5 + 0.01 * n_twins)
			n_twins += 1
	# Кадр-другой на отрисовку (он-то и встанет на компиляции), материалы —
	# в вечные, пока эффекты сами себя не удалили; потом ещё полсекунды, чтобы
	# успели показаться кадры частиц с задержкой, и всё убрать.
	for pass_i in 2:
		for f in (3 if pass_i == 0 else 20):
			await get_tree().process_frame
			if not is_inside_tree():
				return
			# Лобби закрылось (старт по Пробелу, заезд пошёл) — прогрев на
			# экране не показываем: сразу убрать.
			if _lobby == null or not _lobby.visible:
				break
		for c in get_children():
			if not before.has(c):
				GameState.keep_materials(c)
	for c in get_children():
		if not before.has(c) and is_instance_valid(c):
			c.queue_free()
	if _count_label and _count_label.text == "321GO!":
		_count_label.text = count_was
		_count_label.visible = false
	print("[load] прогрев эффектов: %d мс (узлов %d, мешей %d, двойников %d, вечных материалов %d)"
			% [Time.get_ticks_msec() - t0, n_seen, n_geo, n_twins,
			GameState._kept_materials.size()])


## Замер этапов постройки сцены (21.09: в браузере сцена заезда строится
## больше десяти секунд одним кадром — строка «[load]» говорит, на чём).
func _load_mark(what: String, since: int) -> int:
	var now := Time.get_ticks_msec()
	if not Net.is_server():
		print("[load] %s: %d мс" % [what, now - since])
		Net.keep_alive()
	return now


## Стартовая решётка: 2 колонны. Оффлайн — игрок впереди слева и 3 бота.
## По сети — 4 машины, и все 4 слота держатся за живыми игроками. Пустой
## слот до подключения ведёт бот (net_role LOCAL), при подключении сервер
## переключает машину на присланное состояние — так гонка идёт с любым
## числом игроков от одного до размера заезда (4..8, выбор в гараже).
func _spawn_cars() -> void:
	var st := _track.start_transform()
	var dir := -st.basis.z
	var right := st.basis.x
	var count := _car_count()
	var ids := _pick_car_ids(count)
	# Оффлайн уровень сложности известен сразу — по имени игрока; по сети
	# его посчитает сервер на старте (_apply_bot_level), когда все живые
	# игроки представились.
	if not Net.is_online():
		_bot_level = BotSkill.level_of(GameState.display_name())
		if _bot_level > 0.0:
			print("[боты] уровень сложности %.2f для «%s»"
					% [_bot_level, GameState.display_name()])
	var skill := BotSkill.skill_range(_bot_level)

	for i in count:
		var is_p := i == 0 and not Net.is_online()
		var car := Car.new()
		car.is_player = is_p
		car.name = "Car%d" % i
		car.track = _track
		car.race = self
		# Ступени оружия из магазина — только у машины игрока (оффлайн;
		# по сети свою машину отмечает _rx_welcome, чужие — _rx_hello).
		if is_p:
			car.weapon_steps = GameState.weapon_steps()
		# На старте у каждого одно случайное оружие; дальше — боксы.
		car.weapon = Weapons.random_weapon(false, 0.0, -1, car.weapon_steps)
		# Характеристики машины игрока НЕ трогаем: тюнинг косметический,
		# все едут на стоке (03.09, см. Car «Улучшения»).
		if not is_p:
			# Лёгкий разброс характеристик, чтобы ИИ не ехали строем.
			car.max_speed += randf_range(-1.2, 1.2)
			car.engine_power += randf_range(-8.0, 8.0)
			# Боты слабее игрока: «класс» режет темп на 6-14% (жалоба
			# «противники едут очень хорошо» — игра должна быть попроще).
			# Диапазон растёт с уровнем сложности (BotSkill): игрок, который
			# всё время побеждает ботов, получает ботов посильнее.
			car.ai_skill = randf_range(skill.x, skill.y)

		var row := i / 2
		var col := i % 2
		var pos: Vector3 = st.origin - dir * (2.0 + row * 5.0) 				+ right * (2.2 if col == 1 else -2.2)
		car.transform = Transform3D(st.basis, pos)
		add_child(car)
		_set_car_model(car, ids[i])

		_cars.append(car)
		_grid_xf.append(car.transform)
		_progress.append(0.0)
		_laps_done.append(0)
		_offtrack_time.append(0.0)
		_under_time.append(0.0)
		_flip_time.append(0.0)
		_stall_time.append(0.0)
		_last_offset.append(0.0)
		_slot_taken.append(false)
		_net_place.append(0)
		_net_weapon.append(-2)
		_lap_start_ms.append(0)
		_best_lap_ms.append(0)
		_finish_ms.append(0)

	_roster = ids
	# Имена. Клиент ждёт их с сервера (_rx_names) — до тех пор пустые;
	# сервер и оффлайн раздают их ботам сразу (имена живых игроков сервер
	# перепишет из hello). Оффлайн нулевой слот — сам игрок.
	# СЕТЕВОЙ заезд — человеческие ники (01.09: бот занимает слот живого
	# игрока и не должен от него отличаться). ОФФЛАЙН (сети нет, сервер не
	# ответил) — честное «Бот N»: подменять некого, и игрок должен видеть,
	# что едет один (просьба 10.09).
	_names.resize(_cars.size())
	if not Net.is_client():
		if Net.is_online():
			var nicks := PlayerNames.pick(_cars.size())
			for i in _cars.size():
				_names[i] = nicks[i]
		else:
			for i in _cars.size():
				_names[i] = PlayerNames.bot_label(i)
			_names[0] = GameState.display_name()
	_car = _cars[0]
	if Net.is_client():
		# Пока сервер не выдал слот, СВОЕЙ машины нет — все марионетки.
		for c in _cars:
			c.net_make_puppet()
	elif not Net.is_server():
		_attach_marker(0)

	var length := _track._curve.get_baked_length()
	for i in _cars.size():
		_cars[i].reset_track_offset()
		var off := _cars[i].track_offset
		_last_offset[i] = off
		# Стартовый прогресс = фактическая отметка относительно ЛИНИИ
		# (решётка стоит до линии, off у конца круга → прогресс < 0).
		# Если у всех начинать с нуля, задний ряд получает фору ~5-7 м
		# и позиция в HUD врёт, когда соперник борется рядом.
		_progress[i] = off - length if off > length * 0.5 else off


## Заменить визуальную модель машины (при получении ростера с сервера
## модель может смениться — каждый игрок выбирает свою).
func _set_car_model(car: Car, id: String) -> void:
	# Выделенному серверу модели НЕ НУЖНЫ: он ничего не рисует. Мало того,
	# они вредны — headless-рендер на каждый меш сыпет «Parameter m is null»,
	# и journald, поймав тысячи строк за секунду, включает rate limit и
	# выбрасывает ВСЁ, включая наши [net]-сообщения. Плюс ~100 МБ памяти на
	# однопроцессорной VDS. Физика от моделей не зависит: форма корпуса
	# строится в Car._build_collision.
	if Net.is_server():
		return
	var old := car.get_node_or_null("CarModel")
	if old:
		car.remove_child(old)
		old.queue_free()
	var model := CarModelLibrary.build(id)
	if model:
		model.name = "CarModel"
		car.add_child(model)
		car.collect_wheels(model)
		# Фары (ночной город) строятся в Car._ready, когда модели ещё нет, —
		# на нос конкретной машины их сажаем здесь.
		car.fit_headlights(model)
	else:
		_build_placeholder_visual(car)
	# Цвет дыма и пламени из id (тюнинг); неон — уже в модели.
	car.apply_fx(id)
	GameState.gfx_strip_lights(model)   # неон без точечного света: НИЗКАЯ и телефон


## Зелёная стрелка-указатель над СВОЕЙ машиной. Над соперниками стрелок
## нет (04.09): оранжевые конусы над каждой машиной загромождали кадр.
func _attach_marker(index: int) -> void:
	# Повторный welcome (hello идёт раз в секунду) вешал вторую стрелку, а
	# первая, top_level, повисала в воздухе на месте последнего кадра.
	if index < 0 or index >= _cars.size() or _cars[index].has_marker:
		return
	var marker := _build_player_marker(Color(0.15, 0.95, 0.25))
	_cars[index].add_child(marker)
	# Стрелка top_level, то есть за машиной сама не едет — её ставит _process.
	# Но первый кадр он ещё не отработал, и стрелка мигнула бы в начале
	# координат: ставим её на место сразу.
	marker.global_position = _cars[index].global_position + Vector3.UP * 2.4
	_cars[index].has_marker = true
	_player_marker = marker


## Боксы с оружием: ПО ОДНОМУ на отметку. Бокс не исчезает, каждый
## проехавший забирает свой случайный бонус (см. WeaponBox). Стоят НЕ по
## центру полотна: смещение к бортам, стороны чередуются — за бонусом
## нужно целиться. Смещения детерминированные (без randf): расстановка
## не сдвигает поток случайных чисел, регрессионные стенды стабильны.
func _spawn_weapon_boxes() -> void:
	var curve: Curve3D = _track._curve
	var length := curve.get_baked_length()
	var marks: Array[float] = [0.06, 0.17, 0.28, 0.38, 0.48,
			0.58, 0.70, 0.81, 0.92]
	for i in marks.size():
		var off := length * marks[i]
		var max_lat: float = maxf(0.0, _track.half_width_at_offset(off) - 1.6)
		var lateral := (1.0 if i % 2 == 0 else -1.0) \
				* minf(2.4 if i % 3 == 0 else 3.6, max_lat)
		var box := WeaponBox.new()
		add_child(box)
		box.global_position = curve.sample_baked(off) \
				+ _track.right_at_offset(off) * lateral + Vector3.UP * 0.85


## Лидер гонки (по прогрессу) — цель авиаудара.
func leader_car() -> Car:
	var best := 0
	for i in range(1, _cars.size()):
		if _progress[i] > _progress[best]:
			best = i
	return _cars[best]


## Цель ракеты III (просьба 09.09): ЛИДЕР гонки, а если стреляет сам
## лидер — идущий вторым. Мёртвых, призраков и укрытых щитом пропускаем:
## по ним ракета всё равно не сработала бы. Некого вести (стрелок один
## живой) — null, тогда снаряд доводит обычное самонаведение.
func chase_target(shooter: Car) -> Car:
	var best: Car = null
	for i in _cars.size():
		var c: Car = _cars[i]
		if c == shooter or not c.alive or c.is_ghost() or c.is_shielded():
			continue
		if best == null or _progress[i] > progress_of(best):
			best = c
	return best


## Накопленный путь машины вдоль оси трассы, м (магнит сравнивает по нему,
## кто впереди по гонке).
func progress_of(car: Car) -> float:
	var i := _cars.find(car)
	return _progress[i] if i >= 0 else 0.0


## Оружие из бокса с поправкой на положение в гонке: идущему ПОСЛЕДНИМ
## вдвое реже выпадают мина и масло (ставить их сзади некому), а сильно
## отставшему от лидера чаще выпадает ускорение (см. Weapons.random_weapon).
func pickup_weapon_for(car: Car) -> int:
	var i := _cars.find(car)
	if i < 0:
		return Weapons.random_weapon()
	var lead := _progress[0]
	for j in _cars.size():
		lead = maxf(lead, _progress[j])
	# Того же, что уже в руках, не выдаём: подбор без видимой смены значка
	# читался как «проехал сквозь бонус» (03.09).
	return Weapons.random_weapon(
			_place_of(i) == _cars.size(), lead - _progress[i], car.weapon,
			car.weapon_steps)


## Вспышка подбора бокса (та же, что рисует WeaponBox._give у сервера и
## оффлайн) — клиент зовёт её, увидев в снимке новое оружие у машины.
func _pickup_fx(at: Vector3) -> void:
	FlashFx.spawn(self, at, 0.9, Color(1.0, 0.9, 0.3))
	SparksFx.spawn(self, at, 5.0)
	FxKit.stars_burst(self, at + Vector3.UP * 0.4, 5)


## Модели для всех машин заезда. Оффлайн: нулевая — выбранная игроком,
## остальные — случайные другие. По сети сервер раздаёт всем одинаковый
## ростер (клиенты присылают свой выбор в _rx_hello), иначе игроки видели
## бы у соперника не ту машину, что он выбрал.
func _pick_car_ids(count: int) -> PackedStringArray:
	# Пул — полные id скинов (по случайному цвету на машину); повторы
	# отсекаются по БАЗЕ, чтобы в заезде не было двух одинаковых моделей
	# разного цвета.
	var pool := CarModelLibrary.shuffled_bot_pool()
	var res := PackedStringArray()
	var used := {}
	if not Net.is_online():
		res.append(GameState.selected_car_id)
		used[CarModelLibrary.base_id(GameState.selected_car_id)] = true
	for id: String in pool:
		if res.size() >= count:
			break
		var base := CarModelLibrary.base_id(id)
		if not used.has(base):
			res.append(id)
			used[base] = true
	while res.size() < count:
		res.append(pool[res.size() % pool.size()])
	return res


## Отсчёт. Оффлайн — сразу при загрузке. На сервере тот же код гоняет
## таймеры и РАССЫЛАЕТ цифры клиентам (своего HUD у него нет). Клиент
## отсчёт сам не запускает: он показывает то, что пришло в _rx_count.
func _countdown() -> void:
	# Кадр на раскладку HUD: pivot отсчёта берётся из размера full-rect.
	await get_tree().process_frame
	if not is_inside_tree():
		return
	if _count_label:
		_count_label.visible = true
	for txt in ["3", "2", "1"]:
		_pop_count(txt, UiKit.YELLOW)
		if Net.is_server():
			_rx_count.rpc(txt)
		await get_tree().create_timer(0.8).timeout
		if not is_inside_tree():
			return
	_pop_count("GO!", UiKit.TEAL)
	if Net.is_server():
		_rx_count.rpc("GO!")
	for c in _cars:
		c.controls_enabled = true
	GameState.platform_gameplay(true)   # Яндекс Игры: геймплей начался
	# Секундомер гонки и первого круга у всех — с GO (судья: сервер/оффлайн).
	_go_ms = maxi(1, Time.get_ticks_msec())
	for i in _lap_start_ms.size():
		_lap_start_ms[i] = _go_ms
	await get_tree().create_timer(0.7).timeout
	if is_inside_tree() and _count_label:
		_count_label.visible = false


## Цифра отсчёта «выпрыгивает»: масштаб 1.6 → 1.0 с пружинкой.
func _pop_count(txt: String, color: Color) -> void:
	if _count_label == null:
		return   # на сервере HUD не собирается
	_count_label.text = txt
	_count_label.add_theme_color_override("font_color", color)
	# Вибрация отсчёта: цифры — короткий тычок, «GO!» — сильнее.
	var hap := get_node_or_null("/root/Haptics")
	if hap != null:
		if txt == "GO!":
			hap.buzz(140, 0.85)
		else:
			hap.buzz(40, 0.4)
	_count_label.pivot_offset = _count_label.size * 0.5
	_count_label.scale = Vector2(1.6, 1.6)
	var tw := _count_label.create_tween()
	tw.tween_property(_count_label, "scale", Vector2.ONE, 0.3) \
			.set_trans(Tween.TRANS_BACK).set_ease(Tween.EASE_OUT)


## Прогресс, круги, рефилл боезапаса, «резинка» ИИ.
func _physics_process(_delta: float) -> void:
	# Вачдог замирания главного потока: пауза между кадрами физики дольше
	# 250 мс — это уже видимый фриз у ВСЕХ (на сервере встаёт поток снимков
	# всем клиентам разом). Печатаем всегда — событие редкое, а жалобу
	# «все дёргаются одновременно» без этой строки не отладить.
	_wd_mark("физика")
	var wd_now := Time.get_ticks_msec()
	if _wd_last > 0 and wd_now - _wd_last > 250:
		print("[freeze] кадр физики встал на %d мс (%s, t=%.1f c, гонка=%s)"
				% [wd_now - _wd_last,
				"сервер" if Net.is_server() else "клиент",
				wd_now / 1000.0, str(_net_started)])
	_wd_last = wd_now
	if _cars.is_empty() or _detached:
		return
	var curve: Curve3D = _track._curve
	var length := curve.get_baked_length()

	for i in _cars.size():
		# Отметка НЕПРЕРЫВНАЯ (см. Car.sync_track_offset): глобальный поиск
		# ближайшей точки перепрыгивал на соседний виток кольца, стоило
		# машине уехать за ограждение, и прогресс прибавлял сотни метров —
		# круги, места и «резинка» ИИ сходили с ума.
		_cars[i].sync_track_offset()
		var off := _cars[i].track_offset
		var d := off - _last_offset[i]
		if d > length * 0.5:
			d -= length
		elif d < -length * 0.5:
			d += length
		_progress[i] += d
		_last_offset[i] = off

		var lap := int(floorf(_progress[i] / length))
		if lap > _laps_done[i]:
			_laps_done[i] = lap
			# Хронометраж круга (судья). Круг короче 5 с — не круг, а скачок
			# прогресса (телепорт после взрыва/возврата), не засчитываем.
			if not Net.is_client() and _go_ms > 0 and not _cars[i].race_over:
				var now_ms := Time.get_ticks_msec()
				var lap_ms := now_ms - _lap_start_ms[i]
				_lap_start_ms[i] = now_ms
				if lap_ms >= 5000 and (_best_lap_ms[i] == 0 or lap_ms < _best_lap_ms[i]):
					_best_lap_ms[i] = lap_ms
					_try_record("lap", i, lap_ms)
			# Финиш ПОФИНИШНЫЙ: доехавшая машина останавливается и
			# получает место по порядку пересечения, остальные ДОЕЗЖАЮТ
			# (раньше первый финишёр обрывал заезд всем — «3 и 4 не
			# доехали»). Решает не клиент, а сервер/оффлайн — иначе у
			# двоих игроков места раздались бы по-разному.
			if lap >= LAPS and not Net.is_client() \
					and not _cars[i].race_over:
				_car_finished(i)

	# Таймаут доезда: не ждать вечно застрявшего/уничтоженного.
	if not Net.is_client() and _first_finish_time >= 0.0 and not _finished \
			and Time.get_ticks_msec() / 1000.0 - _first_finish_time \
			> FINISH_TIMEOUT:
		_finish_race()

	# «Резинка»: отстающий ИИ едет бодрее, убежавший — спокойнее.
	# ОФФЛАЙН темп меряется от ИГРОКА (машина 0): убежавший вперёд бот
	# сбрасывает (кламп снизу 0.8 — его можно догнать), отставший слегка
	# поджимает (сверху 1.15 — от него можно уехать). По сети машина 0 —
	# просто один из слотов, там мерим от лидера. Поверх резинки — ai_skill:
	# постоянная «слабина» бота (боты не должны ехать идеально).
	if not Net.is_client():
		var ref := _progress[0]
		if Net.is_online():
			for i in _cars.size():
				ref = maxf(ref, _progress[i])
		# Нижний кламп растёт с уровнем сложности (BotSkill): сильным ботам
		# незачем ждать убегающего от них игрока.
		var rub_min := BotSkill.rubber_min(_bot_level)
		for i in _cars.size():
			if _cars[i].net_role == Car.NetRole.LOCAL and not _cars[i].is_player:
				_cars[i].ai_rubber = _cars[i].ai_skill * clampf(
						1.0 + (ref - _progress[i]) / 120.0, rub_min, 1.15)

	if Net.is_server():
		_server_tick(_delta)
	elif Net.is_client():
		_client_tick(_delta)
	_wd_mark("физика-конец")


## Стрелка-указатель (конус остриём вниз) над машиной.
## Материал unshaded + emission — видна при любом освещении.
func _build_player_marker(color: Color) -> Node3D:
	var marker := MeshInstance3D.new()
	marker.name = "PlayerMarker"
	var cone := CylinderMesh.new()
	cone.top_radius = 0.34
	cone.bottom_radius = 0.0   # остриё вниз — указывает на машину
	cone.height = 0.6
	marker.mesh = cone
	marker.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
	var mat := StandardMaterial3D.new()
	mat.albedo_color = color
	mat.shading_mode = BaseMaterial3D.SHADING_MODE_UNSHADED
	mat.emission_enabled = true
	mat.emission = color * 0.85
	marker.material_override = mat
	# Стрелка ставится по ВИДИМОМУ положению машины (см. _process), а не
	# висит на теле: тело шагает 60 Гц, и на плавном рендере машина уползала
	# бы из-под собственной стрелки. Отсюда top_level.
	marker.top_level = true
	marker.position = Vector3(0, 2.4, 0)
	return marker


func _process(delta: float) -> void:
	_wd_mark("рендер")
	# Лёгкое покачивание по высоте (без вращения — оно отвлекало). Стрелки
	# top_level, поэтому ставим их сами — по ВИДИМОМУ положению машины
	# (Car.visual_origin), чтобы стрелка не отставала от машины на кадр.
	_marker_time += delta
	var bob := 2.4 + 0.12 * sin(_marker_time * 3.0)
	if _player_marker and _car != null:
		_player_marker.global_position = _car.visual_origin() + Vector3.UP * bob
	for s: int in _mate_markers:
		if s < _cars.size():
			(_mate_markers[s] as Node3D).global_position = \
					_cars[s].visual_origin() + Vector3.UP * bob
	if _car and _speed_label:
		# Строки HUD форматируем только при смене числа: set_text равные
		# строки и так отсекает, а три формата в кадр делались впустую.
		var spd := int(_car.speed_kmh())
		if spd != _hud_speed:
			_hud_speed = spd
			_speed_label.text = str(spd)
		# По сети снимок ещё пинг после нажатия везёт старое оружие — слот
		# показываем пустым сразу, как только выстрел предсказан
		# (_client_tick); сервер подтвердит или (если отверг) вернёт значок.
		var shown := _car.weapon
		if shown >= 0 and shown == _fx_predicted_kind \
				and Time.get_ticks_msec() / 1000.0 - _laser_predicted < 1.0:
			shown = -1
		if shown != _last_weapon:
			_last_weapon = shown
			if shown >= 0:
				_weapon_icon.texture = Weapons.icon(shown)
				# С римской ступенью из магазина: «Ракета II».
				_weapon_name.text = Weapons.display_name_step(shown,
						_car.wstep(shown))
			else:
				_weapon_icon.texture = _slot_empty_tex
				_weapon_name.text = Loc.t("возьми бокс")
			if _touch:
				_touch.set_bonus_icon(Weapons.icon(shown) if shown >= 0 else null)
		var lap := clampi(_laps_done[_my_index()] + 1, 1, LAPS)
		if lap != _hud_lap:
			_hud_lap = lap
			_lap_label.text = Loc.t("КРУГ %d/%d") % [lap, LAPS]
		var place := _player_place()
		if place != _hud_place:
			_hud_place = place
			_pos_label.text = Loc.t("МЕСТО %d/%d") % [place, _cars.size()]
		_tick_announcements(delta)
		_pump_feed()

	if Net.is_server():
		# У сервера нет ни ввода, ни HUD; автовозврат машин — в _server_tick.
		return

	# Снегопад едет за своей машиной (зимняя трасса, см. _make_snowfall).
	if _snowfall != null and _car != null and is_instance_valid(_car):
		_snowfall.global_position = _car.visual_origin() + Vector3.UP * 16.0

	if _touch:
		# В лобби кнопки езды тоже прячем: машина стоит за экраном лобби,
		# а «СТАРТ» там больше нет (22.09).
		_touch.show_tap(_touch_hint(), _lobby == null or not _lobby.visible)

	# Ввод опрашиваем напрямую (как езду в Car), а не через события —
	# надёжнее: событие может не дойти до _unhandled_input.
	# Пока идёт ролик удвоения, Enter/Esc (и кнопка «В ГАРАЖ» телефона =
	# ui_accept) не действуют: уход посреди ролика оставил бы игрока без
	# награды за просмотр.
	if Input.is_action_just_pressed("ui_cancel") and not _ad_showing:
		Net.leave()
		get_tree().change_scene_to_file("res://scenes/CarSelect.tscn")
		return
	if (_finished or _my_finished) and not _ad_showing \
			and Input.is_action_just_pressed("ui_accept"):
		Net.leave()
		get_tree().change_scene_to_file("res://scenes/CarSelect.tscn")
		return
	if Net.is_client():
		# Watchdog снимков: соединение может числиться живым, а сервер
		# завис или канал умер — сам ENet заметит только через десятки
		# секунд, всё это время машины стояли бы статуями без объяснений.
		if _net_started and not _finished and not _net_lost and not _kicked \
				and Net.my_slot >= 0 and _last_state_time > 0.0 \
				and Time.get_ticks_msec() / 1000.0 - _last_state_time > 5.0:
			_on_net_lost()
			# Раннего старта по пробелу из лобби больше нет (22.09, «убрать
			# пробел»): заезд стартует только по отсчёту лобби, когда все
			# слоты заняты — живыми игроками или подключившимися ботами.
		# Своя машина клиент-авторитетна — и возврат на трассу (R и
		# автовозврат) для неё делаем мы, сервер её не двигает. Ждущему
		# следующего заезда возвращать нечего: он стоит на решётке за
		# экраном лобби, и автовозврат только дёргал бы машину по застреванию.
		if _car != null and _car.net_role == Car.NetRole.OWNED \
				and not _wait_next_race:
			if Input.is_action_just_pressed("respawn"):
				_respawn_car(_my_index())
			_check_recovery(delta)
		return
	if Input.is_action_just_pressed("respawn"):
		_respawn_car(0)
	_check_recovery(delta)


## Что писать на кнопке-подсказке экранного управления (телефон): после
## финиша «В ГАРАЖ» (= Enter), в заезде и в лобби — ничего (в лобби
## кнопки езды прячет второй аргумент show_tap; «СТАРТ» убран 22.09).
func _touch_hint() -> String:
	if _finished or _my_finished:
		return Loc.t("В ГАРАЖ")
	return ""


## Индекс МОЕЙ машины: оффлайн это всегда 0, по сети — выданный слот.
func _my_index() -> int:
	return Net.my_slot if Net.is_client() and Net.my_slot >= 0 else 0


## Место машины в гонке. Уже ФИНИШИРОВАВШИЕ держат свои места навсегда —
## по порядку пересечения линии, ровно как их раздаёт _car_finished. Без
## этого HUD и баннер финиша расходились: доехавшая машина останавливается,
## её прогресс замирает, едущий сзади обходит её ПО ПРОГРЕССУ, и HUD
## показывал «МЕСТО 2», когда первое место уже было занято, — а потом
## баннер выдавал честное «МЕСТО 3 ИЗ 4». Ровно на это игрок и жаловался.
func _place_of(idx: int) -> int:
	# Место считаем ПО СВОЕЙ КАРТИНЕ — и на клиенте тоже (03.09). До этого
	# клиент брал место у сервера (протокол 13, _net_place): у того все
	# машины одного времени, и два игрока в плотной борьбе не видели каждый
	# себя первым (жалоба 28.08). Но на экране клиента соперники идут с
	# отставанием буфера (0.06-0.35 с — до 10 м на полном ходу), а своя
	# машина — «сейчас», и серверное место СПОРИЛО С КАРТИНКОЙ: «позади
	# меня едет машина, а показывает, что я последний» (жалоба 03.09, и
	# она куда заметнее — видна каждому в одиночку, а не при сверке двух
	# экранов). Игрок верит глазам, поэтому HUD согласован с тем, что он
	# видит. Порядок ФИНИША по-прежнему серверный (_finish_order приходит
	# в _rx_car_finished) — он же решает баннер. Серверное место в снимке
	# остаётся (_net_place, протокол не менялся), клиент его лишь принимает.
	var done := _finish_order.find(idx)
	if done >= 0:
		return done + 1
	# Ещё едет: все финишировавшие впереди по определению, среди остальных
	# сравниваем накопленный путь.
	var place := _finish_order.size() + 1
	for j in _cars.size():
		if j == idx or _finish_order.has(j):
			continue
		if _progress[j] > _progress[idx]:
			place += 1
	return place


func _player_place() -> int:
	return _place_of(_my_index())


## Машина i пересекла финиш (сервер или оффлайн): останавливается, место
## фиксируется по порядку пересечения. Остальные продолжают доезжать.
func _car_finished(i: int) -> void:
	var car := _cars[i]
	car.race_over = true
	car.controls_enabled = false
	_finish_order.append(i)
	if _first_finish_time < 0.0:
		_first_finish_time = Time.get_ticks_msec() / 1000.0
	var place := _finish_order.size()
	# Время гонки — от GO до линии; рекорд трассы — только живым игрокам.
	if _go_ms > 0:
		_finish_ms[i] = maxi(1, Time.get_ticks_msec() - _go_ms)
		_try_record("race", i, _finish_ms[i])
	if Net.is_server():
		_rx_car_finished.rpc(i, place, _finish_ms[i], _best_lap_ms[i])
		_record_human_result(i, place)
	elif i == 0:
		_show_finish(place)
	_refresh_results()
	# Все доехали — заезд окончен целиком.
	if _finish_order.size() >= _cars.size():
		_finish_race()


## Сервер: итог живого игрока в слоте i — в счёт адаптивной сложности
## (BotSkill). Только за заезды «один против ботов» (_race_humans == 1):
## в гонке с другими людьми боты — не главные соперники.
func _record_human_result(i: int, place: int) -> void:
	if not Net.is_server() or _race_humans != 1:
		return
	if not Net.slot_of_peer.values().has(i) or i >= _names.size():
		return
	BotSkill.record(_names[i], place, _cars.size())


## Баннер «ФИНИШ! Место N». Место зафиксировано в момент пересечения —
## кто доехал позже, на него уже не влияет. Здесь же начисляется опыт:
## один раз (guard _my_finished), у себя — оффлайн и на клиенте
## (выделенный сервер HUD не строит и сюда не попадает).
func _show_finish(place: int) -> void:
	if _my_finished:
		return
	_my_finished = true
	GameState.platform_gameplay(false)   # Яндекс Игры: геймплей кончился
	var hap := get_node_or_null("/root/Haptics")
	if hap != null:
		hap.buzz(260 if place == 1 else 150, 1.0 if place == 1 else 0.7)
	if _count_label:
		_count_label.visible = false
	# Оффлайн-заезд — всегда «один против ботов»: итог в счёт адаптивной
	# сложности (по сети это делает сервер — _record_human_result).
	if not Net.is_online():
		BotSkill.record(GameState.display_name(), place, _cars.size())
	var gained: int = GameState.place_xp(place) + _my_kills * GameState.KILL_XP
	var coins: int = GameState.place_money(place) \
			+ _my_kills * GameState.KILL_MONEY
	var before: Vector3i = GameState.level_info()
	GameState.add_money(coins)
	GameState.add_xp(gained)   # может добавить и бонус монет за уровень
	var info: Vector3i = GameState.level_info()
	# Статистика игрока (09.09): заезд, место, уничтоженные, машина, рейтинг.
	var rdelta: int = GameState.record_race(place, _cars.size(), _my_kills,
			_my_deaths, CarModelLibrary.base_id(GameState.selected_car_id),
			Net.is_online())
	Social.report_rating()   # таблица лучших на сервере друзей (10.09)
	# Метрики (10.09): что за заезд это был. Живых игроков на клиенте
	# считаем по своей маске слотов (_taken_count), вне сети — один.
	Analytics.race(place, _cars.size(),
			maxi(1, _taken_count()) if Net.is_online() else 1,
			Net.is_online(),
			CarModelLibrary.base_id(GameState.selected_car_id),
			_my_kills, _my_deaths, _track_kind, int(_race_time * 1000.0),
			_car.weapon_uses if _car != null else {},
			Net.party_id != "")
	_finish_label.text = Loc.t("ФИНИШ!  МЕСТО %d ИЗ %d") % [place, _cars.size()]
	_finish_xp = gained
	_finish_coins = coins
	_finish_rdelta = rdelta
	_set_finish_rewards(gained, coins, rdelta, info)
	_refresh_ad_x2_btn()
	if info.x > before.x and _announcer:
		_announcer.big(Loc.t("НОВЫЙ УРОВЕНЬ %d!") % info.x, "", "teal")
	_finish_root.visible = true
	_refresh_results()
	# Праздничный залп конфетти над машиной игрока (победителю — двойной).
	var me := _my_index()
	if me >= 0 and me < _cars.size():
		var car := _cars[me]
		FxKit.confetti_burst(self, car.global_position + Vector3.UP * 1.2)
		if place == 1:
			FxKit.confetti_burst(self,
					car.global_position + Vector3.UP * 2.5, 120)


## Полное окончание заезда: все доехали или вышел FINISH_TIMEOUT.
func _finish_race() -> void:
	if _finished:
		return
	_finished = true
	# Управление снято у всех, недоехавшие плавно тормозят
	# (см. ветку race_over в Car._physics_process).
	for c in _cars:
		c.controls_enabled = false
		c.race_over = true
	if Net.is_server():
		# Лучшие круги всех (и не доехавших) — в таблицу мест клиентов.
		_rx_finish.rpc(PackedInt32Array(_best_lap_ms))
		# Не доехавшие к таймауту живые игроки — место по прогрессу.
		for i in _cars.size():
			if not _finish_order.has(i):
				_record_human_result(i, _place_of(i))
		# Заезд окончен — вышедшим из него вход снова открыт (Rooms.mark_left).
		Rooms.clear_left(Net.port)
		_reset_server_after_race()
		return
	# Сам не доехал, а заезд кончился (таймаут) — место по прогрессу.
	if not _my_finished:
		_show_finish(_player_place())
	_refresh_results()


# ── таблица мест и рекорды трассы (09.09, вечер) ──

## Строки таблицы на плите финиша: шапка + по строке на машину. Колонки —
## место, гонщик, время гонки, лучший круг; заполняет _refresh_results.
func _build_results_table(plate: Control, top: float, row_h: float) -> void:
	_result_rows.clear()
	var widths := [44.0, 0.0, 128.0, 128.0]   # 0 — растяжимая колонка имени
	var heads := ["#", Loc.t("ГОНЩИК"), Loc.t("ВРЕМЯ"), Loc.t("ЛУЧШИЙ КРУГ")]
	for r in _cars.size() + 1:
		var row := HBoxContainer.new()
		row.anchor_left = 0.0
		row.anchor_right = 1.0
		row.offset_left = 40.0
		row.offset_right = -40.0
		row.offset_top = top + r * row_h
		row.offset_bottom = top + (r + 1) * row_h
		row.add_theme_constant_override("separation", 8)
		plate.add_child(row)
		var cells: Array = []
		for c in 4:
			var l := _make_label(row, heads[c] if r == 0 else "", 15,
					Color(1, 1, 1, 0.55) if r == 0 else Color.WHITE, 5)
			l.custom_minimum_size = Vector2(widths[c], row_h)
			l.size_flags_horizontal = Control.SIZE_EXPAND_FILL if c == 1 \
					else Control.SIZE_SHRINK_BEGIN
			l.horizontal_alignment = HORIZONTAL_ALIGNMENT_LEFT if c == 1 \
					else HORIZONTAL_ALIGNMENT_CENTER
			l.vertical_alignment = VERTICAL_ALIGNMENT_CENTER
			l.clip_text = true
			cells.append(l)
		if r > 0:
			_result_rows.append({place = cells[0], name = cells[1],
					time = cells[2], lap = cells[3]})


## Итог заезда под таблицей мест (22.09): черта-разделитель, три плашки
## наград (значение крупно, подпись мелко и бледно), полоса уровня
## («УРОВЕНЬ N» слева, жёлтая заливка, «опыт / нужно» справа) и две
## карточки рекордов трассы. Значения ставят _set_finish_rewards и
## _set_record_card. Ширина содержимого 620 px (поля 40).
func _build_finish_summary(plate: Control, sep_y: float, chips_y: float,
		bar_y: float, cards_y: float) -> void:
	const X0 := 40.0
	const W := 620.0
	var dim := Color(1, 1, 1, 0.55)
	var line := ColorRect.new()
	line.color = Color(UiKit.RIM.r, UiKit.RIM.g, UiKit.RIM.b, 0.5)
	line.position = Vector2(X0, sep_y)
	line.size = Vector2(W, 1)
	line.mouse_filter = Control.MOUSE_FILTER_IGNORE
	plate.add_child(line)

	# Награды. Опыт и монеты — в одной жёлто-подсвеченной группе с кнопкой
	# «▶ ×2» на конце и ярлычками «×2» на самих плашках (просьба 22.09:
	# «непонятно, что удваивает» — как в мобильных гонках, предложение
	# живёт прямо на цифрах). Рейтинг — отдельной плашкой справа: он не
	# удваивается. Монеты жёлтые (как в гараже), опыт белый, рейтинг
	# красится по знаку в _set_finish_rewards.
	_reward_vals.clear()
	_x2_tags.clear()
	const GROUP_W := 458.0   # 8 + 156 + 8 + 156 + 8 + 114 + 8
	const CHIP_H := 58.0
	_x2_group = _summary_box(plate, Vector2(X0, chips_y),
			Vector2(GROUP_W, CHIP_H + 16.0))
	var chips := [["xp", Loc.t("ОПЫТА"), Color.WHITE, _x2_group, Vector2(8, 8), 156.0],
			["coins", Loc.t("МОНЕТ"), UiKit.YELLOW, _x2_group, Vector2(172, 8), 156.0],
			["rating", Loc.t("РЕЙТИНГ"), UiKit.GREEN_ME, plate,
					Vector2(X0 + GROUP_W + 12.0, chips_y + 8.0), W - GROUP_W - 12.0]]
	for c in chips:
		var chip_w: float = c[5]
		var chip := _summary_box(c[3], c[4], Vector2(chip_w, CHIP_H))
		var v := _make_label(chip, "", 24, c[2], 6)
		v.position = Vector2(0, 6)
		v.size = Vector2(chip_w, 30)
		v.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
		v.vertical_alignment = VERTICAL_ALIGNMENT_CENTER
		var cap := _make_label(chip, c[1], 11, dim, 0)
		cap.position = Vector2(0, 38)
		cap.size = Vector2(chip_w, 14)
		cap.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
		cap.vertical_alignment = VERTICAL_ALIGNMENT_CENTER
		_reward_vals[c[0]] = v
		if c[0] != "rating":
			_x2_tags.append(_corner_tag(chip, "×2", 4.0, 5.0))

	# «▶ ×2» — жёлтая кнопка в группе, той же высоты, что плашки.
	_ad_x2_btn = Button.new()
	UiKit.style_button(_ad_x2_btn, "yellow", 22)
	_ad_x2_btn.icon = load(UiKit.DIR + "play.png")
	_ad_x2_btn.icon_alignment = HORIZONTAL_ALIGNMENT_LEFT   # по центру значок ложится на текст
	_ad_x2_btn.add_theme_constant_override("icon_max_width", 22)
	_ad_x2_btn.add_theme_constant_override("h_separation", 6)
	for cn in ["icon_normal_color", "icon_hover_color", "icon_pressed_color"]:
		_ad_x2_btn.add_theme_color_override(cn, UiKit.INK)
	_ad_x2_btn.add_theme_color_override("icon_disabled_color",
			Color(UiKit.INK.r, UiKit.INK.g, UiKit.INK.b, 0.6))
	# Поля текстуры кнопки по 20 px сверху и снизу дают минимум ~60 px —
	# ужимаем вертикальные поля под высоту плашки (кант остаётся).
	for state in ["normal", "hover", "pressed", "disabled"]:
		var st := _ad_x2_btn.get_theme_stylebox(state) as StyleBoxTexture
		if st:
			st.content_margin_top = 6
			st.content_margin_bottom = 6
			st.content_margin_left = 10
			st.content_margin_right = 10
	_ad_x2_btn.tooltip_text = Loc.t("Досмотри ролик — опыт и монеты заезда начислятся ещё раз")
	_ad_x2_btn.position = Vector2(336, 8)
	_ad_x2_btn.size = Vector2(114, CHIP_H)
	_ad_x2_btn.pressed.connect(_ad_x2_pressed)
	_x2_group.add_child(_ad_x2_btn)
	Ads.rewarded_ready_changed.connect(func(_ready: bool) -> void:
		_refresh_ad_x2_btn())
	_refresh_ad_x2_btn()

	# Полоса уровня.
	_level_label = _make_label(plate, "", 15, Color.WHITE, 5)
	_level_label.position = Vector2(X0, bar_y)
	_level_label.size = Vector2(150, 22)
	_level_label.vertical_alignment = VERTICAL_ALIGNMENT_CENTER
	var track := Panel.new()
	var tsb := StyleBoxFlat.new()
	tsb.bg_color = Color(0, 0, 0, 0.38)
	tsb.set_corner_radius_all(6)
	tsb.set_border_width_all(1)
	tsb.border_color = Color(UiKit.RIM.r, UiKit.RIM.g, UiKit.RIM.b, 0.5)
	track.add_theme_stylebox_override("panel", tsb)
	track.position = Vector2(X0 + 156.0, bar_y + 3.0)
	_level_bar_w = W - 156.0 - 96.0
	track.size = Vector2(_level_bar_w, 16.0)
	track.mouse_filter = Control.MOUSE_FILTER_IGNORE
	plate.add_child(track)
	_level_fill = Panel.new()
	var fsb := StyleBoxFlat.new()
	fsb.bg_color = UiKit.YELLOW
	fsb.set_corner_radius_all(6)
	_level_fill.add_theme_stylebox_override("panel", fsb)
	_level_fill.position = Vector2.ZERO
	_level_fill.size = Vector2(0, 16.0)
	_level_fill.mouse_filter = Control.MOUSE_FILTER_IGNORE
	track.add_child(_level_fill)
	_level_text = _make_label(plate, "", 13, dim, 0)
	_level_text.position = Vector2(X0 + W - 90.0, bar_y)
	_level_text.size = Vector2(90, 22)
	_level_text.horizontal_alignment = HORIZONTAL_ALIGNMENT_RIGHT
	_level_text.vertical_alignment = VERTICAL_ALIGNMENT_CENTER

	# Карточки рекордов: подпись слева вверху, ярлык «★ НОВЫЙ» справа
	# вверху, ниже время крупно и владелец справа бледно.
	_rec_cards.clear()
	var card_w := (W - 12.0) / 2.0
	for i in 2:
		var card := _summary_box(plate, Vector2(X0 + i * (card_w + 12.0), cards_y),
				Vector2(card_w, 56.0))
		var cap := _make_label(card,
				Loc.t("РЕКОРД КРУГА") if i == 0 else Loc.t("РЕКОРД ГОНКИ"),
				11, dim, 0)
		cap.position = Vector2(12, 6)
		cap.size = Vector2(card_w - 110.0, 14)
		cap.vertical_alignment = VERTICAL_ALIGNMENT_CENTER
		var tag := _corner_tag(card, Loc.t("★ НОВЫЙ"), 8.0, 5.0)
		tag.visible = false
		var time := _make_label(card, "", 22, Color.WHITE, 6)
		time.position = Vector2(12, 22)
		time.size = Vector2(120, 30)
		time.vertical_alignment = VERTICAL_ALIGNMENT_CENTER
		var who := _make_label(card, "", 18, Color(1, 1, 1, 0.9), 5)
		who.position = Vector2(132, 22)
		who.size = Vector2(card_w - 144.0, 30)
		who.horizontal_alignment = HORIZONTAL_ALIGNMENT_RIGHT
		who.vertical_alignment = VERTICAL_ALIGNMENT_CENTER
		who.clip_text = true
		who.text_overrun_behavior = TextServer.OVERRUN_TRIM_ELLIPSIS
		_rec_cards.append({card = card, caption = cap, time = time, name = who,
				tag = tag})
		_set_record_card(i, 0, "", false)


## Жёлтый ярлычок с чернильным текстом в правом верхнем углу родителя
## («★ НОВЫЙ» на карточке рекорда, «×2» на плашке награды); растёт влево
## от правого края. right/top — отступы от углов.
func _corner_tag(parent: Control, text: String, right: float,
		top: float) -> PanelContainer:
	var tag := PanelContainer.new()
	var sb := StyleBoxFlat.new()
	sb.bg_color = UiKit.YELLOW
	sb.set_corner_radius_all(4)
	sb.content_margin_left = 7
	sb.content_margin_right = 7
	sb.content_margin_top = 1
	sb.content_margin_bottom = 1
	tag.add_theme_stylebox_override("panel", sb)
	tag.anchor_left = 1.0
	tag.anchor_right = 1.0
	tag.offset_left = -right
	tag.offset_right = -right
	tag.offset_top = top
	tag.offset_bottom = top
	tag.grow_horizontal = Control.GROW_DIRECTION_BEGIN
	tag.mouse_filter = Control.MOUSE_FILTER_IGNORE
	parent.add_child(tag)
	var l := _make_label(tag, text, 11, UiKit.INK, 0)
	l.vertical_alignment = VERTICAL_ALIGNMENT_CENTER
	return tag


## Слегка высветленная вставка на стальной плите (плашка награды, карточка
## рекорда).
func _summary_box(parent: Control, pos: Vector2, size: Vector2) -> Panel:
	var p := Panel.new()
	var sb := StyleBoxFlat.new()
	sb.bg_color = Color(1, 1, 1, 0.05)
	sb.set_corner_radius_all(6)
	sb.set_border_width_all(1)
	sb.border_color = Color(UiKit.RIM.r, UiKit.RIM.g, UiKit.RIM.b, 0.5)
	p.add_theme_stylebox_override("panel", sb)
	p.position = pos
	p.size = size
	p.mouse_filter = Control.MOUSE_FILTER_IGNORE
	parent.add_child(p)
	return p


## «м:сс.сс»; 0 — прочерк.
static func fmt_ms(ms: int) -> String:
	if ms <= 0:
		return "—"
	var cs := (ms / 10) % 100
	var s := (ms / 1000) % 60
	var m := ms / 60000
	return "%d:%02d.%02d" % [m, s, cs]


## Перерисовать таблицу мест и рекорды (при каждом финише и новом рекорде).
## Порядок: финишировавшие — по порядку линии, остальные — по прогрессу;
## своя строка зелёная, товарищи по команде голубые, не доехавшие бледные.
func _refresh_results() -> void:
	if _result_rows.is_empty() or _finish_root == null \
			or not _finish_root.visible:
		return
	var order: Array[int] = []
	for i in _cars.size():
		order.append(i)
	order.sort_custom(func(a: int, b: int) -> bool:
		return _place_of(a) < _place_of(b))
	var me := _my_index()
	for r in mini(order.size(), _result_rows.size()):
		var i: int = order[r]
		var row: Dictionary = _result_rows[r]
		var done := _finish_order.has(i)
		var col := Color.WHITE
		if i == me:
			col = UiKit.GREEN_ME
		elif Social.is_mate(car_label(i)):
			col = UiKit.BLUE_MATE
		if not done:
			col.a = 0.55
		(row.place as Label).text = str(_place_of(i))
		(row.name as Label).text = car_label(i)
		var t := fmt_ms(_finish_ms[i]) if done else (Loc.t("не доехал") if _finished else Loc.t("едет…"))
		(row.time as Label).text = t
		(row.lap as Label).text = fmt_ms(_best_lap_ms[i])
		for k in ["place", "name", "time", "lap"]:
			(row[k] as Label).add_theme_color_override("font_color", col)
	if _rec_cards.size() == 2:
		_set_record_card(0, int(_records.get("lap_ms", 0)),
				str(_records.get("lap_name", "")), _record_lap_new)
		_set_record_card(1, int(_records.get("race_ms", 0)),
				str(_records.get("race_name", "")), _record_race_new)


## Карточка рекорда трассы: время крупно, владелец мелко справа; побитый
## в этом заезде — жёлтые время и кант, ярлык «★ НОВЫЙ» в углу.
func _set_record_card(idx: int, ms: int, holder: String, is_new: bool) -> void:
	var c: Dictionary = _rec_cards[idx]
	var has := ms > 0
	(c.time as Label).text = fmt_ms(ms) if has else "—"
	(c.name as Label).text = holder if has else Loc.t("пока нет")
	(c.time as Label).add_theme_color_override("font_color",
			UiKit.YELLOW if is_new else Color.WHITE)
	(c.tag as Control).visible = is_new
	var sb := StyleBoxFlat.new()
	sb.set_corner_radius_all(6)
	sb.set_border_width_all(1)
	if is_new:
		sb.bg_color = Color(UiKit.YELLOW.r, UiKit.YELLOW.g, UiKit.YELLOW.b, 0.10)
		sb.border_color = Color(UiKit.YELLOW.r, UiKit.YELLOW.g, UiKit.YELLOW.b, 0.85)
	else:
		sb.bg_color = Color(1, 1, 1, 0.05)
		sb.border_color = Color(UiKit.RIM.r, UiKit.RIM.g, UiKit.RIM.b, 0.5)
	(c.card as Panel).add_theme_stylebox_override("panel", sb)


## Награды за заезд на плите финиша: значения в плашках (монеты жёлтые,
## рейтинг зелёный при росте и красный при падении), полоса уровня.
## info — GameState.level_info(): (уровень, опыт в уровне, нужно до следующего).
func _set_finish_rewards(xp: int, coins: int, rdelta: int, info: Vector3i) -> void:
	if _reward_vals.is_empty():
		return
	(_reward_vals.xp as Label).text = "+%d" % xp
	(_reward_vals.coins as Label).text = "+%d" % coins
	var rl: Label = _reward_vals.rating
	rl.text = "%+d" % rdelta if rdelta != 0 else "0"
	rl.add_theme_color_override("font_color",
			UiKit.GREEN_ME if rdelta > 0
			else (Color(1.0, 0.5, 0.45) if rdelta < 0 else Color.WHITE))
	_level_label.text = Loc.t("УРОВЕНЬ %d") % info.x
	_level_text.text = "%d / %d" % [info.y, info.z]
	var ratio := clampf(float(info.y) / float(maxi(1, info.z)), 0.0, 1.0)
	_level_fill.size.x = maxf(0.0, _level_bar_w * ratio)
	_level_fill.visible = ratio > 0.0


## Подпись и доступность кнопки удвоения наград за ролик.
func _refresh_ad_x2_btn() -> void:
	if _ad_x2_btn == null:
		return
	# Android: предложение показываем только с загруженным роликом (просьба
	# 22.09: «если ролик не загрузился, то ×2 не будет»); загрузился позже —
	# Ads.rewarded_ready_changed приведёт сюда снова. Яндекс Игры и стол —
	# предложение всегда (у ysdk предзагрузки нет, показ по требованию).
	var offer := _ad_x2_done or _ad_showing or Ads.rewarded_ready()
	_ad_x2_btn.visible = offer
	if _ad_showing:
		_ad_x2_btn.disabled = true
		_ad_x2_btn.text = "…"
	elif _ad_x2_done:
		_ad_x2_btn.disabled = true
		_ad_x2_btn.text = "×2 ✓"
		_ad_x2_btn.icon = null
	else:
		_ad_x2_btn.disabled = false
		_ad_x2_btn.text = "×2"
	# Ярлычки «×2» на плашках — пока удвоение ещё не получено; группа
	# подсвечена жёлтым, пока предложение в силе.
	for t in _x2_tags:
		(t as Control).visible = offer and not _ad_x2_done
	if _x2_group:
		var sb := StyleBoxFlat.new()
		sb.set_corner_radius_all(6)
		sb.set_border_width_all(1)
		if _ad_x2_done or not offer:
			sb.bg_color = Color(1, 1, 1, 0.03)
			sb.border_color = Color(UiKit.RIM.r, UiKit.RIM.g, UiKit.RIM.b, 0.5)
		else:
			sb.bg_color = Color(UiKit.YELLOW.r, UiKit.YELLOW.g, UiKit.YELLOW.b, 0.10)
			sb.border_color = Color(UiKit.YELLOW.r, UiKit.YELLOW.g, UiKit.YELLOW.b, 0.7)
		_x2_group.add_theme_stylebox_override("panel", sb)


## «УДВОИТЬ ЗА РЕКЛАМУ»: один ролик на заезд, только после своего финиша.
func _ad_x2_pressed() -> void:
	if _ad_showing or _ad_x2_done or not _my_finished or _hud_canvas == null:
		return
	_ad_showing = true
	_refresh_ad_x2_btn()
	RewardedAd.play(_hud_canvas,
			Loc.t("Удвоение наград заезда · на Яндекс Играх здесь идёт видео"),
			_on_ad_x2_done)


## Ролик удвоения закрыт (RewardedAd). rewarded — досмотрен: опыт и монеты
## заезда начисляются ещё раз (бонус за взятый уровень — как всегда, в
## add_xp), плашки показывают удвоенные суммы и «подпрыгивают». Рейтинг
## не удваивается. Недосмотренный ролик — без награды, кнопка снова активна.
func _on_ad_x2_done(rewarded: bool) -> void:
	_ad_showing = false
	if rewarded and not _ad_x2_done and _my_finished:
		_ad_x2_done = true
		var before: Vector3i = GameState.level_info()
		GameState.add_money(_finish_coins)
		GameState.add_xp(_finish_xp)
		var info: Vector3i = GameState.level_info()
		_set_finish_rewards(_finish_xp * 2, _finish_coins * 2, _finish_rdelta,
				info)
		for key in ["xp", "coins"]:
			var l: Label = _reward_vals[key]
			l.pivot_offset = l.size * 0.5
			l.scale = Vector2(1.35, 1.35)
			create_tween().tween_property(l, "scale", Vector2.ONE, 0.45) \
					.set_ease(Tween.EASE_OUT).set_trans(Tween.TRANS_BACK)
		if info.x > before.x and _announcer:
			_announcer.big(Loc.t("НОВЫЙ УРОВЕНЬ %d!") % info.x, "", "teal")
		Analytics.push_event("ad_x2", {xp = _finish_xp, coins = _finish_coins,
				level = info.x})
	elif not rewarded and Ads.available() and Ads.last_error != "" and _announcer:
		# Android / Яндекс Игры: ролик не показался (нет заполнения / сеть /
		# onError площадки) — сказать, а не молча вернуть кнопку.
		_announcer.small(Loc.t("Реклама не загрузилась"), "red")
	_refresh_ad_x2_btn()


## Судья: рекорды всех видов трасс из файла, свои — по _track_kind.
func _load_records() -> void:
	_records_all = {}
	var path := GameState.records_path()
	if FileAccess.file_exists(path):
		var f := FileAccess.open(path, FileAccess.READ)
		if f:
			var data: Variant = JSON.parse_string(f.get_as_text())
			if data is Dictionary:
				_records_all = data
	var mine: Variant = _records_all.get(_track_kind, {})
	_records = {}
	if mine is Dictionary:
		_records = {lap_ms = int(mine.get("lap_ms", 0)),
				lap_name = str(mine.get("lap_name", "")),
				race_ms = int(mine.get("race_ms", 0)),
				race_name = str(mine.get("race_name", ""))}
	else:
		_records = {lap_ms = 0, lap_name = "", race_ms = 0, race_name = ""}


func _save_records() -> void:
	_records_all[_track_kind] = _records.duplicate()
	var f := FileAccess.open(GameState.records_path(), FileAccess.WRITE)
	if f:
		f.store_string(JSON.stringify(_records_all))


## Живой ли игрок в слоте i (рекорды — только людям): оффлайн — машина 0,
## на сервере — слот за пиром.
func _is_human(i: int) -> bool:
	if Net.is_server():
		return Net.slot_of_peer.values().has(i)
	return i == 0 and not Net.is_online()


## Судья: попытка рекорда («lap» / «race») машиной i. Побит — в файл, всем
## клиентам _rx_records (flag 1/2), себе — анонс (оффлайн).
func _try_record(what: String, i: int, ms: int) -> void:
	if ms <= 0 or not _is_human(i) or _records.is_empty():
		return
	var key := what + "_ms"
	var old := int(_records.get(key, 0))
	if old > 0 and ms >= old:
		return
	_records[key] = ms
	_records[what + "_name"] = car_label(i)
	_save_records()
	var flag := 1 if what == "lap" else 2
	if what == "lap":
		_record_lap_new = true
	else:
		_record_race_new = true
	print("[record] %s: %s — %s (%s)" % [what, fmt_ms(ms), car_label(i), _track_kind])
	if Net.is_server():
		_rx_records.rpc(int(_records.lap_ms), str(_records.lap_name),
				int(_records.race_ms), str(_records.race_name), flag)
	else:
		_announce_record(what == "lap", car_label(i), ms)
		_refresh_results()


func _announce_record(lap: bool, who: String, ms: int) -> void:
	if _announcer:
		_announcer.big(Loc.t("РЕКОРД КРУГА!") if lap else Loc.t("РЕКОРД ГОНКИ!"),
				"%s · %s" % [who, fmt_ms(ms)], "yellow")


## Возврат i-й машины на ось трассы (+6 м вперёд), скорость в ноль.
func _respawn_car(i: int) -> void:
	var _wd0 := Time.get_ticks_msec()
	var car := _cars[i]
	# Машина сейчас в паузе появления после взрыва — её и так вернут (на
	# место взрыва). Ручное R в эту секунду переставило бы замороженное
	# тело, а появление всё равно случилось бы у места взрыва.
	if car.is_respawning():
		return
	# От СВОЕЙ отметки (ведётся по непрерывности), а не от ближайшей точки
	# оси: улетевшая за ограждение машина бывает ближе к чужому витку
	# кольца, и тогда возврат «на трассу» выбрасывал её через пол-трассы
	# вперёд — на это и жаловались.
	car.global_transform = _track.respawn_transform_at(car.track_offset)
	car.reset_track_offset()
	# _last_offset НЕ трогаем: следующий тик засчитает в прогресс те самые
	# +6 м, на которые машину переставили, — она и правда там. Раньше здесь
	# стояло `_last_offset[i] = car.track_offset`, и каждый автовозврат
	# МОЛЧА терял 6 м прогресса (destroy() при этом их засчитывал): после
	# двух-трёх возвратов соперник, едущий на 10-15 м позади, считался
	# впереди — «позади меня едет машина, а показывает, что я последний»
	# (жалоба 03.09; стенд tools/TestPlaceRace ловил расползание 6.12 м).
	car.linear_velocity = Vector3.ZERO
	car.angular_velocity = Vector3.ZERO
	car.reset_speed_memory()
	_offtrack_time[i] = 0.0
	_under_time[i] = 0.0
	_flip_time[i] = 0.0
	_stall_time[i] = 0.0
	if _warn_panel and i == _my_index():
		_warn_panel.visible = false
	print("[respawn] машина %d, заняло %d мс (t=%.1f)"
			% [i, Time.get_ticks_msec() - _wd0,
			Time.get_ticks_msec() / 1000.0])


## Автовозврат на трассу по трём причинам: вылет за ограждение, переворот
## на крышу, длительное застревание. Игроку показываем, что происходит.
func _check_recovery(delta: float) -> void:
	for i in _cars.size():
		var car := _cars[i]
		# По сети машину живого игрока возвращает ЕЁ клиент (она у него
		# клиент-авторитетна): сервер марионетку не двигает, а клиент
		# правит только свою.
		if car.net_role == Car.NetRole.PUPPET \
				or (Net.is_client() and i != _my_index()):
			continue
		# Страховка от «улетел в никуда»: дикий импульс (или NaN в
		# трансформе) уносит машину, камера уезжает следом — «трасса
		# пропала». Возвращаем сразу, без таймера. NaN сперва обнуляем:
		# respawn_transform от нечисловой позиции сам бы вернул NaN.
		if not car.global_position.is_finite():
			car.global_position = Vector3.ZERO
			_respawn_car(i)
			continue
		if car.global_position.length() > 600.0:
			_respawn_car(i)
			continue
		# Пауза появления после взрыва (Car._begin_respawn_wait): машины
		# сейчас нет — замороженное тело у места взрыва автовозврат принял
		# бы за упавшее или застрявшее и переставил бы её мимо места, куда
		# она должна вернуться сама.
		if not car.alive or car.is_respawning():
			_offtrack_time[i] = 0.0
			_under_time[i] = 0.0
			_flip_time[i] = 0.0
			_stall_time[i] = 0.0
			continue

		var reason := ""
		var left := 0.0

		# И расстояние, и полуширина — от СВОЕЙ отметки (ведётся по
		# непрерывности): у машины, уехавшей далеко от полотна, ближайшей
		# точкой оси бывает чужой виток кольца — вылет тогда не замечался
		# вовсе, а замеченный лечился респавном на другом конце трассы.
		car.sync_track_offset()
		var dist := _track.distance_from_axis_at(
				car.global_position, car.track_offset)
		var road_y := _track._curve.sample_baked(car.track_offset).y
		var below := road_y - car.global_position.y
		# ПАДЕНИЕ: глубоко ниже оси — космос (за бортом пустота, см.
		# TrackBuilder.SPACE_VOID_DROP), перелёт ограждения на склон.
		# Возвращаем сразу, таймер «вне трассы» дожидаться незачем.
		if below > FALL_DEPTH:
			_respawn_car(i)
			continue
		# ПРОВАЛ ПОД ПОЛОТНО: машина в границах дороги, но ниже её уровня —
		# жёсткий удар (переворот, депенетрация) продавил тонкий тримеш, и
		# машина ездила под асфальтом. Ни одна старая проверка этого не
		# ловила: вылет меряет расстояние В ПЛАНЕ (под дорогой оно ~0),
		# переворот и застревание под дорогой не обязательны. Порог был
		# «ниже оси на 1 м» — и НЕ СРАБАТЫВАЛ: колёсами на обочине под
		# дорогой (GROUND_DROP 1.2) кузов сидит на −0.65 (жалоба 03.09
		# «проваливается под дорогу и продолжает ехать под дорогой»;
		# стенд tools/TestUnderRoad). Теперь UNDER_ROAD_DEPTH с короткой
		# выдержкой — посадка с депенетрацией на пару кадров не в счёт.
		if dist < _track.half_width_at_offset(car.track_offset) \
				and below > UNDER_ROAD_DEPTH:
			_under_time[i] += delta
			if _under_time[i] >= UNDER_ROAD_WAIT:
				_respawn_car(i)
				continue
		else:
			_under_time[i] = 0.0
		# Запас — у трассы 0.5 м (за ним ограждение; до 14.09 у песчаной
		# было 12 м — съезд на песок был легален, теперь там отбойники).
		if dist > _track.half_width_at_offset(car.track_offset) \
				+ _track.offtrack_margin:
			_offtrack_time[i] += delta
			var wait := OFFTRACK_WAIT_PLAYER if i == _my_index() \
					else OFFTRACK_WAIT_AI
			reason = Loc.t("Вне трассы!")
			left = wait - _offtrack_time[i]
			if _offtrack_time[i] >= wait:
				_respawn_car(i)
				continue
		else:
			# Затухание вместо сброса: машина, дребезжащая у самой границы
			# (кадр внутри порога — кадр снаружи), при жёстком сбросе никогда
			# не набирала таймер и каталась за ограждением бесконечно.
			_offtrack_time[i] = maxf(0.0, _offtrack_time[i] - delta * 2.0)

		# Переворот считаем, только когда машина уже легла на землю:
		# в полёте её может кувыркать, это не повод для возврата.
		if car.global_transform.basis.y.dot(Vector3.UP) < FLIP_DOT \
				and car.is_near_ground() \
				and absf(car.linear_velocity.y) < 2.5:
			_flip_time[i] += delta
			if reason == "":
				reason = Loc.t("Перевернулся!")
				left = FLIP_WAIT - _flip_time[i]
			if _flip_time[i] >= FLIP_WAIT:
				_respawn_car(i)
				continue
		else:
			_flip_time[i] = 0.0

		# Застревание: гонка идёт, а машина почти стоит.
		# (До отсчёта «GO!» все стоят на решётке — это не застревание.)
		if car.controls_enabled and car.linear_velocity.length() < STALL_SPEED:
			_stall_time[i] += delta
			if reason == "":
				reason = Loc.t("Застрял!")
				left = STALL_WAIT - _stall_time[i]
			if _stall_time[i] >= STALL_WAIT:
				_respawn_car(i)
				continue
		else:
			_stall_time[i] = 0.0

		# Плашку показываем только у СВОЕЙ машины; у сервера HUD нет вовсе.
		if _warn_panel and i == _my_index():
			if reason == "":
				_warn_panel.visible = false
			else:
				_warn_label.text = Loc.t("%s Возврат через %d…") \
						% [reason, maxi(1, ceili(left))]
				_warn_panel.visible = true


## Вид трассы этого заезда. Оффлайн выбирает гараж (случайно, см.
## CarSelect._start_race); тесты, грузящие Main напрямую, ничего не
## выбирают и получают классику — регрессия детерминирована. По сети вид
## диктует СЕРВЕР: выбирает случайно на каждый заезд (сцена перезапускается
## между заездами) и шлёт клиентам _rx_track. Ключ `--track=<вид>`
## фиксирует выбор для локальной игры и серверных стендов.
func _pick_track_kind() -> String:
	if Net.is_client():
		if TrackBuilder.KINDS.has(GameState.track_kind):
			return GameState.track_kind
		return TrackBuilder.KIND_GRASS
	for a: String in OS.get_cmdline_user_args():
		if a.begins_with("--track="):
			var forced := a.trim_prefix("--track=")
			if TrackBuilder.KINDS.has(forced):
				return forced
	if Net.is_server():
		return TrackBuilder.pick_random_kind()
	if TrackBuilder.KINDS.has(GameState.track_kind):
		return GameState.track_kind
	return TrackBuilder.KIND_GRASS


func _setup_environment() -> void:
	if Net.is_server():
		return   # см. _set_car_model: сервер без косметики
	# Ночной город (неон) — своё окружение: луна вместо солнца, тёмное
	# небо с городским заревом у горизонта и glow, от которого светятся
	# все эмиссивные материалы (трубки на стенах, окна зданий, вывески).
	# Космос — звёздная панорама вместо градиентного неба, тот же glow.
	var neon := _track_kind == TrackBuilder.KIND_NEON
	var space := _track_kind == TrackBuilder.KIND_SPACE
	var snow := _track_kind == TrackBuilder.KIND_SNOW
	var district := _track_kind == TrackBuilder.KIND_DISTRICT
	var sun := DirectionalLight3D.new()
	sun.rotation_degrees = TrackBuilder.sun_rotation_deg(_track_kind)
	sun.shadow_enabled = GameState.gfx_shadows()   # браузер и НИЗКАЯ: без теней
	if neon or space:
		# Тёмные трассы (05.10, просьба игрока): полотно, борта и машины
		# освещены ОБЫЧНЫМ светом, как днём, — тёмными остаются только небо и
		# окружение (город, пустыри, планеты). Раньше вся сцена сидела под
		# тусклой луной, и без лучей фар (НИЗКАЯ графика, браузер) машин было
		# не разглядеть. Свет на сцену один; окружение темнит не свет, а его
		# материалы (TrackBuilder.darken): слои света light_cull_mask у
		# направленных источников в gl_compatibility (телефон, браузер) не
		# работают — проверено снимком.
		sun.light_energy = 1.1
		sun.light_color = Color(0.9, 0.93, 1.0)
	elif snow:
		# Зима: низкое белёсое солнце сквозь пасмурную дымку, тени мягче
		# (угол — в TrackBuilder.sun_rotation_deg).
		sun.light_energy = 0.95
		sun.light_color = Color(0.93, 0.95, 1.0)
	elif district:
		sun.light_energy = 0.7
		sun.light_color = Color(0.88, 0.91, 0.96)
	else:
		sun.light_energy = 1.2
	add_child(sun)

	var env := WorldEnvironment.new()
	var e := Environment.new()
	var sky := Sky.new()
	if space:
		# Космос: панорама звёздного неба, печётся кодом (см. _space_sky).
		sky.sky_material = _space_sky()
	else:
		# Голубое градиентное небо (мультяшный день — под стать декору
		# трассы); ночью — чёрный верх и багровое зарево у горизонта.
		var sky_mat := ProceduralSkyMaterial.new()
		if neon:
			sky_mat.sky_top_color = Color(0.01, 0.02, 0.06)
			sky_mat.sky_horizon_color = Color(0.17, 0.07, 0.22)
			sky_mat.ground_horizon_color = Color(0.17, 0.07, 0.22)
			sky_mat.ground_bottom_color = Color(0.02, 0.02, 0.04)
		elif snow:
			# Зима: пасмурное серо-голубое небо, белёсый горизонт, низ в
			# тон снега.
			sky_mat.sky_top_color = Color(0.50, 0.60, 0.76)
			sky_mat.sky_horizon_color = Color(0.84, 0.87, 0.92)
			sky_mat.ground_horizon_color = Color(0.84, 0.87, 0.92)
			sky_mat.ground_bottom_color = Color(0.80, 0.83, 0.88)
		elif district:
			sky_mat.sky_top_color = Color(0.32, 0.36, 0.42)
			sky_mat.sky_horizon_color = Color(0.60, 0.62, 0.64)
			sky_mat.ground_horizon_color = sky_mat.sky_horizon_color
			sky_mat.ground_bottom_color = Color(0.39, 0.38, 0.35)
		else:
			sky_mat.sky_top_color = Color(0.3, 0.55, 0.87)
			sky_mat.sky_horizon_color = Color(0.74, 0.85, 0.95)
			sky_mat.ground_horizon_color = Color(0.74, 0.85, 0.95)
			# Низ скайбокса — в тон земли: трава или песок пустыни.
			sky_mat.ground_bottom_color = Color(0.52, 0.44, 0.28) \
					if _track_kind == TrackBuilder.KIND_SAND \
					else Color(0.28, 0.4, 0.24)
		sky_mat.sun_angle_max = 15.0
		sky.sky_material = sky_mat
	e.background_mode = Environment.BG_SKY
	e.sky = sky
	e.ambient_light_source = Environment.AMBIENT_SOURCE_COLOR
	if neon or space:
		# Приподнятый ambient: темнота читается, но машины не тонут в
		# черноте (аркада важнее реализма). Glow зажигает всё эмиссивное:
		# трубки на стенах, вывески, планеты, звёзды.
		e.ambient_light_color = Color(0.38, 0.42, 0.62) if neon \
				else Color(0.42, 0.44, 0.6)
		e.ambient_light_energy = 0.55
		e.glow_enabled = true
		e.glow_intensity = 0.7
		e.glow_bloom = 0.05
		e.glow_hdr_threshold = 1.0
	elif snow:
		# Зима: свет от снега — ambient ярче и голубее, тени не чёрные.
		e.ambient_light_color = Color(0.72, 0.76, 0.86)
		e.ambient_light_energy = 0.95
	elif district:
		e.ambient_light_color = Color(0.69, 0.72, 0.76)
		e.ambient_light_energy = 0.83
		# Пасмурность нарисована в окружении. Общий туман высветлял
		# машины перед камерой, тогда как фон его не принимал.
		e.fog_enabled = false
	else:
		e.ambient_light_color = Color(0.65, 0.67, 0.72)
		e.ambient_light_energy = 0.8
	env.environment = e
	add_child(env)


## Снегопад зимней трассы: хлопья сыплются в объёме над машиной игрока
## (эмиттер едет за ней в _process — см. _snowfall), падают медленно и
## чуть вбок. Картинка — та же снежинка, что у ледышки (FxKit.TEX_SNOW).
var _snowfall: CPUParticles3D = null


func _make_snowfall() -> CPUParticles3D:
	var fx := CPUParticles3D.new()
	fx.name = "Snowfall"
	fx.top_level = true
	fx.amount = 700
	fx.lifetime = 7.0
	fx.preprocess = 7.0          # к первому кадру снег уже идёт
	fx.local_coords = false
	fx.emission_shape = CPUParticles3D.EMISSION_SHAPE_BOX
	fx.emission_box_extents = Vector3(42.0, 1.5, 42.0)
	fx.direction = Vector3(0.25, -1.0, 0.1)
	fx.spread = 18.0
	fx.initial_velocity_min = 2.0
	fx.initial_velocity_max = 3.4
	fx.gravity = Vector3(0.0, -0.4, 0.0)
	fx.scale_amount_min = 0.25
	fx.scale_amount_max = 0.5
	var quad := QuadMesh.new()
	quad.size = Vector2.ONE
	fx.mesh = quad
	var mat := StandardMaterial3D.new()
	mat.albedo_texture = load(FxKit.TEX_SNOW)
	mat.transparency = BaseMaterial3D.TRANSPARENCY_ALPHA
	mat.shading_mode = BaseMaterial3D.SHADING_MODE_UNSHADED
	mat.billboard_mode = BaseMaterial3D.BILLBOARD_ENABLED
	# Без keep_scale биллборд отбрасывает масштаб частицы: scale_amount_*
	# не работал, и каждая снежинка рисовалась метровым квадом (жалоба
	# 15.09 «снежинки слишком большие» — правка scale ничего не меняла).
	mat.billboard_keep_scale = true
	mat.vertex_color_use_as_albedo = true
	mat.albedo_color = Color(1.0, 1.0, 1.0, 0.85)
	quad.material = mat
	return fx


## Звёздная панорама космической трассы: тёмный сине-фиолетовый градиент,
## полоса «млечного пути» по диагонали, туманности и ~900 звёзд. Печётся
## один раз при старте заезда, зерно фиксировано.
static var _space_sky_tex: ImageTexture = null


func _space_sky() -> PanoramaSkyMaterial:
	var mat := PanoramaSkyMaterial.new()
	# Панорама детерминирована (зерно фиксировано) — печём один раз на процесс.
	if _space_sky_tex != null:
		mat.panorama = _space_sky_tex
		return mat
	const W := 1024
	const H := 512
	var rng := RandomNumberGenerator.new()
	rng.seed = 20260901
	var img := Image.create(W, H, false, Image.FORMAT_RGB8)
	for py in H:
		# Вертикальный градиент: у зенита чернее, к «низу» чуть синее.
		var t := float(py) / H
		var base := Color(0.008 + 0.02 * t, 0.008 + 0.02 * t, 0.03 + 0.05 * t)
		# Строкой (fill_rect), а не по пикселю: полмиллиона set_pixel из
		# GDScript давали секунды фриза на каждой загрузке космоса.
		img.fill_rect(Rect2i(0, py, W, 1), base)
	# Млечный путь: широкая полоса звёздной пыли волной через всю панораму.
	for px in W:
		var mid := H * 0.5 + sin(float(px) / W * TAU + 1.3) * H * 0.14
		var half_w := H * 0.09
		for py in range(maxi(0, int(mid - half_w)), mini(H, int(mid + half_w))):
			var k := 1.0 - absf(py - mid) / half_w
			k = k * k * 0.10
			var c := img.get_pixel(px, py)
			img.set_pixel(px, py,
					Color(c.r + k * 0.9, c.g + k * 0.85, c.b + k))
	# Туманности: несколько мягких цветных пятен.
	for _n in 6:
		var cx := rng.randf_range(0, W)
		var cy := rng.randf_range(H * 0.2, H * 0.8)
		var r := rng.randf_range(30.0, 70.0)
		var tint := Color(0.12, 0.04, 0.18) if rng.randf() < 0.5 \
				else Color(0.04, 0.09, 0.18)
		for py in range(maxi(0, int(cy - r)), mini(H, int(cy + r))):
			for px in range(int(cx - r), int(cx + r)):
				var d := Vector2(px - cx, py - cy).length() / r
				if d >= 1.0:
					continue
				var k := (1.0 - d) * (1.0 - d)
				var wrapped := posmod(px, W)
				var c := img.get_pixel(wrapped, py)
				img.set_pixel(wrapped, py, Color(
						c.r + tint.r * k, c.g + tint.g * k, c.b + tint.b * k))
	# Звёзды.
	for _i in 900:
		var x := rng.randi_range(1, W - 2)
		var y := rng.randi_range(1, H - 2)
		var b := rng.randf_range(0.4, 1.0)
		var c := Color(b, b, b)
		var roll := rng.randf()
		if roll < 0.2:
			c = Color(b * 0.7, b * 0.85, b)
		elif roll < 0.35:
			c = Color(b, b * 0.9, b * 0.65)
		img.set_pixel(x, y, c)
		if rng.randf() < 0.1:
			var half := c * 0.5
			img.set_pixel(x + 1, y, half)
			img.set_pixel(x - 1, y, half)
			img.set_pixel(x, y + 1, half)
			img.set_pixel(x, y - 1, half)
	_space_sky_tex = ImageTexture.create_from_image(img)
	mat.panorama = _space_sky_tex
	return mat


## Запасной визуал: корпус + кабина из BoxMesh.
func _build_placeholder_visual(car: Car) -> void:
	var body := MeshInstance3D.new()
	var body_mesh := BoxMesh.new()
	body_mesh.size = Vector3(1.7, 0.6, 3.0)
	body.mesh = body_mesh
	body.position.y = 0.3
	var body_mat := StandardMaterial3D.new()
	body_mat.albedo_color = Color(0.15, 0.45, 0.9)
	body.material_override = body_mat
	car.add_child(body)

	var cabin := MeshInstance3D.new()
	var cabin_mesh := BoxMesh.new()
	cabin_mesh.size = Vector3(1.3, 0.45, 1.3)
	cabin.mesh = cabin_mesh
	cabin.position = Vector3(0, 0.8, 0.2)
	var cabin_mat := StandardMaterial3D.new()
	cabin_mat.albedo_color = Color(0.1, 0.1, 0.14)
	cabin.material_override = cabin_mat
	car.add_child(cabin)

	# «Нос» — визуальный маркер направления вперёд (-Z).
	var nose := MeshInstance3D.new()
	var nose_mesh := BoxMesh.new()
	nose_mesh.size = Vector3(0.6, 0.25, 0.5)
	nose.mesh = nose_mesh
	nose.position = Vector3(0, 0.45, -1.5)
	var nose_mat := StandardMaterial3D.new()
	nose_mat.albedo_color = Color(0.95, 0.8, 0.1)
	nose.material_override = nose_mat
	car.add_child(nose)


## Надпись Russo One (индустриальный гротеск, есть кириллица) с
## чернильной обводкой — базовая типографика «гаражного» стиля.
func _make_label(parent: Node, txt: String, font_size: int,
		color := Color.WHITE, outline := 0) -> Label:
	var l := Label.new()
	l.text = txt
	l.add_theme_font_size_override("font_size", font_size)
	if _ui_font:
		l.add_theme_font_override("font", _ui_font)
	l.add_theme_color_override("font_color", color)
	if outline > 0:
		l.add_theme_constant_override("outline_size", outline)
		l.add_theme_color_override("font_outline_color", UiKit.INK)
	parent.add_child(l)
	return l


func _setup_hud() -> void:
	var canvas := CanvasLayer.new()
	add_child(canvas)
	_hud_canvas = canvas
	_ui_font = UiKit.font()
	_slot_empty_tex = load("res://assets/ui/garage/slot_empty.png")

	# Скорость: белая эмалевая табличка, чернильные цифры, аварийная
	# полоска по нижней кромке (как SPEED-табличка референса).
	var speed_panel := UiKit.plate(canvas, "white", Vector2(16, 12),
			Vector2(190, 70))
	_speed_label = _make_label(speed_panel, "0", 40, UiKit.INK)
	_speed_label.position = Vector2(14, 4)
	_speed_label.size = Vector2(106, 54)
	_speed_label.horizontal_alignment = HORIZONTAL_ALIGNMENT_RIGHT
	var kmh := _make_label(speed_panel, Loc.t("КМ/Ч"), 14,
			Color(UiKit.INK.r, UiKit.INK.g, UiKit.INK.b, 0.7))
	kmh.position = Vector2(130, 30)
	UiKit.hazard(speed_panel, Vector2(10, 57), Vector2(170, 7), 0.95)

	# Круг — жёлтая эмаль, место — оранжевая (как Lap / 1st референса).
	var lap_panel := UiKit.plate(canvas, "yellow", Vector2(16, 90),
			Vector2(190, 44))
	_lap_label = _make_label(lap_panel, Loc.t("КРУГ 1/%d") % LAPS, 20, UiKit.INK)
	_lap_label.set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)
	_lap_label.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
	_lap_label.vertical_alignment = VERTICAL_ALIGNMENT_CENTER
	var pos_panel := UiKit.plate(canvas, "orange", Vector2(16, 142),
			Vector2(190, 44))
	_pos_label = _make_label(pos_panel, Loc.t("МЕСТО 1/4"), 20, Color.WHITE, 5)
	_pos_label.set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)
	_pos_label.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
	_pos_label.vertical_alignment = VERTICAL_ALIGNMENT_CENTER

	# Мини-карта в правом верхнем углу: стальная табличка, внутри контур
	# трассы. Панель привязана к ПРАВОМУ краю (anchor 1.0), чтобы не
	# уезжать при другом разрешении окна.
	var map_panel := UiKit.plate(canvas, "steel", Vector2.ZERO,
			Vector2(228, 158))
	map_panel.anchor_left = 1.0
	map_panel.anchor_right = 1.0
	map_panel.offset_left = -244
	map_panel.offset_right = -16
	map_panel.offset_top = 12
	map_panel.offset_bottom = 170
	_minimap = Minimap.new()
	_minimap.name = "Minimap"
	_minimap.set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)
	_minimap.offset_left = 8
	_minimap.offset_right = -8
	_minimap.offset_top = 8
	_minimap.offset_bottom = -8
	map_panel.add_child(_minimap)
	_minimap.setup(_track, _cars)
	_minimap.my_index = _my_index()

	# Слот оружия: пустой — стальной гекс EMPTY (нарезан из референса),
	# с оружием — его восьмиугольный значок на всю величину слота.
	_weapon_icon = TextureRect.new()
	# expand_mode СТРОГО до size: при дефолтном KEEP_SIZE присвоение size
	# клампится к размеру текстуры и слот выходит гигантским.
	_weapon_icon.expand_mode = TextureRect.EXPAND_IGNORE_SIZE
	_weapon_icon.stretch_mode = TextureRect.STRETCH_KEEP_ASPECT_CENTERED
	_weapon_icon.position = Vector2(24, 196)
	_weapon_icon.size = Vector2(96, 96)
	_weapon_icon.texture = _slot_empty_tex
	canvas.add_child(_weapon_icon)
	_weapon_name = _make_label(canvas, "", 14, UiKit.YELLOW, 4)
	_weapon_name.position = Vector2(0, 294)
	_weapon_name.size = Vector2(144, 22)
	_weapon_name.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER

	# Предупреждение (вылет/переворот/застрял) — красная табличка сверху.
	_warn_panel = UiKit.plate(canvas, "red", Vector2.ZERO, Vector2(440, 56))
	_warn_panel.anchor_left = 0.5
	_warn_panel.anchor_right = 0.5
	_warn_panel.offset_left = -220
	_warn_panel.offset_right = 220
	_warn_panel.offset_top = 84
	_warn_panel.offset_bottom = 140
	_warn_panel.visible = false
	# ВАЖНО: set_anchors_and_offsets_preset, не set_anchors_preset —
	# последний подгоняет offsets под ТЕКУЩИЙ размер контрола (лейбл
	# остаётся крошечным у левого верха), а нужен реальный full rect.
	_warn_label = _make_label(_warn_panel, "", 22, Color.WHITE, 6)
	_warn_label.set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)
	_warn_label.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
	_warn_label.vertical_alignment = VERTICAL_ALIGNMENT_CENTER

	# Отсчёт 3-2-1-GO: огромные цифры с «выпрыгиванием» (см. _pop_count).
	_count_label = _make_label(canvas, "", 130, UiKit.YELLOW, 18)
	_count_label.set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)
	_count_label.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
	_count_label.vertical_alignment = VERTICAL_ALIGNMENT_CENTER
	_count_label.visible = false

	# Финиш: стальная плита с шахматными лентами сверху и снизу.
	_finish_root = Control.new()
	_finish_root.set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)
	_finish_root.visible = false
	canvas.add_child(_finish_root)
	# Плита растёт с числом машин: под заголовком — ТАБЛИЦА МЕСТ (09.09,
	# вечер: кто каким финишировал, время гонки, лучший круг), ниже рекорды
	# трассы (круг и гонка), строки опыта и подсказка.
	var n_rows := _cars.size()
	var table_top := 88.0
	var row_h := 22.0
	# Под таблицей — тонкая черта, три плашки наград, полоса уровня и две
	# карточки рекордов; поля 40 px по бокам (содержимое 620 px).
	var blk_top := table_top + 22.0 + n_rows * row_h + 10.0
	var chips_top := blk_top + 12.0
	var bar_top := chips_top + 74.0 + 12.0     # группа наград с «▶ ×2» — 74
	var cards_top := bar_top + 22.0 + 12.0
	var plate_h := cards_top + 56.0 + 14.0 + 38.0
	var fin_plate := UiKit.plate(_finish_root, "steel", Vector2.ZERO,
			Vector2(700, plate_h), false)
	fin_plate.anchor_left = 0.5
	fin_plate.anchor_right = 0.5
	fin_plate.anchor_top = 0.5
	fin_plate.anchor_bottom = 0.5
	fin_plate.offset_left = -350
	fin_plate.offset_right = 350
	fin_plate.offset_top = -plate_h * 0.5 - 20.0
	fin_plate.offset_bottom = plate_h * 0.5 - 20.0
	UiKit.checker(fin_plate, Vector2(20, 14), Vector2(660, 24))
	UiKit.checker(fin_plate, Vector2(20, plate_h - 38.0), Vector2(660, 24))
	_finish_label = _make_label(fin_plate, "", 34, Color.WHITE, 8)
	_finish_label.anchor_left = 0.0
	_finish_label.anchor_right = 1.0
	_finish_label.offset_top = 40.0
	_finish_label.offset_bottom = 86.0
	_finish_label.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
	_finish_label.vertical_alignment = VERTICAL_ALIGNMENT_CENTER
	_build_results_table(fin_plate, table_top, row_h)
	_build_finish_summary(fin_plate, blk_top, chips_top, bar_top, cards_top)
	var finish_hint := _make_label(fin_plate, Loc.t("ENTER — В ГАРАЖ"), 16,
			Color(1, 1, 1, 0.8), 5)
	finish_hint.anchor_left = 0.0
	finish_hint.anchor_right = 1.0
	finish_hint.anchor_top = 1.0
	finish_hint.anchor_bottom = 1.0
	finish_hint.offset_top = 12
	finish_hint.offset_bottom = 40
	finish_hint.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER

	var help := Label.new()
	help.text = Loc.t("WASD — движение | Space — ручник | Shift — прыжок | E — оружие | R — на трассу | Esc — меню")
	help.set_anchors_preset(Control.PRESET_BOTTOM_WIDE)
	help.position = Vector2(20, -30)
	help.add_theme_font_size_override("font_size", 13)
	if _ui_font:
		help.add_theme_font_override("font", _ui_font)
	help.modulate = Color(1, 1, 1, 0.65)
	canvas.add_child(help)

	# Телефон: экранные кнопки (газ/тормоз слева, руль и бонус справа),
	# ✕ — левее мини-карты (её offset_left −244); строка клавиш ни к чему.
	if TouchControls.wanted():
		_touch = TouchControls.new(244.0)
		_touch.name = "Touch"
		add_child(_touch)
		help.visible = false
		# Подпись «В ГАРАЖ — кнопка внизу» убрана (22.09): внизу и так стоит
		# кнопка с той же надписью, подпись её дублировала.
		finish_hint.visible = false
		# Значок бонуса слева на телефоне лишний: тот же значок рисует
		# кнопка «БОНУС» справа (просьба 14.09). Подпись оружия остаётся —
		# по ней видно ступень («Ракета II») — и встаёт под «МЕСТО».
		_weapon_icon.visible = false
		_weapon_name.position = Vector2(0, 190)
		_weapon_name.size = Vector2(228, 22)

	# Всплывающие анонсы (двойные убийства, последний круг…) — поверх
	# всего HUD, но ПОД сетевым лобби.
	_announcer = Announcer.new()
	_announcer.name = "Announcer"
	canvas.add_child(_announcer)

	# Лента событий оружия («кто кого чем») — правый край, под мини-картой.
	_feed_box = VBoxContainer.new()
	_feed_box.anchor_left = 1.0
	_feed_box.anchor_right = 1.0
	_feed_box.offset_left = -336
	_feed_box.offset_right = -16
	_feed_box.offset_top = 182
	_feed_box.offset_bottom = 460
	_feed_box.alignment = BoxContainer.ALIGNMENT_BEGIN
	_feed_box.add_theme_constant_override("separation", 6)
	_feed_box.mouse_filter = Control.MOUSE_FILTER_IGNORE
	canvas.add_child(_feed_box)

	# Сетевое лобби — полноэкранный Control ПОВЕРХ всего HUD (добавлен
	# последним, поэтому рисуется сверху). Отдельной сценой лобби быть не
	# может: RPC адресуются по пути узла, клиент обязан сидеть в /root/Main
	# с самого рукопожатия (грабли №1 сетевой части).
	if Net.is_client():
		_lobby = Lobby.new()
		_lobby.name = "Lobby"
		canvas.add_child(_lobby)
		# Кнопки езды прячем сразу, а не первым _process: пока сцена
		# прогревается, он не идёт, и кнопки висели поверх лобби (05.10).
		if _touch:
			_touch.show_tap("", false)


# ════════════════════ СЕТЕВАЯ ЧАСТЬ ════════════════════
# Модель — выделенный сервер, но машины живых игроков КЛИЕНТ-АВТОРИТЕТНЫ:
# каждую считает её собственный клиент и шлёт серверу состояние
# (_rx_pstate), сервер ведёт её марионеткой и ретранслирует второму
# игроку. Ботов и всё оружие считает сервер. Прежняя схема («сервер
# считает всех, клиентскую копию мягко подтягивает») на реальном канале
# дёргала машину: серверное состояние отстаёт на пинг, подтяжка тянула
# назад каждый снимок, а невязка больше 5 м давала телепорт.
# Эффекты оружия по машине игрока сервер пересылает владельцу (_rx_fx) —
# физику толчка/разворота/телепорта применяет клиент.


## Сервер: подключился игрок — слот ему уже выдал Net, здесь переводим
## машину этого слота с бота на марионетку: физику считает клиент игрока
## и присылает состояние (_rx_pstate).
func _on_peer_joined(_id: int, slot: int) -> void:
	if slot < 0 or slot >= _cars.size():
		return
	var car := _cars[slot]
	# ЗАЕЗД НАЧАЛСЯ — вход закрыт (31.08). Кто не успел к лобби, машину в
	# чужой гонке НЕ получает: её и дальше ведёт бот, а игроку поднимают
	# ОТДЕЛЬНЫЙ заезд-комнату (см. _route_elsewhere). Прежние 25 секунд
	# «подсадки вместо бота» отменены: за них бот уезжал на сотни метров,
	# и подсевший появлялся далеко впереди уже играющих — они друг друга
	# даже не видели. Полумеры («сажать в хвост») тоже не годятся: гонка,
	# в которой ты начал с чужого места и с чужим кругом, — не твоя гонка.
	if _net_started:
		_late_slots[slot] = true
	else:
		_late_slots.erase(slot)
		car.net_make_puppet()
	_join_time[slot] = Time.get_ticks_msec() / 1000.0
	# О занятии слота сообщаем СРАЗУ, до всех ветвлений. Раньше это стояло в
	# конце, и когда второй игрок запускал заезд своим подключением, функция
	# выходила раньше отправки: у первого игрока метка живого соперника так и
	# не загоралась. Поймано двухклиентским прогоном теста.
	_rx_slot_taken.rpc(slot, true)
	if _net_started:
		_rx_lobby.rpc(_lobby_players(), 0)
		return
	# Слот теперь за человеком: из плана ботов вычёркиваем, а если бот в
	# нём уже «сидел» (свободных не осталось — Net._free_slot) — уступает.
	_bot_plan.erase(slot)
	if _bot_mask & (1 << slot):
		_set_bots(_bot_mask & ~(1 << slot))
	# Зашёл человек, пока лобби показывало ботов, — отменяем эту попытку
	# старта: слот отдаём ему, а не боту (см. _start_with_bots). Уже
	# «подключившиеся» боты остаются на местах.
	if _starting:
		_starting = false
		_start_gen += 1
	# Стартовать ЗДЕСЬ нельзя, даже если все слоты заняты: подключение —
	# это ENet-рукопожатие, а сцена у игрока может ещё грузиться (первый
	# вход = компиляция шейдеров). Старт — только когда все загрузились
	# (прислали hello), см. _maybe_start.
	# Первый игрок: даём LOBBY_WAIT секунд на то, чтобы подтянулись остальные,
	# и назначаем ботам моменты «подключения» (_plan_bots).
	if _lobby_wait < 0.0:
		_lobby_wait = _roll_lobby_wait()
		_plan_bots(_lobby_wait)
	# Пришёл ещё один — продлеваем ожидание до JOIN_GRACE, если оставалось
	# меньше. Друзья жмут «играть» не по секундомеру: один заходит на
	# двадцатой секунде чужого ожидания, и без продления заезд стартовал бы
	# у него под носом, а он подсел бы к идущей гонке.
	_lobby_wait = maxf(_lobby_wait, JOIN_GRACE)
	_rx_lobby.rpc(_lobby_players(), ceili(_lobby_wait))


## Сервер: игрок ушёл — его машину снова ведёт бот, гонка продолжается.
func _on_peer_left(_id: int, slot: int) -> void:
	if slot < 0 or slot >= _cars.size():
		return
	# Машину бросил живой игрок — возвращаем её боту. Иначе она зависла бы
	# марионеткой на последнем присланном состоянии навсегда.
	var car := _cars[slot]
	# Вышел из ИДУЩЕГО заезда, не доехав (Esc, обрыв связи, выброс за
	# бездействие) — до конца этого заезда в новый не пустим (22.09,
	# Rooms.mark_left; проверка — в _rx_hello). Опоздавшие и ждущие
	# следующего заезда не ехали — их не касается.
	if _net_started and not _finished and _hello_done.has(slot) \
			and not _late_slots.has(slot) and not _finish_order.has(slot):
		var who := str(_uid_of_slot.get(slot, ""))
		if who != "":
			var left := _race_time_left()
			Rooms.mark_left(who, Net.port,
					Time.get_unix_time_from_system() + left)
			print("[net] слот %d вышел из идущего заезда — вход закрыт на ~%d с"
					% [slot, int(left)])
	_uid_of_slot.erase(slot)
	_idle_pos.erase(slot)
	_idle_since.erase(slot)
	car.net_make_local()
	_hello_done.erase(slot)
	_ready_done.erase(slot)
	_join_time.erase(slot)
	_late_slots.erase(slot)
	var pid: String = str(_party_of_slot.get(slot, ""))
	_party_of_slot.erase(slot)
	# Ушёл последний член команды — забываем её целиком, вместе с секундой
	# первого прибытия. Иначе (14.09) команда, съезжавшаяся третьим заходом
	# за минуту (два раза разбежались из лобби, не стартовав), приносила с
	# собой СТАРУЮ отметку, PARTY_GRACE оказывался «давно вышедшим», и заезд
	# уезжал через LOBBY_WAIT без третьего — того унесло в отдельную комнату.
	if pid != "" and _party_seen(pid) == 0:
		_party_size.erase(pid)
		_party_first.erase(pid)
	# Старт мог ждать ушедшего товарища — пусть _maybe_start пересчитает.
	_loading_told = false
	# До старта слот снова ждёт человека — боту свежий ник (имя ушедшего не
	# зомбируем: он может тут же перезайти). ВО ВРЕМЯ заезда имя не трогаем:
	# бот доигрывает под именем ушедшего, и для остальных этот «игрок»
	# просто продолжает ехать — боты неотличимы от людей (01.09).
	if not _net_started and slot < _names.size():
		_names[slot] = PlayerNames.pick_one(_names)
		_rx_names.rpc(_names)
	_rx_slot_taken.rpc(slot, false)
	# Остальные ждут в лобби — освободившийся слот вскоре «займёт» бот,
	# как будто зашёл кто-то другой (_tick_bot_plan).
	if not _net_started and not Net.slot_of_peer.is_empty():
		_bot_plan[slot] = _lobby_clock \
				+ _bot_rng.randf_range(BOT_REJOIN_MIN, BOT_REJOIN_MAX)
	_rx_lobby.rpc(_lobby_players(), maxi(ceili(_lobby_wait), 0))
	# Ушли все — заезд некому доигрывать. Перезапускаем трассу, чтобы
	# следующая пара получила чистую гонку, а не догоняла ботов.
	if Net.slot_of_peer.is_empty() and _net_started:
		print("[net] игроков не осталось, перезапуск трассы")
		get_tree().reload_current_scene()
		return
	# Ушёл последний, а гонка ещё не начиналась: ожидание лобби ОБНУЛЯЕМ.
	# Иначе оно дотикивало в пустоту и сервер начинал заезд, в котором нет
	# ни одного человека (в логе VDS — «старт заезда, игроков: 0»); зашедший
	# следом игрок подсаживался к этой ничьей гонке вместо своей новой.
	if Net.slot_of_peer.is_empty():
		_lobby_wait = -1.0
		_want_start = false
		_loading_told = false
		# Лобби опустело — боты «расходятся»: следующему игроку они снова
		# будут подключаться по одному.
		_bot_plan.clear()
		_lobby_clock = 0.0
		_set_bots(0)
		# Ушёл ВО ВРЕМЯ показа ботов (BOTS_SHOW) — отменяем и эту попытку
		# старта, как _on_peer_joined отменяет её при входе. Без этого await
		# в _start_with_bots дотикивал и заезд стартовал ПУСТЫМ (VDS 27.08
		# 13:52:30: «старт заезда, игроков: 0» — и зашедший через полминуты
		# игрок был выслан «опоздавшим» в комнату вместо своей новой гонки).
		if _starting:
			_starting = false
			_start_gen += 1
		return
	# Может, ждали загрузку именно ушедшего — тогда старт освободился.
	_maybe_start()


## Связь с сервером пропала посреди заезда (сервер умер, канал упал) —
## классика сетевых игр: без обработки клиент навсегда оставался бы с
## замершими марионетками. Говорим прямо и возвращаемся в гараж.
## После финиша не дёргаемся: результат уже на экране, Enter — в гараж.
func _on_net_lost() -> void:
	if _net_lost or _kicked or _finished or _my_finished \
			or not is_inside_tree():
		return
	_net_lost = true
	print("[net] связь с сервером потеряна — возвращаемся в гараж")
	if _car != null:
		_car.controls_enabled = false
	if _lobby:
		_lobby.set_status(Loc.t("Связь с сервером потеряна.\nВозвращаемся в гараж…"))
		_lobby.show_screen()
	await get_tree().create_timer(3.0).timeout
	if is_inside_tree():
		Net.leave()
		get_tree().change_scene_to_file("res://scenes/CarSelect.tscn")


## После заезда сервер перезапускает сцену: следующие игроки должны
## получить чистую гонку, а не доехавшие машины на финишной прямой.
## Клиентам командуем перезапуститься ТОЖЕ (_rx_reset): раньше их сцена
## оставалась старой, и когда сервер начинал новый заезд, приехавший отсчёт
## включал управление финишировавшему игроку — он ехал дальше прямо с
## баннером «ФИНИШ» на экране.
func _reset_server_after_race() -> void:
	# POST_RACE_HOLD (было 8 с): участники успевают прочитать таблицу мест
	# по сети; по _rx_reset они отсоединяются (_detach_after_race) и в
	# следующий заезд не садятся — он начнётся только с теми, кто зайдёт
	# из гаража заново (просьба 09.09).
	await get_tree().create_timer(POST_RACE_HOLD).timeout
	if is_inside_tree():
		print("[net] заезд окончен, перезапуск трассы")
		_rx_reset.rpc()
		get_tree().reload_current_scene()


## Представиться серверу и ЖДАТЬ ОТВЕТА, повторяя запрос.
## Один выстрел ненадёжен: сервер перезапускает сцену после каждого заезда
## (8 секунд), и hello, посланный в этот момент, адресуется узлу /root/Main,
## которого прямо сейчас нет — RPC молча пропадает, а клиент навсегда
## остаётся с чужими машинами-марионетками и без своей. Ровно так и вышло
## при проверке: подключился сразу после чужого финиша — и завис.
func _say_hello() -> void:
	for attempt in 12:
		# −1 «ещё не выдан» — повторяем; −2 «сервер отказал» — уже нет.
		if Net.my_slot != -1 or not Net.is_client():
			return
		_rx_hello.rpc_id(1, GameState.selected_car_id, Net.PROTOCOL,
				Net.want_size, GameState.display_name(),
				GameState.weapon_steps(), Net.party_id, Net.party_size,
				GameState.uid)
		await get_tree().create_timer(1.0).timeout
		if not is_inside_tree():
			return
	if Net.my_slot < 0 and _lobby:
		_lobby.set_status(Lobby.with_exit_hint(Loc.t("Сервер не выдал слот.\nВозможно, версии игры различаются — обновите игру.")))
		_lobby.show_screen()


## Загрузились ли ВСЕ подключённые игроки. «Загрузился» — это ДВА шага:
## прислал hello (сцена построена) и прислал ready (сцена уже на экране,
## см. _ready_done). Подключённый, но молчащий дольше HELLO_GRACE (старый
## клиент, зависшая загрузка), перестаёт блокировать старт — иначе он
## держал бы всех вечно.
func _all_loaded() -> bool:
	var now := Time.get_ticks_msec() / 1000.0
	# Команда друзей ещё не в сборе — молчащий пир, скорее всего, её член
	# с медленным телефоном (первый вход — компиляция шейдеров): ждём его
	# дольше, столько же, сколько саму команду (PARTY_GRACE).
	var grace := PARTY_GRACE if _party_missing() else HELLO_GRACE
	for slot: int in Net.slot_of_peer.values():
		if _hello_done.has(slot) and _ready_done.has(slot):
			continue
		if now - float(_join_time.get(slot, now)) < grace:
			return false
	return true


## Единственная точка решения о старте: старт запрошен (все слоты заняты,
## Пробел или таймаут лобби) И все подключённые загрузились — поехали.
## Так вход из лобби в гонку синхронный: никто не стартует, пока у
## кого-то ещё крутится загрузка.
func _maybe_start() -> void:
	if not Net.is_server() or _net_started or _starting:
		return
	# Заезд без единого человека не нужен НИКОМУ: он жжёт процессор VDS и,
	# главное, зашедший игрок попадал не в свою новую гонку, а в чужую,
	# идущую уже вторую минуту. Пустой сервер просто ждёт первого игрока.
	if Net.slot_of_peer.is_empty():
		_want_start = false
		_lobby_wait = -1.0
		return
	var full := Net.slot_of_peer.size() >= Net.race_size
	if not (_want_start or full):
		return
	# Команда друзей ещё не в сборе (Social, 09.09): её члены подключаются
	# по одному, и без этой паузы заезд уезжал бы с первым из них. Ждём,
	# пока есть место и не вышел PARTY_GRACE.
	if not full and _party_waiting():
		if not _loading_told:
			_loading_told = true
			_rx_lobby.rpc(_lobby_players(), -2)
		return
	if _all_loaded():
		_lobby_wait = -1.0
		_start_with_bots()
	elif not _loading_told:
		# Ждём загрузку: скажем игрокам, чего именно ждём (secs = −1).
		# Один раз, не каждый тик — _tick_lobby зовёт нас каждый кадр.
		_loading_told = true
		_rx_lobby.rpc(_lobby_players(), -1)


## Сервер: hello от члена команды друзей — запоминаем, кого ждём (см.
## _party_waiting). Отдельной функцией: её зовёт стенд TestPartyRegather
## (у него нет настоящих пиров).
func _note_party(slot: int, pid: String, party_size: int) -> void:
	# Секунда ПЕРВОГО прибытия — от первого члена ТЕКУЩЕГО сбора: если в
	# лобби никого из этой команды нет, сбор начинается заново (страховка к
	# чистке в _on_peer_left — та же команда может вернуться после того, как
	# разбежалась, не стартовав, и срок ей положен полный).
	if _party_seen(pid) == 0 or not _party_size.has(pid):
		_party_first[pid] = Time.get_ticks_msec() / 1000.0
	_party_of_slot[slot] = pid
	_party_size[pid] = clampi(party_size, 1, Net.race_size)
	_loading_told = false
	print("[net] hello: слот %d, команда %s (%d чел.), t=%.1f"
			% [slot, pid, party_size, Time.get_ticks_msec() / 1000.0])


## Сервер: есть ли команда друзей, которая ещё не съехалась (hello с id
## команды пришёл не от всех её членов), и не вышел ли срок ожидания.
func _party_waiting() -> bool:
	var now := Time.get_ticks_msec() / 1000.0
	for pid: String in _party_size:
		if _party_seen(pid) < int(_party_size[pid]) \
				and now - float(_party_first.get(pid, now)) < PARTY_GRACE:
			return true
	return false


## Сервер: есть ли команда, от которой hello пришёл не от всех (без учёта
## срока) — по ней _all_loaded ждёт молчащих пиров дольше.
func _party_missing() -> bool:
	for pid: String in _party_size:
		if _party_seen(pid) < int(_party_size[pid]):
			return true
	return false


## Сервер: сколько членов команды pid сейчас в лобби (прислали hello и
## всё ещё подключены).
func _party_seen(pid: String) -> int:
	var seen := 0
	for sl: int in _party_of_slot:
		if _party_of_slot[sl] == pid and Net.slot_of_peer.values().has(sl):
			seen += 1
	return seen


func _start_net_race() -> void:
	if _net_started:
		return
	# Последний рубеж от пустого заезда: к этой точке ведут и таймер лобби,
	# и хвост await в _start_with_bots — где бы ни прозевали уход последнего
	# игрока, без людей не стартуем (см. _on_peer_left).
	if Net.slot_of_peer.is_empty():
		_want_start = false
		print("[net] старт отменён: игроков не осталось")
		return
	_net_started = true
	_race_humans = Net.slot_of_peer.size()
	_apply_bot_level()
	print("[net] старт заезда, игроков: %d" % Net.slot_of_peer.size())
	_countdown()


## Сервер: уровень сложности ботов заезда — среднее по живым игрокам
## (BotSkill, по именам из hello) — и «класс» каждому боту под него.
func _apply_bot_level() -> void:
	var names := PackedStringArray()
	for sl: int in Net.slot_of_peer.values():
		if sl < _names.size():
			names.append(_names[sl])
	_bot_level = BotSkill.mean_level(names)
	var skill := BotSkill.skill_range(_bot_level)
	for sl in _cars.size():
		if Net.slot_of_peer.values().has(sl):
			continue
		_cars[sl].ai_skill = _bot_rng.randf_range(skill.x, skill.y)
	if _bot_level > 0.0:
		print("[боты] уровень сложности %.2f (класс %.2f..%.2f) для %s"
				% [_bot_level, skill.x, skill.y, ", ".join(names)])


## Живых игроков хватило не на все слоты — свободные берут боты. Прежде
## чем начинать отсчёт, показываем это в лобби: слот перестаёт быть «ждём
## игрока…» и становится ботом с его машиной. Пауза BOTS_SHOW — чтобы
## игрок успел разглядеть, с кем едет (отсчёт лобби уже прячет). Обычно
## боты к этому моменту уже «подключились» по одному (_tick_bot_plan), и
## тогда пауза короткая — только на «Все в сборе — поехали!».
func _start_with_bots() -> void:
	if _net_started or _starting:
		return
	var bot_mask := ~_taken_mask() & ((1 << Net.race_size) - 1)
	if bot_mask == 0:
		_start_net_race()
		return
	_starting = true
	_start_gen += 1
	var gen := _start_gen
	var fresh := bot_mask & ~_bot_mask
	_bot_plan.clear()
	print("[net] свободные слоты заняли боты (маска %d, новых %d)"
			% [bot_mask, fresh])
	_set_bots(bot_mask)
	_rx_lobby.rpc(_lobby_players(), 0)
	await get_tree().create_timer(BOTS_SHOW if fresh != 0
			else BOTS_SHOW_SHORT).timeout
	# Успел зайти живой игрок — попытка отменена (см. _on_peer_joined):
	# человек лучше бота, ждём его загрузку и стартуем заново.
	if not is_inside_tree() or gen != _start_gen:
		return
	_starting = false
	_start_net_race()


## Сервер: случайный срок ожидания лобби (см. LOBBY_WAIT_MAX).
func _roll_lobby_wait() -> float:
	if Net.uses_ws():
		return _bot_rng.randf_range(LOBBY_WAIT_WS, LOBBY_WAIT_WS_MAX)
	return _bot_rng.randf_range(LOBBY_WAIT, LOBBY_WAIT_MAX)


## Сервер: случайный остаток живого лобби после готовности игрока.
func _roll_ready_show() -> float:
	return _bot_rng.randf_range(READY_SHOW, READY_SHOW_MAX)


## Сервер: назначить каждому свободному слоту момент «подключения» бота
## в окне BOT_FIRST..span−BOT_TAIL от начала хода часов _lobby_clock (см.
## BOT_FIRST/BOT_TAIL/BOT_GAP). Порядок слотов случайный.
func _plan_bots(span: float) -> void:
	_bot_plan.clear()
	_lobby_clock = 0.0
	var free: Array[int] = []
	var taken := _taken_mask()
	for s in Net.race_size:
		if (taken & (1 << s)) == 0:
			free.append(s)
	if free.is_empty():
		return
	for i in range(free.size() - 1, 0, -1):
		var j := _bot_rng.randi_range(0, i)
		var t := free[i]
		free[i] = free[j]
		free[j] = t
	var last := maxf(span - BOT_TAIL, BOT_FIRST + BOT_GAP)
	var times: Array[float] = []
	for s in free:
		times.append(_bot_rng.randf_range(BOT_FIRST, last))
	times.sort()
	# Не чаще BOT_GAP: два «подключения» в один кадр выдают ботов.
	for i in range(1, times.size()):
		times[i] = maxf(times[i], times[i - 1] + BOT_GAP)
	for i in free.size():
		_bot_plan[free[i]] = times[i]
	print("[net] план ботов: %s" % str(_bot_plan))


## Сервер: пришло время — бот «подключается» в свой слот (лобби у клиентов
## зажигает его ник и машину, счёт игроков растёт).
func _tick_bot_plan(delta: float) -> void:
	_lobby_clock += delta
	if _bot_plan.is_empty():
		return
	var mask := _bot_mask
	var taken := _taken_mask()
	for s: int in _bot_plan.keys():
		if float(_bot_plan[s]) > _lobby_clock:
			continue
		_bot_plan.erase(s)
		if (taken & (1 << s)) == 0:
			mask |= 1 << s
	if mask != _bot_mask:
		_set_bots(mask)
		_rx_lobby.rpc(_lobby_players(), maxi(ceili(_lobby_wait), 0))


## Сервер: маска ботов в лобби — себе, в Net (для раздачи слотов) и клиентам.
func _set_bots(mask: int) -> void:
	_bot_mask = mask
	Net.bot_mask = mask
	_rx_bots.rpc(mask)


## Сервер: «игроков в лобби» для статуса — живые плюс уже подключившиеся
## боты (бот неотличим от игрока — 01.09).
func _lobby_players() -> int:
	var n := Net.slot_of_peer.size()
	var m := _bot_mask
	while m != 0:
		n += m & 1
		m >>= 1
	return n


## Сервер: раз в 1/SNAP_HZ рассылаем состояние всех машин.
func _server_tick(delta: float) -> void:
	_tick_lobby(delta)
	# Автовозврат машин — в физике: ровный шаг, и не крутится с частотой
	# незакапанного цикла headless-процесса, как было из _process.
	_check_recovery(delta)
	# Визитка в реестре заездов (Rooms): раз в секунду сообщаем, сколько
	# у нас игроков и есть ли место новому, — по ней ворота и комнаты
	# перенаправляют лишних игроков (_route_elsewhere).
	_card_accum += delta
	if _card_accum >= 1.0:
		_card_accum = 0.0
		Rooms.write_card(Net.port, Net.slot_of_peer.size(), _joinable_here(),
				maxi(0, Net.race_size - Net.slot_of_peer.size())
				if not _net_started else 0)
		# Заодно хороним завершившиеся процессы комнат (у комнат список пуст).
		Rooms.reap_children()
		# И выбрасываем простоявших IDLE_KICK с (22.09).
		_tick_idle_kick()
	# Пустая комната без гонки живёт не вечно: погасла — память свободна.
	if Net.is_room:
		if Net.slot_of_peer.is_empty() and not _net_started:
			_room_idle += delta
			if _room_idle > ROOM_IDLE_EXIT:
				print("[rooms] комната на порту %d пуста %d с — гасимся"
						% [Net.port, int(ROOM_IDLE_EXIT)])
				Rooms.remove_card(Net.port)
				get_tree().quit()
				return
		else:
			_room_idle = 0.0
	_snap_accum += delta
	if _snap_accum < 1.0 / SNAP_HZ:
		return
	_snap_accum = 0.0
	var packed := _pack_state()
	# Снимки — только тем, чья сцена уже стоит (прислали hello). Пир,
	# который подключился и ещё строит сцену, на каждый снимок (SNAP_HZ в
	# секунду) печатал у себя ошибку «Node not found: Main» с трассой —
	# у стенда (10.09) сцена третьего члена команды из-за этого строилась
	# 40 с вместо 1.5, он пропускал HELLO_GRACE и попадал в уже идущий
	# заезд под ботовским ником; на телефоне то же, только медленнее.
	for pid: int in Net.slot_of_peer:
		if _hello_done.has(Net.slot_of_peer[pid]):
			_rx_state.rpc_id(pid, packed[0], packed[1], packed[2])


## Ожидание остальных игроков. Истекло — стартуем «по старинке»: свободные
## слоты так и остаются за ботами (см. _spawn_cars), и заезд ничем не хуже
## одиночного. Подсевший позже игрок просто заберёт машину у бота.
func _tick_lobby(delta: float) -> void:
	if _net_started or _starting:
		return
	# Часы лобби СТОЯТ, пока ни у кого из подключённых сцена не на экране
	# (21.09): в браузере заезд грузится 5–15 с одним кадром, и раньше
	# LOBBY_WAIT с приходом ботов целиком сгорали за это время — игрок видел
	# зависший гараж и сразу отсчёт. Молчуна отпускает HELLO_GRACE.
	var nobody_ready := _ready_done.is_empty() \
			and not Net.slot_of_peer.is_empty() and not _all_loaded()
	# Веб-ворота: сами часы идут уже с первого hello (см. LOBBY_WAIT_WS), стоит
	# только приход ботов — его игрок должен видеть живым экраном.
	if nobody_ready and (not Net.uses_ws() or _hello_done.is_empty()):
		return
	# Боты «подключаются» по своему плану, пока лобби открыто (и пока
	# ждём чью-то загрузку тоже).
	if not nobody_ready:
		_tick_bot_plan(delta)
	# Старт уже запрошен, но кто-то ещё грузится — проверяем каждый тик:
	# hello может прийти в любой момент, а молчуна отпустит HELLO_GRACE.
	if _want_start:
		_maybe_start()
		return
	if _lobby_wait < 0.0:
		return
	var before := ceili(_lobby_wait)
	_lobby_wait -= delta
	if _lobby_wait <= 0.0:
		_lobby_wait = -1.0
		print("[net] остальных не дождались — запрашиваем старт")
		_want_start = true
		_want_by_timer = true
		_maybe_start()
	elif ceili(_lobby_wait) != before:
		_rx_lobby.rpc(_lobby_players(), ceili(_lobby_wait))


## Клиент: каждый кадр физики шлёт серверу СОСТОЯНИЕ своей машины — она
## клиент-авторитетна, физика (и прыжок, и руль) целиком локальная, сеть
## её не трогает вовсе. Состояние идёт НЕнадёжным пакетом (потерянный кадр
## перекроет следующий), выстрел — надёжным: его не восстановить.
func _client_tick(_delta: float) -> void:
	if Net.my_slot < 0 or _car == null \
			or _car.net_role != Car.NetRole.OWNED:
		return
	var p := _car.global_position
	var q := _car.global_transform.basis.get_rotation_quaternion()
	var v := _car.linear_velocity
	# Испорченное состояние (NaN после дикого удара) не шлём вовсе —
	# страховка в _check_recovery вернёт машину, а сервер не отравится.
	if not (p.is_finite() and v.is_finite()):
		return
	# 11-е число — наш тик физики: по этим меткам буферы других клиентов
	# восстанавливают РОВНУЮ шкалу нашей машины (см. net_apply_snapshot;
	# протокол 9). 12-е — остаток заморозки (протокол 12): дебаф заразен
	# при касании, и подхватываем мы его ЗДЕСЬ, у себя (машина
	# клиент-авторитетна). Не доложишь — сервер о нашей «синеве» не узнает,
	# и дальше по цепочке она не пойдёт.
	# 13-е — НАШЕ ОТСТАВАНИЕ КАРТИНКИ (протокол 13): по нему сервер
	# отматывает цели, когда мы стреляем, — мы целились в то, что видели.
	# Раньше лазер отматывал на глазок 0.4 c, а снаряды не отматывались
	# вовсе и «пролетали сквозь». Буфер теперь адаптивный (60-350 мс), так
	# что догадка не годится — шлём измеренное.
	# 08.09 (протокол 19): шлём не голый буфер, а Car.net_view_lag() —
	# буфер ПЛЮС дорога от сервера к нам МИНУС упреждение картинки. Голый
	# буфер был короче правды: отмотка недотягивала, и лазер, пущенный
	# ПЕРЕД соперником, всё равно его убивал.
	var cur := PackedFloat32Array([
			p.x, p.y, p.z, q.x, q.y, q.z, q.w, v.x, v.y, v.z,
			float((Engine.get_physics_frames() - _tick_base) % STAMP_WRAP),
			_car.freeze_left(),
			Car.net_view_lag()])
	# ИЗБЫТОЧНОСТЬ (протокол 18): к состоянию прикладываем ПРОШЛОЕ. Потери на
	# канале почти все одиночные (замер 28.08), и пропавший пакет теперь
	# восстанавливается из следующего — у сервера и, через историю снимка,
	# у остальных не остаётся дыры в записи нашей машины.
	_rx_pstate.rpc_id(1, cur + _pstate_prev)
	_pstate_prev = cur
	if not _car.controls_enabled:
		return
	if Input.is_action_just_pressed("fire") \
			or Input.is_action_just_pressed("drop"):
		_rx_press.rpc_id(1)
		# Картинку СВОЕГО выстрела рисуем сразу, не дожидаясь, пока просьба
		# слетает на сервер и событие вернётся (полный пинг: «нажал E, а
		# оружие сработало с задержкой» — жалоба 08.09; до этого так
		# предсказывался только лазер). Копия инертна (как у _rx_weapon_fx):
		# урон, толчки и трату оружия по-прежнему решает сервер, эхо
		# своего выстрела гасится в _rx_weapon_fx по kind и времени.
		var kind := _car.weapon
		if kind >= 0 and _car.alive:
			_car._haptic(35, 0.45)   # отдача выстрела — сразу, как и картинка
			var fwd := -_car.global_transform.basis.z
			fwd.y = 0.0
			if fwd.length_squared() > 1e-6:
				var fn := fwd.normalized()
				_spawn_weapon_visual(kind, _car.global_position, fn, _car,
						_car.wstep(kind))
				_fx_predicted_kind = kind
				_laser_predicted = Time.get_ticks_msec() / 1000.0
				# И жертвы лазера тоже предсказываем (04.09): кто стоит в
				# коридоре луча на МОЁМ экране — взрывается сразу, сервер
				# решает то же по отмотке к моей картине (Car._use_laser).
				if kind == Weapons.LASER:
					var from := _car.global_position
					for c in _cars:
						if c == _car or c.net_role != Car.NetRole.PUPPET:
							continue
						var to := c.visual_origin() - from
						to.y = 0.0
						var along := to.dot(fn)
						if along < 0.0 \
								or along > Car.laser_range_for(_car.wstep(kind)):
							continue
						if (to - fn * along).length() <= 1.6:
							c.net_predict_destroy()
				# И жертв магнита (09.09, «после магнита видимая задержка
				# где-то в секунду»): разряд, значок и рывок ко мне — сразу,
				# по моей картине; сервер решает то же (Car._use_magnet), а
				# запись довезёт настоящий рывок. Дальних (за MAGNET_NEAR
				# сервер тянет вдоль трассы, не по прямой) не дёргаем —
				# только разряд.
				if kind == Weapons.MAGNET:
					for c in _cars:
						if c == _car or c.net_role != Car.NetRole.PUPPET \
								or not c.alive or c.is_ghost():
							continue
						if c.is_shielded():
							c.shield_block_fx()
							continue
						var at := c.visual_origin()
						FxKit.lightning_burst(self, at + Vector3.UP * 0.9,
								Color(0.85, 0.4, 1.0), 4, 0.9)
						c.show_effect_icon(Weapons.MAGNET, 1.5)
						if at.distance_to(_car.global_position) < 18.0:
							c.net_predict_magnet_pull(_car.global_position)


## Снимок: на машину 11 float (позиция, кватернион, скорость, метка тика
## автора состояния — см. net_apply_snapshot) и 6 байт (место в гонке —
## протокол 13, щит — протокол 21) вслед за четырьмя исходными
## (оружие+1, живость с «призраком», значок эффекта+2, остаток заморозки
## в десятых секунды). Кватернион, а не базис: 4 числа вместо 9 и
## корректная интерполяция поворота.
func _pack_state() -> Array:
	var n := _cars.size()
	var xf := PackedFloat32Array()
	xf.resize(n * 11)
	var flags := PackedByteArray()
	# ИСТОРИЯ (протокол 18): вслед за текущим состоянием каждой машины едет
	# ПРОШЛОЕ — потерянный пакет восстанавливается из следующего, и дыра в
	# записи клиента закрывается настоящими данными, а не гаданием. Для
	# ботов это прошлый разосланный снимок, для марионеток — прошлое
	# состояние владельца (см. ниже). Метка < 0 — «истории нет».
	var hist := _xf_prev.duplicate()
	if hist.size() != n * 11:
		hist = PackedFloat32Array()
		hist.resize(n * 11)
		hist.fill(-1.0)
	for ci in n:
		var c: Car = _cars[ci]
		var q := c.global_transform.basis.get_rotation_quaternion()
		var p := c.global_position
		var v := c.linear_velocity
		# Машину живого игрока ретранслируем КАК ПРИСЛАЛ владелец (сырое
		# состояние) ВМЕСТЕ С ЕГО МЕТКОЙ ТИКА: по меткам буферы клиентов
		# строят ровную шкалу его машины. Без меток пробовано и то и другое:
		# тело серверной марионетки — двойное сглаживание (рывки), сырой
		# пакет — биение часов владельца и сервера (состояния в ретрансляции
		# то пропускаются, то дублируются), соперник-игрок дёргался даже на
		# локалхосте: 13.5%% против 3.5-6%% у ботов. Скорость — тоже из
		# пакета: у замороженной кинематики linear_velocity врёт.
		# Боту метка — тик самого сервера: его состояния и рождаются по
		# одному на тик.
		var stamp := float(STAMP_SERVER_BASE
				+ (Engine.get_physics_frames() - _tick_base) % STAMP_WRAP)
		if c.net_role == Car.NetRole.PUPPET and c._snap_seen:
			p = c._snap_pos
			q = c._snap_rot
			v = c._snap_vel
			stamp = maxf(c._snap_stamp, 0.0)
			# История марионетки — ПРОШЛОЕ состояние владельца, а не прошлый
			# снимок: два пакета владельца за один наш тик раньше давали
			# пропуск (пересылался только последний), теперь пропущенное
			# уезжает следом.
			if c._snap_prev_stamp >= 0.0:
				_put_state(hist, ci, c._snap_prev_pos, c._snap_prev_rot,
						c._snap_prev_vel, c._snap_prev_stamp)
		_put_state(xf, ci, p, q, v, stamp)
		flags.append(c.weapon + 1)
		# Бит 4 — дым из-под колёс (протокол 22): марионетке на клиенте
		# больше неоткуда его взять.
		# Бит 8 — след шин (09.09, «след от шин других машин нужно тоже
		# отображать»): тот же второй байт, старые клиенты бит не читают.
		flags.append((1 if c.alive else 0) | (2 if c.is_ghost() else 0)
				| (4 if c.smoke_bit() else 0) | (8 if c.skid_bit() else 0))
		# ДЕЙСТВУЮЩИЙ эффект, а не _status_shown: тот обновляется лишь при
		# живом Sprite3D, которого на выделенном сервере нет, — значок по
		# сети не видел никто (кодировка та же: <2 — «пусто», протокол цел).
		flags.append(c.status_icon_kind() + 2)
		# Заморозка (протокол 12). Без неё соперник синел и заражал только
		# на СВОЁМ экране: у марионетки _freeze_time не тикал ниоткуда, и
		# «друг подъехал вплотную к замороженному и не заморозился».
		# Десятые секунды, потолок 25.5 c — дебаф живёт 3 c.
		flags.append(clampi(roundi(c.freeze_left() * 10.0), 0, 255))
		# МЕСТО В ГОНКЕ (протокол 13). Клиент считать его сам НЕ МОЖЕТ без
		# вранья: свою машину он видит «сейчас», а чужие — с отставанием
		# буфера, и на равной борьбе КАЖДЫЙ видит себя впереди (жалоба
		# 28.08: «я еду первым, а на его экране — вторым»). У сервера все
		# положения одного времени, поэтому места раздаёт он.
		flags.append(clampi(_place_of(ci), 0, 255))
		# ЩИТ (протокол 21): уровень и остаток — по нему марионетка рисует
		# сферу нужного цвета и знает, что оружие о неё гаснет.
		flags.append(c.shield_byte())
	_xf_prev = xf
	return [xf, flags, hist]


## Записать состояние машины ci в упакованный массив (11 float, см. выше).
func _put_state(dst: PackedFloat32Array, ci: int, p: Vector3, q: Quaternion,
		v: Vector3, stamp: float) -> void:
	var o := ci * 11
	dst[o] = p.x
	dst[o + 1] = p.y
	dst[o + 2] = p.z
	dst[o + 3] = q.x
	dst[o + 4] = q.y
	dst[o + 5] = q.z
	dst[o + 6] = q.w
	dst[o + 7] = v.x
	dst[o + 8] = v.y
	dst[o + 9] = v.z
	dst[o + 10] = stamp


# ── клиент → сервер ──

@rpc("any_peer", "call_remote", "reliable")
func _rx_hello(car_id: String, proto: int, want_size := 4,
		pname := "", steps := PackedByteArray(), party := "",
		party_size := 0, uid := "") -> void:
	if not Net.is_server():
		return
	var id := multiplayer.get_remote_sender_id()
	# Проверка версии протокола — первым делом. Несовпадающие версии НЕ
	# играют: RPC с другой сигнатурой молча отбрасываются, и рассинхрон
	# выглядел бы как куча загадочных багов. Клиент со СТАРЫМ hello (один
	# аргумент) сюда даже не попадёт — его вызов отбросит сам Godot, и
	# после 12 попыток он увидит подсказку про версии в _say_hello.
	if proto != Net.PROTOCOL:
		print("[net] пир %d: протокол %d, наш %d — отказ" % [id, proto, Net.PROTOCOL])
		_rx_kick.rpc_id(id, "Версии игры не совпадают
(у сервера %d, у тебя %d). Обновите игру." % [Net.PROTOCOL, proto])
		# Рвём соединение с задержкой, чтобы сообщение успело дойти.
		# Гость (без слота) с чужой версией тоже отключается — раньше он
		# висел на соединении до самостоятельного выхода. Лямбда — на
		# автолоаде Net, а не на этой сцене: её могут перезагрузить раньше.
		get_tree().create_timer(0.5).timeout.connect(func() -> void:
			if Net.multiplayer.multiplayer_peer != null \
					and (Net.slot_of_peer.has(id) or Net.guests.has(id)):
				Net.multiplayer.multiplayer_peer.disconnect_peer(id))
		return
	var slot: int = Net.slot_of_peer.get(id, -1)
	# Вышел из ИДУЩЕГО заезда, не доехав, — в новый не пускаем, пока тот не
	# кончится (22.09, Rooms.mark_left / left_until). Проверка ДО
	# перенаправления по комнатам: отказ даёт уже ворота. Клиент без uid
	# (сборка 1.1.1 из RuStore) в реестр не попадает — ему это правило не
	# применить.
	var who := SocialServer.clean_uid(uid)
	if who != "":
		var until := Rooms.left_until(who)
		if until > 0.0:
			var left := maxi(1, ceili(until - Time.get_unix_time_from_system()))
			print("[net] пир %d (uid %s…) вышел из идущего заезда — вход закрыт ещё %d с"
					% [id, who.left(6), left])
			_kick_peer(id, "Ты вышел из заезда, не доехав — дождись его окончания (ещё ~%d с)." % left)
			return
		if slot >= 0:
			_uid_of_slot[slot] = who
	# РАЗМЕР ЗАЕЗДА (4..8) задаёт ПЕРВЫЙ игрок пустого лобби: он один, гонка
	# не идёт — принимаем его желание и перестраиваем сцену под новое число
	# машин (сцена сервера уже построена под старое). Соединение и слот
	# живут в autoload Net и перезагрузку переживают; hello клиента
	# повторяется раз в секунду (_say_hello) и застанет новую сцену.
	# Остальным размер диктуется в _rx_track ниже — как вид трассы.
	# «Первый» — по ПЕРВОМУ hello, а не по числу подключённых (09.09):
	# команда друзей подключается разом, и по старому правилу «ровно один
	# подключён» желание никого не принималось — команда из шести ехала бы
	# в заезд на четверых.
	if slot >= 0 and not _net_started and _hello_done.is_empty():
		var want := clampi(want_size, GameState.RACE_SIZE_MIN,
				GameState.RACE_SIZE_MAX)
		if want != Net.race_size:
			print("[net] первый игрок выбрал заезд на %d машин — перестраиваемся"
					% want)
			Net.race_size = want
			get_tree().reload_current_scene()
			return
	# Команда друзей (Social): запоминаем, кого ждём (см. _party_waiting).
	if slot >= 0 and not _net_started and party != "":
		_note_party(slot, party.left(32), party_size)
	# Игроку ЗДЕСЬ ехать негде: слота нет (гость) или он опоздал к идущему
	# заезду. Раньше гость получал отказ, а опоздавший ждал конца чужой
	# гонки — теперь обоих отправляем в параллельный заезд-комнату
	# (Rooms.gd). Не вышло и слота нет — отказ; слот есть — старое
	# «жди следующего» ниже по функции остаётся запасным путём.
	if slot < 0 or (_net_started and _late_slots.has(slot)):
		if _route_elsewhere(id, slot):
			return
	if slot < 0 or slot >= _roster.size():
		return
	# Игрок приехал на своей машине — ставим её в его слот и раздаём
	# ростер всем, иначе соперник видел бы не ту модель. Имя игрока — в
	# слот вместо ботовского ника.
	_roster[slot] = car_id
	_set_slot_name(slot, pname)
	_set_car_model(_cars[slot], car_id)
	# Ступени оружия игрока (магазин, протокол 20): по ним сервер считает
	# его выстрелы. Санитария клиент-авторитетных данных: ровно COUNT
	# байт, каждый 0..STEPS — лишнее и мусор отбрасываются.
	var clean := PackedByteArray()
	clean.resize(Weapons.COUNT)
	for k in Weapons.COUNT:
		clean[k] = clampi(steps[k], 0, Weapons.STEPS) if k < steps.size() else 0
	_cars[slot].weapon_steps = clean
	# Вид трассы и размер заезда — ПЕРВЫМИ (надёжные RPC упорядочены): не
	# совпало — клиент перезагрузит сцену и представится заново, welcome
	# старой сцены пропадёт.
	_rx_track.rpc_id(id, _track_kind, Net.race_size)
	_rx_welcome.rpc_id(id, slot, _roster, _taken_mask())
	_rx_roster.rpc(_roster)
	_rx_names.rpc(_names)
	_rx_records.rpc_id(id, int(_records.get("lap_ms", 0)),
			str(_records.get("lap_name", "")), int(_records.get("race_ms", 0)),
			str(_records.get("race_name", "")), 0)
	if _net_started and _late_slots.has(slot):
		# ОПОЗДАЛ к старту (см. _on_peer_joined): в идущую гонку не пускаем
		# вовсе, машину в его слоте продолжает вести бот. Обычно сюда он не
		# доходит — выше его уже забрал _route_elsewhere в свою комнату;
		# это запасной путь, когда комнат не осталось: сидит в лобби до
		# конца заезда — сервер тогда перезапустит трассу (_rx_reset), и он
		# войдёт в НОВУЮ гонку с отсчётом, как все.
		_rx_lobby_wait_next.rpc_id(id)
	elif _net_started:
		# Он БЫЛ В ЛОББИ (слот не помечен опоздавшим), но догрузился уже
		# после старта: заезд ушёл без него по HELLO_GRACE. Отсчёт этот
		# игрок пропустил, и без отдельной команды он навсегда остался бы
		# в лобби с выключенным управлением.
		# Вместе с командой отдаём МЕСТО его машины: у себя он строит сцену
		# с нуля и его машина стоит на стартовой решётке, а по трассе в это
		# время едет её серверная копия (её вёл бот). Без этого игрок
		# появлялся у старта посреди заезда — «мы начали вместе, а оказались
		# в разных местах», — а у остальных его машина в тот же миг
		# телепортировалась с трассы назад к решётке («бот приехал откуда-то
		# сзади»).
		# Но САЖАЕМ его в хвост поля, а не туда, куда уехал бот (см.
		# _seat_joiner_at_tail): иначе он появлялся далеко впереди
		# уже играющих.
		_seat_joiner_at_tail(slot)
		var car := _cars[slot]
		var q := car.global_transform.basis.get_rotation_quaternion()
		var p := car.global_position
		_rx_race_running.rpc_id(id, PackedFloat32Array(
				[p.x, p.y, p.z, q.x, q.y, q.z, q.w]))
		# И прогресс всех машин: иначе подсевший считал бы круги с нуля,
		# и его HUD (круг, место) врал бы до конца заезда.
		_rx_progress.rpc_id(id, PackedFloat32Array(_progress),
				PackedInt32Array(_laps_done))
	# Уже «подключившиеся» боты — новичку (остальные их видели по мере
	# прихода, _tick_bot_plan).
	if _bot_mask != 0:
		_rx_bots.rpc_id(id, _bot_mask)
	_rx_lobby.rpc(_lobby_players(),
			0 if _net_started else maxi(ceili(_lobby_wait), 0))
	# hello приходит из ПОСТРОЕННОЙ сцены клиента. Отметка — ПОСЛЕ ветки
	# «заезд уже идёт»: если старт случится прямо сейчас, этому игроку
	# положен отсчёт, а не «включайся сразу».
	# Прежняя готовность (если этот слот уже был в лобби) снимается: hello
	# повторяется из НОВОЙ сцены клиента, когда он перестраивает мир под
	# присланный вид трассы, и подтвердить её он обязан заново.
	_hello_done[slot] = true
	_ready_done.erase(slot)
	_loading_told = false
	_maybe_start()


## Клиент подтвердил: сцена заезда у него НА ЭКРАНЕ — трасса и машины
## нарисованы, он видит лобби поверх готового мира и отсчёт не пропустит.
## Шлётся один раз из той сцены, которая получила welcome (см. _say_ready).
@rpc("any_peer", "call_remote", "reliable")
func _rx_ready() -> void:
	if not Net.is_server():
		return
	_mark_ready(Net.slot_of_peer.get(multiplayer.get_remote_sender_id(), -1))


## Сервер: слот подтвердил, что сцена у него на экране. Отдельной
## функцией — её же зовёт стенд TestReadyStart (у него нет настоящих пиров).
func _mark_ready(slot: int) -> void:
	if slot < 0 or not _hello_done.has(slot) or _ready_done.has(slot):
		return
	_ready_done[slot] = true
	print("[net] слот %d: сцена на экране, к старту готов" % slot)
	_loading_told = false
	# Таймер лобби вышел, пока этот игрок грузился, — заезд ждал только его.
	# Даём ему READY_SHOW секунд увидеть лобби и соперников, а не бросаем в
	# отсчёт с первого же кадра. Старт по Пробелу (просьба игрока) не держим.
	if _want_start and _want_by_timer and not _net_started and not _starting \
			and Net.slot_of_peer.size() < Net.race_size:
		_want_start = false
		_want_by_timer = false
		_lobby_wait = maxf(_lobby_wait, _roll_ready_show())
		_replan_bots_on_first_ready()
		_rx_lobby.rpc(_lobby_players(), ceili(_lobby_wait))
		return
	# Веб-ворота: часы шли, пока он грузился, — живого лобби не меньше
	# случайных READY_SHOW..READY_SHOW_MAX.
	if Net.uses_ws() and not _want_start and _lobby_wait >= 0.0 \
			and not _net_started and not _starting:
		_lobby_wait = maxf(_lobby_wait, _roll_ready_show())
		_rx_lobby.rpc(_lobby_players(), ceili(_lobby_wait))
	_replan_bots_on_first_ready()
	_maybe_start()


## Сервер: первый игрок в лобби прогрелся и видит его — с этой секунды идут
## часы прихода ботов (_lobby_clock), и план растягиваем на весь ОСТАВШИЙСЯ
## срок: у веб-ворот часы ожидания шли и во время загрузки, план от
## открытия лобби мог бы не уложиться (боты разом в конце) или сжаться.
func _replan_bots_on_first_ready() -> void:
	if _ready_done.size() != 1 or _bot_mask != 0 or _lobby_wait <= 0.0 \
			or _net_started or _starting:
		return
	_plan_bots(_lobby_wait)


## Игрок БЫЛ В ЛОББИ, но догрузился уже после старта. Такое бывает: если
## кто-то молчит дольше HELLO_GRACE, заезд стартует без него, а его машину
## всё это время ведёт бот. Отдать ему место бота нельзя — тот успевает
## уехать вперёд, и игрок появляется ВПЕРЕДИ всех (жалоба 31.08: «второй
## игрок появлялся не у старта, а далеко впереди, я его даже не видел на
## своём экране»). Сажаем в ХВОСТ поля: чуть позади самой отставшей машины.
## НОВЫХ игроков этот путь не касается вовсе — начавшийся заезд их не берёт
## (см. _on_peer_joined), им поднимают свою комнату.
## Двигаем только НАЗАД: кто и так позади всех, остаётся на месте.
## Прогресс и круги пересчитываем здесь же, иначе место в HUD врало бы до
## конца заезда (машина сзади, а по счётчику — лидер).
func _seat_joiner_at_tail(slot: int) -> void:
	if _track == null or slot < 0 or slot >= _cars.size():
		return
	var tail := -1
	for i in _cars.size():
		if i == slot or _finish_order.has(i):
			continue
		if tail < 0 or _progress[i] < _progress[tail]:
			tail = i
	if tail < 0 or _progress[slot] <= _progress[tail]:
		return
	var car: Car = _cars[slot]
	var was := _progress[slot]
	var length := _track._curve.get_baked_length()
	# respawn_transform_at ставит машину на полотно по отметке трассы —
	# берём отметку хвоста, отступив назад (сама функция даёт +6 м вперёд,
	# поэтому отступ считаем от неё).
	car.global_transform = _track.respawn_transform_at(
			_cars[tail].track_offset - JOIN_TAIL_GAP - 6.0)
	car.linear_velocity = Vector3.ZERO
	car.angular_velocity = Vector3.ZERO
	car.reset_speed_memory()
	car.reset_track_offset()
	# Прогресс — от хвоста, на ФАКТИЧЕСКИ получившийся отступ по трассе.
	var gap := _cars[tail].track_offset - car.track_offset
	if gap > length * 0.5:
		gap -= length
	elif gap < -length * 0.5:
		gap += length
	_progress[slot] = _progress[tail] - gap
	_laps_done[slot] = maxi(0, int(floorf(_progress[slot] / length)))
	_last_offset[slot] = car.track_offset
	print("[net] подсевший в слот %d посажен в хвост поля: было %.0f м, стало %.0f м"
			% [slot, was, _progress[slot]])


## Клиент прислал состояние СВОЕЙ машины (она клиент-авторитетна). Сервер
## ведёт её марионеткой: _follow_snapshot экстраполирует между пакетами и
## сглаживает их неровный приход — как у марионеток на клиенте.
@rpc("any_peer", "call_remote", "unreliable_ordered", 1)
func _rx_pstate(xf: PackedFloat32Array) -> void:
	if not Net.is_server() or xf.size() < 11:
		return
	var sender := multiplayer.get_remote_sender_id()
	var slot: int = Net.slot_of_peer.get(sender, -1)
	if slot < 0 or slot >= _cars.size():
		return
	var car := _cars[slot]
	if car.net_role != Car.NetRole.PUPPET:
		return
	# Пакет из ПРОШЛОЙ сцены клиента. После _rx_reset сервер строит новую
	# решётку, а состояние старой машины владельца ещё летит по сети — один
	# такой пакет телепортировал машину со старта туда, где игрок закончил
	# прошлый заезд, снимки разносили это всем, и оба игрока начинали новый
	# заезд «не у старта, а дальше» (жалоба 31.08). Пока клиент не
	# поздоровался В ЭТОЙ сцене, его состояние устарело — выбрасываем.
	if not _hello_done.has(slot):
		return
	# Полпути владельца до нас — вторая половина его отставания картинки
	# (первую он доложил сам). Меряем на КАЖДОМ состоянии: ENet держит
	# оценку RTT свежей, а канал у игрока по ходу заезда меняется.
	car.net_wire_lag = Net.half_rtt(sender)
	# ПРОШЛОЕ состояние владельца (протокол 18, числа 14..26) — только если
	# мы его не видели: потерянный пакет восстанавливается из следующего и
	# уезжает историей в снимок (см. _pack_state).
	if xf.size() >= 26 and car._snap_seen and xf[23] > car._snap_stamp \
			and xf[23] - car._snap_stamp <= 120.0:
		_apply_pstate(car, xf.slice(13, 26))
	_apply_pstate(car, xf)


## Применить одно состояние владельца (13 float, см. _client_tick).
func _apply_pstate(car: Car, xf: PackedFloat32Array) -> void:
	var pos := Vector3(xf[0], xf[1], xf[2])
	var vel := Vector3(xf[7], xf[8], xf[9])
	# Санитария клиент-авторитетных данных — сервер обязан не доверять
	# слепо: битые (NaN/бесконечность) и заведомо невозможные значения
	# (за пределами мира, скорость много выше максимума машины) отравили
	# бы марионетку и снимки ВСЕМ клиентам. Молча выбрасываем пакет.
	if not (pos.is_finite() and vel.is_finite()) \
			or pos.length() > 600.0 or vel.length() > 90.0:
		return
	car.net_apply_snapshot(pos,
			Quaternion(xf[3], xf[4], xf[5], xf[6]).normalized(), vel,
			maxf(xf[10], 0.0))
	# Заморозка владельца (протокол 12) — та же санитария: NaN и вечный
	# лёд не пропускаем, потолок 10 c при дебафе в 3 c. Берём МАКСИМУМ со
	# своим значением: попав ледышкой, сервер морозит машину у себя и лишь
	# потом пересылает эффект владельцу — целый пинг тот докладывает «не
	# заморожен», и на голой замене шуба у всех остальных мигала бы.
	if xf.size() >= 12 and is_finite(xf[11]):
		car.net_set_freeze(maxf(car.freeze_left(), clampf(xf[11], 0.0, 10.0)))
	# Отставание картинки владельца (протокол 13) — по нему отматываем цели
	# при его выстрелах. Потолок 0.5 c: больше — это уже не компенсация, а
	# подарок стреляющему (и лазейка для нечестного клиента).
	if xf.size() >= 13 and is_finite(xf[12]):
		car.net_client_lag = clampf(xf[12], 0.0, 0.5)


## Клиент доложил: он протаранил машину другого ЖИВОГО игрока (протокол 11).
## Сервер — арбитр: проверяет правдоподобие по СВОЕЙ картине (обе машины
## рядом), зажимает величины теми же капами, что у рикошета, и пересылает
## толчок владельцу жертвы (_rx_fx SHOVE) — тот применит его к своей
## клиент-авторитетной машине. Без этого таран игрока игроком никого не
## двигал: каждый экран считает только СВОЮ машину, а на экране жертвы
## агрессор отстаёт на буфер и до неё не дотягивается.
@rpc("any_peer", "call_remote", "reliable")
func _rx_shove(victim_slot: int, dir: Vector3, closing: float,
		spin: float) -> void:
	if not Net.is_server():
		return
	var s: int = Net.slot_of_peer.get(multiplayer.get_remote_sender_id(), -1)
	_apply_shove_report(s, victim_slot, dir, closing, spin)


## Сервер: доклад о таране от игрока слота s по машине victim_slot (см.
## _rx_shove; отдельно от rpc — ради стенда TestBotShove). Жертва — либо
## марионетка другого живого игрока (толчок пересылаем владельцу), либо
## БОТ (22.09, «при столкновении ничего не происходит, противник едет как
## по рельсам»): бот на сервере — обычное тело, толчок применяем здесь же.
## Раньше доклад по боту отбрасывался («бот толкается серверным
## рикошетом»), а серверный рикошет марионетки агрессора о бота НЕ
## случается: марионетка отстаёт от игрока на путь до сервера
## (net_wire_lag), бот на экране игрока — на буфер + путь от сервера
## (net_client_lag); на 20 м/с это 5–9 м зазора между ними на сервере,
## пока на экране игрок упёрся боту в бампер. Игрок видел только свой
## отскок. Возвращает, принят ли доклад.
func _apply_shove_report(s: int, victim_slot: int, dir: Vector3,
		closing: float, spin: float) -> bool:
	if s < 0 or s >= _cars.size() \
			or victim_slot < 0 or victim_slot >= _cars.size() \
			or victim_slot == s:
		return false
	var victim := _cars[victim_slot]
	# Жертва должна быть машиной живого игрока или ботом (на сервере —
	# LOCAL; свободных слотов в идущем заезде нет: их занимают боты) и
	# рядом с агрессором ПО НАШЕЙ картине.
	# Допуск 8 м — щедрый: у агрессора жертва отстаёт на ~0.35 c буфера.
	var to_bot := victim.net_role == Car.NetRole.LOCAL
	if victim.net_role != Car.NetRole.PUPPET and not to_bot:
		return false
	if not (dir.is_finite() and is_finite(closing) and is_finite(spin)):
		return false
	# Агрессор видел жертву В ПРОШЛОМ (на свой буфер ~0.35 c): на встречных
	# курсах 30+ м/с серверные «сейчас»-позиции расходятся дальше прежнего
	# допуска, и честный таран молча выбрасывался («тяжело оказывать
	# воздействие», жалоба 01.09). Меряем и к текущей позиции жертвы, и к
	# отмотанной на его лаг — хватит любой из двух.
	var attacker := _cars[s]
	var d_now := attacker.global_position.distance_to(victim.global_position)
	var d_past := attacker.global_position.distance_to(
			victim.past_position(Car.aim_lag(attacker.net_shot_lag(),
					victim)))
	if minf(d_now, d_past) > 8.0:
		return false
	var now := Time.get_ticks_msec() / 1000.0
	var key := s * 100 + victim_slot
	if now - float(_shove_sent.get(key, -1.0e12)) < 0.15:
		return false
	_shove_sent[key] = now
	if to_bot:
		# Бот: те же капы, что у пересылки; дедуп с собственным рикошетом
		# бота о марионетку (_touch_mute / _shove_rx) — внутри.
		victim.apply_net_shove(attacker, dir, clampf(closing, 0.0, 20.0),
				clampf(spin, -3.0, 3.0))
		return true
	net_forward_fx(victim, Car.NetFx.SHOVE,
			[s, dir, clampf(closing, 0.0, 20.0), clampf(spin, -3.0, 3.0)])
	return true


## Клиент просит выстрел. Оружие по-прежнему применяет ТОЛЬКО сервер:
## снаряды/мины настоящие лишь у него, клиенты видят инертные копии.
@rpc("any_peer", "call_remote", "reliable")
func _rx_press() -> void:
	if not Net.is_server():
		return
	var slot: int = Net.slot_of_peer.get(multiplayer.get_remote_sender_id(), -1)
	if slot < 0 or slot >= _cars.size():
		return
	_cars[slot].net_fire = true


@rpc("any_peer", "call_remote", "reliable")
func _rx_start_request() -> void:
	# Ранний старт из лобби убран (22.09, «убрать пробел»): заезд стартует
	# только по отсчёту лобби (_tick_lobby → _maybe_start). Сам rpc
	# оставлен, чтобы старые клиенты (RuStore 1.1.1 шлёт его по пробелу)
	# не получали ошибку «метод не найден» — просьба молча игнорируется.
	pass


# ── сервер → клиенты ──

## Есть ли в ЭТОМ процессе место новому игроку: свободный слот И ЛОББИ.
## Начавшийся заезд новых не берёт вовсе (31.08) — пришедшему поднимут
## свою комнату. По этому же признаку нас выбирают чужие ворота
## (визитка Rooms).
func _joinable_here() -> bool:
	if Net.slot_of_peer.size() >= Net.race_size:
		return false
	return not _net_started


## Пристроить игрока, которому здесь нет места, в параллельный заезд.
## true — вопрос закрыт (перенаправлен, ждёт поднимающуюся комнату или
## получил отказ); false — пусть сработает старый путь «жди следующего»
## (только для опоздавшего СО слотом). Hello клиента повторяется раз в
## секунду (_say_hello), поэтому «комната ещё поднимается» — не состояние,
## которое надо помнить: следующий hello застанет её визитку и уедет.
func _route_elsewhere(id: int, slot: int) -> bool:
	var target := Rooms.find_joinable(Net.port)
	if target > 0:
		print("[rooms] пир %d отправлен в заезд на порту %d" % [id, target])
		_rx_redirect.rpc_id(id, target)
		return true
	if not Net.is_room:
		# Ворота поднимают новую комнату (комнаты не плодят процессы сами).
		if Rooms.spawn_pending():
			return true
		var port := Rooms.free_port(Net.port)
		if port > 0:
			Rooms.spawn(port)
			return true
	if slot >= 0:
		return false
	print("[rooms] пир %d: мест нет нигде — отказ" % id)
	_rx_kick.rpc_id(id, "Все заезды заняты — попробуй через минуту.")
	# Рвём с задержкой, чтобы сообщение успело дойти (как при отказе версии).
	get_tree().create_timer(0.5).timeout.connect(func() -> void:
		if Net.multiplayer.multiplayer_peer != null and Net.guests.has(id):
			Net.multiplayer.multiplayer_peer.disconnect_peer(id))
	return true


## Сервер: отказать пиру с объяснением и разорвать соединение с задержкой,
## чтобы сообщение успело дойти (клиент покажет его в лобби: _rx_kick).
func _kick_peer(id: int, reason: String) -> void:
	_last_kick = reason
	_rx_kick.rpc_id(id, reason)
	get_tree().create_timer(0.5).timeout.connect(func() -> void:
		if Net.multiplayer.multiplayer_peer != null \
				and (Net.slot_of_peer.has(id) or Net.guests.has(id)):
			Net.multiplayer.multiplayer_peer.disconnect_peer(id))


## Сервер: сколько секунд заезду ещё ехать (оценка сверху). После первого
## финиша — остаток FINISH_TIMEOUT; до него — лидеру доехать по его же
## среднему темпу с GO плюс FINISH_TIMEOUT на отстающих. По этому сроку
## закрывается вход вышедшему (Rooms.mark_left), если заезд бросили все и
## снять запись по-настоящему некому (трасса перезапускается сразу).
func _race_time_left() -> float:
	var now := Time.get_ticks_msec() / 1000.0
	if _first_finish_time >= 0.0:
		return clampf(FINISH_TIMEOUT - (now - _first_finish_time),
				0.0, FINISH_TIMEOUT)
	if _track == null or _track._curve == null or _progress.is_empty():
		return FINISH_TIMEOUT
	var length := _track._curve.get_baked_length()
	var leader: float = _progress.max()
	var elapsed := (Time.get_ticks_msec() - _go_ms) / 1000.0 if _go_ms > 0 else 0.0
	var speed := 15.0
	if elapsed > 5.0 and leader > 20.0:
		speed = clampf(leader / elapsed, 8.0, 40.0)
	var eta := clampf((LAPS * length - leader) / speed, 0.0, 480.0)
	return eta + FINISH_TIMEOUT


## Сервер, раз в секунду: живой игрок, чья машина за IDLE_KICK с не
## сдвинулась на IDLE_MOVE м во время заезда, выбрасывается (просьба
## 22.09: «если игрок неактивен 30 сек — выбрасывает из гонки»). Доехавшие,
## опоздавшие и ждущие следующего заезда не считаются. Взрыв и автовозврат
## машину двигают — их за бездействие не примут.
func _tick_idle_kick() -> void:
	if not _net_started or _finished:
		return
	var now := Time.get_ticks_msec() / 1000.0
	for pid: int in Net.slot_of_peer.keys():
		var slot: int = Net.slot_of_peer[pid]
		if slot < 0 or slot >= _cars.size() or not _hello_done.has(slot) \
				or _late_slots.has(slot) or _finish_order.has(slot):
			continue
		var pos: Vector3 = _cars[slot].global_position
		if not _idle_pos.has(slot) \
				or pos.distance_to(_idle_pos[slot]) > IDLE_MOVE:
			_idle_pos[slot] = pos
			_idle_since[slot] = now
			continue
		if now - float(_idle_since[slot]) >= _idle_kick:
			print("[net] слот %d: %d с без движения — выброшен из заезда"
					% [slot, int(_idle_kick)])
			_idle_pos.erase(slot)
			_idle_since.erase(slot)
			_kick_peer(pid, "%d секунд без движения — ты исключён из заезда."
					% int(_idle_kick))


## Битовая маска слотов, за которыми сидит ЖИВОЙ игрок.
func _taken_mask() -> int:
	var mask := 0
	for sl: int in Net.slot_of_peer.values():
		mask |= 1 << sl
	return mask


## Вид трассы заезда: сервер выбирает случайно, клиент обязан строить ТУ ЖЕ
## (иначе своя клиент-авторитетная машина ездила бы по другой геометрии).
## Не совпало — запоминаем и перезагружаем сцену (приём как у _rx_reset):
## новая сцена построит нужную трассу и заново представится серверу.
@rpc("authority", "call_remote", "reliable")
func _rx_track(kind: String, size := 4) -> void:
	# Размер заезда диктует сервер (его выбрал первый игрок лобби): наша
	# сцена построена под другое число машин — перестраиваемся, как при
	# несовпавшей трассе. Проверка размера ПЕРЕД трассой: совпасть должны оба.
	var want := clampi(size, GameState.RACE_SIZE_MIN, GameState.RACE_SIZE_MAX)
	var size_ok := want == Net.race_size and _cars.size() == want
	if size_ok and not TrackBuilder.bare 			and (kind == _track_kind or not TrackBuilder.KINDS.has(kind)):
		return
	if TrackBuilder.bare and not TrackBuilder.KINDS.has(kind):
		kind = TrackBuilder.KIND_GRASS   # черновик обязан смениться настоящей
	print("[net] сервер выбрал трассу «%s» на %d машин — перестраиваемся"
			% [kind, want])
	if TrackBuilder.KINDS.has(kind):
		GameState.track_kind = kind
	Net.race_size = want
	Net.my_slot = -1
	_rebuilding = true
	get_tree().reload_current_scene()


@rpc("authority", "call_remote", "reliable")
func _rx_welcome(slot: int, roster: PackedStringArray, taken: int) -> void:
	# Сцена уже помечена на перестройку (чужая трасса/размер) — welcome
	# адресован ЕЙ и в новой сцене недействителен: там мы представимся
	# заново и получим свой. Записав my_slot сейчас, мы бы отучили новую
	# сцену здороваться (см. _rebuilding).
	if _rebuilding:
		return
	Net.my_slot = slot
	Net.slot_hint = slot
	# Мы приняты в заезд — счёт прыжков перенаправлений (Rooms) обнуляется.
	Net.redirect_hops = 0
	# Канал меряем заново: могли переехать в другую комнату (Rooms) или
	# вернуться после обрыва — старое «худшее» к новому пути не относится.
	Car.net_reset_buf_delay()
	for s in _slot_taken.size():
		_slot_taken[s] = (taken & (1 << s)) != 0
	# Ростер welcome — со всеми машинами занятых слотов: «подключается…»
	# больше никому не нужно.
	_slot_pending.clear()
	_apply_roster(roster)   # заодно обновит машины на экране лобби
	if slot < 0 or slot >= _cars.size():
		return
	# Своя машина перестаёт быть марионеткой: считаем её локально.
	var car := _cars[slot]
	car.freeze = false
	car.net_role = Car.NetRole.OWNED
	car.is_player = true
	# Свои ступени оружия — и своей машине: по ним она рисует предсказанный
	# выстрел (_client_tick), держит буст дольше и подписывает HUD.
	car.weapon_steps = GameState.weapon_steps()
	# И ВСТАЁТ НА СВОЮ КЛЕТКУ РЕШЁТКИ. Пока мы ждали слот, она была
	# марионеткой, и устаревший снимок (сервер мог поймать хвост _rx_pstate
	# из сцены ПРОШЛОГО заезда — см. защиту в _rx_pstate) успевал увезти её
	# со старта: оба игрока начинали новый заезд там, где закончили прошлый
	# (жалоба 31.08). Подсевшему в идущую гонку место тут же перепишет
	# _rx_race_running — надёжные RPC приходят по порядку.
	if slot < _grid_xf.size():
		car.global_transform = _grid_xf[slot]
		car.linear_velocity = Vector3.ZERO
		car.angular_velocity = Vector3.ZERO
		car.reset_speed_memory()
		car.reset_track_offset()
		_last_offset[slot] = car.track_offset
		var glen: float = _track._curve.get_baked_length()
		_progress[slot] = car.track_offset - glen \
				if car.track_offset > glen * 0.5 else car.track_offset
		_laps_done[slot] = 0
	# Интерполяция гасится на кадр (пересадка в свою машину — телепорт).
	# Исключения решателя с марионетками ОСТАЮТСЯ (см. net_make_puppet:
	# «твёрдая» версия вешала GodotPhysics на 300+ мс) — непроницаемость
	# даёт ручное выдавливание в _bounce_off_cars.
	car.net_visual_reset()
	_car = car
	var cam := get_node_or_null("IsoCamera") as IsoCamera
	if cam:
		cam.target = _car
	# Стрелка — ТОЛЬКО над своей машиной (зелёная). Оранжевые конусы над
	# соперниками убраны по просьбе 04.09: они загромождали кадр, а чужие
	# машины и так видны точками на карте.
	_attach_marker(slot)
	for rival in _cars.size():
		if rival == slot:
			continue
		if _minimap:
			_minimap.rivals[rival] = true
	# На карте цвета прежние: своя точка зелёная, соперники оранжевые.
	if _minimap:
		_minimap.my_index = slot
	# Товарищи по команде друзей — голубые стрелки (имена уже могли прийти).
	_refresh_mate_markers()
	# И подтверждаем серверу готовность — но не раньше, чем мир появится
	# на экране (см. _say_ready): до этого отсчёт нам начинать нельзя.
	_say_ready()


## Клиент: сказать серверу, что сцена заезда УЖЕ НА ЭКРАНЕ (_rx_ready).
## Ждём не «кадр обработки», а настоящие отрисованные кадры: именно на
## первых из них телефон компилирует шейдеры и подгружает модели машин —
## пока это не прошло, игрок смотрит на застывшую картинку, а заезд для
## остальных уже мог начаться (жалоба 11.09). READY_FRAMES кадров хватает,
## чтобы трасса, машины и HUD были нарисованы хотя бы раз.
## Сцена, отправленная на перестройку (_rebuilding), готовность не шлёт:
## её welcome недействителен, подтвердит уже новая.
func _say_ready() -> void:
	if _ready_sent or not Net.is_client() or _rebuilding:
		return
	_ready_sent = true
	# Без экрана (стенды и выделенный сервер гоняются с --headless) кадры
	# не рисуются вовсе — frames_drawn там всегда 0, и ждать их значило бы
	# держать лобби до самого HELLO_GRACE. Хватает кадра обработки.
	if DisplayServer.get_name() == "headless":
		await get_tree().process_frame
	else:
		# Браузер: пока лобби закрывает экран — прогреть шейдеры эффектов.
		await _prewarm_fx()
		if not is_inside_tree() or _rebuilding:
			_ready_sent = false
			return
		var drawn := [0]
		var cb := func() -> void: drawn[0] += 1
		RenderingServer.frame_post_draw.connect(cb)
		var t0 := Time.get_ticks_msec()
		while drawn[0] < READY_FRAMES \
				and Time.get_ticks_msec() - t0 < READY_WAIT_MS:
			await get_tree().process_frame
			if not is_inside_tree() or _rebuilding:
				if RenderingServer.frame_post_draw.is_connected(cb):
					RenderingServer.frame_post_draw.disconnect(cb)
				_ready_sent = false
				return
		if RenderingServer.frame_post_draw.is_connected(cb):
			RenderingServer.frame_post_draw.disconnect(cb)
	if not is_inside_tree() or _rebuilding or Net.my_slot < 0:
		_ready_sent = false
		return
	print("[net] сцена на экране — подтверждаем готовность серверу")
	ready_at_ms = Time.get_ticks_msec()
	_rx_ready.rpc_id(1)


## Клиент: голубая стрелка над машиной каждого ТОВАРИЩА по команде друзей
## (Social, 09.09) — по именам слотов (_rx_names), имена единые. Зовётся при
## welcome и при каждой смене имён; лишние стрелки (имя слота сменилось)
## снимаются.
func _refresh_mate_markers() -> void:
	if not Net.is_client() or Net.my_slot < 0:
		return
	for s in _cars.size():
		var mate := s != Net.my_slot and s < _names.size() \
				and Social.is_mate(_names[s])
		if mate and not _mate_markers.has(s):
			var m := _build_player_marker(UiKit.BLUE_MATE)
			_cars[s].add_child(m)
			m.global_position = _cars[s].global_position + Vector3.UP * 2.4
			_cars[s].has_marker = true
			_mate_markers[s] = m
			if _minimap:
				_minimap.mates[s] = true
		elif not mate and _mate_markers.has(s):
			(_mate_markers[s] as Node3D).queue_free()
			_mate_markers.erase(s)
			_cars[s].has_marker = false
			if _minimap:
				_minimap.mates.erase(s)


@rpc("authority", "call_remote", "reliable")
func _rx_roster(roster: PackedStringArray) -> void:
	_apply_roster(roster)


func _apply_roster(roster: PackedStringArray) -> void:
	for i in mini(roster.size(), _cars.size()):
		if i < _roster.size() and _roster[i] == roster[i]:
			continue
		_set_car_model(_cars[i], roster[i])
	_roster = roster
	# Ростер сервер шлёт после hello подключившегося — его машина уже тут.
	_slot_pending.clear()
	_update_lobby_slots()


## Имена всех слотов (см. _names). Сервер шлёт при каждом изменении.
@rpc("authority", "call_remote", "reliable")
func _rx_names(names: PackedStringArray) -> void:
	_names = names
	_update_lobby_slots()
	_refresh_mate_markers()


## Сервер: вписать имя игрока в слот. Чистим той же чисткой, что своё
## (клиенту ничто не мешает прислать мусор), пустое — «Игрок N», дубль
## чужого имени помечаем номером, чтобы в ленте не путать двоих тёзок.
func _set_slot_name(slot: int, pname: String) -> void:
	if slot < 0 or slot >= _names.size():
		return
	var n := GameState.sanitize_name(pname)
	if n == "":
		n = Loc.t("Игрок %d") % (slot + 1)
	for s in _names.size():
		if s != slot and _names[s] == n:
			n = "%s (%d)" % [n.left(GameState.NAME_MAX - 4), slot + 1]
			break
	_names[slot] = n


## Клиент опоздал к идущему заезду и ждёт следующего (сервер держит его
## машину за ботом). Флаг живёт до конца этой сцены: сервер закончит заезд,
## перезапустит трассу и пришлёт _rx_reset — сцена перезагрузится, и игрок
## войдёт в новую гонку с отсчётом.
## Сервер отправляет нас в параллельный заезд-комнату на другом порту
## (Rooms.gd): здесь мест нет, а там лобби или свежая гонка. Порт комнаты
## НЕ запоминаем в net.cfg — «домашним» адресом остаются ворота. Кап
## прыжков — защита от пинг-понга между заполнившимися наперегонки
## комнатами: три подряд — честный отказ.
@rpc("authority", "call_remote", "reliable")
func _rx_redirect(port: int) -> void:
	if not Net.is_client() or port <= 0 or port > 65535:
		return
	Net.redirect_hops += 1
	if Net.redirect_hops > 3:
		_rx_kick("Свободный заезд не нашёлся — попробуй через минуту.")
		return
	print("[rooms] здесь мест нет — переезжаем в заезд на порту %d" % port)
	if _lobby:
		_lobby.show_screen()
		_lobby.set_status(Loc.t("Здесь всё занято — едем в свободный заезд…"))
	var host := Net.host
	Net.leave()
	Net.my_slot = -1
	Net.join_server(host, port, false)
	# Чистая сцена представится комнате сама (_say_hello), как при _rx_track.
	get_tree().reload_current_scene()


## Свой таймаут на устанавливающееся соединение (сцена после _rx_redirect):
## комната могла умереть между визиткой и подключением или оказаться
## недоступной снаружи — ENet при этом молчит дольше CONNECT_TIMEOUT.
func _watch_join_timeout() -> void:
	await get_tree().create_timer(Net.CONNECT_TIMEOUT).timeout
	if not is_inside_tree() or not Net.is_client() or _going_home:
		return
	var peer := multiplayer.multiplayer_peer
	if peer != null and peer.get_connection_status() \
			== MultiplayerPeer.CONNECTION_CONNECTED:
		return
	_on_join_failed_in_race(Loc.t("Сервер не ответил"))


## Комната, куда нас отправили, не ответила. Раньше это был тупиковый экран
## «Сервер не ответил, Esc — в гараж» (27.08 у игрока: выслан в комнату,
## та не ответила — а ворота-то живы). Теперь возвращаемся ДОМОЙ к воротам:
## там либо дадут слот, либо перенаправят ещё раз (кап redirect_hops не даст
## кругу крутиться вечно). Тупиковый экран остаётся на случай, когда не
## ответил сам дом.
func _on_join_failed_in_race(reason: String) -> void:
	if _going_home:
		return
	if Net.port != Net.home_port:
		_going_home = true
		print("[rooms] заезд на порту %d не ответил — возвращаемся к воротам (%d)"
				% [Net.port, Net.home_port])
		if _lobby:
			_lobby.show_screen()
			_lobby.set_status(Loc.t("Заезд не ответил — возвращаемся к воротам…"))
		var host := Net.host
		Net.leave()
		Net.my_slot = -1
		Net.join_server(host, Net.home_port, false)
		get_tree().reload_current_scene()
		return
	if _lobby:
		_lobby.set_status(Lobby.with_exit_hint(Loc.server(reason)))
		_lobby.show_screen()


@rpc("authority", "call_remote", "reliable")
func _rx_lobby_wait_next() -> void:
	_wait_next_race = true
	if _car != null:
		_car.controls_enabled = false
	if _lobby == null:
		return
	_lobby.show_screen()
	_lobby.set_status(Loc.t("Заезд уже идёт — в него не влезть.\nЖдём следующего: начнётся, как только эта гонка закончится."))


@rpc("authority", "call_remote", "reliable")
func _rx_lobby(players: int, secs: int) -> void:
	if _lobby == null:
		return
	# Ждущему следующего заезда общий статус лобби не показываем: он перетёр
	# бы объяснение, ПОЧЕМУ этот игрок стоит в лобби, на «Игроков: 1/4».
	if _wait_next_race:
		return
	if _net_started:
		_lobby.hide_screen()
		return
	_lobby.show_screen()
	# Все слоты заняты (людьми и «подключившимися» ботами) и ожидание
	# кончилось — сервер вот-вот начнёт отсчёт (см. _start_with_bots).
	if secs == 0 and players >= _cars.size():
		_lobby.set_status(Loc.t("Все в сборе — поехали!"))
		return
	var txt := Loc.t("Игроков: %d/%d") % [players, _cars.size()]
	if secs > 0:
		# Секунды ожидания в лобби не показываем (23.09, просьба игрока).
		txt += "\n" + Loc.t("Ждём игроков…")
	elif secs == -2:
		# Команда друзей ещё съезжается (сервер держит лобби, см.
		# Main._party_waiting).
		txt += "\n" + Loc.t("Ждём твою команду…")
	elif secs < 0:
		# Старт запрошен, но у кого-то ещё грузится игра — ждём всех,
		# чтобы никто не въехал в уже идущий заезд после загрузки.
		txt += "\n" + Loc.t("Ждём, пока у всех загрузится…")
	_lobby.set_status(txt)


@rpc("authority", "call_remote", "reliable")
func _rx_count(txt: String) -> void:
	# Страховка: отсчёт НОВОГО заезда не должен снова включить управление
	# финишировавшему (штатно до отсчёта придёт _rx_reset и сцена чистая).
	if _my_finished or _finished:
		return
	_net_started = true
	if _lobby:
		_lobby.hide_screen()
	if _count_label:
		_count_label.visible = true
	_pop_count(txt, UiKit.TEAL if txt == "GO!" else UiKit.YELLOW)
	if txt != "GO!":
		return
	# Яндекс Игры: геймплей начался (в сетевом заезде этого вызова не было —
	# GameplayAPI.start уходил только из оффлайн-отсчёта; найдено 21.09).
	GameState.platform_gameplay(true)
	# Управление включается по команде сервера: до GO! ввод не шлём.
	for c in _cars:
		c.controls_enabled = true
		# Соперники газуют в этот же миг — показываем их разгон сразу, а не
		# когда доедет запись (буфер + пинг; жалоба 09.09 «я всегда стартую
		# первым, другие отстают»). См. Car.net_predict_start.
		if c.net_role == Car.NetRole.PUPPET:
			c.net_predict_start()
	await get_tree().create_timer(0.7).timeout
	if is_inside_tree() and _count_label:
		_count_label.visible = false


## Канал 1 — отдельный от reliable-событий (выстрелы, эффекты, лобби):
## на канале 0 потерянный reliable-пакет задерживал бы и поток состояния
## (head-of-line blocking) — стандартная практика сетевых игр: развести
## высокочастотный поток и редкие надёжные события по каналам.
@rpc("authority", "call_remote", "unreliable_ordered", 1)
func _rx_state(xf: PackedFloat32Array, flags: PackedByteArray,
		hist := PackedFloat32Array()) -> void:
	var now := Time.get_ticks_msec() / 1000.0
	# Сначала ИСТОРИЯ — прошлые состояния из этого же пакета (протокол 18):
	# только продолжение записи того же автора (метка новее последней и не
	# дальше двух секунд). Текущее состояние ниже применяется всегда: смену
	# автора (метка прыгнула назад) ловит net_apply_snapshot.
	for i in _cars.size():
		var h := i * 11
		if h + 10 >= hist.size():
			break
		var c := _cars[i]
		var hs := hist[h + 10]
		if c.net_role == Car.NetRole.OWNED or hs < 0.0 \
				or hs <= c._snap_stamp or hs - c._snap_stamp > 120.0:
			continue
		c.net_apply_snapshot(Vector3(hist[h], hist[h + 1], hist[h + 2]),
				Quaternion(hist[h + 3], hist[h + 4], hist[h + 5],
						hist[h + 6]).normalized(),
				Vector3(hist[h + 7], hist[h + 8], hist[h + 9]), hs)
	# Диагностика ровности потока (читает tools/test_net.gd). Считать
	# приходы ОПРОСОМ из _physics_process нельзя: опрос идёт 60 раз в
	# секунду, снимки — тоже, и два прихода между кадрами сливаются в один.
	# Такой замер занижал поток до «43 из 60» даже на локалхосте, где терять
	# нечего. Поэтому счёт здесь, в самом обработчике.
	if _last_state_time > 0.0:
		var gap := now - _last_state_time
		_state_gap_sum += gap
		_state_gap_max = maxf(_state_gap_max, gap)
		_state_seen += 1
		# Крупные дыры печатаем поимённо: «средняя пауза» их прячет, а
		# видно на экране именно их (машина замирает и догоняет).
		# ПРИРОДУ дыры разбираем тут же — от неё зависит лечение, а «средняя
		# пауза» все три случая мешает в одну кучу:
		#   тиков≈дыре и кадров много — сервер работал, и мы опрашивали:
		#     пакеты копились в пути или в очереди отправки (клумпинг);
		#   тиков≈1 — сервер реально стоял (его фриз);
		#   кадров≈1 — стоял НАШ кадр, пакеты ждали в сокете.
		# Метка бота (слот без живого игрока) — часы САМОГО сервера.
		var srv := -1.0
		for i in _cars.size():
			var so := i * 11
			if so + 10 >= xf.size():
				break
			if i < _slot_taken.size() and not _slot_taken[i]:
				srv = xf[so + 10]
				break
		# Отставание воспроизведения подстраиваем под ЭТОТ канал прямо сейчас
		# (см. Car.net_note_gap): рвёт последняя миля, и рвёт по-разному в
		# разные минуты — фиксированные 0.35 c платили за худший случай всегда.
		if Net.is_client():
			# Формула буфера — прежняя, по сырому интервалу прихода: попытка
			# вычитать закрытые историей дыры и собственные фризы кадра
			# (02.09) опустила буфер ниже нужного, и соперники дёргались.
			Car.net_note_gap(gap)
		# ЗАМЕР ПРИРОДЫ ПОТЕРЬ: сколько снимков подряд не дошло. Метка бота —
		# часы сервера, поэтому разрыв меток и есть число пропавших. От этого
		# распределения зависит, поможет ли избыточность (лечит потери) или
		# нужен только буфер (лечит опоздания).
		if _loss_probe and srv >= 0.0:
			if _loss_prev >= 0.0:
				var miss := int(srv - _loss_prev) - 1
				if miss > 0:
					_loss_hist[miss] = int(_loss_hist.get(miss, 0)) + 1
					_loss_total += miss
			_loss_got += 1
			_loss_prev = srv
		if gap > 0.1:
			var ticks := -1
			if srv >= 0.0 and _srv_stamp_prev >= 0.0:
				ticks = int(srv - _srv_stamp_prev)
			print("[gap] снимки не шли %d мс (часы %s): тиков сервера %d, "
					% [int(gap * 1000.0),
					Time.get_time_string_from_system(), ticks]
					+ "наших кадров %d"
					% int(Engine.get_process_frames() - _gap_frames_prev))
		if srv >= 0.0:
			_srv_stamp_prev = srv
		_gap_frames_prev = Engine.get_process_frames()
	_last_state_time = now
	for i in _cars.size():
		var o := i * 11
		var f := i * 6
		if o + 10 >= xf.size() or f + 5 >= flags.size():
			break
		# Место — с сервера: у него все машины одного времени (см. _pack_state).
		if i < _net_place.size():
			_net_place[i] = int(flags[f + 4])
		var c := _cars[i]
		var pos := Vector3(xf[o], xf[o + 1], xf[o + 2])
		var rot := Quaternion(
				xf[o + 3], xf[o + 4], xf[o + 5], xf[o + 6]).normalized()
		var vel := Vector3(xf[o + 7], xf[o + 8], xf[o + 9])
		# СВОЯ машина клиент-авторитетна: её позицию, «жизнь» и «призрака»
		# сервер не правит вовсе (раньше подтяжка сюда и давала рывки).
		# Эффекты оружия по ней приходят отдельным RPC (_rx_fx), а от
		# сервера ей нужны только выданное боксом оружие и значок эффекта.
		if c.net_role != Car.NetRole.OWNED:
			c.net_apply_snapshot(pos, rot, vel, maxf(xf[o + 10], 0.0))
			c.alive = (int(flags[f + 1]) & 1) != 0
			# «Призрака» подливаем по чуть-чуть: пока сервер шлёт флаг,
			# таймер не гаснет, а кончился флаг — призрак снимается.
			# Через net_set_ghost, а не записью в _ghost_time: только там
			# заводится фаза мигания и снимаются контакты (31.08 —
			# «не вижу, что он мигает при появлении»).
			c.net_set_ghost((int(flags[f + 1]) & 2) != 0)
			# Дым из-под колёс соперника (протокол 22).
			c.net_set_smoke((int(flags[f + 1]) & 4) != 0)
			# След шин соперника (бит 8, 09.09).
			c.net_set_skid((int(flags[f + 1]) & 8) != 0)
			# Заморозка соперника (протокол 12): «синяя» шуба и заразность
			# при касании считаются по _freeze_time, а он у марионетки
			# ниоткуда не берётся. Своей машины это не касается — она
			# клиент-авторитетна, её замораживает _rx_fx.
			c.net_set_freeze(float(flags[f + 3]) * 0.1)
			# Щит соперника (протокол 21): сфера и её цвет — по снимку.
			c.net_set_shield(int(flags[f + 5]))
		var w := int(flags[f]) - 1
		# ПОДБОР БОКСА виден и на клиенте (03.09): раньше оружие менялось в
		# снимке МОЛЧА — ни вспышки, ни искр, и игрок не понимал, взял ли
		# бонус («проезжаю сквозь бонус, не собирая»). Сравниваем с
		# ПРОШЛЫМ СЕРВЕРНЫМ значением, а не с c.weapon: свой выстрел
		# обнуляет weapon у нас раньше, чем узнает сервер, и его снимок на
		# пинг «возвращал» бы оружие — вспышка была бы на каждый выстрел.
		if i < _net_weapon.size():
			if w >= 0 and w != _net_weapon[i] and _net_weapon[i] != -2 \
					and _net_started and c.alive:
				_pickup_fx(c.global_position)
			_net_weapon[i] = w
		c.weapon = w
		var kind := int(flags[f + 2]) - 2
		if kind >= 0:
			c.show_effect_icon(kind, 0.25)


## Клиент: мой рикошет о марионетку ЖИВОГО ИГРОКА или БОТА. Чужую машину
## моя половина рикошета не сдвинет — машина игрока клиент-авторитетна, а
## бот живёт на сервере; докладываем серверу, тот проверит и перешлёт
## толчок владельцу либо применит к боту (28.08: «при столкновении не могу
## его сдвинуть или поддеть»; 22.09 — то же про ботов: слот бота не в
## _slot_taken, и доклад по нему раньше не уходил вовсе).
func net_report_shove(victim: Car, dir: Vector3, closing: float,
		spin: float) -> void:
	if not Net.is_client() or Net.my_slot < 0:
		return
	var v := _cars.find(victim)
	if v < 0 or v >= _slot_taken.size():
		return
	if not _slot_taken[v] and (_bot_mask & (1 << v)) == 0:
		return
	# Не чаще, чем раз в 0.15 c на жертву: контакт может мигать серией.
	var now := Time.get_ticks_msec() / 1000.0
	if now - float(_shove_sent.get(v, -1.0e12)) < 0.15:
		return
	_shove_sent[v] = now
	_rx_shove.rpc_id(1, v, dir, closing, spin)


## Сервер: переслать эффект оружия владельцу машины (зовёт Car._forward_fx).
## Машина живого игрока клиент-авторитетна — физику эффекта применит он.
func net_forward_fx(car: Car, kind: int, args: Array) -> void:
	if not Net.is_server():
		return
	var slot := _cars.find(car)
	for pid: int in Net.slot_of_peer:
		if Net.slot_of_peer[pid] == slot:
			_rx_fx.rpc_id(pid, kind, args)
			return


## Сервер: машину уничтожили — показать это ВСЕМ клиентам (зовёт
## Car.destroy). Владельцу эффект уезжает отдельно (NetFx.DESTROY): он свою
## машину взрывает и переставляет сам. Остальные раньше не видели НИЧЕГО —
## соперник просто переезжал снимками к месту появления и выглядел как
## спокойно едущий дальше (жалоба 31.08).
func net_broadcast_destroy(car: Car) -> void:
	if not Net.is_server():
		return
	var idx := _cars.find(car)
	if idx < 0:
		return
	_rx_destroy_fx.rpc(idx)


@rpc("authority", "call_remote", "reliable")
func _rx_destroy_fx(idx: int) -> void:
	if idx < 0 or idx >= _cars.size():
		return
	var car := _cars[idx]
	# Своя машина взрывается по _rx_fx DESTROY (она клиент-авторитетна):
	# второй взрыв здесь только удвоил бы вспышку.
	if car.net_role == Car.NetRole.OWNED:
		return
	car.net_show_destroy()


## Сервер: мина рванула — показать взрыв клиентам (зовёт Mine._try_trigger).
## У клиентов мина ИНЕРТНА (только картинка) и о срабатывании не знает:
## без этого она молча лежала бы на дороге до конца жизни, а машины рядом
## разлетались бы «сами по себе».
func net_broadcast_mine_blast(at: Vector3) -> void:
	if not Net.is_server():
		return
	_rx_mine_fx.rpc(at)


@rpc("authority", "call_remote", "reliable")
func _rx_mine_fx(at: Vector3) -> void:
	if not at.is_finite():
		return
	# Инертную копию, которая рванула, убираем: она своей жизнью не живёт.
	for node in get_children():
		var m := node as Mine
		if m != null and m.global_position.distance_to(at) < 3.0:
			m.queue_free()
	FlashFx.spawn(self, at, 3.2, Color(1.0, 0.4, 0.1))
	FxKit.ring(self, at, 5.5, Color(1.0, 0.5, 0.12))
	FxKit.smoke_burst(self, at + Vector3.UP * 0.5, 14, 1.4)
	SparksFx.spawn(self, at + Vector3.UP * 0.3, 12.0)
	FxKit.fire_burst(self, at + Vector3.UP * 0.2)
	FxKit.scorch(self, at, 2.8)


## Сервер: авиаудар — клиентам уезжают ТОЧКИ падения (зовёт Car._use_airstrike).
func net_broadcast_airstrike(car: Car, spots: PackedVector3Array) -> void:
	if not Net.is_server():
		return
	_rx_airstrike_fx.rpc(_cars.find(car), spots)


@rpc("authority", "call_remote", "reliable")
func _rx_airstrike_fx(idx: int, spots: PackedVector3Array) -> void:
	if spots.is_empty():
		return
	var strike := Airstrike.new()
	strike.inert = true
	strike.track = _track
	strike.target = _cars[idx] if idx >= 0 and idx < _cars.size() else null
	strike.preset_spots = spots
	add_child(strike)


## Сервер: снаряд погас (попал / о стену) — клиентам гасить инертную копию в
## этой точке, иначе она летела бы дальше сквозь уже поражённую машину
## (зовёт Projectile._boom).
func net_broadcast_proj_boom(at: Vector3, freeze: bool) -> void:
	if not Net.is_server():
		return
	_rx_proj_fx.rpc(at, freeze)


@rpc("authority", "call_remote", "reliable")
func _rx_proj_fx(at: Vector3, freeze: bool) -> void:
	if not at.is_finite():
		return
	# Копия отстаёт от серверного снаряда на пинг (родилась позже) — берём
	# ближайшую живую того же вида и гасим её В ТОЧКЕ сервера.
	var best: Projectile = null
	var best_d := 40.0
	for node in get_children():
		var pr := node as Projectile
		if pr == null or pr.freeze != freeze or not pr.inert:
			continue
		var d := pr.global_position.distance_to(at)
		if d < best_d:
			best_d = d
			best = pr
	if best != null:
		best.global_position = at
		best._boom()


## Сервер: волна глушилки кого-то накрыла — клиентам вспышку в этой
## точке. Сама волна летит дальше и глушит всех по пути (просьба игрока
## 11.09: «гаснет от времени, а не от первого столкновения»), поэтому
## попадание видно только по вспышке на жертве.
func net_broadcast_wave_hit(at: Vector3) -> void:
	if not Net.is_server():
		return
	_rx_wave_fx.rpc(at)


@rpc("authority", "call_remote", "reliable")
func _rx_wave_fx(at: Vector3) -> void:
	if not at.is_finite():
		return
	# Волну копия ведёт сама (она живёт свой срок), с сервера приезжает
	# только отметка попадания — вспышка и колечко на жертве.
	FlashFx.spawn(self, at, 1.2, Color(0.4, 0.95, 1.0))
	FxKit.ring(self, at, ScrambleWave.HIT_R * 0.6, Color(0.4, 0.95, 1.0))


## По НАШЕЙ машине применили оружие — физику эффекта (толчок, закрутку,
## телепорт «призрака») считаем мы: машина клиент-авторитетна, и иначе
## игрок удара просто не почувствовал бы.
@rpc("authority", "call_remote", "reliable")
func _rx_fx(kind: int, args: Array) -> void:
	if _car == null or _car.net_role != Car.NetRole.OWNED:
		return
	match kind:
		Car.NetFx.DESTROY:
			_car.destroy()
		Car.NetFx.BLAST:
			if args.size() >= 4:
				_car.push_from_blast(args[0], args[1], args[2], args[3])
		Car.NetFx.FREEZE:
			if args.size() >= 1:
				_car.apply_freeze(args[0])
		Car.NetFx.SCRAMBLE:
			if args.size() >= 1:
				_car.apply_scramble(args[0])
		Car.NetFx.OIL:
			_car.apply_oil_slip()
		Car.NetFx.OIL_SLOW:
			_car.apply_oil_slow()
		Car.NetFx.SHIELD:
			if args.size() >= 2:
				_car.apply_shield(int(args[0]), float(args[1]))
		Car.NetFx.SHIELD_SLOW:
			_car.apply_shield_slow()
		Car.NetFx.BOOST:
			_car.apply_boost(args.size() >= 1 and args[0])
		Car.NetFx.SLOW:
			if args.size() >= 1:
				_car.apply_speed_cut(args[0])
		Car.NetFx.SHOVE:
			if args.size() >= 4:
				var a := int(args[0])
				_car.apply_net_shove(
						_cars[a] if a >= 0 and a < _cars.size() else null,
						args[1], args[2], args[3])


## Живых игроков на все слоты не нашлось — свободные забрали боты. Лобби
## показывает их машины и ники КАК ОБЫЧНЫХ ИГРОКОВ: бот не должен
## отличаться от человека (01.09), поэтому ни слова «бот» на экране.
## Боты «подключаются» по одному (_tick_bot_plan), маска растёт; бит
## пропадает, когда слот бота отдан живому игроку. Статус лобби сервер
## шлёт следом (_rx_lobby) — здесь только подиумы.
@rpc("authority", "call_remote", "reliable")
func _rx_bots(mask: int) -> void:
	_bot_mask = mask
	if _lobby == null:
		return
	_update_lobby_slots()


## Сколько слотов занято живыми игроками (по нашей маске _slot_taken).
func _taken_count() -> int:
	var n := 0
	for t in _slot_taken:
		if t:
			n += 1
	return n


## Слот занял или освободил живой игрок. Стрелку и точку на карте НЕ
## трогаем: они висят над всеми соперниками (бот неотличим от игрока —
## 01.09), а маска занятых нужна лобби и сетевой кухне (по слоту без
## живого игрока _rx_state берёт метку часов сервера).
@rpc("authority", "call_remote", "reliable")
func _rx_slot_taken(slot: int, taken: bool) -> void:
	if slot < 0 or slot >= _slot_taken.size():
		return
	_slot_taken[slot] = taken
	if taken:
		# Слот занят в момент ENet-подключения — машина и имя игрока
		# приедут после его hello. Свой слот ещё не выдан и подсказки нет —
		# это, скорее всего, МЫ (сервер объявляет наш слот сразу при нашем
		# подключении): рисуем свою машину, а не «подключается…».
		if Net.my_slot < 0 and Net.slot_hint < 0:
			Net.slot_hint = slot
		elif slot != Net.my_slot and slot != Net.slot_hint:
			_slot_pending[slot] = true
	else:
		_slot_pending.erase(slot)
	_update_lobby_slots()


## Сервер отказал (несовпадение версий и т.п.) — показываем причину и
## больше не стучимся. Соединение рвёт сервер, ретраи глушим слотом-«−2».
@rpc("authority", "call_remote", "reliable")
func _rx_kick(reason: String) -> void:
	Net.my_slot = -2   # не −1: _say_hello перестаёт повторять hello
	_kicked = true     # чтобы «связь потеряна» не перетёрло причину
	# Выброшен посреди заезда (бездействие, 22.09) — руль отнимаем сразу.
	if _car != null and is_instance_valid(_car):
		_car.controls_enabled = false
	if _lobby:
		_lobby.set_status(Lobby.with_exit_hint(Loc.server(reason)))
		_lobby.show_screen()


## Прогресс всех машин для подсевшего к идущему заезду: без него круги и
## место считались бы с нуля и HUD врал бы до конца заезда.
@rpc("authority", "call_remote", "reliable")
func _rx_progress(progress: PackedFloat32Array, laps: PackedInt32Array) -> void:
	for i in mini(progress.size(), _progress.size()):
		_progress[i] = progress[i]
	for i in mini(laps.size(), _laps_done.size()):
		_laps_done[i] = laps[i]
	# _last_offset — по фактическим позициям, иначе первый же кадр счёта
	# прибавил бы к прогрессу разницу «ноль → текущая точка трассы».
	for i in _cars.size():
		_cars[i].reset_track_offset()
		_last_offset[i] = _cars[i].track_offset


## Клиент подсел к уже идущему заезду — отсчёта не будет, включаемся сразу.
## xf — где сейчас едет НАША машина (её вёл бот, пока слот пустовал): своя
## сцена построена с нуля и машина стоит на стартовой решётке, так что без
## этой пересадки игрок появлялся у старта посреди заезда, а у остальных
## его машина прыгала с трассы к решётке.
@rpc("authority", "call_remote", "reliable")
func _rx_race_running(xf: PackedFloat32Array) -> void:
	if _my_finished or _finished:
		return
	_net_started = true
	if _lobby:
		_lobby.hide_screen()
	if _count_label:
		_count_label.visible = false
	if xf.size() >= 7 and _car != null and _car.net_role == Car.NetRole.OWNED:
		var pos := Vector3(xf[0], xf[1], xf[2])
		if pos.is_finite() and pos.length() < 600.0:
			_car.global_transform = Transform3D(
					Basis(Quaternion(xf[3], xf[4], xf[5], xf[6]).normalized()),
					pos)
			_car.linear_velocity = Vector3.ZERO
			_car.angular_velocity = Vector3.ZERO
			_car.reset_track_offset()
			_last_offset[_my_index()] = _car.track_offset
	for c in _cars:
		c.controls_enabled = true


## Машина i финишировала (порядок пересечения решает сервер). Своя —
## баннер и снятое управление; чужая — race_over для порядка.
@rpc("authority", "call_remote", "reliable")
func _rx_car_finished(i: int, place: int, race_ms := 0, lap_ms := 0) -> void:
	if i < 0 or i >= _cars.size():
		return
	var car := _cars[i]
	car.race_over = true
	# Время гонки и лучший круг — в таблицу мест (протокол 23).
	_finish_ms[i] = maxi(0, race_ms)
	if lap_ms > 0:
		_best_lap_ms[i] = lap_ms
	# Порядок финиша — истина сервера, и клиент ОБЯЗАН занести его в свой
	# _finish_order: место в HUD слева считает _place_of, и с пустым списком
	# доехавшие продолжали «соревноваться» прогрессом — слева «МЕСТО 2/4»,
	# а на баннере по центру честное «МЕСТО 3 ИЗ 4». Кладём по месту, а не
	# append: RPC надёжный и упорядоченный, но так дубль не собьёт список.
	if not _finish_order.has(i):
		while _finish_order.size() < place:
			_finish_order.append(-1)
		_finish_order[place - 1] = i
	# Ждущему следующего заезда (_wait_next_race) эту гонку ехал бот: ни
	# баннера, ни опыта и монет за чужой финиш (как в _rx_finish).
	if i == _my_index() and car.net_role == Car.NetRole.OWNED \
			and not _wait_next_race:
		car.controls_enabled = false
		_show_finish(place)
	_refresh_results()


@rpc("authority", "call_remote", "reliable")
func _rx_finish(laps := PackedInt32Array()) -> void:
	# Ждущий следующего заезда в этом не участвовал — баннер «ФИНИШ! МЕСТО N»
	# и опыт за чужую гонку ему не положены (сидит в лобби до _rx_reset).
	if _wait_next_race:
		return
	for i in mini(laps.size(), _best_lap_ms.size()):
		if laps[i] > 0:
			_best_lap_ms[i] = laps[i]
	_finish_race()


## Рекорды трассы от сервера (протокол 23): при hello — текущие (flag 0),
## дальше — каждый новый: 1 — круг, 2 — гонка (анонс на экране).
@rpc("authority", "call_remote", "reliable")
func _rx_records(lap_ms: int, lap_name: String, race_ms: int,
		race_name: String, flag: int) -> void:
	_records = {lap_ms = lap_ms, lap_name = lap_name, race_ms = race_ms,
			race_name = race_name}
	if flag == 1:
		_record_lap_new = true
	elif flag == 2:
		_record_race_new = true
	if flag > 0:
		_announce_record(flag == 1, lap_name if flag == 1 else race_name,
				lap_ms if flag == 1 else race_ms)
	_refresh_results()


## Сервер перезапустил трассу после заезда — перезапускаемся и мы, иначе
## останемся в старой сцене с баннером финиша и получим следующий отсчёт
## прямо в неё (можно было ехать «после финиша»). Соединение живо, слот
## освобождаем: новая сцена представится сервером заново (_say_hello).
@rpc("authority", "call_remote", "reliable")
func _rx_reset() -> void:
	if _net_lost or _kicked or not is_inside_tree():
		return
	# УЧАСТНИК заезда в следующий не едет (просьба 09.09: следующая гонка не
	# начинается сама, все сперва попадают в гараж): отсоединяемся и
	# остаёмся с таблицей мест до Enter/Esc. Перезагружается только тот,
	# кто ждал следующего заезда в лобби (_wait_next_race) — он не ехал.
	if not _wait_next_race:
		# Отложенно: рвать соединение прямо внутри обработчика RPC не стоит.
		_detach_after_race.call_deferred()
		return
	print("[net] сервер начал новый заезд — перезагружаем сцену%s" % _mem_note())
	# Слот за нашим пиром остаётся тот же — лобби новой сцены сразу покажет
	# нашу машину в нём (welcome подтвердит).
	if Net.my_slot >= 0:
		Net.slot_hint = Net.my_slot
	Net.my_slot = -1
	_rebuilding = true
	get_tree().reload_current_scene()


## Заезд окончен, сервер перезапускает трассу — мы больше не в сети: рвём
## соединение (сервер не посадит нас в новое лобби), замораживаем машины и
## перестаём считать физику заезда; на экране остаётся таблица мест, Enter
## и Esc ведут в гараж как прежде. Сцена НЕ становится оффлайн-заездом:
## _physics_process выходит по _detached первым делом.
func _detach_after_race() -> void:
	if _detached:
		return
	_detached = true
	print("[net] заезд окончен, отсоединяемся — итог на экране до Enter")
	Net.leave()
	for c in _cars:
		c.controls_enabled = false
		c.race_over = true
		c.freeze_mode = RigidBody3D.FREEZE_MODE_KINEMATIC
		c.freeze = true
	if _lobby:
		_lobby.hide_screen()
	_refresh_results()


## Память и объекты — одной строкой. Клиент 26.08 закрывался НАСМЕРТЬ
## ровно на перезагрузке сцены после заезда, а перезагрузка — это разом
## снос всей графики заезда и постройка новой. Если дело в накопленном за
## гонку (узлы эффектов, следы шин, меши трассы), это видно в цифрах ДО
## сноса: печатаем их при готовности сцены и при каждом reset, чтобы у
## живого игрока в user://logs осталась улика, а не только факт закрытия.
func _mem_note() -> String:
	return " [память %.0f МБ, узлов %d, объектов %d]" % [
			Performance.get_monitor(Performance.MEMORY_STATIC) / 1048576.0,
			Performance.get_monitor(Performance.OBJECT_NODE_COUNT),
			Performance.get_monitor(Performance.OBJECT_COUNT)]


@rpc("authority", "call_remote", "reliable")
func _rx_weapon_fx(idx: int, kind: int, pos: Vector3, dir: Vector3,
		step := 0) -> void:
	if idx < 0 or idx >= _cars.size():
		return
	# Эхо СВОЕГО выстрела: картинка уже нарисована в момент нажатия
	# (_client_tick), вторая — с задержкой на пинг — рисовалась бы поверх
	# и «двоила» выстрел (вторая ракета, второе пятно масла).
	if idx == _my_index() and kind == _fx_predicted_kind \
			and Time.get_ticks_msec() / 1000.0 - _laser_predicted < 1.0:
		_fx_predicted_kind = -1
		return
	_spawn_weapon_visual(kind, pos, dir, _cars[idx], step)


## Сервер зовёт это из Car.use_weapon — чтобы клиенты УВИДЕЛИ выстрел.
func net_broadcast_weapon(car: Car, kind: int) -> void:
	if not Net.is_server():
		return
	var idx := _cars.find(car)
	if idx < 0:
		return
	# По сырым данным владельца — как сам выстрел (Car.use_weapon).
	_rx_weapon_fx.rpc(idx, kind, car.true_position(), car.true_forward(),
			car.wstep(kind))


## Клиентская КОПИЯ выстрела — только картинка. Мины, масло и снаряды
## здесь ИНЕРТНЫ: попадания и толчки считает сервер, а его результат и так
## приезжает в снимках. Если бы копии работали по-настоящему, машину било
## бы дважды — и по-разному на каждом экране.
## shooter — машина стрелявшего: луч лазера и волна глушилки ЕДУТ С НЕЙ
## (см. LaserFx), а не висят там, где нажали.
## step — ступень оружия стрелявшего (магазин, протокол 20): копия
## повторяет то, что видно глазом, — две мины, крупный снаряд и пятно,
## длинный луч, быстрая волна (см. Car.use_weapon).
func _spawn_weapon_visual(kind: int, pos: Vector3, dir: Vector3,
		shooter: Car = null, step := 0) -> void:
	match kind:
		Weapons.MINE:
			var right := Vector3(-dir.z, 0.0, dir.x)
			for sx: float in Weapons.mine_offsets(step):
				var m := Mine.new()
				m.inert = true
				add_child(m)
				m.global_position = pos - dir * 2.4 + right * sx + Vector3.UP * 0.1
		Weapons.ROCKET, Weapons.FREEZE:
			var pr := Projectile.new()
			pr.inert = true
			pr.direction = dir
			pr.freeze = kind == Weapons.FREEZE
			pr.shooter = shooter
			if pr.freeze:
				pr.speed_mult = 1.2 if step >= 2 else 1.0
			else:
				pr.hit_mult = 1.15 if step >= 1 else 1.0
				pr.homing = step >= 2
				# Ракета III ведёт лидера (см. Car.use_weapon). Копия у
				# клиента считает цель по СВОЕЙ картине гонки — попадание
				# всё равно решает сервер, копии нужен только курс.
				if step >= 3:
					pr.life_mult = 1.8
					pr.hunt = chase_target(shooter)
			add_child(pr)
			pr.global_position = pos + dir * 2.3 + Vector3.UP * 0.55
		Weapons.OIL:
			var oil := OilSlick.new()
			oil.inert = true
			oil.size_mult = 1.4 if step >= 3 else (1.15 if step >= 1 else 1.0)
			add_child(oil)
			oil.global_position = pos - dir * 3.0 + Vector3.UP * 0.12
		Weapons.MAGNET:
			FlashFx.spawn(self, pos + Vector3.UP * 0.5, 3.2,
					Color(0.8, 0.3, 1.0))
			FxKit.ring(self, pos, 5.0, Color(0.8, 0.3, 1.0))
			FxKit.lightning_burst(self, pos + Vector3.UP * 0.8,
					Color(0.85, 0.4, 1.0), 7, 1.4)
		Weapons.LASER:
			LaserFx.spawn(self, pos + Vector3.UP * 0.5, dir,
					Car.laser_range_for(step), shooter, Car.laser_lifetime_for(step))
		Weapons.SCRAMBLE:
			var wave := ScrambleWave.new()
			wave.inert = true
			wave.track = _track
			wave.direction = dir
			wave.speed_mult = 1.3 if step >= 2 else 1.0
			add_child(wave)
			wave.global_position = pos + dir * 2.3 + Vector3.UP * 0.55
			# Волна радиуса действия от стрелявшего — как у него самого.
			FxKit.ring(self, pos, ScrambleWave.HIT_R, Color(0.4, 0.95, 1.0))
		Weapons.AIRSTRIKE:
			# Точки падения приезжают отдельным событием (_rx_airstrike_fx):
			# копия, выбиравшая лидера и разброс сама, рисовала тени не там,
			# где сервер на самом деле убивал.
			pass
		Weapons.BOOST:
			FlashFx.spawn(self, pos + Vector3.UP * 0.5, 1.2,
					Color(0.3, 0.9, 1.0))
			FxKit.ring(self, pos, 2.2, Color(0.3, 0.9, 1.0))
		Weapons.SHIELD:
			# Сама сфера у марионетки берётся из снимка (net_set_shield), у
			# своей машины — из NetFx.SHIELD; здесь только вспышка включения
			# цветом уровня (0/I — голубой, II — жёлтый, III — красный).
			var sc: Color = Car.SHIELD_COLORS[clampi(maxi(1, step), 0, 3)]
			FlashFx.spawn(self, pos + Vector3.UP * 0.5, 1.6, sc)
			FxKit.ring(self, pos, 3.0, sc)


## Обновить экран лобби: какие слоты заняты живыми игроками и на каких
## машинах они приехали (ростер сервер рассылает при каждом изменении).
func _update_lobby_slots() -> void:
	if _lobby == null:
		return
	# Пока welcome не пришёл, свой слот — по подсказке (Net.slot_hint), и в
	# нём СВОЯ машина с СВОИМ именем (ростер и имена сервера ещё не наши).
	var mine := Net.my_slot if Net.my_slot >= 0 else Net.slot_hint
	for s in _slot_taken.size():
		var id := _roster[s] if s < _roster.size() else ""
		var is_me := s == mine
		var pname := car_label(s)
		if is_me and (Net.my_slot < 0 or s >= _names.size()
				or _names[s] == ""):
			id = GameState.selected_car_id
			pname = GameState.display_name()
		_lobby.set_slot(s, _slot_taken[s], id, is_me,
				(_bot_mask & (1 << s)) != 0, pname,
				_slot_pending.has(s), not is_me and Social.is_mate(pname))


# ════════════════════ ЛЕНТА СОБЫТИЙ ОРУЖИЯ ════════════════════
# «Player 1 [иконка] → Player 2»: кто по кому применил оружие. Попадания
# знает только сервер (у клиентов оружие — инертная картинка) или
# оффлайн-игра, поэтому события порождаются там и рассылаются RPC.

const FEED_MAX := 5        # больше записей разом не держим
const FEED_LIFETIME := 7.0 # сколько запись висит до угасания, с
# Раньше этого запись НЕЛЬЗЯ вытеснить новой: в разгар боя события идут
# чаще, чем раз в секунду, и без этого порога записи сменялись быстрее,
# чем их успеваешь прочитать. Лишние события ждут в _feed_pending.
const FEED_MIN_SHOW := 4.0


## Имя машины для ленты, лобби и анонсов: живой игрок — как представился,
## бот — ник из PlayerNames. Запас «Player N» — только пока клиент ещё не
## получил имена с сервера (_rx_names).
func car_label(i: int) -> String:
	if i >= 0 and i < _names.size() and _names[i] != "":
		return _names[i]
	return "Player %d" % (i + 1)


## Оружие attacker подействовало на victim (зовёт Car.notify_hit_by).
func report_weapon_hit(attacker: Car, victim: Car, kind: int) -> void:
	if attacker == null or victim == null or attacker == victim:
		return
	var ai := _cars.find(attacker)
	var vi := _cars.find(victim)
	if ai < 0 or vi < 0:
		return
	if Net.is_server():
		_rx_weapon_event.rpc(ai, vi, kind)
	elif not Net.is_client():
		_show_weapon_event(ai, vi, kind)


@rpc("authority", "call_remote", "reliable")
func _rx_weapon_event(ai: int, vi: int, kind: int) -> void:
	_show_weapon_event(ai, vi, kind)


## Событие для ленты. Счётчик серий — сразу (_register_kill), а сама
## запись — через очередь _feed_pending: на экран попадает, когда есть
## место или старейшая запись провисела хотя бы FEED_MIN_SHOW.
func _show_weapon_event(ai: int, vi: int, kind: int) -> void:
	if _feed_box == null:
		return
	if kind in LETHAL_KINDS:
		_register_kill(ai, vi)
	# Глушилку одним значком над крышей не объяснить: игрок должен понять,
	# ПОЧЕМУ машина едет не туда, а не решить, что игра сломалась.
	if kind == Weapons.SCRAMBLE and vi == _my_index() and _announcer != null:
		_announcer.small(Loc.t("Управление сбито: лево и право поменялись!"), "red")
	_feed_pending.append([ai, vi, kind])
	if _feed_pending.size() > FEED_MAX:
		_feed_pending.pop_front()
	_pump_feed()


## Выпустить ожидающие события на экран (зовёт _process и новые события).
func _pump_feed() -> void:
	if _feed_box == null or _feed_pending.is_empty():
		return
	var now := Time.get_ticks_msec() / 1000.0
	while not _feed_pending.is_empty():
		if _feed_box.get_child_count() >= FEED_MAX:
			var oldest := _feed_box.get_child(0)
			if now - float(oldest.get_meta("born", 0.0)) < FEED_MIN_SHOW:
				return   # все записи ещё свежие — событие подождёт
			oldest.free()
		var e: Array = _feed_pending.pop_front()
		_add_feed_entry(e[0], e[1], e[2], now)


## Запись в ленту: имя, иконка оружия, стрелка, жертва. Висит
## FEED_LIFETIME и угасает.
func _add_feed_entry(ai: int, vi: int, kind: int, now: float) -> void:
	var entry := PanelContainer.new()
	entry.set_meta("born", now)
	var sb := UiKit.steel_box()
	sb.content_margin_left = 12.0
	sb.content_margin_right = 12.0
	sb.content_margin_top = 5.0
	sb.content_margin_bottom = 5.0
	entry.add_theme_stylebox_override("panel", sb)
	entry.size_flags_horizontal = Control.SIZE_SHRINK_END
	var row := HBoxContainer.new()
	row.add_theme_constant_override("separation", 8)
	entry.add_child(row)
	_feed_name(row, ai)
	var icon := TextureRect.new()
	icon.texture = Weapons.icon(kind)
	icon.expand_mode = TextureRect.EXPAND_IGNORE_SIZE
	icon.stretch_mode = TextureRect.STRETCH_KEEP_ASPECT_CENTERED
	icon.custom_minimum_size = Vector2(26, 26)
	icon.size_flags_vertical = Control.SIZE_SHRINK_CENTER
	icon.tooltip_text = Weapons.display_name(kind)
	row.add_child(icon)
	var arrow := _make_label(row, "→", 16, Color(1, 1, 1, 0.7), 4)
	arrow.size_flags_vertical = Control.SIZE_SHRINK_CENTER
	_feed_name(row, vi)
	_feed_box.add_child(entry)
	var tw := entry.create_tween()
	tw.tween_interval(FEED_LIFETIME)
	tw.tween_property(entry, "modulate:a", 0.0, 0.8)
	tw.tween_callback(entry.queue_free)


## Имя в ленте: своё — зелёное (как стрелка над машиной), чужие — жёлтые.
func _feed_name(parent: Node, idx: int) -> void:
	var l := _make_label(parent, car_label(idx), 16,
			UiKit.GREEN_ME if idx == _my_index()
			else Color(1, 0.9, 0.45), 4)
	l.size_flags_vertical = Control.SIZE_SHRINK_CENTER


# ════════════════════ ВСПЛЫВАЮЩИЕ АНОНСЫ ════════════════════
# Крупные события гонки штампуются табличками по центру экрана
# (Announcer): серии убийств, первая кровь, последний круг, лидерство,
# личные «вас уничтожил…». Работает и оффлайн, и на клиенте: события
# оружия приезжают через _rx_weapon_event, прогресс — в снимках.

## Летальное попадание: серия убийств (окно KILL_STREAK_WINDOW — лазер и
## авиаудар кладут нескольких за раз), первая кровь, личные анонсы.
func _register_kill(ai: int, vi: int) -> void:
	if vi == _my_index():
		_my_deaths += 1   # в статистику (см. _show_finish)
	if _announcer == null:
		return
	var now := Time.get_ticks_msec() / 1000.0
	var streak: Dictionary = _kill_streak.get(ai, {"count": 0, "time": -10.0})
	if now - streak["time"] > KILL_STREAK_WINDOW:
		streak["count"] = 0
	streak["count"] += 1
	streak["time"] = now
	_kill_streak[ai] = streak

	if not _first_blood_done:
		_first_blood_done = true
		_announcer.big(Loc.t("ПЕРВАЯ КРОВЬ!"), car_label(ai), "orange")
	match streak["count"]:
		2: _announcer.big(Loc.t("ДВОЙНОЕ УБИЙСТВО!"), car_label(ai), "red")
		3: _announcer.big(Loc.t("ТРОЙНОЕ УБИЙСТВО!"), car_label(ai), "red")

	var me := _my_index()
	if vi == me:
		_announcer.small(Loc.t("Вас уничтожил %s") % car_label(ai), "red")
	elif ai == me:
		_my_kills += 1   # копилка опыта за заезд (см. _show_finish)
		_announcer.small(Loc.t("%s уничтожен!") % car_label(vi), "teal")


## Ежекадровые проверки для анонсов: последний круг и смена лидерства.
## Зовётся из _process только там, где есть HUD (не на сервере).
func _tick_announcements(delta: float) -> void:
	if _announcer == null:
		return
	var racing: bool = _car.controls_enabled and not _finished \
			and not _my_finished
	if racing:
		_race_time += delta

	# Последний круг — один раз, когда МОЯ машина на него выехала.
	if racing and not _last_lap_told \
			and _laps_done[_my_index()] == LAPS - 1:
		_last_lap_told = true
		_announcer.big(Loc.t("ПОСЛЕДНИЙ КРУГ!"), "", "yellow")

	# Лидерство: место 1 с дебаунсом 0.8 с (борьба бок-о-бок не должна
	# сыпать анонсы очередью). Первые секунды после старта молчим —
	# состояние только устанавливается.
	if not racing:
		return
	var leading := _player_place() == 1
	if leading == _lead_shown:
		_lead_flip_time = 0.0
		return
	_lead_flip_time += delta
	if _lead_flip_time < 0.8:
		return
	_lead_flip_time = 0.0
	_lead_shown = leading
	if _race_time < 5.0:
		return   # стартовая раздача мест — не событие
	if leading:
		_announcer.big(Loc.t("ВЫ ЛИДЕР!"), "", "teal")
	else:
		_announcer.small(Loc.t("Лидерство потеряно"), "red")


## Уход со сцены заезда (Esc, возврат в гараж, обрыв) — для Яндекс Игр
## геймплей закончился, даже если финиша не было.
func _exit_tree() -> void:
	GameState.platform_gameplay(false)
	GameState.keep_materials(self)   # браузер: шейдеры переживают сцену
