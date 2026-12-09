# syntax=docker/dockerfile:1.7

# The fork honors CUSTOM_ACTIONS_RESULTS_URL when set on the runner process.
# Without that setting, existing pools continue using GitHub's Results service.
FROM ghcr.io/falcondev-oss/actions-runner:2.338.2@sha256:45492c3e7f1490f1607282283dfee5c41d61728ca1d13b46f06b80ada585fd7a

ARG NODE_VERSION=22.23.4
# The mirror is a host root; this image appends the official `/dist` layout.
ARG NODE_DIST_MIRROR=https://nodejs.org
ARG NODE_SHA256_AMD64=b8492284c76a54baf58d61668dd0e41ee0fc98adabf9503d30f05d08f55b4406
ARG NODE_SHA256_ARM64=f7a1e486dbc8b286847815b477d4fb5e9fb963ed4489c3e1588853d685f589f9
ARG TARGETARCH

ENV RUNNER_TOOL_CACHE=/opt/hostedtoolcache

LABEL org.opencontainers.image.description="GitHub Actions runner with Node.js 22.23.4 preloaded in the runner tool cache"

USER root

# The pinned runner already contains the tools needed for the official archive
# and future setup-node cache misses.
RUN set -eux; \
    case "${TARGETARCH:-}" in \
      amd64) node_arch=x64; node_sha256="${NODE_SHA256_AMD64}" ;; \
      arm64) node_arch=arm64; node_sha256="${NODE_SHA256_ARM64}" ;; \
      *) echo "unsupported TARGETARCH: ${TARGETARCH:-<empty>}" >&2; exit 1 ;; \
    esac; \
    mirror="${NODE_DIST_MIRROR%/}"; \
    archive="node-v${NODE_VERSION}-linux-${node_arch}.tar.gz"; \
    archive_path="/tmp/${archive}"; \
    url="${mirror}/dist/v${NODE_VERSION}/${archive}"; \
    curl --fail --location --show-error --silent \
      --connect-timeout 15 --max-time 300 \
      --retry 5 --retry-all-errors --retry-delay 2 \
      "${url}" --output "${archive_path}"; \
    printf '%s  %s\n' "${node_sha256}" "${archive_path}" | sha256sum --check --status; \
    tool_dir="${RUNNER_TOOL_CACHE}/node/${NODE_VERSION}/${node_arch}"; \
    install --directory --owner runner --group runner "${tool_dir}"; \
    tar --extract --gzip --file="${archive_path}" --strip-components=1 --directory="${tool_dir}"; \
    test "$("${tool_dir}/bin/node" --version)" = "v${NODE_VERSION}"; \
    touch "${RUNNER_TOOL_CACHE}/node/${NODE_VERSION}/${node_arch}.complete"; \
    chown --recursive runner:runner "${RUNNER_TOOL_CACHE}"; \
    rm --force "${archive_path}"

# Match the consumer lockfile; browser revisions are tied to Playwright versions.
ARG PLAYWRIGHT_VERSION=1.59.1
# Include the Chromium revision for both supported Playwright versions.
ARG PLAYWRIGHT_CHROMIUM_VERSION=1.63.0
ARG AWSCLI_VERSION=1.46.1
ARG KUBECTL_VERSION=v1.33.4
ENV PLAYWRIGHT_BROWSERS_PATH=/ms-playwright
ENV PATH="/opt/node/bin:/opt/yarn/bin:/opt/playwright/node_modules/.bin:${PATH}"

# The shared browser path is image-local and must also be writable by the runner
# so per-repository Playwright revisions can install without permission errors.
RUN set -eux; \
    case "${TARGETARCH}" in amd64) node_arch=x64 ;; arm64) node_arch=arm64 ;; esac; \
    ln -s "${RUNNER_TOOL_CACHE}/node/${NODE_VERSION}/${node_arch}" /opt/node; \
    apt-get update; \
    apt-get install -y --no-install-recommends build-essential unzip zstd postgresql-client libpq-dev python3-pip; \
    zstd --version; \
    case "${TARGETARCH}" in amd64|arm64) kubectl_arch="${TARGETARCH}" ;; *) exit 1 ;; esac; \
    curl --fail --location --show-error --silent --retry 5 \
      "https://dl.k8s.io/release/${KUBECTL_VERSION}/bin/linux/${kubectl_arch}/kubectl" -o /usr/local/bin/kubectl; \
    curl --fail --location --show-error --silent --retry 5 \
      "https://dl.k8s.io/release/${KUBECTL_VERSION}/bin/linux/${kubectl_arch}/kubectl.sha256" -o /tmp/kubectl.sha256; \
    printf '%s  %s\n' "$(cat /tmp/kubectl.sha256)" /usr/local/bin/kubectl | sha256sum --check --status; \
    chmod 0755 /usr/local/bin/kubectl; \
    kubectl version --client; \
    rm -f /tmp/kubectl.sha256; \
    command -v cc; \
    cc --version; \
    python3 -m pip install --no-cache-dir --break-system-packages "awscli==${AWSCLI_VERSION}"; \
    python3 -m awscli --version; \
    npm install --global --prefix /opt/yarn --no-audit --no-fund yarn@1.22.22; \
    yarn --version; \
    npm install --prefix /opt/playwright --no-audit --no-fund "playwright@${PLAYWRIGHT_VERSION}"; \
    playwright install --with-deps; \
    npm install --prefix /opt/playwright-chromium --no-audit --no-fund "playwright@${PLAYWRIGHT_CHROMIUM_VERSION}"; \
    node /opt/playwright-chromium/node_modules/playwright/cli.js install --with-deps chromium; \
    chown -R runner:runner "${PLAYWRIGHT_BROWSERS_PATH}"; \
    chmod -R u+rwX,go+rX "${PLAYWRIGHT_BROWSERS_PATH}"; \
    rm -rf /var/lib/apt/lists/* /root/.npm

USER runner
