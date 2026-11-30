---
title: archbase-event-driven
sidebar_position: 3
---

# archbase-event-driven

O **archbase-event-driven** é uma implementação **em memória e síncrona** de CQRS: barramento de comandos
(`CommandBus`), de consultas (`QueryBus`) e de eventos (`SimpleEventBus`), descoberta de handlers por varredura de
pacote, dois middlewares (log e métricas) e uma entidade de outbox. Não há broker, fila, retry nem processamento
assíncrono: o handler roda na thread de quem despachou.

Os contratos (interfaces e anotações) estão em `archbase-event-driven-spec`; este módulo traz a implementação.

## Instalação

```xml
<dependency>
    <groupId>br.com.archbase</groupId>
    <artifactId>archbase-event-driven</artifactId>
    <version>4.1.1</version>
</dependency>
```

O `archbase-starter-messaging` traz **só** o `archbase-event-driven-spec` (contratos). Para ter os barramentos,
declare o `archbase-event-driven`.

## Configuração

O módulo **não tem auto-configuração** nem propriedades `archbase.*`, e nenhum starter o liga. A aplicação importa a
configuração e diz onde estão os handlers:

```java
import br.com.archbase.event.driven.bus.spring.MessageBusSpringConfiguration;
import br.com.archbase.event.driven.spec.annotations.HandlerScan;
import org.springframework.context.annotation.Configuration;
import org.springframework.context.annotation.Import;

@Configuration
@Import(MessageBusSpringConfiguration.class)
@HandlerScan(basePackages = "com.minhaempresa.pedidos.handlers")
public class BarramentoConfig {
}
```

`MessageBusSpringConfiguration` registra dois beans:

| Bean | Tipo | Montado com |
|---|---|---|
| `getCommandBus` | `CommandBus` (`SimpleCommandBus`) | fábrica de handlers + `getCommandMiddlewarePipeline()` |
| `getQueryBus` | `QueryBus` (`SimpleQueryBus`) | fábrica de handlers + `getQueryMiddlewarePipeline()` |

Não registra `EventBus` (ver [Eventos](#eventos)).

`@HandlerScan` pode estar em qualquer bean do contexto; os `basePackages` de todos os beans anotados são somados.

## Como o despacho funciona

![Pipeline de despacho do CommandBus e do QueryBus](/img/cqrs-dispatch-pipeline.svg)

1. `dispatch(mensagem)` passa pelos middlewares na ordem da lista do pipeline.
2. No fim da cadeia, a fábrica procura o handler pelo **nome exato da classe** da mensagem
   (`mensagem.getClass().getName()`). Subclasse não casa.
3. O handler é **instanciado de novo a cada despacho** com
   `AutowireCapableBeanFactory.createBean(classe)`: tem injeção de dependências, mas não é o singleton do contexto.
   Por isso o handler não precisa (nem deve) ser `@Component`.
4. O resultado volta pela mesma cadeia. Uma exceção do handler sobe sem ser embrulhada; se não houver handler, sai
   `NoHandlerFoundException` (subclasse de `CommandBusException`, que é `RuntimeException`).

## Comandos

```java
import br.com.archbase.event.driven.spec.command.contracts.Command;

public record CriarPedido(String clienteId, List<ItemPedido> itens) implements Command<String> {
}
```

`Command<R>` é uma interface marcadora; `R` é o tipo do resultado. Um `record` serve bem.

```java
import br.com.archbase.event.driven.spec.annotations.CommandMapping;
import br.com.archbase.event.driven.spec.command.contracts.CommandHandler;

@CommandMapping(CriarPedido.class)
public class CriarPedidoHandler implements CommandHandler<CriarPedido, String> {

    private final PedidoService pedidoService;

    public CriarPedidoHandler(PedidoService pedidoService) {
        this.pedidoService = pedidoService;
    }

    @Override
    public String handle(CriarPedido comando) {
        return pedidoService.criar(comando.clienteId(), comando.itens());
    }
}
```

O registro é feito pela **classe**: implementar `CommandHandler` e anotar com `@CommandMapping(X.class)`
(repetível, para um handler atender vários comandos). Há uma segunda forma: um handler de comando com método
público cujo primeiro parâmetro é um tipo anotado com `@DomainCommand` (`archbase-domain-driven-design-spec`) é
registrado para esse tipo, mesmo sem `@CommandMapping`.

```java
@RestController
@RequestMapping("/api/pedidos")
public class PedidoController {

    private final CommandBus commandBus;

    public PedidoController(CommandBus commandBus) {
        this.commandBus = commandBus;
    }

    @PostMapping
    public ResponseEntity<String> criar(@RequestBody CriarPedido comando) {
        return ResponseEntity.ok(commandBus.dispatch(comando));
    }
}
```

## Consultas

```java
import br.com.archbase.event.driven.spec.annotations.QueryMapping;
import br.com.archbase.event.driven.spec.query.contracts.Query;
import br.com.archbase.event.driven.spec.query.contracts.QueryHandler;

public record BuscarPedido(String id) implements Query<PedidoDto> {
}

@QueryMapping(BuscarPedido.class)
public class BuscarPedidoHandler implements QueryHandler<BuscarPedido, PedidoDto> {

    private final PedidoConsultaRepository repositorio;

    public BuscarPedidoHandler(PedidoConsultaRepository repositorio) {
        this.repositorio = repositorio;
    }

    @Override
    public PedidoDto handle(BuscarPedido consulta) {
        return repositorio.buscar(consulta.id());
    }
}

// uso
PedidoDto dto = queryBus.dispatch(new BuscarPedido("42"));
```

## Anotações que não são lidas

`@CommandHandler`, `@QueryHandler`, `@EventHandler` e `@EventSubscribe` (anotações de **método** em
`br.com.archbase.event.driven.spec.annotations`) existem, mas **nenhum código do framework as lê**. Anotar um método
com elas não registra handler algum. O que registra é a classe implementar `CommandHandler`/`QueryHandler` com
`@CommandMapping`/`@QueryMapping`.

As interfaces `EventHandler` e `EventHandlerFactory` do `-spec` também não têm implementação nem uso.

## Middlewares

Um middleware implementa `br.com.archbase.event.driven.spec.middleware.contracts.Middleware`:

```java
public interface Middleware {
    <R> R handle(Message<R> message, NextMiddlewareFunction<Message<R>, R> next);
}
```

Sem configuração, os dois pipelines são `[MetricsMiddleware, LoggingMiddleware]` (`DefaultMiddlewareConfig`).

| Classe | Faz |
|---|---|
| `LoggingMiddleware` | Em INFO, o tipo (`command`/`query`) e a classe da mensagem recebida e tratada. O conteúdo (`toString()` da mensagem e do resultado) **só em DEBUG**. Na falha, ERROR sem o conteúdo, e relança |
| `MetricsMiddleware` | Com Micrometer no classpath, registra `archbase.<tipo>.success`, `archbase.<tipo>.dispatched`, `archbase.<tipo>.error` (tag `exception`) e o timer `archbase.<tipo>.duration` (tag `status`), todos com as tags `type` e `message` (nome simples da classe). O construtor padrão usa `Metrics.globalRegistry`, onde o Spring Boot registra o seu registry; `new MetricsMiddleware(registry)` usa o informado. Sem Micrometer, só repassa |

`<tipo>` é `command` ou `query`. Falha ao registrar métrica não derruba o despacho.

### Pipeline próprio

Um bean `@Configuration` que implemente `MiddlewareConfig` substitui o padrão (o primeiro encontrado é usado). O
`CommandBus` recebe `getCommandMiddlewarePipeline()` e o `QueryBus`, `getQueryMiddlewarePipeline()`:

```java
import br.com.archbase.event.driven.bus.middleware.logging.LoggingMiddleware;
import br.com.archbase.event.driven.bus.middleware.metrics.MetricsMiddleware;
import br.com.archbase.event.driven.bus.spring.MessageBusSpringConfiguration;
import br.com.archbase.event.driven.spec.annotations.HandlerScan;
import br.com.archbase.event.driven.spec.middleware.contracts.Middleware;
import br.com.archbase.event.driven.spec.spring.contracts.MiddlewareConfig;
import io.micrometer.core.instrument.MeterRegistry;

@Configuration
@Import(MessageBusSpringConfiguration.class)
@HandlerScan(basePackages = "com.minhaempresa.pedidos.handlers")
public class BarramentoConfig implements MiddlewareConfig {

    private final MeterRegistry registry;

    public BarramentoConfig(MeterRegistry registry) {
        this.registry = registry;
    }

    @Override
    public List<Middleware> getCommandMiddlewarePipeline() {
        return List.of(new MetricsMiddleware(registry), new AuditoriaMiddleware(), new LoggingMiddleware());
    }

    @Override
    public List<Middleware> getQueryMiddlewarePipeline() {
        return List.of(new MetricsMiddleware(registry), new LoggingMiddleware());
    }
}
```

`AuditoriaMiddleware` aqui é um middleware da aplicação. `getEventMiddlewarePipeline()` existe no contrato, mas
nenhum barramento o usa.

Da mesma forma, um bean `@Configuration` que implemente `HandlerFactoryConfig` substitui a fábrica de handlers
(padrão: `SpringAutoScanHandlerFactory`).

### Sem Spring

`new AutoScanHandlerFactory(beanFactory)` + `scanAndRegisterHandlers("pacote")`, e então
`new SimpleCommandBus(fabrica, middlewares)` / `new SimpleQueryBus(fabrica, middlewares)`. O `beanFactory` aqui é a
interface `br.com.archbase.event.driven.bus.autoscan.BeanFactory`, que só cria instâncias.

## Eventos

`SimpleEventBus` implementa `EventBus` (`publish`, `subscribe`, `unsubscribe`). Em `publish`, chama `onEvent` de
cada `Subscriber` **na mesma thread**, sem ordem definida e sem middleware. Não é bean: crie e compartilhe a
instância.

```java
import br.com.archbase.event.driven.bus.event.SimpleEventBus;
import br.com.archbase.event.driven.spec.event.contracts.Event;
import br.com.archbase.event.driven.spec.event.contracts.EventBus;
import br.com.archbase.event.driven.spec.event.contracts.Subscriber;

public record PedidoCriado(String pedidoId) implements Event<Void> {
}

@Configuration
public class EventosConfig {

    @Bean
    public EventBus eventBus() {
        return new SimpleEventBus();
    }
}

@Component
public class NotificacaoDePedido implements Subscriber {

    public NotificacaoDePedido(EventBus eventBus) {
        eventBus.subscribe(this);
    }

    @Override
    public <R> void onEvent(Event<R> evento) {
        if (evento instanceof PedidoCriado criado) {
            // ...
        }
    }
}

// publicação
eventBus.publish(new PedidoCriado("42"));
```

Uma exceção num `Subscriber` interrompe o laço e chega a quem publicou. `publish`, `subscribe` e `unsubscribe`
devolvem sempre `null`.

### Eventos de domínio (`@DomainEventListener`)

Outro mecanismo, do `archbase-domain-driven-design`: o bean `eventPublisher` (`SimpleEventPublisher`, que implementa
`br.com.archbase.ddd.domain.contracts.EventPublisher`) chama os métodos de beans anotados com `@DomainEventListener`
cujo primeiro parâmetro aceita o evento (o evento implementa `br.com.archbase.ddd.domain.contracts.Event`).

- **Nenhum starter varre o pacote** `br.com.archbase.ddd.infraestructure.events`. Inclua-o em
  `archbase.app.component.scan` (separado por vírgula) ou num `@ComponentScan` da aplicação.
- `@DomainEventListener(asynchronous = true)` roda o método **fora da thread** de quem publicou: no `TaskExecutor`
  da aplicação, se houver um só (o do Spring Boot, com o `TaskDecorator` do Archbase, leva tenant e usuário), ou num
  `SimpleAsyncTaskExecutor` com o `TaskDecorator` do contexto.
- Exceção num listener (síncrono ou assíncrono) é registrada em log e **não chega** a quem publicou.
- Os atributos `namespace` e `name` de `@DomainEventListener` não são considerados na escolha: vale o tipo do
  parâmetro.

## Outbox

- `OutboxEvent`: entidade JPA (`id` UUID, `aggregateType`, `aggregateId`, `type`, `timestamp`, `payload` até 1 MB),
  com `OutboxEvent.from(Outboxable)`.
- `OutboxEventRepository`: `CrudRepository<OutboxEvent, UUID>`.
- `OutboxEventListener`: implementa `OutboxListener` com corpo vazio.

Nada no módulo grava, lê ou retransmite eventos de outbox. Para usar a entidade e o repositório, inclua
`br.com.archbase.event.driven.outbox` na varredura de entidades e de repositórios JPA e escreva o próprio relay.

## Limitações

- Sem barramento assíncrono, retry ou transação em torno do despacho. Se o comando precisa de transação, chame do
  handler um serviço `@Transactional`.
- O roteamento é pelo nome exato da classe; não há despacho por hierarquia.
- Até a 3.5.1, o `CommandBus` recebia o pipeline de consultas, o `MetricsMiddleware` não registrava métrica alguma, o
  `LoggingMiddleware` logava em INFO o `toString()` de toda mensagem e resultado, e `asynchronous = true` em
  `@DomainEventListener` rodava na thread de quem publicou.

## Próximos Passos

- [Guias: Implementando CQRS](/docs/guias/implementing-cqrs) - Guia passo a passo
- [API: Command Bus](/docs/api/command-bus) - Referência da API
- [API: Event Bus](/docs/api/event-bus) - Referência da API
