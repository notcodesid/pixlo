"""Render Pixlo's 9:16 Clean Geometry Study with Pillow, NumPy and FFmpeg."""

import argparse
from math import cos, pi, sin, sqrt
from pathlib import Path
from subprocess import DEVNULL, PIPE, Popen, run
from tempfile import NamedTemporaryFile
from urllib.request import urlretrieve
import wave

import numpy as np
from PIL import Image, ImageDraw, ImageFont


WIDTH, HEIGHT, FPS = 1080, 1920, 24
LEFT, TOP, W, H = 48, 84, 984, 1752
SCENE = 150
FRAMES = SCENE * 3 + 90
BEAT = 60 / 96
INK, PAPER, BLUE = "#1d1d1f", "#f7f6f2", "#0031e2"
READY = (100, 245, 156)
LOGO = Path(__file__).resolve().parents[1] / (
    "iOS/CoachCamera/Resources/Assets.xcassets/Logo.imageset/Logo.png"
)
STOCK = (
    ("4170", "videos/4170/4170-1080.mp4", 0.625),
    ("1221", "videos/1221/1221-1080.mp4", 0.75),
    ("101385", "6uwj6s3kyy6c37ies2nj09sqjecf", 0.625),
)
FFMPEG = ["ffmpeg", "-hide_banner", "-loglevel", "error", "-nostdin"]


def ease(a, b, t):
    q = max(0, min(1, (t - a) / (b - a)))
    return q * q * (3 - 2 * q)


def draw_line(draw, points, alpha=218, rgb=(255, 255, 255), width=2):
    draw.line(points, fill=(11, 17, 24, int(alpha * 0.40)), width=width + 4)
    draw.line(points, fill=(*rgb, int(alpha)), width=width)


def point(draw, x, y, age):
    opacity = ease(0, 0.24, age)
    if not opacity:
        return
    radius = 11 + 15 * (1 - opacity)
    draw.ellipse((x - radius, y - radius, x + radius, y + radius),
                 outline=(*READY, int(220 * opacity)), width=2)
    draw.ellipse((x - 3, y - 3, x + 3, y + 3), fill=(*READY, int(255 * opacity)))


def thirds(draw, t):
    for i in range(2):
        f = (i + 1) / 3
        x, y = W * f, H * f
        v = ease(0.30 + i * 0.15, 1.85 + i * 0.15, t)
        h = ease(0.65 + i * 0.17, 2.20 + i * 0.17, t)
        if v:
            draw_line(draw, [(x, 0), (x, H * v)] if i == 0 else [(x, H), (x, H * (1-v))])
        if h:
            draw_line(draw, [(0, y), (W * h, y)] if i == 0 else [(W, y), (W * (1-h), y)])
    point(draw, W / 3, H / 3, t - 2.5)


def spiral(draw, t):
    # Hand-keyed center follows the portrait as she turns and approaches camera.
    source_t = t + STOCK[1][2]
    times = [0.75, 1, 2, 3, 4, 5, 5.375, 5.75, 6.125, 6.5, 7]
    x = W * np.interp(source_t, times, [.47, .48, .48, .53, .55, .59, .57, .53, .54, .50, .39])
    y = H * np.interp(source_t, times, [.36, .35, .33, .28, .24, .19, .17, .17, .18, .165, .07])
    progress = ease(0.32, 2.75, t)
    if progress:
        phi = (1 + sqrt(5)) / 2
        samples = np.linspace(0, progress * 3.7 * pi, max(2, round(380 * progress)))
        points = []
        for step in samples:
            radius = 720 * phi ** (-step / (pi / 2))
            angle = 1.08 + step
            points.append((x + radius * cos(angle), y + radius * sin(angle)))
        draw_line(draw, points, alpha=240, width=3)
    point(draw, x, y, t - 3.125)


def horizon(draw, t):
    y = H * 0.53
    reveal = ease(0.30, 2.25, t)
    tilt = (1 - ease(1.25, 3.75, t)) * 72
    lock = ease(3.55, 3.9, t)
    half = (W / 2 - 35) * reveal
    left, right = W / 2 - half, W / 2 + half
    rise = tilt * reveal / 2
    rgb = tuple(round(255 + (v - 255) * lock) for v in READY)
    if reveal:
        draw_line(draw, [(left, y + rise), (right, y - rise)], rgb=rgb, width=3)
        for x, dy in [(left, rise), (right, -rise), (W / 2, 0)]:
            draw_line(draw, [(x, y + dy - 13), (x, y + dy + 13)], rgb=rgb)
    point(draw, W / 2, y, t - 3.75)


def base_frame():
    sheet = Image.new("RGB", (WIDTH, HEIGHT), PAPER)
    draw = ImageDraw.Draw(sheet)
    for x, dx in [(LEFT, -1), (LEFT + W, 1)]:
        for y, dy in [(TOP, -1), (TOP + H, 1)]:
            draw.line([(x + dx * 8, y), (x + dx * 23, y)], fill=INK, width=2)
            draw.line([(x, y + dy * 8), (x, y + dy * 23)], fill=INK, width=2)
    return sheet


def clip_frames(src, start, guide, sheet):
    filt = (
        f"fps={FPS},scale={W}:{H}:force_original_aspect_ratio=increase:force_divisible_by=2,"
        f"crop={W}:{H},setsar=1,eq=brightness=-0.025:saturation=0.88"
    )
    with Popen(
        [*FFMPEG, "-ss", str(start), "-threads", "2", "-i", str(src), "-an",
         "-filter_threads", "1", "-vf", filt, "-frames:v", str(SCENE),
         "-pix_fmt", "rgb24", "-f", "rawvideo", "pipe:1"], stdout=PIPE,
    ) as decoder:
        for frame in range(SCENE):
            raw = decoder.stdout.read(W * H * 3)
            if len(raw) != W * H * 3:
                raise RuntimeError(f"{src.name} ended before frame {frame + 1}")
            photo = Image.frombytes("RGB", (W, H), raw)
            photo.load()
            t = frame / FPS
            guide(ImageDraw.Draw(photo, "RGBA"), t)
            if guide is thirds and t < 0.34:
                photo = Image.blend(Image.new("RGB", (W, H), PAPER), photo, ease(0, .34, t))
            canvas = sheet.copy()
            canvas.paste(photo, (LEFT, TOP))
            yield canvas
        if decoder.wait():
            raise RuntimeError(f"Could not decode {src}")


def end_frames(font_path):
    logo = Image.open(LOGO).convert("RGB")
    ink = Image.new("RGB", logo.size, PAPER)
    # Map the source's white matte to the card while retaining its blue camera mark.
    logo = Image.composite(logo, ink, logo.getchannel("R").point(lambda v: 255 - v))
    logo.thumbnail((256, 180), Image.Resampling.LANCZOS)
    font = ImageFont.truetype(font_path, 126)
    for frame in range(FRAMES - SCENE * 3):
        t = frame / FPS
        card = base_frame()
        draw = ImageDraw.Draw(card)
        opacity = ease(0.04, .60, t)
        y = 834 + round(19 * (1 - opacity))
        card.paste(Image.blend(Image.new("RGB", logo.size, PAPER), logo, opacity),
                   ((WIDTH - logo.width) // 2, y - logo.height // 2))
        type_opacity = ease(.23, .82, t)
        text_color = tuple(round(a + (b - a) * type_opacity)
                           for a, b in zip((247, 246, 242), (29, 29, 31)))
        draw.text((WIDTH // 2, 1028 + 11 * (1 - type_opacity)), "Pixlo",
                  font=font, fill=text_color, anchor="mm")
        p = ease(.58, 1.3, t)
        if p:
            draw.line((540 - 30 * p, 1150, 540 + 30 * p, 1150), fill=BLUE, width=3)
        yield card


def write_score(path):
    rate = 48_000
    count = round(FRAMES / FPS * rate)
    stereo = np.zeros((count, 2))
    rng = np.random.default_rng(97)

    def add(start, sound, volume, pan=0):
        first = round(start * rate)
        size = min(len(sound), count - first)
        if size > 0:
            stereo[first:first + size] += (sound[:size, None] * volume
                                           * np.array([1 - pan, 1 + pan]))

    def time(seconds):
        return np.arange(round(seconds * rate)) / rate

    t = time(.35)
    kick = np.sin(2*pi*(47*t + 1.36*(1 - np.exp(-42*t)))) * np.exp(-13*t)
    t = time(.105)
    rim = (.54*np.sin(2*pi*854*t) + .27*np.sin(2*pi*1777*t)
           + .28*rng.normal(size=len(t))) * np.exp(-59*t)
    t = time(.09)
    hat = np.diff(rng.normal(size=len(t) + 1)) * np.exp(-51*t) * .40
    t = time(.52)
    bass = (np.sin(2*pi*55*t) + .2*np.sin(2*pi*110*t)) * np.exp(-7*t) * np.minimum(t*185, 1)

    for beat in range(30):
        now = beat * BEAT
        if beat % 4 in (0, 2) or beat % 10 == 0:
            add(now, kick, .37)
            add(now, bass, .13)
        if beat % 4 in (1, 3):
            add(now, rim, .19, -.16)
        add(now + BEAT / 2, hat, .13, .3)
        if beat % 4 == 3:
            add(now + BEAT * .76, hat, .087, -.30)
        if beat % 10 in (0, 3, 7):
            f = (220, 261.626, 329.628)[(beat % 10) // 3]
            t = time(.85)
            pluck = np.sin(2*pi*f*t) + .25*np.sin(2*pi*2*f*t)
            add(now + .035, pluck * np.exp(-6*t) * np.minimum(t*270, 1), .095, -.20)

    t = time(2.9)
    for i, f in enumerate([110, 164.814, 220, 329.628]):
        tone = np.sin(2*pi*f*t) * np.exp(-2.4*t) * np.minimum(t*235, 1)
        add(30*BEAT + i*.067, tone, .107, -.24 + i*.16)
    add(30*BEAT, kick, .34)
    stereo *= np.minimum(np.arange(count) / (rate * .13), 1)[:, None]
    stereo *= np.minimum(np.arange(count)[::-1] / (rate * .65), 1)[:, None]
    with wave.open(str(path), "wb") as wav:
        wav.setparams((2, 2, rate, 0, "NONE", "not compressed"))
        wav.writeframes((np.clip(stereo, -1, 1) * 32767).astype("<i2").tobytes())


def render(out, font):
    out.mkdir(parents=True, exist_ok=True)
    assets = []
    for clip_id, reference, _ in STOCK:
        path = out / f"source-{clip_id}.mp4"
        if not path.exists():
            partial = path.with_suffix(".part")
            urlretrieve(f"https://assets.mixkit.co/{reference}", partial)
            partial.replace(path)
        assets.append(path)

    score = out / "score.wav"
    video = out / "pixlo-v3-geometry.mp4"
    write_score(score)
    sheet = base_frame()
    with NamedTemporaryFile(dir=out, prefix=f".{video.stem}-", suffix=".partial.mp4",
                            delete=False) as temp:
        partial = Path(temp.name)
    try:
        with Popen(
            [*FFMPEG, "-y", "-f", "rawvideo", "-pix_fmt", "rgb24", "-s", f"{WIDTH}x{HEIGHT}",
             "-r", str(FPS), "-i", "pipe:0", "-i", str(score), "-c:v", "libx264",
             "-threads", "2", "-preset", "fast", "-crf", "17", "-vf", "setsar=1", "-pix_fmt", "yuv420p",
             "-c:a", "aac", "-b:a", "192k", "-movflags", "+faststart", str(partial)],
            stdin=PIPE, stdout=DEVNULL,
        ) as encoder:
            for path, (_, _, start), guide in zip(assets, STOCK, (thirds, spiral, horizon)):
                for frame in clip_frames(path, start, guide, sheet):
                    encoder.stdin.write(frame.tobytes())
            for frame in end_frames(font):
                encoder.stdin.write(frame.tobytes())
            encoder.stdin.close()
            if encoder.wait():
                raise RuntimeError(f"Could not encode {video}")

        for name, timestamp in [("01-thirds", 3.5), ("02-spiral", 10.875), ("03-horizon", 17.2)]:
            run([*FFMPEG, "-y", "-ss", str(timestamp), "-i", str(partial), "-frames:v", "1",
                 "-threads", "1", str(out / f"{name}.png")], check=True)
        partial.replace(video)
    finally:
        partial.unlink(missing_ok=True)
    print(video)


if __name__ == "__main__":
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("output", type=Path)
    parser.add_argument("--font", default="LiberationSans-Bold.ttf")
    options = parser.parse_args()
    render(options.output.resolve(), options.font)
