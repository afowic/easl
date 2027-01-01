# Stands in for GitHub's ubuntu-24.04 runner. It has what the runner's image has and the workflows take as given.
# What the workflows install themselves is not here, so that a step that no longer installs it fails here too.
FROM docker.io/library/ubuntu@sha256:2cdbdced2e493da98397988c0b9d4da21e8d4e4294a9bda51ee17d2df95e246a

# Keep the packages that a job downloads, in the volume on /var/cache/apt. The list is the one of the image's
# "Installed apt packages" (actions/runner-images), less what only its own build needs, then what Chrome needs.
# As on the runner, Rust is in the home folder, where some proofs look for it. Its files are in a volume.
RUN rm /etc/apt/apt.conf.d/docker-clean \
 && echo 'Binary::apt::APT::Keep-Downloaded-Packages "true";' > /etc/apt/apt.conf.d/keep-downloads \
 && apt-get update \
 && apt-get install -y --no-install-recommends \
      acl aria2 autoconf automake binutils bison brotli bzip2 ca-certificates cmake coreutils curl dbus dnsutils \
      dpkg-dev fakeroot file findutils flex fonts-noto-color-emoji ftp g++ gcc git gnupg2 iproute2 iputils-ping jq \
      libicu-dev libnss3-tools libsqlite3-dev libssl-dev libtool libyaml-dev locales lz4 m4 make mediainfo \
      net-tools netcat-openbsd openssh-client openssh-server p7zip-full parallel patchelf pigz pkg-config \
      python-is-python3 python3 python3-dbus python3-gi rpm rsync shellcheck sqlite3 ssh sshpass sudo swig tar telnet texinfo time tk tree \
      tzdata unzip upx wget xvfb xz-utils zip zsync \
      fonts-dejavu-core fonts-liberation \
      libnss3 libatk1.0-0t64 libatk-bridge2.0-0t64 libcups2t64 libdrm2 libxkbcommon0 libxcomposite1 libxdamage1 \
      libxfixes3 libxrandr2 libgbm1 libpango-1.0-0 libcairo2 libasound2t64 \
 && useradd --create-home --uid 1001 --shell /bin/bash runner \
 && echo 'runner ALL=(ALL) NOPASSWD:ALL' > /etc/sudoers.d/runner \
 && install -d -o runner -g runner /cache \
 && ln -s /cache/rustup /home/runner/.rustup && ln -s /cache/cargo /home/runner/.cargo

# ubuntuserver's AppArmor attaches its own profiles to programs by path, in containers too. Its profile for netcat
# denies a socket in a proof's private mounts, so netcat goes to a path that the profile does not name.
RUN mv /usr/bin/nc.openbsd /usr/local/bin/easl-nc && ln -sfn /usr/local/bin/easl-nc /etc/alternatives/nc

# Chrome for Testing stands in for the runner's Google Chrome, of the same version: its files stay downloadable.
RUN curl -fsSL -o /tmp/chrome.zip \
      https://storage.googleapis.com/chrome-for-testing-public/158.0.8127.88/linux64/chrome-linux64.zip \
 && echo '59e3b43f8b3aaa292238fbdcfb36a93127debd53e212510dcdc2cc8812b4b57e  /tmp/chrome.zip' | sha256sum -c \
 && unzip -q /tmp/chrome.zip -d /opt && rm /tmp/chrome.zip \
 && ln -s /opt/chrome-linux64/chrome /usr/local/bin/google-chrome

RUN curl -fsSL -o /opt/rustup-init \
      https://static.rust-lang.org/rustup/archive/1.29.3/x86_64-unknown-linux-gnu/rustup-init \
 && echo 'b1c8cb14e30889e7e2999e6b69e62d9e9b9ffc0f4df8180564d306d9680e6c55  /opt/rustup-init' | sha256sum -c \
 && chmod 755 /opt/rustup-init

# desktop-proofs.yml turns off a kernel-wide limit on user namespaces. This container cannot, and must not: it is
# rootless, and namespaces work in it with the limit on. The step's other commands still run.
RUN printf '%s\n' '#!/bin/sh' \
      'case "$*" in' \
      '  *apparmor_restrict_unprivileged_userns=*) echo "EASL-NOT-RUN sysctl $*: a setting of the host kernel" ;;' \
      '  *) exec /usr/sbin/sysctl "$@" ;;' \
      'esac' > /usr/local/sbin/sysctl \
 && chmod 755 /usr/local/sbin/sysctl

USER runner
WORKDIR /work
