from pathlib import Path

stage = Path(defines["stage"])
app = stage / "VaultMonitor.app"
files = [str(app)]
symlinks = {"Applications": "/Applications"}
icon = str(app / "Contents" / "Resources" / "AppIcon.icns")
background = str(stage / "background.png")
format = "UDZO"
filesystem = "HFS+"
window_rect = ((180, 160), (640, 356))
icon_size = 112
text_size = 14
# Do not set FinderInfo on the signed bundle. Finder hides .app by default.
icon_locations = {app.name: (158, 162), "Applications": (482, 162)}
