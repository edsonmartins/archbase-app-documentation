---
title: Jackson
sidebar_position: 14
---

# Jackson no Archbase

:::info Não existe módulo `archbase-jackson`
Não há artefato `archbase-jackson`, classe `ArchbaseJacksonModule` nem propriedade `archbase.jackson.*`, e o
framework não detecta objetos de valor para serializá-los como um valor só. O que existe sobre JSON está descrito
abaixo.
:::

## Jackson 3 e Jackson 2

O Archbase 3.5 roda sobre o Spring Boot 4, que configura o **Jackson 3** (pacotes `tools.jackson.*`, `JsonMapper`).
Os módulos do framework que leem ou escrevem JSON usam o Jackson 3. As anotações continuam no pacote
`com.fasterxml.jackson.annotation` (`@JsonValue`, `@JsonCreator`, `@JsonIgnore`...), compartilhadas pelas duas versões.

O **Jackson 2** (`com.fasterxml.jackson.databind`) ainda aparece em dois lugares:

| Onde | Por quê |
|---|---|
| `archbase-hypersistence` | O `JsonType` do Hypersistence Utils usa o Jackson 2 internamente para ler e gravar colunas JSON |
| `archbase-offline-sync` | Usa `com.fasterxml.jackson.databind.JsonNode` num DTO |

Consequências práticas:

- Um `com.fasterxml.jackson.databind.ObjectMapper` (Jackson 2) **não é bean** no Spring Boot 4, mesmo com o jar no
  classpath. Classe da aplicação que o injeta faz o contexto não subir
  (`No qualifying bean of type 'com.fasterxml.jackson.databind.ObjectMapper'`). Migre para o `JsonMapper` do Jackson 3
  ou declare o bean do Jackson 2 você mesmo.
- Módulo do Jackson 2 não é aplicado ao `JsonMapper` do Spring, e vice-versa.
- Em atributo `@Type(JsonType.class)`, quem serializa é o Jackson 2 do Hypersistence, não o mapper do Spring: um
  `JsonNode` nesse atributo é o do Jackson 2.

## Identificadores tipados

O único módulo Jackson do framework é o `ArchbaseIdentifierJacksonModule` (no `archbase-domain-driven-design`), que
serializa `record PedidoId(UUID value) implements Identifier` como o valor (`"3f1c…"`) em vez de objeto. Não é
registrado automaticamente; exponha-o como bean:

```java
import br.com.archbase.ddd.infraestructure.jackson.ArchbaseIdentifierJacksonModule;
import tools.jackson.databind.JacksonModule;

@Bean
JacksonModule archbaseIdentifierModule() {
    return new ArchbaseIdentifierJacksonModule();
}
```

O Spring Boot acrescenta ao `JsonMapper` todo bean `JacksonModule`. Detalhes em
[Identificadores tipados](/docs/modulos/identifier).

## Objetos de valor

Os tipos do [archbase-value-objects](/docs/modulos/value-objects) (`CPF`, `CNPJ`, `EmailAddress`, `Telefone`,
`Endereco`) não têm anotação nem serializador Jackson, e os acessores não seguem o padrão JavaBean (`numero()`, não
`getNumero()`). Não os exponha direto na API: converta para um DTO com os campos em texto.

Para um objeto de valor seu que deve aparecer no JSON como um valor só, use as anotações:

```java
import com.fasterxml.jackson.annotation.JsonCreator;
import com.fasterxml.jackson.annotation.JsonValue;

public record CodigoProduto(String valor) {

    @JsonCreator(mode = JsonCreator.Mode.DELEGATING)
    public CodigoProduto {
        if (valor == null || !valor.matches("[A-Z]{3}-\\d{4}")) {
            throw new IllegalArgumentException("Código inválido: " + valor);
        }
    }

    @JsonValue
    public String valor() {
        return valor;
    }
}

// {"codigo": "ABC-1234"} em vez de {"codigo": {"valor": "ABC-1234"}}
```

## Usando o mapper do Spring

```java
import tools.jackson.databind.json.JsonMapper;

@Service
public class ExportacaoService {

    private final JsonMapper jsonMapper;

    public ExportacaoService(JsonMapper jsonMapper) {
        this.jsonMapper = jsonMapper;
    }

    public String exportar(PedidoDto pedido) {
        return jsonMapper.writeValueAsString(pedido);   // Jackson 3: JacksonException é não verificada
    }
}
```

## Próximos passos

- [Identificadores tipados](/docs/modulos/identifier)
- [Value Objects](/docs/modulos/value-objects)
- [archbase-hypersistence](/docs/modulos/hypersistence)
