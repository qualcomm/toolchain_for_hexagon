# Toolchain for Hexagon

This repository contains scripts and recipes for building a cross toolchain for use with the [Hexagon DSP](https://developer.qualcomm.com/software/hexagon-dsp-sdk/dsp-processor).

Check the releases page for links to binary cross toolchain releases.  These can be used to build and test Hexagon linux userspace binaries, the hexagon linux kernel, and more.

## License
Toolchain for Hexagon is licensed under the BSD 3-clause "New" or "Revised" License. Check out the [LICENSE](LICENSE) for more details.


## Usage

Refer to [examples](examples/README.md) for sample use cases for this toolchain.

## Building the toolchain

Checkout the required source repos like `llvm-project`, `musl`, etc.  Either
invoke `get-src-tarballs.sh` with the corresponding `*_SRC_URL` links to the specific
releases to use (see `Dockerfile` for reference / last-known-good versions).

Or instead you can check out the configured releases using
`git` - try invoking `get-src-repos.sh $PWD $PWD/manifest`.  Once you have
cloned the repos locally, see `Dockerfile` for reference / last-known-good
versions to use as a basis.

Once the source repos are setup, build the toolchain using `build-toolchain.sh`.

The current component pins are LLVM 23.1.6, QEMU
`hexagon-sysemu-09-dec-2026`, musl `hexagon-v1.2.6-oct-2026`, Linux
`bcain-hexagon-dec06-2026`, Buildroot `hexagon-2026.12.09`, and hexagonMVM
`v0.6.3`, eld `release/23.1.5.1`, and H2 `update_20261121`
(from `qualcomm/hexagon-hypervisor`, with the patches in `patches/hexagon-hypervisor/update_20261121`). QEMU requires Python 3.12 or newer; set
`QEMU_PYTHON` if it is not available as `python3.12` or the default `python3`.
`build-buildroot.sh` builds both images with the locally installed toolchain.
Set `LINUX_OVERRIDE_SRCDIR` to a local Linux checkout to avoid fetching
another kernel copy.

### H2 guest programs

`build-toolchain.sh` also builds a sysroot for C and C++ programs that the H2
hypervisor's `booter` loads, using picolibc 1.8.12, libc++ and the H2
libraries (`build-h2-sysroot.sh`; it requires ELD).  `booter` and QEMU's
loadlinux firmware are then built against it with the same toolchain
(`build-hexagon-hypervisor.sh`).  Use the `hexagon-h2-elf` target:

```
hexagon-h2-elf-clang++ -mv68 hello.cpp -o hello
qemu-system-hexagon -M virt -cpu v68 -display none -kernel booter_v68 \
    -semihosting-config enable=on,target=native,arg=booter,arg=hello
```

The main thread's stack (default 1MB) and the heap (default 64MB) can be sized
with `-Wl,--defsym=__stack_size=N` and `-Wl,--defsym=__heap_size_min=N`.

#### Gaps in H2

These come from the H2 guest libraries.

**Time is not real time.**  H2 derives every clock from the processor cycle
count, at about 1 microsecond per cycle, and `nanosleep` spins on that clock.

* `nanosleep`, `sleep`, `std::this_thread::sleep_for` and timed condition
  variable waits end hundreds of times too early: a 100ms `nanosleep` took
  0.3ms in QEMU.  They keep their hardware thread busy while they wait.
* Intervals measured with `clock_gettime` or `std::chrono` are not usable.
* There is no wall clock: `CLOCK_REALTIME` and `system_clock` start at boot.

**`pthread_rwlock` is not implemented.**

* The lock, try-lock and unlock functions return `ENOSYS` without locking
  anything, while `pthread_rwlock_init` succeeds.  Code that ignores the
  return values runs unprotected.  `pthread_rwlock_destroy` does not exist.
* libunwind guards its cache of unwind entries with one of these locks and, as
  built here, ignores the failure silently.  The cache serves functions that
  are missing from `.eh_frame_hdr`, so threads that unwind through such
  functions at the same time can race.
* `std::mutex` and `std::shared_mutex` are not affected.

**`chdir` does not exist.**

* Programs that call `chdir` or `std::filesystem::current_path(path)` do not
  link.
* Other `std::filesystem` operations, such as `exists`, `remove` and
  `directory_iterator`, share an object file in libc++ with `current_path`.
  Link programs that use them with `-Wl,--gc-sections`.

#### Other limitations

* `std::random_device` is not available.
* QEMU does not implement directory listing (`opendir`, `directory_iterator`).
* `ld.eld` warns about undefined weak symbols such as `_ZTH5errno`.  The
  warnings are harmless.

> [!IMPORTANT]
> Note that build-toolchain.sh often makes assumptions about the source repos such
> that you should only expect it to work if you check out the known-good git refs
> used for previous releases.

`build-toolchain.sh` / `build-buildroot.sh` expect the inputs below as environment
variables:

* `ARTIFACT_TAG` - the tag from the llvm-project repo with which this release
should be labeled.
* `TOOLCHAIN_INSTALL` - the path to install the toolchain to.
* `ROOT_INSTALL` - the path to install the rootfs to.  Initially this will
only contain the target includes + libraries.
* `ARTIFACT_BASE` - the path to put the tarballs + manifests.
* optional `MAKE_TARBALLS` - if `MAKE_TARBALLS` is set to `1`, it will create
tarballs of the release and purge the intermediate build artifacts.
* optional `CROSS_TRIPLES` - if desired, canadian cross toolchains can be
 built for other targets.  Enabling this requires a
[zig toolchain](https://ziglang.org/download) on the host system.
* optional `CROSS_TRIPLES_PIC` - additional cross toolchain builds, built
with position-independent code.  This is required for eld and implies that
eld should be included with this toolchain.
* optional `CROSS_TRIPLES_DYLIB` - additional cross toolchain builds that
link LLVM and clang as shared libraries (`libLLVM.so` / `libclang-cpp.so`).
Avoid Linux/glibc triples here when using zig as the cross-compiler: LLVM's
`-fvisibility-inlines-hidden` plus each shared library statically embedding
its own copy of zig's bundled libc++ causes `std::generic_category()` to
resolve to a different object per DSO, which silently breaks multi-directory
`-I` header search in the resulting clang. Use `CROSS_TRIPLES_PIC` (static)
for those instead. See `./toolchain_collision.md` for the full analysis.

Sample usage:

    export ARTIFACT_TAG=17.0.0
    export TOOLCHAIN_INSTALL=$PWD/clang+llvm-${ARTIFACT_TAG}-cross-hexagon-unknown-linux-musl
    export ROOT_INSTALL=$PWD/install_rootfs
    export ARTIFACT_BASE=$PWD/artifacts
    export TEST_TOOLCHAIN=0
    export CROSS_TRIPLES=""
    export CROSS_TRIPLES_PIC="aarch64-windows-gnu x86_64-windows-gnu x86_64-linux-gnu aarch64-linux-gnu"
    export CROSS_TRIPLES_DYLIB="aarch64-macos"

    mkdir -p ${ARTIFACT_BASE}

    ./build-toolchain.sh 2>&1 | tee build_${ARTIFACT_TAG}.log
    if [[ ${TEST_TOOLCHAIN} -eq 1 ]]; then
        ./test-toolchain.sh 2>&1 | tee test_${ARTIFACT_TAG}.log
    fi
    BUSYBOX_SRC_URL=https://busybox.net/downloads/busybox-1.33.1.tar.bz2 \
       ./build-buildroot.sh 2>&1 | tee build_buildroot.log

Alternatively, you can run `build-in-container.sh` to build everything in a Docker
container and extract the results to `./hexagon-artifacts`.

It also cross-compiles QEMU for other hosts, from the main image's QEMU source
and with the H2 loaders built there:

| Package | Emulators | Dockerfile |
|---|---|---|
| `qemu-hexagon-x86_64-win` | `qemu-system-hexagon` | `cross-win/Dockerfile` |
| `qemu-hexagon-aarch64-win` | `qemu-system-hexagon` | `cross-win-arm64/Dockerfile` |
| `qemu-hexagon-aarch64-linux` | `qemu-system-hexagon`, `qemu-hexagon` | `cross-linux-arm64/Dockerfile` |

The Windows packages do not include the DLLs that `qemu-system-hexagon.exe`
imports (glib, zlib and winpthread, for example); install those separately.  The
Linux aarch64 package uses the host's libraries; on Ubuntu 22.04 those are
`libfdt1`, `libglib2.0-0`, `libpixman-1-0`, `libslirp0` and `zlib1g`.
