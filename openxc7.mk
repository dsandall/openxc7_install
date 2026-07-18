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

OPENXC7_DIR   ?= $(SHORTSHIFT_ROOT)/toolchains/openxc7
OPENXC7_IMAGE ?= openxc7:debian-bookworm
OPENXC7_YOSYS_BIN ?= yosys
OPENXC7_YOSYS_DATDIR ?=
OPENXC7_NEXTPNR_BIN ?= nextpnr-xilinx
OPENXC7_CHIPDB ?= /opt/chipdb
# Host-side chipdb cache for the docker flow (the image bakes only 35t; docs/176 compiles
# 50t everywhere). Manager state, deliberately OUT of the toolchain's tree — generated
# once via the image's bbaexport/bbasm (the guard below prints the command).
OPENXC7_CHIPDB_HOST ?= $(SHORTSHIFT_ROOT)/.shortshift/manager/openxc7/chipdb
OPENXC7_PRJXRAY_DB ?= /usr/share/nextpnr-xilinx/external/prjxray-db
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
	$(if $(SHORTSHIFT_PYTHONHOME),PYTHONHOME=$(SHORTSHIFT_PYTHONHOME)) $(OPENXC7_NEXTPNR_BIN) \
	  --chipdb $(OPENXC7_CHIPDB)/$(subst -1,,$(PART)).bin \
	  --xdc $(XDC) --json build/openxc7/$(TOP).json \
	  --write build/openxc7/$(TOP)_routed.json \
	  --fasm build/openxc7/$(TOP).fasm \
	  --log build/openxc7/nextpnr.log
	$(SHORTSHIFT_PYTHON_BIN) $(OPENXC7_FASM2FRAMES_BIN) \
	  --part $(PART) --db-root $(OPENXC7_PRJXRAY_DB)/artix7 \
	  build/openxc7/$(TOP).fasm > build/openxc7/$(TOP).frames
	$(OPENXC7_FRAMES2BIT_BIN) \
	  --part-file $(OPENXC7_PRJXRAY_DB)/artix7/$(PART)/part.yaml \
	  --part-name $(PART) --frm-file build/openxc7/$(TOP).frames \
	  --output-file build/openxc7/$(TOP).bit
	@$(SHORTSHIFT_PYTHON_BIN) -c "import time; print(round(time.time()-float(open('$(BUILD)/openxc7/.start_time').read()),1))" \
	    > $(BUILD)/openxc7/runtime.txt
else
openxc7:
	@echo "openxc7: select the binary/source launcher, or use the explicit openxc7-docker developer target" >&2
	@exit 2
endif

openxc7-docker: $(EXTRA_DEPS) | $(BUILD)/openxc7
	@date +%s > $(BUILD)/openxc7/.start_time
	@# The image bakes only the 35t chipdb; the repo compiles 50t everywhere (docs/176).
	@# The host chipdb dir (generated once via the image's bbaexport/bbasm into
	@# toolchains/openxc7/build/chipdb — 50t + the extracted 35t) mounts OVER /opt/chipdb.
	@test -f $(OPENXC7_CHIPDB_HOST)/$(subst -1,,$(PART)).bin || { \
	  echo "openxc7-docker: no $(OPENXC7_CHIPDB_HOST)/$(subst -1,,$(PART)).bin — generate it:"; \
	  echo "  docker run --rm --entrypoint /bin/sh -v $(OPENXC7_CHIPDB_HOST):/out $(OPENXC7_IMAGE) \\"; \
	  echo "    -c 'python3 /usr/share/nextpnr-xilinx/python/bbaexport.py --device $(PART) --bba /tmp/x.bba && bbasm -l /tmp/x.bba /out/$(subst -1,,$(PART)).bin'"; \
	  exit 2; }
	@# Mount the repo root (not just the example dir) so designs whose sources live
	@# in sibling example dirs (e.g. riscv-otter-soc -> ../riscv-otter/*.sv) resolve;
	@# the workdir stays at this example's path so relative DESIGN_SOURCES are unchanged.
	docker run --rm --entrypoint /bin/sh \
	  -v $(SHORTSHIFT_ROOT):/repo -w /repo/$(patsubst $(SHORTSHIFT_ROOT)/%,%,$(CURDIR)) \
	  -v $(BUILD)/openxc7:/repo/$(patsubst $(SHORTSHIFT_ROOT)/%,%,$(CURDIR))/build/openxc7 \
	  -v $(OPENXC7_CHIPDB_HOST):/opt/chipdb \
	  $(OPENXC7_IMAGE) \
	  -c '\
	    yosys -p "synth_xilinx -flatten -family xc7 $(YOSYS_EXTRA_FLAGS) -top $(TOP)" $(DESIGN_SOURCES) \
	           -l build/openxc7/yosys.log \
	           -o build/openxc7/$(TOP).json && \
	    nextpnr-xilinx --chipdb /opt/chipdb/$(subst -1,,$(PART)).bin \
	           --xdc $(XDC) --json build/openxc7/$(TOP).json \
	           --write build/openxc7/$(TOP)_routed.json \
	           --fasm build/openxc7/$(TOP).fasm \
	           --log build/openxc7/nextpnr.log && \
	    fasm2frames --part $(PART) --db-root /usr/share/nextpnr-xilinx/external/prjxray-db/artix7 \
	           build/openxc7/$(TOP).fasm > build/openxc7/$(TOP).frames && \
	    xc7frames2bit --part-file /usr/share/nextpnr-xilinx/external/prjxray-db/artix7/$(PART)/part.yaml \
	           --part-name $(PART) --frm-file build/openxc7/$(TOP).frames \
	           --output-file build/openxc7/$(TOP).bit'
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
