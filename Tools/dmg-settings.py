# Window layout of the Muesca installer, read by dmgbuild.
# Tools/make-dmg.sh passes app and background with -D.
import os

app = defines["app"]
background = defines["background"]

format = "UDZO"
filesystem = "HFS+"
files = [app]
symlinks = {"Applications": "/Applications"}
icon = os.path.join(app, "Contents", "Resources", "AppIcon.icns")

window_rect = ((200, 160), (660, 420))
default_view = "icon-view"
show_status_bar = False
show_tab_view = False
show_toolbar = False
show_pathbar = False
show_sidebar = False
icon_size = 112
text_size = 13
arrange_by = None
icon_locations = {
    os.path.basename(app): (165, 200),
    "Applications": (495, 200),
}
