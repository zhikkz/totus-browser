#!/usr/bin/env python3
# This Source Code Form is subject to the terms of the Mozilla Public
# License, v. 2.0. If a copy of the MPL was not distributed with this
# file, You can obtain one at https://mozilla.org/MPL/2.0/.
"""Draws the placeholder Totus artwork and writes it over upstream brand images.

The mark is an original design: a ring with a T inside, on a teal to indigo
gradient. Every image that shows the Firefox logo, wordmark or fox keeps its
name, format, pixel or page size and Contents.json, so no code changes; only
the pixels are replaced. The app icon lives in its own TotusAppIcon set.

Requires Pillow, and ffmpeg for the onboarding video. The output is
deterministic: run it again after merging upstream, then check the diff.
"""

import io
import json
import re
import shutil
import subprocess
import sys
import zlib
from pathlib import Path

from PIL import Image, ImageChops, ImageDraw, ImageFont

ROOT = Path(__file__).resolve().parents[2]
APP = ROOT / "firefox-ios"
IMAGES = APP / "Client/Assets/Images.xcassets"
ONBOARDING = ROOT / "BrowserKit/Sources/OnboardingKit/Media.xcassets"
SHARE_TO = APP / "Extensions/ShareTo/Images.xcassets"
FAVICONS = ROOT / "BrowserKit/Sources/SiteImageView/BundledTopSitesFavicons.xcassets"
APP_ICON_SET = IMAGES / "TotusAppIcon.appiconset"

TEAL = (13, 148, 136)
INDIGO = (67, 56, 202)
LIGHT_TEAL = (45, 212, 191)
LIGHT_INDIGO = (129, 140, 248)
NIGHT = (11, 18, 32)
BLOB_LIGHT = (224, 245, 241)
BLOB_DARK = (30, 41, 59)
BADGES = {"check": (22, 163, 74), "warn": (245, 158, 11)}
SUPERSAMPLE = 4

LOGOS = [
    (IMAGES, "splash"),
    (IMAGES, "fxHomeHeaderLogoBall"),
    (IMAGES, "faviconFox"),
    (ONBOARDING, "fxHomeHeaderLogoBall"),
    (ONBOARDING, "firefoxLoader"),
    (SHARE_TO, "Icon-Small"),
    (FAVICONS, "firefox-jp"),
]
TEMPLATES = [
    (IMAGES, "logoFirefoxLarge"),
    (SHARE_TO, "logoFirefoxLarge"),
]
WORDMARKS = [
    (IMAGES, "fxHomeHeaderLogoText"),
]
ILLUSTRATIONS = [
    (IMAGES, "foxWithStars", None),
    (IMAGES, "illSyncSignedInCamera", None),
    (IMAGES, "kitBookmarksEmpty", None),
    (IMAGES, "kitCheckmark", "check"),
    (IMAGES, "kitDefaultBrowserHomeMenu", None),
    (IMAGES, "kitPrivacyPanelNotSecure", "warn"),
    (IMAGES, "kitPrivacyPanelOff", "off"),
    (IMAGES, "kitPrivacyPanelSecure", "check"),
    (IMAGES, "wallpaperEngagement", None),
    (IMAGES / "NativeErrorPage", "kitErrorExclamationMark", "warn"),
    (IMAGES / "NativeErrorPage", "noInternetConnection", "warn"),
    (IMAGES / "NativeErrorPage", "vpnConnectionError", "warn"),
    (IMAGES / "Onboarding/ContinuousOnboarding", "kitCircle", None),
    (IMAGES / "Onboarding/ContinuousOnboarding", "kitOnboardingNotifications", None),
    (IMAGES / "Onboarding/ContinuousOnboarding", "kitOnboardingSync", None),
    (IMAGES / "Onboarding/Headers", "onboardingDock", None),
    (IMAGES / "Onboarding/Headers", "onboardingFoxyWindow", None),
    (IMAGES / "Onboarding/Headers", "onboardingNotification", None),
    (IMAGES / "Onboarding/Headers", "onboardingSearchWidget", None),
    (IMAGES / "Onboarding/Headers", "onboardingSetDefaultSteps", None),
    (IMAGES / "Onboarding/Headers", "onboardingWelcome", None),
    (ONBOARDING, "onboardingWelcomeBrandRefresh", None),
    (ONBOARDING, "onboardingWelcomeJapan", None),
]
# Branded variants of onboarding screenshots that upstream also ships without a fox.
COPIES = [
    (ONBOARDING, "onboardingSyncWithIconsBrandRefresh", "onboardingSyncWithIcons"),
    (ONBOARDING, "onboardingSyncWithIconsJapan", "onboardingSyncWithIcons"),
    (ONBOARDING, "onboardingTrackersBrandRefresh", "onboardingTrackers"),
    (ONBOARDING, "onboardingTrackersJapan", "onboardingTrackers"),
    (ONBOARDING, "onboardingToolbarIconTopJapanSelected", "onboardingToolbarIconTopJapan"),
    (ONBOARDING, "onboardingToolbarIconBottomJapanSelected", "onboardingToolbarIconBottomJapan"),
]
INTRO_VIDEO = ROOT / "BrowserKit/Sources/OnboardingKit/IntroVideo.mp4"
EASTER_EGG_GIF = APP / "Client/Assets/easterEggGif.gif"


def gradient(size, start, end):
    """Diagonal gradient from the top-left to the bottom-right corner."""
    ramp = Image.linear_gradient("L").rotate(45, expand=True, resample=Image.BICUBIC)
    side = ramp.size[0]
    inset = side // 4
    ramp = ramp.crop((inset, inset, side - inset, side - inset)).resize(size, Image.BICUBIC)
    return Image.composite(Image.new("RGB", size, end), Image.new("RGB", size, start), ramp)


def mark_mask(side):
    """Coverage mask of the mark: a ring with a T inside, filling a square of `side` pixels."""
    s = side * SUPERSAMPLE
    mask = Image.new("L", (s, s), 0)
    draw = ImageDraw.Draw(mask)
    center = s / 2
    stroke = 0.12 * s
    outer = 0.5 * s
    inner = outer - stroke
    draw.ellipse([center - outer, center - outer, center + outer, center + outer], fill=255)
    draw.ellipse([center - inner, center - inner, center + inner, center + inner], fill=0)
    bar_top = center - 0.20 * s
    draw.rounded_rectangle([center - 0.22 * s, bar_top, center + 0.22 * s, bar_top + stroke],
                           radius=stroke / 2, fill=255)
    draw.rounded_rectangle([center - stroke / 2, bar_top, center + stroke / 2, center + 0.24 * s],
                           radius=stroke / 2, fill=255)
    return mask.resize((side, side), Image.LANCZOS)


def disc_mask(side):
    s = side * SUPERSAMPLE
    mask = Image.new("L", (s, s), 0)
    ImageDraw.Draw(mask).ellipse([0, 0, s - 1, s - 1], fill=255)
    return mask.resize((side, side), Image.LANCZOS)


def fill(mask, color_or_image):
    layer = color_or_image if isinstance(color_or_image, Image.Image) else Image.new("RGB", mask.size, color_or_image)
    image = layer.convert("RGBA")
    image.putalpha(mask)
    return image


def paste_centered(canvas, image, center=None):
    cx, cy = center or (canvas.size[0] / 2, canvas.size[1] / 2)
    canvas.alpha_composite(image, (round(cx - image.size[0] / 2), round(cy - image.size[1] / 2)))


def logo(side, gray=False):
    """The full-color logo: the white mark on a gradient disc."""
    start, end = ((120, 128, 140), (90, 98, 110)) if gray else (TEAL, INDIGO)
    image = fill(disc_mask(side), gradient((side, side), start, end))
    paste_centered(image, fill(mark_mask(round(side * 0.62)), (255, 255, 255)))
    return image


def centered_logo(size):
    image = Image.new("RGBA", size, (0, 0, 0, 0))
    paste_centered(image, logo(min(size)))
    return image


def template(size):
    width, height = size
    image = Image.new("RGBA", size, (0, 0, 0, 0))
    paste_centered(image, fill(mark_mask(round(min(width, height) * 0.92)), (0, 0, 0)))
    return image


def wordmark(size):
    width, height = size
    s = SUPERSAMPLE
    font = ImageFont.load_default(size=round(height * 0.95 * s))
    big = Image.new("L", (width * s, height * s), 0)
    draw = ImageDraw.Draw(big)
    stroke = max(1, round(height * 0.04 * s))
    box = draw.textbbox((0, 0), "Totus", font=font, stroke_width=stroke)
    scale = min(width * s / (box[2] - box[0]), height * s / (box[3] - box[1]), 1)
    text = Image.new("L", (box[2] - box[0], box[3] - box[1]), 0)
    ImageDraw.Draw(text).text((-box[0], -box[1]), "Totus", font=font, fill=255, stroke_width=stroke, stroke_fill=255)
    text = text.resize((round(text.size[0] * scale), round(text.size[1] * scale)), Image.LANCZOS)
    big.paste(text, (0, (big.size[1] - text.size[1]) // 2))
    return fill(big.resize(size, Image.LANCZOS), (0, 0, 0))


def badge(side, kind):
    image = fill(disc_mask(side), BADGES[kind])
    s = side * SUPERSAMPLE
    glyph = Image.new("L", (s, s), 0)
    draw = ImageDraw.Draw(glyph)
    width = round(0.13 * s)
    if kind == "check":
        draw.line([(0.28 * s, 0.52 * s), (0.44 * s, 0.68 * s), (0.73 * s, 0.36 * s)], fill=255, width=width, joint="curve")
    else:
        draw.rounded_rectangle([0.5 * s - width / 2, 0.22 * s, 0.5 * s + width / 2, 0.60 * s], radius=width / 2, fill=255)
        draw.ellipse([0.5 * s - width / 2, 0.68 * s, 0.5 * s + width / 2, 0.68 * s + width], fill=255)
    image.alpha_composite(fill(glyph.resize((side, side), Image.LANCZOS), (255, 255, 255)))
    return image


def illustration(size, state=None, dark=False):
    """The logo on a soft disc, with a state badge for error and privacy images."""
    width, height = size
    side = min(width, height)
    image = Image.new("RGBA", size, (0, 0, 0, 0))
    paste_centered(image, fill(disc_mask(round(side * 0.9)), BLOB_DARK if dark else BLOB_LIGHT))
    logo_side = round(side * 0.56)
    paste_centered(image, logo(logo_side, gray=state == "off"))
    if state in BADGES:
        badge_side = round(side * 0.24)
        offset = logo_side * 0.36
        paste_centered(image, badge(badge_side, state), (width / 2 + offset, height / 2 + offset))
    return image


def app_icon(side, appearance):
    if appearance == "dark":
        image = Image.new("RGBA", (side, side), NIGHT + (255,))
        paste_centered(image, fill(mark_mask(round(side * 0.6)), gradient((round(side * 0.6),) * 2, LIGHT_TEAL, LIGHT_INDIGO)))
    elif appearance == "tinted":
        image = Image.new("RGBA", (side, side), (0, 0, 0, 255))
        paste_centered(image, fill(mark_mask(round(side * 0.6)), (255, 255, 255)))
    else:
        image = gradient((side, side), TEAL, INDIGO).convert("RGBA")
        paste_centered(image, fill(mark_mask(round(side * 0.6)), (255, 255, 255)))
    return image.convert("RGB")


def pdf_with_alpha(image, page_size):
    """A one-page PDF that draws `image` over the page, with its alpha as a grayscale soft mask."""
    rgb = image.convert("RGB").tobytes()
    alpha = image.getchannel("A").tobytes()
    width, height = image.size
    page_w, page_h = page_size
    content = f"q {page_w:.4f} 0 0 {page_h:.4f} 0 0 cm /Im0 Do Q".encode()
    objects = [
        b"<< /Type /Catalog /Pages 2 0 R >>",
        b"<< /Type /Pages /Kids [3 0 R] /Count 1 >>",
        f"<< /Type /Page /Parent 2 0 R /MediaBox [0 0 {page_w:.4f} {page_h:.4f}] "
        f"/Resources << /XObject << /Im0 5 0 R >> >> /Contents 4 0 R >>".encode(),
        b"<< /Length %d >>\nstream\n" % len(content) + content + b"\nendstream",
    ]
    for data, extra in ((rgb, "/ColorSpace /DeviceRGB /SMask 6 0 R"), (alpha, "/ColorSpace /DeviceGray")):
        packed = zlib.compress(data, 9)
        objects.append(f"<< /Type /XObject /Subtype /Image /Width {width} /Height {height} {extra} "
                       f"/BitsPerComponent 8 /Filter /FlateDecode /Length {len(packed)} >>\nstream\n".encode()
                       + packed + b"\nendstream")
    out = io.BytesIO()
    out.write(b"%PDF-1.4\n%\xe2\xe3\xcf\xd3\n")
    offsets = []
    for number, body in enumerate(objects, start=1):
        offsets.append(out.tell())
        out.write(b"%d 0 obj\n" % number + body + b"\nendobj\n")
    xref = out.tell()
    out.write(b"xref\n0 %d\n0000000000 65535 f \n" % (len(objects) + 1))
    for offset in offsets:
        out.write(b"%010d 00000 n \n" % offset)
    out.write(b"trailer\n<< /Size %d /Root 1 0 R >>\nstartxref\n%d\n%%%%EOF\n" % (len(objects) + 1, xref))
    return out.getvalue()


def pdf_page_size(path):
    match = re.search(rb"/MediaBox\s*\[\s*([-\d.]+)\s+([-\d.]+)\s+([-\d.]+)\s+([-\d.]+)\s*\]", path.read_bytes())
    if not match:
        raise SystemExit(f"No MediaBox in {path}")
    x0, y0, x1, y1 = (float(v) for v in match.groups())
    return x1 - x0, y1 - y0


def is_dark(entry):
    return any(a.get("value") == "dark" for a in entry.get("appearances", []))


def replace_imageset(catalog, name, render):
    """Calls `render(pixel_size, dark)` for each file of the image set and writes the result in place."""
    folder = catalog / f"{name}.imageset"
    contents = json.loads((folder / "Contents.json").read_text())
    for entry in contents["images"]:
        if "filename" not in entry:
            continue
        path = folder / entry["filename"]
        suffix = path.suffix.lower()
        if suffix == ".pdf":
            page = pdf_page_size(path)
            pixels = (max(1, round(page[0] * 3)), max(1, round(page[1] * 3)))
            path.write_bytes(pdf_with_alpha(render(pixels, is_dark(entry)), page))
        elif suffix in (".png", ".jpg", ".jpeg"):
            with Image.open(path) as original:
                pixels = original.size
            image = render(pixels, is_dark(entry))
            if suffix == ".png":
                image.save(path, optimize=True)
            else:
                image.convert("RGB").save(path, quality=92)
        else:
            raise SystemExit(f"Unsupported file {path}")


def copy_imageset(catalog, name, source):
    target = catalog / f"{name}.imageset"
    origin = catalog / f"{source}.imageset"
    shutil.rmtree(target)
    shutil.copytree(origin, target)


def write_app_icon():
    APP_ICON_SET.mkdir(parents=True, exist_ok=True)
    images = []
    for appearance, filename in ((None, "totus-icon.png"), ("dark", "totus-icon-dark.png"), ("tinted", "totus-icon-tinted.png")):
        app_icon(1024, appearance).save(APP_ICON_SET / filename, optimize=True)
        entry = {"filename": filename, "idiom": "universal", "platform": "ios", "size": "1024x1024"}
        if appearance:
            entry = {"appearances": [{"appearance": "luminosity", "value": appearance}], **entry}
        images.append(entry)
    contents = {"images": images, "info": {"author": "xcode", "version": 1}}
    (APP_ICON_SET / "Contents.json").write_text(json.dumps(contents, indent=2) + "\n")


def write_easter_egg():
    with Image.open(EASTER_EGG_GIF) as original:
        size = original.size
        duration = original.info.get("duration", 100)
    frames = []
    for step in range(8):
        frame = Image.new("RGBA", size, (255, 255, 255, 0))
        side = round(min(size) * 0.7)
        lift = round(min(size) * 0.06 * (1 - abs(step - 4) / 4))
        paste_centered(frame, logo(side), (size[0] / 2, size[1] / 2 - lift))
        frames.append(frame)
    frames[0].save(EASTER_EGG_GIF, save_all=True, append_images=frames[1:], loop=0,
                   duration=duration, disposal=2, optimize=True)


def write_intro_video():
    if not shutil.which("ffmpeg"):
        raise SystemExit("ffmpeg is required to write the onboarding video")
    frame = gradient((1080, 1920), TEAL, INDIGO).convert("RGBA")
    paste_centered(frame, fill(mark_mask(480), (255, 255, 255)))
    still = INTRO_VIDEO.with_suffix(".png")
    frame.convert("RGB").save(still)
    try:
        subprocess.run(["ffmpeg", "-v", "error", "-y", "-loop", "1", "-i", str(still), "-t", "3", "-r", "30",
                        "-c:v", "libx264", "-pix_fmt", "yuv420p", "-crf", "30", "-movflags", "+faststart",
                        "-map_metadata", "-1", "-fflags", "+bitexact", "-flags:v", "+bitexact",
                        str(INTRO_VIDEO)], check=True)
    finally:
        still.unlink()


def main():
    write_app_icon()
    for catalog, name in LOGOS:
        replace_imageset(catalog, name, lambda size, dark: centered_logo(size))
    for catalog, name in TEMPLATES:
        replace_imageset(catalog, name, lambda size, dark: template(size))
    for catalog, name in WORDMARKS:
        replace_imageset(catalog, name, lambda size, dark: wordmark(size))
    for catalog, name, state in ILLUSTRATIONS:
        replace_imageset(catalog, name, lambda size, dark, state=state: illustration(size, state, dark))
    for catalog, name, source in COPIES:
        copy_imageset(catalog, name, source)
    write_easter_egg()
    if "--skip-video" not in sys.argv:
        write_intro_video()
    print("brand assets written")
    return 0


if __name__ == "__main__":
    sys.exit(main())
