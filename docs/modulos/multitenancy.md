---
title: archbase-multitenancy
sidebar_position: 5
---

# archbase-multitenancy

Isolamento de dados por tenant **numa coluna** das tabelas, com o `@TenantId` do Hibernate 7, e filtro opcional por
empresa dentro do tenant. **Não há** suporte a esquema ou banco separado por tenant, nem resolução de tenant por
subdomínio. Para o passo a passo, veja [Configuração multi-tenancy](/docs/guias/multitenancy-setup).

| Peça | Classe | Papel |
|---|---|---|
| Contexto | `ArchbaseTenantContext` (no `archbase-domain-driven-design-spec`) | Tenant e empresa da thread atual |
| Interceptor | `ArchbaseTenantRequestInterceptor` | Lê `X-TENANT-ID` / `X-COMPANY-ID` da requisição para o contexto |
| Resolvedor do Hibernate | `ArchbaseCurrentTenantIdentifierResolverImpl` | Diz ao Hibernate qual é o tenant quando a sessão abre |
| Aspecto de empresa | `ArchbaseTenantServiceAspect` | Liga o filtro `companyFilter` nas chamadas de repositório |
| Tarefas assíncronas | `ArchbaseTenantAwareTaskDecorator`, `ArchbaseTenantAwareAsyncConfigurer` | Levam o contexto para a thread do `@Async` |
| Tenant padrão | `TenantProperties` | `archbase.app.tenant.default.id` |

## Instalação

O `archbase-starter` já traz tudo (`archbase-starter-core` + `archbase-starter-security` +
`archbase-starter-multitenancy`). Para só a parte de tenant:

```xml
<dependency>
    <groupId>br.com.archbase</groupId>
    <artifactId>archbase-starter-multitenancy</artifactId>
    <version>3.5.0</version>
</dependency>
```

## Como as peças entram no contexto

O módulo não tem auto-configuração própria; quem o registra são os starters:

| Peças | Registradas por |
|---|---|
| Resolvedor, aspecto de empresa, `TenantProperties` | Varredura de `br.com.archbase.multitenancy`, feita pelo `archbase-starter-multitenancy` e também pelo `archbase-starter-core`. As duas juntas não duplicam beans |
| Interceptor, decorator de tarefa (`tenantAwareTaskDecorator`), `ArchbaseTenantAwareAsyncConfigurer` | `ArchbaseMultitenancyAutoConfiguration`, do `archbase-starter-multitenancy`, com `archbase.multitenancy.enabled` (padrão `true`) |

O `archbase-starter-multitenancy` funciona sozinho desde a 3.5.0. `archbase.multitenancy.enabled=false` desliga o
starter; com o `archbase-starter-core` presente, o resolvedor e o aspecto continuam ativos pela varredura dele.

Não existem `archbase.multitenancy.scan-packages`, `archbase.multitenancy.resolver.*`, `@EnableMultiTenancy`,
`TenantResolver` nem `TenantRepository`.

## Contexto

`br.com.archbase.ddd.context.ArchbaseTenantContext` guarda dois valores por thread, em `InheritableThreadLocal`:

| Método | |
|---|---|
| `setTenantId(String)`, `getTenantId()` | Tenant |
| `setCompanyId(String)`, `getCompanyId()` | Empresa |
| `clear()` | Remove os dois |

Constantes: `X_TENANT_ID` (`"X-TENANT-ID"`), `X_COMPANY_ID` (`"X-COMPANY-ID"`) e `COMPANY_DISCARDED_ATTRIBUTE`.

## Isolamento por tenant

Entidades que estendem `TenantPersistenceEntityBase` herdam a coluna `TENANT_ID` (até 40 caracteres) com `@TenantId`
(`org.hibernate.annotations`). O Hibernate preenche a coluna ao inserir e acrescenta `TENANT_ID = ?` às consultas
dessas entidades — JPQL, Criteria, `Specification`, QueryDSL e RSQL. SQL nativo não recebe o filtro.

```java
@Entity
@Table(name = "CLIENTE")
public class Cliente extends TenantPersistenceEntityBase {
    // id String (UUID gerado no construtor), colunas de auditoria e TENANT_ID herdados
}
```

Entidades que estendem `PersistenceEntityBase` não são isoladas.

O resolvedor se registra no Hibernate pela propriedade `hibernate.tenant_identifier_resolver`, via
`HibernatePropertiesCustomizer` do Spring Boot. Não é preciso configurar `spring.jpa.properties.hibernate.*`.

### Quando o tenant é lido

![Tenant: da requisição à sessão do Hibernate](/img/tenant-resolution.svg)

O Hibernate pergunta o tenant ao resolvedor **quando a sessão abre**, e a sessão fica com ele até fechar. Mudar
`ArchbaseTenantContext` depois disso não muda a sessão. A sessão já está aberta:

- dentro de um método `@Transactional` (abre na entrada);
- durante toda a requisição, com `spring.jpa.open-in-view=true` (padrão do Spring Boot): o `EntityManager` da
  requisição é criado antes do controller e reaproveitado pelas transações, inclusive `REQUIRES_NEW`.

Código que escolhe o tenant no meio do caminho (login, troca de token, job que percorre tenants) precisa abrir a
sessão **depois** de pôr o tenant no contexto. Veja
[Configuração multi-tenancy](/docs/guias/multitenancy-setup#quando-o-tenant-é-fixado).

### Sem tenant no contexto

O resolvedor decide nesta ordem:

1. Há tenant no `ArchbaseTenantContext`: usa-o.
2. `archbase.app.tenant.fail-on-missing=true`: lança `IllegalStateException` e a operação não acontece.
3. `archbase.app.tenant.default.id` configurado: usa-o.
4. Nada configurado: usa `archbase` e registra WARN.

O padrão (`fail-on-missing=false`) faz uma operação sem tenant ler e gravar no tenant padrão, sem erro. É
conveniente para tarefas de sistema e perigoso em requisição de usuário. O Control Plane exige `true`.

## Isolamento por empresa

Opcional, dentro do tenant. Entidades que estendem `CompanyPersistenceEntityBase` têm `TENANT_ID` (com `@TenantId`)
e `COMPANY_ID`, e declaram o filtro Hibernate `companyFilter` (`COMPANY_ID = :companyId`).

- **Gravação**: o `CompanyEntityListener` grava a empresa do contexto em `companyId` **na criação** (sem empresa no
  contexto, mantém a que a entidade trouxer). Na atualização só preenche um registro que ainda não tem empresa; na
  remoção não mexe. A empresa de um registro é a da criação.
- **Leitura**: o `ArchbaseTenantServiceAspect` envolve todo método público de `Repository`. Se há empresa no
  contexto, liga o `companyFilter` na sessão com esse valor.

O filtro não é desligado ao fim da chamada: vale para o resto da sessão, inclusive JPQL direto pelo `EntityManager`.
Se nenhuma entidade estende `CompanyPersistenceEntityBase`, o filtro não existe e a empresa do contexto é ignorada
(log em DEBUG). Sem empresa no contexto, o filtro não é ligado e a consulta vê todas as empresas do tenant.

## Requisição HTTP

`ArchbaseTenantRequestInterceptor`, registrado pelo `archbase-starter-multitenancy`:

- **`preHandle`**: lê `X-TENANT-ID` e `X-COMPANY-ID` do cabeçalho; se o cabeçalho estiver vazio e
  `archbase.app.tenant.accept-query-param=true`, da query string (`?X-TENANT-ID=...`). Valor vazio não altera o
  contexto.
- A empresa **não** é posta no contexto se o filtro de segurança marcou a requisição com
  `COMPANY_DISCARDED_ATTRIBUTE` (`archbase.company.discarded`).
- **`afterCompletion`**: `ArchbaseTenantContext.clear()`, também quando o controller lança exceção.

O interceptor não aplica o tenant padrão: sem cabeçalho, o contexto fica vazio e quem decide é o resolvedor.
`X-COMPANY-ID` é a empresa, nunca um substituto do tenant.

Tenant em query string vai parar em access log, histórico do navegador e `Referer`. Em produção, prefira
`archbase.app.tenant.accept-query-param=false`.

### Com o `archbase-security`

O `ArchbaseJwtAuthenticationFilter` é um filtro servlet: roda antes de qualquer interceptor (e, portanto, antes do
open-in-view) e trata o tenant primeiro:

- lê os mesmos cabeçalhos, obedecendo a mesma `accept-query-param`;
- sem `X-TENANT-ID`, põe no contexto o `archbase.app.tenant.default.id`, se houver;
- com token autenticado que traz tenant (claim do JWT, linha do token de API ou token externo), o tenant do token
  vence: `X-TENANT-ID` diferente é recusado com 403;
- com `archbase.security.company.validation` (`off` | `warn` | `enforce`, padrão `off`), confere o `X-COMPANY-ID`
  contra o usuário. Exige um bean `ArchbaseCompanyAccessResolver`, porque o vínculo usuário–empresa é da aplicação.
  Em `enforce`, empresa não permitida é `403 COMPANY_NOT_ALLOWED`, e em requisição anônima a empresa é descartada e
  marcada com `COMPANY_DISCARDED_ATTRIBUTE`. Em `warn`, só registra.

Sem o `archbase-security`, quem põe o tenant é só o interceptor, e o framework não fixa a ordem dele em relação ao
interceptor do open-in-view. Nesse cenário, desligue `spring.jpa.open-in-view` ou confira que o tenant chega à
consulta.

## Tarefas assíncronas

O `ArchbaseTenantAwareTaskDecorator` captura, na thread que submete a tarefa, o tenant, a empresa e — com
`archbase.multitenancy.async.propagate-security-context=true` (padrão) — o `SecurityContext`. Instala-os na thread que
executa e, no fim, **restaura** o que a thread tinha antes (ou limpa, se não tinha nada).

| Executor | Usa o decorator? |
|---|---|
| Fallback do `@Async` (`SimpleAsyncTaskExecutor`, uma thread por tarefa) — o caso do `archbase-starter`, que tem dois `TaskExecutor` e nenhum chamado `taskExecutor` | Sim, pelo `ArchbaseTenantAwareAsyncConfigurer` |
| `threadPoolTaskExecutor` do `archbase-starter-core` (criado só se não houver outro `TaskExecutor`) | Sim, se houver um único `TaskDecorator` |
| `applicationTaskExecutor` do Spring Boot | Sim: o Boot aplica o `TaskDecorator` do contexto |
| `TaskExecutor` ou `AsyncConfigurer` declarado pela aplicação | **Não**, a menos que a aplicação o ponha |

```java
@Bean
ThreadPoolTaskExecutor relatoriosExecutor() {
    ThreadPoolTaskExecutor executor = new ThreadPoolTaskExecutor();
    executor.setCorePoolSize(4);
    executor.setThreadNamePrefix("relatorio-");
    executor.setTaskDecorator(new ArchbaseTenantAwareTaskDecorator(true));   // true = leva o SecurityContext
    executor.initialize();
    return executor;
}
```

A thread da tarefa abre a própria sessão do Hibernate, já com o tenant copiado.

A `AsyncConfig` do módulo (executor de 7 a 42 threads) está deprecada e nunca entrou no contexto com o
`archbase-starter`.

## Propriedades

| Propriedade | Padrão | O que faz |
|---|---|---|
| `archbase.multitenancy.enabled` | `true` | Liga o `archbase-starter-multitenancy` (varredura, interceptor, decorator, configurer do `@Async`) |
| `archbase.multitenancy.async.propagate-security-context` | `true` | Propaga o usuário autenticado para o `@Async` |
| `archbase.app.tenant.default.id` | — | Tenant usado sem tenant no contexto |
| `archbase.app.tenant.fail-on-missing` | `false` | Recusa a operação sem tenant no contexto |
| `archbase.app.tenant.accept-query-param` | `true` | Aceita `X-TENANT-ID`/`X-COMPANY-ID` na query string |
| `archbase.security.company.validation` | `off` | Do `archbase-security`; ver acima |

Os padrões de `fail-on-missing` e `accept-query-param` preservam o comportamento antigo; o endurecimento recomendado
está no guia de segurança do framework (`deployment/security-hardening.md`).

## Row-level security

O Archbase não cria políticas de RLS no banco nem as usa: o isolamento é o `@TenantId`, aplicado pelo Hibernate. O
pacote `br.com.archbase.query.rls.support` do `archbase-query` (`@DynamicFilter`, `RowLevelSecurityFilter`) existe mas
não é registrado nem chamado. Uma política de RLS no PostgreSQL é uma camada a mais que a aplicação pode montar por
conta própria; o framework não define a variável de sessão que ela leria.

## Solução de problemas

| Sintoma | Causa provável |
|---|---|
| Dados de outro tenant, ou gravação no tenant `archbase` | Sem tenant no contexto quando a sessão abriu; resolvedor caiu no padrão. Ligue `fail-on-missing=true` para virar erro |
| `IllegalStateException: Nenhum tenant no contexto e ... fail-on-missing=true` | Operação sem tenant (job, listener, `@Async` em executor sem decorator) |
| Troquei o tenant no serviço e a consulta continua no anterior | A sessão já estava aberta (`@Transactional` ou open-in-view) |
| 403 com `X-TENANT-ID` | O token traz outro tenant; o do token vence |
| Empresa ignorada | Nenhuma entidade estende `CompanyPersistenceEntityBase`, ou a empresa foi descartada pela validação de empresa |
| `@Async` sem tenant | Executor próprio sem `ArchbaseTenantAwareTaskDecorator` |

## Próximos passos

- [Configuração multi-tenancy](/docs/guias/multitenancy-setup)
- [Segurança](/docs/modulos/security)
- [Starters](/docs/modulos/starter)
