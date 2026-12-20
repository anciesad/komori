# dmgbuild settings for the Komori installer window. Used by release.sh:
#   dmgbuild -s scripts/dmg/settings.py -D app=build/Komori.app "Komori 0.1.0" Komori-0.1.0.dmg
# The background is scripts/dmg/background.tiff (render-background.swift); positions match it.
import os

app = defines.get("app", "build/Komori.app")  # noqa: F821 (defines comes from dmgbuild)
appname = os.path.basename(app)

format = "UDZO"
filesystem = "HFS+"
files = [app]
symlinks = {"Applications": "/Applications"}
hide_extensions = [appname]

background = "scripts/dmg/background.tiff"
window_rect = ((200, 120), (640, 360))
default_view = "icon-view"
show_status_bar = False
show_tab_view = False
show_toolbar = False
show_pathbar = False
show_sidebar = False
icon_size = 128
text_size = 13
icon_locations = {
    appname: (180, 156),
    "Applications": (460, 156),
}
