---
title: Implementando CQRS
sidebar_position: 1
---

# Implementando CQRS

CQRS (Command Query Responsibility Segregation) separa as operações de escrita (comandos) das de leitura
(consultas). No Archbase, o módulo `archbase-event-driven` dá um `CommandBus` e um `QueryBus` que encaminham cada
mensagem ao seu handler.

Antes de começar, saiba o que o framework **é** e o que **não é**:

- Os barramentos são **em memória e síncronos**: o handler roda na thread de quem chamou `dispatch`. Não há broker,
  fila, retry nem transação em volta do despacho.
- **Não há auto-configuração**: a aplicação importa `MessageBusSpringConfiguration` e aponta os pacotes com
  `@HandlerScan`.
- O handler é uma **classe** que implementa `CommandHandler`/`QueryHandler` e é anotada com
  `@CommandMapping`/`@QueryMapping`. As anotações de método `@CommandHandler`, `@QueryHandler`, `@EventHandler` e
  `@EventSubscribe` **não são lidas** por nenhum código do framework.

## O padrão

![Diagrama CQRS](/img/cqrs-pattern.svg)

No Archbase o caminho de cada mensagem é este:

![Pipeline de despacho do CommandBus e do QueryBus](/img/cqrs-dispatch-pipeline.svg)

## 1. Dependência

```xml
<dependency>
    <groupId>br.com.archbase</groupId>
    <artifactId>archbase-event-driven</artifactId>
    <version>4.0.0</version>
</dependency>
```

O `archbase-starter-messaging` traz só os contratos (`archbase-event-driven-spec`), não os barramentos.

## 2. Configuração

```java
import br.com.archbase.event.driven.bus.spring.MessageBusSpringConfiguration;
import br.com.archbase.event.driven.spec.annotations.HandlerScan;
import org.springframework.context.annotation.Configuration;
import org.springframework.context.annotation.Import;

@Configuration
@Import(MessageBusSpringConfiguration.class)
@HandlerScan(basePackages = "com.exemplo.application.handler")
public class CqrsConfig {
}
```

Isso registra os beans `CommandBus` e `QueryBus`, cada um com o pipeline padrão
`[MetricsMiddleware, LoggingMiddleware]`. Não há `@EnableCQRS` nem propriedade `archbase.*` para o módulo.

## 3. Comando

Um comando representa uma **intenção** de mudança. Implementa `Command<R>`, em que `R` é o tipo do resultado:

```java
package com.exemplo.application.command;

import br.com.archbase.event.driven.spec.command.contracts.Command;

import java.util.List;

public record CriarPedido(String clienteId, List<Item> itens) implements Command<String> {

    public record Item(String produtoId, int quantidade) {
    }
}
```

## 4. Handler de comando

```java
package com.exemplo.application.handler;

import br.com.archbase.event.driven.spec.annotations.CommandMapping;
import br.com.archbase.event.driven.spec.command.contracts.CommandHandler;
import com.exemplo.application.command.CriarPedido;
import com.exemplo.application.service.PedidoService;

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

Pontos que mudam o comportamento:

- **Não anote o handler com `@Component`.** O barramento cria uma instância nova a cada despacho
  (`AutowireCapableBeanFactory.createBean`), com injeção pelo construtor.
- O handler é escolhido pelo **nome exato da classe** do comando. Uma subclasse de `CriarPedido` não encontra
  handler e sai `NoHandlerFoundException`.
- A transação fica no serviço: o `PedidoService` (um bean comum) tem o método `@Transactional` que carrega o
  agregado, executa a regra de domínio e grava.

## 5. Consulta e handler de consulta

```java
package com.exemplo.application.query;

import br.com.archbase.event.driven.spec.query.contracts.Query;

import java.util.List;

public record ListarPedidos(String clienteId, StatusPedido status) implements Query<List<PedidoDto>> {
}
```

```java
package com.exemplo.application.handler;

import br.com.archbase.event.driven.spec.annotations.QueryMapping;
import br.com.archbase.event.driven.spec.query.contracts.QueryHandler;
import com.exemplo.application.query.ListarPedidos;

import java.util.List;

@QueryMapping(ListarPedidos.class)
public class ListarPedidosHandler implements QueryHandler<ListarPedidos, List<PedidoDto>> {

    private final PedidoConsultaRepository consultas;

    public ListarPedidosHandler(PedidoConsultaRepository consultas) {
        this.consultas = consultas;
    }

    @Override
    public List<PedidoDto> handle(ListarPedidos consulta) {
        // Consultas podem usar modelos de leitura: projeções, views, cache
        return consultas.listar(consulta.clienteId(), consulta.status());
    }
}
```

## 6. Despachando

```java
@RestController
@RequestMapping("/api/v1/pedidos")
public class PedidoController {

    private final CommandBus commandBus;
    private final QueryBus queryBus;

    public PedidoController(CommandBus commandBus, QueryBus queryBus) {
        this.commandBus = commandBus;
        this.queryBus = queryBus;
    }

    @PostMapping
    public ResponseEntity<String> criar(@RequestBody CriarPedido comando) {
        String pedidoId = commandBus.dispatch(comando);
        return ResponseEntity.status(HttpStatus.CREATED).body(pedidoId);
    }

    @GetMapping
    public List<PedidoDto> listar(@RequestParam(required = false) String clienteId,
                                  @RequestParam(required = false) StatusPedido status) {
        return queryBus.dispatch(new ListarPedidos(clienteId, status));
    }
}
```

`CommandBus` e `QueryBus` ficam em `br.com.archbase.event.driven.spec.command.contracts` e
`br.com.archbase.event.driven.spec.query.contracts`. A exceção lançada pelo handler chega ao controller sem ser
embrulhada, e o tratamento de erros da aplicação (por exemplo, o `archbase-error-handling`) a converte em resposta
HTTP.

## 7. Reagindo a eventos

O `archbase-event-driven` não liga comando a evento: publicar é responsabilidade do seu código. Há duas opções no
framework, ambas sem broker:

**`SimpleEventBus`** (`archbase-event-driven`): cada `Subscriber` registrado recebe o evento na mesma thread, sem
ordem definida. Não é bean; registre um. Ver [archbase-event-driven › Eventos](/docs/modulos/event-driven#eventos).

**`@DomainEventListener`** (`archbase-domain-driven-design`): métodos de beans anotados são chamados pelo bean
`eventPublisher` quando um evento do tipo do primeiro parâmetro é publicado.

```java
import br.com.archbase.ddd.domain.contracts.Event;

import java.time.LocalDateTime;

public record PedidoConfirmado(String pedidoId, LocalDateTime ocorridoEm) implements Event {

    @Override
    public LocalDateTime getEventDate() {
        return ocorridoEm;
    }
}
```

```java
import br.com.archbase.ddd.domain.annotations.DomainEventListener;
import org.springframework.stereotype.Component;

@Component
public class EstoqueAoConfirmarPedido {

    private final EstoqueService estoque;

    public EstoqueAoConfirmarPedido(EstoqueService estoque) {
        this.estoque = estoque;
    }

    @DomainEventListener(asynchronous = true)
    public void ao(PedidoConfirmado evento) {
        estoque.baixar(evento.pedidoId());
    }
}
```

```java
// num serviço, depois de gravar
eventPublisher.publish(new PedidoConfirmado(pedido.getId(), LocalDateTime.now()));
```

O `eventPublisher` é o bean `SimpleEventPublisher`, injetado como `br.com.archbase.ddd.domain.contracts.EventPublisher`.
Para que ele e o `EventListenerBeanPostProcessor` existam, inclua `br.com.archbase.ddd.infraestructure.events` em
`archbase.app.component.scan` ou num `@ComponentScan`: nenhum starter varre esse pacote.

- `asynchronous = true` roda o método fora da thread de quem publicou, no `TaskExecutor` da aplicação (o do Spring
  Boot leva tenant e usuário pelo `TaskDecorator` do Archbase). Sem o atributo, roda na mesma thread.
- Exceção no listener é registrada em log e não chega a quem publicou.
- `AggregateRoot` não acumula eventos: não há `registerEvent`/`getEvents` no agregado do Archbase.

## Boas práticas

### Comandos

| Regra | Descrição |
|-------|-----------|
| Nome verbal | `CriarPedido`, `AtualizarStatus`, `CancelarPedido` |
| Imutável | `record`, ou todos os campos `final` |
| Validação | Validar entrada antes de despachar; regra de negócio no domínio |

### Consultas

| Regra | Descrição |
|-------|-----------|
| Nome pelo que devolve | `ListarPedidos`, `BuscarPedido`, `ContarPorStatus` |
| Sem efeitos colaterais | Nunca modificar estado |
| Otimizadas | Projeções, DTOs, cache |

### Handlers

| Regra | Descrição |
|-------|-----------|
| Um handler por comando/consulta | Use `@CommandMapping` repetido só quando o tratamento é de fato o mesmo |
| Sem `@Component` | O barramento instancia a cada despacho |
| Transação no serviço | O barramento não abre transação |
| Dados sensíveis | O `LoggingMiddleware` só loga o `toString()` da mensagem em DEBUG; evite DEBUG desse logger em produção se a mensagem carrega dados pessoais |

## Observabilidade

Com Micrometer no classpath (por exemplo, `spring-boot-starter-actuator`), o `MetricsMiddleware` registra
`archbase.command.*` e `archbase.query.*`: `success`, `dispatched`, `error` (tag `exception`) e o timer `duration`
(tag `status`), com as tags `type` e `message`. Pipelines próprios e demais detalhes em
[archbase-event-driven › Middlewares](/docs/modulos/event-driven#middlewares).

## Próximos Passos

- [archbase-event-driven](/docs/modulos/event-driven) - Referência do módulo
- [Validation](/docs/modulos/validation) - Validação de comandos
- [Error Handling](/docs/modulos/error-handling) - Tratamento de erros
