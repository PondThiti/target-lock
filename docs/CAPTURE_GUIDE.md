# Data Capture & Annotation Guide (M1)

Target: **200–500 labelled images** across `bottle`, `cup`, and `cell phone`,
including **~10% empty backgrounds** (hard negatives), captured across at least
**8–12 distinct capture sessions** so session-level 70/15/15 splitting has clean
coverage in train, val, and test.

## 1. Shot List per Class
Aim for balanced object instances (~100–160 instances per class) across varied
real-world conditions matching the live webcam HUD demo.

| Category | Target Images | What to Capture |
| --- | --- | --- |
| `bottle` | 60–140 | Plastic water bottles, insulated flasks, glass bottles; clear & opaque; upright, tilted, lying flat; capped & uncapped |
| `cup` | 60–140 | Ceramic mugs, paper coffee cups, tumblers, clear glasses; handle visible & hidden; empty & filled |
| `cell phone` | 60–140 | Screen on & screen off, dark/bright cases, front/back/side views, held in hand, resting flat or on a stand |
| Multi-object frames | 40–100 | 2–3 target classes together on a desk/table, mild overlap/occlusion, mixed scales (one close, one far) |
| Empty backgrounds (~10%) | 20–50 | Desks, keyboards, laptops, notebooks, chairs, hands, walls, rooms with **zero** bottles, cups, or cell phones |

### Required Variation Checklist (Spread Across Sessions)
- **Lighting**: natural window daylight, warm indoor lamp, overhead fluorescent,
  dim/low-light, mild backlight/glare on bottles & phone screens.
- **Distance**: close-up (~0.3–0.5 m), medium webcam distance (~0.7–1.2 m),
  far (~1.5–2.5 m).
- **Angles**: eye-level webcam view, high-angle desk view, low-angle, rotated.
- **Backgrounds**: clean plain wall/desk + cluttered desk (cables, books,
  monitor, hands).
- **Occlusion**: partially behind another object, held by a hand, partially
  cropped at frame edge (only label visible portion).

## 2. Filename Convention & Session-Level Splitting
Rename photos **before** uploading to Label Studio using:

```text
<session>_<number>.jpg
```

Examples:
- `deskA_001.jpg`, `deskA_002.jpg`, ..., `deskA_030.jpg`
- `labLight_001.jpg`, `dormDim_001.jpg`, `cafeTable_001.jpg`, `bgEmpty1_001.jpg`

Rules:
- One **capture session** = one continuous photo shoot at one location/table/
  lighting setup (recommended: 20–40 photos per session, **>= 8–12 sessions**).
- Do **not** use underscores inside `<session>` (use camelCase or digits like
  `deskA`, `room2Night`).
- Label Studio may prepend an 8-hex ID on export (`a1b2c3d4-deskA_001.jpg`);
  `training/split.py` strips that prefix automatically and recovers `deskA`.

### Why Session-Level Splitting Matters
Photos taken seconds apart in the same session share identical lighting,
background clutter, and object appearance. Randomly splitting individual images
leaks near-identical frames from training into validation/test, inflating mAP
and hiding real generalization failures when the camera moves during the live
demo. Grouping strictly by session and verifying with `dHash` perceptual hashing
(`training/split.py`) prevents data leakage.

## 3. Label Studio Annotation Standard
1. Configure exact class labels (lowercase, exact spelling):
   - `bottle`
   - `cup`
   - `cell phone`
2. **Tight bounding boxes**: box edges must tightly touch the outermost visible
   pixels of the object (include mug handles and bottle caps; avoid loose
   background padding).
3. **Partial occlusion**: draw the box around the **visible** part only; do not
   guess hidden boundaries. Skip tiny background specks (<15 px) that are
   unrecognizable.
4. **Label every visible instance**: never leave a visible bottle, cup, or phone
   unlabelled in a frame—unlabelled objects penalize the detector as false
   positives during training and evaluation.
5. **Empty backgrounds (~10%)**: keep them in the dataset and submit with **zero
   boxes** (do not delete them). They teach the model not to hallucinate targets
   on empty desks and hands.
6. **Export**: choose **Export -> YOLO** in Label Studio and extract `images/`,
   `labels/`, and `classes.txt` into `dataset/raw/`.
