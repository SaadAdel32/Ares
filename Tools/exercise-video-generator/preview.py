import sys
from PIL import Image, ImageDraw
from rig import Canvas, W, H
from exercises import EXERCISES
names = list(EXERCISES)
if len(sys.argv) > 1:
    names = names[int(sys.argv[1]):int(sys.argv[2])]
tw, th = 320, 180
cols = 2
phases = [0.0, 0.5]
sheet = Image.new('RGB', (tw * len(phases) * cols, (th + 18) * ((len(names) + cols - 1) // cols)), 'white')
d = ImageDraw.Draw(sheet)
for k, n in enumerate(names):
    f, dur = EXERCISES[n]
    for i, ph in enumerate(phases):
        c = Canvas(); f(ph, c)
        im = c.image().resize((tw, th), Image.LANCZOS)
        x = (k % cols) * tw * len(phases) + i * tw; y = (k // cols) * (th + 18)
        sheet.paste(im, (x, y + 18))
    d.text(((k % cols) * tw * len(phases) + 4, (k // cols) * (th + 18) + 3), n, fill='black')
sheet.save(sys.argv[3] if len(sys.argv) > 3 else '/tmp/sheet.png')
print(len(names))
