#!/usr/bin/env python3
"""Compare two images of the same size (Phase 5, P5.2). Needs Pillow.

    compare-images.py A.png B.png [--min-structure 0.9]

Prints three figures:
  identical   whether the decoded pixels are exactly equal
  psnr_db     peak signal-to-noise ratio over all pixels (higher is closer)
  structure   Pearson correlation of the two images reduced to 32x32 grey
              thumbnails: 1.0 means the same layout of light and dark, near
              0 means unrelated pictures. This is the perceptual figure.

Exit status 0 when structure >= the minimum, 1 otherwise.
"""
import math
import sys

from PIL import Image, ImageChops, ImageStat


def structure(a, b):
    ta = list(a.convert("L").resize((32, 32), Image.LANCZOS).getdata())
    tb = list(b.convert("L").resize((32, 32), Image.LANCZOS).getdata())
    ma, mb = sum(ta) / len(ta), sum(tb) / len(tb)
    cov = sum((x - ma) * (y - mb) for x, y in zip(ta, tb))
    va = sum((x - ma) ** 2 for x in ta)
    vb = sum((y - mb) ** 2 for y in tb)
    return cov / math.sqrt(va * vb) if va and vb else (1.0 if ta == tb else 0.0)


def main(argv):
    args = [a for a in argv if not a.startswith("--")]
    minimum = 0.9
    if "--min-structure" in argv:
        minimum = float(argv[argv.index("--min-structure") + 1])
        args.remove(argv[argv.index("--min-structure") + 1])
    if len(args) != 2:
        print(__doc__, file=sys.stderr)
        return 2
    a = Image.open(args[0]).convert("RGB")
    b = Image.open(args[1]).convert("RGB")
    if a.size != b.size:
        print(f"sizes differ: {a.size} vs {b.size}")
        return 1
    diff = ImageChops.difference(a, b)
    mse = sum(ImageStat.Stat(diff).sum2) / (a.size[0] * a.size[1] * 3)
    psnr = float("inf") if mse == 0 else 10 * math.log10(255 * 255 / mse)
    s = structure(a, b)
    print(f"identical={'yes' if mse == 0 else 'no'}")
    print(f"psnr_db={psnr:.2f}")
    print(f"structure={s:.4f}")
    print(f"minimum_structure={minimum}")
    return 0 if s >= minimum else 1


if __name__ == "__main__":
    sys.exit(main(sys.argv[1:]))
