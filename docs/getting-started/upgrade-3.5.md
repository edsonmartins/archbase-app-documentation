---
title: Atualizar para a 3.5
sidebar_position: 4
---

# Atualizar de 3.x para 3.5

Toda a linha 3.x já roda em **Java 25, Spring Boot 4.1 e Jackson 3** (`tools.jackson`). Subir de uma 3.x anterior para
a 3.5.0 não muda a plataforma: o trabalho é de **banco**, de **configuração** e de conferir as **mudanças de
comportamento** abaixo, agrupadas por tema.

A lista completa, item a item e com a versão em que cada mudança entrou, está em
[deployment/upgrade-3.x-para-3.5.md](https://github.com/edsonmartins/archbase-app-framework/blob/main/deployment/upgrade-3.x-para-3.5.md).
Quem vem da 2.x começa por `deployment/upgrade-2.x-para-3.x.md`, no mesmo diretório.

```xml
<properties>
    <archbase.version>3.5.0</archbase.version>
</properties>
```

## 1. Banco

O esquema de segurança ganhou, ao longo da 3.x: `tp_uso_token` em `seguranca_token_acesso` e `token_hash` em
`seguranca_token_api` (3.0.11); as tabelas `seguranca_evento` e `seguranca_revisao` (3.1.10); `employee_id` em
`seguranca` (3.1.20); `categoria` e `rotulo` em `seguranca_acao` e a tabela `seguranca_acao_dependencia` (3.4.0).

| Como o projeto controla o esquema | O que fazer |
|---|---|
| `ddl-auto=update` | Nada; o Hibernate cria o que falta |
| Flyway com PostgreSQL e `archbase-starter-flyway` | Nada; `R__archbase_security_schema.sql` é aplicado sozinho |
| `ddl-auto=none`, sem Flyway | Nada, com `archbase.security.schema.mode=apply` (padrão): o inicializador do framework cria o que falta no dialeto do banco |
| `ddl-auto=validate` | **Rode os scripts antes de subir.** A validação do Hibernate roda antes do inicializador e a aplicação não sobe |
| MySQL com Flyway | Desligue `archbase.flyway.include-archbase-locations` (o `R__` é PostgreSQL) e rode os scripts |

Os scripts, idempotentes, ficam em `deployment/sql/` do repositório do framework:
`upgrade-2.x-para-3.x-{postgresql,mysql}.sql` (todas as colunas e a tabela de dependências; serve para qualquer 3.x) e
`auditoria-seguranca-{postgresql,mysql}.sql` (`seguranca_evento`, `seguranca_revisao` e as tabelas `_aud`). Com
`validate`, as duas primeiras tabelas da trilha são exigidas **mesmo com a trilha desligada**.

Para ver o DDL que falta sem aplicar nada: `archbase.security.schema.mode=report`.

Os módulos opt-in `archbase-security-oidc` e `archbase-controlplane` criam as próprias tabelas por JDBC, fora do
mapeamento JPA: `validate` não passa a exigi-las.

## 2. Segurança

| Mudança | Quem sente |
|---|---|
| **Negação de `@HasPermission` volta a responder 403 `ACCESS_DENIED`.** Com o Spring Security 7 ela lança `AuthorizationDeniedException`, e o `archbase-error-handling` respondia 500 | Cliente que tratava esse 500 como falta de permissão |
| **Login fora do tenant padrão sem `X-TENANT-ID` volta a funcionar**: a sessão do Hibernate do login abre já no tenant resolvido. `/login` e `/login-flexible` passam a aceitar `tenantId` no corpo | Correção. Quem mandava `X-TENANT-ID` no login pode continuar |
| Troca de senha autenticada (`PATCH /api/v1/user`) recusada — senha atual errada, confirmação diferente, fora da política, conta de IdP externo — responde **400** com a mensagem (antes, 500) | Correção |
| **`archbase.security.enabled=false` passa a valer**: nada do módulo é registrado e vale a cadeia padrão do Spring Boot (autenticação em todas as rotas), com WARN | Quem tinha a propriedade em `false` e contava com a segurança do Archbase: remova a linha |
| Com `archbase.security.audit.enabled=true`, a trilha passa a gravar `LOGOUT` e `SIMULACAO` | Aditivo |
| `X-COMPANY-ID` pode ser conferido contra o usuário: `archbase.security.company.validation` (padrão `off`) + bean `ArchbaseCompanyAccessResolver` | Novo, desligado. Aplicações que usam empresa como fronteira de dados devem ligar |
| `@Async` passa a receber o usuário autenticado também com o `archbase-starter` | Tarefa que dependia da ausência: `archbase.multitenancy.async.propagate-security-context=false` |
| Login social: primeiro login de e-mail novo funciona; `onUserRegistered` roda uma vez só; `/login-flexible` não repassa o desafio de MFA aos ganchos | Correção |
| Regras do `archbase-architecture-rules` deixam de aceitar `@PermitAll` (ignorado pelo Archbase) e aceitam `@RequireProfile`/`@RequireRole`/`@RequirePersona`, inclusive na classe | Build com essas regras e endpoints só com `@PermitAll` passa a acusar |
| `ArchbaseCurrentUser.of(principal)` substitui o cast direto do principal, que lançava `ClassCastException` com autenticação externa | Aditivo |

Mudanças de segurança de versões anteriores da 3.x que continuam valendo ao atualizar — anotação de tranca na classe
passa a ser aplicada, logout que revoga de fato, token de API gravado só como hash — estão em
[Endurecimento de segurança](/docs/configuracao/security-hardening#já-ativo-ao-atualizar).

## 3. Erros e validação

- `ConstraintViolationException` responde 400 com `fieldErrors` (antes, 500).
- `ResponseStatusException`, parâmetro obrigatório ausente, validação de método e `ArchbaseRuntimeException` com status
  declarado respondem o próprio status; `@ResponseStatus` herdado passa a valer; 4xx sai no log em WARN.
- Nova `archbase.error.handling.hide-server-error-messages` (padrão `false`): em produção, ligue para não devolver a
  mensagem de um 500 ao cliente.
- `save`, `validate` e `validateGroup` dos services genéricos (`CommonArchbaseService`, `SimpleArchbaseService` e as
  versões `Command`) passam a recusar objeto inválido com `ConstraintViolationException`, sem gravar.

## 4. Persistência e consultas

- `matching`, `howMany` e `containsAny` dos repositórios funcionam e a tradução foi corrigida (igualdade, `in`, `>` e
  `<` viravam o operador errado). Quem usava o tradutor padrão vê o resultado mudar para o correto.
- RSQL: a lista negra vale em todos os segmentos do seletor e na ordenação; nova
  `archbase.rsql.strict-path-access-control` (padrão `false`) estende a lista branca aos segmentos intermediários.
- `CompanyPersistenceEntityBase`: alterar um registro não muda mais a empresa dele.
- Conversores de criptografia do `archbase-shared-kernel` gravam em AES-GCM (prefixo `v2:`) e leem o formato
  anterior; configure `archbase.shared.crypto.key` — sem ela, continuam com a chave fixa no código. **Valor gravado no
  formato novo não é lido por versão anterior.**
- `CPF.of`/`CNPJ.of` aceitam documentos válidos (antes recusavam todos) e o CNPJ alfanumérico.
- Data URL de campo de armazenamento: só Base64 canônico, até `archbase.storage.data-url.max-bytes` (padrão 20 MiB).

## 5. Starters e auto-configuração

- `archbase-starter-security` registra sozinho os componentes de segurança e traz o `archbase-starter-multitenancy`
  e o `spring-boot-starter-validation`.
- `archbase.web.mvc.enabled=false` não leva mais a segurança junto.
- `archbase-starter-offline-sync` não tira mais da aplicação as entidades e os repositórios dela.
- `archbase-offline-sync`: `POST /api/v1/sync/operations` volta a aceitar lote com `payload` no Boot 4 (antes, 400
  antes do handler), e o script `V001` passa a criar a coluna `user_id` — quem copiou o antigo acrescenta
  `ALTER TABLE processed_sync_operation ADD COLUMN user_id VARCHAR(64);`.
- **Entidades e repositórios do pacote da aplicação passam a ser registrados sem configuração.** Antes, sem
  `archbase.app.jpa.*`, eles não existiam (o `@EntityScan` do starter fazia o Spring Boot parar de varrer o pacote),
  e `archbase.app.jpa.repositories` não registrava nenhum repositório. Quem declara `@EntityScan` /
  `@EnableJpaRepositories` próprios não muda; para manter o comportamento anterior,
  `archbase.app.jpa.include-application-package=false`.
- `archbase-starter-messaging` numa aplicação web volta a subir.
- **O driver H2 deixa de vir por tabela.** Sem URL de banco, o Spring Boot subia um H2 em memória em vez de falhar.
  Quem usa H2 sem declará-lo: acrescente `com.h2database:h2` (escopo `test`, se for só teste).
- Beans com `@ArchbaseInterceptor` passam a ser registrados no Spring MVC — interceptor que estava inerte passa a
  rodar.
- `archbase-starter-hypersistence` deixa de registrar um segundo `ArchbaseHypersistenceProperties`.

## 6. Outros módulos

- `archbase-analytics` passa ao Jackson 3: construtores de `CubeTokenMinter`, `AnalyticsProxyController` e
  `SavedQueryController` recebem `tools.jackson.databind.ObjectMapper`.
- `archbase-event-driven`: `CommandBus` usa o pipeline de comandos; `MetricsMiddleware` registra
  `archbase.command.*`/`archbase.query.*`; `LoggingMiddleware` passa o conteúdo das mensagens para DEBUG;
  `@DomainEventListener(asynchronous = true)` roda fora da thread de quem publicou.
- `archbase-modular-monolith`: com actuator, a saúde dos módulos entra no `/actuator/health`
  (`archbase.modulith.health-checks-enabled=false` desliga).
- ArchUnit passa a 1.4.2 em todo o framework; as regras de arquitetura passam a examinar classes de verdade e podem
  acusar violações que antes passavam em silêncio.
- `archbase-test-utils`: `@ArchbaseTest` funciona; o principal do `@WithMockArchbaseUser` devolve o `username` em
  `getName()`.
- `archbase-resource-logger` e `archbase-logging`: categoria do logger e leitura do cabeçalho de correlação corrigidas.

## 7. Proteções novas, desligadas por padrão

O padrão reproduz o comportamento anterior; ligar é decisão explícita. As da 3.3.0 mais relevantes são
`archbase.security.audit.tenant-scoped` e `archbase.analytics.secret-validation`; a 3.5.0 acrescenta
`archbase.security.company.validation`. A referência do que ligar em produção está em
[Endurecimento de segurança](/docs/configuracao/security-hardening).

## 8. Módulos novos (opt-in)

Nenhum é carregado sem a dependência **e** a configuração:

| Versão | Módulo | Para quê |
|---|---|---|
| 3.2.0 | `archbase-analytics` / `archbase-starter-analytics` | Proxy auditado para a camada semântica Cube |
| 3.4.x | [`archbase-controlplane`](/docs/modulos/controlplane) | Licença, assentos, provisionamento e métricas do Control Plane |
| 3.5.0 | [`archbase-security-oidc`](/docs/modulos/security-oidc) | Tokens de IdP externo, troca de token, logout, back-channel e migração de identidades |

## 9. Configuração

Nenhuma propriedade obrigatória nova (`jwt.*`, `whitelist` e `cors.*` já eram). Confira que a aplicação usa os nomes
que o código lê:

| Errado (ignorado) | Certo |
|---|---|
| `archbase.security.jwt.secret` | `archbase.security.jwt.secret-key` |
| `archbase.security.jwt.expiration` | `archbase.security.jwt.token-expiration` (e `refresh-expiration`) |
| `archbase.security.method.enabled`, `archbase.security.permission.cache.*` | Não existem; não há cache de permissões |
| `archbase.multitenancy.scan-packages` | `archbase.security.scan-packages` |

## 10. Conferência depois de subir

1. O log da subida não tem `Schema validation` nem erro de `archbase.security.schema` / `oidc.schema`.
2. O WARN do validador de segurança lista as proteções inertes — compare com a
   [referência rápida](/docs/configuracao/security-hardening#referência-rápida).
3. Login, refresh, logout e uma chamada com token de API funcionam.
4. Com `archbase.security.diagnostics.enabled=true` temporariamente, `GET /api/v1/security/diagnostics/overview`
   mostra o catálogo de capacidades esperado.
