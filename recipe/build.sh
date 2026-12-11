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
