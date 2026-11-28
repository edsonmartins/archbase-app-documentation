---
title: Identificadores tipados
sidebar_position: 13
---

# Identificadores tipados

:::info Não existe módulo `archbase-identifier`
Não há artefato `archbase-identifier`, anotação `@ArchbaseIdentifier` nem propriedade `archbase.identifier.*`. O
suporte a identificadores está no `archbase-domain-driven-design-spec` (contrato, conversores JPA e Spring) e no
`archbase-domain-driven-design` (módulo Jackson), que chegam pelo `archbase-starter-core`.
:::

Um identificador tipado troca `String` ou `UUID` soltos por um tipo do domínio (`PedidoId`, `ClienteId`), para que o
compilador não deixe passar um id de cliente onde se espera um de pedido.

## O contrato

`br.com.archbase.ddd.domain.contracts.Identifier` é uma interface marcadora (`Serializable`), sem métodos. Não é
genérica (`Identifier<UUID>` não compila).

O suporte do framework vale para **`record` de um único componente que implementa `Identifier`** (desde a 3.4.6):

```java
import br.com.archbase.ddd.domain.contracts.Identifier;

import java.util.UUID;

public record PedidoId(UUID value) implements Identifier {

    public static PedidoId novo() {
        return new PedidoId(UUID.randomUUID());
    }
}

public record Cnpj(String value) implements Identifier { }
```

`ArchbaseIdentifier` (`br.com.archbase.ddd.domain.base`) é outro identificador, uma classe com um `String` (UUID por
padrão), usado por `DomainEntityBase`/`DomainAggregatorBase`. Ele **não** é afetado pelos conversores abaixo.

`Identifiers` (`br.com.archbase.ddd.domain.identifiers`) tem os utilitários: `isSingleValue(tipo)`,
`valueType(tipo)`, `valueOf(id)` e `of(tipo, valor)`.

## Onde o identificador é usado

| Lugar | Como |
|---|---|
| Agregado de domínio | `class Pedido implements AggregateRoot<Pedido, PedidoId>` |
| Referência a outro agregado | `Association<Cliente, ClienteId>` |
| Repositório de agregado | `ArchbaseJpaRepository<Pedido, PedidoId, Long>` (exige `ID extends Identifier`) |
| Coluna JPA | `AbstractIdentifierAttributeConverter` (abaixo) |
| `@PathVariable` / `@RequestParam` | `IdentifierConverters` (abaixo) |
| JSON | `ArchbaseIdentifierJacksonModule` (abaixo) |

As bases JPA `PersistenceEntityBase`/`TenantPersistenceEntityBase` têm id `String` fixo; o identificador tipado entra
em atributos de referência ou em entidades que você mapeia sem essas bases.

`DomainEntityBase` e `DomainAggregatorBase` exigem `T extends AggregateRoot<T, Identifier>`: o id do agregado tem de
ser exatamente `Identifier`, não um identificador tipado.

## Coluna JPA

O JPA exige uma classe de conversor concreta por tipo. Estenda a base:

```java
import br.com.archbase.ddd.domain.identifiers.AbstractIdentifierAttributeConverter;
import jakarta.persistence.Converter;

import java.util.UUID;

@Converter(autoApply = true)
public class PedidoIdConverter extends AbstractIdentifierAttributeConverter<PedidoId, UUID> { }
```

Com `autoApply = true`, todo atributo `PedidoId` vira uma coluna do tipo do valor (`UUID`). O conversor precisa
estar no pacote do *entity scan*. O construtor da base recusa (`IllegalStateException`) um tipo que não seja `record`
de um componente que implementa `Identifier`.

```java
@Entity
@Table(name = "ENTREGA")
public class Entrega extends TenantPersistenceEntityBase {

    @Column(name = "PEDIDO_ID")
    private PedidoId pedidoId;   // gravado como UUID pelo PedidoIdConverter
}
```

## Parâmetros HTTP

`IdentifierConverters.register(registry)` registra conversores Spring nos dois sentidos (`String → PedidoId` e
`PedidoId → String`), usando o `ConversionService` para chegar ao tipo do valor. **Nada no framework o chama**:

```java
import br.com.archbase.ddd.domain.identifiers.IdentifierConverters;
import org.springframework.format.FormatterRegistry;
import org.springframework.web.servlet.config.annotation.WebMvcConfigurer;

@Configuration
public class WebConfig implements WebMvcConfigurer {

    @Override
    public void addFormatters(FormatterRegistry registry) {
        IdentifierConverters.register(registry);
    }
}

@GetMapping("/pedidos/{id}")
public PedidoDto buscar(@PathVariable PedidoId id) { ... }
```

## JSON

Sem nada, o Jackson serializa o record como objeto: `{"id": {"value": "3f1c…"}}`. O
`br.com.archbase.ddd.infraestructure.jackson.ArchbaseIdentifierJacksonModule` (Jackson 3) escreve e lê o valor direto:
`{"id": "3f1c…"}`.

Não é registrado automaticamente, porque muda o JSON. Exponha-o como bean; o Spring Boot 4 o adiciona ao
`JsonMapper`:

```java
import br.com.archbase.ddd.infraestructure.jackson.ArchbaseIdentifierJacksonModule;
import tools.jackson.databind.JacksonModule;

@Configuration
public class JacksonConfig {

    @Bean
    JacksonModule archbaseIdentifierModule() {
        return new ArchbaseIdentifierJacksonModule();
    }
}
```

Não cobre identificadores usados como **chave** de `Map`. É um módulo Jackson 3 (`tools.jackson`): não funciona num
`ObjectMapper` do Jackson 2 (`com.fasterxml.jackson.databind`). Veja [Jackson](/docs/modulos/jackson).

## Próximos passos

- [archbase-domain-driven-design](/docs/modulos/domain-driven-design)
- [Jackson](/docs/modulos/jackson)
