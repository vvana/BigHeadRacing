extends RefCounted
## Мелкая фактура только у обочин. Общая иллюстрация и её геометрия сохраняются.
## Один небольшой повторяемый материал на трассу; маска строится по её контуру.

const DIRECTORY := "res://assets/env/tracks/roadside/"
const DETAIL_SHADER = preload("res://assets/env/tracks/roadside/detail.gdshader")
const MASK_SIZE := Vector2i(256, 144)
const BORDER_OFFSET := 3.0
const FADE_INNER := 2.0
const FADE_OUTER := 8.0
const SAMPLE_STEP := 4.0
const TILE_METERS := 8.0

static var enabled := true
static var _mask_cache: Dictionary = {}


static func prepare(track: TrackBuilder, basis: Basis, rect: Rect2) -> Dictionary:
	if not enabled:
		return {}
	var path := DIRECTORY + track.kind + ".png"
	if not ResourceLoader.exists(path):
		return {}
	var detail := load(path) as Texture2D
	if detail == null:
		return {}
	# Профиль и высоты тоже входят в ключ: одинаковых габаритов недостаточно.
	var key := hash([track.kind, track._curve.get_baked_points(), rect, basis])
	# Не более одной маски на вид: изменённый контур заменяет старую запись.
	if not _mask_cache.has(track.kind) or _mask_cache[track.kind].key != key:
		_mask_cache[track.kind] = {"key": key,
				"texture": ImageTexture.create_from_image(build_mask(track, basis, rect))}
	return {"mask": _mask_cache[track.kind].texture, "detail": detail, "size": rect.size,
			"kind": TrackBuilder.KINDS.find(track.kind)}


static func material(base: Texture2D, data: Dictionary) -> ShaderMaterial:
	var result := ShaderMaterial.new()
	result.shader = DETAIL_SHADER
	result.set_shader_parameter("albedo_texture", base)
	result.set_shader_parameter("roadside_mask", data.mask)
	result.set_shader_parameter("detail_texture", data.detail)
	result.set_shader_parameter("map_size", data.size)
	result.set_shader_parameter("detail_tile_meters", TILE_METERS)
	result.set_shader_parameter("theme", data.kind)
	return result


static func build_mask(track: TrackBuilder, basis: Basis, rect: Rect2) -> Image:
	var image := Image.create(MASK_SIZE.x, MASK_SIZE.y, false, Image.FORMAT_R8)
	var length := track._curve.get_baked_length()
	var samples := maxi(1, ceili(length / SAMPLE_STEP))
	for i in samples:
		var off := length * float(i) / samples
		var center := track._curve.sample_baked(off)
		var ahead := track._curve.sample_baked(fposmod(off + 0.5, length))
		var tangent := ahead - center
		tangent.y = 0.0
		var right := tangent.normalized().cross(Vector3.UP)
		var lateral := track.half_width_at_offset(off) + BORDER_OFFSET
		for side: float in [-1.0, 1.0]:
			var point := center + right * lateral * side
			var projected := Vector2(point.dot(basis.x), point.dot(basis.y))
			_stamp(image, projected, rect)
	return image


static func _stamp(image: Image, point: Vector2, rect: Rect2) -> void:
	var uv := (point - rect.position) / rect.size
	uv.y = 1.0 - uv.y
	var center := uv * Vector2(MASK_SIZE)
	var pixels_per_meter := Vector2(MASK_SIZE) / rect.size
	var radius := pixels_per_meter * FADE_OUTER
	var low := Vector2i((center - radius).floor()).max(Vector2i.ZERO)
	var high := Vector2i((center + radius).ceil()).min(MASK_SIZE - Vector2i.ONE)
	for y in range(low.y, high.y + 1):
		for x in range(low.x, high.x + 1):
			var distance := ((Vector2(x + 0.5, y + 0.5) - center) / pixels_per_meter).length()
			var weight := 1.0 - smoothstep(FADE_INNER, FADE_OUTER, distance)
			if weight > image.get_pixel(x, y).r:
				image.set_pixel(x, y, Color(weight, 0, 0))
