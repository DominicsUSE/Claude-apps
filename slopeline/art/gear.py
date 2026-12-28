"""Every worn item that is not clothing, by name: python gear.py Beanie Cap
Models, prints the triangle counts and renders a sheet to $S/art/gear_<Id>.png. With KEEP=1 it also packs the
item to src/client/Stock. The work is in shoes.py, hats.py, eyes.py, hands.py, pads.py and bags.py."""
import os
import subprocess
import sys

FILES = {
    "shoes": ("Vulc", "Cup", "Slip", "Mid", "Race"),
    "hats": ("Beanie", "Cap", "CapBack", "Bucket", "SkateLid", "FullFace", "Aero"),
    "eyes": ("Shades", "Sport", "Goggles"),
    "hands": ("Slide", "Work", "Knit"),
    "pads": ("Knees", "Full"),
    "bags": ("Daypack", "HipBag", "Sling"),
}

if __name__ == "__main__":
    want = sys.argv[1:] or [x for names in FILES.values() for x in names]
    unknown = [x for x in want if not any(x in names for names in FILES.values())]
    if unknown:
        sys.exit(f"no such item: {', '.join(unknown)}")
    here = os.path.dirname(os.path.abspath(__file__))
    # One process per item: Blender keeps what it is given until it ends
    for file, names in FILES.items():
        for name in names:
            if name in want:
                subprocess.run([sys.executable, f"{file}.py", name], cwd=here, check=True)
