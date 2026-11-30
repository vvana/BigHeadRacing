extends Node3D
## После трамплина до конца прямой нет ускорителей; перед ним они остаются.

var failed := false

func _ready() -> void:
	call_deferred("_run")

func _run() -> void:
	Social.go_offline()
	Net.offline_reason = ""
	for kind: String in TrackBuilder.KINDS:
		GameState.track_kind = kind
		var main: Node3D = load("res://scenes/Main.tscn").instantiate()
		add_child(main)
		main.process_mode = Node.PROCESS_MODE_DISABLED
		var track: TrackBuilder = main._track
		var length := track._curve.get_baked_length()
		var checked := 0
		for ramp: float in track._ramp_ratios():
			for straight: Vector2 in track._straights:
				if ramp <= straight.x or ramp >= straight.y:
					continue
				var before := false
				for pad: float in track.boost_pad_offsets:
					if pad > ramp * length and pad < straight.y * length:
						push_error("BOOST AFTER RAMP: %s %.2f" % [kind, pad])
						failed = true
					if pad > straight.x * length and pad < ramp * length:
						before = true
				if not before:
					push_error("BOOST BEFORE RAMP MISSING: " + kind)
					failed = true
				checked += 1
		if checked != 2:
			push_error("EXPECTED TWO RAMPS: " + kind)
			failed = true
		print("BOOST LAYOUT ", kind, " ramps=", checked, " pads=", track.boost_pad_offsets.size())
		main.queue_free()
		await get_tree().process_frame
	print("BOOST LAYOUT ", "FAIL" if failed else "PASS")
	get_tree().quit(1 if failed else 0)
