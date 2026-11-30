---
title: archbase-security
sidebar_position: 4
---

# archbase-security

Autenticação e autorização das aplicações Archbase: login com JWT (access e refresh gravados em banco), MFA,
token de API, reset e troca de senha, trilha de eventos e um **core único de autorização** que decide todo acesso
em cinco portões, a partir de um catálogo de capacidades (recurso + ação) alimentado pelas anotações do código.

| Funcionalidade | Resumo |
|---|---|
| Login | `POST /api/v1/auth/authenticate` (e `/login`, `/login-flexible`, `/login-social`), com o tenant resolvido no servidor |
| Sessão | Access e refresh JWT HS256, ambos persistidos: logout, troca e reset de senha revogam de fato |
| MFA | TOTP opcional por usuário, com códigos de recuperação |
| Token de API | UUID ligado a um usuário, gravado como hash SHA-256 |
| Autorização | `@HasPermission` concede; `@RequireProfile`, `@RequireRole` e `@RequirePersona` só trancam |
| Diagnóstico | Simulação e "efetivo" de um usuário pelo mesmo avaliador de produção (desligado por padrão) |
| Trilha | `LOGIN`, `LOGIN_FALHOU`, `LOGOUT`, `ACESSO_NEGADO`, `SIMULACAO` em `SEGURANCA_EVENTO` (desligada por padrão) |
| IdP externo | SPI `ExternalBearerAuthenticator`, implementada pelos módulos opt-in [archbase-security-oidc](./security-oidc) e [archbase-controlplane](./controlplane) |

Para configurar passo a passo, veja o [Guia de Segurança](/docs/guias/security-setup). As propriedades estão em
[Configuração de Segurança](/docs/configuracao/security-config) e o que ligar em produção, em
[Endurecimento de segurança](/docs/configuracao/security-hardening).

## Instalação

O caminho normal é o starter completo (core + segurança + multitenancy):

```xml
<dependency>
    <groupId>br.com.archbase</groupId>
    <artifactId>archbase-starter</artifactId>
    <version>4.1.1</version>
</dependency>
```

Ou `archbase-starter-security`, que registra sozinho os componentes de segurança, a cadeia padrão
(`DefaultArchbaseSecurityConfiguration`), o `MethodSecurityConfig` das anotações e a rotina do esquema de segurança, e
traz o `archbase-starter-multitenancy`. Usar só o artefato `archbase-security`, sem starter, exige que a aplicação faça
esse registro por conta própria.

O módulo é ligado por padrão (`archbase.security.enabled=true`). Desde a 3.5.0, `archbase.security.enabled=false`
desliga de fato: nada do módulo é registrado e, com o Spring Security no classpath, vale a cadeia padrão do Spring
Boot (autenticação exigida em todas as rotas).

---

## O modelo de autorização: cinco portões

![Os cinco portões do core de autorização](/img/security-five-gates.svg)

As anotações **não decidem — declaram**. Cada uma monta um `AccessRequirement` e delega a um único
`ArchbaseAccessEvaluator` (`br.com.archbase.security.access`). A decisão (`AccessDecision`) carrega o portão em que
parou, um código de motivo (`NO_GRANT`, `LEVEL_TOO_LOW`, `EXPLICIT_DENY`…) e quem concedeu.

| Portão | Pergunta | Efeito |
|---|---|---|
| 1 · `IDENTITY` | O principal é um `UserEntity` do Archbase? | só nega |
| 2 · `SCOPE` | Alguma concessão alcança a empresa/projeto da requisição? | só nega |
| 3 · `RESTRICTION` | As trancas `@RequireProfile` / `@RequireRole` / `@RequirePersona` passam? | só nega |
| 4 · `LEVEL` | O nível do usuário alcança o `minimumLevel` da capacidade? (só com `access-level.enabled`) | só nega |
| 5 · `GRANT` | Há concessão no catálogo (perfil ∪ grupos ∪ direto) e nenhuma `DENY`? | **concede** |

Consequências que orientam tudo:

- Uma tranca fechada **não é contornável** por concessão nenhuma; passar por todas as trancas **não abre nada
  sozinho** — sem concessão no catálogo, nega com `NO_GRANT`.
- **Exceção:** método só com tranca e sem `@HasPermission` não tem capacidade a consultar; passar na tranca é a
  decisão inteira (`GRANTED_RESTRICTIONS_ONLY`). Isso não aparece no catálogo nem pode ser revogado pelo admin.
- O **administrador** (`isAdministrator`) passa pelas trancas primeiro; depois, encerra a decisão sem SCOPE nem LEVEL.
  Só uma permissão `DENY` que o alcance o barra.
- `UserEntity.getAuthorities()` devolve lista **vazia**: `hasRole(...)`, `hasAuthority(...)` e
  `@PreAuthorize("hasRole('ADMIN')")` **negam sempre**, em silêncio.
- Só `prePostEnabled` está ligado no `MethodSecurityConfig`: `@PermitAll`, `@RolesAllowed` e `@Secured` são
  **ignorados** — o endpoint fica protegido apenas pela cadeia de filtros. Endpoint público vai na
  `archbase.security.whitelist`.

A negação de uma anotação chega ao cliente como **403 `ACCESS_DENIED`** (pelo `archbase-error-handling`; até a
3.5.0, com o Spring Security 7, respondia 500).

---

## As anotações

| Anotação | Pacote | Alvo | Declara | Concede? |
|---|---|---|---|---|
| `@HasPermission` | `br.com.archbase.security.annotation` | **só método** | uma capacidade (recurso + ação) | **sim** — é a única |
| `@ArchbaseResource` | `br.com.archbase.security.annotation` | classe | o recurso herdado pelos métodos | — |
| `@RequireProfile` | `br.com.archbase.security.annotations` | método ou classe | tranca por perfil | não |
| `@RequireRole` | `br.com.archbase.security.annotations` | método ou classe | tranca por papel do domínio | não |
| `@RequirePersona` | `br.com.archbase.security.annotations` | método ou classe | tranca por persona | não |

Repare nos pacotes: `annotation` (singular) para `@HasPermission` e `@ArchbaseResource`, `annotations` (plural) para as
trancas.

### `@HasPermission`

```java
import br.com.archbase.security.access.AccessLevel;
import br.com.archbase.security.annotation.ArchbaseResource;
import br.com.archbase.security.annotation.HasPermission;

@RestController
@RequestMapping("/api/v1/veiculos")
@ArchbaseResource(value = "tms.veiculo", description = "Veículo")
public class VeiculoController {

    @GetMapping
    @HasPermission(action = "view", description = "Listar veículos")
    public Page<VeiculoDto> listar(Pageable pageable) { ... }

    @PostMapping
    @HasPermission(action = "create", description = "Cadastrar veículo",
                   minimumLevel = AccessLevel.OPERATOR)
    public VeiculoDto criar(@RequestBody VeiculoDto dto) { ... }

    @DeleteMapping("/{id}")
    @HasPermission(action = "delete", description = "Excluir veículo",
                   minimumLevel = AccessLevel.SUPERVISOR)
    public void excluir(@PathVariable String id) { ... }
}
```

| Atributo | Obrigatório | O que faz |
|---|---|---|
| `action` | sim | Nome da ação no catálogo |
| `description` | **sim, sem padrão** | Vira a descrição da ação — é o que o administrador lê ao conceder. Exemplo sem ela não compila |
| `resource` | não | Vazio herda o `value` do `@ArchbaseResource` da classe |
| `label`, `category` | não | Rótulo curto e agrupamento da capacidade no catálogo |
| `minimumLevel` | não (`NONE`) | Piso da capacidade. **Semente**: gravado no primeiro registro da ação e nunca sobrescrito; depois, quem ajusta é o admin |
| `requires` | não | Dependências **informativas** entre capacidades; não participam da decisão |
| `tenantId`, `companyId`, `projectId` | não | Estreitamento de escopo |

`@HasPermission` é `@Target(METHOD)` de propósito: na classe, todo método herdaria a mesma ação, e um `DELETE` passaria
a exigir só `view`. Para não repetir o recurso, use `@ArchbaseResource`.

### `@RequireProfile`, `@RequireRole`, `@RequirePersona`

```java
import br.com.archbase.security.annotation.HasPermission;
import br.com.archbase.security.annotations.RequireProfile;
import br.com.archbase.security.annotations.RequireRole;

@RestController
@RequestMapping("/api/v1/competencias")
@RequireProfile("SUPERVISOR")                 // vale para todos os métodos da classe
public class CompetenciaController {

    @PostMapping("/{id}/fechar")
    @HasPermission(resource = "rh.competencia", action = "fechar", description = "Fechar competência")
    public void fechar(@PathVariable String id) { ... }

    @PostMapping("/{id}/exportar")
    @RequireProfile(value = "AUDITORIA", allowSystemAdmin = false)   // no método, vence a da classe
    public void exportar(@PathVariable String id) { ... }

    @PostMapping("/{id}/reabrir")
    @RequireRole("GESTOR_RH")                 // exige um ArchbaseRoleResolver registrado
    @HasPermission(resource = "rh.competencia", action = "reabrir", description = "Reabrir competência")
    public void reabrir(@PathVariable String id) { ... }
}
```

| Atributo | `@RequireProfile` | `@RequireRole` | `@RequirePersona` |
|---|---|---|---|
| `value` | perfis aceitos | papéis aceitos | personas aceitas |
| `requireAll` (`false`) | exige todos — o usuário tem **um** perfil, então com dois é insatisfazível | exige todos | exige todos |
| `allowSystemAdmin` (`true`) | isenta o administrador **desta** tranca | idem (avaliado antes de `requirePlatformAdmin`) | idem |
| `requireActiveUser` (`true`) | exige conta ativa | — | exige conta ativa |
| outros | `resource`, `action` (somam uma capacidade), `message` | `requirePlatformAdmin`, `ownerOnly`, `context`, `message` | `ownerOnly`, `context`, `contextData`, `resource`, `action`, `message` |

- Na **classe**, as três valem para todos os métodos; no método, a anotação vence a da classe. (Antes da 3.0.11, na
  classe elas liberavam tudo em silêncio.)
- **`@RequireRole` depende de um bean `ArchbaseRoleResolver`** (`br.com.archbase.security.spi`): os papéis são do
  domínio da aplicação, não do Archbase. Sem o bean, decide `archbase.security.require-role.no-resolver-policy`, cujo
  padrão `permit` **libera qualquer usuário ativo**, ignorando os valores da anotação. Registre o resolver e mude para
  `deny`.
- `ownerOnly` com mais de um `ArchbaseRoleResolver` sempre nega.
- `@RequirePersona` usa uma tabela fixa embutida (`PLATFORM_ADMIN`, `STORE_ADMIN`, `CUSTOMER`, `DRIVER`; fora dela,
  compara com o nome do perfil). `context` e `contextData` **não são lidos**. Evite em código novo.

```java
import br.com.archbase.security.persistence.UserEntity;
import br.com.archbase.security.spi.ArchbaseRoleResolver;

@Component
public class PapeisDoRh implements ArchbaseRoleResolver {

    private final ColaboradorRepository colaboradores;

    public PapeisDoRh(ColaboradorRepository colaboradores) {
        this.colaboradores = colaboradores;
    }

    @Override
    public Set<String> resolveRoles(UserEntity user) {
        return colaboradores.papeisDe(user.getId());
    }
}
```

Anotações somam — todas precisam permitir; não existe OR entre elas.

---

## O catálogo: recursos, ações e concessões

Na subida, `ArchbaseActionSynchronizationService` varre `archbase.security.scan-packages` e cria no banco os recursos
(`SEGURANCA_RECURSO`, tipo `API`) e ações (`SEGURANCA_ACAO`) declarados por `@HasPermission`. O frontend registra os
seus (tipo `VIEW`) por `POST /api/v1/resource/register`. O administrador concede uma ação a usuário, grupo ou perfil
por `POST /api/v1/resource/permissions` (`{ actionId, securityId, type }`, `type` = `USER` | `GROUP` | `PROFILE`).

:::warning Armadilhas do catálogo
- **Sem `archbase.security.scan-packages`, nada é sincronizado** (só um WARN) e toda `@HasPermission` nega com
  `NO_GRANT`. `NO_GRANT` num sistema recém-anotado quase sempre é catálogo vazio.
- A varredura **desativa** ações e recursos `API` sem anotação correspondente. Num sistema que ainda não anotou nada,
  ela desativa o catálogo `API` inteiro. Suba primeiro com `archbase.security.sync.mode=report` (só registra em log o
  que faria) e confira.
- A varredura roda em `@PostConstruct`, **só no tenant padrão**. Em aplicação multi-tenant, os demais tenants ficam
  sem catálogo `API`: popule por migration ou por `/api/v1/resource/register`.
- Ação **desativada continua concedendo** no `@HasPermission`, enquanto a tela já a esconde. Alinhe com
  `archbase.security.permission.require-active=true` — depois de ler o relatório de diagnóstico.
- Renomear `action` cria uma ação nova, sem concessão: na prática, revoga.
:::

**Negação explícita.** Uma permissão com `SEGURANCA_PERMISSAO.EFFECT = 'DENY'` vence qualquer concessão, dentro do
escopo em que foi declarada, e alcança também o administrador. `EFFECT` nulo é `GRANT`.

**Nível de acesso.** `AccessLevel` tem a escala `READER < OPERATOR < SUPERVISOR < TENANT_ADMIN` (`NONE` = sem piso). O
nível de uma pessoa vem, nesta ordem, de `isAdministrator` (topo), de um bean `ArchbaseAccessLevelResolver`, do
`ACCESS_LEVEL` do perfil, ou de `archbase.security.access-level.default` (`READER`). O portão só roda com
`archbase.security.access-level.enabled=true`. Alcançar o nível não concede nada.

---

## Autenticação

![Login, sessão e logout](/img/authentication-flow.svg)

### Endpoints

Todos em `/api/v1/auth`, anônimos na configuração padrão.

| Método e rota | Corpo | Observação |
|---|---|---|
| `POST /authenticate` | `email`, `password`, `tenantId` (opcional) | Login básico |
| `POST /login` | `email`, `password`, `context`, `contextData`, `tenantId` | Chama o `AuthenticationBusinessDelegate` e os enrichers quando `context` vem; `contextData` não é lido |
| `POST /login-flexible` | `identifier`, `password`, `context`, `tenantId` | `identifier` precisa ser e-mail; telefone é recusado |
| `POST /login-social` | `provider`, `token`, `context` | Exige um bean `ArchbaseSocialTokenValidator`; sem ele, `501 SOCIAL_LOGIN_NOT_CONFIGURED` |
| `POST /mfa/verify` | `challengeToken`, `code` | Segundo passo do MFA |
| `POST /refresh-token` | `token` | Rotaciona o par |
| `POST /logout` | — (Bearer no header) | Revoga **todos** os tokens do usuário |
| `POST /register` | `name`, `email`, `password`, `avatar`, `additionalData` | Auto-cadastro anônimo; desligue com `public-paths.registration=false` |
| `GET /tenants?email=` | — | Descoberta de tenants; devolve só `tenantId` |
| `POST /sendResetPasswordEmail/{email}`, `POST /resetPassword` | — | Reset de senha por código de 8 dígitos, válido por 1 hora |

Resposta do login:

```json
{
  "access_token": "eyJ...",
  "refresh_token": "eyJ...",
  "expires_in": 1767225600000,
  "id_token": "6f1c...",
  "token_type": "BEARER",
  "user": { "...": "..." },
  "tenant": { "tenantId": "a9f8...", "nome": null, "descricao": null }
}
```

`expires_in` é o **instante** de expiração (epoch em ms), não uma duração; `id_token` é o id da linha do token em
banco, não um ID token OIDC. Com MFA, vêm só `mfa_required` e `challenge_token`.

### Tenant no login

Um e-mail em N tenants são N linhas de usuário, cada uma com a sua senha. O login resolve o tenant assim: `tenantId`
do corpo tem precedência; sem ele, o tenant da única linha com aquele e-mail; e-mail em vários tenants responde
`400 TENANT_SELECTION_REQUIRED`. **`X-TENANT-ID` não entra nessa busca** — mande `tenantId` no corpo. A sessão do
Hibernate do login é aberta já no tenant resolvido (antes da 4.0.0, quem não era do tenant padrão recebia 401 sem
`X-TENANT-ID`). Para rotular os tenants na descoberta e na resposta, registre um `ArchbaseTenantInfoResolver`.

### Erros do login

| Situação | Resposta |
|---|---|
| E-mail inexistente ou senha errada | `401 Login ou senha inválido` — mesmo corpo e mesmo tempo |
| Credencial expirada | `403` com `error: CREDENTIALS_EXPIRED` e `requirePasswordChange: true` |
| Excesso de tentativas | `429` com `Retry-After` e `error: TOO_MANY_ATTEMPTS` |
| E-mail em vários tenants, sem `tenantId` | `400 TENANT_SELECTION_REQUIRED` |

### Sessões, logout e senha

- O filtro aceita **só access token**: assinatura válida, `token_use=access` e linha viva em
  `SEGURANCA_TOKEN_ACESSO`. Token revogado responde `401` com `SESSAO_ENCERRADA`.
- Sessão única ou múltiplas é escolha **por usuário** (coluna `BO_PERMITE_MULTIPLICOS_LOGINS`); não há propriedade
  global.
- `POST /api/v1/auth/logout` é registrado na própria cadeia (`LogoutFilter` + `ArchbaseLogoutService`) e revoga access e
  refresh de todas as sessões do usuário. Um controller da aplicação no mesmo caminho deixa de ser chamado: mude
  `archbase.security.logout.url` ou desligue com `archbase.security.logout.enabled=false`.
- **Troca autenticada de senha**: `PATCH /api/v1/user` com `currentPassword`, `newPassword` e `confirmationPassword`.
  Senha atual errada, confirmação diferente, senha fora da política ou conta de IdP externo respondem **400** com a
  mensagem (`ArchbasePasswordChangeRejectedException`; antes da 4.0.0, 500). Não desloga, salvo com
  `archbase.security.password-change.revoke-sessions=true`.
- O envio de e-mail (reset, ativação de token de API) é da aplicação: implemente `ArchbaseEmailService`. O bean padrão
  lança `UnsupportedOperationException`.

### MFA

Por usuário. `POST /api/v1/mfa/setup` gera o segredo e a URI do QR Code, `/enable` confirma o primeiro código e devolve
10 códigos de recuperação, `/disable` desliga, `GET /status` consulta. O segredo é gravado cifrado com
`archbase.security.crypto.key` (Base64 de 16/24/32 bytes) — **sem a chave, ativar MFA falha**.

### Token de API

UUID ligado a um usuário; a requisição roda com as permissões dele.

```http
Authorization: Bearer 3f2b8c1e-0d4a-4c55-9b7e-2a1f6c9d8e70
```

Também é aceito cru no header e em `?token=` (com `jwt.accept-token-query-param=true`). Rotas:
`POST /api/v1/apiToken/create` (devolve o valor **uma única vez**), `GET /api/v1/apiToken/activate` (anônima) e
`POST /api/v1/apiToken/{id}/revoke` (`204`, ou `404` se não há token com esse id no tenant; desde a 4.1.1). Só o hash
SHA-256 é gravado, e a listagem devolve `token` nulo: revogue pelo id. O antigo `POST /api/v1/apiToken/revoke?token=`
continua, mas responde 200 mesmo quando não acha o token. Os endpoints de criação, revogação e listagem são
administrativos: quem pode chamá-los depende de `archbase.security.admin-endpoints.policy`.

### Ganchos de negócio

- `AuthenticationBusinessDelegate` (`br.com.archbase.security.auth`): `onUserRegistered`,
  `enrichAuthenticationResponse`, `supportsContext`, `getSupportedContexts` e os `default` `preAuthenticate`,
  `postAuthenticate`, `onSocialLogin`. Sem implementação, vale o `DefaultAuthenticationBusinessDelegate` (contexto
  `DEFAULT`). Os nomes de contexto são da aplicação. Declare a sua implementação com `@Primary`.
- `AuthenticationResponseEnricher`: pode haver vários, ordenados por `getOrder()`.

`/authenticate` não chama nenhum gancho; `/login` chama o delegate e os enrichers quando `context` vem;
`/login-flexible` chama o delegate, mas não os enrichers; `/login-social` só `enrichAuthenticationResponse`.

---

## A cadeia de segurança

![Caminho de uma requisição](/img/security-filter-chain.svg)

O `ArchbaseJwtAuthenticationFilter` oferece primeiro o Bearer JWT aos beans `ExternalBearerAuthenticator`
(`br.com.archbase.security.auth.external`), por `@Order`: `ORDER_CONTROL_PLANE = 100`, `ORDER_OIDC = 200`. O primeiro
cujo `supports()` aceita o token assume a requisição inteira — o fluxo próprio (tenant padrão, JWT HS256, token de
API) não roda. Token de API (UUID) nunca é oferecido a eles. Sem nenhum bean desse tipo, nada muda.

**`X-TENANT-ID` divergente do tenant do token:**

| Credencial | Resultado |
|---|---|
| JWT próprio ou token de API | **401** — a credencial é procurada no tenant do cabeçalho, onde não está |
| Token externo (Control Plane, OIDC) | **403 `TENANT_MISMATCH`** |

**`X-COMPANY-ID`** só é conferido contra o usuário com `archbase.security.company.validation=warn|enforce` **e** um bean
`ArchbaseCompanyAccessResolver` (`br.com.archbase.security.spi`) — o vínculo usuário–empresa é da aplicação. Com
`enforce`, empresa alheia dá `403 COMPANY_NOT_ALLOWED` e, em requisição anônima, a empresa é descartada. Sem resolver,
`enforce` não sobe. O padrão `off` aceita qualquer empresa do mesmo tenant.

### Usuário autenticado no código

```java
import br.com.archbase.security.auth.ArchbaseCurrentUser;
import br.com.archbase.security.persistence.UserEntity;
import org.springframework.security.core.context.SecurityContextHolder;

UserEntity usuario = ArchbaseCurrentUser
        .of(SecurityContextHolder.getContext().getAuthentication())
        .orElseThrow();
```

`ArchbaseCurrentUser.of` funciona para login local, token de API e autenticação externa com usuário local vinculado;
devolve vazio quando não há `UserEntity` (por exemplo, sessão do Control Plane sem vínculo). O tenant corrente está em
`ArchbaseTenantContext.getTenantId()` (`br.com.archbase.ddd.context`).

### Configuração própria

Para substituir a cadeia, estenda `BaseArchbaseSecurityConfiguration` e implemente `CustomSecurityConfiguration`
(interface marcadora); a `DefaultArchbaseSecurityConfiguration` sai de cena. Com isso, **`archbase.security.whitelist`,
`cors.*` e `public-paths.*` deixam de ser lidas** — a sua classe devolve a lista inteira em `getWhiteListUrls()`. O
passo a passo está no [Guia de Segurança](/docs/guias/security-setup#8-configuração-própria-da-cadeia).

---

## Diagnóstico e trilha

Com `archbase.security.diagnostics.enabled=true`, `/api/v1/security/diagnostics/*` responde, **só para
`isAdministrator`** (verificado no controlador):

| Rota | Para quê |
|---|---|
| `POST simulate` | "Esta pessoa conseguiria fazer isto?" — o portão em que pararia e por quê, sem executar |
| `GET users/{id}/effective`, `GET effective?email=` | O que a pessoa pode, com a origem de cada concessão; `inert` conta o que se perde com `require-active=true` |
| `GET overview`, `GET overview/{metric}` | Contadores do tenant e estado das proteções |
| `GET tree/{branch}`, `GET groups/{id}`, `GET profiles/{id}`, `GET actions/{id}/reach` | Navegação pela estrutura de acesso |

Com `archbase.security.audit.enabled=true`, `ArchbaseSecurityEventLogger` grava `LOGIN`, `LOGIN_FALHOU`, `LOGOUT`,
`ACESSO_NEGADO` e `SIMULACAO` em `SEGURANCA_EVENTO`, e o Envers grava as alterações das entidades `@Audited` nas tabelas
`_AUD` + `SEGURANCA_REVISAO` (crie-as antes de ligar: `deployment/sql/auditoria-seguranca-*.sql` no repositório do
framework). A leitura é `GET /api/v1/security/audit/events`, só para administrador. **Ligue também
`archbase.security.audit.tenant-scoped=true`**: sem ela, o administrador de um tenant lê os eventos de todos.

---

## Esquema de banco

Na subida, `ArchbaseSecuritySchemaInitializer` compara o mapeamento das 16 entidades do módulo com o banco e cria o
que falta, no dialeto em uso — só comandos aditivos (`archbase.security.schema.mode=apply|report|off`). Ele roda
**depois** do `EntityManagerFactory`: com `spring.jpa.hibernate.ddl-auto=validate`, o que falta derruba a subida antes,
e o DDL precisa ser aplicado à mão. `SEGURANCA_EVENTO`, `SEGURANCA_REVISAO` e `SEGURANCA_ACAO_DEPENDENCIA` são exigidas
pelo `validate` mesmo com a trilha desligada. Quem usa Flyway com PostgreSQL tem o `R__archbase_security_schema.sql`,
aplicado pelo `archbase-starter-flyway`. Detalhes em [Guia de migração para a 4.0](/docs/getting-started/migracao-4.0#1-banco).

---

## O que existe mas não é aplicado

| Item | Situação |
|---|---|
| Horário de acesso (`AccessScheduleEntity`, `AccessIntervalEntity`) | As entidades existem; **o login não confere**. Quem precisa da restrição valida por conta própria |
| `@PermitAll`, `@RolesAllowed`, `@Secured` | Ignorados (só `prePostEnabled`) |
| `hasRole` / `hasAuthority` | Negam sempre: `getAuthorities()` é vazio |
| `context` / `contextData` do `@RequirePersona`, `contextData` do `/login` | Não são lidos |
| Cache de permissões | Não existe; `archbase.security.permission.cache.*` e `archbase.security.method.enabled` não existem |
| `@RequireRole` sem `ArchbaseRoleResolver` | Com o padrão `no-resolver-policy=permit`, libera qualquer usuário ativo |

---

## Testes

`@WithMockArchbaseUser` (`archbase-test-utils`) coloca no contexto um `ArchbaseTestPrincipal`, **não** um `UserEntity`:
serve para código que só precisa de "alguém autenticado", mas `@HasPermission` nega (`PRINCIPAL_NOT_SUPPORTED`) e
`ArchbaseCurrentUser` não o reconhece. Para testar a autorização de verdade, autentique um `UserEntity` gravado no
banco (login em `/api/v1/auth/authenticate` e Bearer nas chamadas) ou use os diagnósticos (`simulate`).

## Próximos passos

- [Guia de Segurança](/docs/guias/security-setup) — implementação passo a passo
- [Configuração de Segurança](/docs/configuracao/security-config) — todas as propriedades
- [Endurecimento de segurança](/docs/configuracao/security-hardening) — o que ligar em produção
- [archbase-security-oidc](./security-oidc) — login por IdP externo
- [archbase-controlplane](./controlplane) — integração com o Control Plane
