---
title: Repositories
sidebar_position: 5
---

# Repositories (Repositórios)

Em DDD, um **repositório** representa todos os objetos de um tipo como uma coleção conceitual e é o ponto de acesso
aos agregados.

## O que é um repositório?

> "Um repositório representa todos os objetos de um certo tipo como um conjunto conceitual, como uma coleção,
> permitindo acessá-los de forma mais simples do que por consultas diretas ao banco."

### Repositório vs DAO

| Aspecto | DAO | Repositório |
|---------|-----|-------------|
| Foco | Acesso a dados | Coleção de objetos de domínio |
| Operações | CRUD genérico | Operações significativas para o domínio |
| Granularidade | Uma tabela | Um agregado |
| Localização | Infraestrutura | Contrato voltado ao domínio, implementação na infraestrutura |

## Repositório no Archbase

```java
package com.exemplo.repository;

import br.com.archbase.ddd.infraestructure.persistence.jpa.repository.ArchbaseCommonJpaRepository;
import com.exemplo.domain.Produto;

public interface ProdutoRepository extends ArchbaseCommonJpaRepository<Produto, String, Long> {
}
```

Os três parâmetros: tipo da entidade, tipo do id (`String` nas bases `PersistenceEntityBase` /
`TenantPersistenceEntityBase`) e tipo do número de revisão do Envers.

| Tipo | Papel |
|------|-------|
| `Repository<T, ID, N>` (`br.com.archbase.ddd.domain.contracts`) | Contrato: Spring Data (`CrudRepository`, `PagingAndSortingRepository`, `QuerydslPredicateExecutor`, `RevisionRepository`) + métodos do Archbase |
| `ArchbaseCommonJpaRepository<T, ID, N>` | O que a aplicação estende: `Repository` + `JpaSpecificationExecutor` |
| `ArchbaseJpaRepository<T, ID, N>` | Variante para agregados com `ID extends Identifier`; não serve para as bases JPA de id `String` |
| `CommonArchbaseJpaRepository<T, ID, N>` | Implementação (estende `SimpleJpaRepository`) |

### Registro

A implementação `CommonArchbaseJpaRepository` é obrigatória para os métodos extras. O `archbase-starter-core` a aplica
aos repositórios do pacote da aplicação (o da classe com `@SpringBootApplication`) ou, se informados, aos pacotes de
`archbase.app.jpa.repositories`:

```yaml
archbase:
  app:
    jpa:
      entities: com.exemplo.domain
      repositories: com.exemplo.repository
```

Ou, por anotação:

```java
@EnableJpaRepositories(basePackages = "com.exemplo.repository",
                       repositoryBaseClass = CommonArchbaseJpaRepository.class)
```

### Métodos disponíveis

Além do Spring Data (`save`, `saveAll`, `findById`, `findAll`, `findAll(Pageable)`, `deleteById`, `existsById`,
`count`...):

| Método | O que faz |
|--------|-----------|
| `findAll(Specification<T>, Pageable)` | `JpaSpecificationExecutor`, com a `Specification` gerada pelo RSQL |
| `findAll(String filter, Pageable)` | Filtro em texto: JSON `{"search": "...", "fields": "a,b"}` (busca em cada campo, com OU) ou, se não for JSON, RSQL |
| `findAll(Predicate)`, `findAll(Predicate, Pageable)` | QueryDSL |
| `query(Function<JPAQuery<?>, O>)` | Consulta QueryDSL livre |
| `update(Consumer<JPAUpdateClause>)`, `deleteWhere(Predicate)` | Update e delete em lote com QueryDSL |
| `matching`, `howMany`, `containsAny` | Recebem uma `ArchbaseSpecification` e traduzem para JPA (ver abaixo) |
| `save(T...)` | Grava várias entidades |
| `findRevisions(id)` e demais de `RevisionRepository` | Exigem a entidade auditada pelo Envers (`@Audited`) |

As classes Q do QueryDSL (`QProduto`) são geradas pela aplicação, com o processador de anotações do QueryDSL.

## Consultas com RSQL

RSQL é o jeito recomendado de expor filtros na API. `ArchbaseRSQLJPASupport.toSpecification` converte o texto em
`Specification` do Spring Data JPA:

```java
import br.com.archbase.query.rsql.jpa.ArchbaseRSQLJPASupport;
import org.springframework.data.jpa.domain.Specification;

@RestController
@RequestMapping("/api/produtos")
public class ProdutoController {

    private final ProdutoRepository repository;

    public ProdutoController(ProdutoRepository repository) {
        this.repository = repository;
    }

    @GetMapping
    public Page<Produto> buscar(@RequestParam(required = false) String filter, Pageable pageable) {
        Specification<Produto> spec = filter == null
            ? Specification.unrestricted()
            : ArchbaseRSQLJPASupport.toSpecification(filter);
        return repository.findAll(spec, pageable);
    }
}
```

```bash
# Nome contém "notebook" (em String, * é curinga)
GET /api/produtos?filter=nome==*notebook*

# Nome sem diferenciar maiúsculas
GET /api/produtos?filter=nome=ik=notebook

# Preço maior que 1000 E estoque menor que 10 (; é E)
GET /api/produtos?filter=preco=gt=1000;estoque=lt=10

# Categoria em uma lista
GET /api/produtos?filter=categoria=in=(eletronicos,informatica)

# Data de criação entre duas datas
GET /api/produtos?filter=createEntityDate=bt=(2026-01-01T00:00:00,2026-12-31T23:59:59)

# Caminho por associação (vira LEFT JOIN)
GET /api/produtos?filter=categoria.nome==Notebooks
```

O seletor é o nome do **atributo Java**, não o da coluna. A sintaxe completa e o controle de quais propriedades o
cliente pode filtrar estão em [Usando RSQL](/docs/guias/using-rsql).

## Especificações em memória

`ArchbaseSpecification<T>` (`br.com.archbase.ddd.domain.specification`) é uma regra de negócio com um método,
`isSatisfiedBy(T)`. Não é a `Specification` do Spring Data.

```java
public class ProdutoEmFalta implements AbstractArchbaseSpecification<Produto> {
    @Override
    public boolean isSatisfiedBy(Produto produto) {
        return produto.getEstoque() == null || produto.getEstoque() == 0;
    }
}

boolean repor = new ProdutoEmFalta().and(new ProdutoAtivo()).isSatisfiedBy(produto);
List<Produto> emFalta = Specifications.findAllSatisfying(new ProdutoEmFalta(), produtos);
```

### Especificações traduzidas para o banco

As especificações por valor de campo de `br.com.archbase.ddd.domain.specification.basic`
(`EqualityArchbaseSpecification`, `LikeArchbaseSpecification`, `GreaterThanArchbaseSpecification`,
`BetweenArchbaseSpecification`, `In`/`NotIn`...) também viram consulta em `matching`, `howMany` e `containsAny`:

```java
List<Produto> caros = repository.matching(
        new EqualityArchbaseSpecification<Produto>("status", Status.ATIVO)
                .and(new GreaterThanOrEqualArchbaseSpecification<>("preco", new BigDecimal("1000"))));
```

A propriedade é o nome do atributo, sem navegação (`categoria.nome` não funciona). A avaliação **em memória** de
`LikeArchbaseSpecification` não segue o `like` do banco: use-a só em consulta. Para filtros vindos da API, prefira
RSQL.

## Repositório multi-tenant

Não há um tipo de repositório próprio para tenant. A entidade estende `TenantPersistenceEntityBase`, cuja coluna
`TENANT_ID` tem `@TenantId`: o Hibernate grava e filtra pelo tenant do contexto em todas as consultas, inclusive as
RSQL e QueryDSL.

```java
@Entity
@Table(name = "CLIENTE")
public class Cliente extends TenantPersistenceEntityBase { }

public interface ClienteRepository extends ArchbaseCommonJpaRepository<Cliente, String, Long> {
    // sem "where tenantId = ?": o Hibernate acrescenta
}
```

O tenant é lido quando a sessão do Hibernate abre; com `@Transactional` ou open-in-view, ele precisa estar no
`ArchbaseTenantContext` antes disso. SQL nativo (`nativeQuery = true`) **não** é filtrado pelo `@TenantId`.

## Consultas próprias

`@Query` e métodos derivados do Spring Data continuam disponíveis:

```java
public interface ProdutoRepository extends ArchbaseCommonJpaRepository<Produto, String, Long> {

    @Query("select p from Produto p where p.preco > :precoMinimo")
    List<Produto> buscarPorPrecoMaiorQue(@Param("precoMinimo") BigDecimal precoMinimo);

    List<Produto> findByNomeContainingIgnoreCase(String nome);
}
```

A regra `withDddRules()` do `archbase-architecture-rules` **recusa** repositório com método derivado (`findBy*`,
`countBy*`...) ou `@Query`, para empurrar os filtros para RSQL/QueryDSL. Se for usar essas regras, prefira
`findAll(Specification, Pageable)` e `query(...)`.

## Padrões

### Um repositório por agregado

```java
// Um repositório por raiz de agregado
public interface PedidoRepository extends ArchbaseCommonJpaRepository<Pedido, String, Long> { }
public interface ClienteRepository extends ArchbaseCommonJpaRepository<Cliente, String, Long> { }

// Evite: repositório para entidade interna do agregado Pedido
public interface ItemPedidoRepository extends ArchbaseCommonJpaRepository<ItemPedido, String, Long> { }
```

### Devolver o agregado inteiro

```java
// O agregado completo, pela raiz
Pedido pedido = pedidoRepository.findById(id).orElseThrow();

// Evite: alterar parte do agregado por fora da raiz
ItemPedido item = itemPedidoRepository.findById(itemId).orElseThrow();
```

## Testando

```java
@DataJpaTest
@EnableJpaRepositories(basePackageClasses = ProdutoRepository.class,
                       repositoryBaseClass = CommonArchbaseJpaRepository.class)
class ProdutoRepositoryTest {

    @Autowired
    private ProdutoRepository repository;

    @Test
    void gravaEFiltraPorRsql() {
        repository.save(new Produto("Notebook", new BigDecimal("3500.00"), 5));
        repository.save(new Produto("Mouse", new BigDecimal("50.00"), 100));

        Page<Produto> caros = repository.findAll(
                ArchbaseRSQLJPASupport.<Produto>toSpecification("preco=gt=1000"), PageRequest.of(0, 10));

        assertThat(caros.getContent()).extracting(Produto::getNome).containsExactly("Notebook");
    }
}
```

`ArchbaseRSQLJPASupport` precisa ter sido criado com os `EntityManager` do contexto (o `archbase-starter-core` faz
isso). Num `@DataJpaTest`, que não carrega a auto-configuração do starter, declare o bean
`new ArchbaseRSQLJPASupport(ctx.getBeansOfType(EntityManager.class))` numa configuração de teste.

## Próximos passos

- [Módulo archbase-query](/docs/modulos/query-rsql) - RSQL em detalhe
- [Criando Repositories](/docs/guias/creating-repositories) - Padrões avançados
- [archbase-domain-driven-design](/docs/modulos/domain-driven-design) - Implementação JPA
