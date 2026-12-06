# Renders the Halyard mark (a mast with a pennant hoisted to the top) to
# build/icon.png and build/icon.ico. Run: python3 build/make-icon.py
from PIL import Image, ImageDraw
import os
S = 1024
img = Image.new("RGBA", (S, S), (0, 0, 0, 0))
d = ImageDraw.Draw(img)
d.rounded_rectangle([40, 40, S - 40, S - 40], radius=200, fill=(31, 78, 121, 255))
white = (243, 245, 246, 255)
mx = 400
d.rectangle([mx - 22, 210, mx + 22, 820], fill=white)            # mast
d.rectangle([250, 800, 700, 844], fill=white)                    # deck line
d.polygon([(mx + 22, 220), (mx + 22, 460), (780, 340)], fill=white)  # pennant
d.line([(mx + 22, 470), (640, 800)], fill=white, width=14)         # halyard
here = os.path.dirname(os.path.abspath(__file__))
big = img.resize((512, 512), Image.LANCZOS)
big.save(os.path.join(here, "icon.png"))
img.save(os.path.join(here, "icon.ico"), sizes=[(16, 16), (24, 24), (32, 32), (48, 48), (64, 64), (128, 128), (256, 256)])
