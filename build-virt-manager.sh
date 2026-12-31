#!/usr/bin/env bash
set -euo pipefail

output_dir=$(cd -- "$(dirname -- "$0")" && pwd)
tools="$output_dir/../Anylinux-AppImages/useful-tools"
work=$(mktemp -d /tmp/virt-manager-appimage.XXXXXXXX)

cleanup() {
	rm -rf -- "$work"
}
trap cleanup EXIT

git clone --depth 1 --branch v5.1.0 https://github.com/virt-manager/virt-manager.git "$work/src"
src="$work/src"

cp -- "$tools/quick-sharun.sh" "$work/quick-sharun"
cp -- "$tools/get-debloated-pkgs.sh" "$work/get-debloated-pkgs.sh"
chmod +x "$work/quick-sharun"

cat > "$work/build-in-archbox.sh" <<'BUILD'
#!/usr/bin/env bash
set -euo pipefail
work=$1
src=$2
# ~/.pixi/bin/find is fd, which breaks quick-sharun; pixi python3 has no gi
export PATH=/usr/sbin:/usr/bin:/sbin:/bin:$PATH

wait_pacman() {
	while [ -f /var/lib/pacman/db.lck ]; do
		sleep 2
	done
}

# serialize pacman with concurrent builds in archbox
(
	flock 9
	wait_pacman
	sudo -n pacman -Sy --needed --noconfirm \
		base-devel meson ninja gcc pkgconf git gettext \
		python python-docutils \
		python-gobject python-cairo libvirt-python python-lxml \
		python-requests python-argcomplete \
		gtk3 libvirt-glib gtk-vnc spice-gtk vte3 libosinfo \
		gtksourceview4 dconf gobject-introspection \
		xorriso cpio desktop-file-utils appstream \
		hicolor-icon-theme adwaita-icon-theme \
		libxcb libxcursor libxi libxkbcommon libxkbcommon-x11 \
		libxrandr libxtst xorg-server-xvfb \
		glib2 shared-mime-info libxml2

	# debloated mesa must be installed after any pacman -S
	wait_pacman
	sudo -n sh "$work/get-debloated-pkgs.sh" --add-mesa --prefer-nano
) 9>/tmp/archbox-pacman.lock

meson setup "$work/build" "$src" --prefix=/usr \
	-Dtests=disabled \
	-Dcompile-schemas=true \
	-Dupdate-icon-cache=false
meson compile -C "$work/build" -j"$(nproc)"
sudo -n meson install -C "$work/build"
sudo -n glib-compile-schemas /usr/share/glib-2.0/schemas

version=$(meson introspect "$work/build" --projectinfo | python3 -c 'import json,sys; print(json.load(sys.stdin)["version"])')
# packaging revision 8: add missing DT_SONAME symlinks (e.g. libgtksourceview-4.so.0)
version="${version}-8"

/usr/bin/virt-manager --version
python3 - <<'PY'
import gi
gi.require_version("Gtk", "3.0")
gi.require_version("LibvirtGLib", "1.0")
from gi.repository import Gtk, LibvirtGLib
import libvirt
print("gi+libvirt ok", gi.__file__)
PY

mkdir -p "$work/pkg"
cd "$work/pkg"
export APPDIR="$work/pkg/AppDir"
export OUTPATH="$work/pkg"
export VERSION="$version"
export OUTNAME="virt-manager-${version}-x86_64.AppImage"
export MAIN_BIN=virt-manager
export DESKTOP=/usr/share/applications/virt-manager.desktop
export ICON=/usr/share/icons/hicolor/256x256/apps/virt-manager.png
export DEPLOY_PYTHON=1
export DEPLOY_GTK=1
export USE_HOST_DRIVERS=1
export STRACE_MODE=1
export STRACE_TIME=8
export STRACE_BINARY=virt-manager
export STRACE_FLAGS='--no-fork'
export PATH_MAPPING='/usr/share/virt-manager:${SHARUN_DIR}/share/virt-manager
/usr/share/glib-2.0/schemas:${SHARUN_DIR}/share/glib-2.0/schemas'

pyver=$(python3 -c 'import sys; print("%d.%d" % sys.version_info[:2])')
pylib=/usr/lib/python"$pyver"

extra_paths=(
	/usr/bin/virt-install
	/usr/bin/virt-clone
	/usr/bin/virt-xml
	/usr/share/virt-manager
)
for p in \
	/usr/share/glib-2.0/schemas/org.virt-manager.virt-manager.gschema.xml \
	/usr/share/metainfo/org.virt_manager.virt-manager.metainfo.xml \
	/usr/share/metainfo/virt-manager.appdata.xml \
	/usr/share/appdata/virt-manager.appdata.xml; do
	[ -e "$p" ] && extra_paths+=("$p")
done

for p in "$pylib"/lib-dynload/_ssl.*.so "$pylib"/lib-dynload/_hashlib.*.so; do
	[ -e "$p" ] && extra_paths+=("$p")
done

for p in \
	/usr/lib/libvirt-gobject-1.0.so \
	/usr/lib/libvirt-glib-1.0.so \
	/usr/lib/libgtk-vnc-2.0.so \
	/usr/lib/libgvnc-1.0.so \
	/usr/lib/libspice-client-gtk-3.0.so \
	/usr/lib/libspice-client-glib-2.0.so \
	/usr/lib/libvte-2.91.so \
	/usr/lib/libosinfo-1.0.so \
	/usr/lib/libgtksourceview-4.so \
	/usr/lib/girepository-1.0/LibvirtGLib-1.0.typelib \
	/usr/lib/girepository-1.0/LibvirtGObject-1.0.typelib \
	/usr/lib/girepository-1.0/GtkVnc-2.0.typelib \
	/usr/lib/girepository-1.0/GVnc-1.0.typelib \
	/usr/lib/girepository-1.0/SpiceClientGtk-3.0.typelib \
	/usr/lib/girepository-1.0/SpiceClientGLib-2.0.typelib \
	/usr/lib/girepository-1.0/Vte-2.91.typelib \
	/usr/lib/girepository-1.0/Libosinfo-1.0.typelib \
	/usr/lib/girepository-1.0/GtkSource-4.typelib \
	/usr/lib/girepository-1.0/Gtk-3.0.typelib \
	/usr/lib/girepository-1.0/Gdk-3.0.typelib \
	/usr/lib/girepository-1.0/Pango-1.0.typelib \
	/usr/lib/girepository-1.0/cairo-1.0.typelib; do
	[ -e "$p" ] && extra_paths+=("$p")
done

"$work/quick-sharun" /usr/bin/virt-manager "${extra_paths[@]}"

# Arch libvirt looks for /usr/bin/virtqemud. Ubuntu session daemon is /usr/sbin/libvirtd.
# Drop the bundled client library so the bundled Python bindings load the host libvirt.so.0.
# Keep libvirt-glib and the Python libvirt module; they do not embed the daemon path.
rm -f "$APPDIR"/lib/libvirt.so "$APPDIR"/lib/libvirt.so.* \
	"$APPDIR"/lib/libvirt-qemu.so "$APPDIR"/lib/libvirt-qemu.so.* \
	"$APPDIR"/lib/libvirt-lxc.so "$APPDIR"/lib/libvirt-lxc.so.*
if find "$APPDIR" \( -name "libvirt.so*" -o -name "libvirt-qemu.so*" -o -name "libvirt-lxc.so*" \) | grep -q .; then
	echo "bundled libvirt client library is still present" >&2
	find "$APPDIR" \( -name "libvirt.so*" -o -name "libvirt-qemu.so*" -o -name "libvirt-lxc.so*" \) >&2
	exit 1
fi

# Libraries passed to quick-sharun by their unversioned devel name (e.g.
# /usr/lib/libgtksourceview-4.so) are stored as the real file plus that devel
# symlink, but the DT_SONAME symlink is not created. GObject introspection
# dlopens the SONAME recorded in the typelib (GtkSource-4 -> libgtksourceview-4.so.0),
# so add every missing SONAME symlink in AppDir/lib. Only AppDir/lib itself:
# lib/sharun-preload/*-fwd.so intentionally carry GL SONAMEs and must not be linked.
python3 - "$APPDIR/lib" <<'PY'
import os, subprocess, sys
libdir = sys.argv[1]
added = 0
for name in sorted(os.listdir(libdir)):
    path = os.path.join(libdir, name)
    if os.path.islink(path) or not os.path.isfile(path):
        continue
    with open(path, "rb") as f:
        if f.read(4) != b"\x7fELF":
            continue
    soname = ""
    out = subprocess.run(["readelf", "-d", path], capture_output=True, text=True).stdout
    for line in out.splitlines():
        if "(SONAME)" in line and "[" in line:
            soname = line.split("[", 1)[1].rsplit("]", 1)[0]
            break
    if not soname or soname == name or "/" in soname:
        continue
    link = os.path.join(libdir, soname)
    if os.path.lexists(link):
        continue
    os.symlink(name, link)
    added += 1
    print(f"added SONAME symlink {soname} -> {name}")
print(f"SONAME symlinks added: {added}")
if not os.path.exists(os.path.join(libdir, "libgtksourceview-4.so.0")):
    sys.exit("libgtksourceview-4.so.0 is still missing")
PY

"$work/quick-sharun" --make-appimage
test -s "$OUTPATH/$OUTNAME"

# bundled python must provide gi without host PATH python
if [ -x "$APPDIR/bin/python3" ]; then
	env -i PATH="$APPDIR/bin:/usr/bin:/bin" HOME="$HOME" \
		"$APPDIR/bin/python3" -c 'import gi; print("bundled gi", gi.__file__)'
fi

# --version through the AppImage (no host python shebang path)
env -u PYTHONPATH -u PYTHONHOME PATH="/usr/bin:/bin" \
	"$OUTPATH/$OUTNAME" --version

# best-effort cleanup of meson install into archbox (do not fail the build)
sudo -n python3 - <<'PY' || true
import os, shutil, glob
paths = [
	"/usr/bin/virt-manager", "/usr/bin/virt-install", "/usr/bin/virt-clone", "/usr/bin/virt-xml",
	"/usr/share/virt-manager",
	"/usr/share/applications/virt-manager.desktop",
	"/usr/share/glib-2.0/schemas/org.virt-manager.virt-manager.gschema.xml",
	"/usr/share/metainfo/org.virt_manager.virt-manager.metainfo.xml",
]
for p in paths:
	if os.path.islink(p) or os.path.isfile(p):
		os.remove(p)
	elif os.path.isdir(p):
		shutil.rmtree(p, ignore_errors=True)
for p in glob.glob("/usr/share/icons/hicolor/*/apps/virt-manager.png"):
	try:
		os.remove(p)
	except OSError:
		pass
print("cleaned archbox virt-manager install")
PY
BUILD

distrobox enter archbox -- bash "$work/build-in-archbox.sh" "$work" "$src"

image=$(basename -- "$work"/pkg/*.AppImage)
mv -- "$work/pkg/$image" "$output_dir/$image"
chmod +x "$output_dir/$image"
sha256sum "$output_dir/$image"
printf '打包完成：%s\n' "$output_dir/$image"
