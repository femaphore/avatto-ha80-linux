#!/bin/bash
# Build the TFLite Python runtime (tflite_runtime) for musl: Google publishes wheels for
# glibc only, and Alpine has no TFLite package. Builds TensorFlow Lite from source with
# CMake in an arm64 Alpine container (via qemu, so it takes a while).
# Output: build/tflite-musl/tflite_runtime-*.whl, which the Alpine image installs so the
# NPU tests can load Teflon (build-teflon.sh musl) on Alpine as they do on Debian.
set -euo pipefail
HERE=$(cd "$(dirname "$0")/.." && pwd)
TF_TAG=v2.19.0
OUT=$HERE/build/tflite-musl
mkdir -p "$OUT"
# KleidiAI (an optional XNNPACK backend for newer Arm cores) is switched off: the archive
# this TensorFlow release pins no longer matches its checksum. BUILD_FLAGS is set here
# to keep the upstream script from using -march=native, which under qemu is not the Cortex-A55.
exec podman run --rm --platform linux/arm64 --network pasta:-4 --security-opt label=disable \
  -v "$OUT":/work -e TF_TAG="$TF_TAG" docker.io/library/alpine:3.22 sh -euc '
  apk add --no-cache -q bash git build-base cmake samurai linux-headers python3-dev py3-pip py3-setuptools py3-wheel \
    py3-numpy-dev py3-pybind11-dev >/dev/null
  cd /work
  [ -d tensorflow/.git ] || git clone -q --depth 1 -b "$TF_TAG" https://github.com/tensorflow/tensorflow tensorflow
  cd tensorflow
  S=tensorflow/lite/tools/pip_package/build_pip_package_with_cmake.sh
  grep -q XNNPACK_ENABLE_KLEIDIAI $S ||
    sed -i "/-DCMAKE_CXX_FLAGS=\"\${BUILD_FLAGS}\" \\\\\$/a\\      -DXNNPACK_ENABLE_KLEIDIAI=OFF \\\\" $S
  sed -i "s/grep \"_VERSION = \"/grep \"^_VERSION = \"/" $S   # it matched three lines of setup.py
  inc() { python3 -c "$1"; }
  BUILD_FLAGS="-I$(inc "import sysconfig; print(sysconfig.get_paths()[\"include\"])")"
  BUILD_FLAGS="$BUILD_FLAGS -I$(inc "import pybind11; print(pybind11.get_include())") -I$(inc "import numpy; print(numpy.get_include())")"
  # GCC 14 turned these into errors; this XNNPACK release still has code that trips them.
  BUILD_FLAGS="$BUILD_FLAGS -Wno-error=incompatible-pointer-types -Wno-error=int-conversion -Wno-error=implicit-function-declaration"
  # musl has no strtoll_l and friends; FlatBuffers then parses numbers with the C locale calls.
  BUILD_FLAGS="$BUILD_FLAGS -DFLATBUFFERS_LOCALE_INDEPENDENT=0"
  export BUILD_FLAGS
  PYTHON=python3 BUILD_NUM_JOBS=$(nproc) bash $S native
  cp tensorflow/lite/tools/pip_package/gen/tflite_pip/python3/dist/*.whl /work/
  ls -la /work/*.whl
'
