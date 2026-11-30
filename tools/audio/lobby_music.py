#!/usr/bin/env python3
"""Preview the TV's synthesized audio without building the app.

Mirrors `Synth.render` and `LobbyMusic.notes()` in RuckusRoomTV/Audio/TonePlayer.swift.
Keep the two in step when changing the music. (Only the timbres the music and the
countdown use are here; the brass and whistle game sounds are Swift-only.)

    python3 tools/audio/lobby_music.py out/   # writes lobby-music.wav (two loops) and countdown.wav
Needs numpy.
"""
import os
import sys
import wave

import numpy as np

RATE=44100
def render(notes, loop=None):
    """Same math as Synth.render: per-note FM voices, wrap-around when looping, tanh soft clip."""
    total = loop if loop else max(n['start']+n['dur'] for n in notes)+0.05
    frames=int(total*RATE); out=np.zeros(frames)
    for n in notes:
        first=int(n['start']*RATE); count=int(n['dur']*RATE)
        if not loop: count=min(count, frames-first)
        if count<=0: continue
        i=np.arange(count); t=i/RATE; prog=i/count
        f=np.full(count,n['f'])
        if n.get('end'): f=n['f']*(n['end']/n['f'])**prog
        phase=np.cumsum(2*np.pi*f/RATE)
        tb=n['tb']
        if tb=='bell':
            mod=np.cumsum(2*np.pi*f*3.5/RATE); s=np.sin(phase+3*np.exp(-t*6)*np.sin(mod)); env=np.minimum(1,t/0.003)*np.exp(-t*3.5)
        elif tb=='pluck':
            mod=np.cumsum(2*np.pi*f/RATE); s=np.sin(phase+2*np.exp(-t*18)*np.sin(mod)); env=np.minimum(1,t/0.002)*np.exp(-t*8)
        elif tb=='pop':
            s=np.sin(phase); env=np.minimum(1,t/0.001)*np.exp(-t*30)
        elif tb=='keys':
            mod=np.cumsum(2*np.pi*f/RATE); s=np.sin(phase+0.8*np.exp(-t*4)*np.sin(mod)); env=np.minimum(1,t/0.004)*np.exp(-t*3)
        elif tb=='wood':
            mod=np.cumsum(2*np.pi*f*2.3/RATE); s=np.sin(phase+1.5*np.sin(mod)); env=np.minimum(1,t/0.0005)*np.exp(-t*45)
        elif tb=='shaker':
            # LCG noise, first difference (bright)
            st=12345; nz=np.empty(count)
            for k in range(count):
                st=(st*1664525+1013904223)&0xFFFFFFFF; nz[k]=st/2147483648.0-1
            s=np.diff(nz,prepend=0)*0.5; env=np.minimum(1,t/0.004)*np.exp(-t*40)
        rem=(count-i)/RATE; env=env*np.minimum(1,rem/0.02)
        x=n['v']*env*s
        idx=first+i
        if loop: idx=idx%frames
        np.add.at(out,idx,x)
    return np.tanh(out)
def write(path,x):
    w=wave.open(path,'wb'); w.setnchannels(1); w.setsampwidth(2); w.setframerate(RATE)
    w.writeframes((np.clip(x,-1,1)*32767).astype('<i2').tobytes()); w.close()


# --- LobbyMusic (same numbers as the Swift) ---
BPM = 100; BEAT = 60 / BPM; BARS = 16; LEN = BARS * 4 * BEAT; SWING = 0.06
PROG = [(48, [64, 67, 71, 74]), (45, [60, 64, 67, 71]), (50, [60, 65, 69, 72]), (43, [59, 62, 65, 69])]
BASS = [(0, 0, 0.9), (1.5, 0, 0.4), (2, 7, 0.9), (3, 12, 0.4), (3.5, 10, 0.4)]
STABS = [(0, 1.2, 0.06), (1.5, 0.4, 0.07), (3.5, 0.4, 0.07)]
A = [[(0, 76, 1), (1.5, 79, .5), (2, 81, 1.5)], [(.5, 79, .5), (1, 76, .5), (2, 72, 1.5)],
     [(0, 74, 1), (1.5, 76, .5), (2, 77, 1), (3, 76, .5), (3.5, 74, .5)], [(0, 74, 1.5), (2, 71, 1), (3, 74, 1)]]
B = [[(0, 79, 1), (1, 81, .5), (1.5, 84, 1), (3, 81, .5), (3.5, 79, .5)], [(0, 76, 1.5), (2, 79, .5), (2.5, 76, .5), (3, 72, 1)],
     [(.5, 74, .5), (1, 77, .5), (1.5, 81, 1), (3, 77, .5), (3.5, 76, .5)], [(0, 74, 2), (2.5, 79, .5), (3, 74, .5), (3.5, 71, .5)]]


def mf(m):
    return 440 * 2 ** ((m - 69) / 12)


def at(bar, beat):
    return (bar * 4 + beat + (SWING if (beat * 2) % 2 == 1 else 0)) * BEAT


def lobby_notes():
    notes = []

    def add(t, beats, f, tb, v, end=None):
        notes.append(dict(start=t, dur=beats * BEAT, f=f, tb=tb, v=v, end=end))

    for bar in range(BARS):
        root, chord = PROG[bar % 4]
        for b, iv, d in BASS:
            add(at(bar, b), d, mf(root + iv), 'pluck', 0.32)
        for b, d, v in STABS:
            for m in chord:
                add(at(bar, b), d, mf(m), 'keys', v)
        for b in (0, 2):
            add(at(bar, b), 0.25 / BEAT, 110, 'pop', 0.55, end=45)
        for b in (1, 3):
            add(at(bar, b), 0.08 / BEAT, 1700, 'wood', 0.10)
        for e in range(8):
            add(at(bar, e / 2), 0.09 / BEAT, 1, 'shaker', 0.10 if e % 2 else 0.06)
        phrase = A if 4 <= bar < 8 else B if 12 <= bar < 16 else None
        if phrase:
            for b, m, d in phrase[bar % 4]:
                add(at(bar, b), d, mf(m), 'pluck', 0.22)
        if 8 <= bar < 12:
            add(at(bar, 0), 2, mf(chord[-1] + 12), 'bell', 0.06)
    return notes


def countdown():
    """5, 4 (plain tock), then 3, 2, 1 (higher, with a ping), one per second."""
    out = np.zeros(int(5.2 * RATE))
    for k, left in enumerate([5, 4, 3, 2, 1]):
        if left > 3:
            x = render([dict(start=0, dur=0.1, f=1100, tb='wood', v=0.3)])
        else:
            x = render([dict(start=0, dur=0.1, f=1500, tb='wood', v=0.38), dict(start=0, dur=0.25, f=1046.5, tb='pluck', v=0.1)])
        i = int(k * RATE)
        out[i:i + len(x)] += x
    return out


if __name__ == '__main__':
    folder = sys.argv[1] if len(sys.argv) > 1 else '.'
    os.makedirs(folder, exist_ok=True)
    loop = render(lobby_notes(), loop=LEN)
    # The app plays the loop at 0.3 of full volume; the preview is louder so it's easy to hear.
    write(os.path.join(folder, 'lobby-music.wav'), np.concatenate([loop, loop]))
    write(os.path.join(folder, 'countdown.wav'), countdown())
    print(f'Loop: {LEN:.1f} s, peak {abs(loop).max():.2f}')
