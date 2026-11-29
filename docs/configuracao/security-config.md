---
title: Configuração de Segurança
sidebar_position: 1
---

# Configuração de Segurança

Referência das propriedades lidas pelo `archbase-security` 3.5.0, com o valor padrão que o código usa. O que ligar em
produção, e em que ordem, está em [Endurecimento de segurança](./security-hardening).

:::info Os padrões preservam o comportamento antigo
Várias proteções existem mas vêm **inertes** por padrão, para que atualizar o framework não mude o resultado de
requisições que hoje passam. A subida registra em WARN quais estão inertes. Não confunda "sobe sem erro" com
"está protegido".
:::

## Mínimo para subir

Sem valor padrão — sem elas, a aplicação não sobe (placeholder não resolvido):

```properties
archbase.security.jwt.secret-key=${JWT_SECRET}            # Base64 padrão, >= 32 bytes decodificados (HS256)
archbase.security.jwt.token-expiration=3600000            # ms
archbase.security.jwt.refresh-expiration=604800000        # ms
archbase.security.whitelist=                              # pode ficar vazia, mas precisa existir
archbase.security.cors.allowed-origins=https://app.exemplo.com
archbase.security.cors.allowed-methods=GET,POST,PUT,PATCH,DELETE,OPTIONS
archbase.security.cors.allowed-headers=Authorization,Content-Type,X-TENANT-ID,X-COMPANY-ID
archbase.security.cors.allow-credentials=true
```

Não impede a subida, mas é obrigatória na prática se você usa `@HasPermission` — sem ela o catálogo fica vazio e toda
anotação nega:

```properties
archbase.security.scan-packages=com.suaempresa.seuapp
```

O mesmo em YAML:

```yaml
archbase:
  security:
    jwt:
      secret-key: ${JWT_SECRET}
      token-expiration: 3600000
      refresh-expiration: 604800000
    whitelist: ""
    scan-packages: com.suaempresa.seuapp
    cors:
      allowed-origins: https://app.exemplo.com
      allowed-methods: GET,POST,PUT,PATCH,DELETE,OPTIONS
      allowed-headers: Authorization,Content-Type,X-TENANT-ID,X-COMPANY-ID
      allow-credentials: true
```

`whitelist`, `cors.*` e `public-paths.*` são lidas pela `DefaultArchbaseSecurityConfiguration`. Com uma configuração
própria (`CustomSecurityConfiguration`), elas deixam de valer e a sua classe responde pelos mesmos pontos.

:::danger Propriedades que não existem
Documentação antiga citava chaves que o código **nunca leu**. Se estão no seu `application.yml`, não têm efeito:

| Errado | Certo |
|---|---|
| `archbase.security.jwt.secret` | `archbase.security.jwt.secret-key` |
| `archbase.security.jwt.expiration` | `archbase.security.jwt.token-expiration` |
| `archbase.security.jwt.issuer` | — não existe |
| `archbase.security.method.enabled`, `method.pre-post-enabled` | — não existem; o `MethodSecurityConfig` liga só `prePostEnabled` |
| `archbase.security.permission.cache.*` | — não há cache de permissões |
| `archbase.security.logout.revoke-refresh-token` | — o logout sempre revoga todos os tokens do usuário |
| `archbase.security.api-token.enabled`, `api-token.header-prefix` | — não existem; o token de API vai em `Authorization` |
| `archbase.security.access-schedule.*` | — não existem; o horário de acesso não é aplicado no login |
| `archbase.security.token-cleanup.*` | `archbase.security.token.cleanup.*` |
| `archbase.security.password.require-special-char` | `archbase.security.password.require-special` |
| `archbase.security.authentication.contexts` | — os contextos vêm do `AuthenticationBusinessDelegate` da aplicação |
| `archbase.multitenancy.strategy`, `tenant-resolver`, `tenant-header` | — não existem; o cabeçalho é sempre `X-TENANT-ID` |
:::

## Referência

### Módulo e JWT

| Propriedade | Padrão | Descrição |
|---|---|---|
| `archbase.security.enabled` | `true` | `false` desliga o módulo de fato (desde a 3.5.0); com Spring Security no classpath, vale a cadeia padrão do Spring Boot |
| `archbase.security.jwt.secret-key` | **obrigatória** | Chave HS256 em Base64 padrão, ≥ 32 bytes (`openssl rand -base64 48`) |
| `archbase.security.jwt.token-expiration` | **obrigatória** | Validade do access token, em ms |
| `archbase.security.jwt.refresh-expiration` | **obrigatória** | Validade do refresh token, em ms |
| `archbase.security.jwt.strict-token-use` | `false` | Recusa JWT sem o claim `token_use` (emitido antes da 3.0.11) |
| `archbase.security.jwt.accept-token-query-param` | `true` | Aceita credencial em `?token=` (JWT ou token de API) |

### Rotas públicas, CORS e logout

| Propriedade | Padrão | Descrição |
|---|---|---|
| `archbase.security.whitelist` | **obrigatória** | Rotas anônimas, separadas por vírgula, **somadas** à whitelist padrão (`/api/v1/auth/**`, `/api/v1/apiToken/activate`, `/error`) |
| `archbase.security.public-paths.actuator` | `true` | Libera `/actuator/**` |
| `archbase.security.public-paths.swagger` | `true` | Libera Swagger/OpenAPI |
| `archbase.security.public-paths.static-files` | `true` | Libera `/api/files/**`, `/static/**` e `/*.html`, `/*.png`, `/*.jpg`, `/*.jpeg` |
| `archbase.security.public-paths.registration` | `true` | Auto-cadastro anônimo em `POST /api/v1/auth/register` |
| `archbase.security.public-paths.legacy-app-routes` | `true` | Duas rotas de aplicação específica (deprecado) |
| `archbase.security.cors.allowed-origins` / `allowed-methods` / `allowed-headers` / `allow-credentials` | **obrigatórias** | CORS. Nunca `*` com `allow-credentials=true` |
| `archbase.security.logout.enabled` | `true` | Registra o logout na cadeia de segurança |
| `archbase.security.logout.url` | `/api/v1/auth/logout` | Caminho do logout; um controller seu no mesmo caminho deixa de ser chamado |

### Autorização (core de cinco portões)

| Propriedade | Padrão | Descrição |
|---|---|---|
| `archbase.security.scan-packages` | vazio | Pacotes varridos em busca de `@HasPermission` para alimentar o catálogo |
| `archbase.security.sync.mode` | `apply` | `apply` grava; `report` só registra em log o que faria; `refresh` reescreve descrição, rótulo e categoria das capacidades a partir do código (use uma vez e volte para `apply`). O nível mínimo nunca é reescrito |
| `archbase.security.permission.require-active` | `false` | Só considera permissões de ações e recursos ativos |
| `archbase.security.access-level.enabled` | `false` | Liga o portão LEVEL |
| `archbase.security.access-level.default` | `READER` | Nível de quem não tem perfil, ou cujo perfil não tem nível |
| `archbase.security.require-role.no-resolver-policy` | `permit` | Sem `ArchbaseRoleResolver`: `permit` libera qualquer usuário ativo; `deny` nega |
| `archbase.security.admin-endpoints.policy` | `permit` | Endpoints administrativos de segurança: `permit` (qualquer autenticado), `admin-only`, `permission` |
| `archbase.security.admin-guard.enabled` | `true` | Não-administrador não cria nem promove administrador |
| `archbase.security.admin-guard.allow-unverifiable-principal` | `false` | Libera a gestão de usuários para principal que não é `UserEntity` |
| `archbase.security.diagnostics.enabled` | `false` | Expõe `/api/v1/security/diagnostics/*` (exige `isAdministrator` mesmo ligado) |
| `archbase.security.hardening.validation` | `fail` | `fail` não sobe se uma proteção ligada não puder funcionar; `warn`; `off` |

### Tenant e empresa

| Propriedade | Padrão | Descrição |
|---|---|---|
| `archbase.app.tenant.default.id` | — | Tenant usado quando a requisição não traz `X-TENANT-ID`. Configure explicitamente |
| `archbase.app.tenant.fail-on-missing` | `false` | Recusa a operação sem tenant no contexto em vez de cair no tenant padrão |
| `archbase.app.tenant.accept-query-param` | `true` | Aceita `X-TENANT-ID` / `X-COMPANY-ID` na query string |
| `archbase.security.company.validation` | `off` | Confere `X-COMPANY-ID` contra o usuário (`off` \| `warn` \| `enforce`). Exige um bean `ArchbaseCompanyAccessResolver`; com `enforce`, sem ele a aplicação não sobe |
| `archbase.multitenancy.async.propagate-security-context` | `true` | Propaga o usuário autenticado para tarefas `@Async` |

### Senha, MFA e tentativas

| Propriedade | Padrão | Descrição |
|---|---|---|
| `archbase.security.password.min-length` | `0` | Comprimento mínimo |
| `archbase.security.password.require-digit` / `require-uppercase` / `require-lowercase` / `require-special` | `false` | Classes de caractere exigidas |
| `archbase.security.password.block-common` | `false` | Recusa senhas comuns |
| `archbase.security.password.expiration-days` | `0` | Validade da senha em dias (`0` = sem expiração periódica) |
| `archbase.security.password-change.revoke-sessions` | `false` | Troca autenticada de senha desloga as outras sessões |
| `archbase.security.prevent-user-enumeration` | `false` | Resposta uniforme no pedido de reset de senha |
| `archbase.security.mfa.issuer` | `Archbase` | Nome exibido no app autenticador |
| `archbase.security.crypto.key` | vazio | Chave AES do segredo MFA (Base64 de 16/24/32 bytes). Vazia, ativar MFA falha |
| `archbase.security.rate-limit.enabled` | `true` | Contagem de falhas em login, MFA e reset |
| `archbase.security.rate-limit.max-attempts` / `window-seconds` / `block-seconds` | `10` / `900` / `900` | Limite, janela e bloqueio |
| `archbase.security.rate-limit.discovery.max-attempts` / `discovery.block-seconds` | `200` / `300` | Limite próprio do `GET /api/v1/auth/tenants` |
| `archbase.security.client-ip.trust-forwarded-for` | `false` | Usa `X-Forwarded-For` como origem. Só atrás de proxy que sobrescreve o cabeçalho |

### Token de API

| Propriedade | Padrão | Descrição |
|---|---|---|
| `archbase.security.api-token.hash-enabled` | `true` | Grava só o hash SHA-256; `false` volta a gravar em claro |
| `archbase.security.api-token.hash-migration-enabled` | `true` | Calcula na subida o hash dos tokens antigos |
| `archbase.security.api-token.purge-plaintext` | `false` | **Irreversível**: apaga o valor em claro dos tokens existentes |

### Trilha, limpeza e esquema

| Propriedade | Padrão | Descrição |
|---|---|---|
| `archbase.security.audit.enabled` | `false` | Trilha de eventos (`SEGURANCA_EVENTO`) e Envers |
| `archbase.security.audit.tenant-scoped` | `false` | Leitura da trilha restrita ao tenant de quem consulta |
| `archbase.security.audit.retention-months` | `12` | Purga agendada (`0` desliga) |
| `archbase.security.audit.retention-cron` | `0 30 3 * * *` | Horário da purga |
| `archbase.security.token.cleanup.enabled` | `false` | Purga de tokens expirados; exige `@EnableScheduling` na aplicação |
| `archbase.security.token.cleanup.retention-days` | `30` | Dias de retenção |
| `archbase.security.token.cleanup.cron` | `0 0 1 * * ?` | Horário da limpeza |
| `archbase.security.schema.mode` | `apply` | `apply` cria na subida o que falta das 16 tabelas do módulo; `report` só loga o DDL; `off` |
| `archbase.security.schema.fail-on-error` | `false` | `true` impede a subida se o DDL falhar |

Os módulos opt-in têm propriedades próprias: [archbase-security-oidc](/docs/modulos/security-oidc)
(`archbase.security.oidc.*`) e [archbase-controlplane](/docs/modulos/controlplane) (`archbase.controlplane.*`).

## Segredos por ambiente

Mantenha os segredos fora do repositório e referencie variáveis de ambiente no `application.properties`:

```properties
archbase.security.jwt.secret-key=${JWT_SECRET}
archbase.security.crypto.key=${ARCHBASE_CRYPTO_KEY}
```

```bash
export JWT_SECRET="$(openssl rand -base64 48)"
export ARCHBASE_CRYPTO_KEY="$(openssl rand -base64 32)"
```

### Docker Compose

```yaml
services:
  app:
    image: minha-app:latest
    environment:
      JWT_SECRET: ${JWT_SECRET}
      ARCHBASE_CRYPTO_KEY: ${ARCHBASE_CRYPTO_KEY}
      SPRING_DATASOURCE_URL: jdbc:postgresql://postgres:5432/app
    ports:
      - "8080:8080"
```

### Kubernetes

```yaml
apiVersion: v1
kind: Secret
metadata:
  name: app-secrets
type: Opaque
stringData:
  jwt-secret: "<saída de openssl rand -base64 48>"
  crypto-key: "<saída de openssl rand -base64 32>"
---
apiVersion: apps/v1
kind: Deployment
metadata:
  name: minha-app
spec:
  template:
    spec:
      containers:
        - name: app
          image: minha-app:latest
          env:
            - name: JWT_SECRET
              valueFrom:
                secretKeyRef: { name: app-secrets, key: jwt-secret }
            - name: ARCHBASE_CRYPTO_KEY
              valueFrom:
                secretKeyRef: { name: app-secrets, key: crypto-key }
```

## Por ambiente

```properties
# application-dev.properties
archbase.security.jwt.token-expiration=3600000
archbase.security.cors.allowed-origins=http://localhost:3000,http://localhost:5173
archbase.security.diagnostics.enabled=true
```

```properties
# application-prod.properties — ponto de partida; o resto está em "Endurecimento de segurança"
archbase.security.jwt.token-expiration=900000
archbase.security.cors.allowed-origins=https://app.exemplo.com
archbase.security.public-paths.actuator=false
archbase.security.public-paths.swagger=false
archbase.security.public-paths.registration=false
archbase.security.public-paths.legacy-app-routes=false
archbase.security.whitelist=/actuator/health
# admin-only quebra o auto-registro de telas do archbase-react (ver Endurecimento, Passo 1)
archbase.security.admin-endpoints.policy=admin-only
# crie antes as tabelas _AUD (deployment/sql/auditoria-seguranca-*.sql)
archbase.security.audit.enabled=true
archbase.security.audit.tenant-scoped=true
```

## Próximos passos

- [Endurecimento de segurança](./security-hardening) — o que ligar em produção, em que ordem
- [Guia de Segurança](/docs/guias/security-setup) — implementação completa
- [Módulo archbase-security](/docs/modulos/security) — anotações e funcionamento
