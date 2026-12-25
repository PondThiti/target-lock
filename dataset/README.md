# Dataset Directory Guide (M1)

This folder holds raw Label Studio exports (`dataset/raw/`) and the generated
session-level train/val/test splits (`dataset/splits/` + `dataset/data.yaml`).
Raw images, splits, and `data.yaml` are gitignored—never commit dataset files.

For photography rules, shot counts, and annotation standards, see
[docs/CAPTURE_GUIDE.md](../docs/CAPTURE_GUIDE.md).

## Canonical Classes
| Dataset ID | Class Name | COCO ID |
| --- | --- | --- |
| `0` | `bottle` | `39` |
| `1` | `cup` | `41` |
| `2` | `cell phone` | `67` |

## 1. Export from Label Studio into `dataset/raw/`
1. Label 200–500 images (including ~10% empty backgrounds) using exact class
   names: `bottle`, `cup`, `cell phone`.
2. In Label Studio, click **Export -> YOLO** and extract the archive into
   `dataset/raw/`.
3. Expected structure (flat folders are also supported):
   ```text
   dataset/raw/
   ├── images/        # e.g., deskA_001.jpg or a1b2c3d4-deskA_001.jpg
   ├── labels/        # matching .txt files (empty or omitted for backgrounds)
   └── classes.txt    # exported class names (one per line)
   ```

## 2. Run Session-Level Split (`training/split.py`)
```bash
python training/split.py --raw dataset/raw --out dataset/splits --yaml dataset/data.yaml --seed 42 --ratios 0.70 0.15 0.15 --phash-threshold 6
```

### What `training/split.py` Does
- **Session extraction**: strips optional Label Studio 8-hex prefix
  (`a1b2c3d4-sess01_001.jpg` -> `sess01`) and groups strictly by session prefix
  before `_`.
- **Leakage-free split**: assigns whole sessions (never single images) into
  `70% train / 15% val / 15% test` with deterministic `seed=42`.
- **Class remapping**: reads `classes.txt` (case-insensitive) and remaps labels
  to canonical order `0=bottle, 1=cup, 2=cell phone`.
- **Empty backgrounds**: preserves images with empty or missing `.txt` by
  writing an empty `.txt` file in the target split.
- **Outputs**:
  - `dataset/splits/{train,val,test}/{images,labels}`
  - `dataset/data.yaml` (Ultralytics config pointing to `splits/*/images`)
  - `dataset/splits/split_manifest.json` (counts, session lists, and dHash
    cross-split near-duplicate leakage report)
