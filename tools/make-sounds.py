# 生成额度气泡内置音效（纯程序合成，无采样，作者 Claude，随代码 MIT 发布）
# 用法：python tools/make-sounds.py app/sounds
import numpy as np, wave, os, sys
SR = 44100
def attack(x, ms):
    n = max(1, int(ms / 1000 * SR)); x[:n] *= np.linspace(0, 1, n) ** 2; return x
def lowpass(x, k=6):
    # 简单的滑动平均低通，削掉高频的「刺」
    return np.convolve(x, np.ones(k) / k, mode='same')
def sweep(f0, f1, dur, curve=5.0, att=6):
    n = int(dur * SR); f = np.geomspace(f0, f1, n); ph = 2 * np.pi * np.cumsum(f) / SR
    t = np.arange(n) / SR; return attack(np.sin(ph) * np.exp(-curve * t / dur), att)
def mallet(freq, dur, partials=((1, 1), (3.9, .18), (9.8, .03)), curve=6.0, att=4):
    n = int(dur * SR); t = np.arange(n) / SR
    s = sum(a * np.sin(2 * np.pi * freq * m * t) * np.exp(-curve * m ** 0.6 * t / dur) for m, a in partials)
    return attack(s, att)
def save(path, x, gain):
    x = x / np.max(np.abs(x)) * gain; tail = int(0.015 * SR); x[-tail:] *= np.linspace(1, 0, tail)
    os.makedirs(os.path.dirname(path), exist_ok=True)
    with wave.open(path, 'wb') as w:
        w.setnchannels(1); w.setsampwidth(2); w.setframerate(SR); w.writeframes((x * 32767).astype('<i2').tobytes())
def cat(*xs): return np.concatenate(xs)
def gap(d): return np.zeros(int(d * SR))
out = sys.argv[1] if len(sys.argv) > 1 else 'app/sounds'
# —— 柔和（默认）：低频、慢起音、低通，像按在棉花上 ——
save(f'{out}/soft/press.wav',   lowpass(sweep(240, 170, 0.11, 4, 9), 10), 0.42)
save(f'{out}/soft/release.wav', lowpass(sweep(330, 420, 0.12, 4, 8), 10), 0.36)
save(f'{out}/soft/pop.wav',     lowpass(cat(mallet(392, 0.12), gap(0.02), mallet(523.3, 0.30)), 8), 0.36)
save(f'{out}/soft/warn.wav',    lowpass(cat(mallet(659.3, 0.26, curve=4), mallet(523.3, 0.5, curve=4)), 8), 0.40)
save(f'{out}/soft/ask.wav',     lowpass(cat(mallet(659.3, 0.14, curve=5), gap(0.03), mallet(880, 0.28, curve=4)), 8), 0.40)   # 上扬两声，像在问「可以吗？」
save(f'{out}/soft/done.wav',    lowpass(cat(mallet(523.3, 0.1), mallet(659.3, 0.1), mallet(784, 0.34, curve=4)), 8), 0.38)  # 上行三和弦，「搞定」
# —— 清脆 ——
save(f'{out}/crisp/press.wav',   sweep(620, 360, 0.07, 5, 2), 0.5)
save(f'{out}/crisp/release.wav', sweep(700, 1300, 0.08, 4, 3), 0.45)
save(f'{out}/crisp/pop.wav',     cat(mallet(1046.5, 0.09, ((1,1),(2.76,.35),(5.4,.12)), 7, 2), gap(0.01), mallet(1568, 0.22, ((1,1),(2.76,.35),(5.4,.12)), 7, 2)), 0.42)
save(f'{out}/crisp/ask.wav',     cat(mallet(1318.5, 0.08, ((1,1),(2.76,.3)), 6, 2), gap(0.03), mallet(1760, 0.2, ((1,1),(2.76,.3)), 6, 2)), 0.42)
save(f'{out}/crisp/done.wav',    cat(mallet(1046.5, 0.07, ((1,1),(2.76,.3)), 6, 2), mallet(1318.5, 0.07, ((1,1),(2.76,.3)), 6, 2), mallet(1568, 0.25, ((1,1),(2.76,.3)), 5, 2)), 0.42)
save(f'{out}/crisp/warn.wav',    cat(mallet(880, 0.22, ((1,1),(2.76,.35)), 4), mallet(659.3, 0.4, ((1,1),(2.76,.35)), 4)), 0.45)
print('ok')
