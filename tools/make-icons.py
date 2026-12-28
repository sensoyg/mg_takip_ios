"""Generates iOS AppIcon (Default/Dark/Tinted), LaunchScreen Splash, and WidgetKit car PNG assets.

Run: python3 tools/make-icons.py
Requires Pillow.
"""
from __future__ import annotations

import json
from pathlib import Path

from PIL import Image, ImageEnhance

ROOT = Path(__file__).resolve().parent.parent
SOURCE = ROOT / "shared" / "public" / "icon-512.png"
CARS = ROOT / "shared" / "public" / "cars"
BACKGROUND = (7, 10, 15, 255)  # #070A0F matches the app shell

APP_ASSETS = ROOT / "ios" / "App" / "App" / "Assets.xcassets"
WIDGET_ASSETS = ROOT / "ios" / "App" / "MgtWidgetExtension" / "Assets.xcassets"


def write_json(path: Path, data: dict) -> None:
    path.parent.mkdir(parents=True, exist_ok=True)
    path.write_text(json.dumps(data, indent=2) + "\n", encoding="utf-8")


def make_opaque_icon(src: Image.Image, size: int, bg: tuple[int, int, int, int]) -> Image.Image:
    canvas = Image.new("RGBA", (size, size), bg)
    resized = src.resize((size, size), Image.Resampling.LANCZOS)
    canvas.alpha_composite(resized)
    return canvas.convert("RGB")


def make_tinted_icon(src: Image.Image, size: int) -> Image.Image:
    resized = src.resize((size, size), Image.Resampling.LANCZOS).convert("LA").convert("RGB")
    return ImageEnhance.Contrast(resized).enhance(1.15)


def make_splash(src: Image.Image, size: int = 2732) -> Image.Image:
    canvas = Image.new("RGBA", (size, size), BACKGROUND)
    icon_size = int(size * 0.22)
    icon = src.resize((icon_size, icon_size), Image.Resampling.LANCZOS)
    canvas.alpha_composite(icon, ((size - icon_size) // 2, (size - icon_size) // 2))
    return canvas.convert("RGB")


def export_widget_car(name: str, src_path: Path, max_w: int = 900) -> None:
    imgset = WIDGET_ASSETS / f"{name}.imageset"
    imgset.mkdir(parents=True, exist_ok=True)
    im = Image.open(src_path).convert("RGBA")
    if im.width > max_w:
        nh = max(1, round(im.height * max_w / im.width))
        im = im.resize((max_w, nh), Image.Resampling.LANCZOS)
    out = imgset / f"{name}.png"
    im.save(out, format="PNG", optimize=True)
    write_json(
        imgset / "Contents.json",
        {
            "images": [{"filename": f"{name}.png", "idiom": "universal"}],
            "info": {"author": "xcode", "version": 1},
        },
    )
    print(f"widget {out.relative_to(ROOT)} {im.size}")


def main() -> None:
    source = Image.open(SOURCE).convert("RGBA")

    # Root asset catalog metadata
    write_json(APP_ASSETS / "Contents.json", {"info": {"author": "xcode", "version": 1}})
    write_json(WIDGET_ASSETS / "Contents.json", {"info": {"author": "xcode", "version": 1}})

    # AppIcon (1024x1024 universal + iOS 18 dark & tinted appearances)
    appicon = APP_ASSETS / "AppIcon.appiconset"
    appicon.mkdir(parents=True, exist_ok=True)
    make_opaque_icon(source, 1024, (11, 24, 30, 255)).save(appicon / "AppIcon-1024.png", format="PNG")
    make_opaque_icon(source, 1024, BACKGROUND).save(appicon / "AppIcon-1024-dark.png", format="PNG")
    make_tinted_icon(source, 1024).save(appicon / "AppIcon-1024-tinted.png", format="PNG")
    write_json(
        appicon / "Contents.json",
        {
            "images": [
                {
                    "filename": "AppIcon-1024.png",
                    "idiom": "universal",
                    "platform": "ios",
                    "size": "1024x1024",
                },
                {
                    "appearances": [{"appearance": "luminosity", "value": "dark"}],
                    "filename": "AppIcon-1024-dark.png",
                    "idiom": "universal",
                    "platform": "ios",
                    "size": "1024x1024",
                },
                {
                    "appearances": [{"appearance": "luminosity", "value": "tinted"}],
                    "filename": "AppIcon-1024-tinted.png",
                    "idiom": "universal",
                    "platform": "ios",
                    "size": "1024x1024",
                },
            ],
            "info": {"author": "xcode", "version": 1},
        },
    )
    print(f"appicon {(appicon / 'AppIcon-1024.png').relative_to(ROOT)} (1024, 1024)")

    # LaunchScreen Splash
    splash_dir = APP_ASSETS / "Splash.imageset"
    splash_dir.mkdir(parents=True, exist_ok=True)
    make_splash(source, 2732).save(splash_dir / "splash-2732x2732.png", format="PNG")
    write_json(
        splash_dir / "Contents.json",
        {
            "images": [
                {"filename": "splash-2732x2732.png", "idiom": "universal", "scale": "1x"},
                {"idiom": "universal", "scale": "2x"},
                {"idiom": "universal", "scale": "3x"},
            ],
            "info": {"author": "xcode", "version": 1},
        },
    )
    print(f"splash {(splash_dir / 'splash-2732x2732.png').relative_to(ROOT)} (2732, 2732)")

    # WidgetKit native PNG car assets (avoids WebP quirks in WidgetKit archival)
    export_widget_car("mg4_hero", CARS / "mg4-hero.webp", 900)
    export_widget_car("mg4_hero_paint", CARS / "mg4-hero-paint.png", 900)
    export_widget_car("mg4_hero_glow", CARS / "mg4-hero-glow.webp", 900)


if __name__ == "__main__":
    main()
