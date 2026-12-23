cmake_minimum_required(VERSION 3.22)
project(croptimum_slm LANGUAGES C CXX)
set(CMAKE_CXX_STANDARD 17)
set(CMAKE_POSITION_INDEPENDENT_CODE ON)
add_compile_options("$<$<CONFIG:Debug>:-O2>")
# arm64 phones differ in the instructions they support, so ggml's CPU code is
# built once per processor level and slm.cpp loads the best one at run time.
# x86-64 is only for emulators and keeps one static library.
if(ANDROID_ABI STREQUAL "arm64-v8a")
    set(CROPTIMUM_SLM_CPU_VARIANTS ON)
else()
    set(CROPTIMUM_SLM_CPU_VARIANTS OFF)
endif()
foreach(option BUILD_SHARED_LIBS GGML_BACKEND_DL GGML_CPU_ALL_VARIANTS)
    set(${option} ${CROPTIMUM_SLM_CPU_VARIANTS} CACHE BOOL "" FORCE)
endforeach()
foreach(option LLAMA_BUILD_COMMON LLAMA_BUILD_EXAMPLES LLAMA_BUILD_TESTS LLAMA_BUILD_TOOLS LLAMA_BUILD_SERVER LLAMA_BUILD_MTMD GGML_NATIVE GGML_OPENMP GGML_LLAMAFILE GGML_RPC)
    set(${option} OFF CACHE BOOL "" FORCE)
endforeach()
option(CROPTIMUM_SLM_X86_AVX2 "Enable AVX2 for a compatible x86-64 emulator" OFF)
if(ANDROID_ABI STREQUAL "x86_64")
    foreach(option GGML_SSE42 GGML_AVX GGML_AVX2 GGML_FMA GGML_F16C)
        set(${option} ${CROPTIMUM_SLM_X86_AVX2} CACHE BOOL "" FORCE)
    endforeach()
endif()

include(FetchContent)
# llama.cpp b12780
FetchContent_Declare(llama_cpp
    URL https://codeload.github.com/ggml-org/llama.cpp/zip/09c1410642fa0395ca234571980093bc5c7f2ef5
    URL_HASH SHA256=f9a39b4df581c4b82f4e89a5e3e403756d21b4d97a71e6f68d626aac6c2c3cd9)
FetchContent_MakeAvailable(llama_cpp)
add_library(croptimum_slm SHARED slm.cpp)
target_link_libraries(croptimum_slm PRIVATE llama log)
if(CROPTIMUM_SLM_CPU_VARIANTS)
    target_compile_definitions(croptimum_slm PRIVATE CROPTIMUM_SLM_CPU_VARIANTS)
endif()
target_link_options(croptimum_slm PRIVATE "-Wl,-z,max-page-size=16384" "-Wl,--exclude-libs,ALL")
