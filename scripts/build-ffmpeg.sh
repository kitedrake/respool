#!/bin/sh
# Builds the two FFmpeg tools Respool runs (ffmpeg and ffprobe) from pinned official sources, universal (Apple silicon
# and Intel), and prints the folder holding them (bin/, licenses/, SOURCES.txt) as its last line. build.sh and test.sh
# call it. Finished work is kept, so after the first run (about 20–30 minutes) it returns at once.
# `--out-dir` only prints where this recipe's build goes (scripts/ffmpeg-prebuilt.sh uses it).
#
# The folder also gets FFmpeg-sources.tar: every source the build used, exactly as fetched, which the release
# workflow attaches to each release (the GPL asks that whoever gets the app can get these).
#
# Needs Xcode or the Command Line Tools, and from Homebrew:
#   brew install nasm pkgconf meson cmake ninja autoconf automake libtool
# Downloads and builds go to ~/Library/Caches/Kitedrake/respool-ffmpeg (RESPOOL_FFMPEG_CACHE moves it). Every library is
# linked in statically, so the tools need nothing outside the app. x264 and x265 are GPL, which makes these builds
# GPL v3, like Respool itself; SOURCES.txt and licenses/ go into the app with them.
set -eu
cd "$(dirname "$0")/.."

# MARK: Pinned sources. Tarballs are checked against their SHA-256; Git sources are checked out by commit.
FFMPEG_VERSION=9.1
FFMPEG_URL=https://ffmpeg.org/releases/ffmpeg-$FFMPEG_VERSION.tar.xz
FFMPEG_SHA256=1a4d394ae63d190a526cd052eb4415c156b5c5e2df37efab41a7de0b8fde2433
X264_REPO=https://code.videolan.org/videolan/x264.git
X264_COMMIT=b35605ace3ddf7c1a5d67a2eb553f034aef41d55   # the stable branch, 2025-06-08
X265_VERSION=4.2
X265_URL=https://bitbucket.org/multicoreware/x265_git/downloads/x265_$X265_VERSION.tar.gz
X265_SHA256=40b1ea0453e0309f0eba934e0ddf533f8f6295966679e8894e8f1c1c8d5e1210
SVTAV1_REPO=https://gitlab.com/AOMediaCodec/SVT-AV1.git
SVTAV1_COMMIT=e3d63405f9ba8219913a7276c2c47d10e5d022fe   # v4.3.0
DAV1D_VERSION=1.5.5
DAV1D_URL=https://downloads.videolan.org/pub/videolan/dav1d/$DAV1D_VERSION/dav1d-$DAV1D_VERSION.tar.xz
DAV1D_SHA256=ca96b1d0ba3f01f55de7231d775892b64994ba061aaeeaaa4f662a390b3abf9e
ZIMG_REPO=https://github.com/sekrit-twc/zimg.git
ZIMG_COMMIT=f819b14e8f39d1282400b0d9543e8ef73c1b2bbd    # release-3.0.6
OPUS_VERSION=1.6.1
OPUS_URL=https://downloads.xiph.org/releases/opus/opus-$OPUS_VERSION.tar.gz
OPUS_SHA256=6ffcb593207be92584df15b32466ed64bbec99109f007c82205f0194572411a1

# What FFmpeg is built with. Nothing is picked up from the build Mac by chance (--disable-autodetect): only Apple's
# frameworks named here and the libraries above. No network protocols, capture devices or player; the only input
# device is lavfi (generated test pictures and tones, for the self-test).
FFMPEG_FLAGS="--enable-gpl --enable-version3 --disable-autodetect --enable-pthreads
  --enable-videotoolbox --enable-audiotoolbox --enable-zlib --enable-bzlib --enable-iconv
  --enable-libx264 --enable-libx265 --enable-libsvtav1 --enable-libdav1d --enable-libzimg --enable-libopus
  --disable-ffplay --disable-doc --disable-debug --disable-network --disable-indevs --enable-indev=lavfi --disable-outdevs"
# ffprobe only reads files, so it gets a second, much smaller build: no encoders, muxers, filters or devices, and of
# the libraries only dav1d (to read AV1). That keeps about 60 MB out of the app.
FFPROBE_FLAGS="--enable-gpl --enable-version3 --disable-autodetect --enable-pthreads --enable-zlib --enable-bzlib --enable-iconv
  --enable-libdav1d --disable-programs --enable-ffprobe --disable-doc --disable-debug --disable-network --disable-devices
  --disable-encoders --disable-muxers --disable-filters --disable-hwaccels"
# Bump to rebuild everything after changing how a library is built.
RECIPE=1

ARCHS="arm64 x86_64"
export MACOSX_DEPLOYMENT_TARGET=13.0
cache="${RESPOOL_FFMPEG_CACHE:-$HOME/Library/Caches/Kitedrake/respool-ffmpeg}"
src="$cache/src"
key="$(printf '%s\n' "$RECIPE $FFMPEG_SHA256 $X264_COMMIT $X265_SHA256 $SVTAV1_COMMIT $DAV1D_SHA256 $ZIMG_COMMIT $OPUS_SHA256" \
  "$FFMPEG_FLAGS" "$ARCHS $MACOSX_DEPLOYMENT_TARGET" | shasum -a 256 | cut -c1-12)"
probe_key="$(printf '%s\n' "$key" "$FFPROBE_FLAGS" | shasum -a 256 | cut -c1-12)"
out="$cache/out/$probe_key"
if [ "${1:-}" = "--out-dir" ]; then
  echo "$out"
  exit 0
fi
if [ -x "$out/bin/ffmpeg" ] && [ -x "$out/bin/ffprobe" ] && [ -f "$out/SOURCES.txt" ] && [ -f "$out/FFmpeg-sources.tar" ]; then
  echo "$out"
  exit 0
fi

if [ -d /Applications/Xcode.app/Contents/Developer ] && [ -z "${DEVELOPER_DIR:-}" ]; then
  export DEVELOPER_DIR=/Applications/Xcode.app/Contents/Developer
fi
# Homebrew's libtool is installed as glibtoolize; zimg's autogen needs it under its own name.
for dir in /opt/homebrew/opt/libtool/libexec/gnubin /usr/local/opt/libtool/libexec/gnubin /opt/homebrew/bin /usr/local/bin; do
  [ -d "$dir" ] && PATH="$PATH:$dir"
done
export PATH
missing=""
for tool in nasm pkgconf meson cmake ninja autoreconf libtoolize; do
  command -v "$tool" >/dev/null 2>&1 || missing="$missing $tool"
done
if [ -n "$missing" ]; then
  echo "Building FFmpeg needs:$missing. Install them with: brew install nasm pkgconf meson cmake ninja autoconf automake libtool" >&2
  exit 1
fi
jobs="$(sysctl -n hw.ncpu)"
mkdir -p "$src"

log() { echo "[build-ffmpeg] $*" >&2; }

fetch_tar() {  # url sha256
  file="$src/$(basename "$1")"
  if [ ! -f "$file" ] || ! echo "$2  $file" | shasum -a 256 -c >/dev/null 2>&1; then
    log "Downloading $1"
    curl -fsSL --retry 3 -o "$file.part" "$1"
    mv "$file.part" "$file"
  fi
  echo "$2  $file" | shasum -a 256 -c >/dev/null 2>&1 || { log "$file doesn't match its SHA-256 ($2)."; exit 1; }
}

fetch_git() {  # name repo commit
  dir="$src/$1-$3"
  if [ ! -f "$dir/.respool-fetched" ]; then
    log "Fetching $2 at $3"
    rm -rf "$dir"
    git clone --quiet --no-checkout "$2" "$dir"
    git -C "$dir" -c advice.detachedHead=false checkout --quiet "$3"
    git -C "$dir" submodule --quiet update --init --recursive
    touch "$dir/.respool-fetched"
  fi
  [ "$(git -C "$dir" rev-parse HEAD)" = "$3" ] || { log "$dir isn't at $3."; exit 1; }
}

fetch_tar "$FFMPEG_URL" "$FFMPEG_SHA256"
fetch_tar "$X265_URL" "$X265_SHA256"
fetch_tar "$DAV1D_URL" "$DAV1D_SHA256"
fetch_tar "$OPUS_URL" "$OPUS_SHA256"
fetch_git x264 "$X264_REPO" "$X264_COMMIT"
fetch_git svt-av1 "$SVTAV1_REPO" "$SVTAV1_COMMIT"
fetch_git zimg "$ZIMG_REPO" "$ZIMG_COMMIT"

native="$(uname -m)"

# Builds every library and FFmpeg for one architecture into $cache/build/<arch>/prefix. Each step leaves a stamp
# named after what it built, so a later run skips it.
build_arch() {
  arch="$1"
  base="$cache/build/$arch"
  prefix="$base/prefix"
  work="$base/work"
  stamps="$base/stamps"
  mkdir -p "$prefix/lib/pkgconfig" "$prefix/include" "$work" "$stamps"
  case "$arch" in
    arm64) triple=aarch64-apple-darwin; ffarch=aarch64; cpu=aarch64 ;;
    x86_64) triple=x86_64-apple-darwin; ffarch=x86_64; cpu=x86_64 ;;
  esac
  cc="clang -arch $arch"
  cxx="clang++ -arch $arch"
  # Building for the other processor is cross-compiling: CMake and Meson need to be told, and FFmpeg too.
  cmake_cross=""
  meson_cross=""
  ffmpeg_cross=""
  if [ "$arch" != "$native" ]; then
    cmake_cross="-DCMAKE_SYSTEM_NAME=Darwin -DCMAKE_SYSTEM_PROCESSOR=$cpu"
    meson_cross="--cross-file=$work/meson-cross.txt"
    ffmpeg_cross="--enable-cross-compile"
    cat > "$work/meson-cross.txt" <<EOF
[binaries]
c = ['clang', '-arch', '$arch']
cpp = ['clang++', '-arch', '$arch']
ar = 'ar'
strip = 'strip'
nasm = 'nasm'
pkg-config = 'pkgconf'

[host_machine]
system = 'darwin'
cpu_family = '$cpu'
cpu = '$cpu'
endian = 'little'
EOF
  fi
  cmake_common="-G Ninja -DCMAKE_BUILD_TYPE=Release -DCMAKE_OSX_ARCHITECTURES=$arch -DCMAKE_OSX_DEPLOYMENT_TARGET=$MACOSX_DEPLOYMENT_TARGET
    -DCMAKE_INSTALL_PREFIX=$prefix -DCMAKE_INSTALL_LIBDIR=lib -DCMAKE_POLICY_VERSION_MINIMUM=3.5 -DCMAKE_PREFIX_PATH=$prefix $cmake_cross"
  export PKG_CONFIG_LIBDIR="$prefix/lib/pkgconfig"
  unset PKG_CONFIG_PATH || true

  stamp="$stamps/opus-$OPUS_SHA256-$RECIPE"
  if [ ! -f "$stamp" ]; then
    log "$arch: Opus"
    rm -rf "$work/opus" && mkdir "$work/opus" && tar -xf "$src/opus-$OPUS_VERSION.tar.gz" -C "$work/opus" --strip-components 1
    (cd "$work/opus" && ./configure --host=$triple --prefix="$prefix" --disable-shared --enable-static --disable-doc \
       --disable-extra-programs CC="$cc" CFLAGS="-O2" && make -j"$jobs" && make install)
    touch "$stamp"
  fi

  stamp="$stamps/zimg-$ZIMG_COMMIT-$RECIPE"
  if [ ! -f "$stamp" ]; then
    log "$arch: zimg"
    rm -rf "$work/zimg" && cp -R "$src/zimg-$ZIMG_COMMIT" "$work/zimg"
    (cd "$work/zimg" && ./autogen.sh && ./configure --host=$triple --prefix="$prefix" --disable-shared --enable-static \
       CC="$cc" CXX="$cxx" CFLAGS="-O2" CXXFLAGS="-O2" && make -j"$jobs" && make install)
    touch "$stamp"
  fi

  stamp="$stamps/x264-$X264_COMMIT-$RECIPE"
  if [ ! -f "$stamp" ]; then
    log "$arch: x264"
    rm -rf "$work/x264" && cp -R "$src/x264-$X264_COMMIT" "$work/x264"
    # On Intel the assembler is nasm, which takes no -arch; on Apple silicon it is clang.
    asflags=""
    [ "$arch" = arm64 ] && asflags="-arch arm64"
    (cd "$work/x264" && CC=clang ./configure --host=$triple --prefix="$prefix" --enable-static --enable-pic --disable-cli \
       --disable-opencl --extra-cflags="-arch $arch" --extra-asflags="$asflags" --extra-ldflags="-arch $arch" \
       && make -j"$jobs" && make install-lib-static)
    touch "$stamp"
  fi

  stamp="$stamps/x265-$X265_SHA256-$RECIPE"
  if [ ! -f "$stamp" ]; then
    log "$arch: x265 (8 and 10 bit)"
    rm -rf "$work/x265" && mkdir "$work/x265" && tar -xf "$src/x265_$X265_VERSION.tar.gz" -C "$work/x265" --strip-components 1
    x265="$work/x265"
    # 10-bit first, as a static library without its own C API, then the 8-bit library that links it in, then one
    # archive holding both: libx265 picks the depth per encode.
    cmake -S "$x265/source" -B "$x265/build10" $cmake_common -DHIGH_BIT_DEPTH=ON -DEXPORT_C_API=OFF -DENABLE_SHARED=OFF \
      -DENABLE_CLI=OFF >&2
    ninja -C "$x265/build10" >&2
    mkdir -p "$x265/build8"
    cp "$x265/build10/libx265.a" "$x265/build8/libx265_main10.a"
    cmake -S "$x265/source" -B "$x265/build8" $cmake_common -DENABLE_SHARED=OFF -DENABLE_CLI=OFF -DLINKED_10BIT=ON \
      -DEXTRA_LIB=x265_main10.a -DEXTRA_LINK_FLAGS=-L. >&2
    ninja -C "$x265/build8" >&2
    ninja -C "$x265/build8" install >&2
    libtool -static -o "$prefix/lib/libx265.a" "$x265/build8/libx265.a" "$x265/build8/libx265_main10.a" 2>/dev/null
    touch "$stamp"
  fi

  stamp="$stamps/svt-av1-$SVTAV1_COMMIT-$RECIPE"
  if [ ! -f "$stamp" ]; then
    log "$arch: SVT-AV1"
    rm -rf "$work/svt-av1"
    cmake -S "$src/svt-av1-$SVTAV1_COMMIT" -B "$work/svt-av1" $cmake_common -DBUILD_SHARED_LIBS=OFF -DBUILD_APPS=OFF \
      -DBUILD_TESTING=OFF -DSVT_AV1_LTO=OFF >&2
    ninja -C "$work/svt-av1" install >&2
    touch "$stamp"
  fi

  stamp="$stamps/dav1d-$DAV1D_SHA256-$RECIPE"
  if [ ! -f "$stamp" ]; then
    log "$arch: dav1d"
    rm -rf "$work/dav1d" && mkdir "$work/dav1d" && tar -xf "$src/dav1d-$DAV1D_VERSION.tar.xz" -C "$work/dav1d" --strip-components 1
    (cd "$work/dav1d" && meson setup build $meson_cross --prefix="$prefix" --libdir=lib --default-library=static \
       --buildtype=release -Denable_tools=false -Denable_tests=false -Denable_examples=false && ninja -C build install)
    touch "$stamp"
  fi

  stamp="$stamps/ffmpeg-$key"
  if [ ! -f "$stamp" ]; then
    log "$arch: FFmpeg"
    rm -rf "$work/ffmpeg" && mkdir "$work/ffmpeg" && tar -xf "$src/ffmpeg-$FFMPEG_VERSION.tar.xz" -C "$work/ffmpeg" --strip-components 1
    # shellcheck disable=SC2086
    (cd "$work/ffmpeg" && ./configure --prefix="$prefix" --arch=$ffarch --target-os=darwin $ffmpeg_cross \
       --cc="$cc" --cxx="$cxx" --pkg-config=pkgconf --pkg-config-flags=--static \
       --extra-cflags="-I$prefix/include" --extra-ldflags="-L$prefix/lib" --extra-libs="-lc++ -liconv" $FFMPEG_FLAGS \
       && make -j"$jobs" && make install)
    touch "$stamp"
  fi

  stamp="$stamps/ffprobe-$probe_key"
  if [ ! -f "$stamp" ]; then
    log "$arch: ffprobe"
    rm -rf "$work/ffprobe" && mkdir "$work/ffprobe" && tar -xf "$src/ffmpeg-$FFMPEG_VERSION.tar.xz" -C "$work/ffprobe" --strip-components 1
    # shellcheck disable=SC2086
    (cd "$work/ffprobe" && ./configure --arch=$ffarch --target-os=darwin $ffmpeg_cross \
       --cc="$cc" --cxx="$cxx" --pkg-config=pkgconf --pkg-config-flags=--static \
       --extra-cflags="-I$prefix/include" --extra-ldflags="-L$prefix/lib" --extra-libs="-liconv" $FFPROBE_FLAGS \
       && make -j"$jobs" ffprobe && strip -x ffprobe && mkdir -p "$base/probe" && cp ffprobe "$base/probe/ffprobe")
    touch "$stamp"
  fi
}

# Both architectures at once, each with its own log.
pids=""
for arch in $ARCHS; do
  mkdir -p "$cache/build/$arch"
  log "Building for $arch (log: $cache/build/$arch/build.log)"
  (build_arch "$arch") > "$cache/build/$arch/build.log" 2>&1 &
  pids="$pids $!"
done
failed=0
for pid in $pids; do wait "$pid" || failed=1; done
if [ "$failed" -ne 0 ]; then
  for arch in $ARCHS; do
    log "--- end of $cache/build/$arch/build.log"
    tail -25 "$cache/build/$arch/build.log" >&2
  done
  exit 1
fi

rm -rf "$out.part"
mkdir -p "$out.part/bin" "$out.part/licenses"
set --
for arch in $ARCHS; do set -- "$@" "$cache/build/$arch/prefix/bin/ffmpeg"; done
lipo -create "$@" -output "$out.part/bin/ffmpeg"
set --
for arch in $ARCHS; do set -- "$@" "$cache/build/$arch/probe/ffprobe"; done
lipo -create "$@" -output "$out.part/bin/ffprobe"
first="$cache/build/$(echo $ARCHS | cut -d' ' -f1)/work"
cp "$first/ffmpeg/COPYING.GPLv3" "$out.part/licenses/FFmpeg-COPYING.GPLv3.txt"
cp "$first/ffmpeg/LICENSE.md" "$out.part/licenses/FFmpeg-LICENSE.md"
cp "$first/x264/COPYING" "$out.part/licenses/x264-COPYING.txt"
cp "$first/x265/COPYING" "$out.part/licenses/x265-COPYING.txt"
cp "$src/svt-av1-$SVTAV1_COMMIT/LICENSE.md" "$out.part/licenses/SVT-AV1-LICENSE.md"
cp "$src/svt-av1-$SVTAV1_COMMIT/PATENTS.md" "$out.part/licenses/SVT-AV1-PATENTS.md"
cp "$first/dav1d/COPYING" "$out.part/licenses/dav1d-COPYING.txt"
cp "$first/zimg/COPYING" "$out.part/licenses/zimg-COPYING.txt"
cp "$first/opus/COPYING" "$out.part/licenses/Opus-COPYING.txt"
cat > "$out.part/SOURCES.txt" <<EOF
Respool runs ffmpeg and ffprobe, built from these unmodified sources by scripts/build-ffmpeg.sh in Respool's source
repository, universal (arm64 and x86_64), with every library linked in statically. The build is GPL v3.

FFmpeg $FFMPEG_VERSION   $FFMPEG_URL   SHA-256 $FFMPEG_SHA256
x264        $X264_REPO   commit $X264_COMMIT
x265 $X265_VERSION    $X265_URL   SHA-256 $X265_SHA256
SVT-AV1     $SVTAV1_REPO   commit $SVTAV1_COMMIT (v4.3.0)
dav1d $DAV1D_VERSION $DAV1D_URL   SHA-256 $DAV1D_SHA256
zimg        $ZIMG_REPO   commit $ZIMG_COMMIT (release-3.0.6)
Opus $OPUS_VERSION  $OPUS_URL   SHA-256 $OPUS_SHA256

FFmpeg configure flags for ffmpeg: $(echo $FFMPEG_FLAGS)
FFmpeg configure flags for ffprobe: $(echo $FFPROBE_FLAGS)

Each Respool release at https://github.com/kitedrake/respool/releases has these exact sources attached
(Respool-<version>-FFmpeg-sources.tar), with this file and scripts/build-ffmpeg.sh to build them the same way.
EOF
# The sources as used: the downloaded tarballs, and the Git checkouts (submodules included) without their history.
log "Packing the sources"
sources="$out.part/FFmpeg-sources"
mkdir -p "$sources"
for url in "$FFMPEG_URL" "$X265_URL" "$DAV1D_URL" "$OPUS_URL"; do cp "$src/$(basename "$url")" "$sources/"; done
for name in "x264-$X264_COMMIT" "svt-av1-$SVTAV1_COMMIT" "zimg-$ZIMG_COMMIT"; do
  tar -C "$src" --uid 0 --gid 0 --numeric-owner --exclude .git --exclude .respool-fetched -cJf "$sources/$name.tar.xz" "$name"
done
cp "$out.part/SOURCES.txt" scripts/build-ffmpeg.sh "$sources/"
# Owner 0 and no user names: the archive is published.
tar -C "$out.part" --uid 0 --gid 0 --numeric-owner -cf "$out.part/FFmpeg-sources.tar" FFmpeg-sources
rm -rf "$sources"
rm -rf "$out"
mv "$out.part" "$out"
log "Built ffmpeg and ffprobe ($(du -sh "$out/bin" | cut -f1) for both)"
echo "$out"
