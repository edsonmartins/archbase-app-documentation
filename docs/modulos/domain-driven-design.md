---
title: archbase-domain-driven-design
sidebar_position: 2
---

# archbase-domain-driven-design

Dois módulos formam a base de DDD do Archbase:

| Módulo | O que traz |
|---|---|
| `archbase-domain-driven-design-spec` | Bases de entidade JPA (`PersistenceEntityBase`, `TenantPersistenceEntityBase`, `CompanyPersistenceEntityBase`), contratos de domínio (`AggregateRoot`, `Entity`, `Repository`, `ValueObject`, `Association`), a especificação em memória (`ArchbaseSpecification`), identificadores tipados, anotações de estereótipo e o `ArchbaseTenantContext`. É só biblioteca: sem auto-configuração, bean nem propriedade |
| `archbase-domain-driven-design` | Implementação JPA: interfaces e classe base de repositório (QueryDSL, RSQL, Envers), tradução de especificações para consulta, serviços e controllers REST genéricos, repositório JDBC, módulo Jackson de identificadores e um publicador de eventos simples. Também sem auto-configuração própria |

Quem põe o repositório base em uso é o `archbase-starter-core` (veja [Starters](/docs/modulos/starter)).

## Instalação

Normalmente os dois chegam pelo `archbase-starter-core` (ou pelo `archbase-starter`). Para declarar direto:

```xml
<dependency>
    <groupId>br.com.archbase</groupId>
    <artifactId>archbase-domain-driven-design</artifactId>
    <version>4.0.0</version>
</dependency>
```

O `archbase-domain-driven-design` já traz o `-spec`, o `archbase-query` (RSQL) e o `archbase-error-handling`. Ele
também traz `spring-boot-starter-data-jdbc` em escopo `compile`, o que liga a auto-configuração do Spring Data JDBC
em toda aplicação que o usa.

## Bases de entidade JPA

Pacote `br.com.archbase.ddd.domain.base`. Todas são `@MappedSuperclass` **não genéricas**, com id `String`
(UUID gerado no construtor), `version = 1` e `createEntityDate = now()` no construtor.

| Classe | Colunas | Isolamento |
|---|---|---|
| `PersistenceEntityBase` | `ID`, `CODIGO`, `VERSAO` (`@Version`), `DH_CRIACAO`, `USUARIO_CRIOU`, `DH_ATUALIZACAO`, `ULTIMO_USUARIO_ALTEROU` | nenhum |
| `TenantPersistenceEntityBase` (estende a anterior) | as mesmas + `TENANT_ID` (`@TenantId`, 40) | por tenant |
| `CompanyPersistenceEntityBase` (**não** estende as anteriores) | `ID`, `CODE`, `VERSION`, `CREATION_DATE`, `CREATED_BY`, `UPDATE_DATE`, `LAST_MODIFIED_BY`, `TENANT_ID` (`@TenantId`), `COMPANY_ID` | por tenant e empresa |

```java
import br.com.archbase.ddd.domain.base.TenantPersistenceEntityBase;
import jakarta.persistence.Column;
import jakarta.persistence.Entity;
import jakarta.persistence.Table;

@Entity
@Table(name = "PEDIDO")
public class Pedido extends TenantPersistenceEntityBase {

    @Column(name = "NUMERO")
    private String numero;
}
```

O que acontece de fato com as colunas de auditoria:

- `USUARIO_CRIOU` (`@CreatedBy`) e `ULTIMO_USUARIO_ALTEROU` (`@LastModifiedBy`) são preenchidas pelo
  `AuditingEntityListener`, o que exige `@EnableJpaAuditing` e um `AuditorAware` — o `archbase-starter-core` liga os
  dois.
- `DH_CRIACAO` recebe `now()` no construtor, não por auditoria. `DH_ATUALIZACAO` **nunca** é preenchida
  automaticamente.
- `CompanyPersistenceEntityBase` não tem o `AuditingEntityListener`: usuário de criação e de alteração não são
  preenchidos.
- `PersistenceEntityBase` não declara `equals`/`hashCode` nem `validate()`.

### Empresa

`CompanyPersistenceEntityBase` declara o filtro Hibernate `companyFilter` (`COMPANY_ID = :companyId`) e o
`CompanyEntityListener`:

- **criação** (`@PrePersist`): grava `ArchbaseTenantContext.getCompanyId()`; sem empresa no contexto, mantém a que a
  entidade trouxer;
- **atualização** (`@PreUpdate`): só preenche a empresa de um registro que ainda não tem; nunca troca a existente;
- **remoção**: não mexe.

Quem liga o filtro nas consultas é o `ArchbaseTenantServiceAspect` do
[archbase-multitenancy](/docs/modulos/multitenancy#isolamento-por-empresa).

## Contratos de domínio

Pacote `br.com.archbase.ddd.domain.contracts`:

| Tipo | Papel |
|---|---|
| `Identifier` | Marcador (`Serializable`) para identificadores |
| `Identifiable<ID>` | `ID getId()` |
| `Entity<T, ID>` | Entidade que pertence ao agregado `T` |
| `AggregateRoot<T, ID extends Identifier>` | Raiz de agregado (interface, sem métodos próprios) |
| `ValueObject` | Marcador (`Serializable`) |
| `Association<T, ID>` | Referência a outro agregado pelo id: `forId`, `forAggregate`, `pointsTo` |
| `ValidationResult` / `ValidationError` | Resultado de validação (`isValid`, `getErrors`) |
| `Event`, `EventPublisher`, `EventHandler` | Contratos de evento (`Event.getEventDate()`) |
| `Repository<T, ID, N>` | Repositório Spring Data com especificações e filtro textual (abaixo) |

`AggregateRoot` **não** registra nem publica eventos: não existem `registerEvent`, `getEvents` ou `clearEvents`.

```java
import br.com.archbase.ddd.domain.contracts.AggregateRoot;
import br.com.archbase.ddd.domain.contracts.Association;
import br.com.archbase.ddd.domain.contracts.Identifier;

import java.util.UUID;

public record PedidoId(UUID value) implements Identifier { }

public class Pedido implements AggregateRoot<Pedido, PedidoId> {
    private PedidoId id;
    private Association<Cliente, ClienteId> cliente;   // outro agregado, referenciado pelo id

    @Override
    public PedidoId getId() {
        return id;
    }
}
```

Para modelo de domínio sem JPA há duas classes abstratas, `DomainEntityBase<T>` e `DomainAggregatorBase<T>`, com id
`Identifier` (`ArchbaseIdentifier` por padrão), campos de auditoria, `createdBy(SecurityUser)`,
`modifiedBy(SecurityUser)` e `abstract ValidationResult validate()`. Elas exigem
`T extends AggregateRoot<T, Identifier>`: o id do agregado é `Identifier`, não um identificador tipado.
Identificadores tipados estão em [Identificadores tipados](/docs/modulos/identifier).

## Repositório

![Interfaces de repositório e o que cada uma acrescenta](/img/repository-hierarchy.svg)

| Tipo | Papel |
|---|---|
| `Repository<T, ID, N>` (spec) | `PagingAndSortingRepository`, `CrudRepository`, `QuerydslPredicateExecutor`, `RevisionRepository` + `matching`, `howMany`, `containsAny`, `findAll(String filter, Pageable)`, `save(T...)` |
| `ArchbaseCommonJpaRepository<T, ID, N>` | O anterior + `JpaSpecificationExecutor` e métodos QueryDSL. Use com as bases JPA acima |
| `ArchbaseJpaRepository<T, ID, N>` | Mesma API, para agregados: `T extends AggregateRoot<T, ID>`, `ID extends Identifier` |
| `CommonArchbaseJpaRepository<T, ID, N>` | Classe de implementação (estende `SimpleJpaRepository`) |

`N` é o tipo do número de revisão do Envers. Os métodos de `RevisionRepository` só funcionam com a entidade anotada
com `@Audited`.

```java
public interface PedidoRepository extends ArchbaseCommonJpaRepository<Pedido, String, Long> {
}
```

O `archbase-starter-core` registra os repositórios do pacote da aplicação (ou dos pacotes listados em
`archbase.app.jpa.repositories`) com `repositoryBaseClass = CommonArchbaseJpaRepository`. Sem o starter, declare:

```java
@EnableJpaRepositories(basePackages = "com.minhaempresa.repositorio",
                       repositoryBaseClass = CommonArchbaseJpaRepository.class)
```

Detalhes e exemplos: [Criando Repositories](/docs/guias/creating-repositories).

### `findAll(String filter, Pageable)`

O texto é lido primeiro como JSON `{"search": "...", "fields": "campo1,campo2"}`: o valor de `search` é procurado em
cada campo listado, combinados com OU. Se nenhum campo aceitar o valor, lança `IllegalArgumentException`. Se o texto
não for JSON, é tratado como RSQL.

A forma JSON **não** passa pelas listas branca e negra do RSQL: o cliente escolhe os campos. Se o endpoint repassa o
filtro do cliente e há campos que ele não pode consultar, use RSQL com as listas configuradas.

## Especificações

### Em memória

`br.com.archbase.ddd.domain.specification.ArchbaseSpecification<T>` tem um só método, `isSatisfiedBy(T)`. Não é a
`Specification` do Spring Data JPA.

Para compor, implemente `AbstractArchbaseSpecification<T>` ou `ComposableArchbaseSpecification<T>` (interfaces com
`and`, `or` e `not` padrão) ou use `Specifications.and/or/not`. `Specifications` também tem `isSatisfiedByAll`,
`isSatisfiedBySome`, `findAllSatisfying` e `countAllSatisfying`.

```java
import br.com.archbase.ddd.domain.specification.AbstractArchbaseSpecification;
import br.com.archbase.ddd.domain.specification.Specifications;

public class ClienteAtivo implements AbstractArchbaseSpecification<Cliente> {
    @Override
    public boolean isSatisfiedBy(Cliente c) {
        return c.isAtivo();
    }
}

List<Cliente> ativos = Specifications.findAllSatisfying(new ClienteAtivo().and(new ClienteVip()), clientes);
```

### Traduzidas para consulta

`br.com.archbase.ddd.domain.specification.basic` (no `archbase-domain-driven-design`) tem especificações por valor de
campo. Elas funcionam em memória **e** em `matching`, `howMany` e `containsAny`, que as traduzem para Criteria JPA
com o `TradutorPadrao`:

| Classe | Construtor | Em consulta |
|---|---|---|
| `EqualityArchbaseSpecification` | `(propriedade, valor)` | `=` |
| `NotEqualityArchbaseSpecification` | `(propriedade, valor)` | `<>` |
| `LikeArchbaseSpecification` | `(propriedade, String padrão)` | `like` (`%` e `_`) |
| `NotLikeArchbaseSpecification` | `(propriedade, String padrão)` | `not like` |
| `GreaterThanArchbaseSpecification` | `(propriedade, valor)` | `>` |
| `GreaterThanOrEqualArchbaseSpecification` | `(propriedade, valor)` | `>=` |
| `LessThanArchbaseSpecification` | `(propriedade, valor)` | `<` |
| `LessThanOrEqualArchbaseSpecification` | `(propriedade, valor)` | `<=` |
| `BetweenArchbaseSpecification` | `(propriedade, inferior, superior)` | `between` |
| `InArchbaseSpecification` | `(propriedade, Collection<Object>)` | `in` |
| `NotInArchbaseSpecification` | `(propriedade, Collection<Object>)` | `not in` |

Os combinadores `and`, `or` e `not` também são traduzidos.

```java
import br.com.archbase.ddd.domain.specification.basic.EqualityArchbaseSpecification;
import br.com.archbase.ddd.domain.specification.basic.GreaterThanOrEqualArchbaseSpecification;
import br.com.archbase.ddd.domain.specification.basic.InArchbaseSpecification;

List<Cliente> recentes = repositorio.matching(
        new EqualityArchbaseSpecification<Cliente>("status", Status.ATIVO)
                .and(new GreaterThanOrEqualArchbaseSpecification<>("criadoEm", inicio)));

Long quantos = repositorio.howMany(
        new InArchbaseSpecification<Cliente>("uf", List.<Object>of("SP", "PR")));
```

Cuidados:

- A propriedade é o nome de um atributo direto da entidade, sem navegação (`cliente.nome` não funciona).
- Em memória, `Like`/`NotLike` seguem o `like` do banco: `%` casa qualquer sequência, `_` um caractere, o texto
  precisa casar por inteiro, e valor `null` não casa com nenhum dos dois.
- Uma especificação sua que só implementa `isSatisfiedBy` (como `ClienteAtivo` acima) não tem conversor: passada a
  `matching`, lança `IllegalArgumentException`. Para usá-la em consulta, implemente também `JpaArchbaseSpecification`
  (`toPredicate(root, query, cb)`), ou registre um `SpecificationConverter` num tradutor próprio
  (`SpecificationTranslatorFactoryImpl.createWithAnnotatedConverters(pacote)`) e passe-o com
  `CommonArchbaseJpaRepository.setTranslator` — método da classe de implementação, não da interface.
- Para filtro vindo do cliente, prefira [RSQL](/docs/modulos/query-rsql); para filtro tipado no código, a
  `Specification` do Spring Data ou QueryDSL.

## Serviços e controllers genéricos

Classes abstratas em `br.com.archbase.ddd.infraestructure.service` e `...infraestructure.resource`. O serviço recebe o
repositório no construtor; o controller implementa `getService()`, `getRepository()`, `createConcretePage` e
`createConcreteList`, e recebe `@RestController`/`@RequestMapping` na sua subclasse.

| Serviço | Controller | Endpoints |
|---|---|---|
| `CommonArchbaseQueryService`, `SimpleArchbaseQueryService` | `CommonArchbaseQueryRestController`, `SimpleArchbaseQueryRestController` | `GET /{id}`, `POST /findByComplexId`, `GET /findAll?page&size[&sort]`, `GET /findAll?ids`, `GET /findWithFilter?filter&page&size`, `GET /findWithFilterAndSort`, `GET /count`, `GET /exists/{id}`, `POST /existsByComplexId` |
| `CommonArchbaseService`, `SimpleArchbaseService`, `CommonArchbaseCommandService`, `SimpleArchbaseCommandService` | `CommonArchbaseRestController`, `SimpleArchbaseRestController`, `CommonArchbaseCommandRestController`, `SimpleArchbaseCommandRestController` | os de consulta + `POST/PUT /`, `POST/PUT /validate`, `POST/PUT /validateGroup`, `DELETE /` (id no corpo) |

Não existe `PUT /{id}` nem `DELETE /{id}`: gravar é `POST` ou `PUT` em `/`, remover é `DELETE /` com o id no corpo.
Os controllers `Simple*` exigem `T extends AggregateRoot<T, ID>`.

Cuidados:

- **Os controllers não têm `@HasPermission`**: ficam protegidos só pela cadeia de filtros (autenticado). Para exigir
  permissão, sobrescreva os métodos na subclasse e anote-os.
- `save`, `validate` e `validateGroup` conferem Bean Validation e, com violação, lançam
  `jakarta.validation.ConstraintViolationException` sem gravar. Com o `archbase-error-handling`, a resposta é 400 com
  um erro por campo. O ponto de extensão é `verificarRestricoes(objeto, grupos)`.
- `GET /{id}` converte o texto do caminho para `ID` com um cast sem verificação: só funciona com `ID = String`. Sem
  resultado, devolve 200 com corpo vazio.
- `findWithFilter` repassa o filtro a `findAll(String, Pageable)` (JSON ou RSQL, acima). O tamanho de página passa
  por `ArchbasePageableGuard.clampSize` (`archbase.rsql.max-page-size`).

## Eventos de domínio

`SimpleEventPublisher` (bean `eventPublisher`) e `EventListenerBeanPostProcessor` registram métodos anotados com
`@DomainEventListener` e os chamam em `publish(Event)`; o tipo do evento é o parâmetro do método.
**Nenhum starter varre** o pacote `br.com.archbase.ddd.infraestructure.events`: inclua-o em
`archbase.app.component.scan` (ou num `@ComponentScan`) para usar.

```java
@Component
public class NotificacaoPedido {

    @DomainEventListener
    public void on(PedidoConfirmado evento) {   // PedidoConfirmado implements Event
        // ...
    }
}

@Service
public class PedidoService {
    private final EventPublisher eventPublisher;   // o bean eventPublisher (SimpleEventPublisher)

    public PedidoService(EventPublisher eventPublisher) {
        this.eventPublisher = eventPublisher;
    }

    public void confirmar(Pedido pedido) {
        // ...
        eventPublisher.publish(new PedidoConfirmado(pedido.getId(), LocalDateTime.now()));
    }
}
```

- Exceção num handler é registrada em log e engolida.
- `@DomainEventListener(asynchronous = true)` roda o handler no `TaskExecutor` da aplicação (se houver um só) ou num
  `SimpleAsyncTaskExecutor` com o `TaskDecorator` do contexto.
- `@DomainEvent(namespace, name)` e `@Externalized` só marcam o tipo: nada no framework publica um evento
  "externalizado" em lugar nenhum.
- Para CQRS (`CommandBus`, `QueryBus`, `EventBus`), veja [archbase-event-driven](/docs/modulos/event-driven).

## Anotações de estereótipo

`br.com.archbase.ddd.domain.annotations`: `@DomainAggregateRoot`, `@DomainEntity`, `@DomainValueObject`,
`@DomainIdentifier`, `@DomainRepository`, `@DomainService`, `@DomainFactory`, `@DomainPolicy`, `@DomainModule`,
`@DomainBoundedContext`, `@DomainCommand`, `@DomainQuery`, `@DomainEvent`, `@DomainEventListener`,
`@DomainTransient` e outras.

Fora `@DomainEventListener`, **são documentação**: nenhuma muda comportamento em tempo de execução. O arquivo
`META-INF/jmolecules-stereotypes.json` as expõe a ferramentas que leem estereótipos jMolecules, e as regras de
[archbase-architecture-rules](/docs/modulos/architecture-rules) podem verificá-las.

Também existem `@StorageField` (`domain.aspect.annotations`), `@RequestBodyDTO`/`@ResponseBodyDTO`
(`dto.annotations`) e `@PersistenceDomainEntity`/`@PersistenceField`/... (`persistence.annotations`).
`@HandlerScan` não é deste módulo: está no [archbase-event-driven](/docs/modulos/event-driven).

## Limitações

- **`@StorageField` não tem efeito**: o `ArchbaseStorageFieldAspect`, que enviaria o campo ao `ArchbaseStoragePort`,
  não é registrado (anotações `@Aspect`/`@Component` comentadas). A propriedade `archbase.storage.data-url.max-bytes`
  fica sem efeito.
- Há dois `ValueObject` e dois `ValidationResult` no framework: os deste módulo (`contracts`) e os do
  [archbase-value-objects](/docs/modulos/value-objects) / `archbase-shared-kernel`. Não são intercambiáveis.
- O repositório JDBC (`ArchbaseJdbcRepository`, com `ArchbaseJdbcRepositoryFactoryBean`) precisa de um
  `SQLQueryFactory` no contexto; o processador QueryDSL dele não está registrado em `META-INF/services`.

## Próximos passos

- [Criando Entidades](/docs/guias/creating-entities)
- [Criando Repositories](/docs/guias/creating-repositories)
- [RSQL](/docs/modulos/query-rsql)
- [Multi-tenancy](/docs/modulos/multitenancy)
