# SPDX-License-Identifier: Apache-2.0

# Smoke test for an *installed* static libktx. It consumes the library the way a
# downstream project would, through the exported KTX::ktx target, so it checks
# the install tree, the exported compile definitions and the link line.
#
#   cmake -S scripts/static-lib-smoke -B smoke-build \
#         -DKtx_DIR=<prefix>/lib/cmake/ktx [toolchain args]

cmake_minimum_required(VERSION 3.22)

# C++ is enabled on purpose: libktx.a contains the C++ Basis Universal encoder,
# so the final link must be driven by a C++ linker (or add -lstdc++ / -lc++).
project(ktx-static-smoke LANGUAGES CXX)

find_package(Ktx REQUIRED CONFIG)

# KtxTargets.cmake only exports "dl" for Linux. libktx's encoder uses threads,
# and before glibc 2.34 (e.g. manylinux_2_28) libpthread is a separate library,
# so consumers must link Threads themselves.
find_package(Threads REQUIRED)

add_executable(smoke smoke.cpp)
target_link_libraries(smoke PRIVATE KTX::ktx Threads::Threads)
