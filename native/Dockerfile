FROM devkitpro/devkita64@sha256:82575ea78651b530b2e232bb3799cfd1fe331514e053d5f724bb4b28191fb79d
# Adds host build/test helpers only; does not upgrade the pinned devkitPro packages.
RUN apt-get update && apt-get install -y --no-install-recommends python3-venv python3-pip python3-cryptography liblz4-1 && rm -rf /var/lib/apt/lists/*
RUN python3 -m venv --system-site-packages /opt/saber-python && /opt/saber-python/bin/python -m pip install --no-cache-dir SCons==4.10.1
ENV PATH=/opt/saber-python/bin:/opt/devkitpro/tools/bin:/opt/devkitpro/devkitA64/bin:$PATH
ENV DEVKITPRO=/opt/devkitpro
ENV DEVKITA64=/opt/devkitpro/devkitA64
WORKDIR /src
