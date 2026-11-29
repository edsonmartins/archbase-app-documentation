---
title: Guia de migração para a 4.0
sidebar_label: Migração para a 4.0
sidebar_position: 4
---

# Guia de migração para a 4.0

A 4.0 não muda a plataforma — toda a linha 3.x já roda em **Java 25, Spring Boot 4.1 e Jackson 3** (`tools.jackson`).
O número major vem das mudanças de comportamento acumuladas desde a 3.4: várias respondem diferente sem nenhuma
configuração. Este guia vale para quem vem de qualquer 3.x; cada mudança diz a versão em que saiu (**3.5.0** e
**3.5.1** já publicadas, o resto na **4.0.0**). Quem vem da 2.x começa por `deployment/upgrade-2.x-para-3.x.md`.

As notas de cada versão publicada estão nas [releases do GitHub](https://github.com/edsonmartins/archbase-app-framework/releases). A lista completa, item a item, está em
[deployment/upgrade-3.x-para-4.0.md](https://github.com/edsonmartins/archbase-app-framework/blob/main/deployment/upgrade-3.x-para-4.0.md).

## O que há de novo

**Segurança e identidade externa — a maior mudança da linha.**

- [**IdP externo**](/docs/modulos/security-oidc) (`archbase-security-oidc`, opt-in, desde a 3.5.0): a aplicação aceita
  tokens do ArchGuard, Keycloak, Entra ID, Auth0 ou Okta, vincula o `sub` externo ao usuário local, troca token, faz
  introspecção, logout e back-channel logout, e migra as identidades de um IdP para outro. Convive com o login
  próprio e com o [Control Plane](/docs/modulos/controlplane) no mesmo contexto.
- **Respostas corretas:** negação de `@HasPermission` responde 403 (3.5.1); troca de senha recusada responde 400
  (4.0.0); login fora do tenant padrão funciona sem `X-TENANT-ID` (4.0.0).
- **Proteções novas, desligadas por padrão** (4.0.0): controle de acesso do RSQL em todos os segmentos, mensagem de 500
  escondida do cliente e chave própria para a cifra de atributos — ver
  [Endurecimento de segurança](/docs/configuracao/security-hardening).

**Sem configuração, também muda:** entidades e repositórios do pacote da aplicação passam a ser registrados sozinhos;
o H2 deixa de vir no classpath; o ArchUnit sobe para 1.4.2; beans com `@ArchbaseInterceptor` passam a rodar; os
repositórios traduzem `ArchbaseSpecification`; o offline-sync volta a aceitar lotes no Boot 4.

## Passo a passo

1. **Suba a versão** de todos os módulos Archbase juntos (não há BOM; misturar versões dá `NoSuchMethodError`).
   Numa aplicação com plugins ou agentes que também carregam o Archbase, a versão precisa bater em todos.

   ```xml
   <properties>
       <archbase.version>4.0.0</archbase.version>
   </properties>
   ```
2. **Banco** — seção 1. Com `ddl-auto=validate`, rode os scripts antes de subir.
3. **Dependências** — se a aplicação usava o H2 sem declará-lo, acrescente `com.h2database:h2`; se tem regras de
   arquitetura próprias, rode o build: com o ArchUnit 1.4.2 elas passam a examinar as classes.
4. **Configuração** — seção 9: nomes de propriedade que nunca existiram e as opcionais novas.
5. **Comportamento** — seções 2 a 6: o que responde diferente e quem sente.
6. **Produção** — seção 7: o que ligar.
7. **Confira depois de subir** — seção 10.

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
| **3.5.1** — **Negação de `@HasPermission` volta a responder 403 `ACCESS_DENIED`.** Com o Spring Security 7 ela lança `AuthorizationDeniedException`, e o `archbase-error-handling` respondia 500 | Cliente que tratava esse 500 como falta de permissão |
| **4.0.0** — **Login fora do tenant padrão sem `X-TENANT-ID` volta a funcionar**: a sessão do Hibernate do login abre já no tenant resolvido. `/login` e `/login-flexible` passam a aceitar `tenantId` no corpo | Correção. Quem mandava `X-TENANT-ID` no login pode continuar |
| **4.0.0** — Troca de senha autenticada (`PATCH /api/v1/user`) recusada — senha atual errada, confirmação diferente, fora da política, conta de IdP externo — responde **400** com a mensagem (antes, 500) | Correção |
| **3.5.0** — **`archbase.security.enabled=false` passa a valer**: nada do módulo é registrado e vale a cadeia padrão do Spring Boot (autenticação em todas as rotas), com WARN | Quem tinha a propriedade em `false` e contava com a segurança do Archbase: remova a linha |
| **4.0.0** — Com `archbase.security.audit.enabled=true`, a trilha passa a gravar `LOGOUT` e `SIMULACAO` | Aditivo |
| **3.5.0** — `X-COMPANY-ID` pode ser conferido contra o usuário: `archbase.security.company.validation` (padrão `off`) + bean `ArchbaseCompanyAccessResolver` | Novo, desligado. Aplicações que usam empresa como fronteira de dados devem ligar |
| **3.5.0** — `@Async` passa a receber o usuário autenticado também com o `archbase-starter` | Tarefa que dependia da ausência: `archbase.multitenancy.async.propagate-security-context=false` |
| **3.5.0** — Login social: primeiro login de e-mail novo funciona; `onUserRegistered` roda uma vez só; `/login-flexible` não repassa o desafio de MFA aos ganchos | Correção |
| **4.0.0** — Regras do `archbase-architecture-rules` deixam de aceitar `@PermitAll` (ignorado pelo Archbase) e aceitam `@RequireProfile`/`@RequireRole`/`@RequirePersona`, inclusive na classe | Build com essas regras e endpoints só com `@PermitAll` passa a acusar |
| **3.5.0** — `ArchbaseCurrentUser.of(principal)` substitui o cast direto do principal, que lançava `ClassCastException` com autenticação externa | Aditivo |

Mudanças de segurança de versões anteriores da 3.x que continuam valendo ao atualizar — anotação de tranca na classe
passa a ser aplicada, logout que revoga de fato, token de API gravado só como hash — estão em
[Endurecimento de segurança](/docs/configuracao/security-hardening#já-ativo-ao-atualizar).

## 3. Erros e validação

- **3.5.1** — `ConstraintViolationException` responde 400 com `fieldErrors` (antes, 500).
- **4.0.0** — `ResponseStatusException`, parâmetro obrigatório ausente, validação de método e `ArchbaseRuntimeException` com status
  declarado respondem o próprio status; `@ResponseStatus` herdado passa a valer; 4xx sai no log em WARN.
- **4.0.0** — Nova `archbase.error.handling.hide-server-error-messages` (padrão `false`): em produção, ligue para não devolver a
  mensagem de um 500 ao cliente.
- **3.5.1** — `save`, `validate` e `validateGroup` dos services genéricos (`CommonArchbaseService`, `SimpleArchbaseService` e as
  versões `Command`) passam a recusar objeto inválido com `ConstraintViolationException`, sem gravar.

## 4. Persistência e consultas

- **4.0.0** — `matching`, `howMany` e `containsAny` dos repositórios funcionam e a tradução foi corrigida (igualdade, `in`, `>` e
  `<` viravam o operador errado). Quem usava o tradutor padrão vê o resultado mudar para o correto.
- **4.0.0** — RSQL: a lista negra vale em todos os segmentos do seletor e na ordenação; nova
  `archbase.rsql.strict-path-access-control` (padrão `false`) estende a lista branca aos segmentos intermediários.
- **4.0.0** — `CompanyPersistenceEntityBase`: alterar um registro não muda mais a empresa dele.
- **4.0.0** — Conversores de criptografia do `archbase-shared-kernel` gravam em AES-GCM (prefixo `v2:`) e leem o formato
  anterior; configure `archbase.shared.crypto.key` — sem ela, continuam com a chave fixa no código. **Valor gravado no
  formato novo não é lido por versão anterior.**
- **3.5.0** — `CPF.of`/`CNPJ.of` aceitam documentos válidos (antes recusavam todos) e o CNPJ alfanumérico.
- **3.5.0** — Data URL de campo de armazenamento: só Base64 canônico, até `archbase.storage.data-url.max-bytes` (padrão 20 MiB).

## 5. Starters e auto-configuração

- **3.5.0** — `archbase-starter-security` registra sozinho os componentes de segurança e traz o `archbase-starter-multitenancy`
  e o `spring-boot-starter-validation`.
- **3.5.0** — `archbase.web.mvc.enabled=false` não leva mais a segurança junto.
- **4.0.0** — `archbase-starter-offline-sync` não tira mais da aplicação as entidades e os repositórios dela.
- **4.0.0** — `archbase-offline-sync`: `POST /api/v1/sync/operations` volta a aceitar lote com `payload` no Boot 4 (antes, 400
  antes do handler), e o script `V001` passa a criar a coluna `user_id` — quem copiou o antigo acrescenta
  `ALTER TABLE processed_sync_operation ADD COLUMN user_id VARCHAR(64);`.
- **4.0.0** — **Entidades e repositórios do pacote da aplicação passam a ser registrados sem configuração.** Antes, sem
  `archbase.app.jpa.*`, eles não existiam (o `@EntityScan` do starter fazia o Spring Boot parar de varrer o pacote),
  e `archbase.app.jpa.repositories` não registrava nenhum repositório. Quem declara `@EntityScan` /
  `@EnableJpaRepositories` próprios não muda; para manter o comportamento anterior,
  `archbase.app.jpa.include-application-package=false`.
- **4.0.0** — `archbase-starter-messaging` numa aplicação web volta a subir.
- **4.0.0** — **O driver H2 deixa de vir por tabela.** Sem URL de banco, o Spring Boot subia um H2 em memória em vez de falhar.
  Quem usa H2 sem declará-lo: acrescente `com.h2database:h2` (escopo `test`, se for só teste).
- **4.0.0** — Beans com `@ArchbaseInterceptor` passam a ser registrados no Spring MVC — interceptor que estava inerte passa a
  rodar.
- **4.0.0** — `archbase-starter-hypersistence` deixa de registrar um segundo `ArchbaseHypersistenceProperties`.

## 6. Outros módulos

- **4.0.0** — `archbase-analytics` passa ao Jackson 3: construtores de `CubeTokenMinter`, `AnalyticsProxyController` e
  `SavedQueryController` recebem `tools.jackson.databind.ObjectMapper`.
- **4.0.0** — `archbase-event-driven`: `CommandBus` usa o pipeline de comandos; `MetricsMiddleware` registra
  `archbase.command.*`/`archbase.query.*`; `LoggingMiddleware` passa o conteúdo das mensagens para DEBUG;
  `@DomainEventListener(asynchronous = true)` roda fora da thread de quem publicou.
- **4.0.0** — `archbase-modular-monolith`: com actuator, a saúde dos módulos entra no `/actuator/health`
  (`archbase.modulith.health-checks-enabled=false` desliga).
- **4.0.0** — ArchUnit passa a 1.4.2 em todo o framework; as regras de arquitetura passam a examinar classes de verdade e podem
  acusar violações que antes passavam em silêncio.
- **4.0.0** — `archbase-test-utils`: `@ArchbaseTest` funciona; o principal do `@WithMockArchbaseUser` devolve o `username` em
  `getName()`.
- **4.0.0** — `archbase-resource-logger` e `archbase-logging`: categoria do logger e leitura do cabeçalho de correlação corrigidas.

## 7. Proteções novas, desligadas por padrão

O padrão reproduz o comportamento anterior; ligar é decisão explícita. As da 3.3.0 mais relevantes são
`archbase.security.audit.tenant-scoped` e `archbase.analytics.secret-validation`; a 3.5.0 acrescenta
`archbase.security.company.validation`; a 4.0.0, `archbase.rsql.strict-path-access-control`,
`archbase.error.handling.hide-server-error-messages` e a chave `archbase.shared.crypto.key`. A referência do que ligar em produção está em
[Endurecimento de segurança](/docs/configuracao/security-hardening).

## 8. Módulos novos (opt-in)

Nenhum é carregado sem a dependência **e** a configuração:

| Versão | Módulo | Para quê |
|---|---|---|
| 3.2.0 | `archbase-analytics` / `archbase-starter-analytics` | Proxy auditado para a camada semântica Cube |
| 3.4.x | [`archbase-controlplane`](/docs/modulos/controlplane) | Licença, assentos, provisionamento e métricas do Control Plane |
| 3.5.0 | [`archbase-security-oidc`](/docs/modulos/security-oidc) | Tokens de IdP externo, troca de token, logout, back-channel e migração de identidades |

## 9. Configuração

Nenhuma propriedade obrigatória nova (`jwt.*`, `whitelist` e `cors.*` já eram). Opcionais novas na 4.0.0:
`archbase.app.jpa.include-application-package` e as três da seção 7. Confira que a aplicação usa os nomes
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
