---
title: Domain-Driven Design
sidebar_position: 1
---

# Domain-Driven Design (DDD)

**Domain-Driven Design (DDD)**, ou desenvolvimento dirigido ao domínio, é um conjunto de princípios e padrões para
construir software a partir do entendimento do negócio que ele atende.

## O que é DDD?

DDD procura garantir que a aplicação seja construída para atender às **necessidades do domínio**. A ideia central é
conhecer bem o problema para o qual o software foi proposto.

:::info Fundação de DDD
A fundação de DDD está na **linguagem onipresente** (_ubiquitous language_), não em decidir o que é entidade,
objeto de valor, agregado, serviço ou repositório.
:::

## Linguagem onipresente

É a linguagem comum entre especialistas do negócio e desenvolvedores. O código deve usar os termos do negócio.

```java
// Linguagem do domínio
public class Pedido {
    public void confirmar() { }
    public void cancelar(String motivo) { }
}

// Linguagem técnica: esconde a intenção
public class Pedido {
    public void updateStatus(int status) { }
    public void setFlagCancel(boolean flag) { }
}
```

## Principais conceitos

### Bounded Context (contexto delimitado)

Fronteira explícita dentro da qual um modelo vale. `Produto` não significa o mesmo para "Catálogo" e para "Suporte".

![Bounded Contexts](/img/bounded-contexts.svg)

Ver [Bounded Contexts](/docs/conceitos/bounded-contexts).

### Core Domain

A parte do negócio que diferencia a empresa. É onde vale investir em modelagem; o resto pode ser resolvido de forma
mais simples ou com soluções de terceiros.

## DDD não é só código

Os desenvolvedores precisam estar em contato constante com o negócio e evoluir o entendimento do domínio junto com o
modelo.

## Arquitetura hexagonal

O Archbase favorece a **arquitetura hexagonal** (portas e adaptadores), parente próxima da Onion Architecture:

![Arquitetura hexagonal no Archbase](/img/hexagonal-architecture.svg)

### Regra de dependência

As dependências apontam para dentro: adaptadores dependem de portas e do domínio; o domínio não depende de nada.
O banco de dados fica atrás de uma porta de saída, implementada por um adaptador de persistência; o domínio não
sabe se há ORM, SQL direto ou outro mecanismo.

O framework oferece anotações para declarar as camadas (`archbase-architecture`: estilos em camadas, onion e
hexagonal) e regras ArchUnit para verificá-las em teste (`archbase-architecture-rules`). Sem as regras, as anotações
não impedem nada.

## Por que essa separação importa?

Por **separação de responsabilidades**:

- As regras de negócio ficam, quase todas, nos objetos centrais: **entidades** e **objetos de valor**
- Esses objetos não sabem como serão persistidos, construídos ou mapeados para o banco
- Eles conhecem apenas o **domínio** que representam

:::tip Lembre-se
Quanto mais limpo o modelo, mais fácil entendê-lo depois. A falta de separação de responsabilidades é a principal
razão de bases de código ficarem grandes e confusas.
:::

## DDD no Archbase

| Conceito | No Archbase | Módulo |
|----------|-------------|--------|
| Entidade de domínio | `DomainEntityBase<T>` (sem JPA, com `validate()`) | `archbase-domain-driven-design-spec` |
| Raiz de agregado | `AggregateRoot<T, ID>` (contrato), `DomainAggregatorBase<T>` (base) | `archbase-domain-driven-design-spec` |
| Entidade JPA | `PersistenceEntityBase`, `TenantPersistenceEntityBase` (id `String`) | `archbase-domain-driven-design-spec` |
| Objeto de valor | `ValueObject` (marcador); prontos: `CPF`, `CNPJ`, `EmailAddress`, `Telefone`, `Endereco` | `-spec` e `archbase-value-objects` |
| Referência entre agregados | `Association<T, ID>` (por id) | `archbase-domain-driven-design-spec` |
| Especificação | `ArchbaseSpecification<T>` (`isSatisfiedBy`, em memória) | `archbase-domain-driven-design-spec` |
| Repositório | `ArchbaseCommonJpaRepository<T, ID, N>` / `ArchbaseJpaRepository<T, ID, N>` | `archbase-domain-driven-design` |
| Portas | `EntityPersistencePort`, `CreateOrUpdateOrRemoveEntityUseCase`, `FindDataWithFilterQuery` | `archbase-domain-driven-design-spec` |
| Comando, consulta, evento | `CommandBus`, `QueryBus`, `SimpleEventBus` (em memória, síncronos) | `archbase-event-driven` |
| Estereótipos | `@DomainAggregateRoot`, `@DomainEntity`, `@DomainValueObject`, `@DomainRepository`, `@DomainService`... | `archbase-domain-driven-design-spec` |

As anotações de estereótipo são **documentação**: o framework não muda comportamento por causa delas. Regras ArchUnit
que as usam estão em `archbase-architecture-rules`.

## Boas práticas de modelagem

### Comece pelo core domain

Comece pelo **core domain** e pelos **testes unitários**. Deixe a camada de apresentação e o banco por último.

### Seja pragmático com testes

- **Domínio**: cobertura alta com testes unitários, sem Spring nem banco
- **Camadas externas**: testes de integração para garantir que as peças se encaixam

## Quando usar DDD?

:::tip Use DDD para
- Aplicações com regras de negócio complexas
- Domínios ricos, com muitos conceitos e relações
- Equipes com acesso a especialistas do domínio
- Sistemas de longa vida, com evolução contínua
:::

:::caution Considere alternativas para
- Aplicações CRUD simples
- Protótipos descartáveis
- Sistemas com pouca lógica de negócio
:::

Para CRUD, as entidades JPA (`PersistenceEntityBase`) com `ArchbaseCommonJpaRepository` bastam; o modelo de domínio
separado é opcional.

## Como implementar DDD

1. **Vincule o modelo à implementação** desde o início: o código é reflexo do modelo.
2. **Cultive a linguagem baseada no modelo**: desenvolvedores e especialistas entendem os termos uns dos outros.
3. **Desenvolva um modelo rico em conhecimento**: comportamento, não só estrutura de dados.
4. **Destile o modelo**: acrescente os conceitos importantes e remova os irrelevantes.

## Próximos passos

- [Bounded Contexts](/docs/conceitos/bounded-contexts) - Delimitação de contextos
- [Value Objects](/docs/conceitos/value-objects) - Objetos de valor
- [Agregados](/docs/conceitos/aggregates) - Agregados e consistência
- [Repositories](/docs/conceitos/repositories) - Repositórios
