#!/usr/bin/env bash
set -euo pipefail
dnf -y install gcc-c++ cmake ninja-build extra-cmake-modules pkgconf-pkg-config patchelf \
  qt6-qtbase-devel qt6-qtbase-private-devel qt6-qtdeclarative-devel qt6-qtsvg-devel qt6-qttools-devel \
  kf6-{kcoreaddons,ki18n,kconfig,kio,kiconthemes,knotifications,kcrash,kdbusaddons,kstatusnotifieritem,kirigami,kirigami-addons}-devel \
  layer-shell-qt-devel libcanberra-devel boost-filesystem librsvg2 libarchive squashfuse-libs \
  dbus-daemon cpio rpm-build glibc-utils dejavu-sans-fonts
recipe="$PWD/recipe/.github/fedora"
out="$PWD/out/appimagemanager"
mkdir -p sdk "$out"
# Fedora's base repositories lack these four libraries. Extract only the exact
# reviewed OBS packages. Never enable that repository or execute RPM scripts.
(
  cd sdk
  # OBS rebuilds can change the signed RPM header without changing any files.
  # Verify the complete uncompressed payload before extracting anything.
  while read -r _ payload; do
    rpm=${payload%.cpio}
    curl -fsSL --retry 3 "https://downloadcontent.opensuse.org/repositories/home:/AndnoVember:/Fedora/Fedora_44/x86_64/$rpm" -o "$rpm"
    rpm2cpio "$rpm" > "$payload"
  done < "$recipe/rpms.sha256"
  sha256sum --check "$recipe/rpms.sha256"
  for payload in *.cpio; do cpio -idm --no-absolute-filenames < "$payload"; done
  cat > libappimageConfig.cmake <<'CMAKE'
add_library(libappimage SHARED IMPORTED)
set_target_properties(libappimage PROPERTIES
    IMPORTED_LOCATION "${CMAKE_CURRENT_LIST_DIR}/usr/lib64/libappimage.so"
    INTERFACE_INCLUDE_DIRECTORIES "${CMAKE_CURRENT_LIST_DIR}/usr/include")
CMAKE
)
export LD_LIBRARY_PATH="$PWD/sdk/usr/lib64"
cmake -S source -B build -G Ninja -DCMAKE_BUILD_TYPE=Release \
  -DCMAKE_INSTALL_PREFIX="$out" -DKDE_INSTALL_USE_QT_SYS_PATHS=OFF -DKDE_INSTALL_LIBDIR=lib64 \
  -Dlibappimage_DIR="$PWD/sdk" -DCMAKE_POSITION_INDEPENDENT_CODE=ON -DBUILD_TESTING=ON
cmake --build build --parallel 3
export QT_QPA_PLATFORM=offscreen QT_QUICK_BACKEND=software XDG_RUNTIME_DIR
XDG_RUNTIME_DIR=$(mktemp -d)
dbus-run-session -- ctest --test-dir build --timeout 120 --output-on-failure
cmake --install build --strip
unset LD_LIBRARY_PATH
cp source/LICENSE "$out/"
cp -a sdk/usr/lib64/{libappimage.so.1.0*,libXdgUtils*.so.1.0.1} /usr/lib64/libsquashfuse.so.0* "$out/lib64/"
mkdir -p "$out/share/licenses"
cp -a sdk/usr/share/licenses/* /usr/share/licenses/squashfuse-libs "$out/share/licenses/"
cd "$out"
patchelf --set-rpath '$ORIGIN/../lib64' bin/appimagemanager
patchelf --set-rpath '$ORIGIN' lib64/libappimagemanager_qml.so
patchelf --set-rpath '$ORIGIN/../..' lib64/qml/appimagemanager/appimagemanager_qmlplugin.so
patchelf --set-rpath '$ORIGIN' lib64/libappimage.so.1.0.3
sed -i 's|^Exec=.*|Exec=appimagemanager --daemon|' share/dbus-1/services/io.github.appimagemanager.Daemon.service
rm -f share/icons/hicolor/icon-theme.cache
ldd -r bin/appimagemanager > ../../linked.txt
if grep -E 'not found|undefined symbol' ../../linked.txt; then exit 1; fi
dbus-run-session -- bin/appimagemanager --version
