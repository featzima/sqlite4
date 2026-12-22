# The x86-64 Linux system in which everything is proven, built and tested. docker/run.sh uses it.
FROM --platform=linux/amd64 ubuntu:24.04@sha256:541f4bc68ba6724c7bbf055e3f8e9fd1be134f690a5521a22e7904249ed82f09

RUN apt-get update \
 && DEBIAN_FRONTEND=noninteractive apt-get install -y --no-install-recommends \
      ca-certificates curl gcc git libc6-dev python3 rsync tcl \
 && rm -rf /var/lib/apt/lists/*

RUN curl -fsSL -o /usr/local/bin/bazel \
      https://github.com/bazelbuild/bazelisk/releases/download/v1.31.0/bazelisk-linux-amd64 \
 && echo "37c6c243a5a0d2cb6a16a74012c108c47ae9eb5c0455251881e66e7f393a4ce1  /usr/local/bin/bazel" | sha256sum -c \
 && chmod +x /usr/local/bin/bazel

COPY bazelrc /etc/bazel.bazelrc
ENV BAZELISK_HOME=/cache/bazelisk
WORKDIR /host
