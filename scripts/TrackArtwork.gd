extends RefCounted
## Цельные low-poly сцены для фиксированной ортографической камеры.
## Иллюстрация привязана к мировым координатам, поэтому следует заезд,
## приближение камеры и смену соотношения сторон без экранного скроллинга.
## Полотно, борта, трамплины и вся физика остаются у TrackBuilder.

const ART_DIR := "res://assets/env/tracks/"
const FRAME := Vector2(1672.0, 940.0)
const MARGIN := Vector2(61.0, 42.0)
const DEPTH := 350.0
const REGISTRATION = preload("res://assets/env/tracks/DistrictRegistration.gd")
const TILE_GRID := Vector2i(4, 2)
const TILE_PIXELS := Vector2(1672, 1880)
const TILE_GUTTER := 8.0
const ROADSIDE = preload("res://scripts/TrackRoadsideDetail.gd")
# Native detail tiles: 1104x1240 plus an eight-pixel sampling gutter.
const DETAIL_TILE_PIXELS := Vector2(1104, 1240)
const DETAIL_PREFIXES := {
	"district": "district-v3",
	"grass": "grass-detail-v1",
	"sand": "sand-detail-v1",
	"neon": "neon-detail-v1",
	"snow": "snow-detail-v1",
	"space": "space-detail-v1",
}


static func build(track: TrackBuilder, parent: Node3D) -> bool:
	var tiles: Array[Texture2D] = []
	for row in TILE_GRID.y:
		for column in TILE_GRID.x:
			var path := ART_DIR + "hires/%s_%d_%d.jpg" % [track.kind, column, row]
			if DETAIL_PREFIXES.has(track.kind):
				path = ART_DIR + "hires/%s_%d_%d.png" % [DETAIL_PREFIXES[track.kind], column, row]
			if not ResourceLoader.exists(path):
				return _build_reference(track, parent)
			var texture := load(path) as Texture2D
			if texture == null:
				return _build_reference(track, parent)
			tiles.append(texture)
	var basis := TrackDecor._iso_basis()
	var rect := projection_rect(track, basis)
	var roadside := ROADSIDE.prepare(track, basis, rect)
	var artwork := Node3D.new()
	artwork.name = "TrackArtwork"
	artwork.transform = Transform3D(basis,
			basis.x * rect.get_center().x + basis.y * rect.get_center().y - basis.z * DEPTH)
	parent.add_child(artwork)
	for row in TILE_GRID.y:
		for column in TILE_GRID.x:
			var mesh := MeshInstance3D.new()
			mesh.name = "Tile_%d_%d" % [column, row]
			mesh.mesh = _mesh(track.kind, rect, Vector2i(column, row))
			mesh.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
			mesh.material_override = _material(tiles[row * TILE_GRID.x + column], roadside)
			artwork.add_child(mesh)
	if track.kind == TrackBuilder.KIND_DISTRICT:
		_build_overhead(parent, null, rect, basis, tiles)
	_hide_ground(track)
	return true


static func _material(texture: Texture2D, roadside: Dictionary = {}) -> Material:
	if not roadside.is_empty():
		return ROADSIDE.material(texture, roadside)
	var material := StandardMaterial3D.new()
	material.albedo_texture = texture
	material.shading_mode = BaseMaterial3D.SHADING_MODE_UNSHADED
	material.disable_fog = true
	material.cull_mode = BaseMaterial3D.CULL_DISABLED
	material.texture_filter = BaseMaterial3D.TEXTURE_FILTER_LINEAR_WITH_MIPMAPS
	return material


static func _hide_ground(track: TrackBuilder) -> void:
	for child: Node in track.get_node("Ground").get_children():
		if child is GeometryInstance3D:
			child.hide()


static func _build_reference(track: TrackBuilder, parent: Node3D) -> bool:
	var path := ART_DIR + ("district-v2" if track.kind == TrackBuilder.KIND_DISTRICT else track.kind) + ".png"
	if not ResourceLoader.exists(path):
		return false
	var texture := load(path) as Texture2D
	if texture == null:
		return false
	var basis := TrackDecor._iso_basis()
	var rect := projection_rect(track, basis)
	var mesh := MeshInstance3D.new()
	mesh.name = "TrackArtwork"
	mesh.mesh = _mesh(track.kind, rect)
	mesh.transform = Transform3D(basis,
			basis.x * rect.get_center().x + basis.y * rect.get_center().y
			- basis.z * DEPTH)
	mesh.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
	var material := StandardMaterial3D.new()
	material.albedo_texture = texture
	material.shading_mode = BaseMaterial3D.SHADING_MODE_UNSHADED
	material.disable_fog = true
	material.cull_mode = BaseMaterial3D.CULL_DISABLED
	material.texture_filter = BaseMaterial3D.TEXTURE_FILTER_LINEAR_WITH_MIPMAPS
	mesh.material_override = material
	parent.add_child(mesh)
	if track.kind == TrackBuilder.KIND_DISTRICT:
		_build_overhead(parent, texture, rect, basis)
	# Скрываем только старый визуальный рельеф. Его коллизия остаётся:
	# земля за ограждением и падение в космосе работают как раньше.
	_hide_ground(track)
	return true


## Кадр, в котором были нарисованы сцены. Он зависит от контура трассы,
## но не от текущего окна или масштаба игровой камеры.
static func projection_rect(track: TrackBuilder, basis: Basis) -> Rect2:
	var low := Vector2(INF, INF)
	var high := Vector2(-INF, -INF)
	for point: Vector3 in track._curve.get_baked_points():
		var p := Vector2(point.dot(basis.x), point.dot(basis.y))
		low = low.min(p)
		high = high.max(p)
	var span := high - low + MARGIN
	var height := maxf(span.y, span.x * FRAME.y / FRAME.x)
	var size := Vector2(height * FRAME.x / FRAME.y, height)
	return Rect2((low + high - size) * 0.5, size)


static func _mesh(kind: String, rect: Rect2, tile := Vector2i(-1, -1)) -> ArrayMesh:
	var st := SurfaceTool.new()
	st.begin(Mesh.PRIMITIVE_TRIANGLES)
	var columns := TILE_GRID.x
	var rows := TILE_GRID.y
	var points: Array = []
	for y in rows + 1:
		for x in columns + 1:
			points.append([FRAME.x * x / columns, FRAME.y * y / rows])
	# У «Дворов» художник сгладил повороты. Обратная привязка возвращает
	# окружение к игровому контуру, не меняя геометрию и длину дороги.
	if kind == TrackBuilder.KIND_DISTRICT:
		columns = REGISTRATION.COLUMNS
		rows = REGISTRATION.ROWS
		points = REGISTRATION.POINTS
	var start := Vector2i.ZERO
	var end := Vector2i(columns, rows)
	if tile.x >= 0:
		var cells := Vector2i(columns / TILE_GRID.x, rows / TILE_GRID.y)
		start = tile * cells
		end = start + cells
	for y in range(start.y, end.y):
		for x in range(start.x, end.x):
			for offset: Vector2i in [Vector2i(0, 0), Vector2i(1, 0),
					Vector2i(1, 1), Vector2i(0, 0), Vector2i(1, 1), Vector2i(0, 1)]:
				var cell := Vector2i(x, y) + offset
				var point: Array = points[cell.y * (columns + 1) + cell.x]
				var position := Vector2(float(point[0]), float(point[1])) / FRAME
				var uv := Vector2(float(cell.x) / columns, float(cell.y) / rows)
				st.set_uv(_tile_uv(uv, tile, kind) if tile.x >= 0 else uv)
				st.set_normal(Vector3(0, 0, 1))
				st.add_vertex(Vector3((position.x - 0.5) * rect.size.x,
						(0.5 - position.y) * rect.size.y, 0.0))
	return st.commit()


static func _tile_uv(uv: Vector2, tile: Vector2i, kind: String) -> Vector2:
	var local := uv * Vector2(TILE_GRID) - Vector2(tile)
	var pixels := DETAIL_TILE_PIXELS if DETAIL_PREFIXES.has(kind) else TILE_PIXELS
	return (local * pixels + Vector2.ONE * TILE_GUTTER) / (pixels + Vector2.ONE * TILE_GUTTER * 2)


## Уменьшённые трубы и дым целиком находятся за бортом. Над полотном
## остаются только провода ЛЭП, которым нужна отдельная глубина.
static func _build_overhead(parent: Node3D, _texture: Texture2D,
		rect: Rect2, basis: Basis, _tiles: Array[Texture2D] = []) -> void:
	_build_wires(parent, rect, basis)


static func _register(point: Vector2) -> Vector2:
	var grid := point / FRAME * Vector2(REGISTRATION.COLUMNS, REGISTRATION.ROWS)
	var cell := Vector2i(grid.floor()).clamp(Vector2i.ZERO,
			Vector2i(REGISTRATION.COLUMNS - 1, REGISTRATION.ROWS - 1))
	var fraction := grid - Vector2(cell)
	var stride: int = REGISTRATION.COLUMNS + 1
	var top: int = cell.y * stride + cell.x
	var points: Array = REGISTRATION.POINTS
	var a := Vector2(points[top][0], points[top][1])
	var b := Vector2(points[top + 1][0], points[top + 1][1])
	var c := Vector2(points[top + stride][0], points[top + stride][1])
	var d := Vector2(points[top + stride + 1][0], points[top + stride + 1][1])
	return a.lerp(b, fraction.x).lerp(c.lerp(d, fraction.x), fraction.y)


static func _on_level(point: Vector2, height: float, rect: Rect2, basis: Basis) -> Vector3:
	var projected := rect.position + Vector2(point.x / FRAME.x,
			1.0 - point.y / FRAME.y) * rect.size
	var depth := (height - projected.y * basis.y.y) / basis.z.y
	return basis.x * projected.x + basis.y * projected.y + basis.z * depth


static func _build_wires(parent: Node3D, rect: Rect2, basis: Basis) -> void:
	var st := SurfaceTool.new()
	st.begin(Mesh.PRIMITIVE_TRIANGLES)
	# Точки подвеса на нарисованных опорах; два пролёта, по три провода.
	for span: Array in [[Vector2(777, 322), Vector2(1029, 182), 18.0],
			[Vector2(1029, 182), Vector2(1411, 282), 26.0]]:
		for cable in 3:
			var last := Vector3.ZERO
			for step in 33:
				var t := float(step) / 32.0
				var pixel: Vector2 = span[0].lerp(span[1], t)
				pixel.y += 4.0 * t * (1.0 - t) * float(span[2]) + cable * 4.0
				var point := _on_level(_register(pixel), 14.0, rect, basis)
				if step > 0:
					var half := basis.y * 0.045
					for vertex: Vector3 in [last - half, point - half, point + half,
							last - half, point + half, last + half]:
						st.set_normal(Vector3.UP)
						st.add_vertex(vertex)
				last = point
	var wires := MeshInstance3D.new()
	wires.name = "PowerLinesOverRoad"
	wires.mesh = st.commit()
	wires.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
	var material := StandardMaterial3D.new()
	material.albedo_color = Color(0.11, 0.10, 0.08)
	material.shading_mode = BaseMaterial3D.SHADING_MODE_UNSHADED
	material.cull_mode = BaseMaterial3D.CULL_DISABLED
	wires.material_override = material
	parent.add_child(wires)
