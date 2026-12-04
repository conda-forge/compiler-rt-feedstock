@echo on
setlocal enabledelayedexpansion

mkdir build
cd build

:: strip off ".rcX" suffixes, which are not part of the installation path
set PKG_VERSION=%PKG_VERSION:.rc1=%
set PKG_VERSION=%PKG_VERSION:.rc2=%
set PKG_VERSION=%PKG_VERSION:.rc3=%
set PKG_VERSION=%PKG_VERSION:.rc4=%
set PKG_VERSION=%PKG_VERSION:.rc5=%

set BUILD_CONFIG=Release
set "CC=clang-cl.exe"
set "CXX=clang-cl.exe"

:: remove other MSVC installs in the image that interfere
RMDIR /s /q "C:\Program Files\LLVM" || (echo Ignoring failure to delete C:\Program Files\LLVM)
RMDIR /s /q "C:\Program Files\Microsoft Visual Studio\2022\Enterprise\VC\Tools\Llvm" ^
    || (echo Ignoring failure to delete C:\Program Files\Microsoft Visual Studio\2022\Enterprise\VC\Tools\Llvm)
RMDIR /s /q "C:\Program Files\Microsoft Visual Studio\2026\Enterprise\VC\Tools\Llvm" ^
    || (echo Ignoring failure to delete C:\Program Files\Microsoft Visual Studio\2026\Enterprise\VC\Tools\Llvm)

for /f "tokens=1 delims=." %%i in ("%PKG_VERSION%") do (
  set "MAJOR_VER=%%i"
)

set "INSTALL_PREFIX=%LIBRARY_PREFIX%\lib\clang\%MAJOR_VER%"

:: keep the old lib\clang\<major>\lib\windows layout for v23;
:: from v24 on, use upstream's default per-target runtime dirs
if %MAJOR_VER% LSS 24 set "CMAKE_ARGS=!CMAKE_ARGS! -DLLVM_ENABLE_PER_TARGET_RUNTIME_DIR=OFF"

cmake -G Ninja !CMAKE_ARGS! ^
    -DCMAKE_BUILD_TYPE="Release" ^
    -DCMAKE_PREFIX_PATH:PATH="%LIBRARY_PREFIX%" ^
    -DCMAKE_INSTALL_PREFIX:PATH="%INSTALL_PREFIX%" ^
    -DCMAKE_MODULE_PATH:PATH="%LIBRARY_LIB%\cmake" ^
    -DCMAKE_DISABLE_FIND_PACKAGE_hsa-runtime64=ON ^
    -DLLVM_ENABLE_RUNTIMES=compiler-rt ^
    -DCOMPILER_RT_INCLUDE_TESTS=OFF ^
    "%SRC_DIR%"\runtimes
if %ERRORLEVEL% neq 0 exit 1

:: Build step
cmake --build .
if %ERRORLEVEL% neq 0 exit 1

:: Install step
cmake --install .
if %ERRORLEVEL% neq 0 exit 1

:: Move this test to clang
:: FOR /F "tokens=* USEBACKQ" %%F IN (`%LIBRARY_PREFIX%\bin\clang.exe -print-resource-dir`) DO (
::    set "RESOURCE_DIR=%%F"
:: )
:: if "!RESOURCE_DIR!" NEQ "%INSTALL_PREFIX%" (
::     echo "Wrong install prefix (%INSTALL_PREFIX%). Should match !RESOURCE_DIR!"
::     exit 1
:: )

:: Also install into %PREFIX%\lib (!= %PREFIX%\Library\lib, the default on win)
:: because compiler-rt_win-64 is noarch and needs to be installable on linux,
:: where we don't want the "\Library"; aside from removing that directory,
:: the paths are the same. Separation into proper outputs happens in the recipe.
set "INSTALL_PREFIX_NOARCH=%PREFIX%\lib\clang\%MAJOR_VER%"
mkdir %INSTALL_PREFIX_NOARCH%\lib\windows
copy %INSTALL_PREFIX%\lib\windows\* %INSTALL_PREFIX_NOARCH%\lib\windows\

if "%target_platform%" == "win-64" (
    mkdir %LIBRARY_BIN%
    copy %INSTALL_PREFIX%\lib\windows\*.dll %LIBRARY_BIN%\
)

:: wasi builtins (baremetal, per-target runtime dir), like Arch wasi-compiler-rt
where clang
where llvm-ar
clang --version
llvm-ar --version

for /f "delims=" %%i in ('where clang') do set "CLANG_BIN=%%i" & goto :got_clang_wasi
:got_clang_wasi
for /f "delims=" %%i in ('where clang++') do set "CLANGXX_BIN=%%i" & goto :got_clangxx_wasi
:got_clangxx_wasi
for /f "delims=" %%i in ('where llvm-ar') do set "LLVM_AR_BIN=%%i" & goto :got_ar_wasi
:got_ar_wasi
for /f "delims=" %%i in ('where llvm-ranlib') do set "LLVM_RANLIB_BIN=%%i" & goto :got_ranlib_wasi
:got_ranlib_wasi

:: CMake needs forward slashes even on Windows (else \b, \l escapes)
set "LIB_FWD=%LIBRARY_PREFIX:\=/%"
set "RESOURCE_DIR_FWD=%LIB_FWD%/lib/clang/%MAJOR_VER%"
set "CLANG_FWD=%CLANG_BIN:\=/%"
set "CLANGXX_FWD=%CLANGXX_BIN:\=/%"
set "LLVM_AR_FWD=%LLVM_AR_BIN:\=/%"
set "LLVM_RANLIB_FWD=%LLVM_RANLIB_BIN:\=/%"

cmake -S "%SRC_DIR%\compiler-rt" -B build-wasip1 -G Ninja ^
    -DCMAKE_BUILD_TYPE=Release ^
    -DCMAKE_INSTALL_PREFIX="%LIB_FWD%" ^
    -DCMAKE_PREFIX_PATH="%LIB_FWD%" ^
    -DCMAKE_AR="%LLVM_AR_FWD%" ^
    -DCMAKE_RANLIB="%LLVM_RANLIB_FWD%" ^
    -DCMAKE_ASM_COMPILER="%CLANG_FWD%" ^
    -DCMAKE_C_COMPILER="%CLANG_FWD%" ^
    -DCMAKE_CXX_COMPILER="%CLANGXX_FWD%" ^
    -DCMAKE_C_COMPILER_WORKS=ON ^
    -DCMAKE_CXX_COMPILER_WORKS=ON ^
    -DCMAKE_C_LINKER_DEPFILE_SUPPORTED=OFF ^
    -DCMAKE_CXX_LINKER_DEPFILE_SUPPORTED=OFF ^
    -DCMAKE_SYSTEM_NAME=WASI ^
    -DCMAKE_SYSTEM_PROCESSOR=wasm32 ^
    -DCMAKE_SYSTEM_VERSION=1 ^
    -DCMAKE_TRY_COMPILE_TARGET_TYPE=STATIC_LIBRARY ^
    -DCMAKE_C_FLAGS=-fno-exceptions ^
    -DCMAKE_CXX_FLAGS=-fno-exceptions ^
    -DCOMPILER_RT_BAREMETAL_BUILD=ON ^
    -DCOMPILER_RT_STANDALONE_BUILD=ON ^
    -DLLVM_DIR="%LIB_FWD%/lib/cmake/llvm" ^
    -DLLVM_CONFIG_PATH="%LIB_FWD%/bin/llvm-config.exe" ^
    -DCMAKE_MODULE_PATH="%LIB_FWD%/lib/cmake" ^
    -DCOMPILER_RT_BUILD_CTX_PROFILE=OFF ^
    -DCOMPILER_RT_BUILD_GWP_ASAN=OFF ^
    -DCOMPILER_RT_BUILD_LIBFUZZER=OFF ^
    -DCOMPILER_RT_BUILD_MEMPROF=OFF ^
    -DCOMPILER_RT_BUILD_ORC=OFF ^
    -DCOMPILER_RT_BUILD_PROFILE=OFF ^
    -DCOMPILER_RT_BUILD_SANITIZERS=OFF ^
    -DCOMPILER_RT_BUILD_XRAY=OFF ^
    -DCOMPILER_RT_DEFAULT_TARGET_ONLY=ON ^
    -DCOMPILER_RT_HAS_FPIC_FLAG=OFF ^
    -DCOMPILER_RT_INCLUDE_TESTS=OFF ^
    -DCOMPILER_RT_INSTALL_PATH="%RESOURCE_DIR_FWD%" ^
    -DLLVM_ENABLE_PER_TARGET_RUNTIME_DIR=ON ^
    -DCMAKE_C_COMPILER_TARGET=wasm32-wasip1 ^
    -DCMAKE_CXX_COMPILER_TARGET=wasm32-wasip1 ^
    -DCMAKE_ASM_COMPILER_TARGET=wasm32-wasip1
if %ERRORLEVEL% neq 0 exit 1
cmake --build build-wasip1
if %ERRORLEVEL% neq 0 exit 1
cmake --install build-wasip1
if %ERRORLEVEL% neq 0 exit 1

dir "%RESOURCE_DIR%\lib"

:: copy wasi runtimes to noarch staging (%PREFIX%\lib, like windows libs above)
for /D %%d in ("%INSTALL_PREFIX%\lib\wasm32*") do (
    xcopy /E /I /Y "%%d" "%INSTALL_PREFIX_NOARCH%\lib\%%~nxd\"
)
if %ERRORLEVEL% neq 0 exit 1
