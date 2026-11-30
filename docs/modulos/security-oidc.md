---
title: archbase-security-oidc
sidebar_position: 5
---

# archbase-security-oidc

Aceita access tokens de um IdP OIDC externo — ArchGuard, Keycloak, Microsoft Entra ID, Auth0, Okta — **ao lado** do
login próprio do Archbase. O token do IdP prova **quem** é a pessoa; **o que** ela pode fazer continua decidido pelo
[archbase-security](./security), nos cinco portões, lendo só o banco. Disponível a partir da 3.5.0.

| Recurso | Resumo |
|---|---|
| Bearer externo | Valida assinatura (JWKS), algoritmo, emissor, `aud`, validade e claims exigidos de cada provedor |
| Usuário local | Encontra o `UserEntity` por vínculo gravado, por e-mail ou cria por JIT |
| Troca de token | `POST /api/v1/auth/oidc/exchange` devolve uma sessão local curta |
| Introspecção | RFC 7662, para pegar revogação antes do `exp` |
| Logout | Revoga o token do IdP nesta aplicação e devolve o `end_session_endpoint` |
| Back-channel logout | OIDC Back-Channel Logout 1.0 |
| Migração entre IdPs | Exportação, dry-run com hash e execução, para trocar o login próprio por um IdP sem recadastrar ninguém |
| Entrada por SCIM 2.0 | O IdP (Entra ID, Okta) cria, altera e desativa usuários em `/scim/v2`. A partir da 4.1.0 |

## Ativação

**Opt-in em dois passos**; nada acontece sem os dois:

```xml
<dependency>
    <groupId>br.com.archbase</groupId>
    <artifactId>archbase-security-oidc</artifactId>
    <version>4.1.0</version>
</dependency>
```

e ao menos um provedor em `archbase.security.oidc.providers.<id>`. Com o jar e sem provedor, nenhum bean é criado,
nenhuma tabela é tocada e sai um WARN de módulo inerte.

**Configuração errada não sobe.** O `OidcStartupValidator` confere todos os provedores na subida e lista **todos** os
erros de uma vez: algoritmo simétrico, `audiences` vazio, emissor por HTTP, mais de uma (ou nenhuma) fonte de tenant,
`jit` com `tenant.header`. Cada regra fecha um token forjável ou um tenant escolhido pelo cliente.

## Como o token é tratado

![Token de IdP externo até o usuário local](/img/oidc-token-flow.svg)

O módulo registra o `OidcBearerAuthenticator` no SPI `ExternalBearerAuthenticator` do `archbase-security`, com
`@Order(ORDER_OIDC)` = 200. O `ArchbaseJwtAuthenticationFilter` oferece cada Bearer JWT aos autenticadores externos em
ordem, e o primeiro que aceita assume a requisição:

| `iss` do token (lido antes de verificar) | Quem valida |
|---|---|
| De um provedor configurado | Este módulo |
| Qualquer outro | O login próprio do Archbase, como antes |

**Um token reconhecido e inválido é recusado**, nunca repassado ao login próprio. A validação (`check()`) não toca no
banco da aplicação; só depois de o filtro fixar o tenant da requisição o `authenticate()` procura o usuário local, já
no tenant certo.

### Usuário local

O `OidcIdentityLinker` procura, no tenant da requisição:

1. o **vínculo** gravado (`provedor + tenant + sub` → usuário, em `SEGURANCA_IDENTIDADE_EXTERNA`) — daí em diante o
   e-mail pode mudar no IdP;
2. sem vínculo, o **e-mail**, se `users.link-by-email` permitir — e grava o vínculo;
3. sem vínculo nem cadastro, com `users.provisioning=jit`, **cria** o usuário sem grupo, sem perfil, sem senha e, por
   padrão, inativo (`users.jit.status=pending`).

Já existindo cadastro com aquele e-mail, nunca cria outro: vincula a ele ou recusa com `403 USER_NOT_LINKED`. O usuário
autenticado é o `UserEntity` local, então `@HasPermission`, `@RequireProfile` e companhia funcionam igual ao login
próprio, e `ArchbaseCurrentUser.of(authentication)` o devolve.

### Garantias

- Papel do token **nunca** vira permissão direta nem administrador. Com `role-mapping` ligado, só papéis listados
  explicitamente viram participação em **grupo local que já existe**.
- O tenant do token vence o `X-TENANT-ID`; divergência é `403 TENANT_MISMATCH`.
- `tenant.header=true` só aceita quem já tem vínculo naquele tenant: o cabeçalho não escolhe tenant.
- Usuário inativo ou bloqueado é recusado (`403 USER_DISABLED`), mesmo com token válido.

## Propriedades

Por provedor, sob `archbase.security.oidc.providers.<id>`. O `<id>` vai para o vínculo gravado: só minúsculas, dígitos
e hífen (até 40), e **não deve ser trocado depois de em uso**.

| Propriedade | Padrão | Regra |
|---|---|---|
| `issuer` | — | Emissor exato. Exatamente um entre `issuer` e `issuer-pattern` |
| `issuer-pattern` | — | Com `{tid}` uma vez (Entra multi-tenant). Exige `jwks-uri` e `allowed-tenants` |
| `allowed-tenants` | — | `tid` do IdP → tenant do Archbase. Só com `issuer-pattern`; `tid` fora do mapa é recusado |
| `jwks-uri` | descoberta | Vazio = `<issuer>/.well-known/openid-configuration` |
| `audiences` | — | **Obrigatório.** Ao menos um precisa estar no `aud` |
| `algorithms` | `RS256` | Só RS256/384/512, PS256/384/512, ES256/384/512 |
| `clock-skew` | `30s` | De 0 a 5 min |
| `required-claims` | — | Claim → valor exigido (ex.: `tokenType: access-token`) |
| `allow-insecure-http` | `false` | Sem ele, emissor, JWKS, introspecção e end-session precisam ser `https://`. Só para desenvolvimento |
| `claims.subject` | `sub` | Identificador estável. Entra: `oid`; Okta: `uid` |
| `claims.email` / `email-verified` / `name` | `email` / `email_verified` / `name` | Nome do claim (aceita URL) ou caminho com pontos |
| `claims.roles` | `[]` | Claims com papéis. Obrigatório com `role-mapping.sync` ligado |
| `tenant.claim` / `tenant.fixed` / `tenant.header` | — / — / `false` | **Exatamente uma fonte**. Com `issuer-pattern`, a fonte é `allowed-tenants` e nenhuma outra |
| `users.provisioning` | `existing-user` | `existing-user` \| `jit`. `jit` não combina com `tenant.header` |
| `users.jit.status` | `pending` | `pending` \| `active` (WARN na subida) |
| `users.link-by-email` | `verified-only` | `verified-only` \| `trusted-provider` (WARN) \| `never` |
| `users.local-password` | `keep` | `keep` \| `disable-on-link`: quem tem vínculo deixa de entrar, trocar e redefinir senha local |
| `role-mapping.sync` | `off` | `off` \| `add` (só inclui) \| `mirror` (também remove, só dos grupos mapeados) |
| `role-mapping.map` | — | Papel → nome do grupo local. Chave com `/`, `.` ou `:` precisa de colchetes |
| `introspection.enabled` | `false` | RFC 7662 |
| `introspection.uri` / `client-id` / `client-secret` | — | Obrigatórios com introspecção ligada |
| `introspection.cache-ttl` | `30s` | De 0 a 10 min; nunca além do `exp` |
| `introspection.on-error` | `deny` | `deny` (`503 IDP_UNAVAILABLE`) \| `allow` (aceita só pela assinatura; WARN) |
| `logout.end-session-uri` | — | Devolvido pelo logout para o frontend redirecionar |
| `logout.backchannel.enabled` | `false` | Aceita o aviso de logout do IdP |
| `logout.backchannel.audiences` | `audiences` | `client_id` da aplicação no IdP, se diferente do `aud` do access token |
| `logout.backchannel.max-age` | `5m` | De 1 s a 15 min |
| `logout.backchannel.token-lifetime` | `24h` | De 1 min a 30 dias; precisa cobrir o access token mais longo do IdP |
| `logout.backchannel.revoke-local-sessions` | `true` | Também revoga as sessões locais. Só funciona com `claims.subject=sub` |
| `scim.enabled` | `false` | Liga o `/scim/v2` para este provedor (4.1.0) |
| `scim.token-max-validity` | `365d` | De 1 dia a 10 anos. Validade máxima (e padrão) de um token SCIM |
| `scim.allow-link-existing` | `true` | O IdP pode assumir quem já existia no tenant com o mesmo e-mail. `false`: só enxerga o que ele criou |
| `scim.external-id-is-subject` | `false` | O `externalId` do SCIM é o mesmo valor de `claims.subject` (Okta: sim; Entra: só mapeando `externalId` ← `objectId`). Grava também o vínculo do login |

Globais:

| Propriedade | Padrão | |
|---|---|---|
| `archbase.security.oidc.exchange.enabled` | `false` | Liga a troca de token |
| `archbase.security.oidc.exchange.local-token-ttl` | `15m` | Validade da sessão local emitida; nunca passa de `archbase.security.jwt.token-expiration` |

## Exemplos por provedor

Os exemplos abaixo são os do README do módulo, carregados e validados pelo `OidcStartupValidator` no teste
`ExemplosDocumentadosTest`. `tenant` fica **direto no provedor**, não dentro de `claims` — fora do lugar, a subida
falha com "informe exatamente uma fonte".

```yaml
archbase:
  security:
    oidc:
      providers:

        # ArchGuard (superfície legada Casdoor). Aplicação com tokenFormat: JWT-Standard.
        archguard:
          issuer: https://idp.empresa.com
          jwks-uri: https://idp.empresa.com/.well-known/archbase-app/jwks
          audiences: [ archbase-app-client-id ]
          algorithms: [ RS256 ]
          required-claims:
            tokenType: access-token
          tenant:
            claim: owner                      # organização do usuário
          introspection:
            enabled: true
            uri: https://idp.empresa.com/api/login/oauth/introspect
            client-id: archbase-app-client-id
            client-secret: ${ARCHGUARD_CLIENT_SECRET}
          logout:
            backchannel:
              enabled: true

        # Keycloak: um realm por cliente, tenant fixo.
        keycloak:
          issuer: https://sso.empresa.com/realms/empresa
          audiences: [ archbase-api ]         # exige "Audience mapper"; o padrão do Keycloak é "account"
          tenant:
            fixed: empresa
          claims:
            roles: [ realm_access.roles, resource_access.archbase-api.roles ]
          role-mapping:
            sync: add
            map:
              financeiro: Financeiro
              "[empresa/vendas]": Vendas      # chave com / . : precisa de colchetes

        # Microsoft Entra ID multi-tenant: o tenant vem de allowed-tenants, e de nenhuma outra fonte.
        entra:
          issuer-pattern: https://login.microsoftonline.com/{tid}/v2.0
          jwks-uri: https://login.microsoftonline.com/common/discovery/v2.0/keys
          allowed-tenants:
            "[11111111-2222-3333-4444-555555555555]": cliente-a
            "[66666666-7777-8888-9999-000000000000]": cliente-b
          audiences: [ "api://archbase-api" ]
          required-claims:
            ver: "2.0"                        # manifest: accessTokenAcceptedVersion = 2
          claims:
            subject: oid                      # "sub" é pairwise por aplicação; o estável é oid
            roles: [ roles ]
          users:
            link-by-email: never              # Entra não emite email_verified

        # Auth0 com Organizations.
        auth0:
          issuer: https://empresa.us.auth0.com/   # com barra final
          audiences: [ https://api.empresa.com ]
          tenant:
            claim: org_id
          claims:
            email: https://empresa.com/email  # claim customizado exige namespace
            roles: [ permissions ]

        # Okta (custom authorization server), sem tenant no token.
        okta:
          issuer: https://empresa.okta.com/oauth2/default
          audiences: [ "api://default" ]
          tenant:
            header: true                      # só entra quem já tem vínculo naquele tenant
          claims:
            subject: uid                      # "sub" costuma ser o login e pode mudar
            roles: [ groups ]
          users:
            link-by-email: never
```

## Endpoints

Os de `/api/v1/auth/**` são públicos na configuração padrão do Archbase. Quem usa `CustomSecurityConfiguration`
precisa mantê-los fora da autenticação.

| Método e caminho | Para quê |
|---|---|
| `POST /api/v1/auth/oidc/exchange` | Só com `exchange.enabled`. Corpo `{"token": "<access token do IdP>"}`; devolve uma sessão local curta, **sem refresh token** — quando vence, o cliente troca de novo |
| `POST /api/v1/auth/oidc/logout` | Com o token do IdP no `Authorization`: revoga-o **nesta aplicação** (todas as instâncias) e devolve o `end_session_endpoint`, se configurado, para o navegador encerrar a sessão no IdP |
| `POST /api/v1/auth/oidc/backchannel-logout` | OIDC Back-Channel Logout 1.0, `application/x-www-form-urlencoded` com `logout_token`. Cadastre esta URL no IdP |

Administrativos — exigem `isAdministrator` (sem ele, `403` sem corpo) e um tenant no contexto:

| Método e caminho | Para quê |
|---|---|
| `GET /api/v1/security/external-identities?userId=` | Vínculos de um usuário |
| `POST /api/v1/security/external-identities` | Vincula: `{"providerId", "subject", "userId"}` |
| `DELETE /api/v1/security/external-identities/{providerId}/{subject}` | Desvincula |
| `GET /api/v1/security/identity-migration/export?providerId=` | Usuários do tenant, para importar no IdP de destino |
| `POST /api/v1/security/identity-migration/plan` | Dry-run: relatório e `planHash` |
| `POST /api/v1/security/identity-migration/execute` | Grava, se o `planHash` ainda for o do relatório |
| `GET /api/v1/security/identity-migration/history` | Execuções e dry-runs do tenant |
| `POST /api/v1/security/scim/tokens` | Só com `scim.enabled`. `{"providerId", "description"?, "validityDays"?}`; devolve o token SCIM **uma única vez** |
| `GET /api/v1/security/scim/tokens` | Tokens SCIM do tenant, sem o valor |
| `DELETE /api/v1/security/scim/tokens/{id}` | Revoga |

## Logout e revogação

Um access token de IdP vale até o `exp` por construção. O módulo tem três formas de cortá-lo antes:

- **Logout nesta aplicação** (`/oidc/logout`): o hash do token vai para `SEGURANCA_TOKEN_EXTERNO_REVOGADO` até o `exp`,
  e passa a ser recusado com `401 TOKEN_REVOKED` em todas as instâncias.
- **Back-channel** (`logout.backchannel.enabled`): o IdP avisa, e tokens daquele `sub`/`sid` emitidos antes do aviso
  são recusados. Com `revoke-local-sessions=true` (padrão), as sessões locais do usuário também são revogadas.
- **Introspecção** (`introspection.enabled`): consulta o IdP depois da assinatura, com cache por `cache-ttl`.

## Migração entre IdPs

Para trocar o login próprio por um IdP (por exemplo, o login do Archbase pelo ArchGuard) sem recadastrar ninguém:

1. `export` — lista os usuários do tenant para criar no IdP de destino.
2. Crie os usuários no IdP e monte as entradas `{subject, email}` ou `{subject, userId}` com o `sub` que o IdP deu.
3. `plan` — dry-run. Cada linha sai como `LINK`, `ALREADY_LINKED` ou `SKIP` com o motivo (`USER_NOT_FOUND`,
   `AMBIGUOUS_EMAIL`, `DUPLICATE_SUBJECT`, `SUBJECT_LINKED_TO_OTHER_USER`, `ADMINISTRATOR`…). Administradores ficam
   de fora, salvo `includeAdministrators: true`. Até 10.000 linhas por plano.
4. `execute` com o `planHash` conferido. Se algo mudou desde o dry-run, volta `409 PLAN_CHANGED` com o plano novo, e
   nada é gravado.
5. Depois de conferir o acesso, `users.local-password: disable-on-link` desliga a senha local de quem migrou.

Dry-run e execução ficam registrados em `SEGURANCA_MIGRACAO_IDENTIDADE`.

## Entrada de usuários por SCIM

A partir da 4.1.0. Com `scim.enabled=true` num provedor, o Archbase é servidor SCIM 2.0 (RFC 7643/7644) em
`/scim/v2`: o IdP cria, altera e desativa usuários, e o administrador continua dando grupos e perfis nas telas do
archbase-react.

Serve para IdP que **envia** SCIM para aplicações: Entra ID (provisionamento de aplicativo empresarial) e Okta (app
SCIM 2.0). Keycloak, Auth0 e ArchGuard não enviam; para eles o caminho continua sendo o vínculo por e-mail ou o
`users.provisioning=jit` no primeiro login.

```properties
archbase.security.oidc.providers.entra.scim.enabled=true
```

1. O administrador do tenant gera um token: `POST /api/v1/security/scim/tokens` com `{"providerId": "entra"}`.
2. No IdP, a URL do locatário é `https://<sua-api>/scim/v2` e o token secreto é o `token` devolvido (no Okta,
   autenticação "HTTP Header").
3. O IdP consulta `GET /Users?filter=userName eq "..."`, cria com `POST /Users`, altera com `PATCH`/`PUT` e desativa
   com `PATCH active=false` ou `DELETE`.

Regras:

- **Tenant do token.** Cada token SCIM é de um provedor e de um tenant; `X-TENANT-ID` diferente é `403
  TENANT_MISMATCH`. O token só vale em `/scim/v2`, e o `/scim/v2` só aceita token SCIM.
- **O que o IdP vê.** Quem ele gerencia e, com `allow-link-existing`, quem não é gerenciado por ninguém e não é
  administrador. Administrador nunca é assumido; usuário de outro provedor ou de outro tenant é `404`.
- **Criação.** Sem senha local, sem grupo, sem perfil e nunca administrador (`isAdministrator` no corpo é ignorado).
  O `UserServiceListener` da aplicação é chamado, como no cadastro pela tela. Já existindo usuário com o e-mail, o
  `POST` o assume (se puder) em vez de duplicar; senão, `409 uniqueness`.
- **Atributos.** `userName`, e-mail, nome (`displayName`, senão `name.formatted`, senão `givenName familyName`),
  `nickName`, `externalId`, `active` e o `employeeNumber` da extensão enterprise. Os demais são aceitos e ignorados.
- **Desativação.** `active=false` e `DELETE` marcam o usuário inativo e revogam as sessões locais; o token do IdP passa
  a ser recusado com `403 USER_DISABLED`. Nada é apagado, e um `POST` depois do `DELETE` reativa.
- **Fora:** `/Groups`, bulk, ordenação, ETag e filtros além de `atributo eq "valor"` (`userName`, `externalId`,
  `emails.value`, `id`).

O sentido inverso (usuário criado no archbase-react ir para o IdP) ainda não existe; o desenho está na
[proposta de provisionamento](https://github.com/edsonmartins/archbase-app-framework/blob/main/archbase-security-oidc/PROPOSTA_PROVISIONAMENTO_DE_USUARIOS.md).

## Tabelas

Criadas por JDBC, fora do mapeamento JPA — projeto com `ddl-auto=validate` não passa a exigi-las. Seguem
`archbase.security.schema.mode`: `apply` cria o que falta, `report` só loga o DDL, `off` não toca.

| Tabela | Conteúdo |
|---|---|
| `SEGURANCA_IDENTIDADE_EXTERNA` | Vínculo `provedor + tenant + sub` → usuário |
| `SEGURANCA_TOKEN_EXTERNO_REVOGADO` | Hash dos tokens do IdP revogados pelo logout, até o `exp` |
| `SEGURANCA_LOGOUT_EXTERNO` | Cortes do back-channel. Só criada se algum provedor ligar o back-channel |
| `SEGURANCA_MIGRACAO_IDENTIDADE` | Histórico da migração de identidades |
| `SEGURANCA_SCIM_TOKEN` | Tokens SCIM (SHA-256, provedor, tenant, validade, revogação, último uso). Só com `scim.enabled` |
| `SEGURANCA_SCIM_USUARIO` | Usuário → provedor que o gerencia, `externalId` e remoção. Só com `scim.enabled` |

## Códigos de erro

| Status | Código | Quando |
|---|---|---|
| 401 | `INVALID_TOKEN` | Assinatura, emissor, `aud`, algoritmo ou claim exigido não conferem |
| 401 | `TOKEN_EXPIRED` | `exp` vencido |
| 401 | `TOKEN_REVOKED` | Revogado pelo logout, pela introspecção ou pelo back-channel |
| 503 | `IDP_UNAVAILABLE` | Introspecção sem resposta com `on-error=deny` |
| 403 | `TENANT_REQUIRED` | A requisição não identifica o tenant |
| 403 | `TENANT_MISMATCH` | `X-TENANT-ID` diferente do tenant do token |
| 403 | `USER_NOT_LINKED` | Sem vínculo, sem cadastro vinculável e sem JIT |
| 403 | `USER_DISABLED` | Usuário inativo ou bloqueado (inclusive o JIT pendente) |
| 400 | `NOT_AN_OIDC_SESSION` | `/oidc/logout` chamado sem token de IdP |
| 400/404/409 | `INVALID_REQUEST`, `UNKNOWN_PROVIDER`, `USER_NOT_FOUND`, `IDENTITY_ALREADY_LINKED`, `USER_ALREADY_LINKED` | API de vínculo |
| 400/409 | `TENANT_REQUIRED`, `UNKNOWN_PROVIDER`, `INVALID_REQUEST`, `TOO_MANY_ENTRIES`, `PLAN_REQUIRED`, `PLAN_CHANGED` | API de migração |
| 400/404 | `TENANT_REQUIRED`, `INVALID_REQUEST`, `UNKNOWN_PROVIDER`, `SCIM_DISABLED`, `TOKEN_NOT_FOUND` | API de tokens SCIM |
| 400/403/404/409 | `invalidValue`, `invalidFilter`, `invalidSyntax`, `noTarget`, `uniqueness` | `/scim/v2`, no formato SCIM (`urn:ietf:params:scim:api:messages:2.0:Error`) |
| 400 | `invalid_request` | Back-channel, no formato da especificação (`error`/`error_description`) |

## Convivência com o Control Plane

O [archbase-controlplane](./controlplane) pode estar ligado no mesmo deploy. Ele tem ordem 100 e assume todo token
cujo cabeçalho declara `alg` EdDSA; o OIDC (200) recebe os demais. Um IdP configurado aqui que assine com EdDSA teria
os tokens tomados pelo Control Plane e recusados por ele. E `archbase.controlplane.legacy-jwt=reject` vale para o
deploy inteiro: o JWT próprio deixa de autenticar mesmo com o OIDC ligado.

## Próximos passos

- [archbase-security](./security) — o que decide o acesso depois da autenticação
- [Endurecimento de segurança](/docs/configuracao/security-hardening)
- [README do módulo](https://github.com/edsonmartins/archbase-app-framework/blob/main/archbase-security-oidc/README.md)
