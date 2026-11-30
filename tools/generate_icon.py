from pathlib import Path

from PIL import Image, ImageDraw


root = Path(__file__).resolve().parents[1]
canvas = Image.new("RGBA", (512, 512))
draw = ImageDraw.Draw(canvas)
draw.rounded_rectangle((25, 25, 487, 487), radius=112, fill="#00685B")
draw.arc((125, 126, 387, 388), 0, 302, fill="#ABF2DF", width=25)
draw.line(((190, 256), (238, 306), (337, 201)), fill="white", width=31, joint="curve")
for x, y in ((190, 256), (337, 201)):
    draw.ellipse((x - 15, y - 15, x + 15, y + 15), fill="white")

android = root / "android" / "app" / "src" / "main" / "res"
for density, size in (("mdpi", 48), ("hdpi", 72), ("xhdpi", 96), ("xxhdpi", 144), ("xxxhdpi", 192)):
    canvas.resize((size, size), Image.Resampling.LANCZOS).save(android / f"mipmap-{density}" / "ic_launcher.png")

icon = root / "windows" / "runner" / "resources" / "app_icon.ico"
canvas.save(icon, sizes=[(size, size) for size in (16, 24, 32, 48, 64, 128, 256)])
