---
title: archbase-hypersistence
sidebar_position: 19
---

# archbase-hypersistence

Empacota o [Hypersistence Utils](https://github.com/vladmihalcea/hypersistence-utils) na linha certa do Hibernate que
o Spring Boot 4.1 entrega, com um utilitário de contagem de SQL para testes. Os tipos JSON, array, range e o TSID são
do próprio Hypersistence Utils: o módulo não os reimplementa nem os registra, só garante a dependência.

## Visão geral

| Recurso | De onde vem | Banco |
|---|---|---|
| Tipos JSON (`JsonType`) | Hypersistence Utils | PostgreSQL, MySQL, Oracle, H2 |
| Tipos array (`StringArrayType`, `IntArrayType`, `UUIDArrayType`, `ListArrayType`...) | Hypersistence Utils | só PostgreSQL |
| Tipos range (`PostgreSQLRangeType`) | Hypersistence Utils | só PostgreSQL |
| `PostgreSQLHStoreType`, `PostgreSQLInetType` | Hypersistence Utils | só PostgreSQL |
| TSID (`@Tsid`) | Hypersistence Utils | todos |
| `SQLStatementCountAssertions` | Archbase | todos (precisa do datasource-proxy) |
| `ArchbaseHypersistenceRepository` (`persist`, `update`) | Archbase | **não ligado** — ver [abaixo](#repositório-com-persist-e-update-não-ligado) |

## Instalação

```xml
<dependency>
    <groupId>br.com.archbase</groupId>
    <artifactId>archbase-starter-hypersistence</artifactId>
    <version>4.1.0</version>
</dependency>
```

Ou só o módulo, sem a auto-configuração:

```xml
<dependency>
    <groupId>br.com.archbase</groupId>
    <artifactId>archbase-hypersistence</artifactId>
    <version>4.1.0</version>
</dependency>
```

Não há BOM do Archbase: use a mesma versão em todos os módulos Archbase.

O que chega:

| Dependência | Escopo | Observação |
|---|---|---|
| `io.hypersistence:hypersistence-utils-hibernate-73` | compile | Compilado contra Hibernate 7.3/7.4; o Boot 4.1 entrega 7.4 |
| `com.fasterxml.jackson.core:jackson-databind` (Jackson 2) | compile | É o que o `JsonType` usa internamente |
| `org.postgresql:postgresql` | **provided** | Não chega à aplicação: declare o driver você mesmo |

O `net.ttddyy:datasource-proxy`, de que o `SQLStatementCountAssertions` precisa, **não** vem.

## O que é preciso ligar

Nada. Os tipos do Hypersistence Utils são anotações Hibernate na entidade (`@Type(JsonType.class)` etc.) e funcionam
assim que o jar está no classpath — inclusive sem o starter.

O starter acrescenta pouco: `ArchbaseHypersistenceAutoConfiguration` (depois de `HibernateJpaAutoConfiguration`,
com `archbase.hypersistence.enabled`, padrão `true`) registra `ArchbaseHypersistenceProperties` e escreve uma linha
em `INFO`. Não registra tipo Hibernate, `TypeContributor`, repositório nem `DataSource`.

## Tipos JSON

As entidades do Archbase estendem `PersistenceEntityBase` ou `TenantPersistenceEntityBase` (não genéricas, id
`String`).

```java
import br.com.archbase.ddd.domain.base.TenantPersistenceEntityBase;
import io.hypersistence.utils.hibernate.type.json.JsonType;
import jakarta.persistence.Column;
import jakarta.persistence.Entity;
import jakarta.persistence.Table;
import org.hibernate.annotations.Type;

import java.util.List;
import java.util.Map;

@Entity
@Table(name = "PRODUTO")
public class Produto extends TenantPersistenceEntityBase {

    @Column(name = "NOME")
    private String nome;

    @Type(JsonType.class)
    @Column(name = "METADADOS", columnDefinition = "jsonb")
    private Map<String, Object> metadados;

    @Type(JsonType.class)
    @Column(name = "TAGS", columnDefinition = "jsonb")
    private List<String> tags;

    @Type(JsonType.class)
    @Column(name = "DETALHES", columnDefinition = "jsonb")
    private DetalhesProduto detalhes;   // POJO com getters/setters
}
```

Para JSON sem estrutura fixa, use `com.fasterxml.jackson.databind.JsonNode` — do **Jackson 2**, que é o que o
`JsonType` usa, não o `tools.jackson` (Jackson 3) do Spring Boot 4.

`columnDefinition = "jsonb"` é do PostgreSQL; no MySQL e no H2 use `json`.

## Tipos array (PostgreSQL)

```java
import io.hypersistence.utils.hibernate.type.array.ListArrayType;
import io.hypersistence.utils.hibernate.type.array.StringArrayType;
import io.hypersistence.utils.hibernate.type.array.UUIDArrayType;

@Type(StringArrayType.class)
@Column(name = "PARTICIPANTES", columnDefinition = "text[]")
private String[] participantes;

@Type(UUIDArrayType.class)
@Column(name = "RELACIONADOS", columnDefinition = "uuid[]")
private UUID[] relacionados;

@Type(ListArrayType.class)
@Column(name = "SUBCATEGORIAS", columnDefinition = "text[]")
private List<String> subcategorias;
```

Também há `IntArrayType` (`int[]`), `LongArrayType` e outros no pacote `io.hypersistence.utils.hibernate.type.array`.

## Tipos range (PostgreSQL)

```java
import io.hypersistence.utils.hibernate.type.range.PostgreSQLRangeType;
import io.hypersistence.utils.hibernate.type.range.Range;

@Type(PostgreSQLRangeType.class)
@Column(name = "VIGENCIA", columnDefinition = "daterange")
private Range<LocalDate> vigencia;

@Type(PostgreSQLRangeType.class)
@Column(name = "FAIXA_ETARIA", columnDefinition = "int4range")
private Range<Integer> faixaEtaria;

// uso
Range<LocalDate> ano = Range.closed(LocalDate.of(2026, 1, 1), LocalDate.of(2026, 12, 31));
Range<Integer> adultos = Range.closedOpen(18, 65);
```

O PostgreSQL normaliza `daterange` para `[início,fim)`: `Range.closed(1/1, 31/12)` volta do banco com limite
superior `1/1` do ano seguinte. O teste do módulo (PostgreSQL 16 via Testcontainers) confere isso.

## HStore e Inet (PostgreSQL)

```java
import io.hypersistence.utils.hibernate.type.basic.Inet;
import io.hypersistence.utils.hibernate.type.basic.PostgreSQLHStoreType;
import io.hypersistence.utils.hibernate.type.basic.PostgreSQLInetType;

@Type(PostgreSQLHStoreType.class)
@Column(name = "ATRIBUTOS", columnDefinition = "hstore")
private Map<String, String> atributos;      // exige a extensão hstore no banco

@Type(PostgreSQLInetType.class)
@Column(name = "IP_CLIENTE", columnDefinition = "inet")
private Inet ipCliente;
```

## TSID

Use a anotação do Hypersistence Utils no `@Id`:

```java
import io.hypersistence.utils.hibernate.id.Tsid;

@Entity
public class Evento {

    @Id
    @Tsid
    private Long id;    // ou String
}
```

Isso vale para entidade que **não** estende as bases do Archbase, cujo id é um UUID `String` gerado no construtor.
`ArchbaseTsidGenerator` é só documentação: tem retenção `SOURCE` e `@Target(ANNOTATION_TYPE)`, não pode ser posto
em campo e não gera nada.

## Contagem de SQL em testes

`br.com.archbase.hypersistence.util.SQLStatementCountAssertions` delega ao `SQLStatementCountValidator` do
Hypersistence Utils:

```java
import br.com.archbase.hypersistence.util.SQLStatementCountAssertions;

@Test
void listaPedidosSemNMaisUm() {
    SQLStatementCountAssertions.reset();

    List<Pedido> pedidos = pedidoRepository.findAllComItens();
    pedidos.forEach(p -> p.getItens().size());

    SQLStatementCountAssertions.assertSelectCount(1);
}
```

Métodos: `reset`, `assertSelectCount`, `assertInsertCount`, `assertUpdateCount`, `assertDeleteCount`,
`assertTotalCount`, `assertNoSelect`, `assertNoInsert`, `assertNoUpdate`, `assertNoDelete`.

Só conta o que passa por um `DataSource` envolvido pelo datasource-proxy com contagem de consultas. Adicione
`net.ttddyy:datasource-proxy` no escopo de teste e envolva o `DataSource`:

```java
@TestConfiguration
class ContagemDeSql {

    @Bean
    static BeanPostProcessor envolverDataSource() {
        return new BeanPostProcessor() {
            @Override
            public Object postProcessAfterInitialization(Object bean, String nome) {
                if (bean instanceof DataSource ds && !(bean instanceof ProxyDataSource)) {
                    return ProxyDataSourceBuilder.create(ds).countQuery().build();
                }
                return bean;
            }
        };
    }
}
```

O javadoc da classe sugere `spring.datasource.driver-class-name=...ProxyDataSourceBuilder`; isso não funciona,
`ProxyDataSourceBuilder` não é um driver JDBC.

## Repositório com `persist` e `update`: não ligado

`ArchbaseHypersistenceRepository<T, ID>` declara `persist`, `persistAndFlush`, `persistAll`, `merge`, `mergeAll`,
`update`, `updateAll` e variantes `...AndFlush`, e há uma implementação (`ArchbaseHypersistenceRepositoryImpl`, que
estende `SimpleJpaRepository`). **Nada no framework a registra**, e ela não serve para combinar com o repositório do
Archbase:

- como fragmento do Spring Data, não serve (não tem construtor injetável);
- como `repositoryBaseClass`, substitui a `CommonArchbaseJpaRepository`, que implementa os métodos QueryDSL, RSQL e de
  especificação de `ArchbaseCommonJpaRepository`.

Por isso `interface X extends ArchbaseCommonJpaRepository<T, String, Long>, ArchbaseHypersistenceRepository<T, String>`
não tem caminho de implementação. E, mesmo como base, `update(entity)` é `entityManager.merge(entity)` — igual a
`merge`, não evita o `SELECT` de uma entidade destacada.

Para inserir sem o `SELECT` que o `save()` faz (as bases do Archbase começam com `version = 1`, então o Spring Data
as trata como existentes e chama `merge`), use o `EntityManager`:

```java
@PersistenceContext
private EntityManager em;

@Transactional
public void importar(List<Produto> produtos) {
    for (Produto p : produtos) {
        em.persist(p);
    }
}
```

## Propriedades

| Propriedade | Padrão | Efeito |
|---|---|---|
| `archbase.hypersistence.enabled` | `true` | `false` desliga a auto-configuração do starter (o registro das propriedades e o log). Os tipos continuam funcionando |
| `archbase.hypersistence.json.enabled` | `true` | **Nenhum**: só aparece no log |
| `archbase.hypersistence.postgresql.array-types-enabled` | `true` | **Nenhum**: só aparece no log |
| `archbase.hypersistence.postgresql.range-types-enabled` | `true` | **Nenhum**: só aparece no log |
| `archbase.hypersistence.postgresql.hstore-enabled` | `false` | **Nenhum** |
| `archbase.hypersistence.postgresql.inet-enabled` | `false` | **Nenhum** |
| `archbase.hypersistence.repository.enhanced-methods-enabled` | `false` | **Nenhum**: não acrescenta métodos a repositório nenhum |

Pôr `json.enabled=false` não impede o uso de `JsonType`.

## Conversores do `archbase-shared-kernel`

O `archbase-shared-kernel` tem `AttributeConverter`s próprios (por exemplo `MonetaryAmountAttributeConverter`,
`MonetaryAmount` → `String`, e `YearMonthConverter`, `YearMonth` → `String` ISO). Eles convivem com os tipos do
Hypersistence Utils; escolha um por atributo. Os do shared-kernel com `autoApply = true` só valem automaticamente se o
pacote `br.com.archbase.shared.kernel.converters` estiver no *entity scan*.

## Solução de problemas

| Sintoma | Causa provável |
|---|---|
| `Could not determine recommended JdbcType for Java type` | Falta o `@Type(...)` no atributo |
| Erro de tipo de coluna em H2 ou MySQL | Array, range, hstore e inet são só PostgreSQL; use JSON ou Testcontainers com PostgreSQL |
| `ClassNotFoundException: org.postgresql...` | O driver não vem com o módulo (`provided`) |
| `SQLStatementCountAssertions` conta zero | O `DataSource` não está envolvido pelo datasource-proxy |
| `NoSuchMethodError` em classe do Hibernate | Versão do Hibernate diferente da 7.3/7.4 esperada pelo `hypersistence-utils-hibernate-73` |

## Próximos passos

- [Criando Entidades](/docs/guias/creating-entities)
- [Criando Repositories](/docs/guias/creating-repositories)
- [Test Utils](/docs/modulos/test-utils)
