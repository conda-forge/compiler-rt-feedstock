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

if [[ "$target_platform" == wasi-* ]]; then
    # There's no activated cross-compiler for wasi; drive clang directly
    # and build only the (baremetal) builtins.
    WASI_TRIPLE=wasm32-unknown-wasip1
    unset CFLAGS CXXFLAGS CPPFLAGS LDFLAGS
    CMAKE_ARGS="$CMAKE_ARGS -DCMAKE_C_COMPILER=${BUILD_PREFIX}/bin/clang"
    CMAKE_ARGS="$CMAKE_ARGS -DCMAKE_CXX_COMPILER=${BUILD_PREFIX}/bin/clang++"
    CMAKE_ARGS="$CMAKE_ARGS -DCMAKE_ASM_COMPILER=${BUILD_PREFIX}/bin/clang"
    CMAKE_ARGS="$CMAKE_ARGS -DCMAKE_AR=${BUILD_PREFIX}/bin/llvm-ar"
    CMAKE_ARGS="$CMAKE_ARGS -DCMAKE_RANLIB=${BUILD_PREFIX}/bin/llvm-ranlib"
    CMAKE_ARGS="$CMAKE_ARGS -DCMAKE_NM=${BUILD_PREFIX}/bin/llvm-nm"
    CMAKE_ARGS="$CMAKE_ARGS -DCMAKE_C_COMPILER_TARGET=${WASI_TRIPLE}"
    CMAKE_ARGS="$CMAKE_ARGS -DCMAKE_CXX_COMPILER_TARGET=${WASI_TRIPLE}"
    CMAKE_ARGS="$CMAKE_ARGS -DCMAKE_ASM_COMPILER_TARGET=${WASI_TRIPLE}"
    CMAKE_ARGS="$CMAKE_ARGS -DCMAKE_SYSTEM_NAME=Generic -DCMAKE_SYSTEM_PROCESSOR=wasm32"
    CMAKE_ARGS="$CMAKE_ARGS -DCMAKE_C_COMPILER_WORKS=ON -DCMAKE_CXX_COMPILER_WORKS=ON"
    CMAKE_ARGS="$CMAKE_ARGS -DCMAKE_TRY_COMPILE_TARGET_TYPE=STATIC_LIBRARY"
    CMAKE_ARGS="$CMAKE_ARGS -DCMAKE_C_FLAGS=-fno-exceptions -DCMAKE_CXX_FLAGS=-fno-exceptions"
    CMAKE_ARGS="$CMAKE_ARGS -DLLVM_DEFAULT_TARGET_TRIPLE=${WASI_TRIPLE}"
    CMAKE_ARGS="$CMAKE_ARGS -DLLVM_ENABLE_PER_TARGET_RUNTIME_DIR=ON"
    # the default target triple is taken from CMAKE_C_COMPILER_TARGET
    CMAKE_ARGS="$CMAKE_ARGS -DCOMPILER_RT_DEFAULT_TARGET_ONLY=ON"
    CMAKE_ARGS="$CMAKE_ARGS -DCOMPILER_RT_BAREMETAL_BUILD=ON"
    CMAKE_ARGS="$CMAKE_ARGS -DCOMPILER_RT_HAS_FPIC_FLAG=OFF"
    for comp in CRT CTX_PROFILE GWP_ASAN LIBFUZZER MEMPROF ORC PROFILE SANITIZERS XRAY; do
        CMAKE_ARGS="$CMAKE_ARGS -DCOMPILER_RT_BUILD_${comp}=OFF"
    done
else
    CMAKE_ARGS="$CMAKE_ARGS -DCOMPILER_RT_DEFAULT_TARGET_TRIPLE=${HOST}"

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
