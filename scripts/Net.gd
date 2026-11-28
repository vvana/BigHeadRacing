extends Node
## Сетевой слой (autoload Net). Модель — ВЫДЕЛЕННЫЙ СЕРВЕР: на VDS крутится
## headless-экземпляр игры, он считает всю гонку (2 слота игроков + боты) и
## рассылает состояние. Клиенты шлют только ввод. Никто из игроков не хостит,
## поэтому преимущества «нулевого пинга у хозяина» ни у кого нет.
##
## Запуск сервера:  godot --headless --path . res://scenes/Main.tscn -- --server
##   [--port=N --social-port=M]. Адрес по умолчанию лежит в user://net.cfg,
## порт — от СБОРКИ: боевая (RuStore, dist/) бьёт в ворота PORT, тестовая
## (запуск из редактора / play.bat, пресеты «… (test)» с фичей test_server)
## — в PORT_TEST, где на том же VDS крутится тестовый сервер (15.09, см.
## server/README.md и «Обновить тестовый сервер.bat»).

enum Mode { OFFLINE, SERVER, CLIENT }

const PORT := 9977
## Тестовый сервер (15.09): второй экземпляр игры на том же VDS, по нему
## проверяем свежий код, пока боевой (PORT) играет с версией из RuStore.
## Комнаты тестового — PORT_TEST+1…+ROOMS_MAX (9878…9880), друзья —
## Social.SOCIAL_PORT_TEST (9890). С боевыми диапазонами не пересекается.
const PORT_TEST := 9877
## DEV-сервер (22.11.2026): третий экземпляр на том же VDS, ТОЛЬКО для
## запуска из редактора / play.bat (is_dev_build). Тестовый (PORT_TEST)
## держит Яндекс (веб-ворота 9870) и тестовые APK — его код нельзя менять
## когда вздумается; dev обновляется «Обновить dev-сервер.bat» в любой
## момент, хоть с бампом протокола. Комнаты 9778…9780, друзья —
## Social.SOCIAL_PORT_DEV (9790).
const PORT_DEV := 9777
## WebSocket-ворота для ВЕБ-сборки (Яндекс Игры, 17.09): в браузере UDP
## нет, поэтому web-клиент ходит по WebSocket к ОТДЕЛЬНОМУ экземпляру
## сервера (`--server --ws --port=N`), комнаты — N+1…+ROOMS_MAX (тот же
## Rooms.gd, ключ --ws наследуется). Снаружи — wss://WS_HOST/ws/<порт>:
## Caddy на VDS снимает TLS и проксирует на 127.0.0.1:<порт> (см.
## server/README.md); при локальной проверке сборки — ws://127.0.0.1:<порт>.
## С UDP-игроками веб не пересекается: у них свои ворота (PORT/PORT_TEST),
## а RPC-протокол один на всех (PROTOCOL).
const WS_PORT := 9970
const WS_PORT_TEST := 9870
const WS_HOST := "daf.autovsauto.ru"
const WS_PATH := "/ws/%d"
## Версия сетевого протокола. ПОДНИМАТЬ при любом несовместимом изменении
## RPC (сигнатуры, формат снимка, каналы): сервер не пускает клиента с
## другой версией с внятным сообщением — иначе рассинхрон версий выглядит
## как загадочные «игра сломалась» (RPC молча отбрасываются). История:
## 1 — сервер считает всех, 2 — клиент-авторитетные машины игроков,
## 3 — проверка версии + канал состояния + прогресс позднего входа,
## 4 — пофинишный финиш (_rx_car_finished),
## 5 — лента событий оружия (_rx_weapon_event; новый @rpc-метод сдвигает
##     таблицу RPC-идентификаторов — старые клиенты несовместимы),
## 6 — 4 игрока + синхронный старт из лобби + перезапуск клиентов после
##     заезда (_rx_reset — новый @rpc-метод, сдвиг таблицы) + случайная
##     трасса заезда (_rx_track — тоже новый @rpc-метод; один бамп на обе
##     параллельные правки, как договаривались для 5).
## 7 — подсевший к идущему заезду встаёт НА МЕСТО своей машины, а не на
##     стартовую решётку (_rx_race_running получил аргумент), и лобби
##     показывает, какие слоты заняли боты (_rx_bots — новый @rpc-метод).
## 8 — опоздавший к идущему заезду (позже JOIN_LATE_MAX) в него больше НЕ
##     подсаживается, а ждёт в лобби следующего (_rx_lobby_wait_next —
##     новый @rpc-метод, сдвиг таблицы RPC-идентификаторов).
## 9 — метка тика автора в состояниях (11-е число в _rx_pstate и в снимке
##     _rx_state): по ней клиентские буферы строят ровную шкалу машин
##     живых игроков — без неё соперник-игрок дёргался даже на локалхосте.
## 10 — параллельные заезды-«комнаты» (Rooms.gd): игрок, которому нет места
##      (слоты заняты или опоздал к идущему заезду), перенаправляется в
##      свободный заезд на соседнем порту (_rx_redirect — новый @rpc-метод,
##      сдвиг таблицы RPC-идентификаторов).
## 11 — толчки игрок-игроку (_rx_shove — новый @rpc-метод, сдвиг таблицы):
##      таран машины живого игрока доставляется её владельцу через сервер
##      (машины клиент-авторитетны, и раньше игрока было «не сдвинуть»);
##      заодно лазер игрока отматывает цели на ~0.4 c (попадаешь в то, что
##      видел) и рисуется у стрелявшего мгновенно.
## 12 — заморозка ездит по сети: остаток дебафа стоит 4-м байтом на машину
##      в снимке (_rx_state) и 12-м числом в состоянии владельца
##      (_rx_pstate). Без этого «синим» соперник был только на своём
##      экране, и заразность заморозки в сетевой игре не работала вовсе.
## 13 — компенсация задержки для СНАРЯДОВ и места из одних рук: владелец
##      шлёт своё отставание картинки 13-м числом (_rx_pstate), сервер по
##      нему отматывает цели ракеты/ледышки (раньше отматывал только лазер,
##      и на глазок), а место каждой машины едет 5-м байтом в снимке —
##      клиент считать его сам не может честно (свою машину видит «сейчас»,
##      чужие с отставанием, и оба игрока видели себя первыми).
## 14 — уничтожение видно ВСЕМ: сервер рассылает событие взрыва машины
##      (_rx_destroy_fx) и взрыва мины (_rx_mine_fx). Раскладка снимка не
##      менялась, но НОВЫЕ RPC сдвигают нумерацию всех остальных (Godot
##      раздаёт номера по именам методов), и старый клиент с новым сервером
##      понимал бы вызовы неверно — версию поднимаем обязательно.
##      Заодно: подсадки в идущий заезд больше нет (опоздавшему поднимают
##      свою комнату), а размер заезда стал выбираемым (4..8): желание
##      игрока едет 3-м аргументом hello, ответный размер — 2-м аргументом
##      _rx_track (обе сигнатуры изменились — ещё одна причина не пускать
##      старые версии).
## 15 — новое оружие ГЛУШИЛКА (Weapons.SCRAMBLE, звуковая волна: у жертвы
##      на 5 c меняются местами лево и право). Раскладка снимка и список
##      RPC не менялись, но по сети ездят НОВЫЕ КОДЫ: вид оружия 8 в
##      _rx_weapon_fx/_rx_weapon_event и Car.NetFx.SCRAMBLE в _rx_fx.
##      Старый клиент их молча пропустит — выстрел был бы невидим, а
##      попавший игрок ничего бы не почувствовал: играть вместе нельзя.
## 16 — новая трасса КОСМОС (TrackBuilder.KIND_SPACE, "space"). Раскладка
##      снимка и RPC не менялись, но вид трассы едет строкой в _rx_track:
##      старый клиент незнакомый вид игнорирует (см. проверку KINDS.has в
##      Main._rx_track) и строит у себя классику — сервер считал бы физику
##      по космической геометрии, а клиент видел бы травяную: полный
##      рассинхрон. Не пускаем старые версии.
## 17 — имена игроков: клиент представляется по имени (4-й аргумент hello),
##      сервер раздаёт имена всех слотов (_rx_names — НОВЫЙ @rpc-метод,
##      сдвиг таблицы RPC-идентификаторов). Боты подписаны человеческими
##      никами (PlayerNames) и в лобби больше не выдаются («БОТ» убран).
## 18 — избыточность состояний: снимок _rx_state получил третий аргумент
##      (ПРОШЛЫЕ состояния машин), состояние владельца _rx_pstate — 26 чисел
##      (текущее + прошлое): потерянный пакет восстанавливается из
##      следующего. Метки тика считаются от старта сцены (float32 сливал
##      бы абсолютные номера кадров через ~78 ч аптайма сервера). Авиаудар
##      шлёт точки падения (_rx_airstrike_fx), снаряд — точку гашения
##      (_rx_proj_fx) — НОВЫЕ @rpc-методы, сдвиг таблицы.
## 19 — честная компенсация задержки и упреждение картинки (08.09).
##      13-е число _rx_pstate теперь значит ДРУГОЕ: не голый буфер
##      воспроизведения, а Car.net_view_lag() — буфер плюс дорога от
##      сервера к клиенту минус упреждение, на которое клиент сдвигает
##      марионеток вперёд (Car.net_view_lead). Сервер к этому добавляет
##      полпути ВЛАДЕЛЬЦА цели (Net.half_rtt) и отматывает цель ровно на
##      столько, насколько стрелявший её видел позже. Раскладка пакетов
##      не менялась, но старый клиент с новым сервером докладывал бы
##      меньше правды и получал бы отмотку не под свою картинку («лазер
##      не касается, а убивает»), а новый клиент со старым сервером —
##      двойную поправку. Играть вместе нельзя.
##  20 — магазин оружия (08.09): hello везёт ступени оружия игрока
##      (PackedByteArray на Weapons.COUNT видов) — сервер применяет их к
##      его выстрелам; событие выстрела _rx_weapon_fx получило ступень,
##      по ней клиенты рисуют копию (две мины, длинный лазер, крупное
##      пятно). Старый клиент прислал бы hello без ступеней — Godot
##      отбросил бы RPC с другой сигнатурой.
##  21 — бонус ЩИТ (08.09): десятый вид оружия (hello везёт ступени на
##      Weapons.COUNT = 10 байт), в снимке у каждой машины ШЕСТОЙ байт —
##      уровень и остаток щита (Car.shield_byte), новые NetFx SHIELD и
##      SHIELD_SLOW владельцу. Старый клиент читал бы снимок с шагом 5
##      байт — снимок рассыпался бы, поэтому бамп.
##  22 — команды друзей (09.09): hello везёт ещё два аргумента — id
##      команды и её численность (сервер держит лобби, пока не съедутся
##      все, Main._party_waiting); во втором байте снимка бит 4 — «дымят
##      колёса» (Car.smoke_bit: до этого чужие машины по сети не дымили
##      вовсе — марионетка физики не считает). Сигнатура hello другая —
##      старый клиент Godot отбросит.
##  23 — таблица мест (09.09, вечер): _rx_car_finished везёт время гонки
##      и лучший круг, _rx_finish — лучшие круги всех, новый _rx_records
##      (рекорды трассы). После заезда участники отсоединяются по
##      _rx_reset и идут в гараж — следующий заезд сам не начинается.
##  24 — синхронный старт до конца (11.09): клиент подтверждает готовность
##      вторым сообщением _rx_ready — «мир уже на экране», — и сервер
##      держит отсчёт, пока такого подтверждения нет от всех. Старый
##      клиент его не шлёт и держал бы лобби до HELLO_GRACE, поэтому
##      версии разведены.
##  26 — новая трасса ЗИМА (TrackBuilder.KIND_SNOW, "snow", 15.09). Как и
##      с космосом (16): раскладка и RPC прежние, но старый клиент
##      незнакомый вид трассы игнорирует и строит классику — сервер
##      считал бы физику по зимней геометрии (и сцеплению SNOW_GRIP), а
##      клиент видел бы траву. Не пускаем старые версии.
##  27 — трасса ДВОРЫ (district). Клиенты должны знать её геометрию.
const PROTOCOL := 27
## ПОТОЛОК числа машин (и слотов живых игроков) в заезде. Сколько их в
## ЭТОМ заезде — race_size ниже: выбирается в гараже (4..8).
const PLAYER_SLOTS := 8
const CONFIG_PATH := "user://net.cfg"
const CONNECT_TIMEOUT := 5.0   # столько ждём ответа сервера, потом сдаёмся

## Сервер сообщает о слотах СВОИМИ сигналами, а не пробрасывает
## multiplayer.peer_disconnected: тот приходит и сюда, и в Main, а порядок
## обработчиков — по порядку подключения. Net подписывается первым и к
## моменту вызова Main уже СТИРАЕТ слот из slot_of_peer — Main не находил
## машину и оставлял её на замершем вводе ушедшего игрока (газ в пол
## навсегда). Теперь слот едет прямо в сигнале.
signal player_joined(id: int, slot: int)
signal player_left(id: int, slot: int)

signal joined()                   # клиент: соединение установлено
signal join_failed(reason: String)
signal left()                     # клиент: соединение потеряно

var mode := Mode.OFFLINE
## Сколько машин в ТЕКУЩЕМ сетевом заезде (4..PLAYER_SLOTS). Размер задаёт
## ПЕРВЫЙ игрок пустого лобби (его желание приезжает в hello — см.
## Main._rx_hello), сервер диктует его остальным вместе с видом трассы
## (_rx_track): не совпало — клиент перестраивает сцену, как при чужой
## трассе. Клиент выставляет своё желание при нажатии «СТАРТ».
var race_size := 4
## Клиент: желаемый размер заезда для hello (гараж ставит из настроек
## игрока; команда друзей — из «go» сервера друзей, не меньше числа людей).
var want_size := 4
## Клиент: команда друзей, с которой едем в этот заезд (Social, 09.09):
## id и численность — в hello; сервер держит лобби, пока не съедутся все.
## "" — едем сами по себе. Сбрасывается в leave().
var party_id := ""
var party_size := 0
# Адрес VDS по умолчанию. Игрок может вписать свой в поле на экране
# выбора машины — тогда он запомнится в user://net.cfg и перекроет это.
var host := "139.100.234.166"
var port := PORT
## Стенды: «сети на устройстве нет» без выдёргивания кабеля (см. online()).
var debug_offline := false
## Почему заезд оказался оффлайновым: "no_net" — сети на устройстве нет,
## "no_server" — сеть есть, а наш сервер не ответил, "" — заезд оффлайновым
## и задумывался (футбол, стенды, прямой запуск сцены). Ставит гараж перед
## сменой сцены (CarSelect._start_offline), забирает и обнуляет заезд
## (Main._ready) — он показывает игроку уведомление (просьба 10.09).
## Через автозагрузку Net, а не через сигнал: сцена гаража к этому моменту
## уже уходит из дерева.
var offline_reason := ""
## «Домашний» порт игрока — ворота. join_server при перенаправлении в
## комнату (remember=false) его НЕ трогает: комната смертна, и если она не
## ответила, Main возвращает игрока именно сюда (_on_join_failed_in_race),
## а не бросает на тупиковом экране «Сервер не ответил».
var home_port := PORT
## Клиент: номер машины, которой я управляю (0..PLAYER_SLOTS-1). −1 пока не выдан.
var my_slot := -1
## Клиент: КАКОЙ слот, скорее всего, мой, пока welcome ещё не пришёл (−1 —
## неизвестно). Сервер объявляет занятие слота (_rx_slot_taken) в момент
## ENet-подключения, задолго до hello/welcome, и лобби без подсказки
## показывало в этом слоте случайную машину ростера с подписью «Player 1»,
## а через секунду-две подменяло её на машину игрока (жалоба 07.09). Первое
## «слот занят» при неизвестном своём слоте считаем своим и сразу рисуем
## СВОЮ машину; welcome подтвердит или поправит. Подсказка переживает
## перестройку сцены (_rx_track, _rx_reset): слот за пиром остаётся тот же.
var slot_hint := -1
## Сервер: слоты, которые в лобби уже «заняли» боты (Main рассылает их
## клиентам как подключившихся игроков, см. Main._tick_bot_plan). Новому
## живому игроку отдаём в первую очередь слот, где бота ещё НЕТ, — тогда
## никто из уже «подключившихся» не пропадает с экрана; и только когда
## свободных нет — слот бота (человек важнее бота).
var bot_mask := 0
## Сервер: peer_id → слот (0..PLAYER_SLOTS-1). Слот без игрока ведёт бот.
var slot_of_peer := {}
## Сервер: пиры БЕЗ слота (все заняты). Их не отвергаем, как раньше, —
## Main перенаправит такого «гостя» в свободный заезд-комнату (Rooms.gd),
## а откажет только когда мест нет нигде.
var guests := {}
## Этот процесс — комната, поднятая воротами (`--room`): сам комнат не
## плодит и гасится, простояв пустым (см. Rooms.gd, Main._server_tick).
var is_room := false
## Клиент: сколько раз подряд нас перенаправляли между заездами
## (_rx_redirect). Защита от пинг-понга переполненных комнат; сбрасывается,
## когда сервер выдал слот (_rx_welcome) или игрок подключается сам.
var redirect_hops := 0


func _ready() -> void:
	# Ворота этой сборки — боевые или тестовые (см. is_test_build).
	port = gate_port()
	home_port = port
	_load_config()
	# Ключи процесса-комнаты (после `--`): порт командной строки сильнее
	# порта из user://net.cfg.
	for a: String in OS.get_cmdline_user_args():
		if a.begins_with("--port="):
			port = maxi(1, int(a.trim_prefix("--port=")))
		elif a == "--room":
			is_room = true
	multiplayer.connected_to_server.connect(_on_connected)
	multiplayer.connection_failed.connect(_on_connect_failed)
	multiplayer.server_disconnected.connect(_on_server_gone)


func is_server() -> bool:
	return mode == Mode.SERVER


func is_client() -> bool:
	return mode == Mode.CLIENT


func is_online() -> bool:
	return mode != Mode.OFFLINE


## Есть ли на устройстве сеть ВООБЩЕ (09.09, жалоба с телефона «без сети
## игра не начнётся»). Godot не спрашивает у системы «есть ли интернет», но
## в самолётном режиме и с выключенными Wi-Fi/мобильным у устройства не
## остаётся ни одного адреса, кроме петли (127.0.0.1, ::1) и локальных
## link-local (169.254.*, fe80:*). Проверка дешёвая и синхронная — гараж по
## ней стартует заезд СРАЗУ, вместо того чтобы 5 секунд стучаться в никуда.
## Сеть есть, а сервер недоступен — обычный путь: стучимся и сдаёмся по
## таймауту (интернет мог быть без доступа именно к нему).
func device_online() -> bool:
	if debug_offline:
		return false
	if OS.has_feature("web"):
		# В браузере локальных адресов не видно вовсе (список пуст, и
		# старая проверка честно отвечала «сети нет») — спрашиваем сам браузер.
		var v: Variant = JavaScriptBridge.eval("navigator.onLine", true)
		return true if v == null else bool(v)
	for a: String in IP.get_local_addresses():
		if a.begins_with("127.") or a == "::1" or a.begins_with("169.254.") \
				or a.to_lower().begins_with("fe80"):
			continue
		if a.is_empty():
			continue
		return true
	return false


## ПОЛУПУТЬ пакета до пира, с (ENet меряет RTT своими служебными пингами).
## Клиент спрашивает про сервер — peer_id 1; сервер про игрока — его peer_id.
##
## Зачем. Картинка соперника у клиента отстаёт не только на буфер
## воспроизведения (Car.net_buf_delay), но и на дорогу: владелец → сервер →
## я. Раньше эту половину не считали вовсе: клиент докладывал серверу
## ОДИН буфер, сервер отматывал цели только на него — и выстрел «мимо, а
## убило» (жалоба 08.09) оставался. Теперь недостающие полпути берём
## отсюда: свою половину (сервер → я) добавляет клиент, половину владельца
## цели (он → сервер) — сервер, у него свои измерения.
func half_rtt(peer_id: int) -> float:
	var enet := multiplayer.multiplayer_peer as ENetMultiplayerPeer
	if enet == null or mode == Mode.OFFLINE:
		return 0.0
	if enet.get_connection_status() != MultiplayerPeer.CONNECTION_CONNECTED:
		return 0.0
	if peer_id != 1 and not multiplayer.get_peers().has(peer_id):
		return 0.0
	var peer := enet.get_peer(peer_id)
	if peer == null:
		return 0.0
	var rtt := float(peer.get_statistic(
			ENetPacketPeer.PEER_ROUND_TRIP_TIME))
	# Потолок 0.3 с: дальше это уже не компенсация, а подарок стреляющему.
	return clampf(rtt * 0.0005, 0.0, 0.3)


## Ждал ли этот процесс роль сервера (ключ `-- --server` в командной строке).
static func wants_server() -> bool:
	return OS.get_cmdline_user_args().has("--server")


## Сборка, которой положено ходить на ТЕСТОВЫЙ сервер (PORT_TEST): экспорт
## с фичей «test_server» (пресеты «… (test)» в export_presets.cfg) либо
## запуск из редактора (play.bat, стенды) — редактор в dist не попадает,
## так что боевая сборка тестовый порт получить не может. Процесс-СЕРВЕР
## сюда не относится: на VDS и в стендах его запускает тот же
## редакторский бинарник, а порт ему задаёт `--port=` (без ключа — PORT).
static func is_test_build() -> bool:
	if OS.has_feature("test_server"):
		return true
	return OS.has_feature("editor") and not wants_server()


## Запуск из редактора (play.bat, стенды) — ходит на DEV-сервер (PORT_DEV),
## а не на тестовый. Остальное «тестовое» (демо-реклама, плашка) у него как
## у тестовой сборки: is_test_build() для редактора тоже true.
## Ключ `--test-server` после `--` возвращает редактор на тестовый сервер.
static func is_dev_build() -> bool:
	return OS.has_feature("editor") and not wants_server() \
			and not OS.get_cmdline_user_args().has("--test-server")


## Порт ворот для этой сборки.
static func gate_port() -> int:
	if uses_ws():
		return WS_PORT_TEST if is_test_build() else WS_PORT
	if is_dev_build():
		return PORT_DEV
	return PORT_TEST if is_test_build() else PORT


## Транспорт этого процесса — WebSocket, а не ENet: web-сборка (в браузере
## UDP нет) либо ключ `--ws` после `--` (сервер веб-ворот на VDS, стенды:
## `TestNet.tscn -- --ws --port=9870` бьёт в локальные веб-ворота).
static func uses_ws() -> bool:
	return OS.has_feature("web") or OS.get_cmdline_user_args().has("--ws")


## Адрес WebSocket-сервера для порта p. Ключ `--ws-url=<шаблон с %d>`
## (стенды) сильнее всего; в браузере со страницы localhost — голый ws:// к
## 127.0.0.1 (локальная проверка сборки), с площадки — wss:// через Caddy
## на VDS; настольный клиент с `--ws` — ws://<адрес>:<порт> напрямую.
static func ws_url(address: String, p: int) -> String:
	for a: String in OS.get_cmdline_user_args():
		if a.begins_with("--ws-url="):
			return a.trim_prefix("--ws-url=") % p
	if OS.has_feature("web"):
		var page_host: Variant = JavaScriptBridge.eval("location.hostname", true)
		var h := str(page_host) if page_host != null else ""
		# `?ws=remote` в адресе страницы — с localhost идти на VDS (проверка
		# сборки против настоящих ворот, не поднимая сервер у себя).
		var q: Variant = JavaScriptBridge.eval(
				"location.search.indexOf('ws=remote') >= 0", true)
		var remote := bool(q) if q != null else false
		if (h == "localhost" or h == "127.0.0.1" or h == "") and not remote:
			return "ws://127.0.0.1:%d" % p
		return "wss://" + WS_HOST + (WS_PATH % p)
	return "ws://%s:%d" % [address, p]


## Сервер WebSocket: адрес привязки (`--ws-bind=`). На VDS — 127.0.0.1:
## снаружи приходят только через Caddy (TLS), голый порт наружу не торчит.
static func ws_bind() -> String:
	for a: String in OS.get_cmdline_user_args():
		if a.begins_with("--ws-bind="):
			return a.trim_prefix("--ws-bind=")
	return "*"


func start_server() -> bool:
	if uses_ws():
		return _start_ws_server()
	var peer := ENetMultiplayerPeer.new()
	# Слотов PLAYER_SLOTS, но пускаем заметно больше: пир сверх слотов —
	# «гость», его перенаправят в свободный заезд-комнату (Rooms.gd), и
	# запас нужен, чтобы волна гостей не упёрлась в отказ самого ENet.
	# Каналов 8: поток состояния идёт по каналу 1, отдельно от reliable-
	# событий (см. Main._rx_state) — каналы надо выделить явно, иначе
	# отправка с transfer_channel > 0 молча не уйдёт.
	var err := peer.create_server(port, PLAYER_SLOTS + 8, 8)
	if err != OK:
		push_error("Не удалось поднять сервер на порту %d: %s" % [port, error_string(err)])
		return false
	multiplayer.multiplayer_peer = peer
	mode = Mode.SERVER
	multiplayer.peer_connected.connect(_on_peer_connected)
	multiplayer.peer_disconnected.connect(_on_peer_disconnected)
	print("[net] сервер слушает UDP-порт %d, слотов игроков: %d"
			% [port, race_size])
	return true


## Сервер веб-ворот или веб-комнаты (`--server --ws`): WebSocket поверх
## TCP. Каналов и unreliable здесь нет — все RPC едут надёжно и по порядку
## (transfer_channel и режим у @rpc молча игнорируются), поэтому поток
## состояния (_rx_state) при потере пакета TCP «икает», а не пропускает.
## Слоты, гости, комнаты, рукопожатие — те же, что у ENet-ворот.
func _start_ws_server() -> bool:
	var peer := WebSocketMultiplayerPeer.new()
	# Буферы: по умолчанию 64 КиБ на пира — при 60 снимках/с на 8 машин
	# медленный браузер (кадр стоит на загрузке сцены, шейдерах) не успевает
	# вычитывать, и WebSocket МОЛЧА ВЫБРАСЫВАЕТ пакеты («Buffer payload
	# full! Dropping data», поймано 17.09) — вместе с надёжными RPC. Серверу
	# важен исходящий (к клиенту), клиенту — входящий (см. join_server).
	peer.max_queued_packets = 16384
	peer.inbound_buffer_size = 256 * 1024
	peer.outbound_buffer_size = 1024 * 1024
	var err := peer.create_server(port, ws_bind())
	if err != OK:
		push_error("Не удалось поднять WebSocket-сервер на %s:%d: %s"
				% [ws_bind(), port, error_string(err)])
		return false
	multiplayer.multiplayer_peer = peer
	mode = Mode.SERVER
	multiplayer.peer_connected.connect(_on_peer_connected)
	multiplayer.peer_disconnected.connect(_on_peer_disconnected)
	print("[net] сервер слушает WebSocket (TCP) %s:%d, слотов игроков: %d"
			% [ws_bind(), port, race_size])
	return true


## remember=false — для тестовых стендов: они бьют в 127.0.0.1, и запись
## этого адреса в user://net.cfg затирала игроку адрес VDS — после
## прогона тестов игра «переставала подключаться» («сервер не ответил»),
## хотя сервер был жив. Пойманы на живом пользователе 24.08.
func join_server(address: String, p: int, remember := true) -> bool:
	host = address
	port = p
	if remember:
		# Подключение по воле игрока (кнопка «ПО СЕТИ») — счёт прыжков
		# перенаправлений начинается заново, а выбранный порт становится
		# «домом». При самом перенаправлении remember=false: порт комнаты
		# в net.cfg не пишем, дом и счёт не трогаем.
		redirect_hops = 0
		home_port = p
		save_config()
	var peer: MultiplayerPeer
	var err: Error
	if uses_ws():
		# Веб-сборка / стенд с --ws: WebSocket к веб-воротам (см. ws_url).
		var ws := WebSocketMultiplayerPeer.new()
		# Входящий буфер побольше: см. _start_ws_server — иначе на тяжёлом
		# кадре браузер теряет пакеты сервера.
		ws.max_queued_packets = 16384
		ws.inbound_buffer_size = 4 * 1024 * 1024
		ws.outbound_buffer_size = 256 * 1024
		var url := ws_url(address, p)
		print("[net] подключаемся по WebSocket: %s" % url)
		err = ws.create_client(url)
		peer = ws
	else:
		var enet := ENetMultiplayerPeer.new()
		# Каналов столько же, сколько у сервера (ENet берёт минимум из двух).
		err = enet.create_client(address, p, 8)
		peer = enet
	if err != OK:
		join_failed.emit(Loc.t("Не удалось начать подключение: %s") % error_string(err))
		return false
	multiplayer.multiplayer_peer = peer
	mode = Mode.CLIENT
	return true


## Сколько сервер терпит молчащего клиента (05.10, «сервер не выдал
## слот» с телефона). Клиент строит заезд ОДНИМ кадром — на Realme ~5,2 с
## (сцена ~1 с, трасса 3,2-3,5 с, машины, HUD), после свежей установки ещё
## дольше, — и всё это время не отвечает. По умолчанию ENet рвёт пира, не
## подтвердившего надёжные пакеты, уже через 5 с (timeout_min): сервер
## отключал телефон ровно на 5-й секунде, его hello уходил в пустоту.
## Мёртвый клиент теперь замечается позже — до 15 с.
const PEER_TIMEOUT_MIN_MS := 15000
const PEER_TIMEOUT_MAX_MS := 30000


func _relax_timeout(id: int) -> void:
	var enet := multiplayer.multiplayer_peer as ENetMultiplayerPeer
	if enet == null:
		return
	var p := enet.get_peer(id)
	if p != null:
		p.set_timeout(32, PEER_TIMEOUT_MIN_MS, PEER_TIMEOUT_MAX_MS)


## Клиент посреди долгой постройки заезда (Main._load_mark между шагами):
## обслужить соединение — отправить подтверждения серверу, чтобы он не
## счёл нас пропавшими (см. PEER_TIMEOUT_MIN_MS). Только сам ENet: пакеты
## встают в очередь, RPC разберёт обычный опрос SceneMultiplayer в
## следующем кадре — недостроенная сцена их не получит.
func keep_alive() -> void:
	if mode != Mode.CLIENT:
		return
	var enet := multiplayer.multiplayer_peer as ENetMultiplayerPeer
	if enet != null:
		enet.poll()


## Полный сброс в одиночный режим — при выходе из сетевой гонки в меню.
func leave() -> void:
	if multiplayer.multiplayer_peer != null:
		multiplayer.multiplayer_peer.close()
		multiplayer.multiplayer_peer = null
	mode = Mode.OFFLINE
	my_slot = -1
	slot_hint = -1
	bot_mask = 0
	party_id = ""
	party_size = 0
	slot_of_peer.clear()
	guests.clear()


## Сервер: раздать слоты гостям, которым их не хватило (09.09). Нужно
## после перестройки сцены под БОЛЬШИЙ заезд: команда друзей подключается
## разом, слоты раздаются при ENet-подключении по СТАРОМУ размеру, и
## лишние члены команды оказывались гостями — их уносило в чужую комнату.
## Сигналов не шлёт: Main._ready сам проходит по slot_of_peer.
func seat_guests() -> void:
	for id: int in guests.keys():
		var slot := _free_slot()
		if slot < 0:
			return
		guests.erase(id)
		slot_of_peer[id] = slot
		print("[net] гость %d получил слот %d после перестройки" % [id, slot])


## Свободный слот игрока, либо −1 если все заняты. Слотов — по размеру
## ТЕКУЩЕГО заезда, а не по потолку. Сначала — слоты без бота в лобби
## (bot_mask), потом любые свободные.
func _free_slot() -> int:
	var taken := {}
	for s: int in slot_of_peer.values():
		taken[s] = true
	for i in race_size:
		if not taken.has(i) and (bot_mask & (1 << i)) == 0:
			return i
	for i in race_size:
		if not taken.has(i):
			return i
	return -1


func _on_peer_connected(id: int) -> void:
	_relax_timeout(id)
	var slot := _free_slot()
	if slot < 0:
		# Мест нет — но соединение НЕ рвём: это гость, Main._rx_hello
		# перенаправит его в свободный заезд-комнату (Rooms.gd), и лишь
		# когда мест нет нигде — откажет по-человечески.
		guests[id] = true
		print("[net] пир %d без слота — гость, ждёт перенаправления" % id)
		return
	slot_of_peer[id] = slot
	print("[net] пир %d занял слот %d (игроков: %d)"
			% [id, slot, slot_of_peer.size()])
	player_joined.emit(id, slot)


func _on_peer_disconnected(id: int) -> void:
	if guests.erase(id):
		return
	if slot_of_peer.has(id):
		var slot: int = slot_of_peer[id]
		print("[net] пир %d ушёл, слот %d освобождён" % [id, slot])
		slot_of_peer.erase(id)
		player_left.emit(id, slot)


func _on_connected() -> void:
	joined.emit()


func _on_connect_failed() -> void:
	mode = Mode.OFFLINE
	multiplayer.multiplayer_peer = null
	join_failed.emit(Loc.t("Сервер не ответил"))


func _on_server_gone() -> void:
	mode = Mode.OFFLINE
	multiplayer.multiplayer_peer = null
	my_slot = -1
	slot_hint = -1
	left.emit()


func _load_config() -> void:
	var cfg := ConfigFile.new()
	if cfg.load(CONFIG_PATH) != OK:
		return
	host = cfg.get_value("net", "host", host)
	# Порт из cfg НЕ читаем (15.09): поля адреса в гараже нет с 03.09, порт
	# диктует сборка (gate_port) — иначе тестовая и боевая сборки на одном
	# ПК (общий user://) перетягивали бы друг друга на чужие ворота; а до
	# 28.08 в cfg попадали ещё и порты смертных комнат (9978) — та же беда.


func save_config() -> void:
	var cfg := ConfigFile.new()
	cfg.set_value("net", "host", host)
	cfg.set_value("net", "port", port)
	cfg.save(CONFIG_PATH)
