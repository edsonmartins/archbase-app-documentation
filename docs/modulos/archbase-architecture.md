---
title: archbase-architecture
sidebar_position: 15
---

# archbase-architecture

Anotações para declarar o estilo arquitetural do código: camadas, onion (clássica e simplificada) e hexagonal. O jar
só tem anotações e um arquivo de metadados — nenhuma dependência, nenhum comportamento em tempo de execução, nenhuma
auto-configuração. Quem verifica as anotações são as regras de
[archbase-architecture-rules](/docs/modulos/architecture-rules).

## Instalação

```xml
<dependency>
    <groupId>br.com.archbase</groupId>
    <artifactId>archbase-architecture</artifactId>
    <version>4.0.0</version>
</dependency>
```

`archbase-architecture-rules` já traz este módulo; declare-o em escopo `compile` porque as anotações ficam no código
de produção.

## Anotações

Todas têm `@Retention(RUNTIME)` e `@Target({PACKAGE, TYPE})`: vão no tipo ou no `package-info.java`.

| Estilo | Pacote | Anotações (de cima para baixo / de fora para dentro) |
|---|---|---|
| Camadas | `br.com.archbase.layered` | `@InterfaceLayer`, `@ApplicationLayer`, `@DomainLayer`, `@InfrastructureLayer` |
| Onion clássica | `br.com.archbase.onion.classical` | `@InfrastructureRing`, `@ApplicationServiceRing`, `@DomainServiceRing`, `@DomainModelRing` |
| Onion simplificada | `br.com.archbase.onion.simplified` | `@InfrastructureRing`, `@ApplicationRing`, `@DomainRing` |
| Hexagonal | `br.com.archbase.hexagonal` | `@Application`, `@Port`, `@PrimaryPort`, `@SecondaryPort`, `@Adapter`, `@PrimaryAdapter`, `@SecondaryAdapter` |

As anotações hexagonais têm os atributos opcionais `name` e `description` (padrão `""`); as demais não têm atributos.
`@PrimaryPort` e `@SecondaryPort` são meta-anotadas com `@Port`; `@PrimaryAdapter` e `@SecondaryAdapter`, com
`@Adapter`.

As duas onions têm uma `@InfrastructureRing` cada, em pacotes diferentes: importe a do estilo que você usa.

![Os quatro estilos e as dependências que ArchbaseArchitectureStyleRules permite e recusa](/img/architecture-styles.svg)

## Uso

Anotar o pacote raiz de cada camada é o uso esperado; o tipo herda a anotação do pacote mais próximo (o próprio tipo,
depois o pacote e os pacotes pais).

```java
// src/main/java/com/acme/app/domain/package-info.java
@DomainLayer
package com.acme.app.domain;

import br.com.archbase.layered.DomainLayer;
```

```java
// src/main/java/com/acme/app/api/package-info.java
@InterfaceLayer
package com.acme.app.api;

import br.com.archbase.layered.InterfaceLayer;
```

Na hexagonal, as anotações costumam ir no tipo:

```java
import br.com.archbase.hexagonal.PrimaryPort;
import br.com.archbase.hexagonal.SecondaryAdapter;
import br.com.archbase.hexagonal.SecondaryPort;

@PrimaryPort(description = "Cadastro de clientes")
public interface CadastrarCliente {
    ClienteId cadastrar(NovoCliente comando);
}

@SecondaryPort
public interface Clientes {
    void salvar(Cliente cliente);
}

@SecondaryAdapter(name = "Clientes em JPA")
class ClientesJpaAdapter implements Clientes { ... }
```

## Verificação

Sem uma regra, as anotações são só documentação: nada impede uma dependência proibida. A verificação está em
`archbase-architecture-rules`, que tem de vir em escopo `test`:

```java
import br.com.archbase.architecture.rules.core.ArchbaseArchitectureRules;
import br.com.archbase.architecture.rules.core.ArchbaseArchitectureRules.ArchitectureStyle;
import org.junit.jupiter.api.Test;

class EstiloArquiteturalTest {

    @Test
    void respeitaAsCamadas() {
        ArchbaseArchitectureRules.forNamespace("com.acme.app")
            .withArchitectureStyleRules(ArchitectureStyle.LAYERED)
            .check();
    }
}
```

Cada estilo também existe como `ArchRule` avulsa em `ArchbaseArchitectureStyleRules` (`layered()`,
`layeredStrict()`, `onionClassical()`, `onionSimplified()`, `hexagonal()`), para quem usa ArchUnit direto:

```java
import br.com.archbase.architecture.rules.architecture.ArchbaseArchitectureStyleRules;
import com.tngtech.archunit.core.importer.ClassFileImporter;

@Test
void hexagonal() {
    var classes = new ClassFileImporter().importPackages("com.acme.app");
    ArchbaseArchitectureStyleRules.hexagonal().check(classes);
}
```

| Estilo | O que a regra recusa |
|---|---|
| `LAYERED` | Dependência para camada acima |
| `LAYERED_STRICT` | Dependência para camada acima ou que pule a imediatamente abaixo |
| `ONION_CLASSICAL`, `ONION_SIMPLIFIED` | Anel interno que depende de anel externo |
| `HEXAGONAL` | `@Application` ou porta que depende de adaptador; `@PrimaryAdapter` que depende de `@SecondaryAdapter` e vice-versa (`@Adapter` genérico fica isento) |

Tipo sem anotação na cadeia é ignorado: ligar a regra num projeto sem as anotações não acusa nada. A regra também
depende de o ArchUnit ler as classes — com ArchUnit 1.0.1 (gerenciado até a 3.5.1) nada é importado em Java 25 e tudo
passa; o framework gerencia 1.4.2. Veja [archbase-architecture-rules](/docs/modulos/architecture-rules#instalação).

## Metadados para ferramentas

`META-INF/jmolecules-stereotypes.json` descreve as anotações como estereótipos, em quatro grupos
(`archbase.architecture.hexagonal`, `.layered`, `.onion.classical`, `.onion.simplified`), no formato de estereótipos
do jMolecules, para ferramentas que leem esse arquivo. O framework não o lê.

## Exemplo de estrutura

```
com.acme.app
├── api               @InterfaceLayer       (controllers REST)
├── application       @ApplicationLayer     (serviços, casos de uso)
├── domain            @DomainLayer          (entidades, value objects, interfaces de repositório)
└── infrastructure    @InfrastructureLayer  (JPA, clientes de APIs externas)
```

## Próximos passos

- [archbase-architecture-rules](/docs/modulos/architecture-rules) — regras DDD, Spring, segurança e de estilo
- [Domain-Driven Design](/docs/modulos/domain-driven-design)
