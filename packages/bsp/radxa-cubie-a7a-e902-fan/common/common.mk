# ==============================================================================
# Common Makefile Fragment for XuanTie E906 (Allwinner T527) RISC-V Applications
# ==============================================================================

COMMON_DIR := $(abspath $(dir $(lastword $(MAKEFILE_LIST))))

# 1. Automatic Toolchain Detection

ifeq ($(wildcard $(CROSS_COMPILE)gcc),)
CROSS_COMPILE ?= /home/tcmichals/.tools/xpack-riscv-none-elf-gcc-15.2.0-1/bin/riscv-none-elf-

endif


CC      = $(CROSS_COMPILE)gcc
CXX     = $(CROSS_COMPILE)g++
OBJCOPY = $(CROSS_COMPILE)objcopy
OBJDUMP = $(CROSS_COMPILE)objdump
SIZE    = $(CROSS_COMPILE)size
GDB     = $(CROSS_COMPILE)gdb

# 2. Target Core & Architecture Selection
# Supported cores:
#   CORE=e906 (default, Allwinner T527 / A527: RV32IMAFCX, 32 GPRs)
#   CORE=e902 (Allwinner A733: RV32EMC, 16 GPRs)
# Aliases via BOARD: BOARD=a5e -> CORE=e906, BOARD=a7a -> CORE=e902
ifeq ($(BOARD),a7a)
  CORE ?= e902
else ifeq ($(BOARD),a5e)
  CORE ?= e906
endif

CORE ?= e906

ifeq ($(CORE),e902)
  ARCH_FLAGS ?= -march=rv32emc_zicsr_zifencei -mabi=ilp32e -mcmodel=medany
  DEFINES    += -DCORE_E902
else
  ARCH_FLAGS ?= -march=rv32imac_zicsr_zifencei_zihintpause -mabi=ilp32 -mcmodel=medany
  DEFINES    += -DCORE_E906
endif

OPT_FLAGS  ?= -Og -g

# 3. Include Directories
INCLUDES += -I. -I$(COMMON_DIR) -I$(COMMON_DIR)/include

# 4. Compiler Flags
COMMON_FLAGS = $(ARCH_FLAGS) $(OPT_FLAGS) $(INCLUDES) $(DEFINES) \
               -Wall -Wextra -ffreestanding -ffunction-sections -fdata-sections

CFLAGS   += $(COMMON_FLAGS)
CXXFLAGS += $(COMMON_FLAGS) -fno-exceptions -fno-rtti -fno-use-cxa-atexit -fno-threadsafe-statics

# 5. Linker Script & Memory Layout Selection
# Supported configurations (via MEM= or TARGET_MEM=):
#   MEM=sram   (default) -> On-chip SRAM: e906_sram.ld or e902_sram.ld
#   MEM=ddr              -> Multi-bank SRAM & DDR Carveout: e906_ddr.ld
#   MEM=qemu             -> QEMU virt machine (0x80000000): qemu.ld
# Shortcut: 'make QEMU=1' sets MEM=qemu

ifeq ($(QEMU),1)
  MEM ?= qemu
endif

MEM ?= sram

ifeq ($(CORE),e902)
  ifeq ($(MEM),sram)
    LDSCRIPT ?= $(COMMON_DIR)/arch_riscv/e902_sram.ld
  else ifeq ($(MEM),qemu)
    LDSCRIPT ?= $(COMMON_DIR)/arch_riscv/qemu.ld
  else
    LDSCRIPT ?= $(COMMON_DIR)/arch_riscv/e902_sram.ld
  endif
else
  ifeq ($(MEM),sram)
    LDSCRIPT ?= $(COMMON_DIR)/arch_riscv/e906_sram.ld
  else ifeq ($(MEM),ddr)
    LDSCRIPT ?= $(COMMON_DIR)/arch_riscv/e906_ddr.ld
  else ifeq ($(MEM),qemu)
    LDSCRIPT ?= $(COMMON_DIR)/arch_riscv/qemu.ld
  else
    LDSCRIPT ?= $(COMMON_DIR)/arch_riscv/e906_sram.ld
  endif
endif

LDFLAGS  ?= $(ARCH_FLAGS) -T $(LDSCRIPT) -Wl,-Map=firmware.map -Wl,--gc-sections -nostartfiles -lm

# 6. Default HAL Sources
COMMON_SRCS_S   ?= $(COMMON_DIR)/arch_riscv/startup.S
COMMON_SRCS_C   ?= $(COMMON_DIR)/resource_table.c \
                   $(COMMON_DIR)/arch_riscv/atomics.c
COMMON_SRCS_CPP ?= $(COMMON_DIR)/hal/trace.cpp \
                   $(COMMON_DIR)/hal/timer.cpp \
                   $(COMMON_DIR)/hal/crash.cpp \
                   $(COMMON_DIR)/hal/pmp.cpp \
                   $(COMMON_DIR)/hal/msgbox.cpp \
                   $(COMMON_DIR)/hal/rpmsg.cpp \
				   $(COMMON_DIR)/arch_riscv/irq_dispatcher.cpp



ALL_SRCS_S   = $(COMMON_SRCS_S) $(APP_SRCS_S)
ALL_SRCS_C   = $(COMMON_SRCS_C) $(APP_SRCS_C)
ALL_SRCS_CPP = $(COMMON_SRCS_CPP) $(APP_SRCS_CPP)

BUILD_DIR ?= build/$(CORE)

OBJS = $(patsubst %.S, $(BUILD_DIR)/%.o, $(notdir $(ALL_SRCS_S))) \
       $(patsubst %.c, $(BUILD_DIR)/%.o, $(notdir $(ALL_SRCS_C))) \
       $(patsubst %.cpp, $(BUILD_DIR)/%.o, $(notdir $(ALL_SRCS_CPP)))
DEPS = $(OBJS:.o=.d)

VPATH = $(sort $(dir $(ALL_SRCS_S) $(ALL_SRCS_C) $(ALL_SRCS_CPP)))

TARGET ?= $(notdir $(CURDIR))
ELF     = $(TARGET).elf
BIN     = $(TARGET).bin
MAP     = $(TARGET).map

# 7. Build Rules
all: $(BUILD_DIR) $(ELF) $(BIN)

$(BUILD_DIR):
	@mkdir -p $(BUILD_DIR)

$(BUILD_DIR)/%.o: %.S | $(BUILD_DIR)
	$(CC) $(CFLAGS) -MMD -MP -c $< -o $@

$(BUILD_DIR)/%.o: %.c | $(BUILD_DIR)
	$(CC) $(CFLAGS) -MMD -MP -c $< -o $@

$(BUILD_DIR)/%.o: %.cpp | $(BUILD_DIR)
	$(CXX) $(CXXFLAGS) -MMD -MP -c $< -o $@

-include $(DEPS)

$(ELF): $(OBJS) $(LDSCRIPT)
	$(CC) $(OBJS) $(LDFLAGS) -Wl,-Map=$(MAP) -o $@
	@echo "--- Memory Footprint ($@) ---"
	$(SIZE) $@
	@GEN_DEVMEM=$$(ls $(COMMON_DIR)/../riscv-firmware/tools/generate_devmem_map.py $(COMMON_DIR)/../tools/generate_devmem_map.py 2>/dev/null | head -n 1); \
	if [ -n "$$GEN_DEVMEM" ] && [ -f "$$GEN_DEVMEM" ]; then \
		python3 "$$GEN_DEVMEM" $(ELF) $(MAP) $(TARGET) $(CROSS_COMPILE) --core $(CORE) 2>/dev/null || true; \
	fi

$(BIN): $(ELF)
	$(OBJCOPY) -O binary $< $@

# 8. Emulation & Debug Targets
QEMU_BIN   ?= qemu-system-riscv32
QEMU_FLAGS ?= -M virt -cpu rv32 -smp 1 -m 128M -nographic -bios none

qemu: $(ELF)
	$(QEMU_BIN) $(QEMU_FLAGS) -kernel $(ELF) -s -S

qemu-run: $(ELF)
	$(QEMU_BIN) $(QEMU_FLAGS) -kernel $(ELF)

gdb: $(ELF)
	$(GDB) -ex "target remote localhost:1234" $(ELF)

clean:
	rm -rf build build/e906 build/e902 $(BUILD_DIR) $(ELF) $(BIN) $(MAP) firmware.elf firmware.bin firmware.map

.PHONY: all clean qemu qemu-run gdb


