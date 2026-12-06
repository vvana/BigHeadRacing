extends Node
## Звук нажатия кнопок (autoload «UiSound», 06.12.2026). Сам находит ВСЕ
## кнопки интерфейса: ловит каждый появившийся в дереве BaseButton
## (SceneTree.node_added) и вешает на его pressed щелчок + лёгкую вибрацию
## (Haptics.tick). Кнопки езды на телефоне (TouchControls) — не Button,
## их это не касается. Отключить щелчок у отдельной кнопки:
## btn.set_meta("no_click", true).
##
## Звук синтезируется кодом (AudioStreamWAV, ~50 мс): короткий
## «тук» с падением тона и щелчком шума в начале — файла и лицензии нет.
## Выключается в НАСТРОЙКАХ (GameState.sfx_on).

const VOLUME_DB := -6.0
const RATE := 44100

var _player: AudioStreamPlayer
var _silent := false


func _ready() -> void:
	process_mode = Node.PROCESS_MODE_ALWAYS
	_silent = DisplayServer.get_name() == "headless"
	get_tree().node_added.connect(_on_node_added)
	if _silent:
		return
	_player = AudioStreamPlayer.new()
	_player.name = "ClickPlayer"
	_player.stream = _make_click()
	_player.volume_db = VOLUME_DB
	_player.max_polyphony = 4
	add_child(_player)


func _on_node_added(node: Node) -> void:
	if node is BaseButton:
		var b := node as BaseButton
		if not b.pressed.is_connected(_on_pressed):
			b.pressed.connect(_on_pressed.bind(b))


func _on_pressed(b: BaseButton) -> void:
	if not is_instance_valid(b) or b.has_meta("no_click"):
		return
	click()


## Щелчок + лёгкая вибрация (каждое — по своей настройке).
func click() -> void:
	if not _silent and _player != null and GameState.sfx_on:
		_player.pitch_scale = randf_range(0.96, 1.04)
		_player.play()
	var h := get_node_or_null("/root/Haptics")
	if h != null:
		h.tick()


## «Тук»: синус 1500 → 700 Гц с быстрым затуханием, в первые 3 мс —
## шумовой щелчок (атака), 16 бит моно.
static func _make_click() -> AudioStreamWAV:
	var n := int(RATE * 0.055)
	var data := PackedByteArray()
	data.resize(n * 2)
	var phase := 0.0
	var rng := RandomNumberGenerator.new()
	rng.seed = 7
	for i in n:
		var t := float(i) / RATE
		var freq := 700.0 + 800.0 * exp(-t * 90.0)
		phase += TAU * freq / RATE
		var env := exp(-t * 70.0) * minf(1.0, t * RATE / 40.0)
		var v := sin(phase) * env * 0.8
		if t < 0.003:
			v += rng.randf_range(-1.0, 1.0) * (1.0 - t / 0.003) * 0.35
		var s := clampi(int(v * 32767.0), -32768, 32767)
		data.encode_s16(i * 2, s)
	var wav := AudioStreamWAV.new()
	wav.format = AudioStreamWAV.FORMAT_16_BITS
	wav.mix_rate = RATE
	wav.stereo = false
	wav.data = data
	return wav
