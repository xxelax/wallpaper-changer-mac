# Рисует icon.png (1024, полностью непрозрачный квадрат — macOS 26+ сама скругляет) и icon.icns.
import os, subprocess, shutil
from PIL import Image, ImageDraw, ImageFilter
S = 1024
img = Image.new("RGB", (S, S))
top, bot = (28, 42, 92), (247, 150, 92)
px = img.load()
for y in range(S):
    t = y / (S - 1)
    t = t ** 1.3
    c = tuple(int(top[i] + (bot[i] - top[i]) * t) for i in range(3))
    for x in range(S):
        px[x, y] = c
d = ImageDraw.Draw(img)
# солнце с мягким свечением
glow = Image.new("L", (S, S), 0)
ImageDraw.Draw(glow).ellipse((330, 330, 694, 694), fill=180)
glow = glow.filter(ImageFilter.GaussianBlur(60))
img.paste((255, 214, 140), (0, 0), glow)
d = ImageDraw.Draw(img)
d.ellipse((400, 400, 624, 624), fill=(255, 236, 190))
# горы: дальний и ближний планы
d.polygon([(0, 700), (180, 520), (300, 610), (470, 430), (640, 620), (780, 500), (1024, 690), (1024, 1024), (0, 1024)], fill=(70, 60, 110))
d.polygon([(470, 430), (420, 485), (455, 475), (470, 500), (500, 470), (520, 480)], fill=(230, 225, 240))
d.polygon([(0, 820), (220, 640), (380, 760), (560, 600), (760, 790), (900, 700), (1024, 780), (1024, 1024), (0, 1024)], fill=(36, 30, 64))
img.save("icon.png")
iset = "icon.iconset"
shutil.rmtree(iset, ignore_errors=True); os.makedirs(iset)
for sz in (16, 32, 128, 256, 512):
    img.resize((sz, sz), Image.LANCZOS).save(f"{iset}/icon_{sz}x{sz}.png")
    img.resize((sz * 2, sz * 2), Image.LANCZOS).save(f"{iset}/icon_{sz}x{sz}@2x.png")
subprocess.run(["iconutil", "-c", "icns", iset, "-o", "icon.icns"], check=True)
shutil.rmtree(iset)
print("ok")
