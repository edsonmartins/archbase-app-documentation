---
title: archbase-analytics
sidebar_position: 22
---

# archbase-analytics

Lado servidor da camada semântica: um proxy auditado até o [Cube](https://cube.dev) e o backend das consultas
salvas. O navegador nunca fala com o Cube; fala com este proxy, que confere o usuário autenticado, cunha um token
curto com o escopo de dados que a aplicação define e repassa a consulta.

O módulo não conhece o domínio: escopo de dados, auditoria e persistência das consultas salvas vêm de três portas
que a aplicação implementa.

## Instalação

```xml
<dependency>
    <groupId>br.com.archbase</groupId>
    <artifactId>archbase-starter-analytics</artifactId>
    <version>4.1.0</version>
</dependency>
```

`archbase-analytics` é só biblioteca; quem registra os beans é o `archbase-starter-analytics`
(`ArchbaseAnalyticsAutoConfiguration`). Não há BOM do Archbase: use a mesma versão explícita em todos os módulos.

O módulo traz `spring-boot-starter-web`, Jackson 3 (`tools.jackson.core:jackson-databind`), `spring-jdbc`,
`spring-security-core` e `micrometer-core`.

## O que é preciso para funcionar

Adicionar o starter não registra nada. A aplicação precisa:

| O quê | Por quê |
|---|---|
| `archbase.analytics.enabled=true` | Sem isso, nenhum bean é criado (não há `matchIfMissing`) |
| `archbase.analytics.secret` com 32 bytes ou mais, igual ao `CUBEJS_API_SECRET` do Cube | Assina o token de escopo |
| `archbase.analytics.secret-validation=fail` | Recomendado: o padrão `warn` deixa subir com segredo vazio |
| Beans `DataScopeProvider` **e** `AnalyticsAuditPort` | Sem os dois, o proxy não é registrado |
| Bean `SavedQueryStorePort` | Sem ele, as consultas salvas não são registradas |
| Autenticação no `SecurityContextHolder` (por exemplo, `archbase-security`) | Os controllers respondem 401 a quem não está autenticado; o módulo não autentica ninguém |

Faltar uma porta não impede a subida: o controller correspondente simplesmente não existe e as rotas respondem 404.

| Bean | Condição |
|---|---|
| `CubeTokenMinter` | `@ConditionalOnMissingBean`. Antes de criá-lo, roda `CubeSecretValidator.validar` |
| `AnalyticsProxyController` | Beans `DataScopeProvider` e `AnalyticsAuditPort` presentes; `@ConditionalOnMissingBean` |
| `SavedQueryController` | Bean `SavedQueryStorePort` presente; `@ConditionalOnMissingBean` |

:::warning Não faça component scan de `br.com.archbase.analytics`
Os controllers são `@Controller` condicionados a `archbase.analytics.enabled=true`. Uma aplicação que varre esse
pacote com o analytics ligado os registra pela varredura, mesmo sem as portas — e então não sobe. Deixe o registro
para o starter.
:::

## Portas que a aplicação implementa

Pacote `br.com.archbase.analytics.port`.

| Porta | Contrato | Obrigatória para |
|---|---|---|
| `DataScopeProvider` | `Map<String, Object> claimsForUser(String username)`: as claims de escopo que vão no token do Cube (filial, região...). Mapa vazio = token sem escopo; quem nega é a policy da view no Cube | proxy |
| `AnalyticsAuditPort` | `void record(AuditedQuery query)`: chamado a cada `/load`, com sucesso ou erro | proxy |
| `SavedQueryStorePort` | `listVisible`, `find`, `findVisibleTo`, `save`, `remove`. O payload (`queryJson`, `vizJson`) é opaco | consultas salvas |

`AuditedQuery` traz usuário, hash do contexto de segurança, JSON da consulta, origem, endpoint, início, duração,
número de linhas, truncamento, resultado (`ok`/`erro`) e código de erro — nunca as linhas.

```java
import br.com.archbase.analytics.port.DataScopeProvider;
import org.springframework.stereotype.Component;
import java.util.Map;

@Component
class EscopoPorFilial implements DataScopeProvider {

    private final UsuarioRepository usuarios;

    EscopoPorFilial(UsuarioRepository usuarios) {
        this.usuarios = usuarios;
    }

    @Override
    public Map<String, Object> claimsForUser(String username) {
        return usuarios.findFilial(username)
                .<Map<String, Object>>map(f -> Map.of("filialId", f))
                .orElse(Map.of());
    }
}
```

```java
import br.com.archbase.analytics.port.AnalyticsAuditPort;

@Component
class AuditoriaAnalytics implements AnalyticsAuditPort {
    @Override
    public void record(AuditedQuery q) {
        log.info("analytics user={} origin={} outcome={} rows={} ms={}",
                q.username(), q.origin(), q.outcome(), q.rowCount(), q.durationMs());
    }
}
```

:::danger Multi-tenant: sobrescreva `findVisibleTo`
`SavedQueryStorePort.findVisibleTo(id, requesterId)` tem implementação padrão que delega a `find(id)`. Os escopos
`team` e `org` não têm dimensão de tenant no contrato: com o padrão, quem souber o id de uma consulta compartilhada
de outro tenant consegue lê-la. Em aplicação multi-tenant, implemente `findVisibleTo` e `listVisible` filtrando pelo
tenant corrente.
:::

## Endpoints

Base: `${archbase.analytics.base-path:/api/analytics}`. O placeholder é lido direto pelo `@RequestMapping`; não há
campo para ele em `AnalyticsProperties`.

| Método e caminho | Classe | O que faz |
|---|---|---|
| `GET {base}/v1/meta` | `AnalyticsProxyController` | Repassa `/v1/meta` do Cube |
| `POST {base}/v1/load` | `AnalyticsProxyController` | Repassa a consulta. Corpo: `{"query": {...}}` ou só o objeto da consulta |
| `GET {base}/v1/load?query=<json>` | `AnalyticsProxyController` | O mesmo, para URL compartilhável |
| `GET {base}/saved-queries[?scope=private\|team\|org]` | `SavedQueryController` | As próprias e as `team`/`org` visíveis |
| `GET {base}/saved-queries/{id}` | `SavedQueryController` | 404 se não visível |
| `POST {base}/saved-queries` | `SavedQueryController` | Cria ou atualiza; o dono é sempre o usuário autenticado (403 se o id é de outro dono) |
| `DELETE {base}/saved-queries/{id}` | `SavedQueryController` | Sempre 204, removida ou não |

Corpo do `POST /saved-queries` (e formato devolvido): `id` (opcional), `schemaVersion` (padrão `1`), `query`,
`viz` e `meta` com `name` (padrão `"Consulta sem nome"`) e `scope` (`private`, `team` ou `org`; outro valor vira
`private`). Um `id` que ainda não existe cria o registro com essa chave: trate o id recebido como dado de entrada,
não como chave confiável.

## Comportamento do proxy

![Caminho de uma consulta pelo AnalyticsProxyController até o Cube](/img/analytics-proxy.svg)

Em `/v1/load`:

1. **Autenticação**: lê o `SecurityContextHolder`; sem usuário (ou anônimo), 401 `UNAUTHENTICATED`.
2. **Teto de linhas**: o `limit` da consulta é forçado para o intervalo `1..row-limit`.
3. **Concorrência**: no máximo `concurrency-per-user` consultas simultâneas por usuário; acima disso, 429
   `CONCURRENCY_LIMIT`. O semáforo é por instância da aplicação, não distribuído.
4. **Token do Cube**: HS256 assinado com `archbase.analytics.secret`, com `sub`, `iat`, `exp` e as claims do
   `DataScopeProvider`. O token da aplicação nunca chega ao Cube.
5. **Repasse**: enquanto o Cube responde `Continue wait`, o proxy repete, até `timeout-seconds` no total.
6. **Auditoria**: `AnalyticsAuditPort.record` em sucesso e em erro (inclusive no 429).

Se a resposta atinge o teto, vêm os cabeçalhos `X-Analytics-Truncated: true` e `X-Analytics-Row-Limit`. O cabeçalho
de pedido `X-Analytics-Origin: widget` é registrado como `widget`; qualquer outro valor, ou a ausência, como
`explorer`. `/v1/meta` exige usuário autenticado, mas não passa pela auditoria nem pelo limite de concorrência.

Não há streaming: a resposta do Cube é bufferizada inteira; o teto de linhas é o que a limita.

### Erros

O texto de erro do Cube nunca chega ao cliente. A resposta é só `{"error": {"code": ..., "retryable": ...}}`
(`retryable` omitido quando indefinido), com os códigos de `AnalyticsErrorCode`:

| Código | HTTP | Quando |
|---|---|---|
| `UNAUTHENTICATED` | 401 | Sem usuário autenticado |
| `INVALID_QUERY` | 400 | `query` do `GET /v1/load` que não é JSON |
| `CONCURRENCY_LIMIT` | 429 | Limite por usuário, ou 429 do Cube (`retryable: true`) |
| `FORBIDDEN_MEMBER` | 403 | O Cube respondeu 403 (membro fora da policy) |
| `QUERY_TIMEOUT` | 504 | Estourou `timeout-seconds` |
| `UPSTREAM_ERROR` | 502 | Outra falha do Cube, ou corpo do `POST` que não é JSON |

## Propriedades

Prefixo `archbase.analytics` (`AnalyticsProperties`):

| Propriedade | Padrão | Efeito |
|---|---|---|
| `enabled` | `false` | Liga a auto-configuração e os dois controllers |
| `cube-url` | `http://cube-api:4000/cubejs-api` | URL interna do Cube |
| `secret` | `""` | Segredo HS256 compartilhado com o Cube (`CUBEJS_API_SECRET`) |
| `secret-validation` | `warn` | Conferência do segredo na subida: `warn` registra aviso, `fail` impede a subida, `off` não confere |
| `secret-min-bytes` | `32` | Tamanho mínimo do segredo, em bytes UTF-8 |
| `token-ttl-seconds` | `120` | Validade do token cunhado |
| `timeout-seconds` | `30` | Teto de tempo da consulta no proxy (deve ser maior que o do Cube) |
| `row-limit` | `50000` | Teto de linhas |
| `concurrency-per-user` | `2` | Consultas simultâneas por usuário |
| `base-path` | `/api/analytics` | Prefixo das rotas (só placeholder) |

```properties
archbase.analytics.enabled=true
archbase.analytics.cube-url=http://cube-api:4000/cubejs-api
archbase.analytics.secret=${CUBEJS_API_SECRET}
archbase.analytics.secret-validation=fail
```

:::warning Segredo vazio
`CubeSecretValidator` reprova segredo vazio ou com menos de `secret-min-bytes`. Com o padrão `warn`, o analytics
sobe assinando com segredo vazio — e um token assinado assim é forjável, o que anula o `DataScopeProvider`. Em
ambiente real, use `secret-validation=fail`.
:::

## Jackson 3

O minter e os dois controllers usam `tools.jackson.databind.ObjectMapper`. O starter passa o mapper da aplicação
(o `jsonMapper` do Spring Boot 4) ou, sem ele, um `JsonMapper` padrão. Até a 3.5.1 o módulo usava Jackson 2: com
`enabled=true` a aplicação não subia sem um `ObjectMapper` do Jackson 2 declarado à mão, e as consultas salvas não
funcionavam mesmo assim. Se a aplicação declarou esse bean só por causa do analytics, ele pode ser removido.
