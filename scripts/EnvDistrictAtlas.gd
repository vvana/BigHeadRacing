extends RefCounted
## СГЕНЕРИРОВАНО tools/gen_env.py — руками не править.
## Куски атласов 2D-окружения трассы «district»:
## имя -> [x, y, ширина, высота в px атласа, размер в метрах].
## У картонок размер — высота на экране, у плоских кусков — ширина.

const GROUND := "res://assets/env/district/ground.png"

const COURTYARDS := {
	"panel_slab": [4, 393, 363, 331, 12.0],
	"panel_tower": [4, 4, 256, 385, 18.0],
	"panel_small": [371, 393, 330, 311, 8.5],
	"garages": [624, 728, 401, 243, 5.5],
	"kiosk": [339, 728, 281, 246, 3.8],
	"boiler_house": [264, 4, 386, 367, 13.0],
	"bus_stop": [4, 728, 331, 258, 3.5],
	"playground": [705, 393, 434, 261, 5.0],
	"birches": [654, 4, 260, 332, 8.0],
}

## Лист -> [атлас, куски, плоский (лежит на земле), без освещения,
## сложением цвета (чёрное = прозрачно)].
const SHEETS := {
	"courtyards": ["res://assets/env/district/courtyards.png", COURTYARDS, false, false, false],
}
