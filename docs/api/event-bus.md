---
title: EventBus
sidebar_position: 3
---

# EventBus

`EventBus` é o contrato de publicação e assinatura de eventos do `archbase-event-driven`. A implementação,
`SimpleEventBus`, é **em memória e síncrona**: em `publish`, chama cada assinante na thread de quem publicou, sem
ordem definida, sem middleware, sem fila e sem persistência.

![Publicação no SimpleEventBus](/img/event-bus-flow.svg)

## Contrato

```java
package br.com.archbase.event.driven.spec.event.contracts;

public interface Event<R> extends Message<R> { }

public interface EventBus extends EventSubscriber, EventPublisher { }

public interface EventPublisher {
    <R> R publish(Event<R> event);
}

public interface EventSubscriber {
    <R> R subscribe(Subscriber subscriber);
    <R> R unsubscribe(Subscriber subscriber);
}

public interface Subscriber {
    <R> void onEvent(Event<R> event);
}
```

`SimpleEventBus.publish`, `subscribe` e `unsubscribe` devolvem sempre `null`.

## Não é bean

O `MessageBusSpringConfiguration` registra só `CommandBus` e `QueryBus`. Para usar o barramento de eventos, crie a
instância e compartilhe-a; no Spring, como bean próprio:

```java
import br.com.archbase.event.driven.bus.event.SimpleEventBus;
import br.com.archbase.event.driven.spec.event.contracts.EventBus;

@Configuration
public class EventosConfig {

    @Bean
    public EventBus eventBus(List<Subscriber> assinantes) {
        SimpleEventBus bus = new SimpleEventBus();
        assinantes.forEach(bus::subscribe);
        return bus;
    }
}
```

`SimpleEventBusPublisher` e `SimpleEventBusSubscriber` só delegam para um `EventBus`; servem para expor apenas um
dos lados a quem não deve ver o outro.

## Evento

```java
import br.com.archbase.event.driven.spec.event.contracts.Event;

public record PedidoConfirmado(String pedidoId, String clienteId, BigDecimal total, Instant em)
        implements Event<Void> {
}
```

Use `record`: evento é imutável.

## Assinante

O assinante recebe **todo** evento publicado no barramento e filtra pelo tipo:

```java
import br.com.archbase.event.driven.spec.event.contracts.Event;
import br.com.archbase.event.driven.spec.event.contracts.Subscriber;

@Component
public class NotificacaoPedidoSubscriber implements Subscriber {

    private final EmailService email;

    public NotificacaoPedidoSubscriber(EmailService email) {
        this.email = email;
    }

    @Override
    public <R> void onEvent(Event<R> event) {
        if (event instanceof PedidoConfirmado confirmado) {
            email.enviarConfirmacao(confirmado.pedidoId());
        }
    }
}
```

:::caution Anotações que não são lidas
`@EventHandler` e `@EventSubscribe` (pacote `br.com.archbase.event.driven.spec.annotations`) **não são lidas** por
nenhum barramento: um método anotado com elas nunca é chamado. A interface `EventHandler<E, R>` do mesmo módulo
também não é usada pelo `SimpleEventBus`. O assinante é um `Subscriber` registrado com `subscribe`.
:::

## Publicando

```java
@Service
public class ConfirmarPedidoService {

    private final PedidoRepository pedidos;
    private final EventBus eventBus;

    public ConfirmarPedidoService(PedidoRepository pedidos, EventBus eventBus) {
        this.pedidos = pedidos;
        this.eventBus = eventBus;
    }

    @Transactional
    public void confirmar(String pedidoId) {
        Pedido pedido = pedidos.findById(pedidoId).orElseThrow();
        pedido.confirmar();
        pedidos.save(pedido);
        eventBus.publish(new PedidoConfirmado(pedido.getId(), pedido.getClienteId(), pedido.getTotal(), Instant.now()));
    }
}
```

Consequências da entrega síncrona:

- O assinante roda **dentro da transação** de quem publicou, antes do commit. Se a transação for desfeita depois, o
  efeito do assinante (um e-mail, por exemplo) já aconteceu.
- Uma exceção no assinante sobe para quem publicou e interrompe a entrega aos assinantes seguintes.
- O tenant (`ArchbaseTenantContext`) e o usuário autenticado são os de quem publicou, porque é a mesma thread.

Nem `AggregateRoot` nem as bases de entidade acumulam eventos: o agregado registra os seus numa lista própria e o
serviço publica depois de gravar (ver [Agregados](/docs/conceitos/aggregates#publicando-os-eventos-do-agregado)).

## Quando usar outro mecanismo

| Necessidade | Mecanismo |
|-------------|-----------|
| Efeito só depois do commit | `ApplicationEventPublisher` do Spring com `@TransactionalEventListener` |
| Assinante em outra thread, entre módulos de um monólito | `IntegrationEventBus` do `archbase-modular-monolith` (pool de threads; exceção do assinante é logada e descartada) |
| Handler por anotação de método | `@DomainEventListener` com `SimpleEventPublisher` do `archbase-domain-driven-design` (o pacote `br.com.archbase.ddd.infraestructure.events` precisa entrar no component scan) ou `@EventListener` do Spring |
| Mensagem que sobrevive a queda do processo | Broker externo (Kafka, RabbitMQ, MQTT): o framework não traz integração |

### Outbox

O módulo tem a entidade `OutboxEvent` e o `OutboxEventRepository`, mas **nada** no framework grava, lê ou
retransmite eventos de outbox. Para usá-los, a aplicação inclui `br.com.archbase.event.driven.outbox` no scan de
entidades e de repositórios e escreve o próprio relay. Event sourcing, sagas, retry e fila de mensagens mortas não
existem no framework.

## Testando

Sem Spring:

```java
@Test
void notificaQuandoPedidoConfirmado() {
    EmailService email = mock(EmailService.class);
    SimpleEventBus bus = new SimpleEventBus();
    bus.subscribe(new NotificacaoPedidoSubscriber(email));

    bus.publish(new PedidoConfirmado("42", "7", new BigDecimal("100.00"), Instant.now()));

    verify(email).enviarConfirmacao("42");   // síncrono: não precisa esperar
}
```

## Boas práticas

| Prática | Por quê |
|---------|---------|
| Eventos como `record` | Imutáveis |
| Assinantes rápidos | Rodam na thread e na transação de quem publica |
| Assinantes idempotentes | Uma falha posterior pode fazer o fluxo ser repetido |
| Tratar exceções no assinante | Exceção não tratada interrompe a publicação e chega a quem publicou |

## Próximos passos

- [archbase-event-driven](/docs/modulos/event-driven) - Módulo completo
- [CommandBus](/docs/api/command-bus) - Comandos
- [Monólito modular](/docs/modulos/modular-monolith) - Eventos de integração entre módulos
