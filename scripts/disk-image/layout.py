# Makes the file "layout": how the window of the download looks when it opens. Only run this to change something.
#   pip install ds_store mac_alias && python3 scripts/disk-image/layout.py
import os
import shutil
import subprocess
import tempfile

from ds_store import DSStore
from mac_alias import Alias

here = os.path.dirname(os.path.abspath(__file__))
volume = "/Volumes/LowTide"
assert not os.path.exists(volume), "Eject LowTide first."

with tempfile.TemporaryDirectory() as folder:
    # The picture is found by the name of the disk, so this has to be a real one.
    image = os.path.join(folder, "empty.dmg")
    subprocess.run(["hdiutil", "create", "-quiet", "-size", "8m", "-fs", "HFS+", "-volname", "LowTide", image], check=True)
    subprocess.run(["hdiutil", "attach", "-quiet", "-nobrowse", image], check=True)
    try:
        shutil.copy(os.path.join(here, "background.tiff"), volume + "/.background.tiff")
        with DSStore.open(volume + "/.DS_Store", "w+") as store:
            window = store["."]
            window["vSrn"] = ("long", 1)
            window["icvl"] = ("type", b"icnv")
            window["bwsp"] = {
                "WindowBounds": "{{240, 160}, {660, 458}}",
                "ShowSidebar": False, "ShowToolbar": False, "ShowStatusBar": False, "ShowPathbar": False, "ShowTabView": False,
                "ContainerShowSidebar": False, "PreviewPaneVisibility": False, "SidebarWidth": 180,
            }
            window["icvp"] = {
                "viewOptionsVersion": 1, "arrangeBy": "none", "iconSize": 128.0, "textSize": 13.0, "labelOnBottom": True,
                "showIconPreview": False, "showItemInfo": False, "gridOffsetX": 0.0, "gridOffsetY": 0.0, "gridSpacing": 100.0,
                "scrollPositionX": 0.0, "scrollPositionY": 0.0,
                "backgroundType": 2, "backgroundColorRed": 1.0, "backgroundColorGreen": 1.0, "backgroundColorBlue": 1.0,
                "backgroundImageAlias": Alias.for_file(volume + "/.background.tiff").to_bytes(),
            }
            store["LowTide.app"]["Iloc"] = (180, 205)
            store["Applications"]["Iloc"] = (480, 205)
        shutil.copy(volume + "/.DS_Store", os.path.join(here, "layout"))
    finally:
        subprocess.run(["hdiutil", "detach", "-quiet", volume], check=True)
