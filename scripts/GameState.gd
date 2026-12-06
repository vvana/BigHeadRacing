extends Node
## Глобальное состояние игры (autoload GameState):
## всё, что должно пережить смену сцены.

## Машина, выбранная на экране выбора: ПОЛНЫЙ id скина («база_цвет» для
## советского пака, просто база для машин без скинов) — он же уезжает в
## сетевой hello и определяет визуал у соперников. Выбор и цвета хранятся
## в профиле (select_car/set_car_color).
## Сигналы для МЕТРИК (10.09, autoload Analytics). GameState про Analytics
## не знает нарочно: стенды-скрипты (--script) идут без автозагрузок, и
## прямая ссылка на них валила бы их компиляцию.
signal purchased(kind: String, key: String, price: int)   # "car"/"item"/"weapon"/"pack"
signal level_up(level: int)
signal ad_rewarded(coins: int)
signal daily_claimed(day: int, coins: int)   # награда за вход, день 1..7

var selected_car_id := "vz01_red"

# ---- Парк машин: стартовые, открытие за уровни, покупка за монеты ----
# Стартовые три доступны сразу со всеми цветами; остальные открываются
# уровнем (виден замок с ценой) и покупаются за монеты — сетка уровней и
# цен из ЭКОНОМИКА.md (разделы 3–4). Скины-цвета бесплатны у купленной
# машины. Куплённое — в профиле (owned_cars), цвета — там же (car_colors).
const FREE_CARS: Array[String] = ["vz01", "vz02", "vz21"]
## База → Vector2i(уровень открытия, цена в монетах). 28 платных машин:
## почти по одной на уровень со 2-го по 30-й (ЭКОНОМИКА.md, раздел 4);
## аркадные конструкторы (ac1..ac8) рассыпаны по всей лестнице — тюнинг
## виден с 5-го уровня.
const CAR_UNLOCKS := {
	"vz03": Vector2i(2, 600),
	"vz04": Vector2i(3, 1200),
	"vz05": Vector2i(4, 2000),
	"ac1": Vector2i(5, 3000),
	"vz06": Vector2i(6, 4000),
	"vz07": Vector2i(7, 5500),
	"ac2": Vector2i(8, 7000),
	"vz05r": Vector2i(9, 9000),
	"vz08": Vector2i(10, 11000),
	"ac3": Vector2i(11, 13500),
	"vz09": Vector2i(12, 16000),
	"vz099": Vector2i(13, 19000),
	"ac4": Vector2i(14, 22000),
	"gz21": Vector2i(15, 25000),
	"gz24": Vector2i(16, 29000),
	"ac5": Vector2i(17, 33000),
	"vz31": Vector2i(18, 37000),
	"fastback": Vector2i(19, 41000),
	"ac6": Vector2i(20, 46000),
	"safari": Vector2i(21, 50000),
	"chevelle": Vector2i(22, 55000),
	"ac7": Vector2i(23, 60000),
	"godfather": Vector2i(24, 65000),
	"lemans": Vector2i(25, 70000),
	"ac8": Vector2i(26, 76000),
	"superbird": Vector2i(27, 82000),
	"dragster": Vector2i(28, 88000),
	"diablo": Vector2i(30, 95000),
}

var owned_cars: Array = []   # купленные базы (стартовые тут не хранятся)
var car_colors := {}         # база → выбранный цвет скина

# ---- Тюнинг машин: 4 слота × 3 ступени (ЭКОНОМИКА.md, раздел 5) ----
# ВАЖНО (03.09): тюнинг — ЧИСТАЯ КОСМЕТИКА, на характеристики машины он
# НЕ влияет. Улучшать характеристики можно будет только оружию и бонусам
# (ЭКОНОМИКА.md, раздел 7) — иначе прокачанный игрок в сетевом заезде
# заведомо быстрее новичка. Детали на кузов (мотор, колёса, спойлер,
# выхлоп) есть только у аркадных конструкторов и с 03.09 (вечер)
# покупаются ПОШТУЧНО (try_buy_item): цена по ярусу детали
# (CarModelLibrary.part_tier: I — №1–3, II — №4–6, III — №7–10), ярус
# открывается уровнем. У остальных машин — только бесплатные цвета.
const UPGRADE_SLOTS: Array[String] = ["engine", "wheel", "spoiler", "exhaust"]
const UPGRADE_STEPS := 3        # ступени старых профилей (перенос, _migrate_items)
const PART_PRICE_PCT: Array[float] = [0.015, 0.02, 0.025]   # ярус I, II, III
const PART_LEVELS: Array[int] = [2, 6, 12]                  # с какого уровня
const STICKER_PRICE_PCT := 0.02   # наклейка или полоса, за штуку
const STICKER_MIN := 30
const METAL_PRICE_PCT := 0.035    # металлик одного цвета (все 3 оттенка)
const METAL_MIN := 50
# Эффекты (04.09, ЛЮБОЙ машине): цветной дым из-под колёс и неон под
# днищем — каждый цвет отдельно («smoke:<цвет>», «neon:<цвет>»).
const SMOKE_PRICE_PCT := 0.03
const SMOKE_MIN := 40
const NEON_PRICE_PCT := 0.04
const NEON_MIN := 60
const FREE_CAR_BASE_PRICE := 1000

# ---- Косметика аркадных машин (раздел 7а) ----
# С 03.09 (вечер) всё поштучно (car_items): детали, наклейки, полоса и
# металлик — каждый ЦВЕТ металлика отдельно («metal:<цвет>», покрывает
# три его оттенка). Пакеты «Наклейки» и «Металлик» больше не продаются
# (PACK_PCT пуст), купленные раньше переносятся в поштучное владение
# (_migrate_items). Обычные краски (12 цветов × 3 оттенка) бесплатны.
const PACK_STICKERS := "stickers"   # только для переноса старых профилей
const PACK_METALLIC := "metallic"   # только для переноса старых профилей
const PACK_PCT := {}
const PACK_MIN := {}

var car_upgrades := {}   # база → {слот: ступень 0..3} — старые профили, перенос
var car_items := {}      # база → {«слот:номер» | «sticker:N» | «line»: true}
var car_tuning := {}     # аркадная база → комплектация (ключи ARCADE_DEFAULT)
var car_packs := {}      # база → {пакет: true}

## Вид трассы ближайшего заезда (TrackBuilder.KINDS). Оффлайн выбирается
## случайно при старте из гаража; по сети сюда пишет _rx_track (вид диктует
## сервер). Пусто — классика: тесты, грузящие Main напрямую, ничего не
## выбирают, и регрессия остаётся детерминированной.
var track_kind := ""

## Кэш миниатюр машин для сетки выбора (ID → Texture2D).
## Генерируются один раз за запуск игры.
var car_thumbs := {}

## Сколько машин в заезде. С 03.09 выбора в гараже нет — ВСЕГДА 8
## (полное поле, как в оригинале); значение и в профиле не хранится,
## чтобы старые профили с четвёркой не остались без возможности сменить
## его. Оффлайн — это игрок + (race_size−1) ботов; по сети желание
## уезжает в hello, и размер заезда решает сервер (Net.race_size): его
## задаёт ПЕРВЫЙ игрок пустого лобби, остальные приезжают в заезд такого
## размера. Диапазон и set_race_size оставлены: ими пользуются стенды
## (tools/test_race_size.gd) и сетевой код.
const RACE_SIZE_MIN := 4
const RACE_SIZE_MAX := 8
var race_size := RACE_SIZE_MAX:
	set(v):
		race_size = clampi(v, RACE_SIZE_MIN, RACE_SIZE_MAX)

## Режим игры, выбирается в гараже: гонка или футбол (4 на 4, мяч в ворота).
## Футбол пока ТОЛЬКО оффлайн (игрок + 7 ботов) — сетевой потребует нового
## протокола. Хранится в профиле.
const MODE_RACE := "race"
const MODE_SOCCER := "soccer"
var game_mode := MODE_RACE:
	set(v):
		game_mode = v if v in [MODE_RACE, MODE_SOCCER] else MODE_RACE

# ---- Имя игрока ----
# Под ним игрока видят соперники (лобби, лента событий, анонсы). Пустое —
# имя ещё не спрашивали: гараж (CarSelect) при первом запуске показывает
# окно ввода и сохраняет ответ в профиль. В сборке для Яндекс Игр имя
# берётся из их SDK (см. platform_name) и окно не показывается вовсе.
const NAME_MAX := 16
var player_name := ""

# ---- Профиль игрока: опыт (переживает перезапуск игры) ----
# Опыт даётся на финише заезда: за место + за уничтоженных соперников
# (Main._show_finish). Уровни открывают машины, оружие и ступени улучшений
# для ПОКУПКИ за монеты — вся сетка разблокировок и цен в ЭКОНОМИКА.md.
## Файл профиля. Стенды и тесты (tools/*, --script, --headless) живут в
## ОТДЕЛЬНОМ user://profile_test.cfg: 04.09 игрок дважды «терял прогресс» —
## запускал игру, пока test_gift/test_shop на секунды подменяли боевой
## profile.cfg тестовым, и игра жила с ним в памяти (см. PROGRESS.md).
static var PROFILE_PATH: String = _pick_profile_path()
const PROFILE_TEST_PATH := "user://profile_test.cfg"
const PLACE_XP := [100, 60, 40, 25]   # опыт за 1..4 место


## Игра, запущенная человеком (play.bat, dist, Яндекс), — без «tools/»,
## «--script» и «--headless» в командной строке; всё остальное — стенд.
static func _pick_profile_path() -> String:
	for a in OS.get_cmdline_args():
		var s := str(a).replace("\\", "/")
		if s.contains("tools/") or s == "--script" or s == "--headless" \
				or s.begins_with("--script="):
			return PROFILE_TEST_PATH
	return "user://profile.cfg"
const KILL_XP := 10                    # + за каждого уничтоженного соперника

var xp := 0

# ---- Кошелёк: монеты (внутриигровая валюта) ----
# Зарабатываются на финише (место + уничтоженные), бонусом за новый уровень
# и за просмотр рекламы (парами роликов). Тратятся в будущем магазине:
# машины, улучшения машин и оружия — цены посчитаны в ЭКОНОМИКА.md.
const PLACE_MONEY := [600, 450, 350, 250]   # монеты за 1..4 место (хуже — как 4-е)
const KILL_MONEY := 25                      # + за каждого уничтоженного
const LEVEL_MONEY := 200        # бонус за взятый уровень: 200 × номер уровня

var money := 0

# ---- Реклама с вознаграждением ----
# Пара роликов раз в 10 минут: досмотрел 2 подряд — получил AD_PAIR_REWARD
# монет, дальше кулдаун AD_COOLDOWN, и пара доступна снова. Сами ролики
# показывает платформа (Яндекс Игры: ysdk.adv.showRewardedVideo), здесь
# только учёт и награда: UI спрашивает ad_available()/ad_cooldown_left()
# и после onRewarded зовёт register_ad().
const AD_PAIR_SIZE := 2
const AD_PAIR_REWARD := 500     # монет за досмотренную пару роликов
const AD_COOLDOWN := 600.0      # секунд отдыха после пары (10 минут)

var _ads_in_pair := 0           # роликов текущей пары уже досмотрено
var _ad_pair_done_at := 0.0     # unix-время завершения последней пары

# ---- Ежедневный вход: неделя нарастающих наград (23.09) ----
# Зашёл в гараж — забрал монеты за сегодняшний день цепочки, и на сегодня
# всё; завтра сумма больше, седьмой день — самый щедрый. Пропустил день —
# цепочка начинается с первого. После седьмого неделя идёт по кругу, чтобы
# награда не кончалась (ЭКОНОМИКА.md, раздел 1). Учёт по МЕСТНОМУ календарю
# (см. _day_number): «новый день» — это новая дата на часах устройства,
# а не сутки от прошлого получения.
const DAILY_REWARDS := [300, 500, 800, 1200, 1800, 2500, 4000]

var _daily_day := 0             # дней цепочки уже забрано (0..7)
var _daily_last := 0            # номер дня, когда забирали в прошлый раз

## Окно награды всплывает только в НАСТОЯЩЕЙ игре: на тестовом профиле
## оно закрыло бы собой гараж во всех стендах и снимках. Стенд, которому
## окно нужно (test_daily, screenshot_select --daily), ставит флаг сам.
var debug_daily := false

# ---- Идентификатор игрока (09.09) ----
# Случайная строка, один раз на профиль. По ней сервер друзей (Social)
# узнаёт владельца имени: имена единые на всех, и сменить своё или зайти
# с тем же профилем после переустановки можно только по uid.
var uid := ""

# ---- Статистика игрока (09.09) ----
# Копится на финише (Main._show_finish → record_race, Soccer._finish_match →
# record_soccer), показывается в гараже (StatsPanel). Рейтинг: старт
# RATING_START, за заезд ± RATING_SWING·(N+1−2·место)/(N−1) — победа +20,
# последнее место −20, середина 0 — плюс RATING_KILL за каждого
# уничтоженного; ниже нуля не падает. «Любимая машина» — на которой
# больше всего заездов (stats.cars: база → число).
const RATING_START := 1000
const RATING_SWING := 20
const RATING_KILL := 2
var stats := {}

# ---- Друзья (09.09, вечер) ----
# Имена тех, кого звал в команду или с кем в ней был: панель «КОМАНДА»
# показывает их списком с кнопкой «ПРИГЛАСИТЬ» — заново искать не надо.
# Свежие первыми, не больше FRIENDS_MAX; profile.cfg, ключ friends.
const FRIENDS_MAX := 12
var friends: Array = []

# ---- Рекорды трасс (09.09, вечер) ----
# Лучший круг и лучшее время гонки по видам трасс — файл user://records.json
# у того, кто судит заезд (сервер по сети, сам игрок оффлайн). Стенды
# пишут в records_test.json, чтобы не трогать настоящие рекорды.
const RECORDS_PATH := "user://records.json"
const RECORDS_TEST_PATH := "user://records_test.json"


## Файл рекордов: стендам (tools/, --script) — тестовый.
static func records_path() -> String:
	for a in OS.get_cmdline_args():
		var s := str(a).replace("\\", "/")
		if s.contains("tools/") or s == "--script" or s.begins_with("--script="):
			return RECORDS_TEST_PATH
	return RECORDS_PATH


## Запомнить друга (звали в команду / были в одной команде): в начало
## списка, без дублей, не длиннее FRIENDS_MAX. Своё имя не запоминаем.
func remember_friend(n: String) -> void:
	n = sanitize_name(n)
	if n == "" or n.to_lower() == display_name().to_lower():
		return
	if not friends.is_empty() and str(friends[0]).to_lower() == n.to_lower():
		return   # уже первый — профиль не перезаписываем
	for i in range(friends.size() - 1, -1, -1):
		if str(friends[i]).to_lower() == n.to_lower():
			n = str(friends[i])   # уже есть — написание оставляем прежнее
			friends.remove_at(i)
	friends.push_front(n)
	if friends.size() > FRIENDS_MAX:
		friends.resize(FRIENDS_MAX)
	_save_profile()


func forget_friend(n: String) -> void:
	for i in range(friends.size() - 1, -1, -1):
		if str(friends[i]).to_lower() == n.to_lower():
			friends.remove_at(i)
	_save_profile()


## Пустая статистика (ключи — см. record_race / record_soccer).
static func empty_stats() -> Dictionary:
	return {races = 0, net_races = 0, wins = 0, podiums = 0, place_sum = 0,
			kills = 0, deaths = 0, rating = RATING_START, cars = {},
			soccer_games = 0, soccer_wins = 0, soccer_goals = 0}


## Итог заезда: место (с единицы) из size машин, kills уничтоженных,
## deaths — сколько раз уничтожили тебя (просьба 09.09: вместо «лучшего
## места»), base — база машины, online — сетевой заезд. Возвращает
## изменение рейтинга. Старые профили без ключа deaths читаются (0).
func record_race(place: int, size: int, kills: int, deaths: int,
		base: String, online: bool) -> int:
	if stats.is_empty():
		stats = empty_stats()
	place = clampi(place, 1, maxi(size, 1))
	stats.races += 1
	if online:
		stats.net_races += 1
	if place == 1:
		stats.wins += 1
	if place <= 3:
		stats.podiums += 1
	stats.place_sum += place
	stats.kills += maxi(0, kills)
	stats.deaths = int(stats.get("deaths", 0)) + maxi(0, deaths)
	if base != "":
		var cars: Dictionary = stats.cars
		cars[base] = int(cars.get(base, 0)) + 1
	var delta := 0
	if size > 1:
		delta = roundi(float(RATING_SWING * (size + 1 - 2 * place))
				/ float(size - 1))
	delta += RATING_KILL * maxi(0, kills)
	stats.rating = maxi(0, int(stats.rating) + delta)
	_save_profile()
	return delta


## Итог футбольного матча: result 1 — победа, 0 — ничья, −1 — поражение.
func record_soccer(result: int, goals: int) -> void:
	if stats.is_empty():
		stats = empty_stats()
	stats.soccer_games += 1
	if result > 0:
		stats.soccer_wins += 1
	stats.soccer_goals += maxi(0, goals)
	_save_profile()


## Среднее место по всем заездам (0.0 — заездов не было).
func avg_place() -> float:
	if stats.is_empty() or int(stats.races) <= 0:
		return 0.0
	return float(stats.place_sum) / float(stats.races)


## База любимой машины (больше всего заездов) и число заездов на ней.
## ["", 0] — заездов не было.
func favourite_car() -> Array:
	var best := ""
	var best_n := 0
	if not stats.is_empty():
		for base: String in stats.cars:
			var n := int(stats.cars[base])
			if n > best_n or (n == best_n and base < best):
				best = base
				best_n = n
	return [best, best_n]


func rating() -> int:
	return int(stats.rating) if not stats.is_empty() else RATING_START


## Переезд данных со старого имени игры (09.09.2026: «Big Head Racing» →
## «Пыль и Пламя»). user:// в Godot зависит от application/config/name, так
## что после переименования игра увидела бы ПУСТУЮ папку и игрок «потерял
## бы весь прогресс». Здесь один раз копируем profile.cfg и соседей из
## старой папки в новую; кэш (thumbs, logs, shader_cache) не переносим —
## он восстановится сам. Ничего не удаляем: старая папка остаётся как
## резервная копия.
const OLD_APP_DIR := "Big Head Racing"
## Что переносим: настройки и данные, а не кэш. rooms — визитки серверов.
const MIGRATE_EXT := ["cfg", "json"]


## Кандидаты старой папки: Windows — %APPDATA%/Godot/app_userdata/…,
## Linux (VDS) — ~/.local/share/godot/app_userdata/… (регистр разный).
static func _old_user_dirs() -> Array[String]:
	var base := OS.get_data_dir()
	var out: Array[String] = []
	for godot_dir in ["Godot", "godot"]:
		out.append("%s/%s/app_userdata/%s" % [base, godot_dir, OLD_APP_DIR])
	return out


static func _migrate_user_dir() -> void:
	# Профиль на месте — переезд уже был (или игра новая и данных нет).
	if FileAccess.file_exists("user://profile.cfg"):
		return
	for old_dir in _old_user_dirs():
		if old_dir == OS.get_user_data_dir():
			continue
		var d := DirAccess.open(old_dir)
		if d == null:
			continue
		var moved := 0
		for f in d.get_files():
			var ext := str(f).get_extension().to_lower()
			# profile.cfg.bak_* — тоже забираем: это страховка игрока.
			if not (ext in MIGRATE_EXT or str(f).contains(".cfg.bak")):
				continue
			if DirAccess.copy_absolute(old_dir + "/" + f,
					OS.get_user_data_dir() + "/" + f) == OK:
				moved += 1
		if d.dir_exists("rooms"):
			DirAccess.make_dir_recursive_absolute(
					OS.get_user_data_dir() + "/rooms")
			var rd := DirAccess.open(old_dir + "/rooms")
			if rd != null:
				for f in rd.get_files():
					DirAccess.copy_absolute(old_dir + "/rooms/" + f,
							OS.get_user_data_dir() + "/rooms/" + f)
		if moved > 0:
			print("[migrate] перенесено файлов из «%s»: %d"
					% [old_dir, moved])
			return


## ── Браузер: облегчённая графика и живые шейдеры (21.09) ──
## Замер в чистом Chrome: новый игрок ждал ~370 шейдерных программ, каждая
## 0,1–0,2 с СИНХРОННО (WebGL через ANGLE): 8 с чёрного гаража, 11 с зависшего
## гаража после «СТАРТ», секундные рывки в заезде. Треть программ — тени
## (проход глубины + добавочный проход света на каждый материал), ещё треть —
## повторная компиляция: сцена перестроилась, материалы умерли, а с ними и
## их программы. Поэтому в браузере: теней и MSAA нет (lite_gfx), а по одному
## материалу на каждый шейдер живёт вечно (keep_materials).
static func lite_gfx() -> bool:
	return OS.has_feature("web") \
			or OS.get_cmdline_user_args().has("--lite-gfx")


## ПРОГРЕВ И ЗАГРУЗКА — для ВСЕХ клиентов с экраном (21.09, вечер: то, что в
## браузере не трогает картинку, забрали в Windows/Android): «вечные» материалы
## и прогрев эффектов под лобби (Main._prewarm_fx), черновик трассы до ответа
## сервера (TrackBuilder.bare), плашка «ЗАГРУЗКА…» в гараже. Выделенному серверу
## и headless-стендам не нужно. Ключ --no-warm выключает — для замеров «до/после».
static func warm_gfx() -> bool:
	return DisplayServer.get_name() != "headless" 			and not OS.get_cmdline_user_args().has("--server") 			and not OS.get_cmdline_user_args().has("--no-warm")


## ── КАЧЕСТВО ГРАФИКИ (29.09, меню «НАСТРОЙКИ» в гараже) ──
## Замер на телефоне (Realme, Unisoc T612, см. PROGRESS 29.09): дневные
## трассы 31 к/с, ночной город 4,7, космос 6,9. Дорого стоят тени фар
## (16 прожекторов), карта теней солнца и закраска пикселей — их и
## переключают уровни:
## (Лучи фар 05.10 убраны совсем — решение игрока; строки про них ниже
## описывают, как уровни делили их до этого.)
##   МАКСИМАЛЬНАЯ — всё как было: тени 4096 с мягким фильтром, фары с
##                  тенями у всех машин, полное разрешение;
##   СРЕДНЯЯ      — тени солнца 2048 с лёгким мягким фильтром, луч фар (с
##                  тенью) только у своей машины, 3D в 80 % разрешения;
##   НИЗКАЯ       — без теней, без лучей фар и точечного света (лампы и
##                  свечение остаются), без MSAA, 3D в 60 % разрешения.
## Настройка — про УСТРОЙСТВО, а не про игрока: лежит в своём файле, а не в
## профиле (профиль переезжает между устройствами через облако). В браузере
## действует lite_gfx() — там уровня нет, меню настроек скрыто.
const GFX_LOW := 0
const GFX_MID := 1
const GFX_MAX := 2
const GFX_NAMES := ["НИЗКАЯ", "СРЕДНЯЯ", "МАКСИМАЛЬНАЯ"]
const SETTINGS_PATH := "user://settings.cfg"
var gfx_quality := GFX_MAX


## Уровень для устройства, на котором игрок ещё ничего не выбирал:
## МАКСИМАЛЬНАЯ везде, и на Android тоже (решение игрока 29.09; слабому
## телефону уровень снижают в настройках).
static func gfx_default() -> int:
	return GFX_MAX


## АВТОМАТИЧЕСКИЙ ГАЗ (29.09, настройки): газ нажат всегда, кнопка тормоза
## снимает газ и тормозит, как обычный тормоз (решение игрока). Кнопка
## «ГАЗ» на экране телефона при этом не нужна — TouchControls её прячет.
var auto_gas := false


func set_auto_gas(on: bool) -> void:
	auto_gas = on
	_save_setting("drive", "auto_gas", auto_gas)


## СТОРОНА РУЛЯ на экране телефона (05.10, настройки): по умолчанию кнопки
## руля слева, газ и тормоз справа (решение игрока); true — наоборот, как
## было до 05.10. Раскладку строит TouchControls._layout.
var steer_right := false


func set_steer_right(on: bool) -> void:
	steer_right = on
	_save_setting("drive", "steer_right", steer_right)


## ЗВУК И ВИБРАЦИЯ (06.12, настройки): музыка (Music), звуки кнопок
## (UiSound) и вибрация телефона (Haptics). Всё включено по умолчанию.
## Настройки устройства — в user://settings.cfg, раздел [sound].
var music_on := true
var sfx_on := true
var vibration_on := true


func set_music_on(on: bool) -> void:
	music_on = on
	_save_setting("sound", "music", music_on)
	var m := get_node_or_null("/root/Music")
	if m != null:
		m.set_enabled(on)


func set_sfx_on(on: bool) -> void:
	sfx_on = on
	_save_setting("sound", "sfx", sfx_on)


func set_vibration_on(on: bool) -> void:
	vibration_on = on
	_save_setting("sound", "vibration", vibration_on)


## ЯЗЫК ИГРЫ (05.10, настройки): "" — авто (язык площадки в браузере, язык
## системы на остальных устройствах: русский, иначе английский), "ru" / "en"
## — выбор игрока. Применяет _apply_platform_lang.
var lang_choice := ""
## Гараж после смены языка перезагружается — и должен снова открыть настройки.
var reopen_settings := false


func set_lang_choice(l: String) -> void:
	lang_choice = l if l in Loc.LOCALES else ""
	_save_setting("ui", "lang", lang_choice)
	_apply_platform_lang()


func _save_setting(section: String, key: String, value: Variant) -> void:
	if is_test_profile():
		return
	var cf := ConfigFile.new()
	cf.load(SETTINGS_PATH)
	cf.set_value(section, key, value)
	cf.save(SETTINGS_PATH)


func _load_settings() -> void:
	gfx_quality = gfx_default()
	# Стенды меряют и снимают картинку на умолчании — чужой выбор не читают.
	if is_test_profile():
		return
	var cf := ConfigFile.new()
	if cf.load(SETTINGS_PATH) == OK:
		gfx_quality = clampi(int(cf.get_value("gfx", "quality", gfx_quality)),
				GFX_LOW, GFX_MAX)
		auto_gas = bool(cf.get_value("drive", "auto_gas", false))
		steer_right = bool(cf.get_value("drive", "steer_right", false))
		music_on = bool(cf.get_value("sound", "music", true))
		sfx_on = bool(cf.get_value("sound", "sfx", true))
		vibration_on = bool(cf.get_value("sound", "vibration", true))


## Выбрать уровень: запомнить и применить то, что меняется на ходу
## (разрешение, MSAA, карта теней). Свет и тени сцен берут уровень при
## постройке — заезд строится заново при каждом входе, гараж правит сам.
func set_gfx_quality(q: int) -> void:
	gfx_quality = clampi(q, GFX_LOW, GFX_MAX)
	apply_gfx()
	if is_test_profile():
		return
	var cf := ConfigFile.new()
	cf.load(SETTINGS_PATH)
	cf.set_value("gfx", "quality", gfx_quality)
	cf.save(SETTINGS_PATH)


func apply_gfx() -> void:
	if lite_gfx() or DisplayServer.get_name() == "headless":
		return
	var vp := get_tree().root
	vp.scaling_3d_scale = [0.6, 0.8, 1.0][gfx_quality]
	var msaa: int = ProjectSettings.get_setting_with_override(
			"rendering/anti_aliasing/quality/msaa_3d")
	vp.msaa_3d = Viewport.MSAA_DISABLED if gfx_quality == GFX_LOW \
			else msaa as Viewport.MSAA
	var size: int = ProjectSettings.get_setting_with_override(
			"rendering/lights_and_shadows/directional_shadow/size")
	var bits: bool = ProjectSettings.get_setting_with_override(
			"rendering/lights_and_shadows/directional_shadow/16_bits")
	var soft: int = ProjectSettings.get_setting_with_override(
			"rendering/lights_and_shadows/directional_shadow/soft_shadow_filter_quality")
	if gfx_quality < GFX_MAX:
		size = mini(size, 2048)
		soft = mini(soft, 1)
	RenderingServer.directional_shadow_atlas_set_size(size, bits)
	RenderingServer.directional_soft_shadow_filter_set_quality(soft)
	print("[gfx] качество: %s (3D %d %%, карта теней %d, фильтр %d)"
			% [GFX_NAMES[gfx_quality], int(vp.scaling_3d_scale * 100.0), size, soft])


## Тени солнца и ключевого света гаража.
func gfx_shadows() -> bool:
	return not lite_gfx() and gfx_quality > GFX_LOW


## Точечный свет (неон под машиной, фонари, лампа гаража).
func gfx_point_lights() -> bool:
	return not lite_gfx() and gfx_quality > GFX_LOW


## НИЗКАЯ: погасить точечные источники под узлом. Их ставят CarModelLibrary
## и TrackDecor, которым GameState недоступен (стенды --script идут без
## автозагрузок), — поэтому гасим снаружи, после постройки.
## Свет неона под машиной («NeonLight») в заезде на мобильном рендерере
## (gl_compatibility — телефон) гасим на ЛЮБОМ уровне (05.10): крошечный
## источник задевает полотно, а полотно — один объект на весь круг, и
## рендерер перерисовывает его целиком ради каждого огонька. Замер на
## телефоне: неон у трёх машин — 20 мс кадра (трава 32 → 19,5 к/с). Пятно
## неона на дороге — отдельная плоскость, оно остаётся. Гараж эту функцию
## не зовёт — там неон светит как прежде.
func gfx_strip_lights(root: Node) -> void:
	if root == null:
		return
	var all := not gfx_point_lights()
	var neon := mobile_renderer()
	if not all and not neon:
		return
	var stack: Array[Node] = [root]
	while not stack.is_empty():
		var n: Node = stack.pop_back()
		for c in n.get_children():
			stack.append(c)
		if n is OmniLight3D and (all or n.name == "NeonLight"):
			(n as OmniLight3D).visible = false


## Рендерер телефона (и браузера): gl_compatibility. Точечный свет там
## стоит по проходу на каждый задетый объект — см. gfx_strip_lights.
static func mobile_renderer() -> bool:
	# Своего RenderingDevice нет только у gl_compatibility (в 4.3 метода
	# «текущий рендерер» у RenderingServer ещё нет).
	return RenderingServer.get_rendering_device() == null


var _kept_materials := {}           # RID шейдера → материал (держим ссылку)
var web_tapped := false             # браузер: игрок уже кликнул (звук разрешён)


## Перед сменой/перестройкой сцены: запомнить по одному материалу на шейдер.
## Одинаковые StandardMaterial3D делят шейдер по ключу настроек; пока жив
## хоть один — скомпилированные программы не выбрасываются.
func keep_materials(root: Node) -> void:
	if not warm_gfx() or root == null:
		return
	var stack: Array[Node] = [root]
	while not stack.is_empty():
		var n: Node = stack.pop_back()
		stack.append_array(n.get_children())
		if n is GeometryInstance3D:
			var g := n as GeometryInstance3D
			_keep_material(g.material_override)
			_keep_material(g.material_overlay)
		if n is MeshInstance3D:
			var mi := n as MeshInstance3D
			if mi.mesh != null:
				for s in mi.mesh.get_surface_count():
					_keep_material(mi.get_active_material(s))
		elif n is CPUParticles3D:
			var pm := (n as CPUParticles3D).mesh
			if pm != null:
				for s in pm.get_surface_count():
					_keep_material(pm.surface_get_material(s))
		elif n is MultiMeshInstance3D:
			var mm := (n as MultiMeshInstance3D).multimesh
			if mm != null and mm.mesh != null:
				for s in mm.mesh.get_surface_count():
					_keep_material(mm.mesh.surface_get_material(s))


func _keep_material(m: Material) -> void:
	if m == null:
		return
	var key := material_key(m)
	if key != "" and not _kept_materials.has(key):
		_kept_materials[key] = m


## Ключ «какой шейдер у материала». У BaseMaterial3D в Godot 4.3 RID шейдера
## из скрипта не достать (get_shader_rid появился позже — первый вариант
## кода молча падал на нём, и НИ ОДИН материал не запоминался: шейдеры
## эффектов пересобирались сотнями за заезд, найдено 21.09 вечером). Шейдер
## стандартного материала определяется его перечислениями, флагами и тем,
## какие текстуры заданы, — их и собираем: все свойства bool/int и наличие
## каждой текстуры. Лишнее свойство в ключе (render_priority, кадры атласа)
## даёт разве что пару лишних материалов в запасе — безвредно.
var _mat_props := {}                # класс → [[имена bool/int], [имена текстур]]


func material_key(m: Material) -> String:
	if m is ShaderMaterial:
		var sh := (m as ShaderMaterial).shader
		return "S%d" % sh.get_rid().get_id() if sh != null else ""
	if not (m is BaseMaterial3D):
		return ""
	var cls := m.get_class()
	if not _mat_props.has(cls):
		var flags: Array[String] = []
		var texs: Array[String] = []
		for p: Dictionary in m.get_property_list():
			if (int(p["usage"]) & PROPERTY_USAGE_STORAGE) == 0:
				continue
			var pname := str(p["name"])
			if pname.begins_with("resource_") or pname == "render_priority" 					or pname.begins_with("particles_anim_"):
				continue
			if int(p["type"]) == TYPE_BOOL or int(p["type"]) == TYPE_INT:
				flags.append(pname)
			elif int(p["type"]) == TYPE_OBJECT 					and str(p["hint_string"]).contains("Texture"):
				texs.append(pname)
		_mat_props[cls] = [flags, texs]
	var key := cls
	for pname: String in _mat_props[cls][0]:
		key += "|%d" % int(m.get(pname))
	for pname: String in _mat_props[cls][1]:
		key += "1" if m.get(pname) != null else "0"
	return key


var _first_frame_told := false


## Браузер: гараж нарисован — страница снимает заставку (shell.html держит её,
## пока первый кадр компилирует шейдеры) и сообщает площадке LoadingAPI.ready.
func platform_first_frame() -> void:
	if _first_frame_told or not OS.has_feature("web"):
		return
	_first_frame_told = true
	await RenderingServer.frame_post_draw
	await RenderingServer.frame_post_draw
	JavaScriptBridge.eval("window.bhrFirstFrame && window.bhrFirstFrame()", true)


var debug_no_scene_warm := false    # замеры: «?nowarm=1» — без двойников сцены


func _apply_debug_flags() -> void:
	Car.debug_autodrive = OS.get_cmdline_user_args().has("--autodrive")
	if OS.has_feature("web"):
		Car.debug_autodrive = bool(JavaScriptBridge.eval(
				"/^(localhost|127\\.0\\.0\\.1)$/.test(location.hostname) && location.search.indexOf('autodrive=1') >= 0", true))
		debug_no_scene_warm = bool(JavaScriptBridge.eval(
				"/^(localhost|127\\.0\\.0\\.1)$/.test(location.hostname) && location.search.indexOf('nowarm=1') >= 0", true))


func _apply_lite_gfx() -> void:
	if not lite_gfx():
		return
	var vp := get_tree().root
	vp.msaa_3d = Viewport.MSAA_DISABLED
	print("[gfx] браузер: облегчённая графика (без теней и MSAA)")


func _ready() -> void:
	var sel := ""
	_apply_lite_gfx()
	_apply_debug_flags()
	_migrate_user_dir()
	_apply_platform_lang()
	_cloud_restore()
	var cf := ConfigFile.new()
	if cf.load(PROFILE_PATH) == OK:
		_save_rev = int(cf.get_value("profile", "rev", 0))
		xp = int(cf.get_value("profile", "xp", 0))
		money = int(cf.get_value("profile", "money", 0))
		_ads_in_pair = int(cf.get_value("profile", "ads_in_pair", 0))
		_ad_pair_done_at = float(cf.get_value("profile",
				"ad_pair_done_at", 0.0))
		_daily_day = int(cf.get_value("profile", "daily_day", 0))
		_daily_last = int(cf.get_value("profile", "daily_last", 0))
		game_mode = str(cf.get_value("profile", "game_mode", MODE_RACE))
		player_name = sanitize_name(str(cf.get_value("profile",
				"player_name", "")))
		owned_cars = Array(cf.get_value("profile", "owned_cars", []))
		var colors: Variant = cf.get_value("profile", "car_colors", {})
		if colors is Dictionary:
			car_colors = colors
		var ups: Variant = cf.get_value("profile", "car_upgrades", {})
		if ups is Dictionary:
			car_upgrades = ups
		var tun: Variant = cf.get_value("profile", "car_tuning", {})
		if tun is Dictionary:
			car_tuning = tun
		var packs: Variant = cf.get_value("profile", "car_packs", {})
		if packs is Dictionary:
			car_packs = packs
		var items: Variant = cf.get_value("profile", "car_items", {})
		if items is Dictionary:
			car_items = items
		var wups: Variant = cf.get_value("profile", "weapon_upgrades", {})
		if wups is Dictionary:
			weapon_upgrades = {}
			for k in wups:
				weapon_upgrades[int(k)] = clampi(int(wups[k]), 0, Weapons.STEPS)
		_migrate_items()
		sel = str(cf.get_value("profile", "selected_car", ""))
		uid = SocialServer.clean_uid(str(cf.get_value("profile", "uid", "")))
		var st: Variant = cf.get_value("profile", "stats", {})
		if st is Dictionary and not (st as Dictionary).is_empty():
			stats = empty_stats()
			for k in stats:
				if (st as Dictionary).has(k):
					stats[k] = st[k]
			if not (stats.cars is Dictionary):
				stats.cars = {}
		var fr: Variant = cf.get_value("profile", "friends", [])
		if fr is Array:
			friends = []
			for f in fr:
				var n := sanitize_name(str(f))
				if n != "" and not friends.has(n):
					friends.append(n)
			if friends.size() > FRIENDS_MAX:
				friends.resize(FRIENDS_MAX)
	# Идентификатор — один раз и навсегда (см. uid).
	if uid == "":
		uid = Crypto.new().generate_random_bytes(8).hex_encode()
		_save_profile()
	# Восстановить выбор машины; пропавшая/некупленная база → стартовая.
	if not CarModelLibrary.CAR_IDS.has(sel) or not car_owned(sel):
		sel = FREE_CARS[0]
	selected_car_id = full_id(sel)
	_load_settings()
	apply_gfx()
	# Строка в лог с ПЕРВОЙ секунды запуска: какой файл прочитан и что в
	# нём было. 04.09 игрок трижды сообщал «прогресс исчез» — без этой
	# строки каждый раз приходилось гадать по времени записи файлов.
	print("[profile] %s%s: уровень %d (xp %d), монет %d, машин %d, имя «%s»"
			% [PROFILE_PATH, "  ← ТЕСТОВЫЙ (стенд)" if is_test_profile() else "",
			level_info().x, xp, money, owned_cars.size(), display_name()])


## Профиль стенда, а не игрока: гараж и заезд поднимаются на пустышке
## (см. _pick_profile_path). Гараж рисует по этому флагу красную плашку,
## чтобы пустой гараж стенда не принимали за пропавший прогресс.
func is_test_profile() -> bool:
	return PROFILE_PATH == PROFILE_TEST_PATH


## Общая чистка имени: пробелы по краям и повторные внутри, длина NAME_MAX.
## Ей же сервер чистит имена, присланные клиентами (Main._set_slot_name).
static func sanitize_name(n: String) -> String:
	n = n.strip_edges()
	while n.contains("  "):
		n = n.replace("  ", " ")
	return n.left(NAME_MAX)


## Запомнить имя игрока (переживает перезапуск игры).
func set_player_name(n: String) -> void:
	player_name = sanitize_name(n)
	_save_profile()


## Имя для показа: пока не введено — просто «Игрок».
func display_name() -> String:
	return player_name if player_name != "" else Loc.t("Игрок")


## Имя с платформы (Яндекс Игры). Работает только в web-сборке: страница
## после инициализации Yandex SDK должна положить имя авторизованного
## игрока в window.bhrPlayerName:
##   ysdk.getPlayer().then(p => { window.bhrPlayerName = p.getName(); });
## Пустая строка — платформа имени не дала (не web-сборка, игрок-аноним,
## SDK ещё грузится) — тогда гараж спросит имя сам.
func platform_name() -> String:
	if not OS.has_feature("web"):
		return ""
	var v: Variant = JavaScriptBridge.eval("window.bhrPlayerName || ''", true)
	return sanitize_name(str(v)) if v != null else ""


## Язык интерфейса с платформы (Яндекс Игры, требование 2.14): обёртка
## tools/yandex/shell.html кладёт ysdk.environment.i18n.lang в
## window.bhrLang сразу после YaGames.init(), до запуска движка. Пустая
## строка — не web-сборка или SDK нет.
func platform_lang() -> String:
	if not OS.has_feature("web"):
		return ""
	var v: Variant = JavaScriptBridge.eval("window.bhrLang || ''", true)
	return str(v).to_lower() if v != null else ""


## Выбрать язык игры (Loc). По убыванию силы: ключ `--lang=en` (стенды,
## проверка перевода); выбор игрока в настройках (lang_choice); язык SDK
## площадки; язык системы (05.10: русский, иначе английский). Стенды
## (тестовый профиль) без ключа всегда русские — снимки и проверки текстов
## не должны зависеть от языка машины, на которой их гоняют.
func _apply_platform_lang() -> void:
	if not is_test_profile() and not _lang_loaded:
		_lang_loaded = true
		var cf := ConfigFile.new()
		if cf.load(SETTINGS_PATH) == OK:
			var saved := str(cf.get_value("ui", "lang", ""))
			lang_choice = saved if saved in Loc.LOCALES else ""
	var lang := platform_lang()
	if lang == "" and not is_test_profile():
		lang = OS.get_locale_language()
	var forced := Loc.cmdline_lang()
	var locale := Loc.pick_locale(lang)
	if lang_choice != "":
		locale = lang_choice
	if forced != "":
		locale = forced
	Loc.setup(locale)
	print("[lang] язык устройства «%s», выбор игрока «%s» -> игра: %s"
			% [lang, lang_choice, TranslationServer.get_locale()])


var _lang_loaded := false


## ---- Облачные сохранения Яндекс Игр (требование 1.9, 18.09.2026) ----
## Игре с прогрессом мало хранилища браузера (IndexedDB теряется при смене
## устройства/браузера и чистке кэша): профиль дублируется в данные игрока
## SDK (player.setData — работает и без авторизации). Обёртка
## tools/yandex/shell.html ДО запуска движка кладёт облачную копию в
## window.bhrCloudProfile / bhrCloudRev, запись идёт через
## window.bhrCloudSave(text, rev) (там же — троттлинг под лимиты SDK).
## Какая копия свежее, решает счётчик записей «rev» (при равенстве — опыт).
var _save_rev := 0


func _cloud_restore() -> void:
	if not OS.has_feature("web") or is_test_profile():
		return
	var v: Variant = JavaScriptBridge.eval("window.bhrCloudProfile || ''", true)
	var text := str(v) if v != null else ""
	if text == "":
		return
	var cloud := ConfigFile.new()
	if cloud.parse(text) != OK:
		push_warning("[cloud] облачный профиль не разобрать — оставляем локальный")
		return
	var local := ConfigFile.new()
	var have_local := local.load(PROFILE_PATH) == OK
	var c_rev := int(cloud.get_value("profile", "rev", 0))
	var l_rev := int(local.get_value("profile", "rev", 0)) if have_local else -1
	var c_xp := int(cloud.get_value("profile", "xp", 0))
	var l_xp := int(local.get_value("profile", "xp", 0)) if have_local else -1
	if c_rev > l_rev or (c_rev == l_rev and c_xp > l_xp):
		if have_local:
			var abs := ProjectSettings.globalize_path(PROFILE_PATH)
			DirAccess.copy_absolute(abs, abs + ".bak_cloud")
		cloud.save(PROFILE_PATH)
		print("[cloud] взят облачный профиль: rev %d (локальный %d), xp %d" % [c_rev, l_rev, c_xp])
	else:
		print("[cloud] локальный профиль свежее: rev %d против облачного %d" % [l_rev, c_rev])


func _cloud_push(cf: ConfigFile) -> void:
	if not OS.has_feature("web") or is_test_profile():
		return
	JavaScriptBridge.eval("window.bhrCloudSave && window.bhrCloudSave(%s, %d)"
			% [JSON.stringify(cf.encode_to_text()), _save_rev])


## Разметка геймплея для Яндекс Игр (ysdk.features.GameplayAPI.start/stop,
## 17.09): заезд или матч идёт — true (после «GO!»), финиш и уход со сцены
## — false. Идемпотентность и пауза при уходе со вкладки — в обёртке
## tools/yandex/shell.html (window.bhrGameplay). Вне web — ничего.
func platform_gameplay(on: bool) -> void:
	if not OS.has_feature("web"):
		return
	JavaScriptBridge.eval("window.bhrGameplay && window.bhrGameplay(%s)"
			% ("true" if on else "false"))


## Задать число участников заезда (в профиле не хранится — см. race_size).
func set_race_size(n: int) -> void:
	race_size = n


## Запомнить выбранный режим игры (гонка/футбол).
func set_game_mode(m: String) -> void:
	game_mode = m
	_save_profile()


## Начислить опыт и сразу сохранить профиль на диск. Каждый взятый уровень
## приносит бонус монет LEVEL_MONEY × номер нового уровня (2-й — 400,
## 10-й — 2000…): уровень должен ОЩУЩАТЬСЯ наградой, а не только цифрой.
func add_xp(amount: int) -> void:
	var before: int = level_info().x
	xp += maxi(0, amount)
	var after: int = level_info().x
	for lv in range(before + 1, after + 1):
		money += LEVEL_MONEY * lv
	_save_profile()
	for lv in range(before + 1, after + 1):
		level_up.emit(lv)


## Начислить монеты и сразу сохранить профиль.
func add_money(amount: int) -> void:
	money += maxi(0, amount)
	_save_profile()


## Списать монеты (покупка). Не хватает — false и ничего не меняется.
func try_spend(amount: int) -> bool:
	if amount < 0 or money < amount:
		return false
	money -= amount
	_save_profile()
	return true


# ---- Парк машин: владение, покупка, скины ----

## Машина куплена или стартовая.
func car_owned(base: String) -> bool:
	return FREE_CARS.has(base) or owned_cars.has(base)


## Уровень открытия базы (стартовые — 1).
func car_unlock_level(base: String) -> int:
	return (CAR_UNLOCKS[base] as Vector2i).x if CAR_UNLOCKS.has(base) else 1


## Цена базы в монетах (стартовые — 0).
func car_price(base: String) -> int:
	return (CAR_UNLOCKS[base] as Vector2i).y if CAR_UNLOCKS.has(base) else 0


## Купить машину: нужен уровень открытия и монеты. false — не вышло
## (уже куплена / уровень мал / монет не хватает).
func try_buy_car(base: String) -> bool:
	if car_owned(base) or not CAR_UNLOCKS.has(base):
		return false
	if level_info().x < car_unlock_level(base):
		return false
	var price := car_price(base)
	if not try_spend(price):
		return false
	owned_cars.append(base)
	_save_profile()
	purchased.emit("car", base, price)
	return true


## Выбранный цвет скина машины (не выбирался — цвет по умолчанию).
## У аркадных цвет живёт в комплектации (car_tuning).
func color_of(base: String) -> String:
	if CarModelLibrary.is_arcade(base):
		return str(tuning_of(base)["color"])
	return str(car_colors.get(base, CarModelLibrary.default_color(base)))


## Запомнить цвет скина; если эта машина сейчас выбрана — перекрасить
## и выбор. Переживает перезапуск игры.
func set_car_color(base: String, color: String) -> void:
	if CarModelLibrary.is_arcade(base):
		set_tuning(base, "color", color)
		return
	car_colors[base] = color
	_refresh_selected(base)
	_save_profile()


## Полный id скина машины с её текущим цветом / комплектацией
## (аркадные и советские — с деталями, прочие — база).
func full_id(base: String) -> String:
	var cfg := tuning_of(base)
	cfg["color"] = color_of(base)
	return CarModelLibrary.tuned_id(base, cfg)


## Выбрать машину (база): selected_car_id собирается с её текущим цветом
## и комплектацией. Переживает перезапуск игры.
func select_car(base: String) -> void:
	selected_car_id = full_id(base)
	_save_profile()


## Если base сейчас выбрана — пересобрать selected_car_id (цвет/детали).
func _refresh_selected(base: String) -> void:
	if CarModelLibrary.base_id(selected_car_id) == base:
		selected_car_id = full_id(base)


# ---- Улучшения: ступени слотов ----

## Цена, от которой считаются улучшения и пакеты: цена машины, у
## стартовых — условная FREE_CAR_BASE_PRICE.
func price_base(base: String) -> int:
	return car_price(base) if CAR_UNLOCKS.has(base) else FREE_CAR_BASE_PRICE


# ---- Косметика поштучно: детали кузова, наклейки, полоса (03.09) ----
# Каждый элемент покупается ОТДЕЛЬНО (просьба 03.09: «не несколько за
# раз»). Ключ элемента: «слот:номер» для детали (engine:4, wheel:5),
# «sticker:N» для наклейки, «line» для двойной полосы. Купленное лежит в
# car_items[база][ключ] = true. Металлик остаётся одним элементом-пакетом
# (car_packs), краски бесплатны.

## Разобрать ключ элемента: [вид, слот, номер]; вид — "part" | "sticker"
## | "line" | "metal" (слот — цвет) | "" (ключ не про эту игру).
static func item_parts(key: String) -> Array:
	if key == "line":
		return ["line", "", 0]
	var slot := key.get_slice(":", 0)
	if key.count(":") != 1:
		return ["", "", 0]
	if slot == "metal":
		var color := key.get_slice(":", 1)
		return [slot, color, 0] if CarModelLibrary.ARCADE_COLORS.has(color) \
				else ["", "", 0]
	if CarModelLibrary.FX_KEYS.has(slot):
		# Эффекты (дым, неон, тонировка): палитра шире — с белым и чёрным.
		var fcolor := key.get_slice(":", 1)
		return [slot, fcolor, 0] if CarModelLibrary.FX_COLORS.has(fcolor) \
				else ["", "", 0]
	var idx := int(key.get_slice(":", 1))
	if idx <= 0 or idx > CarModelLibrary.PART_COUNT:
		return ["", "", 0]
	if slot == "sticker":
		return ["sticker", "", idx]
	if UPGRADE_SLOTS.has(slot) and CarModelLibrary.part_tier(slot, idx) > 0:
		return ["part", slot, idx]
	return ["", "", 0]


func item_owned(base: String, key: String) -> bool:
	var items: Dictionary = car_items.get(base, {})
	return bool(items.get(key, false))


## Цена элемента: деталь — процент от цены машины по ярусу (I/II/III —
## PART_PRICE_PCT), наклейка и полоса — STICKER_PRICE_PCT. Округление до
## десятков; 0 — ключ не продаётся (сток).
func item_price(base: String, key: String) -> int:
	var p := item_parts(key)
	match String(p[0]):
		"part":
			var tier: int = CarModelLibrary.part_tier(p[1], p[2])
			return maxi(10, int(round(price_base(base)
					* PART_PRICE_PCT[tier - 1] / 10.0)) * 10)
		"sticker", "line":
			return maxi(STICKER_MIN, int(round(price_base(base)
					* STICKER_PRICE_PCT / 10.0)) * 10)
		"metal":
			return maxi(METAL_MIN, int(round(price_base(base)
					* METAL_PRICE_PCT / 10.0)) * 10)
		"smoke":
			return maxi(SMOKE_MIN, int(round(price_base(base)
					* SMOKE_PRICE_PCT / 10.0)) * 10)
		"neon":
			return maxi(NEON_MIN, int(round(price_base(base)
					* NEON_PRICE_PCT / 10.0)) * 10)
		"glass":
			# Тонировка стёкол (04.09) — по цене дыма.
			return maxi(SMOKE_MIN, int(round(price_base(base)
					* SMOKE_PRICE_PCT / 10.0)) * 10)
	return 0


## Уровень игрока, с которого элемент продаётся: детали — по ярусу
## (PART_LEVELS), наклейки и полоса — с первого.
func item_unlock_level(base: String, key: String) -> int:
	var p := item_parts(key)
	if String(p[0]) == "part":
		return PART_LEVELS[CarModelLibrary.part_tier(p[1], p[2]) - 1]
	return 1


## Купить элемент: своя машина; дым и неон («smoke:<цвет>»,
## «neon:<цвет>») — любой машине; детали — только со слотами (аркадная
## или советская — CarModelLibrary.has_parts; у советских деталь должна
## быть из её набора slot_options), наклейки/полоса/металлик — только у
## аркадных; уровень, монеты, ещё не куплен. Порядок свободный — ярус II
## можно брать без яруса I.
func try_buy_item(base: String, key: String) -> bool:
	if not car_owned(base):
		return false
	var p := item_parts(key)
	var kind := String(p[0])
	if kind == "" or item_owned(base, key):
		return false
	if CarModelLibrary.FX_KEYS.has(kind) or kind == "line":
		pass   # эффекты и полоса (04.09) продаются всем машинам
	elif not CarModelLibrary.has_parts(base):
		return false
	elif kind == "part":
		if not CarModelLibrary.slot_options(base, p[1]).has(int(p[2])):
			return false
	elif not CarModelLibrary.is_arcade(base):
		return false
	if level_info().x < item_unlock_level(base, key):
		return false
	var iprice := item_price(base, key)
	if not try_spend(iprice):
		return false
	if not car_items.has(base):
		car_items[base] = {}
	car_items[base][key] = true
	_save_profile()
	purchased.emit("item", "%s:%s" % [base, key], iprice)
	return true


# ---- Магазин оружия (08.09): три ступени на каждый вид ----
# Единственная прокачка, влияющая на игру (ЭКОНОМИКА.md, раздел 7):
# ступени покупаются ПО ПОРЯДКУ (II без I нельзя), каждая — со своего
# уровня профиля и за свою цену (Weapons.STEP_LEVELS / STEP_PRICES по
# группе вида). Само оружие по-прежнему надо поймать в боксе.
var weapon_upgrades := {}   # вид (int) → ступень 0..3


## Ступень вида у игрока: купленная, но не ниже бесплатной
## (Weapons.FREE_STEP — ракета/масло/ускорение/щит I у всех с 1-го уровня).
func weapon_step(kind: int) -> int:
	return maxi(clampi(int(weapon_upgrades.get(kind, 0)), 0, Weapons.STEPS),
			Weapons.free_step(kind))


## Следующая покупаемая ступень (1..3) или 0, если все куплены.
func weapon_next_step(kind: int) -> int:
	var s := weapon_step(kind)
	return s + 1 if s < Weapons.STEPS else 0


## Уровень, с которого продаётся СЛЕДУЮЩАЯ ступень вида (0 — всё куплено).
func weapon_next_level(kind: int) -> int:
	var s := weapon_next_step(kind)
	return Weapons.step_level(kind, s) if s > 0 else 0


func weapon_next_price(kind: int) -> int:
	var s := weapon_next_step(kind)
	return Weapons.step_price(kind, s) if s > 0 else 0


## Купить следующую ступень вида: вид известен, ступени остались, уровень
## взят, монет хватает. Ступени берутся строго по порядку.
func try_buy_weapon_step(kind: int) -> bool:
	if kind < 0 or kind >= Weapons.COUNT:
		return false
	var s := weapon_next_step(kind)
	if s <= 0:
		return false
	if level_info().x < Weapons.step_level(kind, s):
		return false
	var wprice := Weapons.step_price(kind, s)
	if not try_spend(wprice):
		return false
	weapon_upgrades[kind] = s
	_save_profile()
	purchased.emit("weapon", "%s:%d" % [Weapons.display_name(kind), s], wprice)
	return true


## Набор ступеней для машины игрока (Car.weapon_steps): байт на вид в
## порядке Weapons.*. Так же уезжает серверу в hello.
func weapon_steps() -> PackedByteArray:
	var out := PackedByteArray()
	out.resize(Weapons.COUNT)
	for kind in Weapons.COUNT:
		out[kind] = weapon_step(kind)
	return out


## Сколько ступеней КУПЛЕНО всего (подпись кнопки «ОРУЖИЕ» в гараже) —
## бесплатные ступени не считаются.
func weapon_steps_total() -> int:
	var n := 0
	for kind in Weapons.COUNT:
		n += maxi(0, weapon_step(kind) - Weapons.free_step(kind))
	return n


## Сколько элементов слота/наклеек куплено (для подписей панели).
func items_owned_count(base: String, prefix: String) -> int:
	var n := 0
	for key in car_items.get(base, {}):
		if String(key).begins_with(prefix):
			n += 1
	return n


## Перенос профилей до 03.09: ступень слота N открывала детали ярусов
## 1..N, пакет «Наклейки» — все наклейки и полосу. Переводим в поштучное
## владение, чтобы купленное не пропало; старые ключи в профиле остаются
## (перенос повторяется при каждом запуске — он идемпотентен).
func _migrate_items() -> void:
	for base in car_upgrades:
		var ups: Variant = car_upgrades[base]
		if not ups is Dictionary:
			continue
		for slot in ups:
			var lv := clampi(int(ups[slot]), 0, UPGRADE_STEPS)
			for idx in range(1, CarModelLibrary.PART_COUNT + 1):
				var tier := CarModelLibrary.part_tier(str(slot), idx)
				if tier >= 1 and tier <= lv:
					_grant_item(base, "%s:%d" % [slot, idx])
	for base in car_packs:
		if pack_owned(base, PACK_STICKERS):
			for idx in range(1, CarModelLibrary.PART_COUNT + 1):
				_grant_item(base, "sticker:%d" % idx)
			_grant_item(base, "line")
		if pack_owned(base, PACK_METALLIC):
			for color in CarModelLibrary.ARCADE_COLORS:
				_grant_item(base, "metal:%s" % color)


func _grant_item(base: String, key: String) -> void:
	if not car_items.has(base):
		car_items[base] = {}
	car_items[base][key] = true


# ---- Косметика: пакеты и комплектация аркадных машин ----

func pack_owned(base: String, pack: String) -> bool:
	var packs: Dictionary = car_packs.get(base, {})
	return bool(packs.get(pack, false))


func pack_price(base: String, pack: String) -> int:
	var raw := price_base(base) * float(PACK_PCT.get(pack, 0.0))
	return maxi(int(PACK_MIN.get(pack, 0)), int(round(raw / 10.0)) * 10)


## Купить пакет косметики (наклейки / металлик) на свою машину.
func try_buy_pack(base: String, pack: String) -> bool:
	if not car_owned(base) or not PACK_PCT.has(pack) or pack_owned(base, pack):
		return false
	var pprice := pack_price(base, pack)
	if not try_spend(pprice):
		return false
	if not car_packs.has(base):
		car_packs[base] = {}
	car_packs[base][pack] = true
	_save_profile()
	purchased.emit("pack", "%s:%s" % [base, pack], pprice)
	return true


## Комплектация машины (копия; пропущенное — сток: у аркадных колёса №1,
## у советских родные; цвет — по умолчанию для этой базы).
func tuning_of(base: String) -> Dictionary:
	var cfg: Dictionary = CarModelLibrary.default_cfg(base)
	var saved: Dictionary = car_tuning.get(base, {})
	for k in saved:
		cfg[k] = saved[k]
	# Профили дня 03.09: один цвет на все детали (pcolor) и цвет полосы
	# (lcolor) → цвета по деталям (color_<слот>), если те не заданы.
	if saved.has("pcolor"):
		for slot in CarModelLibrary.PART_SLOTS:
			var key: String = CarModelLibrary.COLOR_KEYS[slot]
			if not saved.has(key):
				cfg[key] = saved["pcolor"]
		cfg.erase("pcolor")
	if saved.has("lcolor"):
		if not saved.has("color_line"):
			cfg["color_line"] = saved["lcolor"]
		cfg.erase("lcolor")
	return cfg


## Можно ли поставить value в ключ key комплектации: деталь, наклейка и
## полоса — куплен ли именно этот элемент (сток и «ничего» свободны;
## у советских деталь ещё и из набора машины), металлик — куплен ли
## металлик ТЕКУЩЕГО цвета; цвет, оттенок, цвет деталей (pcolor) и
## полосы (lcolor) свободны.
func tuning_allowed(base: String, key: String, value: Variant) -> bool:
	match key:
		"color": return CarModelLibrary.ARCADE_COLORS.has(str(value))
		"color_wheel", "color_engine", "color_spoiler", "color_exhaust", "color_line":
			return str(value).is_empty() or CarModelLibrary.is_paint_spec(str(value))
		"shade": return int(value) >= 1 and int(value) <= 3
		"glitter":
			return int(value) == 0 \
					or item_owned(base, "metal:%s" % str(tuning_of(base)["color"]))
		"sticker":
			return int(value) == 0 or item_owned(base, "sticker:%d" % int(value))
		"line":
			return int(value) == 0 or item_owned(base, "line")
		"smoke", "neon", "glass":
			return str(value).is_empty() or item_owned(base, "%s:%s" % [key, str(value)])
		"wheel", "engine", "spoiler", "exhaust":
			if not CarModelLibrary.slot_options(base, key).has(int(value)):
				return false
			return CarModelLibrary.part_tier(key, int(value)) == 0 \
					or item_owned(base, "%s:%d" % [key, int(value)])
	return false


## Поставить деталь/краску/наклейку/эффект (проверяет права, см.
## tuning_allowed; дым и неон — любой машине, остальное — со слотами);
## если машина выбрана — обновляет и выбор. Переживает перезапуск.
func set_tuning(base: String, key: String, value: Variant) -> bool:
	# Без слотов (Unity-машины) можно только эффекты и полосу с её цветом.
	if not CarModelLibrary.has_parts(base) and not CarModelLibrary.FX_KEYS.has(key) \
			and key != "line" and key != "color_line":
		return false
	if not tuning_allowed(base, key, value):
		return false
	if not car_tuning.has(base):
		car_tuning[base] = {}
	car_tuning[base][key] = value
	# Перекрасили в цвет, чей металлик не куплен, — металлик гаснет.
	if key == "color" and int(tuning_of(base)["glitter"]) == 1 \
			and not item_owned(base, "metal:%s" % str(value)):
		car_tuning[base]["glitter"] = 0
	_refresh_selected(base)
	_save_profile()
	return true


## Опыт за место в заезде (place с единицы; хуже 4-го — как за 4-е).
func place_xp(place: int) -> int:
	return PLACE_XP[clampi(place, 1, PLACE_XP.size()) - 1]


## Монеты за место в заезде (place с единицы; хуже 4-го — как за 4-е).
func place_money(place: int) -> int:
	return PLACE_MONEY[clampi(place, 1, PLACE_MONEY.size()) - 1]


## Уровень из опыта: на следующий уровень нужно 40·N + 60 (N — текущий).
## 1→2: 100 (один хороший заезд), 5→6: 260, 10→11: 460, 29→30: 1220;
## суммарно до 30-го ~19 000 опыта — ~320 заездов, ~27 часов. Кривая,
## разблокировки по уровням и цены — в ЭКОНОМИКА.md.
## Возвращает [уровень, опыт внутри уровня, цена следующего уровня].
func level_info() -> Vector3i:
	var lv := 1
	var left := xp
	while left >= lv * 40 + 60:
		left -= lv * 40 + 60
		lv += 1
	return Vector3i(lv, left, lv * 40 + 60)


# ---- Реклама с вознаграждением (учёт пар и кулдауна) ----

## Доступен ли сейчас ролик (пара не исчерпана или кулдаун вышел).
func ad_available() -> bool:
	return ad_cooldown_left() <= 0.0


## Сколько секунд ждать до следующей пары роликов (0 — можно смотреть).
func ad_cooldown_left() -> float:
	if _ads_in_pair < AD_PAIR_SIZE:
		return 0.0
	var passed := Time.get_unix_time_from_system() - _ad_pair_done_at
	if passed >= AD_COOLDOWN:
		_ads_in_pair = 0   # кулдаун вышел — пара снова целая
		return 0.0
	return AD_COOLDOWN - passed


## Сколько роликов текущей пары уже досмотрено (0 — пара целая). Кнопке
## в гараже: «+500 за рекламу» против «ещё ролик · +500».
func ad_pair_progress() -> int:
	ad_cooldown_left()   # вышел кулдаун — сам обнуляет счётчик пары
	return _ads_in_pair


## Ролик ДОСМОТРЕН (звать после onRewarded платформы). Возвращает
## начисленные монеты: 0 за первый ролик пары, AD_PAIR_REWARD за второй
## (награда даётся именно за пару). Вне окна доступности — 0 и без учёта.
func register_ad() -> int:
	if not ad_available():
		return 0
	_ads_in_pair += 1
	if _ads_in_pair < AD_PAIR_SIZE:
		_save_profile()
		ad_rewarded.emit(0)   # первый ролик пары: досмотрен, награды нет
		return 0
	_ad_pair_done_at = Time.get_unix_time_from_system()
	money += AD_PAIR_REWARD
	_save_profile()
	ad_rewarded.emit(AD_PAIR_REWARD)
	return AD_PAIR_REWARD


# ---- Ежедневный вход ----
# Гараж на входе показывает окно с неделей наград (CarSelect._show_daily):
# спрашивает daily_available() / daily_index() / daily_reward(), по кнопке
# зовёт claim_daily().

## Сегодняшняя дата числом (дней от эпохи) по МЕСТНОМУ календарю игрока.
static func _day_number() -> int:
	var t := Time.get_datetime_dict_from_system()
	var midnight := Time.get_unix_time_from_datetime_dict({
		year = t.year, month = t.month, day = t.day,
		hour = 0, minute = 0, second = 0,
	})
	return int(midnight / 86400)


## Какой день недели наград сейчас предлагается (0..6). Пропуск дня
## (или переведённые далеко назад часы) — цепочка с начала; забрал все
## семь и пришёл на следующий день — новая неделя с первого.
func daily_index() -> int:
	if _daily_day <= 0 or _day_number() - _daily_last > 1:
		return 0
	return _daily_day % DAILY_REWARDS.size()


## Награда, которая ждёт сегодня, в монетах.
func daily_reward() -> int:
	return int(DAILY_REWARDS[daily_index()])


## Сегодня ещё не забирали. Часы, переведённые НАЗАД, награду не дают:
## подарок ждёт, пока дата не перевалит за день последнего получения
## (иначе неделю можно было бы пройти за минуту стрелками часов).
func daily_available() -> bool:
	return _day_number() > _daily_last


## Забрать сегодняшнюю награду. Возвращает начисленные монеты
## (0 — сегодня уже забирали).
func claim_daily() -> int:
	if not daily_available():
		return 0
	var idx := daily_index()
	var coins := int(DAILY_REWARDS[idx])
	_daily_day = idx + 1
	_daily_last = _day_number()
	money += coins
	_save_profile()
	daily_claimed.emit(_daily_day, coins)
	return coins


## Сохранить профиль ЦЕЛИКОМ. Раньше каждый сеттер делал «load → одно поле
## → save», и битый profile.cfg (load не OK) перезаписывался одним этим
## полем — опыт, монеты и купленные машины пропадали. Теперь нечитаемый
## файл откладывается в сторону (.broken), а на диск идёт полный набор.
func _save_profile() -> void:
	var cf := ConfigFile.new()
	var err := cf.load(PROFILE_PATH)
	if err != OK and err != ERR_FILE_NOT_FOUND:
		var abs := ProjectSettings.globalize_path(PROFILE_PATH)
		DirAccess.copy_absolute(abs, abs + ".broken")
		cf = ConfigFile.new()
	elif err == OK and not is_test_profile():
		# Страховка (04.09): прежнее содержимое боевого профиля уходит в
		# profile.cfg.bak_auto ПЕРЕД каждой записью. А если на диске опыта
		# БОЛЬШЕ, чем у нас в памяти, — мы вот-вот затрём чужой (более
		# полный) прогресс: кладём несгораемую копию .bak_rescue и кричим
		# в лог. Само сохранение идёт как шло: угадывать за игрока нельзя.
		var abs := ProjectSettings.globalize_path(PROFILE_PATH)
		DirAccess.copy_absolute(abs, abs + ".bak_auto")
		var disk_xp := int(cf.get_value("profile", "xp", 0))
		if disk_xp > xp:
			var rescue := abs + ".bak_rescue"
			if not FileAccess.file_exists(rescue):
				DirAccess.copy_absolute(abs, rescue)
			push_warning("[profile] запись поверх БОЛЕЕ ПОЛНОГО профиля: "
					+ "на диске xp %d, у нас %d — копия в %s"
					% [disk_xp, xp, rescue])
	cf.set_value("profile", "xp", xp)
	cf.set_value("profile", "money", money)
	cf.set_value("profile", "ads_in_pair", _ads_in_pair)
	cf.set_value("profile", "ad_pair_done_at", _ad_pair_done_at)
	cf.set_value("profile", "daily_day", _daily_day)
	cf.set_value("profile", "daily_last", _daily_last)
	cf.set_value("profile", "player_name", player_name)
	cf.set_value("profile", "game_mode", game_mode)
	cf.set_value("profile", "owned_cars", owned_cars)
	cf.set_value("profile", "car_colors", car_colors)
	cf.set_value("profile", "car_upgrades", car_upgrades)
	cf.set_value("profile", "car_items", car_items)
	cf.set_value("profile", "car_tuning", car_tuning)
	cf.set_value("profile", "car_packs", car_packs)
	cf.set_value("profile", "weapon_upgrades", weapon_upgrades)
	cf.set_value("profile", "selected_car",
			CarModelLibrary.base_id(selected_car_id))
	cf.set_value("profile", "uid", uid)
	cf.set_value("profile", "stats", stats)
	cf.set_value("profile", "friends", friends)
	_save_rev += 1
	cf.set_value("profile", "rev", _save_rev)
	cf.save(PROFILE_PATH)
	_cloud_push(cf)
