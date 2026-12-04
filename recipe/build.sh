#!/bin/bash
set -ex

if [[ "$target_platform" == osx-* ]]; then
    ls -al ${CONDA_BUILD_SYSROOT}
    CMAKE_ARGS="$CMAKE_ARGS -DDARWIN_osx_ARCHS=x86_64;arm64 -DCOMPILER_RT_ENABLE_IOS=Off"
    CMAKE_ARGS="$CMAKE_ARGS -DDARWIN_macosx_CACHED_SYSROOT=${CONDA_BUILD_SYSROOT} -DDARWIN_macosx_OVERRIDE_SDK_VERSION=${MACOSX_SDK_VERSION}"
    unset CFLAGS
    unset CXXFLAGS
    ln -sf $(which $LIPO) $BUILD_PREFIX/bin/lipo
    ln -sf $(which $LD) $BUILD_PREFIX/bin/ld
    # Use the system libc++ which has dual arch
    cp ${CONDA_BUILD_SYSROOT}/usr/lib/libc++.tbd ${PREFIX}/lib/
    rm ${PREFIX}/lib/libc++.dylib
fi

if [[ "$target_platform" == linux* ]]; then
    export CFLAGS="$CFLAGS -D__STDC_FORMAT_MACROS=1"
    export CPPFLAGS="$CPPFLAGS -D__STDC_FORMAT_MACROS=1"
    export CXXFLAGS="$CXXFLAGS -D__STDC_FORMAT_MACROS=1"
fi

mkdir build
cd build

if [[ "${PKG_VERSION}" == *rc* ]]; then
  export PKG_VERSION=${PKG_VERSION::${#PKG_VERSION}-4}
fi

MAJOR_VER=$(echo ${PKG_VERSION} | cut -d "." -f1)

INSTALL_PREFIX=${PREFIX}/lib/clang/${MAJOR_VER}

# keep the old lib/clang/<major>/lib/<os>/ layout for v23;
# from v24 on, use upstream's default per-target runtime dirs
if [[ ${MAJOR_VER} -lt 24 ]]; then
    CMAKE_ARGS="$CMAKE_ARGS -DLLVM_ENABLE_PER_TARGET_RUNTIME_DIR=OFF"
fi

# make sure we use our pre-built libcxx, see
# https://github.com/llvm/llvm-project/blame/llvmorg-14.0.0/compiler-rt/CMakeLists.txt#L178-L181
export CMAKE_CXX_FLAGS="$CMAKE_CXX_FLAGS -stdlib=libcxx"
# the following option is confusingly named; it means not rebuild libcxx, see
# https://github.com/llvm/llvm-project/blame/llvmorg-14.0.0/compiler-rt/CMakeLists.txt#L607-L608
CMAKE_ARGS="$CMAKE_ARGS -DCOMPILER_RT_USE_LIBCXX=OFF"

# point compiler-rt to correct C++ stdlib
if [[ "$target_platform" == osx-* ]]; then
    CMAKE_ARGS="$CMAKE_ARGS -DCOMPILER_RT_HAS_LIBCXX=1"
else
    CMAKE_ARGS="$CMAKE_ARGS -DCOMPILER_RT_HAS_LIBSTDCXX=1"
fi

cmake \
    -G "Ninja" \
    -DCMAKE_BUILD_TYPE="Release" \
    -DCMAKE_DISABLE_FIND_PACKAGE_hsa-runtime64=ON \
    -DLLVM_ENABLE_RUNTIMES=compiler-rt \
    -DCOMPILER_RT_INCLUDE_TESTS=OFF \
    ${CMAKE_ARGS} \
    -DCMAKE_PREFIX_PATH:PATH="${PREFIX}" \
    -DCMAKE_INSTALL_PREFIX:PATH="${INSTALL_PREFIX}" \
    -DCMAKE_RUNTIME_OUTPUT_DIRECTORY:PATH="${INSTALL_PREFIX}/lib" \
    -DCMAKE_ARCHIVE_OUTPUT_DIRECTORY:PATH="${INSTALL_PREFIX}/lib" \
    -DCMAKE_MODULE_PATH:PATH="${PREFIX}/lib/cmake" \
    -DCOMPILER_RT_DEFAULT_TARGET_TRIPLE=$HOST \
    "${SRC_DIR}"/runtimes

# Build step
cmake --build .

# Install step
cmake --install .

# Clean up after build
rm -rf "${PREFIX}/lib/libc++.tbd"

# Move this test to clang
# if [[ "$target_platform" == "$build_platform" ]]; then
#   RESOURCE_DIR=$(${PREFIX}/bin/clang -print-resource-dir)
#   if [[ "${RESOURCE_DIR}" != "${INSTALL_PREFIX}" ]]; then
#     echo "Wrong install prefix (${INSTALL_PREFIX}). Should match ${RESOURCE_DIR}"
#     exit 1
#   fi
# fi

mkdir -p ${PREFIX}/lib
if [[ "${target_platform}" == "linux-"* ]]; then
  cp ${INSTALL_PREFIX}/lib/linux/libclang_rt*.so ${PREFIX}/lib
elif [[ "${target_platform}" == "osx-"* ]]; then
  cp ${INSTALL_PREFIX}/lib/darwin/libclang_rt*.dylib ${PREFIX}/lib
fi

# wasi builtins (baremetal, per-target runtime dir), like Arch wasi-compiler-rt
CLANG_BIN=$(which clang)
CLANGXX_BIN=$(which clang++ || which clangxx || echo ${BUILD_PREFIX}/bin/clang++)
LLVM_AR_BIN=$(which llvm-ar || ls ${BUILD_PREFIX}/bin/llvm-ar* | head -n1)
LLVM_RANLIB_BIN=$(which llvm-ranlib || ls ${BUILD_PREFIX}/bin/llvm-ranlib* | head -n1)

"${CLANG_BIN}" --version
"${LLVM_AR_BIN}" --version

cmake \
    -S "${SRC_DIR}"/compiler-rt -B build-wasip1 -G Ninja \
    -DCMAKE_BUILD_TYPE=Release \
    -DCMAKE_INSTALL_PREFIX=${PREFIX} \
    -DCMAKE_PREFIX_PATH=${PREFIX} \
    -DCMAKE_AR=${LLVM_AR_BIN} \
    -DCMAKE_RANLIB=${LLVM_RANLIB_BIN} \
    -DCMAKE_ASM_COMPILER=${CLANG_BIN} \
    -DCMAKE_C_COMPILER=${CLANG_BIN} \
    -DCMAKE_CXX_COMPILER=${CLANGXX_BIN} \
    -DCMAKE_C_COMPILER_WORKS=ON \
    -DCMAKE_CXX_COMPILER_WORKS=ON \
    -DCMAKE_C_LINKER_DEPFILE_SUPPORTED=OFF \
    -DCMAKE_CXX_LINKER_DEPFILE_SUPPORTED=OFF \
    -DCMAKE_SYSTEM_NAME=WASI \
    -DCMAKE_SYSTEM_PROCESSOR=wasm32 \
    -DCMAKE_SYSTEM_VERSION=1 \
    -DCMAKE_TRY_COMPILE_TARGET_TYPE=STATIC_LIBRARY \
    -DCMAKE_C_FLAGS=-fno-exceptions \
    -DCMAKE_CXX_FLAGS=-fno-exceptions \
    -DCOMPILER_RT_BAREMETAL_BUILD=ON \
    -DCOMPILER_RT_STANDALONE_BUILD=ON \
    -DLLVM_DIR=${PREFIX}/lib/cmake/llvm \
    -DLLVM_CONFIG_PATH=${PREFIX}/bin/llvm-config \
    -DCMAKE_MODULE_PATH=${PREFIX}/lib/cmake \
    -DCOMPILER_RT_BUILD_CTX_PROFILE=OFF \
    -DCOMPILER_RT_BUILD_GWP_ASAN=OFF \
    -DCOMPILER_RT_BUILD_LIBFUZZER=OFF \
    -DCOMPILER_RT_BUILD_MEMPROF=OFF \
    -DCOMPILER_RT_BUILD_ORC=OFF \
    -DCOMPILER_RT_BUILD_PROFILE=OFF \
    -DCOMPILER_RT_BUILD_SANITIZERS=OFF \
    -DCOMPILER_RT_BUILD_XRAY=OFF \
    -DCOMPILER_RT_DEFAULT_TARGET_ONLY=ON \
    -DCOMPILER_RT_HAS_FPIC_FLAG=OFF \
    -DCOMPILER_RT_INCLUDE_TESTS=OFF \
    -DCOMPILER_RT_INSTALL_PATH=${INSTALL_PREFIX} \
    -DLLVM_ENABLE_PER_TARGET_RUNTIME_DIR=ON \
    -DCMAKE_C_COMPILER_TARGET=wasm32-wasip1 \
    -DCMAKE_CXX_COMPILER_TARGET=wasm32-wasip1 \
    -DCMAKE_ASM_COMPILER_TARGET=wasm32-wasip1

cmake --build build-wasip1
cmake --install build-wasip1

# compat symlinks like Arch (wasi, wasip2, without unknown-)
pushd ${INSTALL_PREFIX}/lib
for d in wasm32-unknown-wasip1 wasm32-wasip1; do
  if [[ -d ${d} ]]; then
    ln -sfn ${d} wasm32-unknown-wasi || true
    ln -sfn ${d} wasm32-wasi || true
    ln -sfn ${d} wasm32-unknown-wasip2 || true
    ln -sfn ${d} wasm32-wasip2 || true
    break
  fi
done
popd
ls -R ${INSTALL_PREFIX}/lib | head -n 100
