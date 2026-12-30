"""dmgbuild settings for the UaSwitch installer image (values come from build-dmg.sh via -D).

dmgbuild writes Finder's .DS_Store layout directly: no Finder automation and no change
to Finder preferences. Coordinates are Finder content points.
"""

import types

import dmgbuild.core as _core

win_w, win_h = int(defines["win_w"]), int(defines["win_h"])  # noqa: F821
icon_y = int(defines["icon_y"])  # noqa: F821

format = "ULFO"  # noqa: A001 — LZFSE: менший і швидше монтується, ніж zlib (macOS 10.11+)
filesystem = "HFS+"
files = [(defines["app"], "UaSwitch.app")]  # noqa: F821
symlinks = {"Applications": "/Applications"}
# Single PNG with 2x pixels at 144 dpi: Finder draws it at its point size, sharp on Retina.
background = defines["background"]  # noqa: F821

# dmgbuild 1.6.5 also writes a `pBBk` bookmark with a volume-relative path. Recent macOS
# prefers it over the alias and then shows the default background. Skip the bookmark so
# Finder resolves the standard `icvp` alias; verify-dmg-layout.py asserts it is absent.
_core.Bookmark = types.SimpleNamespace(for_file=lambda _path: None)

window_rect = ((120, 100), (win_w, win_h))
default_view = "icon-view"
show_status_bar = False
show_tab_view = False
show_toolbar = False
show_pathbar = False
show_sidebar = False
arrange_by = None
icon_size = int(defines["icon_size"])  # noqa: F821
text_size = 12
label_pos = "bottom"
icon_locations = {
    "UaSwitch.app": (int(defines["app_x"]), icon_y),  # noqa: F821
    "Applications": (int(defines["apps_x"]), icon_y),  # noqa: F821
}
hide = [".background.png"]
