FAMILY   := artix7
PART     := xc7a35tcpg236-1
BOARD    := basys3
PROJECT  := counter
XDC      := $(PROJECT).xdc

# Docker Image Name (Debian port; the openxc7-basys3 tag was the pre-port Arch image)
IMAGE    := openxc7:debian-bookworm

# Environment Resources (Docker or Local)
CHIPDB   := /opt/chipdb
DBPART    = $(shell echo $(PART) | sed -e 's/-[0-9]//g')
PRJXRAY_DB_DIR ?= /usr/share/xray/database

# Find nextpnr python dir (Arch installs vary)
NEXTPNR_PYTHON_DIR ?= $(shell find /usr -path "*/nextpnr*/python/bbaexport.py" -printf '%h' -quit 2>/dev/null)

# ── Docker targets (run on host) ─────────────────────────────────────

.PHONY: docker-build docker-synth docker-flash docker-shell

docker-build:
	docker build -t $(IMAGE) .

docker-synth: docker-build
	docker run --rm -v $(CURDIR):/work $(IMAGE) "make synth"

docker-flash: $(PROJECT).bit
	docker run --rm --privileged -v $(CURDIR):/work -v /dev/bus/usb:/dev/bus/usb $(IMAGE) "make flash"

docker-shell:
	docker run --rm -it --privileged -v $(CURDIR):/work -v /dev/bus/usb:/dev/bus/usb --entrypoint /bin/bash $(IMAGE)

# ── Build targets (run inside container) ─────────────────────────────

.PHONY: synth flash clean

synth: $(PROJECT).bit

$(PROJECT).json: $(PROJECT).v
	yosys -p "synth_xilinx -flatten -abc9 -arch xc7 -top $(PROJECT); write_json $@" $<

$(PROJECT).fasm: $(PROJECT).json $(XDC)
	nextpnr-xilinx --chipdb $(CHIPDB)/$(DBPART).bin --xdc $(XDC) --json $< --fasm $@

$(PROJECT).frames: $(PROJECT).fasm
	fasm2frames --part $(PART) --db-root $(PRJXRAY_DB_DIR)/$(FAMILY) $< > $@

$(PROJECT).bit: $(PROJECT).frames
	xc7frames2bit \
		--part_file $(PRJXRAY_DB_DIR)/$(FAMILY)/$(PART)/part.yaml \
		--part_name $(PART) \
		--frm_file $< \
		--output_file $@

flash: $(PROJECT).bit
	openFPGALoader --board $(BOARD) --bitstream $<

clean:
	rm -f *.json *.fasm *.frames *.bit
