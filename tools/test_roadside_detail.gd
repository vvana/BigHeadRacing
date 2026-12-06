extends Node3D
## A/B одинакового кадра и проверка локальности эффекта на всех трассах.
## godot --path . --resolution 1920x1080 res://tools/TestRoadsideDetail.tscn
## -- [папка снимков] [kind] [--mobile]

const ROADSIDE = preload("res://scripts/TrackRoadsideDetail.gd")
var _out := "res://tools/shots_dbg/roadside-detail"
var _failed := false
var _last_gpu_ms := 0.0


func _ready() -> void:
	var args := OS.get_cmdline_user_args()
	if not args.is_empty():
		_out = args[0]
	DirAccess.make_dir_recursive_absolute(_out)
	RenderingServer.viewport_set_measure_render_time(get_viewport().get_viewport_rid(), true)
	var kinds := TrackBuilder.KINDS.duplicate()
	if args.size() > 1 and TrackBuilder.KINDS.has(args[1]):
		kinds = [args[1]]
	await get_tree().process_frame
	for kind: String in kinds:
		await _check_track(kind, args.has("--mobile"))
	ROADSIDE._mask_cache.clear()
	print("ROADSIDE DETAIL: ", "FAIL" if _failed else "PASS")
	get_tree().quit(1 if _failed else 0)


func _check(condition: bool, message: String) -> void:
	if not condition:
		_failed = true
		push_error(message)


func _check_track(kind: String, mobile: bool) -> void:
	GameState.track_kind = kind
	var main := (load("res://scenes/Main.tscn") as PackedScene).instantiate()
	add_child(main)
	await get_tree().process_frame
	main.process_mode = Node.PROCESS_MODE_DISABLED
	# HUD-анимации и отсчёт не должны менять пиксели между парой кадров.
	main._hud_canvas.hide()
	var track: TrackBuilder = main._track
	var art := track.get_node("Decor/TrackArtwork")
	_check(art.get_child_count() == 8, kind + ": eight background tiles remain")
	var pairs: Array = []
	for child: MeshInstance3D in art.get_children():
		var shader := child.material_override as ShaderMaterial
		_check(shader != null, kind + ": detail shader missing")
		if shader == null:
			continue
		var base: Texture2D = shader.get_shader_parameter("albedo_texture")
		_check(base.get_size() == Vector2(1120, 1256), kind + ": base resolution changed")
		var detail: Texture2D = shader.get_shader_parameter("detail_texture")
		_check(detail.get_size() == Vector2(1024, 1024), kind + ": detail must fit memory budget")
		var plain := StandardMaterial3D.new()
		plain.albedo_texture = base
		plain.shading_mode = BaseMaterial3D.SHADING_MODE_UNSHADED
		plain.disable_fog = true
		plain.cull_mode = BaseMaterial3D.CULL_DISABLED
		plain.texture_filter = BaseMaterial3D.TEXTURE_FILTER_LINEAR_WITH_MIPMAPS
		pairs.append([child, shader, plain])
	if pairs.is_empty():
		main.queue_free()
		await get_tree().process_frame
		return
	var mask: Texture2D = pairs[0][1].get_shader_parameter("roadside_mask")
	var detail_texture: Texture2D = pairs[0][1].get_shader_parameter("detail_texture")
	for pair: Array in pairs:
		_check(pair[1].get_shader_parameter("roadside_mask") == mask, kind + ": mask duplicated per tile")
		_check(pair[1].get_shader_parameter("detail_texture") == detail_texture, kind + ": texture duplicated per tile")
	var image := mask.get_image()
	image.save_png(_out + "/" + kind + "_mask.png")
	var touched := 0
	var maximum := 0.0
	for y in image.get_height():
		for x in image.get_width():
			var weight := image.get_pixel(x, y).r
			maximum = maxf(maximum, weight)
			if weight > 0.01:
				touched += 1
	var coverage := float(touched) / (image.get_width() * image.get_height())
	_check(coverage > 0.1 and coverage < 0.7, kind + ": roadside coverage out of range")
	_check(maximum > 0.95, kind + ": empty roadside mask")
	var basis := TrackDecor._iso_basis()
	var rect := preload("res://scripts/TrackArtwork.gd").projection_rect(track, basis)
	var cached := ROADSIDE.prepare(track, basis, rect)
	_check(cached.mask == mask, kind + ": repeated build must reuse the mask")
	ROADSIDE.enabled = false
	_check(ROADSIDE.prepare(track, basis, rect).is_empty(), kind + ": disable must retain the original material")
	ROADSIDE.enabled = true
	var camera := Camera3D.new()
	add_child(camera)
	camera.projection = Camera3D.PROJECTION_ORTHOGONAL
	camera.size = 28.8 if mobile else 32.0
	camera.make_current()
	# Статические модели из той же библиотеки: масштаб и материалы как у машин.
	var cars := Node3D.new()
	add_child(cars)
	var length := track._curve.get_baked_length()
	for fraction: float in [0.0, 0.43]:
		for child: Node in cars.get_children():
			child.free()
		var off := length * fraction + 6.0
		var center := track._curve.sample_baked(off)
		var tangent := (track._curve.sample_baked(off + 2.0) - center).normalized()
		var right := tangent.cross(Vector3.UP).normalized()
		var ids := ["vz01_red", "ac1-red2"]
		for i in ids.size():
			var car := CarModelLibrary.build(ids[i], 3.2, 0.05)
			cars.add_child(car)
			car.global_position = center + right * (i * 5.0 - 2.5)
			car.look_at(car.global_position + tangent)
		camera.global_position = center + basis.z * 60.0
		camera.look_at(center)
		var file := kind + ("_mobile" if mobile else "") + "_%02d" % roundi(fraction * 100)
		for pair: Array in pairs:
			pair[0].material_override = pair[2]
		await _shot(file + "_before.png")
		var gpu_before := _last_gpu_ms
		var calls_before := RenderingServer.get_rendering_info(RenderingServer.RENDERING_INFO_TOTAL_DRAW_CALLS_IN_FRAME)
		for pair: Array in pairs:
			pair[0].material_override = pair[1]
		await _shot(file + "_after.png")
		print("ROADSIDE GPU %s %.2f: before=%.3fms after=%.3fms draws=%d/%d" % [
				kind, fraction, gpu_before, _last_gpu_ms, calls_before,
				RenderingServer.get_rendering_info(RenderingServer.RENDERING_INFO_TOTAL_DRAW_CALLS_IN_FRAME)])
		var calls_after := RenderingServer.get_rendering_info(RenderingServer.RENDERING_INFO_TOTAL_DRAW_CALLS_IN_FRAME)
		_check(calls_after <= calls_before, kind + ": detail added draw calls")
	print("ROADSIDE ", kind, ": band %.1f%%, 1024px detail, 8 original tiles, cache reused" % (coverage * 100.0))
	camera.queue_free()
	cars.queue_free()
	main.queue_free()
	await get_tree().process_frame
	await get_tree().process_frame


func _shot(file: String) -> void:
	for i in 30:
		await RenderingServer.frame_post_draw
	var timings: Array[float] = []
	for i in 30:
		await RenderingServer.frame_post_draw
		timings.append(RenderingServer.viewport_get_measured_render_time_gpu(get_viewport().get_viewport_rid()))
	timings.sort()
	_last_gpu_ms = timings[timings.size() / 2]
	get_viewport().get_texture().get_image().save_png(_out + "/" + file)
