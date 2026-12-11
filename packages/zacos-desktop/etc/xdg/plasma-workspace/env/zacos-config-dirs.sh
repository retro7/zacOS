# zacOS (zacos-desktop): system-wide KDE defaults live in /usr/share/zacos/xdg.
# startplasma sources this file before it starts the session, so every Plasma
# component and every app started from the session sees the directory.
# It is appended *after* the existing entries (default /etc/xdg): files an
# administrator puts in /etc/xdg still win, and no file that another package
# owns in /etc/xdg is replaced. Per-user settings (~/.config) and the global
# theme's defaults (~/.config/kdedefaults, written by startplasma from
# /usr/share/plasma/look-and-feel/org.zacos.desktop) take precedence over both.
case ":${XDG_CONFIG_DIRS:-/etc/xdg}:" in
    *:/usr/share/zacos/xdg:*) ;;
    *)
        XDG_CONFIG_DIRS="${XDG_CONFIG_DIRS:-/etc/xdg}:/usr/share/zacos/xdg"
        export XDG_CONFIG_DIRS
        ;;
esac
