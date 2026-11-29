---
title: Endurecimento de segurança
sidebar_position: 2
---

# Endurecimento de segurança — o que ligar em produção

As auditorias de segurança do framework corrigiram escalações de privilégio, bypasses de autenticação e vazamentos de
credencial. As correções que mudariam o resultado de requisições que hoje passam ficaram **atrás de propriedades com
padrão compatível**: atualizar a dependência não quebra a aplicação — e também **não realiza o ganho de segurança**.
Esta página é a lista do que ligar, em que ordem e o que cada chave exige.

A versão completa, com o histórico de cada correção, está em
[deployment/security-hardening.md](https://github.com/edsonmartins/archbase-app-framework/blob/main/deployment/security-hardening.md).

:::tip Como saber o que está inerte
A cada subida, o validador de segurança registra em WARN as proteções que estão desligadas (por exemplo
`admin-endpoints.policy=permit`) e a linha `Superfície anônima da API` lista tudo o que ficou acessível sem
autenticação. Compare com a tabela abaixo.
:::

## Referência rápida

⚠ = exige preparo antes de virar.

| Chave | Padrão | Produção | Observação |
|---|---|---|---|
| `archbase.security.admin-endpoints.policy` | `permit` | `admin-only` | ⚠ incompatível com o auto-registro de telas do archbase-react (`POST /api/v1/resource/register` é administrativo) |
| `archbase.security.public-paths.actuator` | `true` | `false` | Exponha só `/actuator/health` via `whitelist` |
| `archbase.security.public-paths.registration` | `true` | `false` | Auto-cadastro anônimo |
| `archbase.security.public-paths.swagger` | `true` | `false` | Swagger/OpenAPI público |
| `archbase.security.public-paths.static-files` | `true` | conforme o caso | Libera `/api/files/**`: arquivos de usuário servidos ali ficam públicos |
| `archbase.security.public-paths.legacy-app-routes` | `true` | `false` | Deprecado; mova as rotas para `whitelist` |
| `archbase.security.require-role.no-resolver-policy` | `permit` | `deny` | ⚠ exige bean `ArchbaseRoleResolver` |
| `archbase.security.prevent-user-enumeration` | `false` | `true` | ⚠ o frontend precisa da mensagem neutra |
| `archbase.security.jwt.accept-token-query-param` | `true` | `false` | ⚠ downloads e SSE costumam usar `?token=` |
| `archbase.security.jwt.strict-token-use` | `false` | `true` | ⚠ só depois de `refresh-expiration` desde o deploy |
| `archbase.security.api-token.purge-plaintext` | `false` | `true` | ⚠ **irreversível**; num segundo deploy |
| `archbase.security.password-change.revoke-sessions` | `false` | `true` | Troca de senha desloga as outras sessões |
| `archbase.security.password.*` | tudo desligado | política da empresa | `min-length`, `require-*`, `block-common`, `expiration-days` |
| `archbase.security.client-ip.trust-forwarded-for` | `false` | `true` **só** atrás de proxy que sobrescreve o cabeçalho | Sem proxy, o cliente forja a origem |
| `archbase.app.tenant.fail-on-missing` | `false` | `true` | ⚠ todo acesso legítimo precisa carregar tenant |
| `archbase.app.tenant.accept-query-param` | `true` | `false` | Tenant/empresa por query string |
| `archbase.security.company.validation` | `off` | `enforce` | ⚠ exige bean `ArchbaseCompanyAccessResolver`; ligue `warn` antes |
| `archbase.security.audit.enabled` | `false` | `true` | ⚠ crie as tabelas `_AUD` antes |
| `archbase.security.audit.tenant-scoped` | `false` | `true` | Sem ele, admin de um tenant lê eventos de todos |
| `archbase.security.token.cleanup.enabled` | `false` | `true` | Exige `@EnableScheduling` |
| `archbase.security.permission.require-active` | `false` | `true` | ⚠ leia o relatório de concessões inertes antes |
| `archbase.security.access-level.enabled` | `false` | conforme o caso | ⚠ preencha `ACCESS_LEVEL` nos perfis antes |
| `archbase.security.diagnostics.enabled` | `false` | `false` | Ligue só durante investigação |
| `archbase.security.hardening.validation` | `fail` | `fail` | Não sobe se uma proteção ligada não puder funcionar |
| `archbase.security.crypto.key` | vazio | segredo | Chave AES do segredo MFA; vazia, ativar MFA falha |
| `archbase.security.jwt.secret-key` | **obrigatória** | segredo | Base64 de ≥ 32 bytes |
| `archbase.security.cors.*` | **obrigatórias** | origens explícitas | Nunca `*` com `allow-credentials=true` |
| `archbase.analytics.secret-validation` | `warn` | `fail` | Só com `archbase-analytics` |
| `archbase.error.handling.hide-server-error-messages` | `false` | `true` | Sem ele, a mensagem de um 500 (SQL, classes) vai ao cliente |
| `archbase.rsql.strict-path-access-control` | `false` | `true` se usa lista branca do RSQL | ⚠ filtrar por `associacao.campo` passa a exigir `associacao` na lista |

Ficam como estão (padrão já é o seguro): `api-token.hash-enabled=true`, `api-token.hash-migration-enabled=true`,
`admin-guard.enabled=true`, `rate-limit.enabled=true` (10 falhas / 15 min).

## Passo 1 — ligar assim que possível

Sem dependência de prazo nem de mudança no frontend:

```properties
# Endpoints administrativos de segurança só para administrador.
# 'permission' é a alternativa: exige Resource + Action MANAGE cadastrados para os 7 recursos administrativos.
archbase.security.admin-endpoints.policy=admin-only

# /actuator/** deixa de ser público; exponha só o health check
archbase.security.public-paths.actuator=false
archbase.security.whitelist=/actuator/health

archbase.security.public-paths.registration=false
archbase.security.public-paths.swagger=false
archbase.security.public-paths.legacy-app-routes=false

archbase.security.audit.tenant-scoped=true
archbase.error.handling.hide-server-error-messages=true
```

:::warning `admin-only` e o archbase-react
O auto-registro de recursos por tela do archbase-react chama um endpoint administrativo. Com `admin-only`, usuários
comuns deixam de registrar as telas. Avalie `permission` ou mantenha `permit` até resolver o registro.
:::

## Passo 2 — exige ação prévia

```properties
# Só depois de registrar um bean ArchbaseRoleResolver. Sem ele, @RequireRole não valida nada
# (permit libera qualquer usuário ativo) e esta chave apenas nega tudo.
archbase.security.require-role.no-resolver-policy=deny

# Só depois de o frontend exibir "se o e-mail estiver cadastrado, você receberá as instruções"
archbase.security.prevent-user-enumeration=true

# Só depois de confirmar que nenhum cliente manda credencial em ?token=
archbase.security.jwt.accept-token-query-param=false

# Política de força: não invalida senhas gravadas, passa a recusar trocas fracas
archbase.security.password.min-length=12
archbase.security.password.require-digit=true
archbase.security.password.require-uppercase=true
archbase.security.password.require-lowercase=true
archbase.security.password.require-special=true

# Só onde todo acesso legítimo carrega tenant
archbase.app.tenant.fail-on-missing=true
archbase.app.tenant.accept-query-param=false
```

### Empresa no cabeçalho (`X-COMPANY-ID`)

Por padrão, o `X-COMPANY-ID` vai para o contexto **sem conferir se o usuário pertence à empresa**. Ele alimenta o
`companyFilter` do Hibernate e o escopo de empresa do `@HasPermission`: um usuário com permissão sem escopo de empresa
que troque o cabeçalho lê dados de outra empresa do mesmo tenant. A conferência existe desde a 3.5.0, e o vínculo
usuário–empresa é da aplicação:

```java
import br.com.archbase.security.persistence.UserEntity;
import br.com.archbase.security.spi.ArchbaseCompanyAccessResolver;

@Component
public class EmpresasDoUsuario implements ArchbaseCompanyAccessResolver {

    private final VinculoEmpresaRepository vinculos;

    public EmpresasDoUsuario(VinculoEmpresaRepository vinculos) {
        this.vinculos = vinculos;
    }

    @Override
    public boolean canAccess(UserEntity user, String companyId) {
        return vinculos.existsByUsuarioIdAndEmpresaId(user.getId(), companyId);
    }
}
```

```properties
archbase.security.company.validation=warn   # depois de conferir o log: enforce
```

| Modo | Empresa permitida | Empresa alheia | Anônimo (rota pública) |
|---|---|---|---|
| `off` | segue | segue | segue com a empresa |
| `warn` | segue | segue, com WARN | segue, com WARN |
| `enforce` | segue | **403 `COMPANY_NOT_ALLOWED`** | empresa descartada do contexto |

Vale para JWT próprio, token de API e token de IdP externo. Com `enforce`, principal que não é usuário local e
resolver que lança exceção contam como recusa — e sem resolver a aplicação não sobe.

### Trilha de auditoria

1. Crie as tabelas: `deployment/sql/auditoria-seguranca-{postgresql,mysql}.sql` (trilha, revisões e `_AUD`).
2. Ligue `archbase.security.audit.enabled=true` **e** `archbase.security.audit.tenant-scoped=true`.

Invertido, a primeira escrita auditada falha. A trilha grava `LOGIN`, `LOGIN_FALHOU`, `LOGOUT`, `ACESSO_NEGADO` e
`SIMULACAO`.

## Passo 3 — depende de prazo; um é irreversível

```properties
# Recusa JWT emitido antes da 3.0.11 (sem token_use). Ligue só depois de passado o maior
# refresh-expiration desde o deploy; antes disso, derruba sessões em curso.
archbase.security.jwt.strict-token-use=true
```

```properties
# IRREVERSÍVEL: apaga o valor em claro dos tokens de API existentes. Num SEGUNDO deploy, depois de
# confirmar no log que o hash foi calculado. Voltar a uma versão anterior deixaria toda integração
# por token de API sem meio de autenticar.
archbase.security.api-token.purge-plaintext=true
```

## Core de autorização

Os padrões reproduzem o comportamento anterior ao core; ligar é decisão explícita.

| Chave | Antes de ligar |
|---|---|
| `archbase.security.sync.mode=report` | Use **antes** do primeiro `@HasPermission` num sistema existente: a sincronização desativa ações sem anotação e, sem nenhuma anotada, desativaria o catálogo `API` inteiro |
| `archbase.security.diagnostics.enabled=true` | Expõe simulação e efetivo (exige administrador). Mantenha ligado só durante a investigação |
| `archbase.security.permission.require-active=true` | **Tira acesso.** O campo `inert` de `GET /api/v1/security/diagnostics/users/{id}/effective` é exatamente o que cada pessoa perde |
| `archbase.security.access-level.enabled=true` | Preencha `ACCESS_LEVEL` nos perfis antes. Com todos nulos, todo mundo cai em `access-level.default` e capacidades com mínimo acima disso negam em massa |

## Validação automática na subida

Com `archbase.security.hardening.validation=fail` (padrão), a aplicação **não sobe** quando uma proteção ligada não
pode funcionar, e diz o que fazer:

| Chave ligada | Pré-requisito verificado |
|---|---|
| `api-token.purge-plaintext=true` | Nenhum token de API sem hash, e `hash-enabled=true` |
| `require-role.no-resolver-policy=deny` | Ao menos um bean `ArchbaseRoleResolver` |
| `admin-endpoints.policy=permission` | `Resource` + `Action` MANAGE cadastrados para os 7 recursos |
| `jwt.strict-token-use=true` | Nenhuma sessão ativa emitida antes da atualização |
| `logout.enabled=true` | Nenhum endpoint da aplicação mapeado na URL do logout |
| `access-level.enabled=true` | `access-level.default` é um nível válido |
| `company.validation=enforce` | Um bean `ArchbaseCompanyAccessResolver` |

`warn` ou `off` servem para diagnosticar, nunca como estado permanente.

## Já ativo ao atualizar

Valem sem configuração, porque não quebram uso legítimo: token de desafio do MFA recusado no refresh; refresh
revogável e rotacionado; `@RequireProfile`/`@RequireRole`/`@RequirePersona` na **classe** passam a valer; não-admin não
cria nem promove administrador; rate limiting em login, MFA e reset; token de API novo gravado só como hash;
credenciais mascaradas nos logs; tenant não vaza entre requisições quando um endpoint lança exceção; e-mail
inexistente paga o mesmo bcrypt de senha errada; `GET /api/v1/auth/tenants` devolve só `tenantId`.

Se a aplicação registra o próprio `UserDetailsService`, lance `UsernameNotFoundException` para herdar a proteção de
tempo do login.

## Módulos opt-in

- [archbase-security-oidc](/docs/modulos/security-oidc): configuração errada (algoritmo simétrico, `aud` ausente,
  emissor `http://`, fonte de tenant ambígua) **não sobe**.
- [archbase-controlplane](/docs/modulos/controlplane): exige `archbase.app.tenant.fail-on-missing=true`.
- `archbase-analytics`: use `archbase.analytics.secret-validation=fail` — com o segredo vazio, o token de escopo é
  forjável. Em aplicação multi-tenant, sobrescreva `SavedQueryStorePort.findVisibleTo` para estreitar ao tenant.

## Próximos passos

- [Configuração de Segurança](./security-config) — referência de todas as propriedades
- [Guia de migração para a 4.0](/docs/getting-started/migracao-4.0) — banco e mudanças de comportamento
