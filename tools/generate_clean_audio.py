#!/usr/bin/env python3
"""Generate the bundled three-song, two-difficulty original music library.

Only Python's standard library is required. All composition, synthesis and chart
patterns are original; no samples, downloads, external packages or upstream code
are used. Generated music and charts are available under the MIT license below.
Run normally to regenerate the clean PCM mixes and objective audit.
This variant does not regenerate charts and does not constitute subjective listening.
"""
from __future__ import annotations

import argparse
from array import array
import hashlib
import json
import math
from pathlib import Path
import sys
import wave

ROOT = Path(__file__).resolve().parents[1]
SAMPLE_RATE = 22050
TARGET_PEAK = 0.34
LEGACY_EASY_SHA256 = "fcfa925f8e4d1c4da7c875cb7dc2dde325e0ca8202b6b1f7f9098015eead1095"
LICENSE = """MIT License

Copyright (c) 2026 dot original synthesis contributors

Permission is hereby granted, free of charge, to any person obtaining a copy
of this software and associated documentation files (the "Software"), to deal
in the Software without restriction, including without limitation the rights
to use, copy, modify, merge, publish, distribute, sublicense, and/or sell
copies of the Software, and to permit persons to whom the Software is
furnished to do so, subject to the following conditions:

The above copyright notice and this permission notice shall be included in all
copies or substantial portions of the Software.

THE SOFTWARE IS PROVIDED "AS IS", WITHOUT WARRANTY OF ANY KIND, EXPRESS OR
IMPLIED, INCLUDING BUT NOT LIMITED TO THE WARRANTIES OF MERCHANTABILITY,
FITNESS FOR A PARTICULAR PURPOSE AND NONINFRINGEMENT. IN NO EVENT SHALL THE
AUTHORS OR COPYRIGHT HOLDERS BE LIABLE FOR ANY CLAIM, DAMAGES OR OTHER
LIABILITY, WHETHER IN AN ACTION OF CONTRACT, TORT OR OTHERWISE, ARISING FROM,
OUT OF OR IN CONNECTION WITH THE SOFTWARE OR THE USE OR OTHER DEALINGS IN THE
SOFTWARE.
"""

# BPM is constant within each song, but differs across the library. Durations
# come from each arrangement's beat count, never a global 48-second timeout.
SONGS = (
    {
        "id": "first_light", "title": "First Light",
        "subtitle": "Original sunlit pop / gentle opening",
        "filename": "FirstLight.wav", "bpm": 100.0, "beats": 80,
        "seed": 101, "mood": "Warm, bright major-key arpeggios",
        "chords": ((48, 52, 55, 59), (45, 48, 52, 55),
                   (41, 45, 48, 52), (43, 47, 50, 57)),
        "melodies": ((72, 76, 79, 76, 74, 72, 71, 74),
                     (72, 76, 79, 81, 79, 76, 74, 72),
                     (69, 72, 76, 77, 76, 72, 69, 72),
                     (71, 74, 79, 81, 79, 74, 71, 74)),
        "melody_gain": 0.064, "hats": 1.0,
    },
    {
        "id": "ember_drift", "title": "Ember Drift",
        "subtitle": "Original twilight groove / mellow pulse",
        "filename": "EmberDrift.wav", "bpm": 88.0, "beats": 88,
        "seed": 202, "mood": "Soft D-minor keys and a relaxed backbeat",
        "chords": ((50, 53, 57, 60), (46, 50, 53, 57),
                   (41, 45, 48, 52), (48, 52, 55, 62)),
        "melodies": ((74, 77, 81, 77, 76, 74, 72, 69),
                     (74, 77, 79, 77, 74, 72, 69, 72),
                     (72, 76, 77, 76, 72, 69, 67, 69),
                     (72, 76, 79, 81, 79, 76, 74, 72)),
        "melody_gain": 0.057, "hats": 0.72,
    },
    {
        "id": "neon_tide", "title": "Neon Tide",
        "subtitle": "Original night-drive synth / lively waves",
        "filename": "NeonTide.wav", "bpm": 124.0, "beats": 112,
        "seed": 303, "mood": "E-minor synth pulses with rising arpeggios",
        "chords": ((40, 43, 47, 54), (48, 52, 55, 59),
                   (43, 47, 50, 57), (50, 54, 57, 64)),
        "melodies": ((76, 79, 83, 86, 83, 79, 78, 76),
                     (76, 79, 84, 83, 79, 76, 74, 76),
                     (74, 79, 83, 86, 83, 81, 79, 78),
                     (78, 81, 86, 85, 81, 78, 76, 74)),
        "melody_gain": 0.055, "hats": 0.9,
    },
)


def dumps(value: object) -> str:
    return json.dumps(value, ensure_ascii=False, indent=2) + "\n"


def frequency(midi: int) -> float:
    return 440.0 * 2 ** ((midi - 69) / 12.0)


def note(beat: float, index: int, direction: int, phrase: int) -> dict:
    side = index % 2
    return {
        "_time": float(beat), "_lineIndex": float(1 + side),
        "_lineLayer": float(phrase % 2), "_type": float(side),
        "_cutDirection": float(direction),
    }


def make_chart(song: dict, difficulty: str) -> dict:
    notes = []
    if song["id"] == "first_light" and difficulty == "Easy":
        # Exact rev2 chart, including numeric types and JSON field ordering.
        for index, beat in enumerate(range(8, 76, 2)):
            direction = 8 if index < 8 else (1, 0, 2, 3)[(index // 2) % 4]
            notes.append(note(beat, index, direction, index // 4))
    else:
        # Four-beat intro and at least four-beat outro. This keeps all notes
        # later than beat four and at least two seconds before the audio ends.
        end_beat = song["beats"] - max(4, math.ceil(song["bpm"] / 30.0))
        step = 2 if difficulty == "Easy" else 1
        for beat in range(8, end_beat, step):
            index = len(notes)
            phrase = (beat - 8) // 8
            if difficulty == "Easy":
                direction = 8 if index < 4 or index % 8 == 7 else (1, 0, 2, 3)[phrase % 4]
            else:
                direction = 8 if index < 4 or beat % 16 == 15 else (1, 0, 2, 3)[(beat // 2) % 4]
            notes.append(note(beat, index, direction, phrase))
            # Normal introduces a short, legible pickup at the end of every
            # other phrase. One note at a time, always in the two center lanes.
            if difficulty == "Normal" and beat % 16 in (14, 15) and beat + 0.5 < end_beat:
                notes.append(note(beat + 0.5, len(notes), 8, phrase))
    return {"_version": "2.0.0", "_notes": notes,
            "_obstacles": [], "_events": [], "_sliders": []}


def make_info(song: dict) -> dict:
    return {
        "_version": "2.0.0", "_songName": song["title"],
        "_songSubName": song["subtitle"],
        "_songAuthorName": "dot original synthesis", "_levelAuthorName": "dot",
        "_beatsPerMinute": song["bpm"], "_shuffle": 0.0, "_shufflePeriod": 0.5,
        "_previewStartTime": 8 * 60 / song["bpm"], "_previewDuration": 12.0,
        "_songFilename": song["filename"], "_coverImageFilename": "",
        "_environmentName": "DefaultEnvironment", "_allDirectionsEnvironmentName": "",
        "_songTimeOffset": 0.0, "_customData": {},
        "_difficultyBeatmapSets": [{
            "_beatmapCharacteristicName": "Standard",
            "_difficultyBeatmaps": [
                {"_difficulty": label, "_difficultyRank": float(rank),
                 "_beatmapFilename": label + ".dat",
                 "_noteJumpMovementSpeed": speed,
                 "_noteJumpStartBeatOffset": 0.0, "_customData": {}}
                for label, rank, speed in (("Easy", 1, 8.0), ("Normal", 3, 10.0))
            ],
        }],
    }


def synthesize(song: dict, output: Path) -> None:
    beat_seconds = 60 / song["bpm"]
    duration = song["beats"] * beat_seconds
    samples = array("d", [0.0]) * round(duration * SAMPLE_RATE)
    tau = 2 * math.pi

    def tonal(start: float, length: float, midi: int, gain: float, kind: str) -> None:
        position = round(start * SAMPLE_RATE)
        count = min(round(length * SAMPLE_RATE), len(samples) - position)
        freq = frequency(midi)
        attack = 0.05 if kind == "pad" else 0.008
        release = 0.26 if kind == "pad" else 0.045
        decay = 0.0 if kind == "pad" else 3.3 if kind == "bass" else 4.5
        for k in range(count):
            t = k / SAMPLE_RATE
            envelope = min(1.0, t / attack) * max(0.0, min(1.0, (length - t) / release))
            phase = tau * freq * t
            if kind == "pad":
                # A very gentle chorus, without sharp sawtooth harmonics.
                value = (math.sin(phase) + 0.25 * math.sin(phase * 1.003)
                         + 0.12 * math.sin(phase * 2)) / 1.37
            elif kind == "bass":
                value = (math.sin(phase) + 0.16 * math.sin(2 * phase)) / 1.16
            else:
                value = (math.sin(phase) + 0.24 * math.sin(2 * phase)
                         + 0.07 * math.sin(3 * phase)) / 1.31
            samples[position + k] += gain * envelope * math.exp(-decay * t) * value

    def percussion(start: float, kind: str, gain: float) -> None:
        if kind == "hat": return  # No synthesized high-pass noise in the clean mix.
        length = 0.23 if kind == "kick" else 0.15 if kind == "snare" else 0.055
        position = round(start * SAMPLE_RATE)
        count = min(round(length * SAMPLE_RATE), len(samples) - position)
        for k in range(count):
            t = k / SAMPLE_RATE
            if kind == "kick":
                # Phase-integrated pitch sweep: no discontinuous phase reset.
                value = math.sin(tau * (47 * t + 47 * (1 - math.exp(-28 * t)) / 28))
                envelope = math.exp(-19 * t)
            else:
                # Tonal soft backbeat replaces the previous random-noise snare.
                value = (math.sin(tau * 175 * t) + 0.18 * math.sin(tau * 350 * t)) / 1.18
                envelope = math.exp(-24 * t)
            envelope *= min(1.0, t / 0.002) * min(1.0, (length - t) / 0.008)
            samples[position + k] += gain * envelope * value

    for bar in range(song["beats"] // 4):
        start_beat = bar * 4
        chord_index = (bar // 2) % 4
        chord = song["chords"][chord_index]
        # Every eight bars, a two-bar lighter bridge leaves room for the lead.
        bridge = bar % 8 in (6, 7)
        outro = start_beat >= song["beats"] - 4
        body = 0.75 if bridge else 1.0
        start = start_beat * beat_seconds
        for midi in chord:
            tonal(start, 4 * beat_seconds + 0.15, midi + 12, 0.018 * body, "pad")
        if outro:
            tonal(start, 3.7 * beat_seconds, chord[0] - 12, 0.065, "bass")
            tonal(start, 2.5 * beat_seconds, chord[0] + 24, 0.045, "lead")
            continue
        for pulse in range(4):
            absolute_beat = start_beat + pulse
            sec = absolute_beat * beat_seconds
            # Intro builds from keys and bass; drums enter at beat four.
            if absolute_beat >= 4:
                kick = pulse in (0, 2) or (song["id"] == "neon_tide" and not bridge)
                if kick:
                    percussion(sec, "kick", 0.145 * body)
                if pulse in (1, 3):
                    percussion(sec, "snare", 0.047 * body)
                percussion(sec + 0.5 * beat_seconds, "hat", 0.030 * song["hats"])
                if song["id"] == "neon_tide" and not bridge:
                    percussion(sec, "hat", 0.014)
            if pulse in (0, 2):
                bass_note = chord[0] - 12 if pulse == 0 else chord[2] - 12
                tonal(sec, 0.85 * beat_seconds, bass_note, 0.095 * body, "bass")
            elif song["id"] == "neon_tide" and not bridge:
                tonal(sec + 0.5 * beat_seconds, 0.42 * beat_seconds,
                      chord[0], 0.036, "bass")
        # Original eight-note melodies run across each two-bar chord phrase.
        melody = song["melodies"][chord_index]
        for pulse in range(4):
            index = (bar % 2) * 4 + pulse
            if song["id"] == "ember_drift" and pulse == 3 and bar % 2 == 0:
                continue  # Breathing space in the relaxed arrangement.
            start_note = (start_beat + pulse + (0.5 if song["id"] == "ember_drift" else 0.0)) * beat_seconds
            gain = song["melody_gain"] * (0.7 if start_beat < 4 else 1.0)
            tonal(start_note, 0.9 * beat_seconds, melody[index], gain, "lead")
            if song["id"] == "neon_tide" and bar % 4 in (2, 3):
                tonal(start_note + 0.5 * beat_seconds, 0.42 * beat_seconds,
                      chord[(pulse + 1) % 4] + 24, gain * 0.43, "lead")
            elif song["id"] == "first_light" and bar % 4 == 3:
                tonal(start_note + 0.5 * beat_seconds, 0.45 * beat_seconds,
                      chord[pulse] + 24, gain * 0.32, "lead")

    # Smooth whole-song boundaries, then reduce gain only if headroom needs it.
    for i in range(len(samples)):
        seconds = i / SAMPLE_RATE
        fade = min(1.0, seconds / 0.04, max(0.0, (duration - seconds) / 1.4))
        samples[i] *= fade
    raw_peak = max(abs(x) for x in samples)
    gain = min(1.0, TARGET_PEAK / raw_peak) if raw_peak else 1.0
    pcm = array("h", (round(x * gain * 32767) for x in samples))
    if sys.byteorder != "little":
        pcm.byteswap()
    with wave.open(str(output), "wb") as stream:
        stream.setnchannels(1)
        stream.setsampwidth(2)
        stream.setframerate(SAMPLE_RATE)
        stream.writeframes(pcm.tobytes())


if __name__ == "__main__":
    output = ROOT / "content/clean-audio"
    output.mkdir(exist_ok=True)
    report = {"listened": False, "mix": "No stochastic hats; tonal backbeat; melody, BPM and duration unchanged", "songs": []}
    for song in SONGS:
        folder = output / song["id"]
        folder.mkdir(exist_ok=True)
        path = folder / song["filename"]
        synthesize(song, path)
        with wave.open(str(path), "rb") as f:
            rate = f.getframerate(); frames = f.getnframes(); pcm = array("h", f.readframes(frames))
        if sys.byteorder != "little": pcm.byteswap()
        peak = max(abs(x) for x in pcm) / 32768
        steps = sorted(abs(pcm[i] - pcm[i-1]) for i in range(1,len(pcm)))
        report["songs"].append({"id":song["id"], "bpm":song["bpm"], "frames":frames, "rate":rate, "duration":frames/rate, "peak":peak, "clipped_samples":sum(abs(x)>=32767 for x in pcm), "first_sample":pcm[0], "last_sample":pcm[-1], "max_adjacent_delta":steps[-1]/32768, "p999_adjacent_delta":steps[int(len(steps)*.999)]/32768, "sha256":hashlib.sha256(path.read_bytes()).hexdigest()})
        print(song["id"]+": clean PCM generated", flush=True)
    local_report = ROOT / "local/audio-audit.json"
    local_report.parent.mkdir(parents=True, exist_ok=True)
    local_report.write_text(dumps(report))
    print(dumps(report))
