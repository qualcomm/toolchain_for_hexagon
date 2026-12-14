# H2 C++ demo

This example builds a C++ guest program for the Hexagon H2 OS.

## Build

The H2 compiler driver discovers its sysroot and linker configuration
automatically. Compile and link the example with:

```sh
hexagon-h2-clang++ -mv68 -std=c++23 -O2 -Wall -Wextra -Werror \
  h2_demo.cpp -o h2_demo
```

If the toolchain's `bin` directory is not on `PATH`, invoke the driver by its
full path:

```sh
/path/to/clang+llvm-23.1.6-cross-hexagon-unknown-linux-musl/x86_64-ubuntu-22.04/bin/hexagon-h2-clang++ \
  -mv68 -std=c++23 -O2 -Wall -Wextra -Werror h2_demo.cpp -o h2_demo
```

Replace `-mv68` with the desired architecture, for example `-mv73`.

## Run

Run the program on the QCS6490 CDSP machine with its bundled H2 booter:

```sh
qemu-system-hexagon -M qcs6490-cdsp -bios hexagon_booter_qcs6490_cdsp \
  -semihosting-config enable=on,target=native,arg=booter,arg=h2_demo
```

`qemu-system-hexagon` resolves the booter from the toolchain's installed QEMU
firmware directory.

Successful execution ends with:

```
PASS h2_demo
```
