# Car artwork

`gen.py` writes `spark.svg` (Chevrolet Spark M300, 3/4 front, traced from a reference photo crop 960×620;
outlines are Catmull-Rom splines, so no sharp corners). `shot.js` renders it with Playwright at 2× to
`spark.png` (transparent) → copy to `assets/car/spark.png`.

    python3 gen.py && node shot.js spark.svg   # shot.js also expects crop.png for the overlay check

## Photo-based asset (current)

`assets/car/spark.png` is now made from the photo cut-out `spark_photo.png`:

```
python3 photo.py spark_photo.png ../../assets/car/spark.png
```

The SVG pipeline above (gen.py / shot.js) is kept for reference.
