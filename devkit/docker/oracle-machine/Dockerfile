# Oracle machine image for aio-qubic-dev-kit (installed there as docker/oracle-machine/Dockerfile, the path
# the kit's docker-compose.yml expects; the kit doesn't ship this file). Build context: the kit's
# ./oracle-machine checkout, with its submodules. One image runs the OM node and every oracle service.
FROM ubuntu:22.04 AS build
ENV DEBIAN_FRONTEND=noninteractive
RUN apt-get update \
 && apt-get install -y --no-install-recommends build-essential cmake git ca-certificates \
      libcurl4-openssl-dev libyaml-cpp-dev \
 && rm -rf /var/lib/apt/lists/*
WORKDIR /src
COPY . .
RUN test -f submodules/qubic_core/src/network_messages/header.h \
 || { echo "oracle-machine submodules missing: run 'git submodule update --init --recursive' in the kit"; exit 1; }
RUN cmake -S . -B build -DCMAKE_BUILD_TYPE=Release \
 && cmake --build build -j"$(nproc)" \
 && cmake --install build --prefix /opt/qubic/oracle-machine

FROM ubuntu:22.04
ENV DEBIAN_FRONTEND=noninteractive
RUN apt-get update \
 && apt-get install -y --no-install-recommends libstdc++6 libcurl4 libyaml-cpp0.7 python3 ca-certificates \
 && rm -rf /var/lib/apt/lists/* \
 && groupadd -r oracle && useradd -r -g oracle oracle \
 && mkdir -p /oracle/logs && chown oracle:oracle /oracle/logs
COPY --from=build /opt/qubic/oracle-machine /opt/qubic/oracle-machine
ENV PATH="/opt/qubic/oracle-machine/bin:${PATH}"
WORKDIR /opt/qubic/oracle-machine
USER oracle
