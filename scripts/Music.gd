extends Node
## Фоновая музыка (autoload «Music»). В гараже играет свой трек, в заезде
## и в футболе — случайный из гоночных; трек меняется короткой склейкой
## (затухание FADE секунд), autoload переживает смену сцены и не начинает
## музыку заново на каждом экране.
##
## Файлы — assets/audio (mp3, лицензия Pixabay: menu — «The Mountain,
## action rock»; гоночные — два heavy metal от strawberry_candy,
## «Metal Dark Matter» от alexgrohl и «Adrenaline Dose» от ivan_luzan).
## race_main_riff — сгенерирован игроком в Suno (промт 7 в МУЗЫКА-ПРОМТЫ.md),
## громкость подтянута до уровня остальных (~−8 LUFS), хвост с паузами срезан.
##
## На выделенном сервере и в headless-стендах молчим: звукового устройства
## там нет, а mp3 всё равно пришлось бы декодировать каждый кадр.

const MENU := "res://assets/audio/menu.mp3"
const RACE: Array[String] = [
	"res://assets/audio/race_adrenaline.mp3",
	"res://assets/audio/race_force.mp3",
	"res://assets/audio/race_dark_matter.mp3",
	"res://assets/audio/race_dose.mp3",
	"res://assets/audio/race_main_riff.mp3",
]
## Музыка — фон: поверх неё ещё поедут анонсы и взрывы.
const VOLUME_DB := -11.0
const QUIET_DB := -40.0     # «тишина» на время склейки
const FADE := 0.35          # затухание/нарастание, с

var _player: AudioStreamPlayer
var _silent := false
var _current := ""                 # путь того, что играет сейчас
var _queue: Array[String] = []     # перемешанная очередь гоночных треков
var _tween: Tween
## Что должно играть по экрану: "menu", "race" или "" (stop). Нужно, чтобы
## включение музыки в настройках (set_enabled) вернуло правильный трек.
var _want := ""
## Музыка включена в НАСТРОЙКАХ (GameState.music_on, 06.12).
var _enabled := true
## Web-сборка (Яндекс Игры, требование 1.3 «при потере фокуса звук
## останавливается»): шина Master глушится, пока вкладка скрыта или окно
## без фокуса. ad_muted ставит CarSelect на время ролика — он глушит ту же
## шину, и возврат фокуса посреди ролика звук включать не должен.
var ad_muted := false
var _focus_muted := false
var _vis_t := 0.0


func _ready() -> void:
	# Пауза в гонке музыку не глушит (и сама пауза ставится через
	# get_tree().paused — обычный узел бы замолчал).
	process_mode = Node.PROCESS_MODE_ALWAYS
	_silent = DisplayServer.get_name() == "headless"
	if _silent:
		return
	_player = AudioStreamPlayer.new()
	_player.name = "MusicPlayer"
	_player.volume_db = VOLUME_DB
	_player.finished.connect(_on_finished)
	add_child(_player)
	_enabled = GameState.music_on


## Включить/выключить музыку (настройки). Выключение — сразу тишина,
## включение — трек того экрана, где игрок сейчас.
func set_enabled(on: bool) -> void:
	if on == _enabled:
		return
	_enabled = on
	if _silent:
		return
	if not on:
		if _tween != null and _tween.is_valid():
			_tween.kill()
		_player.stop()
		_current = ""
	elif _want == "menu":
		play_menu()
	elif _want == "race":
		next_race()


## Трек гаража (тот, что помечен «menu»). Зациклен — меню долгое.
func play_menu() -> void:
	_want = "menu"
	_play(MENU, true)


## Трек заезда. Если гоночный уже играет — НЕ трогаем: Main перезагружает
## сцену (смена трассы по сети, рестарт заезда, переход из лобби), и
## музыка не должна начинаться заново на каждой загрузке.
func play_race() -> void:
	_want = "race"
	if _silent or not _enabled:
		return
	if _player.playing and RACE.has(_current):
		return
	next_race()


## Поставить СЛЕДУЮЩИЙ гоночный трек: случайный из RACE. Очередь
## перемешана, поэтому подряд один и тот же не попадётся.
func next_race() -> void:
	if _silent:
		return
	if _queue.is_empty():
		_refill()
	_play(_queue.pop_front(), false)


func stop() -> void:
	_want = ""
	if _player:
		_player.stop()
	_current = ""


## Перемешать очередь заново, не повторив тот трек, что только что играл.
func _refill() -> void:
	_queue = RACE.duplicate()
	_queue.shuffle()
	if _queue.size() > 1 and _queue[0] == _current:
		_queue.push_back(_queue.pop_front())


func _play(path: String, loop: bool) -> void:
	if _silent or path.is_empty() or not _enabled:
		return
	if path == _current and _player.playing:
		return    # уже играет — не начинать с начала (возврат в гараж)
	var stream: AudioStream = ResourceLoader.load(path) as AudioStream
	if stream == null:
		push_warning("Музыка не найдена: %s" % path)
		return
	# Зацикливание — свойство самого потока, не проигрывателя.
	if stream is AudioStreamMP3:
		(stream as AudioStreamMP3).loop = loop
	_current = path
	if _tween != null and _tween.is_valid():
		_tween.kill()
	_tween = create_tween()
	if _player.playing:
		_tween.tween_property(_player, "volume_db", QUIET_DB, FADE)
		_tween.tween_callback(_swap.bind(stream))
	else:
		_swap(stream)
		_player.volume_db = QUIET_DB
	_tween.tween_property(_player, "volume_db", VOLUME_DB, FADE)


func _swap(stream: AudioStream) -> void:
	_player.stream = stream
	_player.play()


## Гоночный трек не зациклен — доиграл, ставим следующий из очереди.
func _on_finished() -> void:
	if _enabled and _current != MENU:
		next_race()


# ---- Яндекс Игры: звук при потере фокуса (17.09) ----

func is_focus_muted() -> bool:
	return _focus_muted


## FOCUS_OUT/IN приходят по blur/focus окна; смену вкладки Chrome иногда
## отдаёт только через document.hidden — его добирает опрос в _process.
func _notification(what: int) -> void:
	if not OS.has_feature("web"):
		return
	if what == NOTIFICATION_APPLICATION_FOCUS_OUT:
		_set_focus_muted(true)
	elif what == NOTIFICATION_APPLICATION_FOCUS_IN:
		_set_focus_muted(false)


func _process(delta: float) -> void:
	if not OS.has_feature("web"):
		set_process(false)
		return
	_vis_t += delta
	if _vis_t < 0.5:
		return
	_vis_t = 0.0
	var away: Variant = JavaScriptBridge.eval(
			"document.hidden || !document.hasFocus()", true)
	if away != null:
		_set_focus_muted(bool(away))


func _set_focus_muted(muted: bool) -> void:
	if muted == _focus_muted:
		return
	_focus_muted = muted
	var bus := AudioServer.get_bus_index("Master")
	if muted:
		AudioServer.set_bus_mute(bus, true)
	elif not ad_muted:
		AudioServer.set_bus_mute(bus, false)
