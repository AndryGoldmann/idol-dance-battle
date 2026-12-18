class_name BeatDetector
extends RefCounted
## Finds the tempo (BPM) and beat positions of ANY song while it plays.
##
## Feed it the audio that is being played (from an AudioEffectCapture on the music bus).
## It builds an onset envelope (energy jumps, with extra weight on the bass where kicks
## live), finds the tempo with autocorrelation and a 120 BPM prior, refines it with a comb
## filter, then finds the beat phase. 6-10 seconds of music is usually enough for pop.

const HOP := 512                 ## Samples per onset frame (~86 frames/s at 44.1 kHz).
const MIN_BPM := 70.0
const MAX_BPM := 180.0
const LOW_CUTOFF_HZ := 150.0     ## Bass band for kick drums.
const MIN_SECONDS := 4.0
const FINE_RANGE_BPM := 3.0
const FINE_STEP_BPM := 0.1
const CONFIDENT := 0.45          ## Estimates with confidence below this are not trusted.

var sample_rate := 44100.0
var onsets := PackedFloat32Array()

var _lp := 0.0
var _lp_a := 0.0
var _acc_full := 0.0
var _acc_low := 0.0
var _count := 0
var _prev_full := 0.0
var _prev_low := 0.0
var _started := false


func _init(rate := 44100.0) -> void:
	sample_rate = rate
	_lp_a = 1.0 - exp(-TAU * LOW_CUTOFF_HZ / sample_rate)


func reset() -> void:
	onsets.clear()
	_lp = 0.0
	_acc_full = 0.0
	_acc_low = 0.0
	_count = 0
	_started = false


func frame_rate() -> float:
	return sample_rate / HOP


func analyzed_seconds() -> float:
	return onsets.size() / frame_rate()


func push_stereo(frames: PackedVector2Array) -> void:
	# Inlined loop: this runs for every audio sample, so avoid per-sample function calls.
	var lp := _lp
	var a := _lp_a
	for f in frames:
		var x := (f.x + f.y) * 0.5
		lp += a * (x - lp)
		_acc_full += x * x
		_acc_low += lp * lp
		_count += 1
		if _count >= HOP:
			_lp = lp
			_close_frame()
	_lp = lp


func push_mono(samples: PackedFloat32Array) -> void:
	var lp := _lp
	var a := _lp_a
	for x in samples:
		lp += a * (x - lp)
		_acc_full += x * x
		_acc_low += lp * lp
		_count += 1
		if _count >= HOP:
			_lp = lp
			_close_frame()
	_lp = lp


func _close_frame() -> void:
	var e_full := log(1.0 + 1000.0 * _acc_full / HOP)
	var e_low := log(1.0 + 1000.0 * _acc_low / HOP)
	var onset := 0.0
	if _started:
		onset = maxf(0.0, e_low - _prev_low) + 0.5 * maxf(0.0, e_full - _prev_full)
	_started = true
	onsets.append(onset)
	_prev_full = e_full
	_prev_low = e_low
	_acc_full = 0.0
	_acc_low = 0.0
	_count = 0


## Returns { bpm: float, offset: float (seconds from the first analysed sample to a beat,
## in [0, beat length)), confidence: float 0..1 }. bpm = 0 when there isn't enough audio.
func estimate() -> Dictionary:
	var result := {"bpm": 0.0, "offset": 0.0, "confidence": 0.0}
	var n := onsets.size()
	var fr := frame_rate()
	if n < int(MIN_SECONDS * fr):
		return result
	var mean := 0.0
	for v in onsets:
		mean += v
	mean /= n
	var centered := PackedFloat32Array()
	centered.resize(n)
	for i in n:
		centered[i] = onsets[i] - mean

	var lag_min := int(floor(60.0 * fr / MAX_BPM))
	var lag_max := mini(int(ceil(60.0 * fr / MIN_BPM)), n >> 1)
	var ac := PackedFloat32Array()
	ac.resize(lag_max * 2 + 2)
	for lag in range(lag_min, mini(lag_max * 2 + 2, n - 1)):
		var s := 0.0
		for i in n - lag:
			s += centered[i] * centered[i + lag]
		ac[lag] = s / (n - lag)

	var best_lag := -1
	var best_score := 0.0
	for lag in range(lag_min, lag_max + 1):
		var bpm := 60.0 * fr / lag
		var octaves := log(bpm / 120.0) / log(2.0)
		var prior := exp(-0.5 * pow(octaves / 0.9, 2.0))
		var s := maxf(0.0, ac[lag] + 0.5 * ac[lag * 2]) * prior
		if s > best_score:
			best_score = s
			best_lag = lag
	if best_lag < 0:
		return result

	var lag_f := float(best_lag)
	if best_lag > lag_min and best_lag < lag_max:
		var a := ac[best_lag - 1]
		var b := ac[best_lag]
		var c := ac[best_lag + 1]
		var denom := a - 2.0 * b + c
		if absf(denom) > 1e-12:
			lag_f += clampf(0.5 * (a - c) / denom, -0.5, 0.5)
	var coarse_bpm := 60.0 * fr / lag_f

	var best := {"score": -1.0, "phase": 0.0, "mean": 0.0, "bpm": coarse_bpm}
	var candidate := coarse_bpm - FINE_RANGE_BPM
	while candidate <= coarse_bpm + FINE_RANGE_BPM + 0.0001:
		var r := _comb(candidate)
		if float(r["score"]) > float(best["score"]):
			best = r
		candidate += FINE_STEP_BPM
	# Real songs are almost always produced at a whole-number BPM.
	var whole := _comb(roundf(float(best["bpm"])))
	if float(whole["score"]) >= float(best["score"]) * 0.97:
		best = whole

	var bpm_out: float = best["bpm"]
	var phase_frames: float = best["phase"]
	if bpm_out < 85.0:
		bpm_out *= 2.0
	elif bpm_out > 175.0:
		bpm_out *= 0.5
	var beat_len := 60.0 / bpm_out
	var score: float = best["score"]
	var mean_score: float = best["mean"]
	result["bpm"] = bpm_out
	result["offset"] = fposmod(phase_frames / fr, beat_len)
	result["confidence"] = clampf((score - mean_score) / maxf(score, 1e-9), 0.0, 1.0)
	return result


## Comb filter: how well a beat grid at `bpm` lines up with the onsets, for the best phase.
func _comb(bpm: float) -> Dictionary:
	var fr := frame_rate()
	var period := 60.0 * fr / bpm
	var n := onsets.size()
	var phases := int(floor(period))
	var sums := PackedFloat32Array()
	sums.resize(phases)
	var total := 0.0
	for p in phases:
		var s := 0.0
		var pos := float(p)
		var beats := 0
		while pos < n - 1:
			var i := int(round(pos))
			var v := onsets[i]
			if i > 0:
				v = maxf(v, onsets[i - 1] * 0.7)
			if i + 1 < n:
				v = maxf(v, onsets[i + 1] * 0.7)
			s += v
			beats += 1
			pos += period
		sums[p] = s / maxi(beats, 1)
		total += sums[p]
	var best_p := 0
	for p in phases:
		if sums[p] > sums[best_p]:
			best_p = p
	# Sub-frame phase refinement.
	var phase := float(best_p)
	if phases >= 3:
		var a := sums[(best_p - 1 + phases) % phases]
		var b := sums[best_p]
		var c := sums[(best_p + 1) % phases]
		var denom := a - 2.0 * b + c
		if absf(denom) > 1e-12:
			phase += clampf(0.5 * (a - c) / denom, -0.5, 0.5)
	return {"score": sums[best_p], "phase": phase, "mean": total / maxi(phases, 1), "bpm": bpm}
