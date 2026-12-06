#!/bin/bash
# Build the out-of-tree drivers against the kernel built by build-kernel.sh and install
# them into build/out/modules. Run fetch-drivers.sh first.
set -uo pipefail
HERE=$(cd "$(dirname "$0")/.." && pwd)
KVER=$(cat "$HERE/configs/kernel-version")
exec podman run --rm --network pasta:-4 -v "$HERE":/src:Z -w /src/build ha80-kbuild bash -uc '
  K=/src/build/linux-'"$KVER"'
  REL=$(cat /src/build/out/kernel.release)
  DEST=/src/build/out/modules/lib/modules/$REL/extra
  mkdir -p $DEST
  status=0
  build() {  # name, module dir, extra make args...
    local name=$1 dir=$2; shift 2
    echo "=== $name"
    if make -s -C $K M=$dir "$@" modules > /src/build/$name-build.log 2>&1; then
      find $dir -name "*.ko" -exec cp -v {} $DEST/ \; | sed "s|.*/||; s|.$||"
    else
      echo "FAILED (see build/$name-build.log)"; tail -15 /src/build/$name-build.log; status=1
    fi
  }
  chmod +x /src/build/drivers/swt6621s/src/cc-wrapper.sh
  build swt6621s /src/build/drivers/swt6621s/src CC=/src/build/drivers/swt6621s/src/cc-wrapper.sh
  cp /src/drivers/tm16xx.Kbuild /src/build/drivers/tm16xx/drivers/auxdisplay/Kbuild
  build tm16xx   /src/build/drivers/tm16xx/drivers/auxdisplay
  build rocket   /src/build/drivers/rocket/module
  aarch64-linux-gnu-strip --strip-debug $DEST/*.ko 2>/dev/null
  depmod -b /src/build/out/modules $REL
  ls -la $DEST
  exit $status
'
