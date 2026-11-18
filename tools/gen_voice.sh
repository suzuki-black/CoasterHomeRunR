#!/bin/sh
# 声(内蔵 PCM で鳴らす英語の声)を作り、声のモジュール src/sound/voicemod.bin(ROM のバンク 30-31。起動時にセグメント 9 へ)へ書く。
#   sh tools/gen_voice.sh
#   読み上げは flite(Carnegie Mellon University の Language Technologies Institute。BSD に似た許諾で、作った音は自由に配れる。
#   条件は著作権表示を残すこと = README のクレジット)。brew install flite。生成したファイルはリポジトリに入れておく(ビルドのたびには作らない)。
#   声は cmu_us_slt、速さは 1.3 倍(duration_stretch 0.77)。2026-10-25 にユーザーが選んだ。
#   声の高さは平均 270Hz(int_f0_target_mean)。元の 190Hz では低く、330Hz からは幼く聞こえた(2026-10-30 ユーザーがゲームの音で聞き比べて選んだ)
#   (はじめは mac の読み上げ(say)の Junior で作ったが、macOS の使用許諾は読み上げの声を公開・配布する使い方を認めていないので作り直した)
#   検証は tools/lineirq192/ と docs/検証記録.md
#   並び(番号は pcm.h の VOICE_。1 から): 1 Fire!(誘導弾) 2 Enemy ahead! 3 Enemy behind!(警告) 4 Warning!(ボス) 5 You will go no further!(最後のボスの台詞)
#   最後のボスの台詞だけ、男の声(rms)を低く読ませ、さらに 1.2 倍のサンプリング周波数で作って 3,996Hz で鳴らす(1.2 倍遅く、低くなる)
#   6 OP の遊園地のガヤ(2026-11-15): flite の 5 つの声に高さを変えて遊園地の言葉を言わせ、モジュールの残りの輪に
#   ずらして重ねる(輪の端からはみ出した分は頭へ回すので、くり返しの継ぎ目が無い)。最後に 0(くり返しの印。サンプルは 1〜255)を置き、
#   pcm.s が頭へ戻って PCM_LOOPS 回くり返す。曲の下で鳴るよう、振れ幅は声の半分ほど。輪の長さは走行音・水の音を置いた残り(約 0.5 秒)
#   7 走行音(2026-11-15): 「ガタン」「ゴトン」の打撃を合成し、間は無音の印(0, N。pcm.s)で空ける。最後に 0, 0 でくり返す。
#   8 同じ走行音を長く(表のサンプル数の bit15 で 255 回)。面の始めと着地から、敵が来る(EV_DIR で止める)まで鳴らす
#   9 水の音(2026-11-16): 2 面の筏が水をかき分ける「ザザザ」。帯域を絞ったノイズの合成。8 と同じく長くくり返す
#   PSG で鳴らしたが、曲のドラムと同じ ch B のノイズになり紛れて聞こえなかったので、内蔵 PCM にした
# 印(サンプル 0 から始まる 2 バイト): 0, 0 = くり返し / 0, N = 無音 N サンプル。表のサンプル数は鳴らす数(無音の分を含み、印の 1 を足す)
# モジュールの形(0x8000-): db 声の数、(dw 番地, dw サンプル数) × 声の数、続けてサンプル(8bit unsigned、中心 0x80、3,996Hz)
set -e
cd "$(dirname "$0")/.."
OUT=build/voice
mkdir -p "$OUT"
n=0
for p in "fire:Fire!" "ahead:Enemy ahead!" "behind:Enemy behind!" "warning:Warning!"; do
  name=${p%%:*}
  text=${p#*:}
  flite -voice slt --setf duration_stretch=0.77 --setf int_f0_target_mean=270 --setf int_f0_target_stddev=45 -t "$text" -o "$OUT/$name.raw.wav"
  afconvert -f WAVE -d LEI16@3996 -c 1 "$OUT/$name.raw.wav" "$OUT/$name.wav"
done
flite -voice rms --setf duration_stretch=0.9 --setf int_f0_target_mean=80 -t "You will go no further!" -o "$OUT/king.raw.wav"
afconvert -f WAVE -d LEI16@4795 -c 1 "$OUT/king.raw.wav" "$OUT/king.wav"
i=0
for p in "kal:110:Wow!" "slt:300:Look at that!" "awb:95:Over there!" "rms:85:Ha ha ha!" "kal16:140:Come on!" "slt:240:Yay!" \
         "awb:120:Whoa!" "kal:130:Let's go!" "slt:330:Again!" "rms:100:Hey!" "kal16:170:Amazing!" "slt:280:Oh wow!" \
         "awb:105:Over here!" "kal:150:Ha ha!" "slt:260:So fast!" "rms:90:Yeah!"; do
  v=${p%%:*}; r=${p#*:}; f0=${r%%:*}; text=${r#*:}
  flite -voice $v --setf int_f0_target_mean=$f0 -t "$text" -o "$OUT/crowd$i.raw.wav"
  afconvert -f WAVE -d LEI16@3996 -c 1 "$OUT/crowd$i.raw.wav" "$OUT/crowd$i.wav"
  i=$((i + 1))
done
python3 - "$OUT" src/sound/voicemod.bin <<'PY'
import struct, sys, wave
names = ['fire', 'ahead', 'behind', 'warning', 'king']
voices = []
for n in names:
    w = wave.open('%s/%s.wav' % (sys.argv[1], n))
    k = w.getnframes()
    d = struct.unpack('<%dh' % k, w.readframes(k))
    m = max(abs(x) for x in d)
    th = m * 0.04
    i0 = next(i for i, x in enumerate(d) if abs(x) > th)
    i1 = k - next(i for i, x in enumerate(reversed(d)) if abs(x) > th)
    s = d[max(0, i0 - 8):i1 + 8]
    voices.append(bytes(max(1, min(255, int(round(128 + x * 127.0 / m)))) for x in s))   # 中心 0x80
lens = [len(v) for v in voices]                   # 鳴らすサンプル数(無音の印の分も数える)
# 走行音: 「ガタン」「ゴトン」の打撃(継ぎ目を車輪が 2 つずつ渡る)を合成し、打撃の間は無音の印(0, N)で空ける(データを置かない)。
#   打撃 = 減衰する金属の響き(基音と非整数倍の 2 つの倍音)+ 頭の短いノイズ。「ゴトン」は低く。1 周 0.6 秒(鳴らすと約 0.66 秒)
import math, random
SR = 3996
nz = random.Random(1115)
def hit(f0, n):
    o = []
    for i in range(n):
        t = i / SR
        e = math.exp(-t * 55.0)
        v = e * (math.sin(2 * math.pi * f0 * t) + 0.55 * math.sin(2 * math.pi * f0 * 2.76 * t) + 0.3 * math.sin(2 * math.pi * f0 * 5.4 * t))
        if i < 28: v += (nz.random() * 2 - 1) * 1.1 * (1 - i / 28)
        o.append(v * min(1.0, (n - i) / 24.0))     # 終わりは 0 へ寄せる(無音へつなぐ)
    return o
HN = 130
plan = [(0.000, 230), (0.075, 210), (0.300, 150), (0.375, 140)]   # (打つ時刻[秒], 基音[Hz])
mx = max(max(abs(x) for x in hit(f, HN)) for _, f in plan)
rail = bytearray(); outn = 0
def silence(n):
    global outn
    while n > 0:
        k = min(255, n); rail.extend((0, k)); outn += k; n -= k
for t, f in plan:
    silence(int(round(t * SR)) - outn)
    rail.extend(max(1, min(255, int(round(128 + x * 120.0 / mx)))) for x in hit(f, HN)); outn += HN
silence(int(round(0.600 * SR)) - outn)
rail.extend((0, 0))                               # くり返しの印
# 水の音(2 面の筏): 帯域を絞ったノイズの「ザッ」を、立ち上がりを丸めて減衰させ、短い無音の印をはさんでくり返す(「ザザザ」)
WN = 560
nw = random.Random(1116)
lo = hi = 0.0; za = []
for i in range(WN):
    x = nw.random() * 2 - 1
    lo += 0.55 * (x - lo); hi += 0.06 * (lo - hi)   # 高すぎる所と低い唸りを削る
    t = i / SR
    e = min(1.0, i / 100.0) * math.exp(-t * 11.0) * (0.8 + 0.2 * math.sin(2 * math.pi * 33 * t)) * min(1.0, (WN - i) / 60.0)
    za.append((lo - hi) * e)
m = max(abs(x) for x in za)
water = bytearray(max(1, min(255, int(round(128 + x * 110.0 / m)))) for x in za)
water.extend((0, 200, 0, 0))                      # 0.05 秒あけて、くり返す
wn = WN + 200
# ガヤ: モジュールの残りいっぱいの輪に重ねる(並びと強さは決まった乱数で、作り直しても同じになる)
import glob
rng = random.Random(20261115)
L = 0x4000 - (1 + 4 * (len(names) + 4)) - sum(len(v) for v in voices) - len(rail) - len(water) - 2
ring = [0.0] * L
files = sorted(glob.glob('%s/crowd*[0-9].wav' % sys.argv[1]), key=lambda f: int(f.split('crowd')[-1][:-4]))
for f in files:
    w = wave.open(f)
    k = w.getnframes()
    d = struct.unpack('<%dh' % k, w.readframes(k))
    g = (0.45 + 0.55 * rng.random()) / max(abs(x) for x in d)
    o = int(rng.random() * L)
    for i, x in enumerate(d):
        ring[(o + i) % L] += x * g
mean = sum(ring) / L
ring = [x - mean for x in ring]
lp = 0.0                                          # 高い所を少し丸める(遠くのざわめき)
for i in range(2 * L):
    lp += 0.6 * (ring[i % L] - lp)
    if i >= L: ring[i % L] = lp
m = max(abs(x) for x in ring)
voices.append(bytes(max(1, min(255, int(round(128 + x * 60.0 / m)))) for x in ring) + b'\0\0')   # 0, 0 = くり返しの印
names.append('crowd'); lens.append(L + 1)
voices.append(bytes(rail)); names.append('rail'); lens.append(outn + 1)
voices.append(b''); names.append('run'); lens.append(0x8000 | (outn + 1))   # 同じ走行音を長くくり返す(bit15。番地は走行音と同じ)
voices.append(bytes(water)); names.append('water'); lens.append(0x8000 | (wn + 1))   # 水の音も長くくり返す
out = bytearray([len(voices)]) + bytes(4 * len(voices))
for j, v in enumerate(voices):
    out[1 + 4 * j:5 + 4 * j] = struct.pack('<HH', 0x8000 + len(out) - (len(voices[j - 1]) if not v else 0), lens[j])
    out += v
if len(out) > 0x4000:
    sys.exit('gen_voice: 声のモジュールが %d バイトで 16KB を超えた' % len(out))
open(sys.argv[2], 'wb').write(out)
for n, v, k in zip(names, voices, lens):
    print('  %-8s %5d バイト %5d サンプル %.2f 秒%s' % (n, len(v), k & 0x7FFF, (k & 0x7FFF) / 3996, ' (長くくり返す)' if k & 0x8000 else ''))
print('gen_voice: %s %d バイト' % (sys.argv[2], len(out)))
PY
