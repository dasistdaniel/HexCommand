class_name SfxSynth
extends RefCounted
## Erzeugt alle Töne und die Musik im Code (keine Audiodateien nötig).
## Später einfach durch echte Aufnahmen ersetzbar (AudioManager.sounds).

const RATE := 22050


static func to_wav(s: PackedFloat32Array, loop := false) -> AudioStreamWAV:
	var data := PackedByteArray()
	data.resize(s.size() * 2)
	for i in s.size():
		data.encode_s16(i * 2, int(clampf(s[i], -1.0, 1.0) * 32767.0))
	var w := AudioStreamWAV.new()
	w.format = AudioStreamWAV.FORMAT_16_BITS
	w.mix_rate = RATE
	w.stereo = false
	w.data = data
	if loop:
		w.loop_mode = AudioStreamWAV.LOOP_FORWARD
		w.loop_begin = 0
		w.loop_end = s.size()
	return w


static func _buf(dur: float) -> PackedFloat32Array:
	var b := PackedFloat32Array()
	b.resize(int(dur * RATE))
	b.fill(0.0)
	return b


## Ton mit Tonhöhenverlauf f0 -> f1. wave: "sine", "square", "saw", "tri"
static func tone(f0: float, f1: float, dur: float, vol: float, wave := "sine", attack := 0.005, start := 0.0, into: PackedFloat32Array = PackedFloat32Array()) -> PackedFloat32Array:
	var b := into if into.size() > 0 else _buf(dur + start)
	var n := int(dur * RATE)
	var off := int(start * RATE)
	var phase := 0.0
	for i in n:
		if off + i >= b.size():
			break
		var t := float(i) / n
		var f := lerpf(f0, f1, t)
		phase += f / RATE
		var p := phase - floorf(phase)
		var v := 0.0
		match wave:
			"square":
				v = 1.0 if p < 0.5 else -1.0
				v *= 0.6
			"saw":
				v = (2.0 * p - 1.0) * 0.7
			"tri":
				v = 4.0 * absf(p - 0.5) - 1.0
			_:
				v = sin(TAU * p)
		var env := minf(1.0, float(i) / (attack * RATE + 1.0)) * pow(1.0 - t, 1.6)
		b[off + i] += v * env * vol
	return b


## Gefiltertes Rauschen. lp: Tiefpass 0..1 (klein = dumpf), decay: Abklingkurve
static func noise(dur: float, vol: float, lp: float, decay := 2.0, start := 0.0, into: PackedFloat32Array = PackedFloat32Array(), lp_end := -1.0) -> PackedFloat32Array:
	var b := into if into.size() > 0 else _buf(dur + start)
	var n := int(dur * RATE)
	var off := int(start * RATE)
	var y := 0.0
	var rng := RandomNumberGenerator.new()
	rng.seed = int(dur * 1000.0) + int(lp * 977.0)
	for i in n:
		if off + i >= b.size():
			break
		var t := float(i) / n
		var a := lp if lp_end < 0.0 else lerpf(lp, lp_end, t)
		y += a * (rng.randf_range(-1.0, 1.0) - y)
		var env := minf(1.0, float(i) / (0.003 * RATE)) * pow(1.0 - t, decay)
		b[off + i] += y * env * vol
	return b


# ---------------------------------------------------------------- Effekte

static func make_all() -> Dictionary:
	var s := {}
	s["select"] = to_wav(tone(880, 1050, 0.05, 0.25, "tri"))
	var mv := tone(620, 620, 0.05, 0.22, "tri")
	mv = tone(930, 930, 0.06, 0.22, "tri", 0.005, 0.055, mv)
	s["move"] = to_wav(mv)
	var at := tone(520, 300, 0.09, 0.22, "saw")
	at = tone(300, 260, 0.08, 0.2, "saw", 0.005, 0.08, at)
	s["attack"] = to_wav(at)
	s["error"] = to_wav(tone(170, 150, 0.2, 0.25, "square"))
	var cf := tone(700, 700, 0.05, 0.2, "sine")
	cf = tone(1050, 1050, 0.08, 0.2, "sine", 0.005, 0.05, cf)
	s["confirm"] = to_wav(cf)
	var q := tone(1300, 1300, 0.03, 0.18, "sine")
	q = noise(0.02, 0.15, 0.6, 3.0, 0.0, q)
	s["queue"] = to_wav(q)
	s["cancel"] = to_wav(tone(900, 500, 0.08, 0.18, "tri"))
	var pl := noise(0.15, 0.5, 0.15, 2.0)
	pl = tone(130, 55, 0.18, 0.5, "sine", 0.002, 0.0, pl)
	s["place"] = to_wav(pl)
	var ch := _buf(0.5)
	ch = tone(660, 660, 0.18, 0.2, "sine", 0.005, 0.0, ch)
	ch = tone(880, 880, 0.18, 0.2, "sine", 0.005, 0.11, ch)
	ch = tone(1320, 1320, 0.25, 0.2, "sine", 0.005, 0.22, ch)
	s["chime"] = to_wav(ch)
	var ur := _buf(0.3)
	ur = tone(523, 523, 0.1, 0.2, "tri", 0.005, 0.0, ur)
	ur = tone(784, 784, 0.16, 0.2, "tri", 0.005, 0.09, ur)
	s["unit_ready"] = to_wav(ur)
	var al := _buf(0.8)
	for k in 4:
		al = tone(760 if k % 2 == 0 else 540, 760 if k % 2 == 0 else 540, 0.18, 0.2, "square", 0.005, k * 0.2, al)
	s["alarm"] = to_wav(al)
	var lost := _buf(0.4)
	lost = tone(500, 420, 0.15, 0.2, "tri", 0.005, 0.0, lost)
	lost = tone(380, 300, 0.22, 0.2, "tri", 0.005, 0.14, lost)
	s["lost"] = to_wav(lost)
	s["capture"] = to_wav(tone(740, 990, 0.07, 0.12, "sine"))
	var res := _buf(0.45)
	res = tone(784, 784, 0.12, 0.18, "sine", 0.005, 0.0, res)
	res = tone(988, 988, 0.12, 0.18, "sine", 0.005, 0.1, res)
	res = tone(1175, 1175, 0.25, 0.18, "sine", 0.005, 0.2, res)
	s["resource"] = to_wav(res)
	var lf := _buf(0.5)
	lf = tone(300, 300, 0.15, 0.2, "square", 0.005, 0.0, lf)
	lf = tone(300, 300, 0.15, 0.2, "square", 0.005, 0.25, lf)
	s["low_funds"] = to_wav(lf)
	# Kampf
	s["mg"] = to_wav(noise(0.06, 0.45, 0.7, 4.0))
	var rk := noise(0.35, 0.35, 0.05, 1.2, 0.0, PackedFloat32Array(), 0.4)
	s["rocket"] = to_wav(rk)
	var cn := noise(0.35, 0.6, 0.12, 2.5)
	cn = tone(110, 45, 0.3, 0.5, "sine", 0.002, 0.0, cn)
	s["cannon"] = to_wav(cn)
	var ex := noise(0.7, 0.7, 0.08, 2.0)
	ex = tone(70, 30, 0.6, 0.5, "sine", 0.002, 0.0, ex)
	s["explosion"] = to_wav(ex)
	var exb := noise(1.4, 0.8, 0.05, 1.6)
	exb = tone(55, 25, 1.2, 0.6, "sine", 0.002, 0.0, exb)
	exb = noise(0.4, 0.3, 0.5, 3.0, 0.0, exb)
	s["explosion_big"] = to_wav(exb)
	s["hit"] = to_wav(noise(0.12, 0.35, 0.25, 3.0))
	var win := _buf(1.4)
	for k in 4:
		win = tone([523.0, 659.0, 784.0, 1047.0][k], [523.0, 659.0, 784.0, 1047.0][k], 0.6, 0.18, "tri", 0.01, k * 0.18, win)
	s["victory"] = to_wav(win)
	var lose := _buf(1.4)
	for k in 3:
		lose = tone([440.0, 370.0, 294.0][k], [440.0, 370.0, 294.0][k], 0.6, 0.2, "tri", 0.01, k * 0.3, lose)
	s["defeat"] = to_wav(lose)
	return s


# ---------------------------------------------------------------- Musik

static func _note(semi_from_a4: int) -> float:
	return 440.0 * pow(2.0, semi_from_a4 / 12.0)


## Ruhige Ambient-Schleife: Flächenakkorde Am - F - C - G, Bass, leise Percussion.
static func make_music() -> AudioStreamWAV:
	var bar := 4.0
	var chords := [[-12, -9, -5], [-16, -12, -9], [-9, -5, -2], [-14, -10, -7]]  # Am, F, C, G
	var roots := [-24, -28, -21, -26]
	var total := bar * chords.size() * 2
	var n := int(total * RATE)
	var b := PackedFloat32Array()
	b.resize(n)
	b.fill(0.0)
	var seq := chords + chords
	var rseq := roots + roots
	for ci in seq.size():
		var start := int(ci * bar * RATE)
		var ln := int(bar * RATE)
		var notes: Array = seq[ci]
		var freqs: Array = []
		for nt in notes:
			freqs.append(_note(nt))
			freqs.append(_note(nt) * 1.004)
		var bass := _note(rseq[ci])
		var phases := PackedFloat32Array()
		phases.resize(freqs.size())
		phases.fill(0.0)
		var bp := 0.0
		for i in ln:
			var t := float(i) / RATE
			var env := minf(1.0, t / 0.8) * minf(1.0, (bar - t) / 0.8)
			var lfo := 0.75 + 0.25 * sin(TAU * 0.25 * (t + ci * bar))
			var v := 0.0
			for k in freqs.size():
				phases[k] += freqs[k] / RATE
				v += sin(TAU * phases[k])
			v *= 0.035 * env * lfo
			# Bass auf jeder Halben
			var bt := fmod(t, 2.0)
			bp += bass / RATE
			v += sin(TAU * bp) * 0.16 * exp(-bt * 2.2) * minf(1.0, bt / 0.01)
			b[start + i] = v
	# leise Hi-Hats auf den Achteln
	var rng := RandomNumberGenerator.new()
	rng.seed = 5
	var step := int(0.5 * RATE)
	var y := 0.0
	for s0 in range(step / 2, n, step):
		for i in int(0.04 * RATE):
			if s0 + i >= n:
				break
			var x := rng.randf_range(-1.0, 1.0)
			y = x - y * 0.2
			b[s0 + i] += (x - y * 0.5) * 0.02 * exp(-i / (0.008 * RATE))
	return to_wav(b, true)
