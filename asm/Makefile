# LoongArch32R user-program build entry required by the contest platform.
GCCPREFIX ?= loongarch32r-linux-gnusf-

CC      := $(GCCPREFIX)gcc
OBJCOPY := $(GCCPREFIX)objcopy

TARGET  := user-sample
CFLAGS  := -nostdinc -nostdlib -fno-builtin -mabi=ilp32s -g
LDFLAGS := -Wl,-Ttext=0x80100000

.PHONY: all clean

# The platform requires this exact output name.
all: $(TARGET).bin

$(TARGET).elf: $(TARGET).s Makefile
	$(CC) $(CFLAGS) $(LDFLAGS) -o $@ $<

$(TARGET).bin: $(TARGET).elf
	$(OBJCOPY) -j .text -O binary $< $@

clean:
	rm -f $(TARGET).elf $(TARGET).bin
