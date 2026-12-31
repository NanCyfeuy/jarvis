"""Make the notification sounds of the app from sine partials.

Run from any folder, only after a change here, because the results are in the repository:
    python mobile/tool/make_sounds.py
Needs nothing but Python. The names are part of stored choices and of Android's notification
channels: a sound that was released keeps its name.
"""

import math
import struct
import wave
from pathlib import Path

RAW = Path(__file__).resolve().parents[1] / "android/app/src/main/res/raw"
RATE = 44_100
SECONDS = 1.1  # 97 KB
PEAK = 10 ** (-6 / 20)
FADE = 0.08

# Each partial: frequency as a multiple of the note, loudness, seconds until it is at 1/e.
SOFT = ((1, 1.0, 0.24), (2, 0.18, 0.12), (3, 0.05, 0.07))
BELL = ((1, 1.0, 0.34), (2.0, 0.45, 0.24), (2.76, 0.28, 0.13), (5.4, 0.1, 0.05))
WOOD = ((1, 1.0, 0.045), (2.57, 0.4, 0.022), (4.9, 0.12, 0.01))
CALL = ((1, 1.0, 0.18), (2, 0.3, 0.1), (4, 0.06, 0.05))

# Each note: start and attack in seconds, frequency in Hz, loudness, partials.
SOUNDS = {
    "two_notes": ((0, 0.018, 783.99, 0.9, SOFT), (0.2, 0.018, 587.33, 1.0, SOFT)),
    "bell": ((0, 0.006, 1318.51, 1.0, BELL),),
    "tap": ((0, 0.003, 830.61, 1.0, WOOD), (0.13, 0.003, 987.77, 0.8, WOOD)),
    "call": (
        (0, 0.01, 659.26, 0.8, CALL),
        (0.15, 0.01, 830.61, 0.9, CALL),
        (0.3, 0.01, 987.77, 1.0, CALL),
    ),
}


def note(time: float, start: float, attack: float, pitch: float, partials: tuple) -> float:
    since = time - start
    if since < 0:
        return 0.0
    rise = 0.5 - 0.5 * math.cos(math.pi * min(since / attack, 1))
    return rise * sum(
        level * math.exp(-since / decay) * math.sin(2 * math.pi * pitch * ratio * since)
        for ratio, level, decay in partials
    )


def render(notes: tuple) -> list[int]:
    count = int(RATE * SECONDS)
    samples = []
    for index in range(count):
        time = index / RATE
        end = min((count - 1 - index) / RATE / FADE, 1)
        fade = 0.5 - 0.5 * math.cos(math.pi * end)
        samples.append(
            fade * sum(loud * note(time, start, attack, pitch, partials)
                       for start, attack, pitch, loud, partials in notes)
        )
    top = max(abs(sample) for sample in samples)
    return [round(sample / top * PEAK * 32767) for sample in samples]


def main() -> None:
    for name, notes in SOUNDS.items():
        samples = render(notes)
        path = RAW / f"sound_{name}.wav"
        with wave.open(str(path), "wb") as file:
            file.setnchannels(1)
            file.setsampwidth(2)
            file.setframerate(RATE)
            file.writeframes(struct.pack(f"<{len(samples)}h", *samples))
        peak = 20 * math.log10(max(map(abs, samples)) / 32768)
        step = max(abs(b - a) for a, b in zip(samples, samples[1:]))
        print(f"{path.name}: {path.stat().st_size} bytes, {len(samples) / RATE:.2f} s, "
              f"peak {peak:.1f} dBFS, first {samples[:3]}, last {samples[-3:]}, "
              f"largest step {step}")


if __name__ == "__main__":
    main()
