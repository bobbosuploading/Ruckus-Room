#!/usr/bin/env python3
"""Preview Pachisi's sounds without building the app: the board-game music loop, the dice
roll, the knockout and the surprise. Mirrors `BoardGameMusic.notes()` and those cases of
`TonePlayer.play` in RuckusRoomTV/Audio/TonePlayer.swift; keep them in step.

    python3 tools/audio/pachisi_sounds.py out/
Needs numpy. Reuses the synth in lobby_music.py and adds the whistle and brass timbres.
"""
import os
import sys

import numpy as np

sys.path.insert(0, os.path.dirname(os.path.abspath(__file__)))
from lobby_music import RATE, mf, render as base_render, write  # noqa: E402


def render(notes, loop=None):
    """Like Synth.render, with whistle and brass (vibrato included)."""
    simple = [n for n in notes if n['tb'] not in ('whistle', 'brass')]
    extra = [n for n in notes if n['tb'] in ('whistle', 'brass')]
    total = loop if loop else max(n['start'] + n['dur'] for n in notes) + 0.05
    frames = int(total * RATE)
    out = np.zeros(frames)
    if simple:
        # base_render soft-clips; undo with arctanh is lossy, so render raw by summing per note
        for n in simple:
            x = np.arctanh(np.clip(base_render([dict(n, start=0)]), -0.999999, 0.999999))
            idx = int(n['start'] * RATE) + np.arange(len(x))
            if loop:
                idx = idx % frames
            else:
                keep = idx < frames
                idx, x = idx[keep], x[keep]
            np.add.at(out, idx, x)
    for n in extra:
        count = int(n['dur'] * RATE)
        i = np.arange(count); t = i / RATE; prog = i / count
        f = np.full(count, n['f'])
        if n.get('end'):
            f = n['f'] * (n['end'] / n['f']) ** prog
        if n['tb'] == 'whistle':
            rate_, depth = 7, np.full(count, 0.02)
        else:
            rate_, depth = 5.5, np.where(t > 0.12, 0.006, 0)
        f = f * (1 + depth * np.sin(np.cumsum(2 * np.pi * rate_ / RATE * np.ones(count))))
        phase = np.cumsum(2 * np.pi * f / RATE)
        if n['tb'] == 'whistle':
            s = np.sin(phase) + 0.08 * np.sin(2 * phase); env = np.minimum(1, t / 0.02)
        else:
            attack = np.minimum(1, t / 0.03)
            s = sum((1 / k) ** (1.6 - 0.6 * attack) * np.sin(phase * k) for k in range(1, 9)) / 1.8
            env = attack * (0.85 + 0.15 * np.exp(-t * 8))
        env = env * np.minimum(1, (count - i) / RATE / 0.02)
        idx = int(n['start'] * RATE) + i
        idx = idx % frames if loop else idx
        keep = idx < frames
        np.add.at(out, idx[keep], (n['v'] * env * s)[keep])
    return np.tanh(out)


def N(start, dur, f, tb, v, end=None):
    return dict(start=start, dur=dur, f=f, tb=tb, v=v, end=end)


# --- BoardGameMusic (same numbers as the Swift) ---
BPM = 124; BEAT = 60 / BPM; BARS = 8; LEN = BARS * 4 * BEAT
PROG = [(41, [65, 69, 72]), (38, [62, 65, 69]), (46, [62, 65, 70]), (48, [64, 67, 72])]
HOOK = [(0, 0, 1), (0.5, 1, 1), (1, 2, 1), (1.75, 1, 1), (2.5, 2, 1), (3, 0, 2), (3.5, 2, 1)]
ANSWER = [(2, 12), (2.5, 7), (3, 12), (3.5, 14)]


def board_notes():
    notes = []

    def add(bar, b, beats, f, tb, v, end=None):
        notes.append(N((bar * 4 + b) * BEAT, beats * BEAT, f, tb, v, end))

    for bar in range(BARS):
        root, chord = PROG[(bar // 2) % 4]
        for b in range(4):
            add(bar, b, 0.45, mf(root), 'pluck', 0.34)
            add(bar, b + 0.5, 0.3, mf(root + 7), 'pluck', 0.18)
        for b, tone, octave in HOOK:
            add(bar, b, 0.45, mf(chord[tone] + 12 * (octave - 1)), 'pluck', 0.2)
        if bar % 2 == 1:
            for b, off in ANSWER:
                add(bar, b, 0.5, mf(chord[-1] + off - 12), 'bell', 0.07)
        for b in range(4):
            add(bar, b, 0.2 / BEAT, 120, 'pop', 0.5, end=48)
        for b in (1, 3):
            add(bar, b, 0.08 / BEAT, 1200, 'wood', 0.12)
            add(bar, b, 0.1 / BEAT, 1, 'shaker', 0.16)
        for s in range(16):
            add(bar, s / 4, 0.06 / BEAT, 1, 'shaker', 0.05 if s % 2 == 0 else 0.08)
        if bar == BARS - 1:
            add(bar, 3, 0.9, 600, 'whistle', 0.08, end=1400)
    return notes


def dice_roll():
    notes = []; t = 0.0; gap = 0.035
    pitches = [1900, 1500, 2300, 1700, 2100, 1300, 2500, 1600]
    for i in range(16):
        notes.append(N(t, 0.06, pitches[i % 8], 'wood', 0.22 - i * 0.006))
        if i % 3 == 0:
            notes.append(N(t, 0.05, 1, 'shaker', 0.12))
        t += gap; gap *= 1.13
    notes.append(N(t + 0.03, 0.12, 420, 'wood', 0.32, end=260))
    notes.append(N(t + 0.03, 0.14, 160, 'pop', 0.35, end=90))
    return notes


def knockout():
    notes = [N(0, 0.45, 220, 'pop', 0.9, end=38), N(0, 0.3, 140, 'brass', 0.25, end=60)]
    for i in range(10):
        notes.append(N(i * 0.022, 0.08, 1, 'shaker', 0.5 - i * 0.04))
    notes += [N(0.35, 0.85, 1800, 'whistle', 0.28, end=300), N(1.22, 0.2, 260, 'pop', 0.6, end=110), N(1.22, 0.12, 900, 'wood', 0.2)]
    return notes


def surprise():
    return [N(0, 0.4, 400, 'whistle', 0.22, end=1600), N(0.38, 0.25, 1318.51, 'bell', 0.24), N(0.46, 0.25, 1567.98, 'bell', 0.24),
            N(0.54, 0.9, 2093, 'bell', 0.3), N(0.54, 0.6, 523.25, 'brass', 0.22), N(0.54, 0.6, 659.25, 'brass', 0.18),
            N(0.54, 0.6, 783.99, 'brass', 0.18)]


if __name__ == '__main__':
    folder = sys.argv[1] if len(sys.argv) > 1 else '.'
    os.makedirs(folder, exist_ok=True)
    loop = render(board_notes(), loop=LEN)
    write(os.path.join(folder, 'pachisi-music.wav'), np.concatenate([loop] * 3))
    write(os.path.join(folder, 'pachisi-dice.wav'), render(dice_roll()))
    write(os.path.join(folder, 'pachisi-knockout.wav'), render(knockout()))
    write(os.path.join(folder, 'pachisi-surprise.wav'), render(surprise()))
    print(f'Loop: {LEN:.1f} s, peak {abs(loop).max():.2f}')
