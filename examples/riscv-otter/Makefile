FAMILY   := artix7
PART     := xc7a35tcpg236-1
BOARD    := basys3
PROJECT  := otter
TOP      := OTTER_Wrapper_Programmable
XDC      := basys3.xdc

SV_SOURCES := $(wildcard *.sv)

IMAGE    := openxc7-basys3
CHIPDB   := /opt/chipdb
PRJXRAY_DB_DIR := /usr/share/xray/database
DBPART    = $(shell echo $(PART) | sed -e 's/-[0-9]//g')

.PHONY: all synth flash clean docker-synth docker-flash docker-shell

all: synth

docker-synth:
	docker run --rm -v $(CURDIR):/work $(IMAGE) "make synth"

docker-flash: $(PROJECT).bit
	docker run --rm --privileged -v $(CURDIR):/work -v /dev/bus/usb:/dev/bus/usb $(IMAGE) "make flash"

docker-shell:
	docker run --rm -it --privileged -v $(CURDIR):/work -v /dev/bus/usb:/dev/bus/usb --entrypoint /bin/bash $(IMAGE)

synth: $(PROJECT).bit

$(PROJECT).json: $(SV_SOURCES)
	yosys -p "synth_xilinx -flatten -abc9 -arch xc7 -nodsp -top $(TOP); write_json $@" $^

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
