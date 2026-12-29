#!/bin/bash
# Builds the .deb on a Linux build server (armv7, iOS 5 and later), its ssh name is in BUILD_HOST or .build-host. DEBUG=1 writes a log to the app's tmp folder.
set -e
cd "$(dirname "$0")"
HOST=${BUILD_HOST:-$(cat .build-host)}
V=$(sed -n 's/^Version: //p' layout/DEBIAN/control)
DEB=com.aronsz26.trailersfix_${V}${DEBUG:+-debug}_iphoneos-arm.deb
D=layout/Library/MobileSubstrate/DynamicLibraries/TrailersFix.dylib
ssh "$HOST" 'mkdir -p ~/builds/TrailersFix'
COPYFILE_DISABLE=1 tar -cf - --exclude .DS_Store TrailersFix.m root.h layout | ssh "$HOST" 'tar -xf - -C ~/builds/TrailersFix'
ssh "$HOST" "set -e; cd ~/builds/TrailersFix
  ~/toolchains/bin/ios-clang -target armv7-apple-ios5.0 -isysroot ~/builds/sdk/iPhoneOS9.3-armv7.sdk -dynamiclib -O2 -Wall \
    -Wno-deprecated-declarations -Wl,-w -Wl,-flat_namespace ${DEBUG:+-DDEBUG} -framework Foundation -framework Security \
    -install_name /Library/MobileSubstrate/DynamicLibraries/TrailersFix.dylib -o $D TrailersFix.m
  ~/theos/toolchain/linux/iphone/bin/ldid -S $D
  find layout -type d -exec chmod 755 {} +; find layout -type f -exec chmod 644 {} +; chmod 755 $D
  dpkg-deb --root-owner-group -Zgzip -b layout $DEB >/dev/null"
mkdir -p packages
scp -q "$HOST:builds/TrailersFix/$DEB" packages/
echo "packages/$DEB"
