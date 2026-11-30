from math import exp, pi, sin
from pathlib import Path
import struct
import wave


def sample(t):
    modes = ((2637, .58, .112), (3821, .23, .060), (5013, .12, .027), (6942, .07, .010))
    strike = min(t / .0007, 1)
    return strike * sum(amplitude * exp(-t / decay) * sin(2 * pi * pitch * t)
                        for pitch, amplitude, decay in modes)


rate = 44100
out = Path(__file__).resolve().parents[1] / "assets" / "bell.wav"
with wave.open(str(out), "wb") as audio:
    audio.setparams((1, 2, rate, 0, "NONE", "not compressed"))
    audio.writeframes(b"".join(struct.pack("<h", int(sample(i / rate) * 19400))
                               for i in range(int(.36 * rate))))
