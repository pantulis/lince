# dmgbuild settings for Lince's install disk image (used by scripts/release.sh).
# The window shows design/dmg-background.tiff with Lince and an Applications link placed on it;
# the icon centres below must match the artwork in design/dmg-background.svg.
#
#   dmgbuild -s scripts/dmg-settings.py -D app=path/to/Lince.app -D background=design/dmg-background.tiff "Lince" out.dmg

app = defines["app"]  # noqa: F821 (provided by dmgbuild)
background = defines["background"]  # noqa: F821

format = "ULFO"  # lzfse-compressed, read-only
files = [app]
symlinks = {"Applications": "/Applications"}

# Finder window: no toolbar or sidebar. The size is the whole frame: the 660x452 background plus
# the 28pt title bar. Path and status bars follow the viewer's global Finder setting whatever is
# set here; when shown they cover the spare bottom 52pt of the background.
window_rect = ((200, 140), (660, 480))
default_view = "icon-view"
show_toolbar = False
show_sidebar = False
show_pathbar = False
show_status_bar = False
show_tab_view = False
show_icon_preview = False

icon_size = 128
text_size = 13
icon_locations = {
    "Lince.app": (180, 172),
    "Applications": (480, 172),
}
hide_extensions = ["Lince.app"]
