---
title: Bounded Contexts (Contextos Limitados)
sidebar_position: 2
---

# Bounded Contexts (Contextos Limitados)

Um **contexto delimitado** é um limite explícito dentro do qual um modelo de domínio vale. Dentro dele, cada termo
da linguagem onipresente tem um único significado.

## O que é um bounded context?

> "Um contexto é o cenário em que uma palavra ou afirmação aparece, e isso determina o seu significado."

No software, os contextos delimitados são fronteiras lógicas, definidas por contratos, dentro das quais o modelo é
implementado.

## Exemplo prático

Numa empresa de e-commerce, "Produto" significa coisas diferentes em contextos diferentes:

![Bounded Contexts: Produto no Catálogo e no Suporte](/img/bounded-contexts.svg)

## Por que separar contextos?

### Evitar ambiguidade

O mesmo termo com significados diferentes leva a um modelo que não serve a ninguém.

```java
// Contexto: Catálogo
public class Produto {
    private String nome;
    private BigDecimal preco;
    private int estoque;
}

// Contexto: Suporte
public class Produto {
    private String nome;
    private String versao;
    private List<String> bugsConhecidos;
    private LocalDate dataLancamento;
}
```

### Foco no negócio

Cada contexto trata de um aspecto do domínio, sem carregar as preocupações dos outros.

## Lei de Conway

> "Qualquer organização que projeta um sistema produzirá um projeto cuja estrutura é uma cópia da estrutura de
> comunicação da organização."

A **manobra inversa de Conway** organiza as equipes de acordo com os contextos desejados.

1. **Defina limites explicitamente**, também em termos de equipe
2. **Mantenha o modelo consistente** dentro do limite
3. **Um modelo de subdomínio por contexto**
4. **Uma equipe responsável** por contexto

## Mapeamento de contexto

Um contexto nunca vive sozinho: informações de contextos diferentes precisam ser sincronizadas.

| Relação | Descrição |
|---------|-----------|
| **Parceria** | Dois contextos (e equipes) coordenam a integração juntos |
| **Cliente-Fornecedor** | O upstream atende às necessidades do downstream, mas evolui de forma independente |
| **Conformista** | O downstream adota o modelo do upstream como ele é |
| **Kernel Compartilhado** | Uma parte do modelo é compartilhada explicitamente |
| **Caminhos Separados** | Os contextos não se integram, de propósito |
| **Camada Anticorrupção** | O downstream traduz o modelo do upstream para que ele não "vaze" |

O `archbase-shared-kernel` é um exemplo de kernel compartilhado: tipos comuns (quantidade, moeda, intervalos de
tempo, conversores) usados por vários módulos.

## Implementando no Archbase

### Separação por pacotes

Num monólito, cada contexto é um pacote raiz com o próprio modelo. A anotação `@DomainBoundedContext` (em
`package-info.java`) documenta a fronteira; ela não muda comportamento.

```java
// src/main/java/com/empresa/catalogo/package-info.java
@DomainBoundedContext
package com.empresa.catalogo;

import br.com.archbase.ddd.domain.annotations.DomainBoundedContext;
```

```java
package com.empresa.catalogo.domain;

@Entity
@Table(name = "CATALOGO_PRODUTO")
public class ProdutoCatalogo extends TenantPersistenceEntityBase {
    @Column(name = "NOME")
    private String nome;
    @Column(name = "PRECO")
    private BigDecimal preco;
}
```

```java
package com.empresa.suporte.domain;

@Entity
@Table(name = "SUPORTE_PRODUTO")
public class ProdutoSuporte extends TenantPersistenceEntityBase {
    @Column(name = "NOME")
    private String nome;
    @Column(name = "VERSAO")
    private String versao;

    protected ProdutoSuporte() {
    }

    public ProdutoSuporte(String produtoId, String nome, String versao) {
        super(produtoId, null);   // reaproveita o id do Catálogo; o construtor (id, code) da base aceita
        this.nome = nome;
        this.versao = versao;
    }
}
```

Quem quer a fronteira verificada usa o `archbase-modular-monolith`: módulos declarados com `@Module`, ordem de
inicialização por dependência e regras ArchUnit de fronteira (`ModuleBoundaryRules`, `ModuleDependencyRules`).
Ver [Monólito modular](/docs/modulos/modular-monolith).

### Comunicação entre contextos

Um contexto não chama o modelo do outro: avisa por evento. Há dois barramentos no framework:

| Barramento | Módulo | Entrega |
|------------|--------|---------|
| `SimpleEventBus` | `archbase-event-driven` | Síncrona, na thread de quem publica; o assinante implementa `Subscriber`. Não é bean: a aplicação cria e compartilha a instância |
| `IntegrationEventBus` | `archbase-modular-monolith` | Assíncrona, num pool de threads, para o assinante do tipo exato do evento; exceção do assinante é logada e descartada |

Com o monólito modular, o contexto de Suporte reage ao produto criado no Catálogo:

```java
public record ProdutoCriado(String produtoId, String nome) implements IntegrationEvent {
    @Override public String getAggregateId() { return produtoId; }
    @Override public String getAggregateType() { return "produto"; }
}

@Module(name = "suporte", dependsOn = "catalogo")
public class SuporteModule implements ModuleLifecycle {

    private final ProdutoSuporteRepository repository;

    public SuporteModule(ProdutoSuporteRepository repository) {
        this.repository = repository;
    }

    @Override
    public void onStart(ModuleContext context) {
        context.getIntegrationEventBus().subscribe(ProdutoCriado.class, evento ->
            repository.save(new ProdutoSuporte(evento.produtoId(), evento.nome(), "1.0.0")));
    }
}

// no Catálogo, depois de gravar
integrationEventBus.publish(new ProdutoCriado(produto.getId(), produto.getNome()));
```

O assinante roda em outra thread: o tenant e a transação de quem publicou não vão junto. Grave o tenant no evento ou
defina-o no assinante.

:::caution
As anotações de método `@EventHandler` e `@EventSubscribe` do `archbase-event-driven-spec` **não são lidas** por
nenhum barramento. Use `Subscriber` (com `SimpleEventBus`), `subscribe(...)` (com `IntegrationEventBus`) ou
`@EventListener` do Spring.
:::

## Benefícios

1. **Manutenibilidade**: cada contexto evolui de forma independente
2. **Escalabilidade de equipe**: equipes diferentes em contextos diferentes
3. **Clareza**: semântica única dentro de cada contexto
4. **Testabilidade**: contextos isolados são mais fáceis de testar

## Identificando contextos

### Perguntas-chave

1. Quais termos têm significados diferentes em partes diferentes do sistema?
2. Quais partes mudam em ritmos diferentes?
3. Quais equipes cuidam de quais funcionalidades?
4. Onde seria natural traçar uma fronteira?

### Exemplo: e-commerce

| Contexto | Conceitos |
|----------|-----------|
| Catálogo | Produtos, categorias |
| Vendas | Pedidos, carrinho |
| Pagamentos | Transações, faturas |
| Entregas | Envios, rastreamento |
| Suporte | Tickets, chamados |

## Anti-padrões

:::danger Não faça
- Misturar conceitos de contextos diferentes na mesma classe
- Referenciar entidades de outro contexto diretamente (use o id)
- Usar um único modelo para tudo
:::

:::tip Faça
- Mantenha cada contexto em pacote ou módulo próprio
- Use eventos para comunicação entre contextos
- Verifique as fronteiras em teste (`archbase-architecture-rules`, `archbase-modular-monolith`)
:::

## Próximos passos

- [Value Objects](/docs/conceitos/value-objects) - Objetos de valor
- [Agregados](/docs/conceitos/aggregates) - Consistência dentro do contexto
- [EventBus](/docs/api/event-bus) - Eventos em memória
