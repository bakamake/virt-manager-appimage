#!/usr/bin/env bash
set -euo pipefail

upstream_url='https://github.com/pkgforge-dev/virt-manager-AppImage/releases/download/5.1.0-4%402026-11-01_1793557764/virt-manager-5.1.0-4-anylinux-x86_64.AppImage'
upstream_sha256='cbfacb29febff368f03e5e0ca858760a688cf774ff31b1b1339b78730b53f73f'
sharun_url='https://raw.githubusercontent.com/pkgforge-dev/Anylinux-AppImages/main/useful-tools/quick-sharun.sh'
output_dir=$(cd -- "$(dirname -- "$0")" && pwd)
upstream_version=${upstream_url##*/virt-manager-}
upstream_version=${upstream_version%-anylinux-x86_64.AppImage}
revision=$(git -C "$output_dir" tag --list "v${upstream_version}-*" | awk -F- '$NF ~ /^[0-9]+$/ && $NF > latest { latest = $NF } END { print latest + 1 }')
version="${upstream_version}-${revision}"
work=$(mktemp -d "$output_dir/.virt-manager-build.XXXXXXXX")
trap 'rm -rf -- "$work"' EXIT

curl -fL -C - --retry 8 --retry-all-errors --retry-delay 1 -o "$work/upstream.AppImage" "$upstream_url"
printf '%s  %s\n' "$upstream_sha256" "$work/upstream.AppImage" | sha256sum -c -
chmod +x "$work/upstream.AppImage"
curl -fL --retry 3 -o "$work/quick-sharun" "$sharun_url"
chmod +x "$work/quick-sharun"

cd "$work"
./upstream.AppImage --appimage-extract >/dev/null
config="$work/AppDir/config/Run.rcfg"
grep -q '^RIM_BIND=' "$config"
sed -i 's|^RIM_BIND=.*|RIM_BIND="/usr/share/locale:/usr/share/locale,/usr/lib/locale:/usr/lib/locale,/run/libvirt:/run/libvirt,/usr/libexec/spice-client-glib-usb-acl-helper:/usr/lib/spice-client-glib-usb-acl-helper"|' "$config"
python3 - "$work/AppDir/Run.sh" <<'PY'
from pathlib import Path
import sys

script = Path(sys.argv[1])
original = b'''RIM_ENVS="$(tr ' ' ','<<<"${!RIM_@}")"'''
replacement = b'''RIM_ENVS="$(tr ' ' '\\n' <<<"${!RIM_@}" | grep -vx RIM_BIND | paste -sd, -)"'''
content = script.read_bytes()
if content.count(original) != 1:
    raise ValueError('Run.sh environment filter changed')
script.write_bytes(content.replace(original, replacement))
PY
bash -n "$work/AppDir/Run.sh"
APPDIR="$work/AppDir" OUTPATH="$work" OUTNAME="virt-manager-${version}-x86_64.AppImage" ./quick-sharun --make-appimage
image="virt-manager-${version}-x86_64.AppImage"
mv -- "$work/$image" "$output_dir/$image"
sha256sum "$output_dir/$image"
printf '打包完成：%s\n' "$output_dir/$image"
