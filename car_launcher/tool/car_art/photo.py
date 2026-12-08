"""Turns the Spark photo cut-out (spark_photo.png, 603 x 360, transparent) into the launcher asset.

  python3 photo.py spark_photo.png ../../assets/car/spark.png

Steps: crop to the car, 3x Lanczos upscale + unsharp mask, 1 px alpha erosion (removes the light
studio fringe that shows on the dark UI), slightly deeper mid-tones (glass/tyres read better on
dark glass panels while the white body stays white), placed on a 1920 x 1120 canvas
(= design box 960 x 560 used by CarSilhouette).
"""
import sys

import numpy as np
from PIL import Image, ImageFilter

W, H = 1920, 1120
CAR_W = 1800
TOP = 24

src = Image.open(sys.argv[1]).convert("RGBA")
src = src.crop(src.getchannel("A").getbbox())
scale = CAR_W / src.width
car = src.resize((CAR_W, round(src.height * scale)), Image.LANCZOS)

rgb = car.convert("RGB").filter(ImageFilter.UnsharpMask(radius=2.2, percent=70, threshold=2))
alpha = car.getchannel("A").filter(ImageFilter.MinFilter(3)).filter(ImageFilter.GaussianBlur(0.8))

a = np.asarray(rgb).astype(np.float32) / 255.0
lum = 0.2126 * a[..., 0] + 0.7152 * a[..., 1] + 0.0722 * a[..., 2]
# Mid-tone curve on luminance: whites (>0.9) stay, greys get ~12 % deeper.
target = np.where(lum > 0.9, lum, lum ** 1.18)
k = np.divide(target, lum, out=np.ones_like(lum), where=lum > 1e-4)
a = np.clip(a * k[..., None], 0, 1)
# A touch more contrast around the middle.
a = np.clip((a - 0.5) * 1.06 + 0.5, 0, 1)

out_car = Image.fromarray((a * 255).astype(np.uint8), "RGB")
out_car.putalpha(alpha)

canvas = Image.new("RGBA", (W, H), (0, 0, 0, 0))
canvas.alpha_composite(out_car, ((W - CAR_W) // 2, TOP))
canvas.save(sys.argv[2], optimize=True)
print("car box on canvas:", (W - CAR_W) // 2, TOP, (W + CAR_W) // 2, TOP + out_car.height, "scale", round(scale, 4))
