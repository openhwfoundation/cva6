ROOT := ../../../..
VERILATOR ?= verilator
JOBS ?= 1

TARGET := store_buffer_cbo_hazard_test
BUILD := .build/$(TARGET)

SOURCES := \
	$(ROOT)/vendor/pulp-platform/common_cells/src/cf_math_pkg.sv \
	$(ROOT)/vendor/pulp-platform/obi/src/obi_pkg.sv \
	$(ROOT)/core/include/config_pkg.sv \
	$(ROOT)/config/target/profile_rva23s64/rtl_cfg_pkg.sv \
	$(ROOT)/core/include/build_config_pkg.sv \
	$(ROOT)/core/include/riscv_pkg.sv \
	$(ROOT)/core/include/ariane_pkg.sv \
	$(ROOT)/core/store_buffer.sv \
	$(TARGET).sv

.PHONY: all $(TARGET) clean

all: $(TARGET)

$(TARGET):
	mkdir -p $(BUILD)
	$(VERILATOR) \
		--binary \
		--assert \
		--timing \
		-j $(JOBS) \
		-Wno-fatal \
		-Wno-WIDTHTRUNC \
		-Wno-WIDTHEXPAND \
		-I$(ROOT)/core/include \
		--top-module $(TARGET) \
		--Mdir $(BUILD) \
		$(SOURCES)
	$(BUILD)/V$(TARGET)

clean:
	rm -rf .build
