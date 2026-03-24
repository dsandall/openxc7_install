# Task: Port openXC7 Docker image from Arch Linux to Debian

## Goal
Rewrite `toolchains/openxc7/Dockerfile` to use Debian (preferred) or Ubuntu 24.04
as the base image instead of Arch Linux. The result must produce identical toolchain
behavior — same yosys, nextpnr-xilinx, and prjxray versions.

## Context
- The current Dockerfile is at `toolchains/openxc7/Dockerfile` — read it first.
- It uses `archlinux` with pacman, AUR packages, and source builds.
- The header comment documents which versions are pinned and which aren't.
- The shortshift Dockerfile at `toolchains/f4pga-shortshift/Dockerfile` is a good
  reference for a multi-stage Ubuntu-based build — read it for patterns.

## Key versions to match
- **yosys 0.56** — Arch ships this as a pacman package. On Debian you'll likely
  need to build from source (yosys git tag `yosys-0.56` or the commit `9c447ad9d`).
- **nextpnr-xilinx** — already built from source at commit `96bb068a`. Keep this.
- **prjxray** — already built from source. Keep this.
- **python-fasm, prjxray-db** — on Arch these come from AUR `-git` packages.
  On Debian, build from source with pip or cmake. The fasm upstream commit is
  `ffafe82` and prjxray-db is `0a0adde` — pin these since we're starting fresh.
- **eigen 3.4.0** — already pinned by git tag. Keep this.

## Requirements
- Use `debian:bookworm` as base (or `ubuntu:24.04` if Debian causes issues)
- Multi-stage build preferred (like the f4pga-shortshift Dockerfile)
- Pin ALL dependencies — no unpinned git clones or floating package versions
- Keep the same ENTRYPOINT/CMD and WORKDIR conventions
- Must generate the Basys3 chipdb (`xc7a35tcpg236-1`) as the final layer
- Keep the Dockerfile well-commented with version annotations
- Do NOT modify any files outside `toolchains/openxc7/`

## Build system integration
The `toolchains.mk` openxc7 target runs:
```
docker run --rm --entrypoint /bin/sh \
  -v $(CURDIR):/work -w /work \
  -v $(BUILD)/openxc7:/work/build/openxc7 \
  $(OPENXC7_IMAGE) \
  -c 'yosys ... && nextpnr-xilinx ... && fasm2frames ... && xc7frames2bit ...'
```
So the image must have: `yosys`, `nextpnr-xilinx`, `bbasm`, `fasm2frames`,
`xc7frames2bit`, and the chipdb at `/opt/chipdb/xc7a35tcpg236.bin`.
The prjxray-db must be at `/usr/share/nextpnr-xilinx/external/prjxray-db/artix7/`.

## Commit when done
Commit with a descriptive message on this branch (`openxc7-debian`).
