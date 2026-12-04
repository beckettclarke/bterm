# dmgbuild settings for dist/bterm.dmg, used by scripts/package.sh.
#
# dmgbuild writes the window layout (.DS_Store) itself instead of scripting Finder, so
# this works the same on a headless CI runner. The background is Resources/dmg/
# background.png (+ @2x), rendered from background.html by scripts/render-banners.swift;
# the icon positions below match the wells drawn on it.
#
#   -D app=build/bterm.app  -D icon=build/AppIcon.icns  -D background=Resources/dmg/background.png

import os.path

app = defines["app"]  # noqa: F821 (provided by dmgbuild)
app_name = os.path.basename(app)

format = "UDZO"
filesystem = "HFS+"
files = [app]
symlinks = {"Applications": "/Applications"}
icon = defines["icon"]  # noqa: F821
background = defines["background"]  # noqa: F821

# Finder window: just the background, no toolbars.
# 400pt of background plus the title bar (32pt on macOS 26, 28pt before).
window_rect = ((200, 140), (660, 432))
default_view = "icon-view"
show_status_bar = False
show_tab_view = False
show_toolbar = False
show_pathbar = False
show_sidebar = False
show_icon_preview = False
include_icon_view_settings = True

icon_size = 120
text_size = 13
icon_locations = {
    app_name: (170, 186),
    "Applications": (490, 186),
}
hide_extensions = [app_name]
