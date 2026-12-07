from pathlib import Path

# Finder coordinates match the 720×380-point artwork in background.swift.
locations = {
    "terminal": ((190, 244), (530, 244)),
    "orbit": ((355, 247), (601, 247)),
    "mono": ((564, 100), (564, 269)),
}

stage = Path(defines["stage"])
app, applications = locations[defines["style"]]
files = [str(stage / "AstatVPN.app")]
symlinks = {"Программы": "/Applications"}
icon_locations = {"AstatVPN.app": app, "Программы": applications}
background = str(stage / "background.png")
window_rect = ((180, 150), (720, 440))
icon_size = 84
text_size = 13
show_status_bar = False
show_toolbar = False
show_sidebar = False
default_view = "icon-view"
