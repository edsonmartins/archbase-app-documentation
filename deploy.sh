#!/bin/bash

# Deploy - Archbase Java Documentation (java.archbase.dev)
#
# O site é o serviço `archbase_java-docs` da stack `archbase` (a mesma das documentações React e Flutter), com a
# imagem ghcr.io/integrall-tech/archbase-java-docs que a tag v* deste repositório publica
# (.github/workflows/build-and-publish.yml). Este script só troca a imagem desse serviço.
#
# Não crie outra stack para o site: duas stacks com o mesmo roteador do Traefik atendem java.archbase.dev com builds
# diferentes, e o HTML de uma pede CSS e JS que só existem na outra ("Your Docusaurus site did not load properly").
#
# Uso: ./deploy.sh 1.0.6      (a tag da imagem; "latest" pode reaproveitar a imagem em cache)

set -e

VERSION="${1:?Informe a tag da imagem, ex.: ./deploy.sh 1.0.6}"
SERVICE="archbase_java-docs"
IMAGE="ghcr.io/integrall-tech/archbase-java-docs:${VERSION}"

echo "Atualizando ${SERVICE} para ${IMAGE}..."
docker service update --with-registry-auth --image "${IMAGE}" "${SERVICE}"

for antiga in archbase-java archbase-java-docs; do
    if docker stack ls --format '{{.Name}}' | grep -qx "${antiga}"; then
        echo ""
        echo "ATENÇÃO: a stack '${antiga}' disputa java.archbase.dev com o ${SERVICE}."
        echo "Remova-a com: docker stack rm ${antiga}"
    fi
done

docker service ps "${SERVICE}" --no-trunc | head -5
