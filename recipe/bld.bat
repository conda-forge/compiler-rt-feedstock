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
