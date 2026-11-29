---
title: Agregados
sidebar_position: 4
---

# Agregados (Aggregates)

Um **agregado** é um conjunto de entidades e objetos de valor tratado como uma **unidade de consistência** nas
mudanças de dados.

## O que é um agregado?

O agregado agrupa objetos relacionados sob uma **raiz** (aggregate root) e garante as regras (invariantes) que valem
para o conjunto.

![Estrutura do agregado Pedido](/img/aggregate-structure.svg)

## Raiz do agregado

A raiz é a única porta de entrada: todo acesso aos objetos internos passa por ela.

1. **Acesso externo** só pela raiz
2. **Invariantes** garantidas pela raiz, em cada operação
3. **Uma transação, um agregado**: outros agregados são atualizados depois, por evento
4. **Referência a outro agregado só pelo id**

## Agregados no Archbase

Há duas formas, conforme o modelo de domínio seja separado da persistência ou não:

| Forma | Raiz | Entidade interna | Repositório |
|-------|------|------------------|-------------|
| **Entidade JPA como agregado** (mais comum) | `extends TenantPersistenceEntityBase` + `@DomainAggregateRoot` | `@OneToMany(cascade = ALL, orphanRemoval = true)` | `ArchbaseCommonJpaRepository<Pedido, String, Long>` |
| **Modelo de domínio separado** | `extends DomainAggregatorBase<Pedido>` (implementa `AggregateRoot<Pedido, Identifier>`) | `extends DomainEntityBase<Pedido>` | Porta de saída + adaptador com entidade JPA (`fromDomain`/`toDomain`) |

`@DomainAggregateRoot` é um estereótipo: documenta o papel e é usado pelas regras de arquitetura, mas não muda
comportamento.

`ArchbaseJpaRepository<T, ID, N>` é a variante de repositório que exige `T extends AggregateRoot<T, ID>` e
`ID extends Identifier`; nenhum starter usa a implementação dela (`SimpleArchbaseJpaRepository`), e as bases de
entidade JPA (id `String`) não atendem a essa assinatura. Com entidades JPA, use `ArchbaseCommonJpaRepository`.

## Exemplo: Pedido como entidade JPA

```java
package com.exemplo.vendas.domain;

import br.com.archbase.ddd.domain.annotations.DomainAggregateRoot;
import br.com.archbase.ddd.domain.base.TenantPersistenceEntityBase;
import br.com.archbase.valueobject.address.Endereco;
import jakarta.persistence.*;

import java.math.BigDecimal;
import java.util.ArrayList;
import java.util.Collections;
import java.util.List;

@Entity
@Table(name = "PEDIDO")
@DomainAggregateRoot
public class Pedido extends TenantPersistenceEntityBase {

    @Column(name = "CLIENTE_ID", nullable = false, length = 40)
    private String clienteId;                       // outro agregado: só o id

    @Enumerated(EnumType.STRING)
    @Column(name = "STATUS", nullable = false)
    private StatusPedido status;

    @Column(name = "TOTAL", nullable = false)
    private BigDecimal total = BigDecimal.ZERO;

    @Embedded
    private Endereco enderecoEntrega;               // objeto de valor (archbase-value-objects)

    @OneToMany(mappedBy = "pedido", cascade = CascadeType.ALL, orphanRemoval = true)
    private final List<ItemPedido> itens = new ArrayList<>();

    @Transient
    private final List<Object> eventos = new ArrayList<>();

    protected Pedido() {
    }

    public Pedido(String clienteId, Endereco enderecoEntrega) {
        if (clienteId == null) {
            throw new IllegalArgumentException("Pedido deve ter um cliente");
        }
        this.clienteId = clienteId;
        this.enderecoEntrega = enderecoEntrega;
        this.status = StatusPedido.CRIADO;
    }

    public void adicionarItem(String produtoId, String descricao, BigDecimal precoUnitario, int quantidade) {
        exigirStatus(StatusPedido.CRIADO, "Só é possível alterar itens de pedido criado");
        if (quantidade <= 0) {
            throw new IllegalArgumentException("Quantidade deve ser maior que zero");
        }
        itens.add(new ItemPedido(this, produtoId, descricao, precoUnitario, quantidade));
        recalcularTotal();
    }

    public void removerItem(String itemId) {
        exigirStatus(StatusPedido.CRIADO, "Só é possível alterar itens de pedido criado");
        itens.removeIf(item -> item.getId().equals(itemId));
        recalcularTotal();
    }

    public void confirmar() {
        exigirStatus(StatusPedido.CRIADO, "Pedido já foi confirmado ou cancelado");
        if (itens.isEmpty()) {
            throw new IllegalStateException("Pedido não pode ser confirmado sem itens");
        }
        this.status = StatusPedido.CONFIRMADO;
        eventos.add(new PedidoConfirmado(getId(), clienteId, total));
    }

    public void cancelar(String motivo) {
        if (status == StatusPedido.ENTREGUE) {
            throw new IllegalStateException("Pedido entregue não pode ser cancelado");
        }
        this.status = StatusPedido.CANCELADO;
        eventos.add(new PedidoCancelado(getId(), motivo));
    }

    /** Devolve e esvazia os eventos registrados desde a última chamada. */
    public List<Object> retirarEventos() {
        List<Object> pendentes = List.copyOf(eventos);
        eventos.clear();
        return pendentes;
    }

    public List<ItemPedido> getItens() {
        return Collections.unmodifiableList(itens);   // nada de alterar a lista por fora
    }

    public String getClienteId() { return clienteId; }
    public StatusPedido getStatus() { return status; }
    public BigDecimal getTotal() { return total; }

    private void recalcularTotal() {
        this.total = itens.stream().map(ItemPedido::getSubtotal).reduce(BigDecimal.ZERO, BigDecimal::add);
    }

    private void exigirStatus(StatusPedido esperado, String mensagem) {
        if (status != esperado) {
            throw new IllegalStateException(mensagem);
        }
    }
}
```

```java
public record PedidoConfirmado(String pedidoId, String clienteId, BigDecimal total) { }
public record PedidoCancelado(String pedidoId, String motivo) { }
```

### Entidade dentro do agregado

```java
@Entity
@Table(name = "ITEM_PEDIDO")
public class ItemPedido extends TenantPersistenceEntityBase {

    @ManyToOne(fetch = FetchType.LAZY, optional = false)
    @JoinColumn(name = "PEDIDO_ID")
    private Pedido pedido;

    @Column(name = "PRODUTO_ID", nullable = false, length = 40)
    private String produtoId;

    @Column(name = "DESCRICAO")
    private String descricao;

    @Column(name = "PRECO_UNITARIO", nullable = false)
    private BigDecimal precoUnitario;

    @Column(name = "QUANTIDADE", nullable = false)
    private int quantidade;

    protected ItemPedido() {
    }

    // visibilidade de pacote: só o Pedido cria itens
    ItemPedido(Pedido pedido, String produtoId, String descricao, BigDecimal precoUnitario, int quantidade) {
        this.pedido = pedido;
        this.produtoId = produtoId;
        this.descricao = descricao;
        this.precoUnitario = precoUnitario;
        this.quantidade = quantidade;
    }

    public BigDecimal getSubtotal() {
        return precoUnitario.multiply(BigDecimal.valueOf(quantidade));
    }
}
```

## Repositório do agregado

Um repositório por agregado, para a raiz. Não há repositório para `ItemPedido`: os itens são gravados em cascata
com o pedido.

```java
public interface PedidoRepository extends ArchbaseCommonJpaRepository<Pedido, String, Long> {
}
```

## Publicando os eventos do agregado

Nem `AggregateRoot` nem as bases de entidade guardam eventos: o agregado acima os registra numa lista própria
(`@Transient`), e o serviço de aplicação os publica depois de gravar.

```java
@Service
public class ConfirmarPedidoService {

    private final PedidoRepository pedidos;
    private final ApplicationEventPublisher publicador;   // Spring

    public ConfirmarPedidoService(PedidoRepository pedidos, ApplicationEventPublisher publicador) {
        this.pedidos = pedidos;
        this.publicador = publicador;
    }

    @Transactional
    public void confirmar(String pedidoId) {
        Pedido pedido = pedidos.findById(pedidoId).orElseThrow();
        pedido.confirmar();
        pedidos.save(pedido);
        pedido.retirarEventos().forEach(publicador::publishEvent);
    }
}
```

O destino dos eventos é escolha da aplicação: `ApplicationEventPublisher` com `@TransactionalEventListener`
(do Spring, entrega depois do commit), `SimpleEventBus` do `archbase-event-driven` (síncrono, ver
[EventBus](/docs/api/event-bus)) ou `IntegrationEventBus` do `archbase-modular-monolith` (assíncrono, entre módulos).

## Modelo de domínio separado

Quando o domínio não deve conhecer JPA, a raiz estende `DomainAggregatorBase` e as entidades internas,
`DomainEntityBase`. Ambas têm id `ArchbaseIdentifier` (UUID em `String`), campos de auditoria e
`validate()` abstrato. A persistência fica num adaptador, como no `archbase-security` (`Resource` no domínio,
`ResourceEntity` na persistência, `ResourcePersistenceAdapter` entre os dois).

```java
import br.com.archbase.ddd.domain.annotations.DomainAggregateRoot;
import br.com.archbase.ddd.domain.base.DomainAggregatorBase;
import br.com.archbase.validation.fluentvalidator.AbstractArchbaseValidator;
import br.com.archbase.validation.fluentvalidator.context.ArchbaseValidationResult;

@DomainAggregateRoot
public class Pedido extends DomainAggregatorBase<Pedido> {

    private final List<ItemPedido> itens = new ArrayList<>();

    public void adicionarItem(String produtoId, int quantidade) {
        itens.add(new ItemPedido(produtoId, quantidade));
    }

    public List<ItemPedido> getItens() {
        return Collections.unmodifiableList(itens);
    }

    @Override
    public ArchbaseValidationResult validate() {
        return new Validator().validate(this);
    }

    static class Validator extends AbstractArchbaseValidator<Pedido> {
        @Override
        public void rules() {
            ruleFor(Pedido::getItens)
                .must(itens -> !itens.isEmpty())
                .withMessage("Pedido deve ter ao menos um item")
                .withFieldName("itens");
        }
    }
}
```

```java
public class ItemPedido extends DomainEntityBase<Pedido> {

    private final String produtoId;
    private final int quantidade;

    ItemPedido(String produtoId, int quantidade) {
        this.produtoId = produtoId;
        this.quantidade = quantidade;
    }

    @Override
    public ArchbaseValidationResult validate() {
        return ArchbaseValidationResult.ok();
    }
}
```

`DomainEntityBase` e `DomainAggregatorBase` exigem `T extends AggregateRoot<T, Identifier>`: o tipo do id do agregado
tem de ser exatamente `Identifier`, não um identificador tipado. Para id tipado (`record PedidoId(UUID value)
implements Identifier`), implemente `AggregateRoot<Pedido, PedidoId>` diretamente e referencie outros agregados com
`Association<Cliente, ClienteId>` (`Association.forId(id)`).

## Invariantes de negócio

Invariantes são regras que **nunca** podem ser violadas. Ficam nos métodos da raiz, não no serviço:

- Pedido não é confirmado sem itens
- Pedido confirmado não volta a ser confirmado
- Itens só mudam enquanto o pedido está `CRIADO`
- Pedido sempre tem cliente (garantido no construtor)

## Tamanho do agregado

:::danger Evite agregados grandes
Agregados grandes carregam dados demais e geram conflito de concorrência (`VERSAO` é `@Version`: duas edições do
mesmo agregado ao mesmo tempo, uma falha). Mantenha o agregado pequeno, focado num conceito.
:::

Perguntas para achar o limite:

1. **O que precisa ser consistente junto, na mesma transação?**
2. **O que pode mudar de forma independente?**
3. **Qual é a raiz natural?**

## Verificando em teste

O `archbase-architecture-rules` tem regras para agregados: uma entidade (`Entity<A, ID>`) só aparece em campo do
próprio agregado `A`, e um tipo de domínio não guarda referência direta a outra raiz de agregado (`AggregateRoot` ou
`@DomainAggregateRoot`), só id ou associação.

```java
ArchbaseArchitectureRules.forNamespace("com.exemplo")
    .withAggregateRules()
    .checkAll(true)
    .check();
```

## Anti-padrões

:::danger Não faça
- Alterar entidades internas sem passar pela raiz
- Criar repositório para entidade interna
- Guardar a outra raiz de agregado como campo (use o id)
- Deixar o agregado em estado inválido entre chamadas
:::

:::tip Faça
- Agregados pequenos
- Invariantes no construtor e nos métodos da raiz
- Eventos para mudanças que interessam a outros agregados
- Validação antes de gravar
:::

## Próximos passos

- [Repositories](/docs/conceitos/repositories) - Persistindo agregados
- [CommandBus](/docs/api/command-bus) - Comandos
- [EventBus](/docs/api/event-bus) - Eventos em memória
