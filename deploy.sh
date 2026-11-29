#!/bin/bash

# Script de Deploy - Archbase Java Documentation
# Docker Swarm Stack

set -e

# Configurações
# O MESMO nome que o workflow "Deploy Docs to VPS" (archbase-app-framework) usa. Com nomes diferentes ficavam duas
# stacks atrás do mesmo roteador do Traefik (Host java.archbase.dev), cada uma com um build: o HTML de uma pedia CSS e
# JS que só existiam na outra, e o site alternava entre carregar e "Your Docusaurus site did not load properly".
STACK_NAME="archbase-java"
FRONTEND_IMAGE="archbase-java-docs"
REGISTRY="" # Deixe vazio para local, ou configure seu registry (ex: registry.example.com/)

echo "======================================"
echo "  Deploy Archbase Java Docs - Docker Swarm"
echo "======================================"
echo ""

# Build das imagens SEM CACHE
echo ""
echo "Construindo imagem do Frontend (no-cache)..."
docker build --no-cache -t ${FRONTEND_IMAGE}:latest .

# Opcional: Tag para registry
# docker tag ${FRONTEND_IMAGE}:latest ${REGISTRY}${FRONTEND_IMAGE}:latest

# Opcional: Push para registry
# docker push ${REGISTRY}${FRONTEND_IMAGE}:latest

# Deploy da stack
echo ""
echo "Fazendo deploy da stack '${STACK_NAME}'..."
docker stack deploy -c docker-compose.stack.yml ${STACK_NAME}
docker service update ${STACK_NAME}_frontend --force

# Stack antiga com o outro nome: se existir, disputa o mesmo domínio e precisa sair.
if docker stack ls --format '{{.Name}}' | grep -qx "archbase-java-docs"; then
    echo ""
    echo "ATENÇÃO: a stack 'archbase-java-docs' ainda existe e atende o mesmo domínio."
    echo "Remova-a com: docker stack rm archbase-java-docs"
fi

echo ""
echo "======================================"
echo "  Deploy iniciado com sucesso!"
echo "======================================"
echo ""
echo "Comandos úteis:"
echo "  docker service ls                              # Listar serviços"
echo "  docker service logs ${STACK_NAME}_frontend -f  # Logs frontend"
echo "  docker stack ps ${STACK_NAME}                  # Status dos containers"
echo "  docker stack rm ${STACK_NAME}                  # Remover stack"
echo ""
echo "Aguardando serviços iniciarem..."
sleep 5
docker service ls --filter name=${STACK_NAME}
echo ""
