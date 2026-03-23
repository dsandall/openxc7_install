FROM archlinux:latest

# Official repo packages
RUN pacman -Syu --noconfirm && \
    pacman -S --noconfirm \
        base-devel git python python-yaml python-numpy python-setuptools \
        python-wheel python-build python-installer python-pip \
        python-arpeggio python-intervaltree python-simplejson \
        python-more-itertools cython \
        antlr4-runtime antlr4 \
        yosys openfpgaloader \
        boost boost-libs cmake pypy3 gawk pkgconf && \
    pacman -Scc --noconfirm

# Build user for makepkg
RUN useradd -m builder && \
    echo "builder ALL=(ALL) NOPASSWD: ALL" >> /etc/sudoers

USER builder
WORKDIR /home/builder

# AUR helper
RUN printf '#!/bin/bash\nset -e\ncd /home/builder\ngit clone "https://aur.archlinux.org/$1.git"\ncd "$1"\nmakepkg -si --noconfirm --skippgpcheck\ncd /home/builder && rm -rf "$1"\n' > /home/builder/aur_install.sh && \
    chmod +x /home/builder/aur_install.sh

# AUR: python-textx -> python-pyjson5 -> python-fasm -> prjxray-db
RUN /home/builder/aur_install.sh python-textx
RUN /home/builder/aur_install.sh python-pyjson5
RUN /home/builder/aur_install.sh python-fasm-git
RUN /home/builder/aur_install.sh prjxray-db-git

# Build prjxray from source (AUR package is broken)
# Provides: xc7frames2bit (C++ tool) + fasm2frames (Python)
USER root
RUN git clone --recursive https://github.com/f4pga/prjxray.git /opt/prjxray-src && \
    cd /opt/prjxray-src && \
    sed -i '/#include <absl\/types\/span.h>/a #include <cstdint>' \
        lib/include/prjxray/memory_mapped_file.h && \
    mkdir build && cd build && \
    cmake -DCMAKE_INSTALL_PREFIX=/usr -DCMAKE_POLICY_VERSION_MINIMUM=3.5 .. && \
    make -j$(nproc) xc7frames2bit xc7patch && \
    cp tools/xc7frames2bit tools/xc7patch /usr/local/bin/ && \
    cd /opt/prjxray-src && \
    pip3 install --break-system-packages . && \
    # pip doesn't install utils/ properly; copy it as a module
    cp -r /opt/prjxray-src/utils /usr/lib/python3.14/site-packages/utils && \
    rm -rf /opt/prjxray-src

# Eigen 3.4.0 (Arch has 5.x which is API-incompatible with nextpnr)
RUN git clone --branch 3.4.0 --depth 1 https://gitlab.com/libeigen/eigen.git /opt/eigen-src && \
    mkdir /opt/eigen-src/build && cd /opt/eigen-src/build && \
    cmake -DCMAKE_INSTALL_PREFIX=/usr/local/eigen3 .. && make install && \
    rm -rf /opt/eigen-src && \
    ln -sf /usr/local/eigen3/include/eigen3/Eigen /usr/include/Eigen && \
    ln -sf /usr/local/eigen3/include/eigen3/unsupported /usr/include/unsupported

# Build nextpnr-xilinx from source
# Provides: nextpnr-xilinx, bbasm
RUN git clone --recursive https://github.com/openXC7/nextpnr-xilinx.git /opt/nextpnr-src && \
    cd /opt/nextpnr-src && \
    # Boost.System is header-only since 1.69; remove from required components
    sed -i 's/ system//' CMakeLists.txt && \
    mkdir build && cd build && \
    cmake -DARCH=xilinx -DCMAKE_INSTALL_PREFIX=/usr \
          -DUSE_OPENMP=ON \
          -DCMAKE_CXX_FLAGS="-include cmath -include cstdint" .. && \
    make -j$(nproc) && \
    make install && \
    cp /opt/nextpnr-src/build/bbasm /usr/bin/ && \
    # Keep python scripts, constids, and metadata for chipdb generation
    mkdir -p /usr/share/nextpnr-xilinx && \
    cp -r /opt/nextpnr-src/xilinx/python /usr/share/nextpnr-xilinx/python && \
    cp /opt/nextpnr-src/xilinx/constids.inc /usr/share/nextpnr-xilinx/ && \
    cp -r /opt/nextpnr-src/xilinx/external /usr/share/nextpnr-xilinx/external && \
    rm -rf /opt/nextpnr-src

# Generate chipdb for Basys3 (xc7a35tcpg236-1)
# Expensive one-time step, cached in this image layer
RUN mkdir -p /opt/chipdb && \
    python3 /usr/share/nextpnr-xilinx/python/bbaexport.py \
        --device xc7a35tcpg236-1 --bba /tmp/xc7a35tcpg236.bba && \
    bbasm -l /tmp/xc7a35tcpg236.bba /opt/chipdb/xc7a35tcpg236.bin && \
    rm /tmp/xc7a35tcpg236.bba

WORKDIR /work
ENTRYPOINT ["/bin/bash", "-c"]
CMD ["make"]
