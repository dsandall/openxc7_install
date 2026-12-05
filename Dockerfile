# openXC7 toolchain image (stock): yosys v0.56 + nextpnr-xilinx f681eb3a, on shortshift-base.
#
#   PINNED:
#     build image       debian:trixie-slim (gcc 14, boost 1.83, python 3.13)
#     yosys             git tag v0.56 (9c447ad9d)
#     nextpnr-xilinx    openXC7 upstream commit f681eb3aa519f6ed41670dd8a4b39f87e9fb5498
#     eigen             tag 3.4.0
#     prjxray, python-fasm, prjxray-db, make, iverilog, openFPGALoader
#                       from shortshift-base (ARG BASE; shortshift's images/base/Dockerfile)
#
# Key paths:
#   Chipdb:     none; shortshift mounts its chipdb packages at /opt/chipdb
#   prjxray-db: /usr/share/nextpnr-xilinx/external/prjxray-db/artix7/
#
# Build (from this directory):
#   docker build --build-arg BASE=shortshift-base:dev -t openxc7:dev .
#
# Earlier versions built on debian:bookworm and carried their own prjxray tools and a
# 35t-only chipdb; moving onto the shared base drops those copies.

ARG BASE=ghcr.io/dsandall/shortshift-base:2

FROM debian:trixie-slim AS build
ENV DEBIAN_FRONTEND=noninteractive
RUN apt-get update && apt-get install -y --no-install-recommends \
    build-essential cmake pkg-config clang git ca-certificates \
    tcl-dev libreadline-dev libffi-dev zlib1g-dev libfl-dev \
    libboost-system-dev libboost-filesystem-dev libboost-dev libtbb-dev \
    python3 python3-dev \
    && rm -rf /var/lib/apt/lists/*

# ── Eigen 3.4.0 (nextpnr) ──
FROM build AS build-eigen
ARG EIGEN_VERSION=3.4.0
RUN git clone --branch ${EIGEN_VERSION} --depth 1 \
        https://gitlab.com/libeigen/eigen.git /opt/eigen-src && \
    mkdir -p /opt/eigen-src/build && cd /opt/eigen-src/build && \
    cmake -DCMAKE_INSTALL_PREFIX=/usr/local/eigen3 .. && \
    make install && rm -rf /opt/eigen-src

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

# ── nextpnr-xilinx f681eb3a ──
FROM build AS build-nextpnr
COPY --from=build-eigen /usr/local/eigen3 /usr/local/eigen3
RUN apt-get update && apt-get install -y --no-install-recommends \
    libboost-graph-dev libboost-thread-dev libboost-program-options-dev \
    libboost-iostreams-dev libboost-python-dev python3-ply \
    && rm -rf /var/lib/apt/lists/*
ARG NEXTPNR_COMMIT=f681eb3aa519f6ed41670dd8a4b39f87e9fb5498
RUN git clone https://github.com/openXC7/nextpnr-xilinx.git /opt/nextpnr-src && \
    cd /opt/nextpnr-src && git checkout ${NEXTPNR_COMMIT} && \
    sed -i 's/ system//' CMakeLists.txt && \
    mkdir build && cd build && \
    cmake -DARCH=xilinx -DCMAKE_INSTALL_PREFIX=/usr \
          -DCMAKE_CXX_FLAGS="-I/usr/local/eigen3/include/eigen3 -include cmath -include cstdint" \
          -DUSE_OPENMP=ON .. && \
    make -j$(nproc) && make install && \
    mkdir -p /out && \
    cp -r /opt/nextpnr-src/xilinx/python /out/python && \
    cp /opt/nextpnr-src/xilinx/constids.inc /out/ && \
    rm -rf /opt/nextpnr-src

# ── runtime ──
FROM ${BASE}
COPY --from=build-yosys /usr/local/bin/yosys* /usr/local/bin/
COPY --from=build-yosys /usr/local/share/yosys/ /usr/local/share/yosys/
COPY --from=build-nextpnr /usr/bin/nextpnr-xilinx /usr/bin/
COPY --from=build-nextpnr /out/python/ /usr/share/nextpnr-xilinx/python/
COPY --from=build-nextpnr /out/constids.inc /usr/share/nextpnr-xilinx/
ENV OPENXC7_IMAGE=1
RUN yosys -V && nextpnr-xilinx --version
WORKDIR /work
ENTRYPOINT ["/bin/bash", "-c"]
CMD ["make"]
