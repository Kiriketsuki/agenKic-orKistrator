"""Render kiconmaker's currentColor SVG builds as tintable Godot textures."""
from pathlib import Path
import subprocess
import tempfile

ASSETS = Path(__file__).resolve().parents[1] / "godot/assets/ui/icons"
# HUD orbs draw at 65 px. The pressed seal can reach 87 px, the quill 36.
SIZES = {"grimoire": 65, "panels": 65, "power": 65, "seal": 88, "quill": 36}


def main():
    with tempfile.TemporaryDirectory() as directory:
        mask = Path(directory) / "mask.svg"
        for svg in sorted(ASSETS.glob("*.svg")):
            mask.write_text(svg.read_text().replace("currentColor", "white"))
            width = str(SIZES.get(svg.stem, 24))
            subprocess.run(
                ["resvg", "--width", width, str(mask), str(svg.with_suffix(".png"))],
                check=True,
            )


if __name__ == "__main__":
    main()
