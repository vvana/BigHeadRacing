shader_type spatial;
render_mode unshaded, cull_disabled, fog_disabled;

uniform sampler2D albedo_texture : source_color, filter_linear_mipmap, repeat_disable;
uniform sampler2D roadside_mask : filter_linear, repeat_disable;
uniform sampler2D detail_texture : filter_linear_mipmap, repeat_enable;
uniform vec2 map_size;
uniform float detail_tile_meters = 8.0;
uniform int theme = 0;
uniform float detail_amount : hint_range(0.0, 1.0) = 0.45;
uniform float edge_amount : hint_range(0.0, 1.0) = 0.35;

varying vec2 map_uv;
varying vec2 detail_uv;

void vertex() {
	// Общие координаты всех восьми частей, включая деформированную сетку district.
	map_uv = vec2(VERTEX.x / map_size.x + 0.5, 0.5 - VERTEX.y / map_size.y);
	detail_uv = VERTEX.xy / detail_tile_meters;
}

void fragment() {
	vec3 base = texture(albedo_texture, UV).rgb;
	float band = texture(roadside_mask, map_uv).r;
	vec3 color = base;
	if (band > 0.003) {
		// Локальная реконструкция краёв без светлых ореолов. Поля исходных
		// текстур позволяют брать соседей и на стыках частей иллюстрации.
		vec2 texel = 1.0 / vec2(textureSize(albedo_texture, 0));
		vec3 north = texture(albedo_texture, UV + vec2(0.0, texel.y)).rgb;
		vec3 south = texture(albedo_texture, UV - vec2(0.0, texel.y)).rgb;
		vec3 east = texture(albedo_texture, UV + vec2(texel.x, 0.0)).rgb;
		vec3 west = texture(albedo_texture, UV - vec2(texel.x, 0.0)).rgb;
		vec3 lo = min(base, min(min(north, south), min(east, west)));
		vec3 hi = max(base, max(max(north, south), max(east, west)));
		vec3 sharp = clamp(base + (base - (north + south + east + west) * 0.25) * edge_amount, lo, hi);

		// Вычитаем крупный рисунок микротекстуры: сохраняются цвет и освещение
		// карты, добавляются только мелкие детали. LOD следует за масштабом
		// камеры, чтобы в движении не возникала рябь.
		vec2 dimensions = vec2(textureSize(detail_texture, 0));
		vec2 dx = dFdx(detail_uv) * dimensions;
		vec2 dy = dFdy(detail_uv) * dimensions;
		float lod = max(0.0, 0.5 * log2(max(dot(dx, dx), dot(dy, dy))));
		vec3 fine = texture(detail_texture, detail_uv).rgb;
		vec3 coarse = textureLod(detail_texture, detail_uv, lod + 3.0).rgb;
		float grain = clamp(dot(fine - coarse, vec3(0.299, 0.587, 0.114)) * 3.0, -0.35, 0.35);
		float surface = 1.0;
		if (theme == 0) { // grass: трава, а не красные борта и крыши.
			surface = smoothstep(0.015, 0.10, base.g - base.b) * smoothstep(-0.06, 0.025, base.g - base.r);
		} else if (theme == 1) { // sand
			surface = smoothstep(0.025, 0.16, base.r - base.b);
		} else if (theme == 3) { // space: камни, пустота остаётся чёрной.
			surface = smoothstep(0.025, 0.09, max(base.r, max(base.g, base.b)));
		} else if (theme == 4) { // snow: снег, без фактуры на коричневых стволах.
			surface = smoothstep(0.12, 0.35, base.b) * smoothstep(-0.025, 0.04, base.b - base.r);
		}
		vec3 detailed = max(sharp * (1.0 + grain * detail_amount * surface), vec3(0.0));
		color = mix(base, detailed, band);
	}
	ALBEDO = color;
}
