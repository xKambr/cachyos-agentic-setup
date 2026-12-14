FROM ubuntu:24.04

ENV DEBIAN_FRONTEND=noninteractive

RUN apt-get update && apt-get install -y --no-install-recommends \
    bash \
    jq \
    shellcheck \
    fish \
    python3 \
    git \
    curl \
    sudo \
    ca-certificates \
    desktop-file-utils \
    && rm -rf /var/lib/apt/lists/*

RUN useradd -m -s /bin/bash tester \
    && printf '%s\n' \
       'Defaults:tester !secure_path' \
       'Defaults:tester env_keep += "PATH HOME MOCK_LOG_FILE MOCK_CURL_MODE MOCK_UV_FAIL_THEMING"' \
       'tester ALL=(ALL) NOPASSWD: ALL' \
       > /etc/sudoers.d/tester \
    && chmod 0440 /etc/sudoers.d/tester

USER tester
WORKDIR /home/tester
