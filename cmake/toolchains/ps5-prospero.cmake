# PS5 (Prospero) toolchain for building rexglue and the titles that use it.
#
# Brought over from the Dead Space 2 recomp project (ps5/toolchain.cmake), which is the build
# that runs on the console. The PS5_PayloadSDK installation is the sysroot and the compiler.
#
# Usage:
#   cmake -DCMAKE_TOOLCHAIN_FILE=<this file> -DREXGLUE_PS5_SDK_ROOT=<PS5_PayloadSDK root> -DREXGLUE_PROSPERO=ON ...
# The root may also come from the PS5_PAYLOAD_SDK environment variable.

set(CMAKE_SYSTEM_NAME Generic)
set(CMAKE_SYSTEM_PROCESSOR x86_64)
set(CMAKE_TRY_COMPILE_TARGET_TYPE STATIC_LIBRARY)
list(APPEND CMAKE_TRY_COMPILE_PLATFORM_VARIABLES REXGLUE_PS5_SDK_ROOT)

if(NOT DEFINED REXGLUE_PS5_SDK_ROOT AND DEFINED ENV{PS5_PAYLOAD_SDK})
    set(REXGLUE_PS5_SDK_ROOT "$ENV{PS5_PAYLOAD_SDK}" CACHE PATH "Installed PS5_PayloadSDK root")
endif()
set(REXGLUE_PS5_SDK_ROOT "" CACHE PATH "Installed PS5_PayloadSDK root")
if(NOT EXISTS "${REXGLUE_PS5_SDK_ROOT}/target/include/ps5platform/kernel.h" OR
   NOT EXISTS "${REXGLUE_PS5_SDK_ROOT}/target/include/c++/v1/type_traits")
    message(FATAL_ERROR "Set REXGLUE_PS5_SDK_ROOT (or PS5_PAYLOAD_SDK) to a PS5_PayloadSDK installation with ps5platform and libc++ headers")
endif()

if(NOT CMAKE_C_COMPILER AND EXISTS "${REXGLUE_PS5_SDK_ROOT}/bin/prospero-clang")
    set(CMAKE_C_COMPILER "${REXGLUE_PS5_SDK_ROOT}/bin/prospero-clang" CACHE FILEPATH
        "PS5_PayloadSDK C compiler wrapper")
endif()
if(NOT CMAKE_CXX_COMPILER AND EXISTS "${REXGLUE_PS5_SDK_ROOT}/bin/prospero-clang++")
    set(CMAKE_CXX_COMPILER "${REXGLUE_PS5_SDK_ROOT}/bin/prospero-clang++" CACHE FILEPATH
        "PS5_PayloadSDK C++ compiler wrapper")
endif()

set(CMAKE_C_COMPILER_TARGET x86_64-sie-ps5)
set(CMAKE_CXX_COMPILER_TARGET x86_64-sie-ps5)
set(CMAKE_SYSROOT "${REXGLUE_PS5_SDK_ROOT}")
set(_rexglue_ps5_common_flags
    "-march=znver2 -fvisibility-nodllstorageclass=default -fno-stack-protector -fno-plt -femulated-tls -fdenormal-fp-math=ieee")
set(CMAKE_C_FLAGS_INIT
    "${_rexglue_ps5_common_flags} -isystem ${REXGLUE_PS5_SDK_ROOT}/target/include")
set(CMAKE_CXX_FLAGS_INIT
    "${_rexglue_ps5_common_flags} -fexceptions -frtti -isystem ${REXGLUE_PS5_SDK_ROOT}/target/include/c++/v1 -isystem ${REXGLUE_PS5_SDK_ROOT}/target/include")
