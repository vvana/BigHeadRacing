extends Node
## Вибрация телефона (autoload «Haptics», 06.12.2026). События своей машины
## (Car._haptic), отсчёт и финиш (Main), гол (Soccer), нажатия кнопок
## (UiSound). Выключается в НАСТРОЙКАХ (GameState.vibration_on).
##
## Работает только на Android/iOS (Input.vibrate_handheld; на Android нужно
## разрешение VIBRATE — permissions/vibrate в обоих Android-пресетах).
## Сила amp 0..1 действует на Android 8+; телефон без регулировки силы
## просто вибрирует нужное время.
##
## Чтобы при тёрке о стену или серии толчков телефон не «жужжал» без
## остановки, новая вибрация НЕ перебивает идущую, если она не сильнее
## (см. buzz).

## Пауза после вибрации, в которую слабые не принимаются, мс.
const GAP_MS := 40

var _available := false
var _busy_until := 0     # Time.get_ticks_msec(), когда кончится текущая
var _busy_amp := 0.0


func _ready() -> void:
	_available = DisplayServer.get_name() != "headless" \
			and (OS.has_feature("android") or OS.has_feature("ios")
			# Стенд снимка настроек: показать переключатель и на ПК.
			or OS.get_cmdline_user_args().has("--haptics"))


## Есть ли вибрация на этом устройстве (настройки прячут переключатель).
func available() -> bool:
	return _available


## Вибрировать ms миллисекунд с силой amp (0..1).
func buzz(ms: int, amp: float) -> void:
	if not _available or not GameState.vibration_on:
		return
	var now := Time.get_ticks_msec()
	if now < _busy_until and amp <= _busy_amp + 0.05:
		return
	ms = clampi(ms, 10, 600)
	amp = clampf(amp, 0.05, 1.0)
	_busy_until = now + ms + GAP_MS
	_busy_amp = amp
	Input.vibrate_handheld(ms, amp)


## Короткий «щелчок» — нажатие кнопки.
func tick() -> void:
	buzz(15, 0.3)
