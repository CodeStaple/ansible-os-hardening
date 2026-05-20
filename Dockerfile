###############################################################################
# Stage 1 — Build / dependency install
###############################################################################
FROM ruby:3.3-slim AS builder

RUN apt-get update && \
    apt-get install -y --no-install-recommends \
      build-essential \
      git \
      python3 \
      python3-pip \
      python3-venv && \
    rm -rf /var/lib/apt/lists/*

# Create a virtualenv for Python packages (PEP 668)
RUN python3 -m venv /opt/venv
ENV PATH="/opt/venv/bin:$PATH"

RUN pip install --no-cache-dir ansible-core

WORKDIR /build

# Install Ruby gems (copy Gemfile first for layer caching)
COPY Gemfile Gemfile
RUN bundle install --jobs="$(nproc)" --retry=3

# Copy the full Ansible role
COPY . .

###############################################################################
# Stage 2 — Production image
###############################################################################
FROM ruby:3.3-slim AS production

RUN apt-get update && \
    apt-get install -y --no-install-recommends \
      python3 \
      python3-venv \
      openssh-client \
      sshpass \
      curl && \
    rm -rf /var/lib/apt/lists/*

# Copy Python virtualenv with Ansible from builder
COPY --from=builder /opt/venv /opt/venv
ENV PATH="/opt/venv/bin:$PATH"

# Copy installed gems
COPY --from=builder /usr/local/bundle /usr/local/bundle

# Set up the Ansible role directory
RUN mkdir -p /ansible/roles/ansible-os-hardening
COPY --from=builder /build /ansible/roles/ansible-os-hardening

ENV ANSIBLE_ROLES_PATH="/ansible/roles"

WORKDIR /ansible/roles/ansible-os-hardening

# Create a tiny health-check server so liveness/readiness probes work
RUN cat <<'HEALTHEOF' > /usr/local/bin/healthcheck-server.sh
#!/bin/sh
while true; do
  echo -e "HTTP/1.1 200 OK\r\nContent-Type: text/plain\r\nContent-Length: 2\r\n\r\nOK" | nc -l -p 8080 -q 1 2>/dev/null || true
done
HEALTHEOF
RUN chmod +x /usr/local/bin/healthcheck-server.sh

# Install netcat for the health-check server
RUN apt-get update && \
    apt-get install -y --no-install-recommends netcat-openbsd && \
    rm -rf /var/lib/apt/lists/*

# Non-root user for production
RUN groupadd --gid 1001 ansible && \
    useradd --uid 1001 --gid ansible --shell /bin/bash --create-home ansible
USER ansible

EXPOSE 8080

# Start health-check server in background, then keep container alive
CMD ["/bin/sh", "-c", "/usr/local/bin/healthcheck-server.sh &\nexec sleep infinity"]
