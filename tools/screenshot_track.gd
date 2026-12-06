extends Node3D
## Служебный снимок трассы: грузит Main, снимает несколько ракурсов в PNG.
## Запуск: godot --path . res://tools/ScreenshotTrack.tscn -- <папка> [вид]
## (вид — из TrackBuilder.KINDS: grass/sand/neon/space; без него — классика).

var _main: Node3D
var _cam: Camera3D
var _frame := 0
var _out := "user://shots"


func _ready() -> void:
	var args := OS.get_cmdline_user_args()
	if args.size() > 0:
		_out = args[0]
	if args.size() > 1 and TrackBuilder.KINDS.has(args[1]):
		GameState.track_kind = args[1]
	DirAccess.make_dir_recursive_absolute(_out)
	_main = (load("res://scenes/Main.tscn") as PackedScene).instantiate()
	add_child(_main)
	_cam = Camera3D.new()
	add_child(_cam)


func _shot(pos: Vector3, look: Vector3, file: String, ortho := 0.0) -> void:
	if ortho > 0.0:
		_cam.projection = Camera3D.PROJECTION_ORTHOGONAL
		_cam.size = ortho
	else:
		_cam.projection = Camera3D.PROJECTION_PERSPECTIVE
	_cam.global_position = pos
	_cam.look_at(look)
	_cam.make_current()
	await RenderingServer.frame_post_draw
	await RenderingServer.frame_post_draw
	var img := get_viewport().get_texture().get_image()
	img.save_png(_out + "/" + file)
	print("SHOT ", file)


func _physics_process(_d: float) -> void:
	_frame += 1
	if _frame == 40:
		_run()


func _run() -> void:
	var track: TrackBuilder = _main._track
	if OS.get_cmdline_user_args().has("--detail"):
		await _run_detail(track)
		return
	var start := track._curve.sample_baked(0.0)
	# Общий вид сверху.
	await _shot(Vector3(0, 190, 130), Vector3.ZERO, "overview.png")
	# Стартовая зона: арка, огни, башня.
	var fwd := (track._curve.sample_baked(3.0) - start).normalized()
	await _shot(start + fwd * 30.0 + Vector3(0, 14, 0), start + Vector3(0, 4, 0),
			"start_gate.png")
	await _shot(start - fwd * 25.0 + Vector3(0, 12, 0), start + Vector3(0, 4, 0),
			"start_back.png")
	# Середина трассы: трибуна на t=0.55 и обочины.
	var mid := track._curve.sample_baked(track._curve.get_baked_length() * 0.55)
	await _shot(mid + Vector3(0, 30, 40), mid, "mid_track.png")
	# Мультяшная трибуна на t=0.75 — камера снаружи, смотрит на трассу.
	var t75 := track._curve.sample_baked(track._curve.get_baked_length() * 0.75)
	var out75 := Vector3(t75.x, 0, t75.z).normalized()
	await _shot(t75 + out75 * 42.0 + Vector3(0, 22, 0), t75, "tribune75.png")
	# ШПИЛЬКА и узкое место: самая крутая дуга конфигурации (см.
	# TrackBuilder.SEGMENTS) — тут полотно сужается до 6 м полуширины.
	var length := track._curve.get_baked_length()
	var hairpin := track._curve.sample_baked(length * 0.345)
	await _shot(hairpin + Vector3(0, 46, 46), hairpin, "hairpin.png")
	# Переход «широкая прямая → узкий крутой поворот» (сужение видно).
	var narrow := track._curve.sample_baked(length * 0.70)
	await _shot(narrow + Vector3(0, 40, 40), narrow, "narrowing.png")
	# ГОРКА (единственный перепад высот, см. TrackBuilder.HEIGHT_KEYS):
	# сбоку — виден силуэт подъёма и спуска; с подножия — как её видит
	# гонщик. Доли берём из профиля, а не «на глаз».
	var foot := track._curve.sample_baked(length * 0.122)
	var top := track._curve.sample_baked(length * 0.184)
	var side := (top - foot)
	side.y = 0.0
	side = side.normalized().cross(Vector3.UP) * 48.0
	await _shot(top + side + Vector3(0, 7, 0), top, "hill_side.png")
	# Вид «как у гонщика» — камеру ставим ПО КРИВОЙ на 26 м до подножия.
	# Прямая экстраполяция по касательной тут не годится: подъём начинается
	# на выходе из дуги, и камера уезжала ЗА ограждение (в кадре был только
	# красный борт).
	var behind := track._curve.sample_baked(
			fposmod(length * 0.122 - 26.0, length))
	await _shot(behind + Vector3(0, 3.2, 0), top + Vector3(0, 1.0, 0),
			"hill_drive.png")
	# Игровой ракурс — как видит игрок (изометрия).
	var cam := IsoCamera.new()
	var p := start + fwd * 6.0
	await _shot(p + TrackDecor._iso_basis().z * 60.0, p, "gameplay.png", 32.0)
	if GameState.track_kind == TrackBuilder.KIND_DISTRICT:
		var artwork := track.get_node("Decor/TrackArtwork")
		print("DISTRICT DETAIL TILES: ", artwork.get_child_count())
		for fraction: float in [0.12, 0.43, 0.65, 0.9]:
			var center := track._curve.sample_baked(length * fraction)
			await _shot(center + TrackDecor._iso_basis().z * 60.0, center,
					"district_%02d.png" % roundi(fraction * 100), 32.0)
	# Космос: дождаться комету (прилетают с 1.5 с) и снять её крупно.
	if GameState.track_kind == TrackBuilder.KIND_SPACE:
		var decor: Node3D = track.get_node("Decor")
		var comet: Node3D = null
		for _i in 600:
			var found := decor.find_children("Comet*", "", false, false)
			if not found.is_empty():
				comet = found[0]
				break
			await get_tree().process_frame
		if comet:
			# Комета теперь ДАЛЁКИЙ росчерк: снимаем С ТРАССЫ в её сторону —
			# как видит игрок. Целимся чуть мимо: по центру экрана висит
			# отсчёт 3-2-1 и закрывал бы её.
			await _shot(start + Vector3(0, 8, 0),
					comet.global_position + Vector3(0, 25, 0), "comet.png")
			# И крупно — проверить форму «белой полосы» (голова + росчерк).
			var cpos := comet.global_position
			var side_c := (cpos - start).normalized() \
					.cross(Vector3.UP) * 55.0
			await _shot(cpos + side_c + Vector3(0, 6, 0), cpos,
					"comet_close.png")
	get_tree().quit(0)


## Same in-game camera on every theme; freezes gameplay while checking artwork.
func _run_detail(track: TrackBuilder) -> void:
	_main.process_mode = Node.PROCESS_MODE_DISABLED
	var artwork := track.get_node("Decor/TrackArtwork")
	if artwork.get_child_count() != 8:
		push_error("Detail tiles missing: " + track.kind)
		get_tree().quit(1)
		return
	for child: Node in artwork.get_children():
		var material: Material = child.material_override
		var texture: Texture2D = material.get_shader_parameter("albedo_texture") \
				if material is ShaderMaterial else material.albedo_texture
		if texture.get_size() != Vector2(1120, 1256):
			push_error("Wrong detail texture size: " + texture.resource_path)
			get_tree().quit(1)
			return
	print("DETAIL VERIFIED: ", track.kind, " 8 tiles, 1120x1256, native core 4416x2480")
	var length := track._curve.get_baked_length()
	for fraction: float in [0.0, 0.12, 0.43, 0.65, 0.9]:
		var center := track._curve.sample_baked(length * fraction + 6.0)
		await _shot(center + TrackDecor._iso_basis().z * 60.0, center,
				"detail_%02d.png" % roundi(fraction * 100), 32.0)
	_main.queue_free()
	await get_tree().process_frame
	await get_tree().process_frame
	get_tree().quit(0)
