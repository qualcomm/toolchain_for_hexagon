include ../common.mk

CXX := $(BIN_DIR)/hexagon-h2-clang++
QEMU_SYSTEM := $(BIN_DIR)/qemu-system-hexagon
ARCH ?= 68
MACHINE ?= qcs6490-cdsp
BIOS ?= hexagon_booter_qcs6490_cdsp

CXXFLAGS := -mv$(ARCH) -std=c++23 -O2 -Wall -Wextra -Werror

TARGET := h2_demo

.PHONY: all clean run

all: $(TARGET)

$(TARGET): h2_demo.cpp
	$(CXX) $(CXXFLAGS) -o $@ $<

run: $(TARGET)
	$(QEMU_SYSTEM) -M $(MACHINE) -bios $(BIOS) \
		-semihosting-config enable=on,target=native,arg=booter,arg=$(TARGET)

clean:
	rm -f $(TARGET)
