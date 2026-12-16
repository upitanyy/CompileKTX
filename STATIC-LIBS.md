<!-- SPDX-License-Identifier: Apache-2.0 -->

# Prebuilt static libraries

The **Static Libraries** workflow (`.github/workflows/static-libs.yml`) builds
`libktx` and `libktx_read` as static libraries and publishes one archive per
target. Basis Universal, the ASTC encoder and dfdutils are already merged into
`libktx`, so there is nothing else to link from this project.

## Targets

| Platform | Targets | Archive |
|----------|---------|---------|
| Linux (manylinux_2_28, gcc) | x86_64, aarch64 | `.tar.gz` |
| macOS (Xcode, deployment target 13.3) | arm64, x86_64, universal | `.tar.gz` |
| Windows (Visual Studio 2022, dynamic CRT) | x64 MSVC, x64 ClangCL, arm64 ClangCL | `.zip` |
| Android (NDK r27d, API 24, static libc++) | arm64-v8a, x86_64, armeabi-v7a*, x86* | `.tar.gz` |

\* experimental: a failure does not fail the workflow.

Windows x86 (Win32) is not supported by the project's CMake files.

## Running it

1. Actions → **Static Libraries** → **Run workflow**.
2. Pick `Release` or `Debug`. For Linux and Windows x64 pick the ASTC SIMD
   level: `avx2` (default, needs Haswell or newer), `sse41` or `sse2`. A
   non-default level is added to the archive name.
3. The macOS jobs run on the Intel runner pool (`macos-15-intel`) by default,
   because the Apple Silicon pool is often out of capacity ("job was not
   acquired"). The arm64 slice is cross-compiled and its smoke test is only
   built, not run. Set `macos_runner` (for example `macos-14`) to use another
   pool.
4. Download the archives from the run's **Artifacts**.

Pushing a tag such as `v4.4.0`, or filling in `release_tag` when running by
hand, also attaches all archives to a **draft** release.

## One ZIP with every target

After all targets are built, the **Bundle vendors ZIP** job combines them into
`KTX-Software-<version>-static-vendors-<Config>.zip` (artifact `ktx-vendors-<Config>`):

```
vendors/
  linux/    x86_64/  aarch64/
  macos/    arm64/  x86_64/  universal/
  windows/  x64-msvc/  x64-clangcl/  arm64-clangcl/
  android/  arm64-v8a/  x86_64/  armeabi-v7a/  x86/
    include/        public headers
    lib/            libktx, libktx_read and the CMake package
    BUILD-INFO.txt
LICENSE.md, NOTICE.md, LICENSES/
```

Unpack it into your project (for example as `third_party/ktx`) and point
`Ktx_DIR` at `vendors/<platform>/<architecture>/lib/cmake/ktx`. The job only
runs when every required target built, so the ZIP is never partial. It also
unpacks the ZIP and builds the smoke test against `vendors/linux/x86_64`.

## Archive layout of a single target

```
include/            public headers (ktx.h, ktxvulkan.h, KHR/khr_df.h, vkformat_enum.h, dfd.h)
lib/libktx.a        full library (ktx.lib on Windows)
lib/libktx_read.a   read-only library (ktx_read.lib on Windows)
lib/cmake/ktx/      CMake package
LICENSE.md, NOTICE.md, LICENSES/
BUILD-INFO.txt      version, commit, exact configure command, link notes
```

Release archives have their debug info stripped (`Debug` archives keep it).
Windows static libraries carry no debug info to begin with.

Verify a download with the `.sha256` file next to it.

## Using the library

With CMake, point `CMAKE_PREFIX_PATH` at the unpacked archive:

```cmake
find_package(Ktx REQUIRED CONFIG)
find_package(Threads REQUIRED)          # not exported by the Ktx package
target_link_libraries(app PRIVATE KTX::ktx Threads::Threads)
```

`KTX::ktx` already defines `KHRONOS_STATIC`. Without CMake, define
`KHRONOS_STATIC` yourself and link as follows. The archive contains C++ code,
so the final link needs the C++ runtime.

| Platform | Link |
|----------|------|
| Linux | `-lktx -lstdc++ -lm -ldl -pthread` |
| macOS | `-lktx -lc++` |
| Windows | `ktx.lib`, built with `/MD` (`/MDd` for Debug): use the same CRT |
| Android | `-lktx`, libc++ is static (`ANDROID_STL=c++_static`) |

`scripts/static-lib-smoke` is a minimal consumer project. The workflow builds it
against every archive, and runs it where the target can run on the runner.

All libraries are built position-independent (`-fPIC`), so they link into PIE executables and shared objects on Linux and Android.
