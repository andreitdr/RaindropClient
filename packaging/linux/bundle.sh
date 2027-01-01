#!/usr/bin/env bash
# Puts the built app into a folder with every library that a stock desktop does not reliably have (libmpv, which plays
# sounds and videos, and all that it needs), so that it runs on a machine with nothing but a desktop session.
#
# Usage: bundle.sh <folder of the build, as target/release> <folder to make>
#
# What every desktop has already, or what has to match the machine's own graphics and sound (glibc, GLib, OpenGL, X11,
# Wayland, fontconfig, ...), is left out on purpose: bringing it along breaks more than it fixes. The build therefore
# happens on an old Ubuntu, as a program runs on the glibc it was linked with or a newer one (.github/workflows/ci.yml).

set -euo pipefail

BUILD="$(cd "$1" && pwd)"
rm -rf "$2"
mkdir -p "$2/lib"
BUNDLE="$(cd "$2" && pwd)"
LIB="$BUNDLE/lib"

EXCLUDE='^(ld-linux.*|linux-vdso|libc|libm|libdl|libpthread|librt|libutil|libresolv|libnsl|libcrypt|libgcc_s|libstdc\+\+'
EXCLUDE+='|libGL|libGLX|libGLdispatch|libEGL|libGLESv2|libOpenGL|libgbm|libdrm|libepoxy'
EXCLUDE+='|libX[a-zA-Z0-9]*|libxcb[a-z0-9-]*|libxkbcommon[a-z0-9-]*|libwayland-[a-z]+|libxshmfence'
EXCLUDE+='|libglib-2\.0|libgobject-2\.0|libgio-2\.0|libgmodule-2\.0|libgthread-2\.0'
EXCLUDE+='|libpango-1\.0|libpangocairo-1\.0|libpangoft2-1\.0|libcairo|libcairo-gobject|libgdk_pixbuf-2\.0'
EXCLUDE+='|libharfbuzz|libfontconfig|libfreetype|libfribidi|libpixman-1|libpng16|libjpeg|libtiff|libexpat|libz|libffi'
EXCLUDE+='|libpcre2-8|libpcre|libmount|libblkid|libuuid|libselinux|libsystemd|libdbus-1|libudev|libasound|libcap'
EXCLUDE+='|libgcrypt|libgpg-error|libthai|libdatrie|libcom_err|libgssapi_krb5|libkrb5|libk5crypto|libkeyutils|libcups)(\.|-).*'

# Resolve a library's name: the bundle first, then where the file that needs it looks (PulseAudio keeps a part of itself
# in a folder of its own), then the system's linker cache.
resolve() {
    local name="$1" needed_by="${2:-}" folder
    if [ -e "$LIB/$name" ]; then echo "$LIB/$name"; return; fi
    if [ -n "$needed_by" ]; then
        local paths; paths="$(readelf -d "$needed_by" | sed -n 's/.*R\(UN\)*PATH.*\[\(.*\)\]/\2/p')"
        for folder in ${paths//:/ }; do
            if [ -e "$folder/$name" ]; then echo "$folder/$name"; return; fi
        done
    fi
    /sbin/ldconfig -p | awk -v n="$name" '$1 == n && /x86-64/ && !found { print $NF; found = 1 }'
}

# The call engine is looked for beside the program, and libmpv is loaded by name when something is first played.
cp "$BUILD/raindrop" "$BUILD/libraindrop_media.so" "$BUNDLE/"
mpv=""
for name in libmpv.so.2 libmpv.so.1; do
    mpv="$(resolve "$name")"
    if [ -n "$mpv" ]; then cp -L "$mpv" "$LIB/$name"; break; fi
done
[ -n "$mpv" ] || { echo "libmpv is not installed" >&2; exit 1; }

declare -A SEEN
queue=("$BUNDLE/raindrop" "$BUNDLE/libraindrop_media.so" "$LIB"/*.so*)
expected=()
while [ "${#queue[@]}" -gt 0 ]; do
    file="${queue[0]}"; queue=("${queue[@]:1}")
    for need in $(readelf -d "$file" | sed -n 's/.*Shared library: \[\(.*\)\]/\1/p'); do
        [ -n "${SEEN[$need]:-}" ] && continue
        SEEN[$need]=1
        if [[ "$need" =~ $EXCLUDE ]]; then expected+=("$need"); continue; fi
        path="$(resolve "$need" "$file")"
        if [ -z "$path" ]; then
            echo "$need is missing, which $(basename "$file") needs" >&2
            exit 1
        fi
        [ -e "$LIB/$need" ] || cp -L "$path" "$LIB/$need"
        queue+=("$LIB/$need")
    done
done

# Each looks beside itself, so that nothing has to be set when the app is started.
patchelf --set-rpath '$ORIGIN/lib' "$BUNDLE/raindrop" "$BUNDLE/libraindrop_media.so"
for library in "$LIB"/*.so*; do patchelf --set-rpath '$ORIGIN' "$library"; done

echo "$(find "$LIB" -name '*.so*' | wc -l) libraries come along, $(du -sh "$BUNDLE" | cut -f1) in all."
echo "The desktop has to have: ${expected[*]}"
