# openXC7 toolchain — reproducible FPGA build environment
#
# Reproducibility status (as of 2026-03-23):
#
#   PINNED:
#     base image     archlinux digest sha256:70aace... (2026-03-15)
#     pacman pkgs    frozen via archive.archlinux.org/repos/2026/03/15
#                    yosys=0.56-1, python=3.14.3-1, boost=1.89.0-4,
#                    cmake=4.3.0-1, antlr4=4.13.2-1
#     nextpnr-xilinx commit 96bb068a (version 0.8.2-67-g96bb068a)
#                    also pins prjxray-db via its submodule
#     eigen          tag 3.4.0
#
#   NOT PINNED (rebuild may differ):
#     AUR: python-textx, python-pyjson5  — stable release packages,
#          low risk but PKGBUILD repo is not commit-pinned
#     AUR: python-fasm-git (0.0.2.r100.gffafe82) — "-git" package
#          clones upstream HEAD inside makepkg; commit ffafe82 at
#          time of capture. To fully pin: build from source with
#          git checkout ffafe82, or pin the AUR PKGBUILD commit AND
#          patch its pkgver()/source to a fixed rev.
#     AUR: prjxray-db-git (r258.0a0adde) — same issue as fasm-git;
#          commit 0a0adde at capture. However, prjxray-db is ALSO
#          bundled as a nextpnr-xilinx submodule (which IS pinned),
#          so this AUR copy only matters for the fasm2frames Python
#          codepath. Could be eliminated by using the nextpnr copy.
#     prjxray (xc7frames2bit) — ARG defaults to HEAD. Set
#          PRJXRAY_COMMIT to a specific hash to pin.
#
#   To fully reproduce the 2026-03-23 working image, pass:
#     --build-arg PRJXRAY_COMMIT=<hash>
#   and consider building python-fasm + prjxray-db from source
#   instead of AUR -git packages.

# ── Pin the Arch base image by digest (2026-03-15 snapshot) ──
FROM archlinux@sha256:70aace0bf67d14280ca54bc2c7ee15c5fff62684131b34ab38f99f730b643733

# Point pacman at the frozen archive so package versions are reproducible
RUN echo 'Server = https://archive.archlinux.org/repos/2026/03/15/$repo/os/$arch' \
      > /etc/pacman.d/mirrorlist

# ── System packages (versions frozen by archive date above) ──
RUN pacman -Syu --noconfirm && \
    pacman -S --noconfirm \
        base-devel git python python-yaml python-numpy python-setuptools \
        python-wheel python-build python-installer python-pip \
        python-arpeggio python-intervaltree python-simplejson \
        python-more-itertools cython \
        antlr4-runtime antlr4 \
        yosys \
        boost boost-libs cmake pypy3 gawk pkgconf && \
    pacman -Scc --noconfirm

# ── Build user for makepkg (AUR packages) ────────────────────
RUN useradd -m builder && \
    echo "builder ALL=(ALL) NOPASSWD: ALL" >> /etc/sudoers

USER builder
WORKDIR /home/builder

# AUR helper — clones a specific PKGBUILD commit if $2 is provided
RUN printf '#!/bin/bash\nset -e\ncd /home/builder\ngit clone "https://aur.archlinux.org/$1.git"\ncd "$1"\nif [ -n "$2" ]; then git checkout "$2"; fi\nmakepkg -si --noconfirm --skippgpcheck\ncd /home/builder && rm -rf "$1"\n' \
      > /home/builder/aur_install.sh && \
    chmod +x /home/builder/aur_install.sh

# AUR packages
# NOTE: python-textx and python-pyjson5 are stable release packages (low drift risk).
# NOTE: python-fasm-git and prjxray-db-git are "-git" packages that clone upstream
#       HEAD at build time. The PKGBUILD commit is not pinned here either.
#       Versions at time of capture:
#         python-fasm-git    0.0.2.r100.gffafe82  (upstream commit ffafe82)
#         prjxray-db-git     r258.0a0adde          (upstream commit 0a0adde)
#       To pin: either pass a PKGBUILD commit as $2 and patch the source() to
#       a fixed rev, or build these from source instead of using AUR.
RUN /home/builder/aur_install.sh python-textx
RUN /home/builder/aur_install.sh python-pyjson5
RUN /home/builder/aur_install.sh python-fasm-git
RUN /home/builder/aur_install.sh prjxray-db-git

# ── prjxray (xc7frames2bit + fasm2frames) from source ───────
USER root

# NOTE: defaults to HEAD — pass --build-arg PRJXRAY_COMMIT=<hash> to pin
ARG PRJXRAY_COMMIT=HEAD
RUN git clone --recursive https://github.com/f4pga/prjxray.git /opt/prjxray-src && \
    cd /opt/prjxray-src && \
    git checkout ${PRJXRAY_COMMIT} && \
    sed -i '/#include <absl\/types\/span.h>/a #include <cstdint>' \
        lib/include/prjxray/memory_mapped_file.h && \
    mkdir build && cd build && \
    cmake -DCMAKE_INSTALL_PREFIX=/usr -DCMAKE_POLICY_VERSION_MINIMUM=3.5 .. && \
    make -j$(nproc) xc7frames2bit xc7patch && \
    cp tools/xc7frames2bit tools/xc7patch /usr/local/bin/ && \
    cd /opt/prjxray-src && \
    pip3 install --break-system-packages . && \
    cp -r /opt/prjxray-src/utils /usr/lib/python3.14/site-packages/utils && \
    rm -rf /opt/prjxray-src

# ── Eigen 3.4.0 (pinned tag; Arch has 5.x, API-incompatible with nextpnr)
RUN git clone --branch 3.4.0 --depth 1 https://gitlab.com/libeigen/eigen.git /opt/eigen-src && \
    mkdir /opt/eigen-src/build && cd /opt/eigen-src/build && \
    cmake -DCMAKE_INSTALL_PREFIX=/usr/local/eigen3 .. && make install && \
    rm -rf /opt/eigen-src && \
    ln -sf /usr/local/eigen3/include/eigen3/Eigen /usr/include/Eigen && \
    ln -sf /usr/local/eigen3/include/eigen3/unsupported /usr/include/unsupported

# ── nextpnr-xilinx (pinned commit, also pins prjxray-db submodule)
ARG NEXTPNR_COMMIT=96bb068a
RUN git clone --recursive https://github.com/openXC7/nextpnr-xilinx.git /opt/nextpnr-src && \
    cd /opt/nextpnr-src && \
    git checkout ${NEXTPNR_COMMIT} && \
    git submodule update --init --recursive && \
    sed -i 's/ system//' CMakeLists.txt && \
    mkdir build && cd build && \
    cmake -DARCH=xilinx -DCMAKE_INSTALL_PREFIX=/usr \
          -DUSE_OPENMP=ON \
          -DCMAKE_CXX_FLAGS="-include cmath -include cstdint" .. && \
    make -j$(nproc) && \
    make install && \
    cp /opt/nextpnr-src/build/bbasm /usr/bin/ && \
    mkdir -p /usr/share/nextpnr-xilinx && \
    cp -r /opt/nextpnr-src/xilinx/python /usr/share/nextpnr-xilinx/python && \
    cp /opt/nextpnr-src/xilinx/constids.inc /usr/share/nextpnr-xilinx/ && \
    cp -r /opt/nextpnr-src/xilinx/external /usr/share/nextpnr-xilinx/external && \
    rm -rf /opt/nextpnr-src

# ── Generate chipdb for Basys3 (xc7a35tcpg236-1) ────────────
RUN mkdir -p /opt/chipdb && \
    python3 /usr/share/nextpnr-xilinx/python/bbaexport.py \
        --device xc7a35tcpg236-1 --bba /tmp/xc7a35tcpg236.bba && \
    bbasm -l /tmp/xc7a35tcpg236.bba /opt/chipdb/xc7a35tcpg236.bin && \
    rm /tmp/xc7a35tcpg236.bba

WORKDIR /work
ENTRYPOINT ["/bin/bash", "-c"]
CMD ["make"]
