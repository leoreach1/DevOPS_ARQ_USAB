# -----------------------------------------------------------------------------
# Jenkins LTS preparado para el Jenkinsfile del laboratorio:
#   Docker CLI (usa el socket del host), Node.js 20, kubectl y Snyk CLI.
# Se construye automáticamente con docker-compose.lab.yml.
# -----------------------------------------------------------------------------
FROM jenkins/jenkins:lts-jdk17

USER root

SHELL ["/bin/bash", "-o", "pipefail", "-c"]

# Imagen de laboratorio: se aceptan las versiones vigentes del repositorio apt
# hadolint ignore=DL3008,SC1091
RUN apt-get update \
 && apt-get install -y --no-install-recommends ca-certificates curl gnupg git \
 # Docker CLI
 && install -m 0755 -d /etc/apt/keyrings \
 && curl -fsSL https://download.docker.com/linux/debian/gpg -o /etc/apt/keyrings/docker.asc \
 && echo "deb [arch=$(dpkg --print-architecture) signed-by=/etc/apt/keyrings/docker.asc] https://download.docker.com/linux/debian $(. /etc/os-release && echo "$VERSION_CODENAME") stable" \
      > /etc/apt/sources.list.d/docker.list \
 # Node.js 20
 && curl -fsSL https://deb.nodesource.com/setup_20.x | bash - \
 && apt-get install -y --no-install-recommends docker-ce-cli nodejs \
 # kubectl (versión estable)
 && curl -fsSLo /usr/local/bin/kubectl "https://dl.k8s.io/release/$(curl -fsSL https://dl.k8s.io/release/stable.txt)/bin/linux/$(dpkg --print-architecture)/kubectl" \
 && chmod +x /usr/local/bin/kubectl \
 # Snyk CLI
 && npm install -g snyk@1 \
 && apt-get clean && rm -rf /var/lib/apt/lists/*

# Plugins necesarios para el Jenkinsfile
RUN jenkins-plugin-cli --plugins \
      workflow-aggregator git github credentials-binding timestamper pipeline-stage-view docker-workflow

USER jenkins
