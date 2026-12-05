# openxc7.mk — shipped IN the toolchain package (untangle M3b, docs/199):
# self-contained; include from an example (raw-make dev path) or drive via `make -f`
# (the shortshift launcher's arbitration).
# ──────────────────────────────────────────────
# Target: openxc7
# ──────────────────────────────────────────────
# NOTE: standalone openxc7 Makefile uses "-abc9 -arch xc7" instead of "-family xc7"
#       -abc9 enables more aggressive logic optimization; -arch vs -family may
#       differ between yosys versions. Revisit if synthesis results differ.

# Self-containment preamble (untangle M3, docs/198): when invoked standalone via
# `make -f` by the shortshift launcher, supply what the hub used to. When the hub IS
# loaded (raw-make dev path), it sets SHORTSHIFT_HUB_LOADED and this block is inert
# (the ?= defaults are idempotent; the mkdir rule would otherwise be duplicated).
SHORTSHIFT_ROOT ?= $(abspath $(dir $(lastword $(MAKEFILE_LIST)))/../..)
PART ?= xc7a50tcpg236-1
BUILD ?= $(CURDIR)/build
EXAMPLE ?= $(notdir $(CURDIR))
YOSYS_EXTRA_FLAGS ?=
EXTRA_DEPS ?=
SHORTSHIFT_PYTHON_BIN ?= python3
# Package commons (first included package supplies them; later packages skip — the
# SHORTSHIFT_HUB_LOADED guard, docs/198/199): build-dir rule, clean, mega-tester path.
ifneq ($(SHORTSHIFT_HUB_LOADED),1)
SHORTSHIFT_HUB_LOADED := 1
$(BUILD)/%:
	mkdir -p $@
export PYTHONPATH := $(SHORTSHIFT_ROOT)/tools/mega-tester:$(PYTHONPATH)
.PHONY: clean
clean:
	rm -rf $(BUILD)
endif

OPENXC7_DIR   ?= $(SHORTSHIFT_ROOT)/modules/openxc7
OPENXC7_IMAGE ?= openxc7:debian-bookworm
OPENXC7_DOCKER_USER ?= $(shell id -u):$(shell id -g)
OPENXC7_YOSYS_BIN ?= yosys
OPENXC7_YOSYS_DATDIR ?=
OPENXC7_CHIPDB ?= /opt/chipdb
# Host chipdb dir mounted over /opt/chipdb (the images carry no chipdb;
# the launcher passes its chipdb packages dir).
OPENXC7_CHIPDB_HOST ?=
# The device (part without speed grade) names the chipdb; the family names the prjxray-db dir.
OPENXC7_DEVICE ?= $(firstword $(subst -, ,$(PART)))
OPENXC7_FAMILY ?= $(if $(filter xc7k%,$(PART)),kintex7,$(if $(filter xc7z%,$(PART)),zynq7,$(if $(filter xc7s%,$(PART)),spartan7,$(if $(filter xc7v%,$(PART)),virtex7,artix7))))
# Optional host command run on the finished bitstream (`<cmd> <file.bit>`, in place). The
# launcher passes `shortshift bitfix --part <part>`: part-specific fixes the open flow
# misses (the XC7K480T startup bit), a no-op for parts that need none.
OPENXC7_BIT_FIXUP ?=
# The place-and-route engine. himbaechel: openXC7/nextpnr `nextpnr-himbaechel` (xilinx uarch, which
# it selects from --device; this build has no --uarch option)
# (the image's default); legacy: nextpnr-xilinx f681eb3a (Dockerfile.legacy), kept selectable
# while the two are compared. Each engine has its own chipdbs and prjxray-db.
OPENXC7_ENGINE ?= himbaechel
# himbaechel chipdbs are per die, named <die>.bin; the part goes on --device. Devices sold on a
# bigger die (xc7a35t on the xc7a50t die, ...) use that die's chipdb, as nextpnr itself does.
OPENXC7_DIE ?= $(call openxc7_die,$(OPENXC7_DEVICE))
openxc7_die_raw = $(shell echo '$(1)' | sed -E 's/^(xc7z007s|xc7z012s|xc7z014s|xc7[azks][0-9]+t?|xc7vx[0-9]+t?).*/\1/')
openxc7_die = $(or $(word 2,$(subst :, ,$(filter $(call openxc7_die_raw,$(1)):%,xc7a35t:xc7a50t xc7z007s:xc7z010 xc7z035:xc7z045 xc7s75:xc7s100))),$(call openxc7_die_raw,$(1)))
# Extra nextpnr arguments (e.g. -o join-rule=off), passed through unchanged.
OPENXC7_NEXTPNR_EXTRA ?=
ifeq ($(OPENXC7_ENGINE),legacy)
OPENXC7_PRJXRAY_DB ?= /usr/share/nextpnr-xilinx/external/prjxray-db
OPENXC7_DOCKER_PRJXRAY_DB := /usr/share/nextpnr-xilinx/external/prjxray-db
OPENXC7_NEXTPNR_BIN ?= nextpnr-xilinx
OPENXC7_DOCKER_NEXTPNR := nextpnr-xilinx
openxc7_pnr = $(1) --chipdb $(2)/$(OPENXC7_DEVICE).bin \
	  --xdc $(XDC) --json $(3)/$(TOP).json --write $(3)/$(TOP)_routed.json \
	  --fasm $(3)/$(TOP).fasm --log $(3)/nextpnr.log $(OPENXC7_NEXTPNR_EXTRA)
else ifeq ($(OPENXC7_ENGINE),himbaechel)
OPENXC7_PRJXRAY_DB ?= /usr/share/himbaechel/prjxray-db
OPENXC7_DOCKER_PRJXRAY_DB := /usr/share/himbaechel/prjxray-db
OPENXC7_NEXTPNR_BIN ?= nextpnr-himbaechel
OPENXC7_DOCKER_NEXTPNR := nextpnr-himbaechel
openxc7_pnr = $(1) --device $(PART) --chipdb $(2)/$(OPENXC7_DIE).bin \
	  -o xdc=$(XDC) --json $(3)/$(TOP).json --write $(3)/$(TOP)_routed.json \
	  -o fasm=$(3)/$(TOP).fasm --log $(3)/nextpnr.log $(OPENXC7_NEXTPNR_EXTRA)
else
$(error OPENXC7_ENGINE must be himbaechel or legacy, not '$(OPENXC7_ENGINE)')
endif
OPENXC7_FASM2FRAMES_BIN ?= fasm2frames
OPENXC7_FRAMES2BIT_BIN ?= xc7frames2bit
SHORTSHIFT_PYTHON_BIN ?= python3

.PHONY: openxc7 openxc7-docker
ifneq ($(filter binary source,$(SHORTSHIFT_DISTRIBUTION_BACKEND)),)
openxc7: $(EXTRA_DEPS) | $(BUILD)/openxc7
	@date +%s > $(BUILD)/openxc7/.start_time
	$(if $(OPENXC7_YOSYS_DATDIR),YOSYS_DATDIR=$(OPENXC7_YOSYS_DATDIR)) $(OPENXC7_YOSYS_BIN) \
	  -p "synth_xilinx -flatten -family xc7 $(YOSYS_EXTRA_FLAGS) -top $(TOP)" \
	  $(DESIGN_SOURCES) -l build/openxc7/yosys.log -o build/openxc7/$(TOP).json
	$(if $(SHORTSHIFT_PYTHONHOME),PYTHONHOME=$(SHORTSHIFT_PYTHONHOME)) \
	  $(call openxc7_pnr,$(OPENXC7_NEXTPNR_BIN),$(OPENXC7_CHIPDB),build/openxc7)
	$(SHORTSHIFT_PYTHON_BIN) $(OPENXC7_FASM2FRAMES_BIN) \
	  --part $(PART) --db-root $(OPENXC7_PRJXRAY_DB)/$(OPENXC7_FAMILY) \
	  build/openxc7/$(TOP).fasm > build/openxc7/$(TOP).frames
	$(OPENXC7_FRAMES2BIT_BIN) \
	  --part-file $(OPENXC7_PRJXRAY_DB)/$(OPENXC7_FAMILY)/$(PART)/part.yaml \
	  --part-name $(PART) --frm-file build/openxc7/$(TOP).frames \
	  --output-file build/openxc7/$(TOP).bit
	$(if $(OPENXC7_BIT_FIXUP),$(OPENXC7_BIT_FIXUP) build/openxc7/$(TOP).bit)
	@$(SHORTSHIFT_PYTHON_BIN) -c "import time; print(round(time.time()-float(open('$(BUILD)/openxc7/.start_time').read()),1))" \
	    > $(BUILD)/openxc7/runtime.txt
else
openxc7:
	@echo "openxc7: select the binary/source launcher, or use the explicit openxc7-docker developer target" >&2
	@exit 2
endif

# The image carries no chipdb: OPENXC7_CHIPDB_HOST mounts the host chipdb dir
# at /opt/chipdb. OPENXC7_MOUNT_ROOT is mounted at its own absolute path, so
# host and container paths agree; it must contain the project and every source it names
# (the launcher passes the common ancestor; the default is the project's parent, which
# covers sibling-example sources like ../riscv-otter/*.sv).
OPENXC7_MOUNT_ROOT ?= $(abspath $(CURDIR)/..)
openxc7-docker: $(EXTRA_DEPS) | $(BUILD)/openxc7
	@date +%s > $(BUILD)/openxc7/.start_time
	docker run --rm --entrypoint /bin/sh \
	  $(if $(OPENXC7_DOCKER_USER),-u $(OPENXC7_DOCKER_USER)) -e HOME=/tmp \
	  -v $(OPENXC7_MOUNT_ROOT):$(OPENXC7_MOUNT_ROOT) -w $(CURDIR) \
	  $(if $(filter-out $(OPENXC7_MOUNT_ROOT)/%,$(BUILD)/),-v $(BUILD):$(BUILD)) \
	  $(if $(OPENXC7_CHIPDB_HOST),-v $(OPENXC7_CHIPDB_HOST):/opt/chipdb) \
	  $(OPENXC7_IMAGE) \
	  -c '\
	    yosys -p "synth_xilinx -flatten -family xc7 $(YOSYS_EXTRA_FLAGS) -top $(TOP)" $(DESIGN_SOURCES) \
	           -l $(BUILD)/openxc7/yosys.log \
	           -o $(BUILD)/openxc7/$(TOP).json && \
	    $(call openxc7_pnr,$(OPENXC7_DOCKER_NEXTPNR),/opt/chipdb,$(BUILD)/openxc7) && \
	    fasm2frames --part $(PART) --db-root $(OPENXC7_DOCKER_PRJXRAY_DB)/$(OPENXC7_FAMILY) \
	           $(BUILD)/openxc7/$(TOP).fasm > $(BUILD)/openxc7/$(TOP).frames && \
	    xc7frames2bit --part-file $(OPENXC7_DOCKER_PRJXRAY_DB)/$(OPENXC7_FAMILY)/$(PART)/part.yaml \
	           --part-name $(PART) --frm-file $(BUILD)/openxc7/$(TOP).frames \
	           --output-file $(BUILD)/openxc7/$(TOP).bit'
	$(if $(OPENXC7_BIT_FIXUP),$(OPENXC7_BIT_FIXUP) $(BUILD)/openxc7/$(TOP).bit)
	@python3 -c "import time; print(round(time.time()-float(open('$(BUILD)/openxc7/.start_time').read()),1))" \
	    > $(BUILD)/openxc7/runtime.txt

.PHONY: stats-openxc7
stats-openxc7: $(BUILD)/openxc7/stats.json

$(BUILD)/openxc7/stats.json: $(BUILD)/openxc7/$(TOP).bit
	$(SHORTSHIFT_PYTHON_BIN) $(SHORTSHIFT_ROOT)/scripts/toolchains/parse_openxc7.py \
	    --build-dir $(BUILD)/openxc7 \
	    --example $(EXAMPLE) \
	    --part $(PART) \
	    --top $(TOP) \
	    $(if $(filter binary source,$(SHORTSHIFT_DISTRIBUTION_BACKEND)),--nextpnr-binary $(OPENXC7_NEXTPNR_BIN),--docker-image $(OPENXC7_IMAGE)) \
	    $(if $(SHORTSHIFT_RELEASE_MANIFEST),--release-manifest $(SHORTSHIFT_RELEASE_MANIFEST),)
	@# Deliverables export (docs/152 zone split) — same shape as mono/vivado/split:
	@# out/<variant>/<mode>/ with <variant>=default (no floorplans here), <mode>=flow.
	@D="out/default/openxc7"; mkdir -p "$$D"; \
	 for f in $(TOP).bit $(TOP).fasm stats.json runtime.txt; do \
	   cp -f "$(BUILD)/openxc7/$$f" "$$D/" 2>/dev/null || true; done; \
	 echo "[export] default/openxc7 -> $$D"

.PHONY: test-openxc7
test-openxc7: $(BUILD)/openxc7/$(TOP).bit
	$(SHORTSHIFT_PYTHON_BIN) test.py --bitstream $<
