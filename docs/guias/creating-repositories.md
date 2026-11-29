---
title: Criando Repositories
sidebar_position: 3
---

# Criando repositories

Repositories persistem e recuperam agregados. No Archbase, a interface da aplicação estende
`ArchbaseCommonJpaRepository<T, ID, N>` e ganha, de uma vez, o Spring Data JPA, QueryDSL, RSQL, especificações e
Envers.

![Interfaces de repositório e o que cada uma acrescenta](/img/repository-hierarchy.svg)

## Interface

```java
package com.exemplo.vendas.repositorio;

import br.com.archbase.ddd.infraestructure.persistence.jpa.repository.ArchbaseCommonJpaRepository;
import com.exemplo.vendas.dominio.Pedido;
import com.exemplo.vendas.dominio.StatusPedido;
import org.springframework.data.jpa.repository.Query;
import org.springframework.data.repository.query.Param;

import java.util.List;
import java.util.Optional;

public interface PedidoRepository extends ArchbaseCommonJpaRepository<Pedido, String, Long> {

    Optional<Pedido> findByNumero(String numero);

    List<Pedido> findByStatus(StatusPedido status);

    @Query("select p from Pedido p where p.clienteId = :clienteId and p.status = :status")
    List<Pedido> doClienteNoStatus(@Param("clienteId") String clienteId,
                                   @Param("status") StatusPedido status);
}
```

- `T` é a entidade, `ID` o tipo do id (`String` nas bases `PersistenceEntityBase`/`TenantPersistenceEntityBase`),
  `N` o tipo do número de revisão do Envers (`Long` na maioria dos casos).
- Para agregados com id tipado (`ID extends Identifier`, `T extends AggregateRoot<T, ID>`), use
  `ArchbaseJpaRepository<T, ID, N>`, que tem a mesma API.
- Não existe `ArchbaseRSQLRepository` nem `TenantRepository`: RSQL já vem em `ArchbaseCommonJpaRepository`, e o
  isolamento por tenant está na entidade (`TenantPersistenceEntityBase`), não no repositório.

### Registro

Com o `archbase-starter-core`, repositórios e entidades no pacote da classe com `@SpringBootApplication` (e nos
subpacotes) são registrados sozinhos. Para pacotes fora dele, liste-os — com a propriedade, só os pacotes listados valem:

```properties
archbase.app.jpa.repositories=com.exemplo.vendas.repositorio
archbase.app.jpa.entities=com.exemplo.vendas.dominio
```

Uma aplicação que declara `@EntityScan` ou `@EnableJpaRepositories` decide os pacotes, e o pacote padrão não é
acrescentado. Até a 3.5.0 o pacote da aplicação não entrava sozinho e `archbase.app.jpa.repositories` não registrava
nenhum repositório.

O starter registra esses repositórios com `repositoryBaseClass = CommonArchbaseJpaRepository`, a classe que implementa
os métodos extras. Sem o starter:

```java
@EnableJpaRepositories(basePackages = "com.exemplo.vendas.repositorio",
                       repositoryBaseClass = CommonArchbaseJpaRepository.class)
```

Sem essa classe base, os métodos extras do Archbase (`matching`, `query`, `findAll(String, Pageable)`...) ficam sem
implementação.

## O que vem pronto

| Origem | Métodos |
|---|---|
| Spring Data (`CrudRepository`, `PagingAndSortingRepository`) | `save`, `saveAll`, `findById`, `findAll`, `findAll(Pageable)`, `deleteById`, `existsById`, `count`, métodos derivados do nome (`findByStatus`...) e `@Query` |
| `JpaSpecificationExecutor` | `findAll(Specification)`, `findAll(Specification, Pageable)`, `count(Specification)`... |
| `QuerydslPredicateExecutor` | `findAll(Predicate)`, `findOne(Predicate)`, `count(Predicate)`... |
| `RevisionRepository` (Envers) | `findRevisions(id)`, `findLastChangeRevision(id)`... — só com a entidade anotada com `@Audited` |
| Archbase | `matching`, `howMany`, `containsAny`, `findAll(String filter, Pageable)`, `query`, `update`, `deleteWhere`, `jpaSqlQuery`, `executeStoredProcedure`, `findOne`/`findAll` com `JPQLQuery` ou `FactoryExpression` |

## Consultas com Specification do Spring Data

Para filtros montados no código, a `Specification` do Spring Data JPA:

```java
import org.springframework.data.jpa.domain.Specification;

public final class PedidoSpecs {

    public static Specification<Pedido> doCliente(String clienteId) {
        return (root, query, cb) -> cb.equal(root.get("clienteId"), clienteId);
    }

    public static Specification<Pedido> noStatus(StatusPedido status) {
        return (root, query, cb) -> cb.equal(root.get("status"), status);
    }
}

Page<Pedido> pagina = repository.findAll(
        PedidoSpecs.doCliente(id).and(PedidoSpecs.noStatus(StatusPedido.CONFIRMADO)), pageable);
```

## Consultas com especificações do Archbase

`matching`, `howMany` e `containsAny` recebem uma `ArchbaseSpecification` e a traduzem para consulta. Funcionam com
as especificações de `br.com.archbase.ddd.domain.specification.basic` e suas combinações:

```java
import br.com.archbase.ddd.domain.specification.basic.EqualityArchbaseSpecification;
import br.com.archbase.ddd.domain.specification.basic.LikeArchbaseSpecification;

List<Pedido> confirmados = repository.matching(
        new EqualityArchbaseSpecification<Pedido>("status", StatusPedido.CONFIRMADO)
                .and(new LikeArchbaseSpecification<>("numero", "2026-%")));

Long abertos = repository.howMany(new EqualityArchbaseSpecification<>("status", StatusPedido.CRIADO));
Boolean existe = repository.containsAny(new EqualityArchbaseSpecification<>("clienteId", clienteId));
```

A propriedade é um atributo direto (sem `cliente.nome`). Uma especificação própria que só implementa
`isSatisfiedBy` precisa também implementar `JpaArchbaseSpecification` para ser usada aqui; senão, `matching` lança
`IllegalArgumentException`. Detalhes em
[archbase-domain-driven-design](/docs/modulos/domain-driven-design#traduzidas-para-consulta).

## Consultas com QueryDSL

As classes `Q*` são geradas pela aplicação (APT do QueryDSL, via `archbase-annotation-processor` ou
`querydsl-apt`).

```java
QPedido p = QPedido.pedido;

List<Pedido> doDia = repository.query(q -> q.select(p).from(p)
        .where(p.status.eq(StatusPedido.CONFIRMADO), p.createEntityDate.after(inicio))
        .orderBy(p.createEntityDate.desc())
        .fetch());

long removidos = repository.deleteWhere(p.status.eq(StatusPedido.CANCELADO));

repository.update(u -> u.update(p)
        .set(p.status, StatusPedido.CANCELADO)
        .where(p.clienteId.eq(clienteId))
        .execute());
```

`update` e `deleteWhere` são comandos em massa: não passam pelos listeners de entidade nem pela auditoria.

## Filtro vindo do cliente: RSQL

```java
import br.com.archbase.query.rsql.jpa.ArchbasePageableGuard;
import br.com.archbase.query.rsql.jpa.ArchbaseRSQLJPASupport;

@GetMapping
public Page<PedidoDto> listar(@RequestParam(required = false) String filter, Pageable pageable) {
    Specification<Pedido> spec = ArchbaseRSQLJPASupport.toSpecification(filter);   // vazio = sem filtro
    return repository.findAll(spec, ArchbasePageableGuard.guard(pageable)).map(mapper::toDto);
}
```

Restrinja os campos e operadores que o cliente pode usar (listas branca e negra) — veja
[Usando RSQL](/docs/guias/using-rsql).

`findAll(String filter, Pageable)` também aceita RSQL, ou o JSON `{"search": "...", "fields": "a,b"}` para busca
rápida em vários campos. A forma JSON não passa pelas listas do RSQL: o cliente escolhe os campos.

## Inserir sem o SELECT do `save()`

As bases começam com `version = 1`, então o Spring Data trata toda entidade como existente: `save()` faz `merge`, que
consulta o banco antes de inserir. Para inserir uma entidade nova sem essa consulta, use o `EntityManager`:

```java
@Service
public class PedidoService {

    @PersistenceContext
    private EntityManager em;

    @Transactional
    public Pedido criar(Pedido pedido) {
        em.persist(pedido);
        return pedido;
    }
}
```

O `ArchbaseHypersistenceRepository` (`persist`, `update`) **não** está ligado ao repositório do Archbase: acrescentá-lo
à interface não tem caminho de implementação. Veja [archbase-hypersistence](/docs/modulos/hypersistence#repositório-com-persist-e-update-não-ligado).

## Implementação customizada

Para consultas que não cabem nos recursos acima, use um fragmento do Spring Data:

```java
public interface PedidoRepositoryCustom {
    List<ResumoVenda> resumoDoPeriodo(LocalDateTime inicio, LocalDateTime fim);
}

public class PedidoRepositoryCustomImpl implements PedidoRepositoryCustom {

    @PersistenceContext
    private EntityManager em;

    @Override
    public List<ResumoVenda> resumoDoPeriodo(LocalDateTime inicio, LocalDateTime fim) {
        return em.createQuery("""
                select new com.exemplo.vendas.ResumoVenda(p.status, count(p))
                from Pedido p
                where p.createEntityDate between :inicio and :fim
                group by p.status
                """, ResumoVenda.class)
                .setParameter("inicio", inicio)
                .setParameter("fim", fim)
                .getResultList();
    }
}

public interface PedidoRepository
        extends ArchbaseCommonJpaRepository<Pedido, String, Long>, PedidoRepositoryCustom {
}
```

## Multi-tenancy

Não há repositório específico para tenant. Se a entidade estende `TenantPersistenceEntityBase`, o Hibernate
acrescenta `TENANT_ID = <tenant da sessão>` às consultas de entidade, inclusive JPQL de `@Query`, Specification,
QueryDSL e RSQL. Não filtre `tenantId` à mão.

Duas exceções:

- **SQL nativo** (`@Query(nativeQuery = true)`, `jpaSqlQuery`) não recebe o filtro: inclua a condição você mesmo.
- O tenant é o da **sessão**, fixado quando ela abre. Mudar `ArchbaseTenantContext` dentro de um método
  `@Transactional` não muda a consulta. Veja [Configuração multi-tenancy](/docs/guias/multitenancy-setup).

## Paginação

```java
Page<Pedido> pagina = repository.findAll(
        PageRequest.of(0, 20, Sort.by("createEntityDate").descending()));
```

Os controllers genéricos do Archbase limitam o tamanho de página a `archbase.rsql.max-page-size` (padrão 1000).
Em controllers próprios, aplique `ArchbasePageableGuard.guard(pageable)`.

## Boas práticas

| Prática | Por quê |
|---|---|
| Repositório abaixo do pacote da aplicação, ou num pacote listado em `archbase.app.jpa.repositories` | O starter só registra o que está nesses pacotes |
| RSQL com listas configuradas para filtro do cliente | Sem lista, o cliente pode filtrar por qualquer atributo |
| `EntityManager.persist` para inserção em massa | Evita o `SELECT` de cada `save()` |
| Condição de tenant explícita em SQL nativo | O `@TenantId` não chega ao SQL nativo |

## Próximos passos

- [Usando RSQL](/docs/guias/using-rsql)
- [archbase-domain-driven-design](/docs/modulos/domain-driven-design)
- [Configuração multi-tenancy](/docs/guias/multitenancy-setup)
