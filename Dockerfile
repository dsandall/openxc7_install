# openXC7 toolchain — Debian port
#
# Reproducibility status (as of 2026-03-24):
#
#   PINNED:
#     base image        debian:bookworm-slim
#     yosys             git tag v0.56 (9c447ad9d)
#     nextpnr-xilinx    commit f681eb3aa519f6ed41670dd8a4b39f87e9fb5498
#     prjxray           commit c9f02d8576042325425824647ab5555b1bc77833
#     python-fasm       commit ffafe821bae68637fe46e36bcfd2a01b97cdf6f2
#     prjxray-db        bundled in nextpnr-xilinx submodule
#     eigen             tag 3.4.0
#
#   Dependencies versions (Debian bookworm):
#     gcc 12.2, cmake 3.25, boost 1.74, python 3.11
#     tcl-dev 8.6, libreadline-dev 8.2
#
# Key paths:
#   Chipdb:     /opt/chipdb/xc7a35tcpg236.bin
#   prjxray-db: /usr/share/nextpnr-xilinx/external/prjxray-db/artix7/
#
# Build (from repo root):
#   docker build -t openxc7:debian-bookworm -f toolchains/openxc7/Dockerfile toolchains/openxc7/
#
# Run:
#   docker run --rm --entrypoint /bin/sh \
#     -v $(CURDIR):/work -w /work \
#     -v $(BUILD)/openxc7:/work/build/openxc7 \
#     openxc7:debian-bookworm \
#     -c 'yosys ... && nextpnr-xilinx ... && fasm2frames ... && xc7frames2bit ...'

FROM debian:bookworm-slim AS base

ENV DEBIAN_FRONTEND=noninteractive
RUN apt-get update && apt-get install -y --no-install-recommends \
    build-essential cmake ninja-build pkg-config clang lld \
    git curl wget ca-certificates \
    gcc g++ \
    tcl-dev libreadline-dev libffi-dev zlib1g-dev libfl-dev \
    libboost-system-dev libboost-filesystem-dev libboost-dev \
    libtbb-dev \
    python3 python3-dev python3-pip python3-venv python3-numpy \
    python3-yaml \
    && rm -rf /var/lib/apt/lists/*

# ============================================================
# Build stage: Eigen 3.4.0 (pinned tag; required by nextpnr)
# ============================================================
FROM base AS build-eigen

ARG EIGEN_VERSION=3.4.0
RUN git clone --branch ${EIGEN_VERSION} --depth 1 \
        https://gitlab.com/libeigen/eigen.git /opt/eigen-src && \
    mkdir -p /opt/eigen-src/build && cd /opt/eigen-src/build && \
    cmake -DCMAKE_INSTALL_PREFIX=/usr/local/eigen3 .. && \
    make install && \
    ln -sf /usr/local/eigen3/include/eigen3/Eigen /usr/include/Eigen && \
    ln -sf /usr/local/eigen3/include/eigen3/unsupported /usr/include/unsupported && \
    rm -rf /opt/eigen-src

# ============================================================
# Build stage: Yosys 0.56 (pinned)
# ============================================================
FROM base AS build-yosys

RUN apt-get update && apt-get install -y --no-install-recommends \
    bison flex gawk libreadline-dev libffi-dev zlib1g-dev libfl-dev \
    tcl-dev python3-dev tcllib \
    && rm -rf /var/lib/apt/lists/*

# yosys 0.56 tag (v0.56 = commit 9c447ad9d)
RUN git clone --recursive --depth 1 --branch v0.56 https://github.com/YosysHQ/yosys.git /opt/yosys-src && \
    cd /opt/yosys-src && \
    git remote remove origin && \
    git submodule foreach 'git remote remove origin || true' && \
    git prune && \
    git gc --aggressive && \
    make -j$(nproc) PREFIX=/usr/local \
       ENABLE_TCL=1 ENABLE_ABC=1 ENABLE_PLUGINS=1 \
       ENABLE_READLINE=1 ENABLE_ZLIB=1 ENABLE_THREADS=1 \
       ENABLE_LIBYOSYS=0 ENABLE_PYOSYS=0 \
    && make install PREFIX=/usr/local \
    && rm -rf /opt/yosys-src

# ============================================================
# Build stage: prjxray (xc7frames2bit, xc7patch)
# ============================================================
FROM base AS build-prjxray

RUN apt-get update && apt-get install -y --no-install-recommends \
    libboost-all-dev rapidjson-dev \
    && rm -rf /var/lib/apt/lists/*

# NOTE: Set PRJXRAY_COMMIT to pin (defaults to current HEAD at port time)
ARG PRJXRAY_COMMIT=c9f02d8576042325425824647ab5555b1bc77833
RUN git clone --recursive https://github.com/f4pga/prjxray.git /opt/prjxray-src && \
    cd /opt/prjxray-src && \
    git fetch --depth 1 origin ${PRJXRAY_COMMIT} && \
    git checkout ${PRJXRAY_COMMIT} && \
    # Fix absl::Span include for newer compilers
    sed -i '/#include <absl\/types\/span.h>/a #include <cstdint>' \
        lib/include/prjxray/memory_mapped_file.h && \
    mkdir build && cd build && \
    cmake -DCMAKE_INSTALL_PREFIX=/usr/local \
          -DCMAKE_POLICY_VERSION_MINIMUM=3.5 \
          -DBUILD_XC7=ON -DBUILD_XC7P=OFF \
          .. && \
    make -j$(nproc) xc7frames2bit xc7patch && \
    cp tools/xc7frames2bit tools/xc7patch /usr/local/bin/ && \
    cp -r /opt/prjxray-src/prjxray /usr/local/lib/python3.11/dist-packages/prjxray && \
    cp -r /opt/prjxray-src/utils /usr/local/lib/python3.11/dist-packages/utils && \
    install -m 0755 /opt/prjxray-src/utils/fasm2frames.py /usr/local/bin/fasm2frames && \
    rm -rf /opt/prjxray-src

# ============================================================
# Build stage: nextpnr-xilinx (pinned commit)
# ============================================================
FROM base AS build-nextpnr

COPY --from=build-eigen /usr/local/eigen3 /usr/local/eigen3
ENV Eigen3_DIR=/usr/local/eigen3/share/eigen3/cmake
ENV CMAKE_PREFIX_PATH=/usr/local/eigen3:${CMAKE_PREFIX_PATH}

RUN apt-get update && apt-get install -y --no-install-recommends \
    libboost-graph-dev libboost-thread-dev libboost-program-options-dev \
    libboost-iostreams-dev libboost-python-dev python3-ply \
    && rm -rf /var/lib/apt/lists/*

# nextpnr-xilinx commit f681eb3aa519f6ed41670dd8a4b39f87e9fb5498
# This also pins prjxray-db via its submodule
ARG NEXTPNR_COMMIT=f681eb3aa519f6ed41670dd8a4b39f87e9fb5498
RUN git clone --recursive \
        https://github.com/openXC7/nextpnr-xilinx.git /opt/nextpnr-src && \
    cd /opt/nextpnr-src && \
    git fetch --depth 1 origin ${NEXTPNR_COMMIT} && \
    git checkout ${NEXTPNR_COMMIT} && \
    git submodule update --init --recursive && \
    # Disable system eigen (we use our own)
    sed -i 's/ system//' CMakeLists.txt && \
    mkdir build && cd build && \
    cmake -DARCH=xilinx \
          -DCMAKE_INSTALL_PREFIX=/usr \
          -DCMAKE_CXX_FLAGS="-I/usr/local/eigen3/include/eigen3 -include cmath -include cstdint" \
          -DUSE_OPENMP=ON \
          .. && \
    make -j$(nproc) && \
    make install && \
    # Install bbasm
    cp /opt/nextpnr-src/build/bbasm /usr/bin/ && \
    # Install python scripts and data
    mkdir -p /usr/share/nextpnr-xilinx && \
    cp -r /opt/nextpnr-src/xilinx/python /usr/share/nextpnr-xilinx/python && \
    cp /opt/nextpnr-src/xilinx/constids.inc /usr/share/nextpnr-xilinx/ && \
    cp -r /opt/nextpnr-src/xilinx/external /usr/share/nextpnr-xilinx/external && \
    rm -rf /opt/nextpnr-src

# ============================================================
# Build stage: python-fasm (pinned commit ffafe82)
# ============================================================
FROM base AS build-fasm

# default-jdk-headless runs antlr-4.9.3-complete.jar during C++ parser
# generation; uuid-dev is required by the antlr4 C++ runtime's pkg-config
# probe. Without these, fasm's setup.py silently falls back to textX and
# every fasm import emits a RuntimeWarning + uses the much slower parser
# (kept in sync with toolchains/openshort/Dockerfile's build-fasm stage).
RUN apt-get update && apt-get install -y --no-install-recommends \
    default-jdk-headless uuid-dev \
    && rm -rf /var/lib/apt/lists/*

ARG FASM_COMMIT=ffafe821bae68637fe46e36bcfd2a01b97cdf6f2
RUN git clone --depth 100 https://github.com/chipsalliance/fasm.git /opt/fasm-src && \
    cd /opt/fasm-src && \
    git checkout ${FASM_COMMIT} && \
    git submodule update --init --recursive && \
    pip3 install --no-cache-dir --break-system-packages . && \
    rm -rf /opt/fasm-src

# ============================================================
# Final runtime image
# ============================================================
FROM base AS runtime

# Runtime boost libraries (needed by bbasm/nextpnr)
RUN apt-get update && apt-get install -y --no-install-recommends \
    libboost-program-options1.74.0 libboost-iostreams1.74.0 \
    libboost-python1.74.0 libboost-thread1.74.0 libboost-regex1.74.0 \
    && rm -rf /var/lib/apt/lists/*

# Copy built binaries and libraries
COPY --from=build-yosys /usr/local/bin/yosys* /usr/local/bin/
COPY --from=build-yosys /usr/local/share/yosys/ /usr/local/share/yosys/

COPY --from=build-prjxray /usr/local/bin/xc7frames2bit /usr/local/bin/
COPY --from=build-prjxray /usr/local/bin/xc7patch /usr/local/bin/
COPY --from=build-prjxray /usr/local/bin/fasm2frames /usr/local/bin/
COPY --from=build-prjxray /usr/local/lib/python3.11/dist-packages/prjxray/ /usr/local/lib/python3.11/dist-packages/prjxray/
COPY --from=build-prjxray /usr/local/lib/python3.11/dist-packages/utils/ /usr/local/lib/python3.11/dist-packages/utils/

COPY --from=build-nextpnr /usr/bin/nextpnr-xilinx /usr/bin/
COPY --from=build-nextpnr /usr/bin/bbasm /usr/bin/
COPY --from=build-nextpnr /usr/share/nextpnr-xilinx/ /usr/share/nextpnr-xilinx/

COPY --from=build-fasm /usr/local/bin/fasm* /usr/local/bin/
COPY --from=build-fasm /usr/local/lib/python3.11/dist-packages/fasm/ /usr/local/lib/python3.11/dist-packages/fasm/

# Copy eigen3 (needed at runtime for nextpnr)
COPY --from=build-eigen /usr/local/eigen3 /usr/local/eigen3

# Additional Python packages (Debian equivalents of AUR packages)
RUN pip3 install --no-cache-dir --break-system-packages \
    textX pyjson5 simplejson intervaltree more-itertools arpeggio

# prjxray-db: in nextpnr-xilinx external/prjxray-db/artix7/
# prjxray python tools (fasm2frames): built from prjxray submodule

# ── Generate chipdb for Basys3 (xc7a35tcpg236-1) ────────────
RUN mkdir -p /opt/chipdb && \
    python3 /usr/share/nextpnr-xilinx/python/bbaexport.py \
        --device xc7a35tcpg236-1 --bba /tmp/xc7a35tcpg236.bba && \
    bbasm -l /tmp/xc7a35tcpg236.bba /opt/chipdb/xc7a35tcpg236.bin && \
    rm /tmp/xc7a35tcpg236.bba

# ── Environment ───────────────────────────────────────────────
ENV OPENXC7_IMAGE=1
ENV PRJXRAY_DB_DIR=/usr/share/nextpnr-xilinx/external/prjxray-db
ENV PYTHONPATH=/usr/share/nextpnr-xilinx/python:${PYTHONPATH}

WORKDIR /work
ENTRYPOINT ["/bin/bash", "-c"]
CMD ["make"]
