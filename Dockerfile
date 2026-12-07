# openXC7 toolchain image: yosys v0.56 + openXC7/nextpnr himbaechel (xilinx uarch), on
# shortshift-base. The nextpnr is the XC7K480T lane's integration, so the 480T flow and
# shortshift share one nextpnr.
#
#   PINNED (fail-closed; no branch or PR head is fetched):
#     build image       debian:trixie-slim (gcc 14, boost 1.83, python 3.13, eigen 3.4.0)
#     yosys             git tag v0.56 (9c447ad9d), as the legacy image
#     nextpnr           himbaechel/integration.lock: openXC7/nextpnr main 389574c + jrrk2's
#                       pr252 split series + #275/#276/#277 by full SHA, then the locked
#                       `am` patches (himbaechel/patches, sha256 in the lock); assembled by
#                       himbaechel/integrate.sh
#                       + himbaechel/hb-patches/mkpatch_hb_k480t.py (FASM writer: SSTL internal
#                       VREF, LVDS_25 in a 1.5 V HR bank, IBUF_LOW_PWR on HR inputs)
#     prjxray-db        openXC7/prjxray-db 6ce4c9ce (the db the chipdbs are generated from;
#                       fasm2frames/xc7frames2bit use it too); the image keeps artix7 + kintex7,
#                       the families shortshift supports (the build stage uses the whole tree)
#     every vendored file is checked against himbaechel/SHA256SUMS
#     prjxray tools, python-fasm, make, iverilog, openFPGALoader
#                       from shortshift-base (ARG BASE; shortshift's images/base/Dockerfile)
#
# Gate: the unit tests (CTest, built for xc7a50t) must pass, excluding by name only the
# tests the 480T lane excludes: pad_available_is_the_user_io (fails the same on upstream
# main) and the two that open an xc7k325t chipdb.
#
# Key paths:
#   nextpnr-himbaechel, bbasm   /usr/local/bin
#   Chipdb:      none; shortshift mounts its himbaechel chipdb packages at /opt/chipdb
#   prjxray-db:  /usr/share/himbaechel/prjxray-db/<family>
#   generator:   /usr/share/himbaechel/src (himbaechel/ and bba/ of the assembled source;
#                shortshift's images/chipdb/Dockerfile.himbaechel generates chipdbs FROM this image)
#   pins:        /usr/share/himbaechel/PINS, integration.lock, CHIPDB_FAMILY
#
# Build (from this directory):
#   docker build --build-arg BASE=shortshift-base:3 -t openxc7:himbaechel .
# The legacy nextpnr-xilinx image stays buildable from Dockerfile.legacy.

ARG BASE=ghcr.io/dsandall/shortshift-base:3

FROM debian:trixie-slim AS build
ENV DEBIAN_FRONTEND=noninteractive
RUN apt-get update && apt-get install -y --no-install-recommends \
    build-essential cmake pkg-config clang git ca-certificates \
    tcl-dev libreadline-dev libffi-dev zlib1g-dev libfl-dev \
    libboost-system-dev libboost-filesystem-dev libboost-dev libtbb-dev \
    python3 python3-dev \
    && rm -rf /var/lib/apt/lists/*

# ── yosys v0.56 ──
FROM build AS build-yosys
RUN apt-get update && apt-get install -y --no-install-recommends \
    bison flex gawk tcllib && rm -rf /var/lib/apt/lists/*
RUN git clone --recursive --depth 1 --branch v0.56 https://github.com/YosysHQ/yosys.git /opt/yosys-src && \
    cd /opt/yosys-src && \
    make -j$(nproc) PREFIX=/usr/local \
       ENABLE_TCL=1 ENABLE_ABC=1 ENABLE_PLUGINS=1 \
       ENABLE_READLINE=1 ENABLE_ZLIB=1 ENABLE_THREADS=1 \
       ENABLE_LIBYOSYS=0 ENABLE_PYOSYS=0 && \
    make install PREFIX=/usr/local && \
    rm -rf /opt/yosys-src

# ── prjxray-db 6ce4c9ce (openXC7) ──
FROM build AS build-prjxray-db
ARG PRJXRAY_DB_COMMIT=6ce4c9ce5126517ca7c688994629e4d2496575c7
RUN git init -q /opt/prjxray-db && cd /opt/prjxray-db && \
    git remote add origin https://github.com/openXC7/prjxray-db && \
    git fetch -q --depth 1 origin ${PRJXRAY_DB_COMMIT} && git checkout -q FETCH_HEAD && \
    test "$(git rev-parse HEAD)" = "${PRJXRAY_DB_COMMIT}" && rm -rf .git

# The runtime copy: artix7 + kintex7 only (spartan7/virtex7/zynq7 were ~480 MB nothing read).
FROM build-prjxray-db AS prjxray-db-runtime
RUN cd /opt/prjxray-db && rm -rf .github spartan7 virtex7 zynq7 && \
    test -d artix7/xc7a50t && test -d kintex7/xc7k480t

# ── nextpnr himbaechel from integration.lock ──
FROM build AS build-nextpnr
COPY --from=build-prjxray-db /opt/prjxray-db /opt/prjxray-db
RUN apt-get update && apt-get install -y --no-install-recommends \
    libboost-graph-dev libboost-thread-dev libboost-program-options-dev \
    libboost-iostreams-dev libboost-python-dev python3-ply libeigen3-dev \
    && rm -rf /var/lib/apt/lists/*
COPY himbaechel/ /recipe/
RUN cd /recipe && sha256sum --strict -c SHA256SUMS
# integrate.sh fetches only the lock's full SHAs and fails on any drift; submodules come from
# the assembled tree's gitlinks.
RUN bash /recipe/integrate.sh /opt/nextpnr-src && \
    cd /opt/nextpnr-src && git submodule update -q --init --recursive
# The 480T FASM fixes upstream still lacks; prove each one landed.
RUN cd /opt/nextpnr-src && python3 /recipe/hb-patches/mkpatch_hb_k480t.py . && \
    for m in K480T_VREF_MV K480T_LVDS_HR K480T_HR_IBUF_LOW_PWR; do \
      grep -q "$m" himbaechel/uarch/xilinx/fasm.cc || { echo "hb-patches: $m missing" >&2; exit 1; }; \
    done
# The chipdb family names the generator inputs; a source change that moves them must rename it.
ARG CHIPDB_FAMILY=hb-480f879393da-db6ce4c9
RUN key=$(bash /recipe/chipdb-key.sh /opt/nextpnr-src) && \
    { test "hb-${key}-db6ce4c9" = "${CHIPDB_FAMILY}" || \
      { echo "chipdb generator key is hb-${key}-db6ce4c9, CHIPDB_FAMILY says ${CHIPDB_FAMILY}" >&2; exit 1; }; }
ARG JOBS=8
# One build: tests ON with the xc7a50t chipdb the tests open; the binary does not depend on the
# device list (chipdbs load at run time from --chipdb).
RUN cd /opt/nextpnr-src && \
    cmake -S . -B build -DCMAKE_BUILD_TYPE=Release -DARCH=himbaechel -DHIMBAECHEL_UARCH=xilinx \
          -DUSE_OPENMP=ON -DBUILD_GUI=OFF -DBUILD_PYTHON=ON -DBUILD_TESTS=ON \
          -DHIMBAECHEL_PRJXRAY_DB=/opt/prjxray-db -DHIMBAECHEL_XILINX_DEVICES=xc7a50t && \
    cmake --build build --parallel ${JOBS} && \
    GTEST_FILTER="-XilinxPartResourcesTest.pad_available_is_the_user_io:XilinxPackTestK325t.*:XilinxPartResourcesTest.report_counts_a_placed_cell_on_its_bel" \
      bash /recipe/run-tests.sh build /tmp/ctest.txt ${JOBS} && \
    mkdir -p /out/bin /out/share/src && \
    install -m755 build/nextpnr-himbaechel "$(find build -name bbasm -type f -perm -u+x | head -1)" /out/bin/ && \
    cp -a himbaechel bba /out/share/src/ && \
    find /out/share/src -name .git -prune -exec rm -rf {} + && \
    cp /recipe/integration.lock /out/share/integration.lock && \
    echo "${CHIPDB_FAMILY}" > /out/share/CHIPDB_FAMILY && \
    { echo "nextpnr openXC7/nextpnr k480t-int $(cat .k480t-int-head) (integration.lock sha256 $(sha256sum /recipe/integration.lock | cut -c1-16))"; \
      echo "hb-patches mkpatch_hb_k480t.py sha256 $(sha256sum /recipe/hb-patches/mkpatch_hb_k480t.py | cut -c1-16)"; \
      echo "prjxray-db openXC7 6ce4c9ce5126517ca7c688994629e4d2496575c7"; \
      echo "chipdb family ${CHIPDB_FAMILY}"; \
      echo "unit tests (xc7a50t): $(grep -o '[0-9]*% tests passed.*' /tmp/ctest.txt)"; } > /out/share/PINS && \
    cat /out/share/PINS && rm -rf /opt/nextpnr-src

# ── runtime ──
FROM ${BASE}
COPY --from=build-yosys /usr/local/bin/yosys* /usr/local/bin/
COPY --from=build-yosys /usr/local/share/yosys/ /usr/local/share/yosys/
COPY --from=build-nextpnr /out/bin/ /usr/local/bin/
COPY --from=build-nextpnr /out/share/ /usr/share/himbaechel/
COPY --from=prjxray-db-runtime /opt/prjxray-db /usr/share/himbaechel/prjxray-db
ENV OPENXC7_IMAGE=1 OPENXC7_ENGINE=himbaechel
RUN yosys -V && nextpnr-himbaechel --version && cat /usr/share/himbaechel/PINS
WORKDIR /work
ENTRYPOINT ["/bin/bash", "-c"]
CMD ["make"]
