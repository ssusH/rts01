from __future__ import annotations

from pathlib import Path
import math
import re

import numpy as np
from PIL import Image, ImageFilter
from scipy import ndimage


ROOT = Path(__file__).resolve().parents[1]
OUT_DIR = ROOT / "assets" / "SceneObjects"

SOURCES = {
    "sheet1": Path("/Users/ly/Downloads/089C4F0B-0842-4875-9F0E-C6739CAED3C0.PNG"),
    "sheet2": Path("/Users/ly/Downloads/42658E61-4BBD-4AC8-8786-07BB829F6F9D.PNG"),
    "sheet3": Path("/Users/ly/Downloads/0C3CE89A-8C72-4503-950C-8489F0498828.PNG"),
}


def slug_name(name: str) -> str:
    name = re.sub(r"[\\/:*?\"<>|]+", "_", name.strip())
    name = re.sub(r"\s+", "", name)
    return name


def box_grid(xs: list[tuple[int, int]], ys: list[tuple[int, int]]) -> list[tuple[int, int, int, int]]:
    return [(x0, y0, x1, y1) for y0, y1 in ys for x0, x1 in xs]


def remove_small_components(mask: np.ndarray, min_area: int) -> np.ndarray:
    labels, count = ndimage.label(mask)
    if count == 0:
        return mask
    sizes = np.bincount(labels.ravel())
    keep = sizes >= min_area
    keep[0] = False
    return keep[labels]


def remove_border_components(mask: np.ndarray) -> np.ndarray:
    labels, count = ndimage.label(mask)
    if count == 0:
        return mask
    border_labels = np.unique(
        np.concatenate([labels[0, :], labels[-1, :], labels[:, 0], labels[:, -1]])
    )
    drop = np.zeros(count + 1, dtype=bool)
    drop[border_labels] = True
    return mask & ~drop[labels]


def make_alpha(crop: Image.Image) -> Image.Image:
    arr = np.asarray(crop.convert("RGB")).astype(np.float32)
    h, w, _ = arr.shape
    frame = max(6, min(h, w) // 16)
    edge = np.concatenate(
        [
            arr[:frame].reshape(-1, 3),
            arr[-frame:].reshape(-1, 3),
            arr[:, :frame].reshape(-1, 3),
            arr[:, -frame:].reshape(-1, 3),
        ],
        axis=0,
    )
    bg = np.median(edge, axis=0)
    lum = arr.mean(axis=2)
    bg_lum = float(bg.mean())
    color_dist = np.linalg.norm(arr - bg, axis=2)
    sat = arr.max(axis=2) - arr.min(axis=2)

    raw = (color_dist > 22.0) | (lum < bg_lum - 18.0) | (sat > 22.0)
    raw[[0, -1], :] = False
    raw[:, [0, -1]] = False
    raw = remove_border_components(raw)
    raw = remove_small_components(raw, 14)
    raw = ndimage.binary_closing(raw, structure=np.ones((3, 3)), iterations=1)
    raw = remove_border_components(raw)
    raw = ndimage.binary_fill_holes(raw)
    raw = ndimage.binary_dilation(raw, structure=np.ones((3, 3)), iterations=1)
    raw = remove_small_components(raw, 18)

    alpha_arr = ndimage.gaussian_filter(raw.astype(np.float32), sigma=0.85) * 255.0

    # Closing/filling can occasionally pull in neutral paper texture inside
    # sparse props. Knock out pixels that still match the local background.
    bg_like = (color_dist < 18.0) & (np.abs(lum - bg_lum) < 15.0) & (sat < 14.0)
    alpha_arr[bg_like] = 0.0
    alpha_arr = np.clip(alpha_arr, 0, 255).astype(np.uint8)
    return Image.fromarray(alpha_arr, "L")


def trim_to_alpha(image: Image.Image, threshold: int = 8) -> Image.Image:
    alpha = np.asarray(image.getchannel("A"))
    ys, xs = np.where(alpha > threshold)
    if len(xs) == 0:
        return image
    pad = 4
    x0 = max(0, int(xs.min()) - pad)
    y0 = max(0, int(ys.min()) - pad)
    x1 = min(image.width, int(xs.max()) + pad + 1)
    y1 = min(image.height, int(ys.max()) + pad + 1)
    return image.crop((x0, y0, x1, y1))


def fit_center(image: Image.Image, canvas: tuple[int, int]) -> Image.Image:
    target_w, target_h = canvas
    margin = max(4, min(target_w, target_h) // 12)
    max_w = target_w - margin * 2
    max_h = target_h - margin * 2
    scale = min(max_w / image.width, max_h / image.height, 1.0)
    new_size = (
        max(1, int(round(image.width * scale))),
        max(1, int(round(image.height * scale))),
    )
    if new_size != image.size:
        image = image.resize(new_size, Image.Resampling.LANCZOS)
    out = Image.new("RGBA", canvas, (0, 0, 0, 0))
    out.alpha_composite(image, ((target_w - image.width) // 2, (target_h - image.height) // 2))
    return out


def checkerboard(image: Image.Image, tile: int = 8) -> Image.Image:
    bg = Image.new("RGBA", image.size, (0, 0, 0, 0))
    arr = np.zeros((image.height, image.width, 4), dtype=np.uint8)
    for y in range(image.height):
        for x in range(image.width):
            c = 210 if ((x // tile) + (y // tile)) % 2 == 0 else 160
            arr[y, x] = (c, c, c, 255)
    bg = Image.fromarray(arr, "RGBA")
    bg.alpha_composite(image)
    return bg


def contact_sheet(paths: list[Path], out_path: Path) -> None:
    thumbs = [checkerboard(Image.open(path).convert("RGBA")).resize((96, 96), Image.Resampling.NEAREST) for path in paths]
    cols = 10
    rows = math.ceil(len(thumbs) / cols)
    sheet = Image.new("RGB", (cols * 96, rows * 96), (45, 45, 45))
    for index, thumb in enumerate(thumbs):
        sheet.paste(thumb.convert("RGB"), ((index % cols) * 96, (index // cols) * 96))
    sheet.save(out_path)


ITEMS: list[dict] = []


def add_items(source: str, names: list[str], boxes: list[tuple[int, int, int, int]], sizes: dict[str, tuple[int, int]] | None = None) -> None:
    sizes = sizes or {}
    for name, box in zip(names, boxes):
        ITEMS.append(
            {
                "source": source,
                "name": name,
                "box": box,
                "canvas": sizes.get(name, (64, 64)),
            }
        )


sheet1_xs = [(45, 220), (260, 455), (495, 690), (720, 900), (920, 1090)]
sheet1_ys = [(80, 285), (350, 545), (590, 790), (835, 1065), (1085, 1295)]
sheet1_names = [
    "陶罐堆",
    "木箱行囊",
    "竹篮簸箕",
    "酒坛陶罐",
    "石灯笼",
    "简易火盆",
    "供烛香炉",
    "祭香炉",
    "骷髅骨堆",
    "旧书卷轴",
    "木水桶",
    "石井",
    "尖刺栅栏",
    "木板手推车",
    "镇邪木碑",
    "无名墓碑",
    "十字木桩",
    "符布晾架",
    "供桌茶具",
    "祭烛木柜",
    "破木堆",
    "石块堆",
    "捆绑木柴",
    "福字香箱",
    "铜钱包袱",
]
sheet1_boxes = box_grid(sheet1_xs, sheet1_ys)
sheet1_boxes[20] = (30, 1100, 250, 1295)
sheet1_boxes[22] = (480, 1100, 700, 1295)
sheet1_boxes[23] = (660, 1120, 900, 1295)
sheet1_boxes[24] = (900, 1120, 1090, 1305)

add_items(
    "sheet1",
    sheet1_names,
    sheet1_boxes,
    {
        "符布晾架": (128, 64),
        "供桌茶具": (128, 64),
        "破木堆": (128, 64),
    },
)

sheet2_x4 = [(40, 280), (300, 530), (550, 790), (825, 1085)]
sheet2_boxes = box_grid(sheet2_x4, [(55, 245), (320, 530), (585, 790), (835, 1030)])
sheet2_boxes += [(40, 1080, 245, 1290), (260, 1080, 475, 1290), (490, 1080, 705, 1290), (715, 1080, 920, 1290), (930, 1080, 1090, 1290)]
sheet2_names = [
    "小型神龛",
    "石灯笼群",
    "木质路障",
    "桥梁段",
    "遮阳市摊",
    "墓碑群",
    "断裂墙体",
    "牌坊段",
    "墓冢土堆",
    "中型岩群",
    "枯树",
    "补给架",
    "高架火盆",
    "武器架",
    "祈祷供案",
    "绳索围栏",
    "指路木牌",
    "破旧马车",
    "悬挂旗帜架",
    "井台",
    "祭祀图腾",
]
add_items(
    "sheet2",
    sheet2_names,
    sheet2_boxes,
    {
        name: (128, 128)
        for name in [
            "小型神龛",
            "石灯笼群",
            "木质路障",
            "桥梁段",
            "遮阳市摊",
            "墓碑群",
            "断裂墙体",
            "牌坊段",
            "墓冢土堆",
            "中型岩群",
            "枯树",
            "补给架",
            "高架火盆",
            "武器架",
            "祈祷供案",
            "破旧马车",
            "悬挂旗帜架",
            "井台",
            "祭祀图腾",
        ]
    }
    | {"绳索围栏": (128, 64), "指路木牌": (64, 128)},
)

sheet3_x4 = [(25, 290), (285, 535), (535, 805), (800, 1095)]
sheet3_ys = [(35, 250), (285, 485), (520, 700), (750, 930), (985, 1125), (1165, 1350)]
sheet3_names = [
    "破败神庙",
    "牌坊大门",
    "破败民居",
    "草屋茅舍",
    "古井",
    "巨像佛陀",
    "巨石尖峰",
    "崖壁岩群",
    "古槐枯木",
    "倒塌巨木",
    "破败祭坛",
    "墓园石碑",
    "纪念石碑",
    "瞭望塔楼",
    "铁匠作坊",
    "茶棚商铺",
    "破损栅栏",
    "墓园凉亭",
    "祭祀法台",
    "补给马车",
    "破城墙段",
    "石阶通道",
    "断桥遗迹",
    "骸骨巨石",
]
add_items(
    "sheet3",
    sheet3_names,
    box_grid(sheet3_x4, sheet3_ys),
    {
        name: (128, 128)
        for name in sheet3_names
        if name not in {"破损栅栏", "祭祀法台", "断桥遗迹"}
    }
    | {"破损栅栏": (128, 64), "祭祀法台": (128, 64), "断桥遗迹": (128, 64)},
)


def main() -> None:
    OUT_DIR.mkdir(parents=True, exist_ok=True)
    images = {key: Image.open(path).convert("RGB") for key, path in SOURCES.items()}
    written: list[Path] = []

    for item in ITEMS:
        crop = images[item["source"]].crop(item["box"])
        alpha = make_alpha(crop)
        rgba = crop.convert("RGBA")
        rgba.putalpha(alpha)
        trimmed = trim_to_alpha(rgba)
        final = fit_center(trimmed, item["canvas"])
        out_path = OUT_DIR / f"{slug_name(item['name'])}.png"
        final.save(out_path)
        written.append(out_path)

    contact_sheet(written, OUT_DIR / "_preview_contact_sheet.png")
    print(f"Wrote {len(written)} PNG files to {OUT_DIR}")
    print(f"Preview: {OUT_DIR / '_preview_contact_sheet.png'}")


if __name__ == "__main__":
    main()
