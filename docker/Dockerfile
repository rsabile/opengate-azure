# ==============================================================================
# Multi-stage Dockerfile for OpenGATE 9.4 on ARM64 (aarch64)
# Compiles Geant4, ROOT, and GATE from source for linux/arm64
# ==============================================================================
# Build: docker buildx build --platform linux/arm64 -t gate:9.4-arm64 docker/
# ==============================================================================

# ------------------------------------------------------------------------------
# Stage 1: Build environment
# ------------------------------------------------------------------------------
FROM ubuntu:22.04 AS builder

ARG DEBIAN_FRONTEND=noninteractive
ARG GEANT4_VERSION=v11.3.0
ARG ROOT_VERSION=v6-32-08
ARG GATE_VERSION=v9.4.1

# Build dependencies
RUN apt-get update && apt-get install -y --no-install-recommends \
    build-essential \
    ca-certificates \
    cmake \
    curl \
    git \
    libexpat1-dev \
    libfftw3-dev \
    libgl1-mesa-dev \
    libglu1-mesa-dev \
    libssl-dev \
    libtbb-dev \
    libx11-dev \
    libxext-dev \
    libxft-dev \
    libxml2-dev \
    libxmu-dev \
    libxpm-dev \
    python3-dev \
    python3-numpy \
    wget \
    && rm -rf /var/lib/apt/lists/*

WORKDIR /build

# ------------------------------------------------------------------------------
# Build ROOT
# ------------------------------------------------------------------------------
RUN git clone --branch ${ROOT_VERSION} --depth 1 \
      https://github.com/root-project/root.git root-src && \
    mkdir root-build root-install && \
    cd root-build && \
    cmake ../root-src \
      -DCMAKE_INSTALL_PREFIX=/opt/root \
      -DCMAKE_CXX_STANDARD=17 \
      -DCMAKE_BUILD_TYPE=Release \
      -Dminimal=ON \
      -Dgdml=ON \
      -Dxml=ON \
      -Dmathmore=ON \
      -Dbuiltin_xrootd=OFF \
      -Dxrootd=OFF \
      -Dpyroot=OFF \
      -Dtesting=OFF \
      -Dbuiltin_freetype=ON && \
    make -j$(( $(nproc) > 4 ? 4 : $(nproc) )) install && \
    cd /build && rm -rf root-src root-build

# ------------------------------------------------------------------------------
# Build Geant4
# ------------------------------------------------------------------------------
RUN git clone --branch ${GEANT4_VERSION} --depth 1 \
      https://github.com/Geant4/geant4.git geant4-src && \
    mkdir geant4-build && \
    cd geant4-build && \
    cmake ../geant4-src \
      -DCMAKE_INSTALL_PREFIX=/opt/geant4 \
      -DCMAKE_BUILD_TYPE=Release \
      -DCMAKE_CXX_STANDARD=17 \
      -DGEANT4_INSTALL_DATA=ON \
      -DGEANT4_BUILD_MULTITHREADED=OFF \
      -DGEANT4_USE_QT=OFF \
      -DGEANT4_USE_OPENGL_X11=OFF && \
    make -j$(( $(nproc) > 4 ? 4 : $(nproc) )) install && \
    cd /build && rm -rf geant4-src geant4-build

# ------------------------------------------------------------------------------
# Build GATE
# ------------------------------------------------------------------------------
# Build GATE - cmake configure
RUN git clone --branch ${GATE_VERSION} --depth 1 \
      https://github.com/OpenGATE/Gate.git gate-src && \
    mkdir gate-build && \
    cd gate-build && \
    . /opt/root/bin/thisroot.sh && \
    . /opt/geant4/bin/geant4.sh && \
    cmake ../gate-src \
      -DCMAKE_INSTALL_PREFIX=/opt/gate \
      -DCMAKE_BUILD_TYPE=Release \
      -DCMAKE_CXX_STANDARD=17 \
      -DGATE_USE_GEANT4_UIVIS=OFF \
      -DGATE_USE_OPTICAL=OFF \
      -DGATE_USE_TORCH=OFF \
      -DGATE_USE_RTK=OFF \
      -DGATE_USE_ITK=OFF \
      -DGATE_USE_LMF=OFF \
      -DGATE_USE_ECAT7=OFF \
      -DBUILD_TESTING=OFF

# Build GATE - compile & install (limited parallelism to avoid OOM)
RUN cd gate-build && \
    . /opt/root/bin/thisroot.sh && \
    . /opt/geant4/bin/geant4.sh && \
    make -j$(( $(nproc) > 4 ? 4 : $(nproc) )) install && \
    cd /build && rm -rf gate-src gate-build

# ------------------------------------------------------------------------------
# Stage 2: Runtime image (minimal)
# ------------------------------------------------------------------------------
FROM ubuntu:22.04 AS runtime

ARG DEBIAN_FRONTEND=noninteractive

RUN apt-get update && apt-get install -y --no-install-recommends \
    ca-certificates \
    libexpat1 \
    libfftw3-3 \
    libgl1-mesa-glx \
    libglu1-mesa \
    libtbb12 \
    libx11-6 \
    libxext6 \
    libxft2 \
    libxml2 \
    libxmu6 \
    libxpm4 \
    python3 \
    && rm -rf /var/lib/apt/lists/*

# Copy built artifacts from builder
COPY --from=builder /opt/root   /opt/root
COPY --from=builder /opt/geant4 /opt/geant4
COPY --from=builder /opt/gate   /opt/gate

# Environment setup script (compatible with official GATE Docker convention)
RUN echo '#!/bin/bash\n\
export ROOTSYS=/opt/root\n\
export PATH=/opt/gate/bin:/opt/geant4/bin:/opt/root/bin:$PATH\n\
export LD_LIBRARY_PATH=/opt/gate/lib:/opt/geant4/lib:/opt/root/lib:$LD_LIBRARY_PATH\n\
source /opt/root/bin/thisroot.sh\n\
source /opt/geant4/bin/geant4.sh\n' > /etc/mybashrc && \
    chmod +x /etc/mybashrc

# runGate.sh entrypoint (same convention as official opengatecollaboration/gate)
RUN echo '#!/bin/bash\n\
source /etc/mybashrc\n\
cd /APP\n\
Gate $1\n' > /runGate.sh && \
    chmod +x /runGate.sh

WORKDIR /APP

ENTRYPOINT ["/runGate.sh"]
CMD ["mac/main.mac"]
