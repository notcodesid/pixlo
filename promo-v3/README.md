# Pixlo — Clean Geometry Study (Version 3)

A 22.5-second, 9:16 promo with no text over the footage. Glass towers, an outdoor portrait, and a reflected skyline illustrate thirds, the golden spiral, and the level horizon. The three cuts land on a 96 BPM percussion score generated for this edit. The last card uses Pixlo's checked-in camera mark and brand blue.

## Re-render

With Python 3.10+, FFmpeg with libx264/AAC, and Liberation Sans Bold installed, run from the repository root:

```sh
python -m pip install -r promo-v3/requirements.txt
python promo-v3/render.py ../pixlo-out
```

Use `--font /path/to/bold.ttf` to override the end-card typeface. The script caches the stock downloads in the output directory and produces a 1080×1920 H.264/AAC MP4, three guide stills, and the original stereo score. The camera guides are motion graphics based on Pixlo's composition and alignment behavior, not recordings of the app UI.

## Footage and licensing

All footage is individually listed under the [Mixkit Stock Video Free License](https://mixkit.co/license/#videoFree), which allows use in commercial projects. The source clips are not redistributed with the repo. The sound is synthesized in `render.py` without external samples.

| Guide | Footage |
| --- | --- |
| Rule of thirds | [Corporate and business buildings in the city](https://mixkit.co/free-stock-video/corporate-and-business-buildings-in-the-city-4170/) |
| Golden spiral | [A young woman's portrait at the beach](https://mixkit.co/free-stock-video/a-young-womans-portrait-at-the-beach-1221/) |
| Horizon | [Modern office buildings reflecting on a lake](https://mixkit.co/free-stock-video/modern-office-buildings-reflecting-on-a-lake-101385/) |
