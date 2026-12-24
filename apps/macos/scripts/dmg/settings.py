# The window of the disk image, for dmgbuild. It writes the layout itself, without Finder, so it also works on a runner.
app = defines["app"]  # noqa: F821

format = "ULFO"
filesystem = "HFS+"
files = [app]
symlinks = {"Applications": "/Applications"}
icon = app + "/Contents/Resources/ember.icns"

# Has to match background.swift.
background = defines["background"]  # noqa: F821
window_rect = ((240, 240), (660, 400))
# The last two only show up for people who have hidden files visible: below the window, so that they are not in the way.
icon_locations = {
    "Ember.app": (180, 192),
    "Applications": (480, 192),
    ".background.tiff": (180, 520),
    ".VolumeIcon.icns": (480, 520),
}
icon_size = 128
text_size = 13

default_view = "icon-view"
show_status_bar = False
show_tab_view = False
show_toolbar = False
show_pathbar = False
show_sidebar = False
