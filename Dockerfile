# Pinned by digest, so the Node.js base changes only when this line does; move it to a newer node:26
# release deliberately, reading the new digest from the registry. The apt packages and the npm
# globals below still resolve at each build, the npm globals subject to the release cooldown.
FROM node:26.15.1@sha256:e0192348de98b1a903e93995ae2f2b1a519872c1757ff3dedeea27b77a2d2acf

ENV DEVCONTAINER=true
ENV NODE_ENV=development

ARG NPM_GLOBAL_DIR=/usr/local/share/npm-global

# Label for cleanup identification
LABEL image-name="devcontainer-base"

# Command-line tools for working in the container (the node image has the basics)
RUN apt-get update && apt-get install -y --no-install-recommends \
  # Core tools
  git sudo procps dnsutils ca-certificates python3 \
  # Shell tools
  fzf less man-db lsof bash-completion \
  # Utilities
  unzip gnupg2 jq aggregate \
  # Search and file tools
  ripgrep fd-find tree \
  && apt-get clean && rm -rf /var/lib/apt/lists/*

# Use the distribution's maintained roots, with the current incident guard applied before npm.
COPY configure-platform-trust.py /usr/local/lib/configure-platform-trust.py
# Hosted builders and non-Debian consumers acquire this reviewed helper by pinned content hash.
COPY scoped-system-trust.mjs /usr/local/lib/scoped-system-trust.mjs
RUN python3 /usr/local/lib/configure-platform-trust.py
ENV NODE_OPTIONS=--use-openssl-ca \
    SSL_CERT_FILE=/etc/ssl/certs/ca-certificates.crt \
    SSL_CERT_DIR=/etc/ssl/certs

# Set up the npm global directory, and npm's supply-chain policy, which matches the host's: no
# version published less than 3 days ago, and no package install scripts.
RUN mkdir -p ${NPM_GLOBAL_DIR} && \
  chown -R node:node /usr/local/share && \
  printf 'prefix=%s\nmin-release-age=3\nignore-scripts=true\n' "${NPM_GLOBAL_DIR}" > /home/node/.npmrc

# Create the workspace directory
RUN mkdir -p /workspace && chown -R node:node /workspace

# Set up bash history persistence
RUN mkdir -p /commandhistory && \
  touch /commandhistory/.bash_history && \
  chown -R node:node /commandhistory
ENV PROMPT_COMMAND='history -a'
ENV HISTFILE=/commandhistory/.bash_history

# Copy custom bash configuration
COPY .bashrc_custom /home/node/.bashrc_custom
RUN chown node:node /home/node/.bashrc_custom

# Source custom bash configuration
RUN echo 'source ~/.bashrc_custom' >> /home/node/.bashrc

# Add the npm global dir, where npm-check-updates installs, and the user-local bin to PATH, so they
# resolve in non-login shells too (e.g. `scripts/dx <cmd>`, which execs directly rather than via
# a login shell).
ENV PATH="${NPM_GLOBAL_DIR}/bin:/home/node/.local/bin:$PATH"

# Enable Corepack so the pnpm/yarn shims exist for every project, and never prompt to
# download a package manager at runtime. Each project fetches the version its package.json
# pins while its image builds (`RUN pnpm --version`), so throwaway dev containers don't
# depend on the network/DNS to provision pnpm on first use.
ENV COREPACK_ENABLE_DOWNLOAD_PROMPT=0
RUN npm install --global --prefix=/usr/local --ignore-scripts --min-release-age=3 corepack@0.36.0 \
  && corepack enable

# Brings a project's node_modules volume up to date with its manifests before each command;
# see the script. Projects on other bases copy it from this image (`COPY --from`).
COPY --chmod=755 sync-dependencies /usr/local/bin/sync-dependencies

# Install npm-check-updates, which the projects' dependency update scripts run, as the node user,
# through npm, so the release cooldown above applies. Coding agents run on the host, not in here.
USER node
RUN npm install -g npm-check-updates@23.1.1 \
  && ncu --version \
  && npm cache clean --force

# Enforce the supply-chain "minimum release age" policy for pnpm in every container:
# don't resolve npm versions published less than 3 days ago (4320 minutes), matching the
# host and the projects. pnpm 11 reads this only from pnpm-workspace.yaml or the global pnpm config
# (config.yaml) — NOT from .npmrc — so write it to the node user's global pnpm config.
RUN mkdir -p /home/node/.config/pnpm \
  && printf 'minimumReleaseAge: 4320\n' > /home/node/.config/pnpm/config.yaml

WORKDIR /workspace
